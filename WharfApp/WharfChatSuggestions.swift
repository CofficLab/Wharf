import Foundation
import ProviderPromptSuggestion

/// Wharf 聊天空态里的示例提示。
///
/// 点击后直接发送到当前会话（没有会话时自动新建）。提示只描述意图，
/// 真实数据由 `docker_list_containers` / `docker_container_logs` 等工具获取。
@MainActor
enum WharfChatSuggestions {

    static func register(on provider: any PromptSuggestionProviding) {
        for suggestion in all {
            provider.register(suggestion)
        }
    }

    private static var all: [PromptSuggestion] {
        [
            PromptSuggestion(
                id: "com.coffic.wharf.suggestion.overview",
                title: "现在有什么在跑？",
                prompt: "列出当前的全部容器，按运行中 / 已停止分开，说明每个容器的用途和对外端口。",
                order: 10,
                systemImage: "shippingbox"
            ),
            PromptSuggestion(
                id: "com.coffic.wharf.suggestion.unhealthy",
                title: "谁出问题了？",
                prompt: "检查所有容器的状态和最近日志，找出异常（已退出、反复重启、持续报错）的容器，并给出排查建议。",
                order: 20,
                systemImage: "exclamationmark.triangle"
            ),
            PromptSuggestion(
                id: "com.coffic.wharf.suggestion.logs",
                title: "分析最近日志",
                prompt: "读取我当前选中容器的最近日志，概括关键事件和错误，指出可能的原因。",
                order: 30,
                systemImage: "text.alignleft"
            ),
            PromptSuggestion(
                id: "com.coffic.wharf.suggestion.ports",
                title: "端口都给了谁？",
                prompt: "列出所有对外暴露端口的容器，说明每个端口映射到了哪个容器和服务。",
                order: 40,
                systemImage: "network"
            ),
        ]
    }
}
