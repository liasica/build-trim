import SwiftUI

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
    @State private var query = ""

    private var records: [Record] {
        model.log.filter {
            query.isEmpty || $0.path.localizedCaseInsensitiveContains(query) || $0.detail.localizedCaseInsensitiveContains(query)
        }
    }

    /// 按天分组，最近的在前
    private var days: [(date: Date, records: [Record])] {
        Dictionary(grouping: records) { Calendar.current.startOfDay(for: $0.date) }
            .map { ($0, $1.sorted { $0.date > $1.date }) }
            .sorted { $0.0 > $1.0 }
    }

    var body: some View {
        @Bindable var model = model
        let days = days
        List(selection: $selection) {
            ForEach(days, id: \.date) { group in
                Section {
                    ForEach(group.records) { RecordRow(record: $0).listRowSeparator(.hidden) }
                } header: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(title(group.date)).font(.title3.weight(.semibold)).foregroundStyle(.primary)
                        Spacer()
                        Text("释放 \(group.records.reduce(0) { $0 + $1.freed }.size)").font(.body.weight(.regular)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: UUID.self) { ids in
            let items = records.filter { ids.contains($0.id) }
            if !items.isEmpty {
                Button("拷贝", systemImage: "doc.on.doc") {
                    let text = items.map {
                        "\($0.date.formatted(date: .numeric, time: .standard)) \($0.path)，\($0.before.size) → \($0.after.size)，\($0.detail)"
                    }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text.joined(separator: "\n"), forType: .string)
                }
                Button("在访达中显示", systemImage: "folder") {
                    model.reveal(items.map { Files.exists($0.path) ? $0.path : Files.parent($0.path) })
                }
            }
        }
        .overlay {
            if days.isEmpty {
                ContentUnavailableView(model.log.isEmpty ? "没有清理记录" : "没有匹配的记录", systemImage: "clock.arrow.circlepath")
            }
        }
        .searchable(text: $query, prompt: "搜索路径或内容")
        .toolbar {
            ToolbarItem {
                Button("清空日志", systemImage: "trash") { model.isClearing = true }.help("清空日志").disabled(model.log.isEmpty)
            }
        }
        .navigationTitle("清理日志")
        .navigationSubtitle("\(records.count) 条记录")
        .confirmationDialog("清空 \(model.log.count) 条清理日志？", isPresented: $model.isClearing) {
            Button("清空", role: .destructive) { model.clearLog() }
        }
    }

    private func title(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "今天" }
        if Calendar.current.isDateInYesterday(date) { return "昨天" }
        return date.formatted(.dateTime.month().day().weekday(.wide))
    }
}

private struct RecordRow: View {
    let record: Record

    var body: some View {
        HStack(spacing: 12) {
            Emblem(language: record.language)
            VStack(alignment: .leading, spacing: 1) {
                Text(record.title).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 5) {
                    if record.result != .cleaned {
                        Image(systemName: record.result == .failed ? "exclamationmark.triangle.fill" : "minus.circle.fill")
                            .foregroundStyle(record.result == .failed ? .orange : .secondary)
                            .accessibilityLabel(record.result.title)
                    }
                    Text("\(record.isManual ? "手动" : "自动")，\(record.detail)").lineLimit(1)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 16)
            VStack(alignment: .trailing, spacing: 1) {
                Text(record.freed > 0 ? record.freed.size : record.result.title)
                Text(record.date, format: .dateTime.hour().minute()).font(.callout).foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
        .padding(.vertical, 5)
        .help("\(record.path)\n\(record.before.size) → \(record.after.size)\n\(record.detail)")
    }
}
