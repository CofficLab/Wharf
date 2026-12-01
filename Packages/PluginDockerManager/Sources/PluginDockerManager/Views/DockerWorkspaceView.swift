import SwiftUI

/// 主内容区：选中容器的概况与最近日志。
public struct DockerWorkspaceView: View {
    @ObservedObject private var model: DockerWorkbenchModel

    public init(model: DockerWorkbenchModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .accessibilityIdentifier("wharf.docker.workspace")
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Group {
                if let container = model.selectedContainer {
                    Circle()
                        .fill(DockerStatusStyle.color(for: container.state))
                        .frame(width: 8, height: 8)
                    Text(container.displayName)
                        .font(.headline)
                } else {
                    Image(systemName: "shippingbox")
                        .foregroundStyle(.secondary)
                    Text("Docker")
                        .font(.headline)
                }
            }
            Spacer()
            if model.isLoadingLogs {
                ProgressView()
                    .controlSize(.small)
            }
            Button {
                model.reloadSelectedLogs()
            } label: {
                Label("刷新日志", systemImage: "text.append")
            }
            .buttonStyle(.borderless)
            .disabled(model.selectedContainerID == nil)
            .help("重新读取最近日志")
            Button {
                Task { await model.refresh() }
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("刷新容器列表")
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(.bar)
    }

    @ViewBuilder
    private var content: some View {
        if let error = model.errorMessage, model.containers.isEmpty {
            engineUnavailable(error)
        } else if let container = model.selectedContainer {
            containerDetail(container)
        } else {
            selectionHint
        }
    }

    private func containerDetail(_ container: DockerContainerSummary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            infoSection(container)
            Divider()
            logsSection
        }
    }

    private func infoSection(_ container: DockerContainerSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                stateBadge(container)
                Text(container.status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 24) {
                infoItem("镜像", container.image)
                infoItem("容器 ID", container.shortID)
                infoItem("创建时间", DockerDateStyle.format(container.createdAt))
                if !container.portsSummary.isEmpty {
                    infoItem("端口", container.portsSummary)
                }
            }
            if let engine = model.engineVersion {
                Text("Engine \(engine.version) · API \(engine.apiVersion)\(model.endpointPath.map { " · \($0)" } ?? "")")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stateBadge(_ container: DockerContainerSummary) -> some View {
        Text(container.state)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(
                Capsule().fill(DockerStatusStyle.color(for: container.state).opacity(0.15))
            )
            .foregroundStyle(DockerStatusStyle.color(for: container.state))
    }

    private func infoItem(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private var logsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("最近日志")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("tail 400")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)

            if let logsError = model.logsError {
                Text(logsError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }

            ScrollView([.vertical, .horizontal]) {
                Text(model.logs.isEmpty ? (model.isLoadingLogs ? "正在读取日志…" : "（没有日志输出）") : model.logs)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
            }
            .background(Color(nsColor: .underPageBackgroundColor).opacity(0.5))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var selectionHint: some View {
        VStack(spacing: 14) {
            Image(systemName: "shippingbox")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
            Text("选择一个容器")
                .font(.title3.weight(.medium))
            Text("左侧列出了本机全部容器；点选后在这里查看概况与日志，\n也可以在右侧对话框里直接问 LLM。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func engineUnavailable(_ error: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.orange)
            Text("没有找到可用的 Docker Engine")
                .font(.title3.weight(.medium))
            Text(error)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            Text("Wharf 会依次尝试 DOCKER_HOST、/var/run/docker.sock、\nOrbStack、Docker Desktop 与 Colima 的默认 socket。")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
            Button("重新检测") {
                Task {
                    await DockerBridge.shared.reset()
                    await model.refresh()
                }
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("wharf.docker.engine-unavailable")
    }
}

enum DockerDateStyle {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    static func format(_ date: Date) -> String {
        date.timeIntervalSince1970 > 0 ? formatter.string(from: date) : "未知"
    }
}
