import Foundation

struct GoRule: Codable, Equatable {
    var limit = 30.0
    var target = 20.0
    var keepHours = 2.0
}

/// 按大小清理 Go 编译缓存
///
/// 总大小超过上限时，从最久没用的条目删起，降到目标大小为止，最近用过的条目不删
enum Go {
    /// `GOCACHE` 的位置，未用 `go env -w` 设置时为系统缓存目录
    static let cache: String = {
        let settings = (try? String(contentsOfFile: Files.home + "/Library/Application Support/go/env", encoding: .utf8)) ?? ""
        if let custom = settings.split(separator: "\n").first(where: { $0.hasPrefix("GOCACHE=") }) {
            return Files.resolve(String(custom.dropFirst(8)))
        }
        return Files.resolve("~/Library/Caches") + "/go-build"
    }()

    // Go 使用缓存条目时最多每小时更新一次修改时间，判断最近使用时按此放宽
    private static let interval = hour

    private struct Entry {
        let modified: Date
        let size: Int64
        let path: String
    }

    static func isCache(_ path: String) -> Bool {
        (try? String(contentsOfFile: path + "/README", encoding: .utf8))?.contains("Go build system") ?? false
    }

    private static func isHex(_ part: Substring) -> Bool {
        part.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// 可执行文件的缓存条目是目录
    private static func size(_ path: String, _ info: stat) -> Int64 {
        guard info.isFolder else { return Int64(info.st_size) }
        return Files.entries(path).reduce(0) { total, entry in
            let child = path + "/" + entry.name
            return total + (Files.info(child).map { size(child, $0) } ?? 0)
        }
    }

    /// 列出 `00` 至 `ff` 子目录中的缓存条目
    private static func scan(_ cache: String) -> [Entry] {
        var entries: [Entry] = []
        for folder in Files.entries(cache) where folder.isFolder && folder.name.count == 2 && isHex(folder.name[...]) {
            for name in Files.entries("\(cache)/\(folder.name)").map(\.name) {
                guard name.utf8.count == 66, name.hasSuffix("-a") || name.hasSuffix("-d"), isHex(name.dropLast(2)) else { continue }
                let path = "\(cache)/\(folder.name)/\(name)"
                if let info = Files.info(path) { entries.append(Entry(modified: info.modified, size: size(path, info), path: path)) }
            }
        }
        return entries
    }

    static func trim(_ cache: String, rule: GoRule, everything: Bool = false, dryRun: Bool) -> Outcome {
        var entries = scan(cache)
        var outcome = Outcome()
        outcome.before = entries.reduce(0) { $0 + $1.size }
        outcome.after = outcome.before
        outcome.newest = entries.map(\.modified).max() ?? .distantPast
        guard isCache(cache), everything || Double(outcome.before) > rule.limit * gigabyte else { return outcome }
        if everything, Processes.isRunning("go") {
            outcome.busy = ["go"]
            return outcome
        }

        entries.sort { $0.modified != $1.modified ? $0.modified < $1.modified : $0.path < $1.path }
        let kept = rule.keepHours * hour + interval
        let cutoff = everything ? Date.distantFuture : Date() - kept
        var oldest: Date?
        for entry in entries {
            if !everything, Double(outcome.after) <= rule.target * gigabyte { break }
            if entry.modified >= cutoff {
                oldest = entry.modified
                break
            }
            if !dryRun {
                // 扫描之后又被使用的条目保留
                if let info = Files.info(entry.path), info.modified >= cutoff { continue }
                if let failure = Files.remove(entry.path) {
                    outcome.failures.append(failure)
                    continue
                }
            }
            outcome.after -= entry.size
        }
        if Double(outcome.after) > rule.limit * gigabyte, let oldest { outcome.next = oldest + kept }
        outcome.reasons = [(everything ? "全部缓存条目" : "最久没用的缓存条目", outcome.freed)]
        return outcome
    }
}
