import Observation
import Security
import SwiftUI

/// GitHub 上发布的版本
struct Release: Decodable, Equatable {
    struct Asset: Decodable, Equatable {
        let name: String
        let size: Int64
        let link: URL

        enum CodingKeys: String, CodingKey {
            case name, size
            case link = "browser_download_url"
        }
    }

    let tag: String
    let notes: String?
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tag = "tag_name"
        case notes = "body"
        case assets
    }

    var version: String { tag.hasPrefix("v") ? String(tag.dropFirst()) : tag }
    var package: Asset? { assets.first { $0.name.hasSuffix(".zip") } }
}

struct UpdateError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// 检查、下载并安装新版本
@MainActor @Observable
final class Updater {
    enum Phase: Equatable {
        case idle, checking, latest
        case available(Release)
        case downloading(Release, Double)
        /// 已下载并通过校验，等待安装
        case ready(Release, URL)
        case failed(String)
    }

    static let shared = Updater()

    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    private(set) var phase = Phase.idle
    /// 正在退出以安装的新版本
    @ObservationIgnored private var installing: (app: URL, isQuiet: Bool)?
    @ObservationIgnored private let scheduler = NSBackgroundActivityScheduler(identifier: "com.liasica.build-trim.update")

    private var isAutomatic: Bool { Model.shared.options.updates ?? true }

    /// 有新版本时的版本号
    var pending: String? {
        switch phase {
        case .available(let release), .downloading(let release, _), .ready(let release, _): release.version
        default: nil
        }
    }

