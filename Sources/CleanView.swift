import SwiftUI

/// 清理前列出内容，由用户选择
struct CleanView: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    let proposals: [Proposal]
    @State private var selected: Set<String> = []
    @State private var expanded: Set<Language> = []

    private var groups: [(language: Language, items: [Proposal], size: Int64)] {
        Dictionary(grouping: proposals, by: \.artifact.language)
            .map { ($0, $1, $1.reduce(0) { $0 + $1.size }) }
            .sorted { $0.2 > $1.2 }
    }
    private var size: Int64 { proposals.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.size } }

    var body: some View {
        VStack(spacing: 0) {
            if proposals.isEmpty {
                ContentUnavailableView("没有可清理的内容", systemImage: "checkmark.circle", description: Text("所有目录都未达到清理条件。"))
                    .frame(maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("将释放").foregroundStyle(.secondary)
                    Amount(value: size, size: 40)
                    Text("已选 \(selected.count) 个目录。直接删除，不移到废纸篓。").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.top, 26)
                .padding(.bottom, 14)
                Toggle("全选", sources: proposals.map(isSelected), isOn: \.self)
                    .keyboardShortcut("a")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 29)
                    .padding(.bottom, 4)
                List {
                    ForEach(groups, id: \.language) { group in
                        DisclosureGroup(isExpanded: isExpanded(group.language)) {
                            ForEach(group.items) { row($0) }
                        } label: {
                            header(group.language, group.items, group.size)
                        }
                    }
                    .listRowSeparator(.hidden)
                }
                .scrollContentBackground(.hidden)
            }
            HStack(spacing: 10) {
                Spacer()
                Button(role: .cancel) { dismiss() } label: { Text(proposals.isEmpty ? "关闭" : "取消").frame(minWidth: 64) }
                    .keyboardShortcut(.cancelAction)
                if !proposals.isEmpty {
                    Button {
                        model.clean(proposals.map(\.id).filter(selected.contains), everything: false)
                        dismiss()
                    } label: {
                        Text("清理").frame(minWidth: 64)
                    }
                    .prominent().keyboardShortcut(.defaultAction).disabled(selected.isEmpty)
                }
            }
            .controlSize(.large)
            .padding(20)
        }
        .frame(width: 620, height: proposals.isEmpty ? 280 : 560)
        .presentationBackground { Backdrop(haze: 0.4) }
        .background(WindowReader { $0.preventsApplicationTerminationWhenModal = false })
        .onAppear {
            selected = Set(proposals.filter { model.options.enabled.contains($0.artifact.language) }.map(\.id))
            expanded = Set(groups.filter { model.options.enabled.contains($0.language) }.map(\.language))
        }
    }

    private func isExpanded(_ language: Language) -> Binding<Bool> {
        Binding { expanded.contains(language) } set: { if $0 { expanded.insert(language) } else { expanded.remove(language) } }
    }

    private func isSelected(_ item: Proposal) -> Binding<Bool> {
        Binding { selected.contains(item.id) } set: { if $0 { selected.insert(item.id) } else { selected.remove(item.id) } }
    }

    private func header(_ language: Language, _ items: [Proposal], _ size: Int64) -> some View {
        Toggle(sources: items.map(isSelected), isOn: \.self) {
            HStack(spacing: 10) {
                Emblem(language: language, size: 26)
                Text(language.name).fontWeight(.semibold)
                Text(model.options.enabled.contains(language) ? "\(items.count) 个目录" : "\(items.count) 个目录，未启用自动清理")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(size.size).monospacedDigit()
            }
            .padding(.leading, 4)
        }
        .padding(.leading, 4)
        .padding(.vertical, 5)
    }

    private func row(_ item: Proposal) -> some View {
        Toggle(isOn: isSelected(item)) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.artifact.title).lineLimit(1).truncationMode(.middle)
                    Text("\(Files.name(item.artifact.path))，\(item.detail)").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(item.size.size).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.leading, 4)
        }
        .padding(.vertical, 2)
        .help(item.artifact.path)
    }
}
