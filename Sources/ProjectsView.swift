import SwiftUI

struct ProjectsView: View {
    @Environment(Model.self) private var model
    @Environment(\.accessibilityReduceMotion) private var isStill
    /// 为空时列出全部语言
    let language: Language?
    @State private var selection: Set<String> = []
    @State private var order = [KeyPathComparator(\Artifact.size, order: .reverse)]
    @State private var query = ""
    @State private var deleting: [Artifact]?

    private var items: [Artifact] {
        model.artifacts.filter {
            (language == nil || $0.language == language) && (query.isEmpty || $0.path.localizedCaseInsensitiveContains(query))
        }
        .sorted(using: order)
    }

    var body: some View {
        let items = items
        let chosen = items.filter { selection.contains($0.id) }
        Table(items, selection: $selection, sortOrder: $order) {
            TableColumn("项目", value: \.title) { item in
                HStack(spacing: 12) {
                    Emblem(language: item.language)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).lineLimit(1).truncationMode(.middle)
                        Text(Files.name(item.path)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(.vertical, 5)
                .help(item.path)
            }
            .width(min: 180, ideal: 380)
            TableColumn("占用", value: \.size) { Text(isMeasured($0) ? $0.size.size : "—").monospacedDigit() }
                .width(min: 72, ideal: 84)
                .alignment(.trailing)
            TableColumn("最近活动", value: \.active) { Ago(date: $0.active).foregroundStyle(.secondary) }
                .width(min: 72, ideal: 96)
            TableColumn("自动清理") { Text(plan($0)).foregroundStyle(.secondary) }
                .width(min: 136, ideal: 150)
        }
        .alternatingRowBackgrounds(.disabled)
        .scrollContentBackground(.hidden)
        .contentMargins(.bottom, 80, for: .scrollContent)
        .contextMenu(forSelectionType: String.self) { menu($0) } primaryAction: { model.reveal(Array($0)) }
        .overlay {
            if items.isEmpty, !model.isScanning {
                ContentUnavailableView(query.isEmpty ? "没有构建产物" : "没有匹配的目录", systemImage: "folder")
            }
        }
        .overlay(alignment: .bottom) {
            if !chosen.isEmpty {
                bar(chosen, of: items).padding(.bottom, 20).transition(isStill ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.8), value: chosen.isEmpty)
        .searchable(text: $query, prompt: "搜索路径")
        .navigationTitle(language?.name ?? "项目")
        .navigationSubtitle("\(items.count) 个目录，\(sum(items))")
        .confirmationDialog(title, isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }) {
            Button("删除", role: .destructive) { model.clean(deleting?.map(\.path) ?? [], everything: true) }
        } message: {
            Text("Rust 与 Go 删除全部中间产物，其他语言删除整个目录。直接删除，不移到废纸篓。下次构建需要重新编译或下载依赖。")
        }
    }

    /// 选中目录后浮出的操作条
    private func bar(_ chosen: [Artifact], of items: [Artifact]) -> some View {
        HStack(spacing: 4) {
            Text("已选 \(chosen.count) 个，\(sum(chosen))")
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(.smooth, value: chosen.count)
                .padding(.leading, 20)
                .padding(.trailing, 12)
            if chosen.count < items.count {
                BarButton(title: "全选", symbol: "checkmark.circle") { selection = Set(items.map(\.id)) }
            } else {
                BarButton(title: "取消选择", symbol: "circle") { selection = [] }
            }
            BarButton(title: "在访达中显示", symbol: "folder") { model.reveal(chosen.map(\.path)) }
            BarButton(title: "删除…", symbol: "trash") { deleting = chosen }.disabled(!model.canClean)
        }
        .padding(6)
        .floating(in: .capsule)
    }

    private var title: String { "删除 \(deleting?.count ?? 0) 个目录的构建产物，共 \(sum(deleting ?? []))？" }

    private func sum(_ items: [Artifact]) -> String { items.reduce(0) { $0 + $1.size }.size }

    private func isMeasured(_ item: Artifact) -> Bool { item.size > 0 || !model.snapshot.waiting.contains(item.path) && !model.isScanning }

    private func plan(_ item: Artifact) -> String {
        let options = model.options
        if options.isExcluded(item.path) { return "已排除" }
        if item.isTracked { return "已纳入 Git，不清理" }
        if model.snapshot.waiting.contains(item.path) { return "等待构建结束" }
        if !options.enabled.contains(item.language) { return "未启用" }
        if !options.automatic { return "已关闭" }
        guard let date = item.deadline(options) else { return item.language == .go ? "超过上限时" : "构建结束后" }
        return date <= Date() ? "即将清理" : date.formatted(.dateTime.month().day()) + (item.language == .rust ? "，或构建后" : "")
    }

    @ViewBuilder
    private func menu(_ paths: Set<String>) -> some View {
        let items = model.artifacts.filter { paths.contains($0.path) }
        if !items.isEmpty {
            Button("在访达中显示", systemImage: "folder") { model.reveal(items.map(\.path)) }
            Button("拷贝路径", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(items.map(\.path).joined(separator: "\n"), forType: .string)
            }
            Divider()
            if items.allSatisfy({ model.options.isExcluded($0.path) }) {
                Button("恢复清理", systemImage: "arrow.uturn.backward") { model.include(items.map(\.path)) }
            } else {
                Button("不清理", systemImage: "nosign") { model.exclude(items.map(\.path)) }
            }
            if items.allSatisfy(\.language.isPartial) {
                Button("按规则清理", systemImage: "drop") { model.clean(items.map(\.path), everything: false) }.disabled(!model.canClean)
            }
            Button("删除…", systemImage: "trash", role: .destructive) { deleting = items }.disabled(!model.canClean)
        }
    }
}

/// 玻璃操作条里的按钮，自身不再叠加玻璃
private struct BarButton: View {
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(.primary.opacity(isHovered && isEnabled ? 0.1 : 0), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .onHover { isHovered = $0 }
    }
}
