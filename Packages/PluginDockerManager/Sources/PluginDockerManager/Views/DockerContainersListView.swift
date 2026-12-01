import SwiftUI

/// Rail 侧栏：容器列表 + 搜索 + 刷新。
public struct DockerContainersListView: View {
    @ObservedObject private var model: DockerWorkbenchModel
    private let onSelect: (String) -> Void

    public init(model: DockerWorkbenchModel, onSelect: @escaping (String) -> Void) {
        self.model = model
        self.onSelect = onSelect
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            searchField
            listContent
            Spacer(minLength: 0)
        }
        .accessibilityIdentifier("wharf.docker.sidebar")
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("容器")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if !model.containers.isEmpty {
                Text("\(model.runningCount)/\(model.containers.count) 运行中")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            if model.isLoading {
                ProgressView()
                    .controlSize(.small)
            }
            Button {
                Task { await model.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("刷新容器列表")
            .accessibilityIdentifier("wharf.docker.refresh")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.tertiary)
            TextField("搜索名称 / 镜像", text: $model.searchText)
                .textFieldStyle(.plain)
                .font(.caption)
            if !model.searchText.isEmpty {
                Button {
                    model.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var listContent: some View {
        if let error = model.errorMessage, model.containers.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Docker 不可用")
                    .font(.callout.weight(.medium))
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
        } else if model.containers.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(model.isLoading ? "正在读取容器…" : "还没有容器")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("用 docker run 或 docker compose 启动容器后，这里会显示它们。")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.visibleContainers) { container in
                        DockerContainerRow(
                            container: container,
                            isSelected: container.id == model.selectedContainerID
                        ) {
                            onSelect(container.id)
                        }
                        Divider().padding(.leading, 26)
                    }
                }
            }
        }
    }
}

struct DockerContainerRow: View {
    let container: DockerContainerSummary
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 8) {
                Circle()
                    .fill(DockerStatusStyle.color(for: container.state))
                    .frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 2) {
                    Text(container.displayName)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(container.image)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Text(container.state)
                    .font(.caption2)
                    .foregroundStyle(DockerStatusStyle.color(for: container.state))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .background(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("wharf.docker.row.\(container.displayName)")
    }
}

enum DockerStatusStyle {
    static func color(for state: String) -> Color {
        switch state {
        case "running": return .green
        case "paused": return .orange
        case "restarting": return .blue
        case "created": return .yellow
        case "exited", "dead": return .secondary
        default: return .secondary
        }
    }
}
