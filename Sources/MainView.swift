import SwiftUI

struct MainView: View {
    @Environment(Model.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar().navigationSplitViewColumnWidth(min: 228, ideal: 236, max: 300)
        } detail: {
            switch model.page ?? .overview {
            case .overview: OverviewView()
            case .projects: ProjectsView(language: nil)
            case .language(let language): ProjectsView(language: language).id(language)
            case .log: LogView()
            }
        }
        .frame(minWidth: 860, minHeight: 540)
        .containerBackground(for: .window) { Backdrop(haze: model.page ?? .overview == .overview ? 0 : 0.55) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if model.isBusy {
                    ProgressView().controlSize(.small).padding(.horizontal, 8).help(model.status)
                } else {
                    Button("重新扫描", systemImage: "arrow.clockwise") { model.rescan() }
                        .help("重新查找并统计全部产物目录").disabled(!model.canClean)
                }
            }
            if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
            ToolbarItem(placement: .primaryAction) {
                Button { model.preview() } label: { Text("立即清理").padding(.horizontal, 6) }
                    .prominent().disabled(!model.canClean)
            }
        }
        .sheet(isPresented: Binding { model.proposals != nil } set: { if !$0 { model.proposals = nil } }) {
            CleanView(proposals: model.proposals ?? [])
        }
    }
}

private struct Sidebar: View {
    @Environment(Model.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model
        List(selection: $model.page) {
            Section {
                Label("概览", systemImage: "drop.halffull").tag(Page.overview)
                Label("项目", systemImage: "folder").tag(Page.projects)
                Label("清理日志", systemImage: "clock.arrow.circlepath").tag(Page.log)
            }
            if !model.shares.isEmpty {
                Section("语言") {
                    ForEach(model.shares) { share in
                        HStack {
                            Label { Text(share.language.name) } icon: { Emblem(language: share.language, size: 20) }
                            Spacer(minLength: 4)
                            Text(share.size.size).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .tag(Page.language(share.language))
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let version = Updater.shared.pending {
                Button { openWindow(id: "update") } label: {
                    Label("更新到 \(version)", systemImage: "arrow.down.circle.fill")
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .contentShape(.capsule)
                        .floating(in: .capsule)
                }
                .buttonStyle(.plain)
                .padding(12)
            }
        }
    }
}
