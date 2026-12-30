import Foundation

struct Options: Codable, Equatable {
    var automatic = true
    var menuBar = true
    var roots = ["~/projects", "~/.codex/worktrees", "~/.claude/worktrees"]
    var excluded: [String] = []
    var enabled: Set<Language> = [.rust, .go]
    var rust = RustRule()
    var go = GoRule()
    var idleDays: [String: Int] = [:]
    /// 自动更新，未设置时为开启
    var updates: Bool?

    func idle(_ language: Language) -> Int { idleDays[language.rawValue] ?? 30 }
    func isExcluded(_ path: String) -> Bool { excluded.contains { Files.contains($0, path) } }
    func cleans(_ item: Artifact) -> Bool {
        automatic && enabled.contains(item.language) && !isExcluded(item.path)
    }
}

/// 一个构建产物目录
struct Artifact: Codable, Identifiable, Hashable {
    let path: String
    let language: Language
    var size: Int64 = 0
    /// 所在项目最近一次变动的时间，Rust 与 Go 为最近一次编译的时间
    var active = Date.distantPast
    /// Rust 与 Go 下一次达到清理条件的时间
    var next: Date?
    /// Rust 与 Go 按规则可以释放的空间
    var excess: Int64 = 0
    /// 有文件纳入了版本控制，不清理
    var isTracked = false

    var id: String { path }
    var project: String { Files.parent(path) }
    var title: String {
        if language == .go { return "Go 编译缓存" }
        if Files.parent(path) == Catalog.derivedData {
            let name = Files.name(path)
            return name.lastIndex(of: "-").map { String(name[..<$0]) } ?? name
        }
        let name = Files.display(project)
        return name.hasPrefix("~/projects/") ? String(name.dropFirst(11)) : name
    }

    func deadline(_ options: Options) -> Date? {
        guard !isTracked, !options.isExcluded(path) else { return nil }
        return language.isPartial ? next : active + Double(options.idle(language)) * day
    }

    func reclaimable(_ options: Options, now: Date = Date()) -> Int64 {
        if language.isPartial { return options.isExcluded(path) ? 0 : excess }
        return deadline(options).map { $0 <= now ? size : 0 } ?? 0
    }
}

struct Record: Codable, Identifiable, Hashable {
    enum Result: String, Codable { case cleaned, skipped, failed }

    var id = UUID()
    var date = Date()
    let path: String
    let language: Language
    let title: String
    let isManual: Bool
    let result: Result
    let before: Int64
    let after: Int64
    let detail: String

    var freed: Int64 { max(0, before - after) }
}

struct Index: Codable {
    var event: UInt64
    var volumes: [String: String]
    var saved: Date
    var artifacts: [Artifact]
    var pending: [String]
}

struct Store {
    let folder: String

    init() {
        let arguments = CommandLine.arguments
        if let flag = arguments.firstIndex(of: "--data"), flag + 1 < arguments.count {
            folder = (arguments[flag + 1] as NSString).expandingTildeInPath
        } else {
            folder = Files.home + "/Library/Application Support/Build Trim"
        }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    }

    private func url(_ name: String) -> URL { URL(fileURLWithPath: folder + "/" + name) }

    private func load<T: Decodable>(_ name: String) -> T? {
        (try? Data(contentsOf: url(name))).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private func save<T: Encodable>(_ value: T, _ name: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        do { try encoder.encode(value).write(to: url(name), options: .atomic) }
        catch { NSLog("%@ 保存失败：%@", name, error.localizedDescription) }
    }

    func loadOptions() -> Options { load("options.json") ?? Options() }
    func save(_ options: Options) { save(options, "options.json") }
    func loadIndex() -> Index? { load("index.json") }
    func save(_ index: Index) { save(index, "index.json") }

    /// 日志每行一条，按时间先后排列
    func loadLog() -> [Record] {
        guard let text = try? String(contentsOf: url("log.jsonl"), encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        return text.split(separator: "\n").compactMap { try? decoder.decode(Record.self, from: Data($0.utf8)) }
    }

    func append(_ record: Record) {
        guard var data = try? JSONEncoder().encode(record) else { return }
        data.append(10)
        let path = url("log.jsonl").path
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        guard let file = FileHandle(forWritingAtPath: path) else { return }
        defer { try? file.close() }
        _ = try? file.seekToEnd()
        try? file.write(contentsOf: data)
    }

    func clearLog() { try? FileManager.default.removeItem(at: url("log.jsonl")) }
}
