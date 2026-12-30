import SwiftUI

struct MainView: View {
    @Environment(Model.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(Page.allCases, selection: $model.page) { page in
                Label(page.title, systemImage: page.symbol).tag(page)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 260)
            .safeAreaInset(edge: .bottom) { StatusView() }
        } detail: {
            switch model.page ?? .overview {
            case .overview: OverviewView()
            case .projects: ProjectsView()
            case .log: LogView()
            }
        }
        .frame(minWidth: 820, minHeight: 520)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("重新扫描", systemImage: "arrow.clockwise") { model.rescan() }
                    .help("重新查找并统计全部产物目录").disabled(!model.canClean)
            }
            ToolbarItem(placement: .primaryAction) {
                Button("立即清理") { model.preview() }
                    .buttonStyle(.borderedProminent).disabled(!model.canClean)
            }
        }
        .sheet(isPresented: Binding { model.proposals != nil } set: { if !$0 { model.proposals = nil } }) {
            CleanView(proposals: model.proposals ?? [])
        }
    }
}

private struct StatusView: View {
    @Environment(Model.self) private var model

    private var isBusy: Bool { model.isScanning || model.isPreviewing || model.snapshot.working != nil }

    var body: some View {
        HStack(spacing: 7) {
            if isBusy {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: model.snapshot.phase == .failed ? "exclamationmark.triangle" : "eye")
                    .foregroundStyle(.secondary)
            }
            Text(model.status).foregroundStyle(.secondary).lineLimit(2)
            Spacer(minLength: 0)
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// 相对时间，窗口打开期间每分钟更新
struct Ago: View {
    let date: Date

    var body: some View {
        TimelineView(.everyMinute) { _ in
            Text(date > Date() - 60 ? "刚刚" : date.formatted(.relative(presentation: .named)))
        }
    }
}

struct OverviewView: View {
    @Environment(Model.self) private var model

    var body: some View {
        Form {
            Section {
                HStack(spacing: 0) {
                    Metric(title: "占用空间", value: model.total.size, note: "\(model.artifacts.count) 个目录")
                    Divider()
                    Metric(title: "可清理", value: model.reclaimable.size, note: "含未启用自动清理的语言")
                    Divider()
                    Metric(title: "近 30 天已释放", value: model.freed.size, note: "自动与手动合计")
                }
                .padding(.vertical, 6)
            }
            Section {
                if model.shares.isEmpty {
                    Text(model.isScanning ? "正在扫描" : "没有找到构建产物").foregroundStyle(.secondary)
                }
                ForEach(model.shares) { ShareRow(share: $0, largest: model.shares.first?.size ?? 1) }
            } header: {
                HStack {
                    Text("各语言占用")
                    Spacer()
                    Legend(color: .reclaimable, text: "可清理")
                    Legend(color: .retained, text: "其余")
                }
            }
            Section("最近变动") {
                if model.snapshot.changes.isEmpty { Text("启动后还没有项目发生变动").foregroundStyle(.secondary) }
                ForEach(model.snapshot.changes.prefix(5)) { change in
                    LabeledContent(change.project) { Ago(date: change.date) }
                }
            }
            Section("最近清理") {
                if model.log.isEmpty { Text("没有清理记录").foregroundStyle(.secondary) }
                ForEach(model.log.prefix(5)) { record in
                    LabeledContent {
                        Text(record.result == .cleaned ? "释放 \(record.freed.size)" : record.result.title)
                    } label: {
                        Text(record.title)
                        Ago(date: record.date)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("概览")
    }
}

private struct Metric: View {
    let title: String
    let value: String
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            Text(value).font(.system(size: 28, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            Text(note).font(.callout).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct Legend: View {
    let color: Color
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(text).font(.callout).foregroundStyle(.secondary)
        }
        .padding(.leading, 8)
    }
}

private struct ShareRow: View {
    let share: Model.Share
    let largest: Int64

    var body: some View {
        HStack(spacing: 14) {
            Text(share.language.name).frame(width: 120, alignment: .leading)
            GeometryReader { area in
                let unit = area.size.width / Double(max(largest, 1))
                HStack(spacing: 2) {
                    if share.reclaimable > 0 { bar(share.reclaimable, unit, .reclaimable, isEnd: share.reclaimable >= share.size) }
                    if share.size > share.reclaimable { bar(share.size - share.reclaimable, unit, .retained, isEnd: true) }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 14)
            Text(share.size.size).monospacedDigit().foregroundStyle(.secondary).frame(width: 78, alignment: .trailing)
        }
        .contentShape(Rectangle())
        .help("\(share.count) 个目录，共 \(share.size.size)，可清理 \(share.reclaimable.size)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(share.language.name)，\(share.count) 个目录，共 \(share.size.size)，可清理 \(share.reclaimable.size)")
    }

    private func bar(_ size: Int64, _ unit: Double, _ color: Color, isEnd: Bool) -> some View {
        UnevenRoundedRectangle(bottomTrailingRadius: isEnd ? 4 : 0, topTrailingRadius: isEnd ? 4 : 0)
            .fill(color).frame(width: max(2, Double(size) * unit - 2))
    }
}

extension Color {
    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255, alpha: 1)
        })
    }

    static let reclaimable = adaptive(0x257de0, 0x338ced)
    static let retained = adaptive(0xb4d3f6, 0x2b4f78)
}

/// 清理前列出内容，由用户选择
struct CleanView: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    let proposals: [Proposal]
    @State private var selected: Set<String> = []

    private var languages: [Language] {
        let sizes = Dictionary(grouping: proposals, by: \.artifact.language).mapValues { $0.reduce(0) { $0 + $1.size } }
        return sizes.keys.sorted { sizes[$0]! > sizes[$1]! }
    }
    private var size: Int64 { proposals.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.size } }

    var body: some View {
        VStack(spacing: 0) {
            if proposals.isEmpty {
                ContentUnavailableView("没有可清理的内容", systemImage: "checkmark.circle", description: Text("所有目录都未达到清理条件。"))
                    .frame(maxHeight: .infinity)
            } else {
                Text("可清理的内容").font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(16)
                Divider()
                List {
                    ForEach(languages) { language in
                        let items = proposals.filter { $0.artifact.language == language }
                        Section {
                            ForEach(items) { row($0) }
                        } header: {
                            header(language, items)
                        }
                    }
                }
            }
            Divider()
            HStack {
                if !proposals.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已选 \(selected.count) 项，共 \(size.size)")
                        Text("直接删除，不移到废纸篓。").font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(proposals.isEmpty ? "关闭" : "取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                if !proposals.isEmpty {
                    Button("清理") {
                        model.clean(proposals.map(\.id).filter(selected.contains), everything: false)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(selected.isEmpty)
                }
            }
            .padding(16)
        }
        .frame(width: 640, height: proposals.isEmpty ? 280 : 500)
        .onAppear { selected = Set(proposals.filter { model.options.enabled.contains($0.artifact.language) }.map(\.id)) }
    }

    private func header(_ language: Language, _ items: [Proposal]) -> some View {
        let ids = Set(items.map(\.id))
        return HStack {
            Toggle(isOn: Binding { ids.isSubset(of: selected) } set: { if $0 { selected.formUnion(ids) } else { selected.subtract(ids) } }) {
                Text(language.name)
            }
            if !model.options.enabled.contains(language) { Text("未启用自动清理").foregroundStyle(.secondary) }
            Spacer()
            Text(items.reduce(0) { $0 + $1.size }.size).monospacedDigit()
        }
    }

    private func row(_ item: Proposal) -> some View {
        Toggle(isOn: Binding { selected.contains(item.id) } set: { if $0 { selected.insert(item.id) } else { selected.remove(item.id) } }) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.artifact.title).lineLimit(1).truncationMode(.middle)
                    Text("\(Files.name(item.artifact.path))，\(item.detail)").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(item.size.size).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .help(item.artifact.path)
    }
}
