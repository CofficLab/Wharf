import Combine
import Foundation

/// Docker 工作区的 UI 状态：容器列表、选中项、日志与引擎信息。
@MainActor
public final class DockerWorkbenchModel: ObservableObject {
    @Published public private(set) var endpointPath: String?
    @Published public private(set) var engineVersion: DockerEngineVersion?
    @Published public private(set) var containers: [DockerContainerSummary] = []
    @Published public private(set) var lastRefreshed: Date?
    @Published public private(set) var isLoading = false
    @Published public private(set) var errorMessage: String?

    @Published public private(set) var selectedContainerID: String?
    @Published public private(set) var logs: String = ""
    @Published public private(set) var isLoadingLogs = false
    @Published public private(set) var logsError: String?

    @Published public var searchText: String = ""

    private var autoRefreshTask: Task<Void, Never>?
    private var refreshToken = 0
    private var logsToken = 0

    public init() {}

    // MARK: - Derived state

    public var visibleContainers: [DockerContainerSummary] {
        let term = searchText.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return containers }
        return containers.filter { container in
            container.displayName.localizedCaseInsensitiveContains(term)
                || container.image.localizedCaseInsensitiveContains(term)
                || container.id.hasPrefix(term)
                || container.state.localizedCaseInsensitiveContains(term)
        }
    }

    public var selectedContainer: DockerContainerSummary? {
        guard let selectedContainerID else { return nil }
        return containers.first { $0.id == selectedContainerID }
    }

    public var runningCount: Int {
        containers.filter(\.isRunning).count
    }

    // MARK: - Actions

    public func startAutoRefresh(interval: Duration = .seconds(5)) {
        guard autoRefreshTask == nil else { return }
        autoRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: interval)
            }
        }
    }

    public func stopAutoRefresh() {
        autoRefreshTask?.cancel()
        autoRefreshTask = nil
    }

    public func refresh() async {
        refreshToken += 1
        let token = refreshToken
        isLoading = containers.isEmpty

        do {
            let version = try await DockerBridge.shared.engineVersion()
            let list = try await DockerBridge.shared.listContainers(all: true)
            let endpoint = await DockerBridge.shared.endpointPath()
            guard token == refreshToken else { return }

            engineVersion = version
            containers = list
            endpointPath = endpoint
            lastRefreshed = Date()
            errorMessage = nil
            if isLoading { isLoading = false }

            if let selectedContainerID, !list.contains(where: { $0.id == selectedContainerID }) {
                self.selectedContainerID = nil
                logs = ""
                logsError = nil
            }
        } catch {
            guard token == refreshToken else { return }
            isLoading = false
            containers = []
            engineVersion = nil
            errorMessage = Self.describe(error)
        }
    }

    public func select(_ containerID: String) {
        guard selectedContainerID != containerID || logs.isEmpty else { return }
        selectedContainerID = containerID
        logs = ""
        logsError = nil
        loadLogs(for: containerID)
    }

    public func reloadSelectedLogs() {
        guard let selectedContainerID else { return }
        loadLogs(for: selectedContainerID)
    }

    private func loadLogs(for containerID: String) {
        logsToken += 1
        let token = logsToken
        isLoadingLogs = true

        Task { [weak self] in
            do {
                let text = try await DockerBridge.shared.containerLogs(container: containerID, tail: 400)
                guard let self, token == self.logsToken else { return }
                self.logs = text.isEmpty ? "（没有日志输出）" : text
                self.logsError = nil
                self.isLoadingLogs = false
            } catch {
                guard let self, token == self.logsToken else { return }
                self.logs = ""
                self.logsError = Self.describe(error)
                self.isLoadingLogs = false
            }
        }
    }

    static func describe(_ error: Error) -> String {
        if let dockerError = error as? DockerClientError {
            switch dockerError {
            case .noEngine:
                return "没有找到 Docker Engine。请先启动 OrbStack / Docker Desktop / Colima，或设置 DOCKER_HOST。"
            default:
                return dockerError.localizedDescription
            }
        }
        return error.localizedDescription
    }
}
