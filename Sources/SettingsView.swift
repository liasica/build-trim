import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("通用", systemImage: "gearshape") { GeneralSettings().frame(height: 330) }
            Tab("语言", systemImage: "chevron.left.forwardslash.chevron.right") { LanguageSettings().frame(height: 500) }
            Tab("目录", systemImage: "folder") { FolderSettings().frame(height: 440) }
        }
        .frame(width: 680)
        .containerBackground(for: .window) { Backdrop(haze: 0.4) }
    }
}

private struct GeneralSettings: View {
    @Environment(Model.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle(isOn: $model.options.automatic) {
                    Text("自动清理")
                    Text("Rust 与 Go 在构建结束 1 分钟后按上限清理，其他语言在闲置到期时删除。关闭后仍监听变动，不删除文件。")
                }
            }
            Section {
                Toggle(isOn: Binding { model.loginStatus == .enabled } set: { model.setLogin($0) }) {
                    Text("登录时启动")
                    if let error = model.loginError { Text(error) }
                    if model.loginStatus == .requiresApproval { Text("请在「系统设置」→「通用」→「登录项与扩展」中允许。") }
                }
                Toggle(isOn: $model.options.menuBar) {
                    Text("在菜单栏显示图标")
                }
            }
            Section {
                Toggle(isOn: Binding { model.options.updates ?? true } set: { value in
                    model.options.updates = value
                    if value { Task { await Updater.shared.refresh() } }
                }) {
                    Text("自动更新")
                    Text("每天检查一次。下载新版本后，在应用不在前台且没有清理任务时安装，并重新打开。")
                }
                LabeledContent("版本 \(Updater.shared.version)") {
                    if let version = Updater.shared.pending { UpdateButton(title: "更新到 \(version)…") } else { UpdateButton() }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

private struct LanguageSettings: View {
    @Environment(Model.self) private var model
    @State private var selection: Language? = .rust
    /// 等待确认启用的语言
    @State private var enabling: [Language] = []

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            List(languages, id: \.self, selection: $selection) { language in
                HStack(spacing: 10) {
                    Toggle("自动清理 \(language.name)", isOn: isEnabled(language, within: [language])).labelsHidden()
                    Emblem(language: language, size: 24)
                    Text(language.name)
                }
                .padding(.vertical, 2)
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .safeAreaInset(edge: .top, spacing: 0) {
                Toggle("全选", sources: languages.map { isEnabled($0, within: languages) }, isOn: \.self)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 2)
            }
            .softEdge()
            .toggleStyle(.checkbox)
            .frame(width: 210)
            if let language = selection { rules(language) }
        }
        .onChange(of: model.options.rust.limit) { _, limit in model.options.rust.target = min(model.options.rust.target, limit) }
        .onChange(of: model.options.go.limit) { _, limit in model.options.go.target = min(model.options.go.target, limit) }
        .confirmationDialog(title, isPresented: Binding { !enabling.isEmpty } set: { if !$0 { enabling = [] } }) {
            Button(model.options.automatic ? "启用并清理" : "启用", role: .destructive) {
                model.options.enabled.formUnion(enabling)
            }
        } message: {
            Text("\(sizes)这些目录已达到清理条件，\(model.options.automatic ? "1 分钟后" : "开启自动清理后")开始删除，不移到废纸篓。")
        }
    }

    private func rules(_ language: Language) -> some View {
        @Bindable var model = model
        return Form {
            Section {
                Toggle(isOn: isEnabled(language, within: [language])) {
                    Text("自动清理 \(language.name)")
                    if let share = model.shares.first(where: { $0.language == language }) {
                        Text("占用 \(share.size.size)，\(share.reclaimable > 0 ? "可清理 \(share.reclaimable.size)" : "无可清理")")
                    }
                }
            }
            Section("清理内容") { Text(LocalizedStringKey(language.scope)).foregroundStyle(.secondary) }
            Section("清理条件") {
                switch language {
                case .rust:
                    NumberRow(title: "单个 `target` 的上限", value: $model.options.rust.limit, range: 1...500, unit: "GB")
                    NumberRow(title: "超过上限后清理到", value: $model.options.rust.target, range: 0...model.options.rust.limit, unit: "GB")
                    NumberRow(title: "保留最近编译过的内容", value: $model.options.rust.keepHours, range: 1...168, unit: "小时")
                    NumberRow(title: "未编译超过此时间后全部删除", value: $model.options.rust.idleDays, range: 1...365, unit: "天")
                case .go:
                    NumberRow(title: "编译缓存上限", value: $model.options.go.limit, range: 1...500, unit: "GB")
                    NumberRow(title: "超过上限后清理到", value: $model.options.go.target, range: 0...model.options.go.limit, unit: "GB")
                    NumberRow(title: "保留最近用过的条目", value: $model.options.go.keepHours, range: 1...168, unit: "小时")
                default:
                    NumberRow(title: "项目没有变动超过", value: idle(language), range: 1...365, unit: "天")
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    /// 本机有构建产物的语言排在前面
    private var languages: [Language] {
        let found = Set(model.artifacts.map(\.language)).union([.rust, .go])
        return Language.allCases.filter(found.contains) + Language.allCases.filter { !found.contains($0) }
    }

    private var title: String {
        let due = enabling.flatMap(model.due)
        let name = enabling.count == 1 ? "\(enabling[0].name) " : "\(enabling.count) 种语言"
        return "启用 \(name)并清理已到期的 \(due.count) 个目录，共 \(reclaimable(due))？"
    }

    /// 同时启用多种语言时，各语言将释放的空间
    private var sizes: String {
        guard enabling.count > 1 else { return "" }
        let sizes = enabling.map { ($0.name, model.due($0)) }.filter { !$1.isEmpty }.map { "\($0) \(reclaimable($1))" }
        return sizes.joined(separator: "、") + "。\n\n"
    }

    private func reclaimable(_ items: [Artifact]) -> String { items.reduce(0) { $0 + $1.reclaimable(model.options) }.size }

    /// 语言是否启用，修改时作用于 `group` 中的全部语言。已有目录达到清理条件的，确认后才启用
    private func isEnabled(_ language: Language, within group: [Language]) -> Binding<Bool> {
        Binding { model.options.enabled.contains(language) } set: { value in
            let changed = group.filter { model.options.enabled.contains($0) != value }
            if changed.isEmpty { return }
            if !value { model.options.enabled.subtract(changed) }
            else if changed.allSatisfy({ model.due($0).isEmpty }) { model.options.enabled.formUnion(changed) }
            else { enabling = changed }
        }
    }

    private func idle(_ language: Language) -> Binding<Double> {
        Binding { Double(model.options.idle(language)) } set: { model.options.idleDays[language.rawValue] = Int($0) }
    }
}

/// 可直接输入或逐级调整的数值，超出范围时取边界值
private struct NumberRow: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    let unit: String

    var body: some View {
        let number = Binding { value } set: { value = min(max($0.rounded(), range.lowerBound), range.upperBound) }
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField(title, value: number, format: .number)
                    .labelsHidden().multilineTextAlignment(.trailing).monospacedDigit().frame(width: 48)
                Stepper(title, value: number, in: range).labelsHidden()
                Text(unit).foregroundStyle(.secondary).frame(width: 28, alignment: .leading)
            }
        }
    }
}

private struct FolderSettings: View {
    @Environment(Model.self) private var model
    @State private var isPicking = false

    var body: some View {
        Form {
            Section {
                ForEach(model.options.roots, id: \.self) { root in
                    row(root, isMissing: !Files.isFolder(Files.resolve(root))) { model.options.roots.removeAll { $0 == root } }
                }
                Button("添加目录…") { isPicking = true }
            } header: {
                Text("监听目录")
            } footer: {
                Text("包含其中的全部子目录。Go 编译缓存和 Xcode 的 DerivedData 始终监听。").frame(maxWidth: .infinity, alignment: .leading)
            }
            Section("不清理的目录") {
                if model.options.excluded.isEmpty { Text("在「项目」中右键点按目录可添加").foregroundStyle(.secondary) }
                ForEach(model.options.excluded, id: \.self) { path in
                    row(path, isMissing: false) { model.options.excluded.removeAll { $0 == path } }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.folder], allowsMultipleSelection: true) { result in
            for url in (try? result.get()) ?? [] {
                let path = Files.display(url.path)
                if !model.options.roots.contains(path) { model.options.roots.append(path) }
            }
        }
    }

    private func row(_ path: String, isMissing: Bool, remove: @escaping () -> Void) -> some View {
        LabeledContent {
            Button(action: remove) {
                Label("移除", systemImage: "minus.circle").labelStyle(.iconOnly).frame(width: 24, height: 24).contentShape(.rect)
            }
            .buttonStyle(.borderless).help("移除")
        } label: {
            Text(Files.display(path)).lineLimit(1).truncationMode(.middle)
            if isMissing { Text("目录不存在") }
        }
    }
}
