import Observation
import ServiceManagement
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case overview, projects, log

    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: "概览"
        case .projects: "项目"
        case .log: "清理日志"
        }
    }
    var symbol: String {
        switch self {
        case .overview: "chart.bar.xaxis"
        case .projects: "folder"
        case .log: "list.bullet.rectangle"
        }
    }
}

extension Int64 {
    var size: String { formatted(.byteCount(style: .file, spellsOutZero: false)) }
}

@MainActor @Observable
final class Model {
    static let shared = Model()

    private let store: Store
    private let engine: Engine
    private(set) var snapshot = Snapshot()
    private(set) var log: [Record]
    private(set) var isPreviewing = false
    private(set) var isCleaning = false
    private(set) var loginStatus = SMAppService.mainApp.status
    var loginError: String?
    var page: Page? = .overview
    var proposals: [Proposal]?
    var options: Options {
        didSet {
            guard options != oldValue else { return }
            store.save(options)
            engine.apply(options)
        }
    }

    private init() {
        store = Store()
        let options = store.loadOptions()
        self.options = options
        log = store.loadLog().reversed()
        engine = Engine(store: store, options: options)
    }

    func start() {
        engine.updated = { [weak self] snapshot in MainActor.assumeIsolated { self?.snapshot = snapshot } }
        engine.recorded = { [weak self] record in MainActor.assumeIsolated { self?.log.insert(record, at: 0) } }
        engine.start()
    }

    func stop(_ done: @escaping () -> Void) { engine.stop(done) }

    // MARK: 状态

    var artifacts: [Artifact] { snapshot.artifacts }
    var total: Int64 { artifacts.reduce(0) { $0 + $1.size } }
    var reclaimable: Int64 { artifacts.reduce(0) { $0 + $1.reclaimable(options) } }
    var freed: Int64 {
        let start = Date() - 30 * day
        return log.prefix { $0.date > start }.reduce(0) { $0 + $1.freed }
    }
    var isScanning: Bool { snapshot.phase == .starting || snapshot.phase == .scanning }
    var canClean: Bool { !isScanning && !isPreviewing && !isCleaning }

    var status: String {
        if isPreviewing { return "正在计算可清理的内容" }
        if let path = snapshot.working { return "正在处理 \(artifacts.first { $0.path == path }?.title ?? Files.display(path))" }
        switch snapshot.phase {
        case .starting, .scanning: return "正在扫描"
        case .failed: return "无法监听目录变动，请重新扫描"
        case .watching: return options.automatic ? "正在监听" : "正在监听，自动清理已关闭"
        }
    }

    struct Share: Identifiable {
        let language: Language
        let size: Int64
        let reclaimable: Int64
        let count: Int
        var id: Language { language }
    }

    var shares: [Share] {
        Dictionary(grouping: artifacts, by: \.language).map { language, items in
            Share(language: language, size: items.reduce(0) { $0 + $1.size },
                  reclaimable: items.reduce(0) { $0 + $1.reclaimable(options) }, count: items.count)
        }
        .sorted { $0.size > $1.size }
    }

    /// 启用后会立即达到清理条件的目录
    func due(_ language: Language) -> [Artifact] {
        artifacts.filter { $0.language == language && $0.reclaimable(options) > 0 }
    }

    // MARK: 操作

    func rescan() { engine.rescan() }

    func preview() {
        guard canClean else { return }
        isPreviewing = true
        engine.preview { [weak self] result in
            MainActor.assumeIsolated {
                self?.isPreviewing = false
                self?.proposals = result
            }
        }
    }

    func clean(_ paths: [String], everything: Bool) {
        guard !isCleaning else { return }
        isCleaning = true
        engine.clean(paths, everything: everything) { [weak self] in
            MainActor.assumeIsolated { self?.isCleaning = false }
        }
    }

    func exclude(_ paths: [String]) { options.excluded = Array(Set(options.excluded).union(paths)).sorted() }
    func include(_ paths: [String]) { options.excluded.removeAll { item in paths.contains { Files.contains(item, $0) } } }

    func clearLog() {
        store.clearLog()
        log = []
    }

    func reveal(_ paths: [String]) {
        NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
    }

    func setLogin(_ isEnabled: Bool) {
        loginError = nil
        do {
            if isEnabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = error.localizedDescription
        }
        loginStatus = SMAppService.mainApp.status
    }
}
