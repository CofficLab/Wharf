import Foundation
import KitAgentTool

enum DockerLifecycleSupport {
    static func resolveContainer(
        _ arguments: [String: ToolArgument],
        toolName: String
    ) async throws -> DockerContainerSummary {
        guard let query = ToolArgumentReader.string(arguments["container"]), !query.isEmpty else {
            throw ToolExecutionError.executionFailed(toolName: toolName, reason: "缺少 container 参数")
        }
        do {
            return try await DockerBridge.shared.findContainer(matching: query)
        } catch {
            throw failure(toolName: toolName, error: error)
        }
    }

    static func failure(toolName: String, error: Error) -> ToolExecutionError {
        if let dockerError = error as? DockerClientError {
            switch dockerError {
            case .noEngine:
                return .executionFailed(
                    toolName: toolName,
                    reason: "没有可用的 Docker Engine，请确认 OrbStack / Docker Desktop 已启动。"
                )
            case let .badStatus(code, body):
                let detail = body.isEmpty ? "HTTP \(code)" : "HTTP \(code)：\(body)"
                return .executionFailed(toolName: toolName, reason: detail)
            default:
                return .executionFailed(toolName: toolName, reason: dockerError.localizedDescription)
            }
        }
        return .executionFailed(toolName: toolName, reason: error.localizedDescription)
    }

