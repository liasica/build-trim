import Foundation

let gigabyte = 1e9
let hour: TimeInterval = 3600
let day: TimeInterval = 24 * hour

extension stat {
    var isFolder: Bool { st_mode & S_IFMT == S_IFDIR }
    var modified: Date { Date(timeIntervalSince1970: Double(st_mtimespec.tv_sec) + Double(st_mtimespec.tv_nsec) / 1e9) }
    var changed: Date { Date(timeIntervalSince1970: Double(st_ctimespec.tv_sec)) }
}

struct Usage {
    var size: Int64 = 0
    var newest = Date.distantPast
}

enum Files {
    static let home = NSHomeDirectory()

    static func info(_ path: String) -> stat? {
        var value = stat()
        return lstat(path, &value) == 0 ? value : nil
    }

    static func exists(_ path: String) -> Bool { info(path) != nil }
    static func isFolder(_ path: String) -> Bool { info(path)?.isFolder ?? false }

    static func entries(_ folder: String) -> [(name: String, isFolder: Bool)] {
        guard let stream = opendir(folder) else { return [] }
        defer { closedir(stream) }
        let offset = MemoryLayout<dirent>.offset(of: \.d_name)!
        var result: [(name: String, isFolder: Bool)] = []
        while let entry = readdir(stream) {
            let name = String(cString: (UnsafeRawPointer(entry) + offset).assumingMemoryBound(to: CChar.self))
            if name != ".", name != ".." { result.append((name, entry.pointee.d_type == DT_DIR)) }
        }
        return result
    }

    static func names(_ folder: String) -> [String] { entries(folder).map(\.name).sorted() }

    /// 统计占用的磁盘空间和文件的最近修改时间，硬链接只计一次
    ///
    /// 删除文件会更新所在目录的修改时间，因此目录不参与比较
    static func measure(_ path: String, seen: inout Set<UInt64>) -> Usage {
        var usage = Usage()
        guard let root = strdup(path) else { return usage }
        defer { free(root) }
        var roots: [UnsafeMutablePointer<CChar>?] = [root, nil]
        guard let tree = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return usage }
        defer { fts_close(tree) }
        while let entry = fts_read(tree) {
            switch Int32(entry.pointee.fts_info) {
            case FTS_DP, FTS_DNR, FTS_ERR, FTS_NS: continue
            default: break
            }
            guard let info = entry.pointee.fts_statp?.pointee else { continue }
            if !info.isFolder { usage.newest = max(usage.newest, info.modified) }
            if seen.insert(info.st_ino).inserted { usage.size += Int64(info.st_blocks) * 512 }
        }
        return usage
    }

    static func measure(_ path: String) -> Usage {
        var seen = Set<UInt64>()
        return measure(path, seen: &seen)
    }

    /// 删除文件或目录，不跟随符号链接，返回错误说明
    static func remove(_ path: String) -> String? {
        if removefile(path, nil, removefile_flags_t(REMOVEFILE_RECURSIVE)) == 0 { return nil }
        let code = errno
        return code == ENOENT ? nil : "\(display(path)) 删除失败：\(String(cString: strerror(code)))"
    }

    static func contains(_ folder: String, _ path: String) -> Bool {
        path == folder || path.hasPrefix(folder + "/")
    }

    static func parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
    static func name(_ path: String) -> String { (path as NSString).lastPathComponent }
    static func display(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }

    /// 展开 `~` 并解析符号链接，与 FSEvents 返回的路径一致
    static func resolve(_ path: String) -> String {
        let full = (path as NSString).expandingTildeInPath
        guard let real = realpath(full, nil) else { return full }
        defer { free(real) }
        return String(cString: real)
    }
}
