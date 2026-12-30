import Foundation

struct RustRule: Codable, Equatable {
    var limit = 15.0
    var target = 10.0
    var keepHours = 4.0
    var idleDays = 14.0
}

/// 一次清理或预览的结果
struct Outcome {
    var before: Int64 = 0
    var after: Int64 = 0
    var newest = Date.distantPast
    /// 按规则分别释放的空间
    var reasons: [(rule: String, size: Int64)] = []
    var busy: [String] = []
    var failures: [String] = []
    /// 没有新的构建时，下一次达到清理条件的时间
    var next: Date?

    var freed: Int64 { before - after }
    var detail: String {
        let rules = reasons.filter { $0.size > 0 }.map { "\($0.rule) \($0.size.formatted(.byteCount(style: .file)))" }
        let skipped = busy.isEmpty ? [] : ["正在编译，跳过 " + busy.joined(separator: "、")]
        return (rules + skipped + failures).joined(separator: "；")
    }
}

/// 清理 Rust 项目的 `target` 目录
///
/// 依次执行三条规则，只删除可重新编译出来的中间产物，保留最终的可执行文件和库，以及 `target` 里的其他文件：
/// 1. 每个产物只保留最后一次构建的 `.o`，之前的构建留下的 `.o` 不再被引用
/// 2. 超过指定天数没有编译过的，删除全部中间产物
/// 3. 中间产物超过上限时，从最久没编译的删起，降到目标大小为止，先删项目自身的，再删依赖的
///
/// 正在编译的目录跳过，清理期间启动的 `cargo` 会等待清理结束
enum Rust {
    private static let locks = [".cargo-lock", ".cargo-build-lock", ".cargo-artifact-lock"]
    // 中间产物目录，`deps` 与 `.fingerprint` 仅见于旧版目录结构
    private static let parts = ["incremental", "build", "deps", ".fingerprint"]

    private struct Unit {
        let isDependency: Bool
        let newest: Date
        let size: Int64
        let paths: [String]
    }

    /// 按 `cargo` 写入的标记文件识别 `target` 目录
    static func isTarget(_ path: String) -> Bool {
        guard let head = head(path + "/CACHEDIR.TAG") else { return false }
        return head.contains("created by cargo")
    }

