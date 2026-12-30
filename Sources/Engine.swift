import Foundation

struct Snapshot {
    enum Phase { case starting, scanning, watching, failed }

    var phase = Phase.starting
    var artifacts: [Artifact] = []
    /// 有变动、等待构建结束的目录
    var waiting: Set<String> = []
    var working: String?
    var changes: [Change] = []
}

struct Change: Identifiable, Hashable {
    let project: String
    let date: Date
    var id: String { project }
}

struct Proposal: Identifiable, Hashable {
    let artifact: Artifact
    let size: Int64
    let detail: String
    var id: String { artifact.path }
}

/// 根据系统推送的目录变动维护产物清单，并在构建结束或闲置到期时清理
///
/// 没有变动时只保留一个定时器，指向最近的到期时间
final class Engine {
    private struct Pending {
        var first: Date
        var last: Date
    }

    // 目录停止变动多久后视为构建结束
    private static let quiet: TimeInterval = 60
    // 持续变动时的最长等待时间
    private static let patience: TimeInterval = 30 * 60
    // 同一目录两次处理的最短间隔
    private static let interval: TimeInterval = 10 * 60
    // 同时统计的目录数，文件系统的开销随并发数成倍增加
    private static let width = 3
    // 低于此值的自动清理不记入日志
    private static let trivial: Int64 = 10_000_000

    private let queue = DispatchQueue(label: "com.liasica.build-trim.engine", qos: .utility)
    private let store: Store
    private lazy var watcher = Watcher { [weak self] batch in
        self?.queue.async { self?.handle(batch) }
    }

    private var options: Options
    private var roots: [String] = []
    private var artifacts: [String: Artifact] = [:]
    private var pending: [String: Pending] = [:]
    private var handled: [String: Date] = [:]
    private var changes: [Change] = []
    private var phase = Snapshot.Phase.starting
    private var working: String?
    private var event: UInt64 = 0
    // 补发历史变动期间，以上次保存的时间判断目录是否移动过
    private var replaying: Date?
    // 启动和修改设置之后留出的等待时间
    private var settled = Date() + 60
    private var timer: DispatchSourceTimer?
    private var isSaving = false

    var updated: ((Snapshot) -> Void)?
    var recorded: ((Record) -> Void)?

    init(store: Store, options: Options) {
        self.store = store
        self.options = options
    }

    // MARK: 启动与设置

    func start() {
        queue.async { [self] in
            resolveRoots()
            let index = store.loadIndex()
            for item in index?.artifacts ?? [] where Files.isFolder(item.path) { artifacts[item.path] = item }
            if let index, index.volumes == volumes(), index.saved > Date() - 7 * day {
                index.pending.forEach { mark($0) }
                replaying = index.saved
                event = index.event
                if open(since: index.event) { phase = .watching } else { rebuild() }
            } else {
                rebuild()
            }
            finish()
        }
    }

    func apply(_ value: Options) {
        queue.async { [self] in
            let old = options
            options = value
            settled = Date() + 60
            if old.roots != value.roots {
                resolveRoots()
                rebuild()
            } else if old.rust != value.rust || old.go != value.go || old.enabled != value.enabled || old.automatic != value.automatic {
                for item in artifacts.values where item.language.isPartial { mark(item.path) }
            }
            finish()
        }
    }

    func rescan() {
        queue.async { [self] in
            rebuild()
            finish()
        }
    }

    func stop(_ done: @escaping () -> Void) {
        queue.async { [self] in
            watcher.close()
            timer?.cancel()
            persist()
            DispatchQueue.main.async(execute: done)
        }
    }

    private func resolveRoots() {
        var result: [String] = []
        for root in options.roots.map(Files.resolve).sorted() where !result.contains(where: { Files.contains($0, root) }) {
            result.append(root)
        }
        roots = result
    }

    private func volumes() -> [String: String] {
        var result: [String: String] = [:]
        for root in roots { result[root] = Watcher.volume(root) ?? "" }
        return result
    }

