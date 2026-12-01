import PluginDockerManager
import ProviderToolManager
import XCTest
@testable import Wharf

/// 清单层测试：确认宿主只挂载 Docker 工作台插件。
@MainActor
final class WharfHostManifestTests: XCTestCase {

    func testDockerPluginIsRegisteredAndAlwaysOn() {
        let plugins = WharfHostManifest.makePlugins()
        let docker = plugins.first { $0.id == "com.coffic.wharf.plugin.docker-manager" }
        XCTAssertNotNil(docker, "Wharf 必须挂载 Docker 工作台插件")
        XCTAssertEqual(docker?.metadata.name, "Docker")
        XCTAssertEqual(docker?.metadata.policy, .alwaysOn)
    }

    func testMarkdownReaderPluginIsGone() {
        let ids = WharfHostManifest.makePlugins().map(\.id)
        XCTAssertFalse(
            ids.contains { $0.contains("markdown-reader") || $0.contains("database") },
            "Wharf 不再是阅读器/数据库宿主，不应挂载旧业务插件"
        )
    }

    func testEditorHostRemainsAlwaysOn() {
        // 编辑器宿主是 Workbench 的硬依赖：禁用后主内容区无法挂载任何视图。
        let plugins = WharfHostManifest.makePlugins()
        XCTAssertTrue(
            plugins.contains { $0.id == "com.coffic.lumi.plugin.editor-host" },
            "编辑器宿主插件必须保留"
        )
    }
}

/// 工具层测试：确认 Docker 只读工具真正注册进了 ToolManager。
@MainActor
final class DockerAgentToolTests: WharfKernelTestCase {

    func testDockerToolsAreRegistered() async throws {
        let kernel = try await makeKernel()
        let toolManager = try XCTUnwrap(
            kernel.resolveProvider((any ToolManagerProviding).self),
            "宿主必须注册 ToolManager"
        )

        let list = try XCTUnwrap(toolManager.tool(named: "docker_list_containers"))
        XCTAssertEqual(list.permissionRiskLevel(arguments: [:]), .safe)
        XCTAssertEqual(list.executionCapability, .parallelReadOnly)

        let logs = try XCTUnwrap(toolManager.tool(named: "docker_container_logs"))
        XCTAssertEqual(logs.permissionRiskLevel(arguments: [:]), .safe)
        XCTAssertEqual(logs.executionCapability, .parallelReadOnly)

        XCTAssertNotNil(toolManager.tool(named: "docker_engine_info"))
    }

    func testDockerWriteToolsRequireApproval() async throws {
        let kernel = try await makeKernel()
        let toolManager = try XCTUnwrap(kernel.resolveProvider((any ToolManagerProviding).self))

        let start = try XCTUnwrap(toolManager.tool(named: "docker_start_container"))
        XCTAssertEqual(start.permissionRiskLevel(arguments: [:]), .medium)
        XCTAssertFalse(start.requiresExplicitApproval(arguments: [:]))
        XCTAssertEqual(start.executionCapability, .serialSideEffect)

        for name in ["docker_stop_container", "docker_restart_container", "docker_remove_container"] {
            let tool = try XCTUnwrap(toolManager.tool(named: name), "缺少工具 \(name)")
            XCTAssertEqual(tool.permissionRiskLevel(arguments: [:]), .high, "\(name) 必须是高风险")
            XCTAssertTrue(tool.requiresExplicitApproval(arguments: [:]), "\(name) 必须要求显式审批")
            XCTAssertEqual(tool.executionCapability, .serialSideEffect, "\(name) 必须串行执行")
        }
    }

    func testDockerToolsBelongToDockerPlugin() async throws {
        let kernel = try await makeKernel()
        let toolManager = try XCTUnwrap(kernel.resolveProvider((any ToolManagerProviding).self))
        let groups = toolManager.toolsGroupedByPlugin()
        let group = groups.first { $0.pluginID == "com.coffic.wharf.plugin.docker-manager" }
        let toolNames = group?.tools.map(\.name).sorted() ?? []
        XCTAssertEqual(
            toolNames,
            [
                "docker_container_logs",
                "docker_engine_info",
                "docker_list_containers",
                "docker_remove_container",
                "docker_restart_container",
                "docker_start_container",
                "docker_stop_container",
            ]
        )
    }
}

/// 只读实测：本机有 Docker Engine 时验证 socket 客户端端到端可用；没有则跳过。
final class DockerLiveEngineTests: XCTestCase {

    func testLiveEngineRoundTrip() async throws {
        let bridge = DockerBridge()
        let version: DockerEngineVersion
        do {
            version = try await bridge.engineVersion()
        } catch {
            throw XCTSkip("本机没有可用的 Docker Engine：\(error)")
        }
        XCTAssertFalse(version.version.isEmpty)

        let containers = try await bridge.listContainers(all: true)
        _ = containers

        if let running = containers.first(where: { $0.isRunning }) {
            let logs = try await bridge.containerLogs(container: running.id, tail: 5)
            XCTAssertFalse(logs.isEmpty || running.status.isEmpty)
        }
    }

