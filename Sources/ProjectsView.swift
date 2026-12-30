import SwiftUI

struct ProjectsView: View {
    @Environment(Model.self) private var model
    @State private var selection: Set<String> = []
    @State private var order = [KeyPathComparator(\Artifact.size, order: .reverse)]
    @State private var query = ""
    @State private var language: Language?
    @State private var deleting: [Artifact]?

    private var items: [Artifact] {
        model.artifacts.filter {
            (language == nil || $0.language == language) && (query.isEmpty || $0.path.localizedCaseInsensitiveContains(query))
        }
        .sorted(using: order)
    }

    var body: some View {
        let items = items
        Table(items, selection: $selection, sortOrder: $order) {
            TableColumn("项目", value: \.title) { item in
                Text(item.title).lineLimit(1).truncationMode(.middle).help(item.path)
            }
            .width(min: 140, ideal: 250)
            TableColumn("目录", value: \.path) { Text(Files.name($0.path)).foregroundStyle(.secondary) }
                .width(min: 70, ideal: 100)
            TableColumn("语言", value: \.language.name) { Text($0.language.name).foregroundStyle(.secondary) }
                .width(min: 70, ideal: 100)
            TableColumn("占用", value: \.size) { Text(isMeasured($0) ? $0.size.size : "—").monospacedDigit() }
                .width(min: 64, ideal: 72)
                .alignment(.trailing)
            TableColumn("最近活动", value: \.active) { Ago(date: $0.active).foregroundStyle(.secondary) }
                .width(min: 64, ideal: 76)
            TableColumn("自动清理") { Text(plan($0)).foregroundStyle(.secondary) }
                .width(min: 90, ideal: 130)
        }
        .contextMenu(forSelectionType: String.self) { menu($0) } primaryAction: { model.reveal(Array($0)) }
        .overlay {
            if items.isEmpty, !model.isScanning {
                ContentUnavailableView("没有匹配的目录", systemImage: "folder")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                let chosen = items.filter { selection.contains($0.id) }
                Text(chosen.isEmpty ? "\(items.count) 个目录，共 \(sum(items))" : "已选 \(chosen.count) 个，共 \(sum(chosen))")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("删除所选…") { deleting = chosen }.disabled(chosen.isEmpty || !model.canClean)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(.bar)
        }
        .searchable(text: $query, prompt: "搜索路径")
        .toolbar {
            ToolbarItem {
                Picker("语言", selection: $language) {
                    Text("全部语言").tag(Language?.none)
                    Divider()
                    ForEach(model.shares) { Text($0.language.name).tag(Language?.some($0.language)) }
                }
            }
        }
        .navigationTitle("项目")
        .confirmationDialog(title, isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }) {
            Button("删除", role: .destructive) { model.clean(deleting?.map(\.path) ?? [], everything: true) }
        } message: {
            Text("Rust 与 Go 删除全部中间产物，其他语言删除整个目录。直接删除，不移到废纸篓。下次构建需要重新编译或下载依赖。")
        }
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
            Button("在访达中显示") { model.reveal(items.map(\.path)) }
            Button("拷贝路径") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(items.map(\.path).joined(separator: "\n"), forType: .string)
            }
            Divider()
            if items.allSatisfy({ model.options.isExcluded($0.path) }) {
                Button("恢复清理") { model.include(items.map(\.path)) }
            } else {
                Button("不清理") { model.exclude(items.map(\.path)) }
            }
            if items.allSatisfy(\.language.isPartial) {
                Button("按规则清理") { model.clean(items.map(\.path), everything: false) }.disabled(!model.canClean)
            }
            Button("删除…", role: .destructive) { deleting = items }.disabled(!model.canClean)
        }
    }
}

extension Record.Result {
    var title: String {
        switch self {
        case .cleaned: "已清理"
        case .skipped: "未清理"
        case .failed: "未完全清理"
        }
    }
}

struct LogView: View {
    @Environment(Model.self) private var model
    @State private var selection: Set<UUID> = []
    @State private var order = [KeyPathComparator(\Record.date, order: .reverse)]
    @State private var query = ""
    @State private var isClearing = false

    private var records: [Record] {
        model.log.filter {
            query.isEmpty || $0.path.localizedCaseInsensitiveContains(query) || $0.detail.localizedCaseInsensitiveContains(query)
        }
        .sorted(using: order)
    }

    var body: some View {
        let records = records
        Table(records, selection: $selection, sortOrder: $order) {
            TableColumn("时间", value: \.date) { record in
                Text(record.date, format: .dateTime.month().day().hour().minute().second()).monospacedDigit().foregroundStyle(.secondary)
            }
            .width(min: 110, ideal: 124)
            TableColumn("项目", value: \.title) { record in
                Text(record.title).lineLimit(1).truncationMode(.middle).help(record.path)
            }
            .width(min: 120, ideal: 190)
            TableColumn("语言", value: \.language.name) { Text($0.language.name).foregroundStyle(.secondary) }
                .width(min: 60, ideal: 84)
            TableColumn("方式") { Text($0.isManual ? "手动" : "自动").foregroundStyle(.secondary) }
                .width(36)
            TableColumn("释放", value: \.freed) { Text($0.freed > 0 ? $0.freed.size : "0").monospacedDigit() }
                .width(min: 60, ideal: 68)
                .alignment(.trailing)
            TableColumn("内容", value: \.detail) { record in
                HStack(spacing: 5) {
                    if record.result != .cleaned {
                        Image(systemName: record.result == .failed ? "exclamationmark.triangle" : "minus.circle")
                            .foregroundStyle(record.result == .failed ? .orange : .secondary)
                            .accessibilityLabel(record.result.title)
                    }
                    Text(record.detail).lineLimit(1)
                }
                .help("\(record.before.size) → \(record.after.size)\n\(record.detail)")
            }
            .width(min: 150, ideal: 240)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            let items = records.filter { ids.contains($0.id) }
            if !items.isEmpty {
                Button("拷贝") {
                    let text = items.map {
                        "\($0.date.formatted(date: .numeric, time: .standard)) \($0.path)，\($0.before.size) → \($0.after.size)，\($0.detail)"
                    }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text.joined(separator: "\n"), forType: .string)
                }
                Button("在访达中显示") { model.reveal(items.map { Files.exists($0.path) ? $0.path : Files.parent($0.path) }) }
            }
        }
        .overlay {
            if records.isEmpty {
                ContentUnavailableView(model.log.isEmpty ? "没有清理记录" : "没有匹配的记录", systemImage: "list.bullet.rectangle")
            }
        }
        .searchable(text: $query, prompt: "搜索路径或内容")
        .toolbar {
            ToolbarItem {
                Button("清空日志", systemImage: "trash") { isClearing = true }.help("清空日志").disabled(model.log.isEmpty)
            }
        }
        .navigationTitle("清理日志")
        .confirmationDialog("清空 \(model.log.count) 条清理日志？", isPresented: $isClearing) {
            Button("清空", role: .destructive) { model.clearLog() }
        }
    }
}
