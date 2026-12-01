import KernelCore
import ProviderActivityBar
import ProviderAgentRules
import ProviderChatSection
import ProviderContentView
import ProviderRailView
import ProviderRootView
import ProviderToolManager
import SwiftUI

/// Docker 工作台插件：ActivityBar 入口 + Rail 容器列表 + 主内容详情，
/// 右侧沿用宿主的对话尾栏，只读工具让 LLM 直接查询本机 Engine。
@MainActor
public final class DockerManagerPlugin: SuperPlugin {
    public let id = "com.coffic.wharf.plugin.docker-manager"
    public let order = 100

    public let metadata = PluginMetadata(
        id: "com.coffic.wharf.plugin.docker-manager",
        name: "Docker",
        description: "Browse local Docker containers and let the agent inspect them.",
        version: "0.1.0",
        category: .project,
        stage: .stable,
        policy: .alwaysOn
    )

    public static let activityBarItemID = "com.coffic.wharf.plugin.docker-manager.entry"
    public static let railTabID = "com.coffic.wharf.plugin.docker-manager.sidebar"

    private var model: DockerWorkbenchModel?
    private weak var activityBar: (any ActivityBarProviding)?

    public init() {}

    public func onBoot(kernel: KernelCoreContainer) throws {
        let model = DockerWorkbenchModel()
        self.model = model

        let railView = kernel.resolveProvider((any RailViewProviding).self)
        railView?.addTabs([
            RailTabItem(
                id: Self.railTabID,
                category: .project,
                title: "容器",
                systemImage: "shippingbox",
                order: order
            ) { [weak self] in
                DockerContainersListView(model: model) { containerID in
                    model.select(containerID)
                    self?.activityBar?.activateItem(id: Self.activityBarItemID)
                }
            },
        ])

        let activityBar = kernel.resolveProvider((any ActivityBarProviding).self)
        self.activityBar = activityBar
        activityBar?.addItems([
            ActivityBarItem(
                id: Self.activityBarItemID,
                title: "Docker",
                systemImage: "shippingbox",
                order: order,
                ownerPluginID: id
            ) { [weak self] state in
                guard let self, let model = self.model else { return }
                switch state {
                case .activated:
                    self.activate(model: model, kernel: kernel)
                case .deactivated:
                    self.deactivate(kernel: kernel)
                }
            },
        ])

        registerAgentCapabilities(kernel: kernel)
    }

    public func onReady(kernel: KernelCoreContainer) throws {
        activityBar?.activateItem(id: Self.activityBarItemID)
    }

    public func onShutdown(kernel: KernelCoreContainer) throws {
        model?.stopAutoRefresh()
        kernel.resolveProvider((any ActivityBarProviding).self)?
            .removeItems(ids: [Self.activityBarItemID])
        kernel.resolveProvider((any RailViewProviding).self)?
            .removeTabs(ids: [Self.railTabID])
        let toolManager = kernel.resolveProvider((any ToolManagerProviding).self)
        for toolName in [
            "docker_list_containers",
            "docker_container_logs",
            "docker_engine_info",
            "docker_start_container",
            "docker_stop_container",
            "docker_restart_container",
            "docker_remove_container",
        ] {
            toolManager?.remove(id: toolName)
        }
        kernel.resolveProvider((any AgentRuleProviding).self)?
            .removeProvider(providerID: id)
        kernel.resolveProvider((any ContentViewProviding).self)?.setContentView(nil)
        kernel.resolveProvider((any ChatSectionProviding).self)?.setVisible(true)
        kernel.resolveProvider((any RootViewProviding).self)?.setContentHeaderViewHidden(false)
        model = nil
    }

    // MARK: - Agent tools

    private func registerAgentCapabilities(kernel: KernelCoreContainer) {
        if let toolManager = kernel.resolveProvider((any ToolManagerProviding).self) {
            toolManager.add(DockerListContainersTool(), pluginID: id)
            toolManager.add(DockerContainerLogsTool(), pluginID: id)
            toolManager.add(DockerEngineInfoTool(), pluginID: id)
            toolManager.add(DockerStartContainerTool(), pluginID: id)
            toolManager.add(DockerStopContainerTool(), pluginID: id)
            toolManager.add(DockerRestartContainerTool(), pluginID: id)
            toolManager.add(DockerRemoveContainerTool(), pluginID: id)
        }

        kernel.resolveProvider((any AgentRuleProviding).self)?
            .addProvider(DockerAgentRules(providerID: id))
    }

    // MARK: - Activation

    private func activate(model: DockerWorkbenchModel, kernel: KernelCoreContainer) {
        let contentView = kernel.resolveProvider((any ContentViewProviding).self)
        let chat = kernel.resolveProvider((any ChatSectionProviding).self)
        let rootView = kernel.resolveProvider((any RootViewProviding).self)
        let railView = kernel.resolveProvider((any RailViewProviding).self)

        chat?.setVisible(true)
        chat?.setContextActive(true)
        chat?.setActiveContext(.defaultChat)
        chat?.activateWidthProfile(
            ownerID: id,
            recommended: ChatSectionWidth(minWidth: 300, idealWidth: 380, maxWidth: .infinity),
            store: nil
        )
        rootView?.setContentHeaderViewHidden(true)
        railView?.setVisibleCategories([.project])
        railView?.setVisibleTabID(Self.railTabID)
        rootView?.setRailViewVisible(railView?.hasVisibleTabs ?? false)
        contentView?.setContentView(AnyView(DockerWorkspaceView(model: model)))

        model.startAutoRefresh()
        if model.containers.isEmpty {
            Task { await model.refresh() }
        }
    }

    private func deactivate(kernel: KernelCoreContainer) {
        let contentView = kernel.resolveProvider((any ContentViewProviding).self)
        let chat = kernel.resolveProvider((any ChatSectionProviding).self)
        let rootView = kernel.resolveProvider((any RootViewProviding).self)
        let railView = kernel.resolveProvider((any RailViewProviding).self)

        model?.stopAutoRefresh()
        contentView?.setContentView(nil)
        chat?.deactivateWidthProfile(ownerID: id)
        chat?.setVisible(true)
        rootView?.setContentHeaderViewHidden(false)
        railView?.setVisibleCategories(Set(RailViewCategory.allCases))
        rootView?.setRailViewVisible(railView?.hasVisibleTabs ?? false)
    }
}