    /// 写通道实测：对不存在的容器发 DELETE，确认引擎返回 404 且错误信息被解析出来。
    /// 不触碰任何真实容器。
    func testLiveWriteTransportReachesEngine() async throws {
        let bridge = DockerBridge()
        do {
            _ = try await bridge.engineVersion()
        } catch {
            throw XCTSkip("本机没有可用的 Docker Engine：\(error)")
        }

        do {
            try await bridge.removeContainer(
                id: "wharf-nonexistent-container",
                force: false,
                removeVolumes: false
            )
            XCTFail("删除不存在的容器应当失败")
        } catch let DockerClientError.badStatus(code, body) {
            XCTAssertEqual(code, 404)
            XCTAssertFalse(body.isEmpty, "应保留引擎返回的错误说明")
        }
    }
}

/// Engine 传输层解析：不依赖真实 Docker，用固定 payload 验证。
final class DockerEngineClientParsingTests: XCTestCase {

    func testMultiplexedLogFramesAreJoined() {
        var payload = Data()
        payload.append(Self.logFrame(stream: 1, text: "hello "))
        payload.append(Self.logFrame(stream: 2, text: "oops\n"))
        payload.append(Self.logFrame(stream: 1, text: "world\n"))
        XCTAssertEqual(DockerEngineClient.demultiplexLogs(payload), "hello oops\nworld\n")
    }

    func testRawTTYLogsPassThrough() {
        let raw = Data("2026-12-01 starting up\n".utf8)
        XCTAssertEqual(DockerEngineClient.demultiplexLogs(raw), "2026-12-01 starting up\n")
    }

    func testChunkedResponseIsDecoded() throws {
        let raw = Data("""
            HTTP/1.1 200 OK\r
            Content-Type: application/json\r
            Transfer-Encoding: chunked\r
            \r
            5\r
            hello\r
            6\r
             world\r
            0\r
            \r

            """.utf8)
        let response = try DockerEngineClient.parseHTTPResponse(raw)
        XCTAssertEqual(response.status, 200)
        XCTAssertEqual(String(decoding: response.body, as: UTF8.self), "hello world")
    }

    func testContentLengthResponseIsTrimmed() throws {
        let raw = Data("HTTP/1.1 201 Created\r\nContent-Length: 2\r\n\r\nOK".utf8)
        let response = try DockerEngineClient.parseHTTPResponse(raw)
        XCTAssertEqual(response.status, 201)
        XCTAssertEqual(String(decoding: response.body, as: UTF8.self), "OK")
    }

    func testEndpointCandidatesRespectDockerHost() {
        let paths = DockerEndpoint.candidateSocketPaths(
            environment: ["DOCKER_HOST": "unix:///tmp/custom.sock"],
            homeDirectory: URL(fileURLWithPath: "/Users/test")
        )
        XCTAssertEqual(paths.first, "/tmp/custom.sock")
        XCTAssertTrue(paths.contains("/var/run/docker.sock"))
        XCTAssertEqual(Set(paths).count, paths.count, "候选路径不应重复")
    }

    func testContainerSummaryDecodesDockerPayload() throws {
        let json = """
        [{
          "Id": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
          "Names": ["/web"],
          "Image": "nginx:latest",
          "State": "running",
          "Status": "Up 2 hours",
          "Created": 1700000000,
          "Ports": [{"IP": "0.0.0.0", "PrivatePort": 80, "PublicPort": 8080, "Type": "tcp"}],
          "Labels": {"com.example": "1"}
        }]
        """
        let containers = try JSONDecoder().decode([DockerContainerSummary].self, from: Data(json.utf8))
        let container = try XCTUnwrap(containers.first)
        XCTAssertEqual(container.displayName, "web")
        XCTAssertEqual(container.shortID, "0123456789ab")
        XCTAssertEqual(container.portsSummary, "8080->80/tcp")
        XCTAssertTrue(container.isRunning)
    }

    func testNoContentResponseIsAccepted() throws {
        let raw = Data("HTTP/1.1 204 No Content\r\nServer: Docker\r\n\r\n".utf8)
        let response = try DockerEngineClient.parseHTTPResponse(raw)
        XCTAssertEqual(response.status, 204)
        XCTAssertTrue(response.body.isEmpty)
    }

    func testDockerErrorBodyIsUnwrapped() {
        let body = #"{"message":"container is not running"}"#
        XCTAssertEqual(DockerEngineClient.extractDockerMessage(from: body), "container is not running")
        XCTAssertEqual(DockerEngineClient.extractDockerMessage(from: "plain text"), "plain text")
    }

    private static func logFrame(stream: UInt8, text: String) -> Data {
        let body = Data(text.utf8)
        var frame = Data([stream, 0, 0, 0])
        let length = UInt32(body.count)
        frame.append(contentsOf: [
            UInt8((length >> 24) & 0xFF),
            UInt8((length >> 16) & 0xFF),
            UInt8((length >> 8) & 0xFF),
            UInt8(length & 0xFF),
        ])
        frame.append(body)
        return frame
    }
}
