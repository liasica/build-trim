import Foundation

enum Processes {
    // 停在项目目录中的终端不算正在使用
    private static let shells: Set<String> = ["zsh", "bash", "fish", "sh", "login", "tmux"]

    private static func all() -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 256)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(max(0, Int(count))).filter { $0 > 0 && $0 != getpid() }
    }

    private static func name(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        proc_name(pid, &buffer, UInt32(buffer.count))
        return String(cString: buffer)
    }

    static func isRunning(_ target: String) -> Bool { all().contains { name($0) == target } }

    /// 返回以该目录或其子目录为工作目录的进程名称
    static func working(in folder: String) -> String? {
        for pid in all() {
            var info = proc_vnodepathinfo()
            let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { continue }
            let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            guard Files.contains(folder, path) else { continue }
            let name = name(pid)
            if !shells.contains(name) { return name }
        }
        return nil
    }
}

enum Git {
    /// 目录中是否有纳入版本控制的文件
    static func tracks(_ path: String) -> Bool {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", Files.parent(path), "ls-files", "--", Files.name(path)]
        process.environment = ["HOME": Files.home, "PATH": "/usr/bin:/bin", "GIT_OPTIONAL_LOCKS": "0"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return true }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return !data.isEmpty
    }

    /// 所在仓库最近一次提交、检出或拉取的时间
    static func latest(_ folder: String) -> Date? {
        var folder = folder
        while folder.count > 1 {
            let path = folder + "/.git"
            if let info = Files.info(path) {
                var directory = path
                if !info.isFolder {
                    // 工作树的 `.git` 是指向实际位置的文件
                    guard let text = try? String(contentsOfFile: path, encoding: .utf8), text.hasPrefix("gitdir: ") else { return nil }
                    directory = text.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !directory.hasPrefix("/") { directory = folder + "/" + directory }
                }
                return Files.info(directory + "/logs/HEAD")?.modified
            }
            folder = Files.parent(folder)
        }
        return nil
    }
}
