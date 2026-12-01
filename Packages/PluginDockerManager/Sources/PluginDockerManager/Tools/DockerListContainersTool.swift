import Foundation
import KitAgentTool

/// 列出本机 Docker 容器（运行中/全部），供模型回答「有哪些容器」类问题。
public struct DockerListContainersTool: SuperAgentTool, @unchecked Sendable {
    public let name = "docker_list_containers"

    public init() {}

    public func description(for language: LanguagePreference) -> String {
        switch language {
        case .chinese:
            return """
            列出本机 Docker Engine 上的容器（名称、ID、镜像、状态、端口、最近状态）。
            回答容器相关问题前先调用本工具，不要凭记忆臆测。
            参数：
            - all：是否包含已停止的容器（可选，默认 true）
            """
        case .english:
            return """
            List containers on the local Docker Engine (name, ID, image, state, ports, status).
            Always call this before answering container questions instead of guessing.
            Parameters:
            - all: include stopped containers (optional, default true)
            """
        }
    }

    public func inputSchema(for language: LanguagePreference) -> [String: Any] {
        [
            "type": "object",
            "properties": [
                "all": [
                    "type": "boolean",
                    "description": language.isChinese ? "是否包含已停止的容器（默认 true）" : "Include stopped containers (default true)",
                ],
            ],
            "required": [],
        ]
    }

    public func displayDescription(for arguments: [String: ToolArgument]) -> String {
        let all = ToolArgumentReader.bool(arguments["all"], default: true)
        return all ? "查看全部 Docker 容器" : "查看运行中的 Docker 容器"
    }

    public func permissionRiskLevel(arguments: [String: ToolArgument]) -> CommandRiskLevel {
        .safe
    }

    public var executionCapability: ToolExecutionCapability { .parallelReadOnly }

    public func execute(arguments: [String: ToolArgument]) async throws -> String {
        let all = ToolArgumentReader.bool(arguments["all"], default: true)
        let containers = try await DockerBridge.shared.listContainers(all: all)
        let version = try? await DockerBridge.shared.engineVersion()
        let endpoint = await DockerBridge.shared.endpointPath()

        var lines: [String] = []
        let running = containers.filter(\.isRunning).count
        var title = "# Docker 容器（\(containers.count) 个"
        if all {
            title += "，运行中 \(running)"
        }
        title += "）"
        lines.append(title)
        if let version, let endpoint {
            lines.append("")
            lines.append("Engine \(version.version)（API \(version.apiVersion), \(version.os)/\(version.arch)）@ `\(endpoint)`")
        }
        lines.append("")

        if containers.isEmpty {
            lines.append("（没有容器）")
        } else {
            let sorted = containers.sorted { lhs, rhs in
                if lhs.isRunning != rhs.isRunning { return lhs.isRunning }
                return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
            }
            for container in sorted {
                lines.append(DockerToolFormatting.containerLine(container))
            }
        }
        return lines.joined(separator: "\n")
    }
}