    private func open(since: UInt64?) -> Bool {
        let opened = watcher.open(roots + [Go.cache, Catalog.derivedData], since: since)
        if !opened { phase = .failed }
        return opened
    }

    /// 重新查找并统计全部产物目录
    private func rebuild() {
        replaying = nil
        event = FSEventsGetCurrentEventId()
        let opened = open(since: nil)
        phase = .scanning
        publish()
        let found = survey()
        artifacts = artifacts.filter { found[$0.key] == $0.value.language }
        for (path, language) in found where artifacts[path] == nil { artifacts[path] = Artifact(path: path, language: language) }
        publish()

        Engine.parallel(Array(artifacts.values), body: { [options] in Engine.measure($0, options: options) }) { count, item in
            artifacts[item.path] = item
            if count.isMultiple(of: 40) { publish() }
        }
        for item in artifacts.values where item.excess > 0 { mark(item.path) }
        phase = opened ? .watching : .failed
    }

    /// 并行处理，`collect` 逐个接收已完成的数量和结果
    private static func parallel<Item, Result>(_ items: [Item], body: (Item) -> Result, collect: (Int, Result) -> Void) {
        let lock = NSLock()
        var started = 0, finished = 0
        DispatchQueue.concurrentPerform(iterations: width) { _ in
            while true {
                let index = lock.withLock {
                    started += 1
                    return started - 1
                }
                guard index < items.count else { return }
                let result = body(items[index])
                lock.withLock {
                    finished += 1
                    collect(finished, result)
                }
            }
        }
    }

    private func survey() -> [String: Language] {
        var found: [String: Language] = [:]
        for root in roots {
            if let language = Catalog.recognize(root) { found[root] = language }
            else { Catalog.discover(root) { found[$0] = $1 } }
        }
        if Go.isCache(Go.cache) { found[Go.cache] = .go }
        for path in Catalog.derived() { found[path] = .swift }
        return found
    }

    /// 统计占用和最近活动时间，Rust 与 Go 同时预览可以释放的空间
    private static func measure(_ item: Artifact, options: Options) -> Artifact {
        var item = item
        if item.language.isPartial {
            update(&item, trim(item, options: options, dryRun: true), dryRun: true)
        } else {
            let usage = Files.measure(item.path)
            item.size = usage.size
            item.active = max(item.active, usage.newest, activity(item))
        }
        return item
    }

    /// 从源文件和 Git 记录判断最近活动时间
    private static func activity(_ item: Artifact) -> Date {
        let own = Files.info(item.path)?.modified ?? .distantPast
        guard item.project != Catalog.derivedData else { return own }
        let recent = max(own, Git.latest(item.project) ?? .distantPast)
        return recent > Date() - day ? recent : max(recent, Catalog.newest(item.project))
    }

    private static func trim(_ item: Artifact, options: Options, everything: Bool = false, dryRun: Bool) -> Outcome {
        item.language == .rust
            ? Rust.trim(item.path, rule: options.rust, everything: everything, dryRun: dryRun)
            : Go.trim(item.path, rule: options.go, everything: everything, dryRun: dryRun)
    }

    private static func update(_ item: inout Artifact, _ outcome: Outcome, dryRun: Bool) {
        item.size = dryRun ? outcome.before : outcome.after
        item.excess = dryRun ? outcome.freed : 0
        item.active = outcome.newest
        item.next = dryRun && outcome.freed > 0 ? Date() : outcome.next
        // 正在编译的部分在下次变动后处理，没有变动时一小时后重试
        if !dryRun, !outcome.busy.isEmpty { item.next = min(item.next ?? .distantFuture, Date() + hour) }
    }

    // MARK: 目录变动

    private enum Place {
        case artifact(String)
        case project
        case ignored
    }

