import CoreServices
import Foundation

struct Batch {
    var folders: Set<String> = []
    /// 系统丢失了具体变动，需要重新查找的目录
    var lost: Set<String> = []
    var last: UInt64 = 0
    /// 应用未运行期间的变动已全部送达
    var isCurrent = false
}

/// 由系统推送目录变动，空闲时不占用处理器
final class Watcher {
    private let queue = DispatchQueue(label: "com.liasica.build-trim.events", qos: .utility)
    private var stream: FSEventStreamRef?
    private let receive: (Batch) -> Void

    init(receive: @escaping (Batch) -> Void) { self.receive = receive }

    /// `since` 为上次处理到的事件编号，系统会补发此后的变动
    func open(_ roots: [String], since: UInt64?) -> Bool {
        close()
        let callback: FSEventStreamCallback = { _, context, count, raw, flags, ids in
            guard let context else { return }
            let paths = unsafeBitCast(raw, to: NSArray.self)
            var batch = Batch()
            for index in 0..<count {
                let flag = Int(flags[index])
                batch.last = max(batch.last, ids[index])
                if flag & kFSEventStreamEventFlagHistoryDone != 0 {
                    batch.isCurrent = true
                    continue
                }
                guard var path = paths[index] as? String else { continue }
                if path.hasSuffix("/") { path.removeLast() }
                if flag & (kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged) != 0 {
                    batch.lost.insert(path)
                } else {
                    batch.folders.insert(path)
                }
            }
            Unmanaged<Watcher>.fromOpaque(context).takeUnretainedValue().receive(batch)
        }
        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, roots as CFArray, since ?? FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 5,
            UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagIgnoreSelf | kFSEventStreamCreateFlagWatchRoot)
        ) else { return false }
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return false
        }
        self.stream = stream
        return true
    }

    func close() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    /// 事件编号只在同一个卷标识下有效
    static func volume(_ path: String) -> String? {
        guard let info = Files.info(path), let id = FSEventsCopyUUIDForDevice(info.st_dev) else { return nil }
        return CFUUIDCreateString(nil, id) as String
    }
}
