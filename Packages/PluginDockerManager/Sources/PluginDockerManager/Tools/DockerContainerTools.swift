import Foundation
import KitAgentTool

/// 读取容器最近日志（非 follow），用于排查启动失败、崩溃等问题。
public struct DockerContainerLogsTool: SuperAgentTool, @unchecked Sendable {
    public let name = "docker_container_logs"

    public init() {}

    public func description(for language: LanguagePreference) -> String {
        switch language {
        case .chinese:
            return """
            读取某个容器最近的日志输出（stdout + stderr）。
            `container` 可以用容器名、完整 ID 或短 ID；不确定名字时先调用 docker_list_containers。
            参数：
            - container：容器名或 ID（必填）
            - tail：返回最近多少行（可选，默认 200，上限 500）
            """
        case .english:
            return """
            Read recent stdout/stderr logs of a container.
            `container` accepts a name, full ID or short ID; call docker_list_containers first if unsure.
            Parameters:
            - container: container name or ID (required)
            - tail: number of trailing lines (optional, default 200, max 500)
            """
        }
    }

    public func inputSchema(for language: LanguagePreference) -> [String: Any] {
        [
            "type": "object",
            "properties": [
                "container": [
                    "type": "string",
                    "description": language.isChinese ? "容器名、完整 ID 或短 ID" : "Container name, full ID or short ID",
                ],
                "tail": [
                    "type": "integer",
                    "description": language.isChinese ? "最近多少行（默认 200，上限 500）" : "Trailing lines (default 200, max 500)",
                    "minimum": 1,
                    "maximum": 500,
                ],
            ],
            "required": ["container"],
        ]
    }

    public func displayDescription(for arguments: [String: ToolArgument]) -> String {
        let container = ToolArgumentReader.string(arguments["container"]) ?? "?"
        return "读取容器日志 \(container)"
    }

    public func permissionRiskLevel(arguments: [String: ToolArgument]) -> CommandRiskLevel {
        .safe
    }

    public var executionCapability: ToolExecutionCapability { .parallelReadOnly }

    public func execute(arguments: [String: ToolArgument]) async throws -> String {
        guard let query = ToolArgumentReader.string(arguments["container"]), !query.isEmpty else {
            throw ToolExecutionError.executionFailed(
                toolName: name,
                reason: "缺少 container 参数"
            )
        }
        let tail = min(max(ToolArgumentReader.int(arguments["tail"]) ?? 200, 1), 500)
        let container = try await DockerBridge.shared.findContainer(matching: query)
        let logs = try await DockerBridge.shared.containerLogs(container: container.id, tail: tail)

        var lines: [String] = [
            "# \(container.displayName) 最近 \(tail) 行日志",
            "",
            "- 状态：\(container.status)",
            "- 镜像：`\(container.image)`",
            "",
            "```text",
            logs.isEmpty ? "（没有日志输出）" : truncate(logs, limit: 20_000),
            "```",
        ]
        if logs.count > 20_000 {
            lines.append("")
            lines.append("（日志已截断，可用更小的 tail 重试）")
        }
        return lines.joined(separator: "\n")
    }

    private func truncate(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.suffix(limit))
    }
}

/// 引擎概况：版本、容器数量。适合「Docker 是否可用 / 版本多少」类问题。
public struct DockerEngineInfoTool: SuperAgentTool, @unchecked Sendable {
    public let name = "docker_engine_info"

    public init() {}

    public func description(for language: LanguagePreference) -> String {
        switch language {
        case .chinese:
            return "读取本机 Docker Engine 的版本、API 版本与容器数量概况。"
        case .english:
            return "Read the local Docker Engine version, API version and container counts."
        }
    }

    public func inputSchema(for language: LanguagePreference) -> [String: Any] {
        ["type": "object", "properties": [:], "required": []]
    }

    public func displayDescription(for arguments: [String: ToolArgument]) -> String {
        "查看 Docker Engine 概况"
    }

    public func permissionRiskLevel(arguments: [String: ToolArgument]) -> CommandRiskLevel {
        .safe
    }

    public var executionCapability: ToolExecutionCapability { .parallelReadOnly }

    public func execute(arguments: [String: ToolArgument]) async throws -> String {
        let version = try await DockerBridge.shared.engineVersion()
        let containers = try await DockerBridge.shared.listContainers(all: true)
        let endpoint = await DockerBridge.shared.endpointPath()
        let running = containers.filter(\.isRunning).count

        return """
        # Docker Engine
        - 版本：\(version.version)（API \(version.apiVersion)）
        - 平台：\(version.os)/\(version.arch)
        - Socket：`\(endpoint ?? "未知")`
        - 容器：共 \(containers.count) 个，运行中 \(running) 个
        """
    }
}