    private func handle(_ batch: Batch) {
        guard phase == .watching else { return }
        let now = Date()
        event = max(event, batch.last)
        let count = artifacts.count
        var isChanged = !batch.lost.isEmpty
        for path in batch.lost {
            if case .artifact(let path) = locate(path) { mark(path) }
            else { discover(path, since: nil) }
        }

        var projects: [String: [String]] = [:]
        for path in artifacts.keys { projects[Files.parent(path), default: []].append(path) }
        var plain = Set<String>()
        for folder in batch.folders.sorted() {
            switch locate(folder, plain: &plain) {
            case .artifact(let path):
                mark(path)
                touch([path], now)
                isChanged = true
            case .project:
                // 项目内任一文件变动都算作该项目的活动
                var ancestor = folder
                var isNoted = false
                while ancestor.count > 1 {
                    if let paths = projects[ancestor] {
                        if touch(paths, now, noted: !isNoted) { isChanged = true }
                        isNoted = true
                    }
                    ancestor = Files.parent(ancestor)
                }
                discover(folder, since: replaying ?? now - 60)
            case .ignored: break
            }
        }

        let changed = batch.folders.union(batch.lost)
        for path in artifacts.keys where !Files.isFolder(path) {
            var ancestor = path
            while ancestor.count > 1, !changed.contains(ancestor) { ancestor = Files.parent(ancestor) }
            if ancestor.count > 1 {
                forget(path)
                isChanged = true
            }
        }
        if batch.isCurrent { replaying = nil }
        if isChanged || artifacts.count != count { finish() }
    }

    private func locate(_ folder: String) -> Place {
        var plain = Set<String>()
        return locate(folder, plain: &plain)
    }

    /// 判断变动的目录属于哪个产物，`plain` 记录已确认不是产物的目录
    private func locate(_ folder: String, plain: inout Set<String>) -> Place {
        if Files.contains(Go.cache, folder) {
            if artifacts[Go.cache] == nil, Go.isCache(Go.cache) { add(Go.cache, .go) }
            return artifacts[Go.cache] == nil ? .ignored : .artifact(Go.cache)
        }
        if Files.contains(Catalog.derivedData, folder) {
            for path in Catalog.derived() where Files.contains(path, folder) {
                add(path, .swift)
                return .artifact(path)
            }
            return .ignored
        }
        guard let root = roots.first(where: { Files.contains($0, folder) }) else { return .ignored }
        var path = root
        for part in folder.dropFirst(root.count).split(separator: "/") {
            path += "/" + part
            if artifacts[path] != nil { return .artifact(path) }
            if plain.contains(path) { continue }
            if let language = Catalog.recognize(path) {
                add(path, language)
                return .artifact(path)
            }
            if Catalog.skipped.contains(String(part)) { return .ignored }
            plain.insert(path)
        }
        return .project
    }

    private func discover(_ folder: String, since: Date?) {
        Catalog.discover(folder, since: since, known: { artifacts[$0] != nil }, found: add)
    }

    private func add(_ path: String, _ language: Language) {
        guard artifacts[path] == nil else { return }
        artifacts[path] = Artifact(path: path, language: language, active: Date())
        mark(path)
    }

    private func forget(_ path: String) {
        artifacts[path] = nil
        pending[path] = nil
        handled[path] = nil
    }

    private func mark(_ path: String) {
        let now = Date()
        pending[path] = Pending(first: pending[path]?.first ?? now, last: now)
    }

    /// 更新活动时间，一分钟内的重复活动返回 `false`
    @discardableResult
    private func touch(_ paths: [String], _ date: Date, noted: Bool = true) -> Bool {
        let paths = paths.filter { path in artifacts[path].map { date.timeIntervalSince($0.active) >= 60 } ?? false }
        for path in paths { artifacts[path]?.active = date }
        guard let path = paths.first else { return false }
        guard noted, let item = artifacts[path] else { return true }
        changes.removeAll { $0.project == item.title }
        changes.insert(Change(project: item.title, date: date), at: 0)
        changes = Array(changes.prefix(8))
        return true
    }

    // MARK: 调度

    private func ready(_ path: String, _ value: Pending) -> Date {
        let date = min(value.last + Engine.quiet, value.first + Engine.patience)
        return max(date, (handled[path] ?? .distantPast) + Engine.interval)
    }

