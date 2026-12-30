import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("通用", systemImage: "gearshape") { GeneralSettings() }
            Tab("语言", systemImage: "chevron.left.forwardslash.chevron.right") { LanguageSettings() }
            Tab("目录", systemImage: "folder") { FolderSettings() }
        }
        .frame(width: 580, height: 520)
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
        }
        .formStyle(.grouped)
    }
}

private struct LanguageSettings: View {
    @Environment(Model.self) private var model
    @State private var enabling: Language?

    var body: some View {
        @Bindable var model = model
        Form {
            ForEach(languages) { language in
                Section {
                    Toggle(isOn: isEnabled(language)) {
                        Text(language.name)
                        Text(LocalizedStringKey(language.scope))
                        if let share = model.shares.first(where: { $0.language == language }) {
                            Text("占用 \(share.size.size)，可清理 \(share.reclaimable.size)")
                        }
                    }
                    switch language {
                    case .rust:
                        SizeRow(title: "单个 `target` 的中间产物上限", value: $model.options.rust.limit, range: 1...500)
                        SizeRow(title: "超过上限后清理到", value: $model.options.rust.target, range: 0...model.options.rust.limit)
                        TimeRow(title: "按上限清理时，保留最近编译过的内容", value: $model.options.rust.keepHours, range: 1...168, unit: "小时")
                        TimeRow(title: "超过此时间未编译，删除全部中间产物", value: $model.options.rust.idleDays, range: 1...365, unit: "天")
                    case .go:
                        SizeRow(title: "编译缓存上限", value: $model.options.go.limit, range: 1...500)
                        SizeRow(title: "超过上限后清理到", value: $model.options.go.target, range: 0...model.options.go.limit)
                        TimeRow(title: "按上限清理时，保留最近用过的条目", value: $model.options.go.keepHours, range: 1...168, unit: "小时")
                    default:
                        TimeRow(title: "项目超过此时间没有变动，删除上述目录", value: idle(language), range: 1...365, unit: "天")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: model.options.rust.limit) { _, limit in model.options.rust.target = min(model.options.rust.target, limit) }
        .onChange(of: model.options.go.limit) { _, limit in model.options.go.target = min(model.options.go.target, limit) }
        .confirmationDialog(title, isPresented: Binding { enabling != nil } set: { if !$0 { enabling = nil } }) {
            Button(model.options.automatic ? "启用并清理" : "启用", role: .destructive) {
                if let enabling { model.options.enabled.insert(enabling) }
            }
        } message: {
            Text("这些目录已达到清理条件，\(model.options.automatic ? "1 分钟后" : "开启自动清理后")开始删除，不移到废纸篓。")
        }
    }

    /// 本机有构建产物的语言排在前面
    private var languages: [Language] {
        let found = Set(model.artifacts.map(\.language)).union([.rust, .go])
        return Language.allCases.filter(found.contains) + Language.allCases.filter { !found.contains($0) }
    }

    private var title: String {
        guard let enabling else { return "" }
        let due = model.due(enabling)
        return "启用 \(enabling.name) 并清理已到期的 \(due.count) 个目录，共 \(due.reduce(0) { $0 + $1.reclaimable(model.options) }.size)？"
    }

    private func isEnabled(_ language: Language) -> Binding<Bool> {
        Binding { model.options.enabled.contains(language) } set: { value in
            if !value { model.options.enabled.remove(language) }
            else if model.due(language).isEmpty { model.options.enabled.insert(language) }
            else { enabling = language }
        }
    }

    private func idle(_ language: Language) -> Binding<Double> {
        Binding { Double(model.options.idle(language)) } set: { model.options.idleDays[language.rawValue] = Int($0) }
    }
}

private struct SizeRow: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                Text("\(value.formatted()) GB").monospacedDigit()
                Stepper(title, value: $value, in: range).labelsHidden()
            }
        }
    }
}

private struct TimeRow: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    let unit: String

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                Text("\(value.formatted()) \(unit)").monospacedDigit()
                Stepper(title, value: $value, in: range).labelsHidden()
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
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.folder], allowsMultipleSelection: true) { result in
            for url in (try? result.get()) ?? [] {
                let path = Files.display(url.path)
                if !model.options.roots.contains(path) { model.options.roots.append(path) }
            }
        }
    }

    private func row(_ path: String, isMissing: Bool, remove: @escaping () -> Void) -> some View {
        LabeledContent {
            Button("移除", systemImage: "minus.circle", action: remove).labelStyle(.iconOnly).buttonStyle(.borderless).help("移除")
        } label: {
            Text(Files.display(path)).lineLimit(1).truncationMode(.middle)
            if isMissing { Text("目录不存在") }
        }
    }
}