    private static func head(_ path: String) -> String? {
        let file = open(path, O_RDONLY | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = read(file, &buffer, buffer.count)
        return count < 0 ? nil : String(decoding: buffer.prefix(count), as: UTF8.self)
    }

    /// 列出编译配置目录，如 `debug`、`release` 和 `<平台>/release`
    private static func profiles(_ folder: String, depth: Int = 0) -> [String] {
        let entries = Files.entries(folder)
        if entries.contains(where: { !$0.isFolder && locks.contains($0.name) }) { return [folder] }
        guard depth < 2 else { return [] }
        return entries.filter(\.isFolder).map(\.name).sorted().flatMap { profiles(folder + "/" + $0, depth: depth + 1) }
    }

    /// 占用 `cargo` 的文件锁，正在编译时返回 `false`
    private static func lock(_ profile: String, _ handles: inout [Int32]) -> Bool {
        for name in locks {
            let handle = open(profile + "/" + name, O_RDWR | O_CLOEXEC)
            if handle < 0 {
                if errno == ENOENT { continue }
                return false
            }
            handles.append(handle)
            if flock(handle, LOCK_EX | LOCK_NB) != 0 { return false }
        }
        return true
    }

    /// 拆分增量编译的目标文件名 `<产物>.<代码单元>.<构建标识>.rcgu.o`
    private static func object(_ name: String) -> (product: String, build: String)? {
        guard name.hasSuffix(".rcgu.o") else { return nil }
        let parts = name.dropLast(7).split(separator: ".", omittingEmptySubsequences: false)
        func isPlain(_ part: Substring) -> Bool {
            !part.isEmpty && part.utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0) }
        }
        guard parts.count >= 3, let build = parts.last, isPlain(build),
              parts[parts.count - 2].count >= 20, isPlain(parts[parts.count - 2]) else { return nil }
        let product = parts.dropLast(2).joined(separator: ".")
        return product.isEmpty ? nil : (product, String(build))
    }

    /// 取出名称中 `-` 之后、`.` 或结尾之前的 16 位标识
    private static func hash(_ name: String) -> String? {
        let bytes = Array(name.utf8)
        guard bytes.count > 16 else { return nil }
        for start in 0..<(bytes.count - 16) where bytes[start] == 45 {
            let end = start + 17
            guard end == bytes.count || bytes[end] == 46 else { continue }
            let part = bytes[(start + 1)..<end]
            if part.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) { return String(decoding: part, as: UTF8.self) }
        }
        return nil
    }

    /// 列出每个产物除最后一次构建以外的 `.o`
    private static func staleObjects(_ profile: String) -> [String] {
        var folders = [profile + "/deps", profile + "/examples"]
        for package in Files.names(profile + "/build") {
            for unit in Files.names(profile + "/build/" + package) { folders.append("\(profile)/build/\(package)/\(unit)/out") }
        }
        var stale: [String] = []
        for folder in folders {
            var builds: [String: [String: (newest: Date, paths: [String])]] = [:]
            for name in Files.names(folder) {
                guard let object = object(name), let info = Files.info(folder + "/" + name) else { continue }
                var group = builds[object.product]?[object.build] ?? (.distantPast, [])
                group.newest = max(group.newest, info.modified)
                group.paths.append(folder + "/" + name)
                builds[object.product, default: [:]][object.build] = group
            }
            for groups in builds.values where groups.count > 1 {
                let sorted = groups.values.sorted { $0.newest != $1.newest ? $0.newest < $1.newest : $0.paths[0] < $1.paths[0] }
                stale += sorted.dropLast().flatMap(\.paths)
            }
        }
        return stale
    }

    /// 按依赖清单判断是否为项目自身的代码
    private static func isLocal(_ paths: [String]) -> Bool {
        for path in paths {
            let files = path.hasSuffix(".d") ? [path] : Files.names(path + "/out").filter { $0.hasSuffix(".d") }.map { path + "/out/" + $0 }
            for file in files {
                guard let head = head(file) else { continue }
                return !head.contains("/.cargo/registry/") && !head.contains("/.cargo/git/")
            }
        }
        return false
    }

    /// 把中间产物按编译单元分组
    private static func units(_ profile: String) -> [(isDependency: Bool, paths: [String])] {
        var result = Files.names(profile + "/incremental").map { (isDependency: false, paths: ["\(profile)/incremental/\($0)"]) }
        var groups: [String: [String]] = [:]
        for part in parts.dropFirst() {
            for name in Files.names(profile + "/" + part) {
                let path = "\(profile)/\(part)/\(name)"
                if let hash = hash(name) {
                    groups[hash, default: []].append(path)
                } else if part == "build" {
                    for unit in Files.names(path) { groups[name + "/" + unit, default: []].append(path + "/" + unit) }
                }
            }
        }
        for paths in groups.values { result.append((!isLocal(paths), paths)) }
        return result
    }

    /// 清理一个 `target` 目录，`everything` 表示不看规则，删除全部中间产物
    static func trim(_ target: String, rule: RustRule, everything: Bool = false, dryRun: Bool) -> Outcome {
        let whole = Files.measure(target)
        var outcome = Outcome(before: whole.size, newest: whole.newest)
        let now = Date()
        var stale: Int64 = 0, idle: Int64 = 0, excess: Int64 = 0
        var entries: [Unit] = [], seen = Set<UInt64>(), handles: [Int32] = []

        func remove(_ path: String) {
            if !dryRun, let failure = Files.remove(path) { outcome.failures.append(failure) }
        }

        for profile in profiles(target) {
            guard lock(profile, &handles) else {
                outcome.busy.append(String(profile.dropFirst(target.count + 1)))
                continue
            }
            let objects = staleObjects(profile)
            var links: [UInt64: Int] = [:]
            for path in objects {
                guard let info = Files.info(path) else { continue }
                links[info.st_ino, default: 0] += 1
                // 所有硬链接都删除后才释放空间
                if links[info.st_ino] == Int(info.st_nlink) {
                    seen.insert(info.st_ino)
                    stale += Int64(info.st_blocks) * 512
                }
            }
            objects.forEach(remove)
            let found = units(profile).map { unit in
                let usages = unit.paths.map { Files.measure($0, seen: &seen) }
                return Unit(isDependency: unit.isDependency, newest: usages.map(\.newest).max() ?? .distantPast,
                            size: usages.reduce(0) { $0 + $1.size }, paths: unit.paths)
            }
            guard let latest = found.map(\.newest).max() else { continue }
            let deadline = latest + rule.idleDays * day
            if everything || deadline < now {
                idle += found.reduce(0) { $0 + $1.size }
                for part in parts { remove(profile + "/" + part) }
            } else {
                entries += found
                outcome.next = min(outcome.next ?? .distantFuture, deadline)
            }
        }

        var total = entries.reduce(0) { $0 + $1.size }
        if Double(total) > rule.limit * gigabyte {
            entries.sort {
                if $0.isDependency != $1.isDependency { return !$0.isDependency }
                return $0.newest != $1.newest ? $0.newest < $1.newest : $0.size < $1.size
            }
            let recent = now - rule.keepHours * hour
            var kept: Date?
            for unit in entries {
                if Double(total) <= rule.target * gigabyte { break }
                if unit.newest < recent {
                    unit.paths.forEach(remove)
                    total -= unit.size
                    excess += unit.size
                } else {
                    kept = min(kept ?? .distantFuture, unit.newest)
                }
            }
            if Double(total) > rule.limit * gigabyte, let kept {
                outcome.next = min(outcome.next ?? .distantFuture, kept + rule.keepHours * hour)
            }
        }
        handles.forEach { close($0) }
        outcome.reasons = [("旧构建的目标文件", stale), (everything ? "全部中间产物" : "闲置的中间产物", idle), ("超出上限的中间产物", excess)]
        outcome.after = dryRun ? outcome.before - stale - idle - excess : Files.measure(target).size
        return outcome
    }
}