    private func deadline(_ item: Artifact) -> Date? {
        guard options.cleans(item), pending[item.path] == nil, let date = item.deadline(options) else { return nil }
        return max(date, settled, (handled[item.path] ?? .distantPast) + hour)
    }

    /// 把定时器指向最近的到期时间
    private func schedule() {
        timer?.cancel()
        timer = nil
        let dates = pending.map { ready($0.key, $0.value) } + artifacts.values.compactMap(deadline)
        guard phase == .watching, let next = dates.min() else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(wallDeadline: .now() + max(1, next.timeIntervalSinceNow), leeway: .seconds(2))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    private func tick() {
        let now = Date()
        let due = pending.filter { ready($0.key, $0.value) <= now }.map(\.key)
            + artifacts.values.filter { item in deadline(item).map { $0 <= now } ?? false }.map(\.path)
        for path in due.sorted() { process(path) }
        finish()
    }

    private func process(_ path: String) {
        pending[path] = nil
        guard var item = artifacts[path] else { return }
        guard Files.isFolder(path) else { return forget(path) }
        item.isTracked = false
        handled[path] = Date()
        working = path
        publish()
        defer { working = nil }

        guard options.cleans(item) else {
            artifacts[path] = Engine.measure(item, options: options)
            return
        }
        if item.language.isPartial {
            trim(item, isManual: false)
        } else {
            let item = Engine.measure(item, options: options)
            artifacts[path] = item
            if item.reclaimable(options) > 0 { sweep(item, isManual: false) }
        }
    }

    private func finish() {
        schedule()
        publish()
        guard !isSaving else { return }
        isSaving = true
        queue.asyncAfter(deadline: .now() + 10) { [self] in
            isSaving = false
            persist()
        }
    }

    private func persist() {
        guard phase == .watching else { return }
        store.save(Index(event: event, volumes: volumes(), saved: Date(),
                         artifacts: artifacts.values.sorted { $0.path < $1.path }, pending: pending.keys.sorted()))
    }

    private func publish() {
        guard let updated else { return }
        let snapshot = Snapshot(phase: phase, artifacts: Array(artifacts.values), waiting: Set(pending.keys), working: working, changes: changes)
        DispatchQueue.main.async { updated(snapshot) }
    }

    // MARK: 清理

    private func trim(_ item: Artifact, everything: Bool = false, isManual: Bool) {
        var item = item
        let outcome = Engine.trim(item, options: options, everything: everything, dryRun: false)
        Engine.update(&item, outcome, dryRun: false)
        artifacts[item.path] = item
        if isManual || outcome.freed >= Engine.trivial || !outcome.failures.isEmpty {
            let result: Record.Result = !outcome.failures.isEmpty ? .failed : outcome.freed == 0 ? .skipped : .cleaned
            record(item, result, outcome.before, outcome.after,
                   outcome.detail.isEmpty ? "没有符合规则的内容" : outcome.detail, isManual)
        }
    }

    /// 删除整个产物目录
    private func sweep(_ item: Artifact, isManual: Bool) {
        let isDerived = item.project == Catalog.derivedData
        guard isDerived || Catalog.recognize(item.path) == item.language else { return forget(item.path) }
        if !isDerived, Git.tracks(item.path) {
            artifacts[item.path]?.isTracked = true
            if isManual { record(item, .skipped, item.size, item.size, "有文件纳入了 Git，未删除", isManual) }
            return
        }
        if !isDerived, let process = Processes.working(in: item.project) {
            if isManual { record(item, .skipped, item.size, item.size, "\(process) 正在项目目录中运行，未删除", isManual) }
            return
        }
        let detail = isManual ? "删除整个目录" : "闲置超过 \(options.idle(item.language)) 天"
        if let failure = Files.remove(item.path) {
            let rest = Files.measure(item.path).size
            artifacts[item.path]?.size = rest
            record(item, .failed, item.size, rest, failure, isManual)
        } else {
            forget(item.path)
            record(item, .cleaned, item.size, 0, detail, isManual)
        }
    }

    private func record(_ item: Artifact, _ result: Record.Result, _ before: Int64, _ after: Int64, _ detail: String, _ isManual: Bool) {
        let record = Record(path: item.path, language: item.language, title: item.title, isManual: isManual, result: result,
                            before: before, after: after, detail: detail)
        store.append(record)
        if let recorded { DispatchQueue.main.async { recorded(record) } }
    }

    /// 按当前规则列出可以清理的内容，包括未启用自动清理的语言
    func preview(_ done: @escaping ([Proposal]) -> Void) {
        queue.async(qos: .userInitiated, flags: .enforceQoS) { [self] in
            let result = proposals()
            finish()
            DispatchQueue.main.async { done(result) }
        }
    }

    private func proposals() -> [Proposal] {
        let items = artifacts.values.filter { !options.isExcluded($0.path) && Files.isFolder($0.path) }
        var result: [Proposal] = []
        Engine.parallel(items, body: { [options] in Engine.propose($0, options: options) }) { _, value in
            artifacts[value.item.path] = value.item
            if let proposal = value.proposal { result.append(proposal) }
        }
        return result.sorted { $0.size > $1.size }
    }

    private static func propose(_ item: Artifact, options: Options) -> (item: Artifact, proposal: Proposal?) {
        var item = item
        if item.language.isPartial {
            let outcome = trim(item, options: options, dryRun: true)
            update(&item, outcome, dryRun: true)
            return (item, outcome.freed > 0 ? Proposal(artifact: item, size: outcome.freed, detail: outcome.detail) : nil)
        }
        guard item.reclaimable(options) > 0 else { return (item, nil) }
        item.active = max(item.active, activity(item))
        item.isTracked = item.project != Catalog.derivedData && Git.tracks(item.path)
        guard item.reclaimable(options) > 0 else { return (item, nil) }
        return (item, Proposal(artifact: item, size: item.size, detail: "闲置超过 \(options.idle(item.language)) 天"))
    }

    /// 手动清理，`everything` 表示不看规则，删除全部中间产物
    func clean(_ paths: [String], everything: Bool, _ done: @escaping () -> Void) {
        queue.async(qos: .userInitiated, flags: .enforceQoS) { [self] in
            for path in paths {
                guard let item = artifacts[path], Files.isFolder(path) else { continue }
                working = path
                publish()
                if item.language.isPartial { trim(item, everything: everything, isManual: true) }
                else { sweep(item, isManual: true) }
            }
            working = nil
            finish()
            DispatchQueue.main.async(execute: done)
        }
    }

    // MARK: 命令行

    /// 查找并清理一次，只处理已启用的语言
    func runOnce(dryRun: Bool) {
        resolveRoots()
        let stamp = Date().formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)", timeZone: .current, calendar: .current))
        func size(_ value: Int64) -> String { String(format: "%.1f GB", Double(value) / gigabyte) }
        for (path, language) in survey().sorted(by: { $0.key < $1.key }) where options.enabled.contains(language) && !options.isExcluded(path) {
            let item = Artifact(path: path, language: language)
            if language.isPartial {
                let outcome = Engine.trim(item, options: options, dryRun: dryRun)
                if dryRun || outcome.freed >= Engine.trivial {
                    print("\(stamp) \(dryRun ? "将清理" : "已清理") \(path)，\(size(outcome.before)) -> \(size(outcome.after))")
                }
                if !outcome.busy.isEmpty { print("\(stamp) \(path) 正在编译，跳过 \(outcome.busy.joined(separator: "、"))") }
            } else {
                let item = Engine.measure(item, options: options)
                guard item.reclaimable(options) > 0, !Git.tracks(path) else { continue }
                if !dryRun {
                    artifacts[path] = item
                    sweep(item, isManual: false)
                }
                if dryRun || !Files.exists(path) { print("\(stamp) \(dryRun ? "将删除" : "已删除") \(path)，\(size(item.size))") }
            }
        }
    }
}
