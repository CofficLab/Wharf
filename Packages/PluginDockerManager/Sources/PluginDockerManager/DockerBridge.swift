import Foundation

/// 本地 Docker Engine 的 socket 探测顺序。
///
/// `DOCKER_HOST` 优先；随后按常见路径依次尝试（Colima / OrbStack / Docker
/// Desktop 均会落到其中之一，`/var/run/docker.sock` 通常是一个指向当前
/// context 的符号链接）。
public enum DockerEndpoint {
    public static func candidateSocketPaths(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [String] {
        var paths: [String] = []
        if let host = environment["DOCKER_HOST"], host.hasPrefix("unix://") {
            paths.append(String(host.dropFirst("unix://".count)))
        }
        paths.append("/var/run/docker.sock")
        paths.append(homeDirectory.appendingPathComponent(".orbstack/run/docker.sock").path)
        paths.append(homeDirectory.appendingPathComponent(".docker/run/docker.sock").path)
        paths.append(homeDirectory.appendingPathComponent(".colima/default/docker.sock").path)

        var seen = Set<String>()
        return paths.filter { seen.insert($0).inserted }
    }
}

/// 进程内共享的 Engine 连接入口：缓存探测成功的客户端，失败时重新探测。
public actor DockerBridge {
    public static let shared = DockerBridge()

    private var cachedClient: DockerEngineClient?

    public init() {}

    public func reset() {
        cachedClient = nil
    }

    /// 当前已连接的 socket 路径（未探测成功时为 nil）。
    public func endpointPath() -> String? {
        cachedClient?.socketPath
    }

    public func client() async throws -> DockerEngineClient {
        if let cachedClient {
            return cachedClient
        }
        for path in DockerEndpoint.candidateSocketPaths() {
            let candidate = DockerEngineClient(socketPath: path)
            if await candidate.ping() {
                cachedClient = candidate
                return candidate
            }
        }
        throw DockerClientError.noEngine
    }

    private func withClient<T>(_ body: (DockerEngineClient) async throws -> T) async throws -> T {
        let firstClient = try await client()
        do {
            return try await body(firstClient)
        } catch {
            reset()
            let retryClient = try await client()
            return try await body(retryClient)
        }
    }

    public func engineVersion() async throws -> DockerEngineVersion {
        try await withClient { try await $0.fetchVersion() }
    }

    public func listContainers(all: Bool) async throws -> [DockerContainerSummary] {
        try await withClient { try await $0.listContainers(all: all) }
    }

    public func containerLogs(container: String, tail: Int) async throws -> String {
        try await withClient { try await $0.containerLogs(container: container, tail: tail) }
    }

    public func startContainer(id: String) async throws {
        try await withClient { try await $0.startContainer(id) }
    }

    public func stopContainer(id: String, timeoutSeconds: Int) async throws {
        try await withClient { try await $0.stopContainer(id, timeoutSeconds: timeoutSeconds) }
    }

    public func restartContainer(id: String, timeoutSeconds: Int) async throws {
        try await withClient { try await $0.restartContainer(id, timeoutSeconds: timeoutSeconds) }
    }

    public func removeContainer(id: String, force: Bool, removeVolumes: Bool) async throws {
        try await withClient {
            try await $0.removeContainer(id, force: force, removeVolumes: removeVolumes)
        }
    }

    /// 允许用短 ID、完整 ID 或容器名定位容器。
    public func findContainer(matching query: String) async throws -> DockerContainerSummary {
        let containers = try await listContainers(all: true)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = containers.first(where: {
            $0.displayName == trimmed || $0.id == trimmed
        }) {
            return exact
        }
        if let prefixed = containers.first(where: { $0.id.hasPrefix(trimmed) }) {
            return prefixed
        }
        if let partial = containers.first(where: { $0.displayName.localizedCaseInsensitiveContains(trimmed) }) {
            return partial
        }
        throw DockerClientError.malformedResponse("找不到容器：\(trimmed)")
    }
}