    func start() {
        scheduler.repeats = true
        scheduler.interval = day
        scheduler.schedule { done in
            Task { @MainActor in
                await Updater.shared.refresh()
                done(.finished)
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(60))
                Updater.shared.installIfIdle()
            }
        }
        let checked = UserDefaults.standard.object(forKey: "updateChecked") as? Date ?? .distantPast
        if -checked.timeIntervalSinceNow > day { Task { await refresh() } }
    }

    /// 自动检查、下载并安装
    func refresh() async {
        guard isAutomatic, Self.requirement != nil else { return }
        if case .ready = phase { return installWhenIdle() }
        guard await check(), case .available(let release) = phase else { return }
        await download(release)
        installWhenIdle()
    }

    /// 返回检查是否成功
    @discardableResult
    func check() async -> Bool {
        switch phase {
        case .checking, .downloading, .ready: return false
        default: phase = .checking
        }
        do {
            let release = try await Self.latest()
            UserDefaults.standard.set(Date(), forKey: "updateChecked")
            if let release, release.package != nil, release.version.compare(version, options: .numeric) == .orderedDescending {
                phase = .available(release)
            } else {
                phase = .latest
            }
            return true
        } catch {
            phase = .failed(error.localizedDescription)
            return false
        }
    }

    /// 下载后立即安装
    func update() async {
        guard case .available(let release) = phase else { return }
        await download(release)
        install(isQuiet: false)
    }

    private func download(_ release: Release) async {
        guard let package = release.package else { return }
        guard Self.requirement != nil else {
            phase = .failed("当前应用由源码编译，没有签名证书，无法校验新版本。请安装 GitHub 上发布的版本。")
            return
        }
        phase = .downloading(release, 0)
        do {
            let app = try await Self.fetch(package, version: release.version) { value in
                Task { @MainActor in
                    if case .downloading = Updater.shared.phase { Updater.shared.phase = .downloading(release, value) }
                }
            }
            phase = .ready(release, app)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// 有任务时等任务结束后安装
    private func installWhenIdle() {
        installIfIdle()
        guard case .ready = phase else { return }
        withObservationTracking { _ = (Model.shared.isBusy, Model.shared.proposals) } onChange: {
            Task { @MainActor in Updater.shared.installWhenIdle() }
        }
    }

    /// 应用不在前台且没有任务时安装
    private func installIfIdle() {
        guard isAutomatic, !NSApp.isActive, !Model.shared.isBusy, Model.shared.proposals == nil else { return }
        install(isQuiet: true)
    }

    /// 退出应用，由 `finish()` 在退出前替换
    func install(isQuiet: Bool) {
        guard case .ready(_, let app) = phase else { return }
        let target = Bundle.main.bundleURL
        guard FileManager.default.isWritableFile(atPath: target.path), FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            phase = .failed("没有权限替换 \(Files.display(target.path))。请把应用移到「应用程序」文件夹后重试。")
            return
        }
        installing = (app, isQuiet)
        // 退出时要等待主队列上的回调，不能在主队列的任务中直接调用
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                NSApp.terminate(nil)
                self.installing = nil
            }
        }
    }

    /// 替换应用，并在当前进程退出后重新打开
    func finish() {
        guard let installing else { return }
        let target = Bundle.main.bundleURL
        do {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: installing.app, options: .usingNewMetadataOnly)
        } catch {
            NSLog("更新失败：%@", error.localizedDescription)
        }
        let opener = Process()
        opener.executableURL = URL(fileURLWithPath: "/bin/sh")
        opener.arguments = ["-c", "pid=$1; shift; while kill -0 $pid 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open \"$@\"", "sh", "\(getpid())"]
            + (installing.isQuiet ? ["-g"] : []) + [target.path, "--args"] + CommandLine.arguments.dropFirst()
        try? opener.run()
    }

    // MARK: 下载与校验

    /// 当前应用的签名要求。临时签名只对应当前这一份文件，不能用来校验新版本，此时为空
    nonisolated private static let requirement: SecRequirement? = {
        var code: SecCode?, file: SecStaticCode?, requirement: SecRequirement?, text: CFString?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
              SecCodeCopyDesignatedRequirement(file, [], &requirement) == errSecSuccess, let requirement,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text = text as String?, !text.contains("cdhash")
        else { return nil }
        return requirement
    }()

    /// 还没有发布过版本时为空
    nonisolated private static func latest() async throws -> Release? {
        let arguments = CommandLine.arguments
        var address = "https://api.github.com/repos/liasica/build-trim/releases/latest"
        if let flag = arguments.firstIndex(of: "--feed"), flag + 1 < arguments.count { address = arguments[flag + 1] }
        guard let url = URL(string: address) else { throw UpdateError("更新地址无效：\(address)") }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
        switch (response as? HTTPURLResponse)?.statusCode ?? 200 {
        case 200: return try JSONDecoder().decode(Release.self, from: data)
        case 404: return nil
        case 403, 429: throw UpdateError("GitHub 限制了请求次数，请一小时后重试。")
        case let code: throw UpdateError("GitHub 返回错误 \(code)，请稍后重试。")
        }
    }

    /// 下载并解压到应用所在磁盘的临时目录，返回其中通过校验的应用
    nonisolated private static func fetch(_ package: Release.Asset, version: String, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: Bundle.main.bundleURL, create: true)
        let archive = folder.appending(path: "update.zip")
        var observation: NSKeyValueObservation?
        defer { observation?.invalidate() }
        try await withCheckedThrowingContinuation { (next: CheckedContinuation<Void, Error>) in
            let task = URLSession.shared.downloadTask(with: package.link) { file, response, error in
                next.resume(with: Result {
                    if let error { throw error }
                    let code = (response as? HTTPURLResponse)?.statusCode ?? 200
                    guard let file, code == 200 else { throw UpdateError("下载失败，服务器返回错误 \(code)。") }
                    try FileManager.default.moveItem(at: file, to: archive)
                })
            }
            observation = task.progress.observe(\.fractionCompleted) { value, _ in progress(value.fractionCompleted) }
            task.resume()
        }
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", archive.path, folder.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw UpdateError("无法解压下载的文件，请重试。") }
        let app = folder.appending(path: "Build Trim.app")
        try verify(app, version: version)
        return app
    }

    /// 新版本须满足当前应用的签名要求，即由同一证书签名
    nonisolated private static func verify(_ app: URL, version: String) throws {
        guard let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info["CFBundleShortVersionString"] as? String == version
        else { throw UpdateError("下载的内容不是 Build Trim \(version)。") }
        let parts = (info["LSMinimumSystemVersion"] as? String ?? "0").split(separator: ".").map { Int($0) ?? 0 } + [0, 0, 0]
        guard ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: parts[0], minorVersion: parts[1], patchVersion: parts[2]))
        else { throw UpdateError("Build Trim \(version) 需要 macOS \(info["LSMinimumSystemVersion"] ?? "") 或以上版本。") }

        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate)
        guard let requirement, SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
        else { throw UpdateError("Build Trim \(version) 的签名与当前应用不一致，没有安装。") }
    }
}

