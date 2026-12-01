import Foundation
import ProviderAgentRules

/// 贡献给 Agent 的 Docker 使用规则。
struct DockerAgentRules: AgentRuleContributing {
    let providerID: String

    var allRules: [AgentRuleDefinition] {
        [
            AgentRuleDefinition(
                id: "\(providerID).docker-context",
                title: "Wharf 与 Docker",
                description: "用户在 Wharf 中管理本机 Docker 时的约定。",
                content: """
                你正在 Wharf 这个 Docker 工作台里与用户对话，界面左侧是容器列表，右侧是这段对话。

                - 回答任何容器 / 镜像 / 状态相关问题时，先调用 docker_list_containers 获取真实数据；涉及日志时调用 docker_container_logs。
                - 不要编造容器名、端口或状态；工具返回什么就基于什么回答。
                - 修改容器状态用这些工具：docker_start_container、docker_stop_container、docker_restart_container、docker_remove_container。执行后以工具返回的「当前状态」为准，不要凭记忆描述。
                - 删除（docker_remove_container）不可撤销；用户只说「停掉 / 关掉」时用 docker_stop_container，不要升级成删除。要删除运行中的容器时，先说明会中断它，只有用户确认删除后才带 force=true。
                - 停止 / 重启 / 删除被用户拒绝或工具报错后，如实转述原因，不要换个说法重试。
                - 分析日志时先概括关键错误与出现时间，再给可能的原因和下一步排查建议。
                """
            ),
        ]
    }
}