    /// 动作完成后重新查一次状态，让模型能确认结果。
    static func report(action: String, before: DockerContainerSummary) async -> String {
        let current = try? await DockerBridge.shared.listContainers(all: true)
            .first(where: { $0.id == before.id })

        var lines = [
            "已完成：\(action) `\(before.displayName)`",
            "",
            "- 容器：`\(before.displayName)` (\(before.shortID))",
            "- 镜像：`\(before.image)`",
        ]
        if let current {
            lines.append("- 当前状态：\(current.state)")
            if !current.status.isEmpty {
                lines.append("- 状态详情：\(current.status)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

public struct DockerStartContainerTool: SuperAgentTool, @unchecked Sendable {
    public let name = "docker_start_container"

    public init() {}

    public func description(for language: LanguagePreference) -> String {
        switch language {
        case .chinese:
            return """
            启动一个已停止的容器（等价于 docker start）。
            `container` 可以用容器名、完整 ID 或短 ID；不确定名字时先调用 docker_list_containers。
            启动会占用容器配置的端口，属于对用户环境的改动；只在用户明确要求时调用。
            """
        case .english:
            return """
            Start a stopped container (equivalent to docker start).
            `container` accepts a name, full ID or short ID; call docker_list_containers first if unsure.
            Starting binds the container's configured ports, so only do this when the user asked for it.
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
            ],
            "required": ["container"],
        ]
    }

    public func displayDescription(for arguments: [String: ToolArgument]) -> String {
        let container = ToolArgumentReader.string(arguments["container"]) ?? "?"
        return "启动容器 \(container)"
    }

    public func permissionRiskLevel(arguments: [String: ToolArgument]) -> CommandRiskLevel {
        .medium
    }

    public func execute(arguments: [String: ToolArgument]) async throws -> String {
        let container = try await DockerLifecycleSupport.resolveContainer(arguments, toolName: name)
        do {
            try await DockerBridge.shared.startContainer(id: container.id)
        } catch {
            throw DockerLifecycleSupport.failure(toolName: name, error: error)
        }
        return await DockerLifecycleSupport.report(action: "启动", before: container)
    }
}

public struct DockerStopContainerTool: SuperAgentTool, @unchecked Sendable {
    public let name = "docker_stop_container"

    public init() {}

    public func description(for language: LanguagePreference) -> String {
        switch language {
        case .chinese:
            return """
            停止一个运行中的容器（等价于 docker stop）。
            `container` 可以用容器名、完整 ID 或短 ID。
            参数：
            - container：容器名或 ID（必填）
            - timeout：等待优雅退出的秒数（可选，默认 10，上限 120）
            停止会中断容器内正在运行的服务，调用前先确认用户确实要停它。
            """
        case .english:
            return """
            Stop a running container (equivalent to docker stop).
            `container` accepts a name, full ID or short ID.
            Parameters:
            - container: container name or ID (required)
            - timeout: graceful shutdown seconds (optional, default 10, max 120)
            Stopping interrupts the service inside the container; confirm the user's intent first.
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
                "timeout": [
                    "type": "integer",
                    "description": language.isChinese ? "优雅退出等待秒数（默认 10，上限 120）" : "Graceful shutdown seconds (default 10, max 120)",
                    "minimum": 0,
                    "maximum": 120,
                ],
            ],
            "required": ["container"],
        ]
    }

    public func displayDescription(for arguments: [String: ToolArgument]) -> String {
        let container = ToolArgumentReader.string(arguments["container"]) ?? "?"
        return "停止容器 \(container)"
    }

    public func permissionRiskLevel(arguments: [String: ToolArgument]) -> CommandRiskLevel {
        .high
    }

    public func requiresExplicitApproval(arguments: [String: ToolArgument]) -> Bool {
        true
    }

    public func execute(arguments: [String: ToolArgument]) async throws -> String {
        let container = try await DockerLifecycleSupport.resolveContainer(arguments, toolName: name)
        let timeout = min(max(ToolArgumentReader.int(arguments["timeout"]) ?? 10, 0), 120)
        do {
            try await DockerBridge.shared.stopContainer(id: container.id, timeoutSeconds: timeout)
        } catch {
            throw DockerLifecycleSupport.failure(toolName: name, error: error)
        }
        return await DockerLifecycleSupport.report(action: "停止", before: container)
    }
}

public struct DockerRestartContainerTool: SuperAgentTool, @unchecked Sendable {
    public let name = "docker_restart_container"

    public init() {}

    public func description(for language: LanguagePreference) -> String {
        switch language {
        case .chinese:
            return """
            重启一个容器（等价于 docker restart，先 stop 再 start）。
            `container` 可以用容器名、完整 ID 或短 ID。
            参数：
            - container：容器名或 ID（必填）
            - timeout：停止阶段等待优雅退出的秒数（可选，默认 10，上限 120）
            重启会短暂中断服务，调用前先确认用户确实要重启它。
            """
        case .english:
            return """
            Restart a container (equivalent to docker restart: stop then start).
            `container` accepts a name, full ID or short ID.
            Parameters:
            - container: container name or ID (required)
            - timeout: graceful shutdown seconds for the stop phase (optional, default 10, max 120)
            Restarting briefly interrupts the service; confirm the user's intent first.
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
                "timeout": [
                    "type": "integer",
                    "description": language.isChinese ? "优雅退出等待秒数（默认 10，上限 120）" : "Graceful shutdown seconds (default 10, max 120)",
                    "minimum": 0,
                    "maximum": 120,
                ],
            ],
            "required": ["container"],
        ]
    }

    public func displayDescription(for arguments: [String: ToolArgument]) -> String {
        let container = ToolArgumentReader.string(arguments["container"]) ?? "?"
        return "重启容器 \(container)"
    }

    public func permissionRiskLevel(arguments: [String: ToolArgument]) -> CommandRiskLevel {
        .high
    }

    public func requiresExplicitApproval(arguments: [String: ToolArgument]) -> Bool {
        true
    }

    public func execute(arguments: [String: ToolArgument]) async throws -> String {
        let container = try await DockerLifecycleSupport.resolveContainer(arguments, toolName: name)
        let timeout = min(max(ToolArgumentReader.int(arguments["timeout"]) ?? 10, 0), 120)
        do {
            try await DockerBridge.shared.restartContainer(id: container.id, timeoutSeconds: timeout)
        } catch {
            throw DockerLifecycleSupport.failure(toolName: name, error: error)
        }
        return await DockerLifecycleSupport.report(action: "重启", before: container)
    }
}

public struct DockerRemoveContainerTool: SuperAgentTool, @unchecked Sendable {
    public let name = "docker_remove_container"

    public init() {}

    public func description(for language: LanguagePreference) -> String {
        switch language {
        case .chinese:
            return """
            删除一个容器（等价于 docker rm）。容器文件层会被删除，已经无法撤销。
            `container` 可以用容器名、完整 ID 或短 ID。
            参数：
            - container：容器名或 ID（必填）
            - force：运行中的容器是否强制停止并删除（可选，默认 false；为 false 时运行中的容器会报错）
            - volumes：是否同时删除匿名卷（可选，默认 false）
            只在用户明确说出「删除 / 移除」时调用；如果只是想让服务停下来，用 docker_stop_container。
            """
        case .english:
            return """
            Remove a container (equivalent to docker rm). The container filesystem is deleted and cannot be undone.
            `container` accepts a name, full ID or short ID.
            Parameters:
            - container: container name or ID (required)
            - force: force-stop and remove a running container (optional, default false; running containers error when false)
            - volumes: also remove anonymous volumes (optional, default false)
            Only call when the user explicitly asked to remove; use docker_stop_container to just stop a service.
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
                "force": [
                    "type": "boolean",
                    "description": language.isChinese ? "强制停止并删除运行中的容器（默认 false）" : "Force-stop and remove a running container (default false)",
                ],
                "volumes": [
                    "type": "boolean",
                    "description": language.isChinese ? "同时删除匿名卷（默认 false）" : "Also remove anonymous volumes (default false)",
                ],
            ],
            "required": ["container"],
        ]
    }

    public func displayDescription(for arguments: [String: ToolArgument]) -> String {
        let container = ToolArgumentReader.string(arguments["container"]) ?? "?"
        return "删除容器 \(container)"
    }

    public func permissionRiskLevel(arguments: [String: ToolArgument]) -> CommandRiskLevel {
        .high
    }

    public func requiresExplicitApproval(arguments: [String: ToolArgument]) -> Bool {
        true
    }

    public func execute(arguments: [String: ToolArgument]) async throws -> String {
        let container = try await DockerLifecycleSupport.resolveContainer(arguments, toolName: name)
        let force = ToolArgumentReader.bool(arguments["force"], default: false)
        let volumes = ToolArgumentReader.bool(arguments["volumes"], default: false)
        do {
            try await DockerBridge.shared.removeContainer(
                id: container.id,
                force: force,
                removeVolumes: volumes
            )
        } catch let DockerClientError.badStatus(code, body) where code == 409 {
            throw ToolExecutionError.executionFailed(
                toolName: name,
                reason: "容器仍在运行，不能直接删除：\(body)。先调用 docker_stop_container 停止，或设置 force=true。"
            )
        } catch {
            throw DockerLifecycleSupport.failure(toolName: name, error: error)
        }

        var lines = [
            "已完成：删除 `\(container.displayName)`",
            "",
            "- 容器：`\(container.displayName)` (\(container.shortID))",
            "- 镜像：`\(container.image)`",
        ]
        if force {
            lines.append("- 已强制删除（运行中状态未保留）")
        }
        if volumes {
            lines.append("- 已同时删除匿名卷")
        }
        return lines.joined(separator: "\n")
    }
}