/// 打开更新窗口，没有新版本时立即检查
struct UpdateButton: View {
    @Environment(\.openWindow) private var openWindow
    var title = "检查更新…"

    var body: some View {
        Button(title) {
            openWindow(id: "update")
            NSApp.activate()
            Task { if Updater.shared.pending == nil { await Updater.shared.check() } }
        }
    }
}

/// 更新窗口
struct UpdateView: View {
    @Environment(\.dismiss) private var dismiss
    private let updater = Updater.shared

    var body: some View {
        VStack(spacing: 20) {
            HStack(spacing: 18) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title2.weight(.semibold))
                    Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            switch updater.phase {
            case .checking: ProgressView().progressViewStyle(.linear)
            case .downloading(_, let value): ProgressView(value: value)
            case .available(let release), .ready(let release, _): if let notes = release.notes, !notes.isEmpty { changes(notes) }
            default: EmptyView()
            }
            HStack(spacing: 10) {
                Spacer()
                buttons
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 460)
        .containerBackground(for: .window) { Backdrop(haze: 0.4) }
    }

    private var title: String {
        switch updater.phase {
        case .idle, .checking: "正在检查更新"
        case .latest: "已是最新版本"
        case .available(let release): "Build Trim \(release.version) 可用"
        case .downloading(let release, _): "正在下载 Build Trim \(release.version)"
        case .ready(let release, _): "Build Trim \(release.version) 已下载"
        case .failed: "更新没有完成"
        }
    }

    private var detail: String {
        switch updater.phase {
        case .available(let release): "当前版本 \(updater.version)，需下载 \((release.package?.size ?? 0).size)。"
        case .ready: "安装时应用会退出并重新打开。"
        case .failed(let reason): reason
        default: "当前版本 \(updater.version)"
        }
    }

    private func changes(_ notes: String) -> some View {
        let notes = notes.replacingOccurrences(of: "(?m)^[-*] ", with: "• ", options: .regularExpression)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return ScrollView {
            Text((try? AttributedString(markdown: notes, options: options)) ?? AttributedString(notes))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
        }
        .frame(maxHeight: 180)
        .fixedSize(horizontal: false, vertical: true)
        .background(.primary.opacity(0.05), in: .rect(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var buttons: some View {
        switch updater.phase {
        case .available:
            close("以后")
            Button { Task { await updater.update() } } label: { Text("更新并重新打开").padding(.horizontal, 6) }
                .prominent().keyboardShortcut(.defaultAction)
        case .ready:
            close("以后")
            Button { updater.install(isQuiet: false) } label: { Text("安装并重新打开").padding(.horizontal, 6) }
                .prominent().keyboardShortcut(.defaultAction)
        case .failed:
            close("关闭")
            Button { Task { await updater.check() } } label: { Text("重试").frame(minWidth: 64) }
                .prominent().keyboardShortcut(.defaultAction)
        default:
            close("关闭")
        }
    }

    private func close(_ title: String) -> some View {
        Button(role: .cancel) { dismiss() } label: { Text(title).frame(minWidth: 64) }.keyboardShortcut(.cancelAction)
    }
}
