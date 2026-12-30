import SwiftUI

@main
enum Main {
    static func main() {
        let arguments = CommandLine.arguments
        if arguments.contains("--dry-run") || arguments.contains("--clean") {
            let store = Store()
            Engine(store: store, options: store.loadOptions()).runOnce(dryRun: arguments.contains("--dry-run"))
        } else {
            BuildTrimApp.main()
        }
    }
}

struct BuildTrimApp: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate
    @State private var model = Model.shared

    var body: some Scene {
        Window("Build Trim", id: "main") {
            MainView().environment(model).background(WindowReader { delegate.prepare($0) })
        }
        .defaultSize(width: 1120, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) { UpdateButton() }
            CommandMenu("清理") {
                Button("立即清理…") { model.preview() }
                    .keyboardShortcut("k").disabled(!model.canClean)
                Button("重新扫描") { model.rescan() }
                    .keyboardShortcut("r").disabled(!model.canClean)
                Divider()
                Toggle("自动清理", isOn: $model.options.automatic)
                Divider()
                Button("清空日志…") {
                    model.page = .log
                    model.isClearing = true
                }
                .disabled(model.log.isEmpty)
            }
        }

        Settings {
            SettingsView().environment(model).background(WindowReader { delegate.align($0) })
        }

        Window("软件更新", id: "update") {
            UpdateView().background(WindowReader { delegate.align($0) })
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .commandsRemoved()

        MenuBarExtra(isInserted: $model.options.menuBar) {
            MenuContent().environment(model)
        } label: {
            Image(nsImage: Glyph.menuBar).accessibilityLabel("Build Trim")
        }
    }
}

struct MenuContent: View {
    @Environment(Model.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model
        Text(model.status)
        Text("占用 \(model.total.size)，可清理 \(model.reclaimable.size)")
        Divider()
        Button("打开主窗口") { show() }
        Button("立即清理…") {
            show()
            model.preview()
        }
        .disabled(!model.canClean)
        Toggle("自动清理", isOn: $model.options.automatic)
        Divider()
        if let version = Updater.shared.pending { UpdateButton(title: "更新到 \(version)…") }
        SettingsLink { Text("设置…") }
        Button("退出 Build Trim") { NSApp.terminate(nil) }
    }

    private func show() {
        openWindow(id: "main")
        NSApp.activate()
    }
}

@MainActor
final class Delegate: NSObject, NSApplicationDelegate {
    private var isLogin = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        isLogin = event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Model.shared.start()
        Updater.shared.start()
    }

    /// 首次打开时放在第三个显示器，之后沿用上次的位置；登录时启动不显示窗口
    func prepare(_ window: NSWindow) {
        if isLogin {
            isLogin = false
            window.close()
        }
        guard !UserDefaults.standard.bool(forKey: "isPlaced") else { return }
        UserDefaults.standard.set(true, forKey: "isPlaced")
        guard NSScreen.screens.count >= 3 else { return }
        let area = NSScreen.screens[2].visibleFrame
        window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
    }

    /// 设置窗口与主窗口显示在同一显示器
    func align(_ window: NSWindow) {
        guard let main = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") ?? false }), main.isVisible,
              let screen = main.screen, screen != window.screen else { return }
        window.setFrameOrigin(NSPoint(x: main.frame.midX - window.frame.width / 2, y: main.frame.midY - window.frame.height / 2))
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Model.shared.stop {
            Updater.shared.finish()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

/// 在内容加入窗口后取得窗口
struct WindowReader: NSViewRepresentable {
    final class Reader: NSView {
        var found: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            guard let window, let found else { return }
            self.found = nil
            DispatchQueue.main.async { found(window) }
        }
    }

    let found: (NSWindow) -> Void

    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.found = found
        return view
    }

    func updateNSView(_ view: Reader, context: Context) {}
}

enum Glyph {
    /// 装着液体的容器，与应用图标一致
    static let menuBar: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { _ in
            NSColor.black.set()
            let tank = NSBezierPath(roundedRect: NSRect(x: 2.25, y: 1.25, width: 13.5, height: 13.5), xRadius: 4.25, yRadius: 4.25)
            tank.lineWidth = 1.5
            tank.stroke()
            NSBezierPath(roundedRect: NSRect(x: 4.25, y: 3.25, width: 9.5, height: 9.5), xRadius: 2.25, yRadius: 2.25).addClip()
            let liquid = NSBezierPath()
            liquid.move(to: NSPoint(x: 4.25, y: 3.25))
            liquid.line(to: NSPoint(x: 4.25, y: 7.75))
            liquid.curve(to: NSPoint(x: 13.75, y: 7.75), controlPoint1: NSPoint(x: 7.5, y: 4.75), controlPoint2: NSPoint(x: 10.5, y: 10.75))
            liquid.line(to: NSPoint(x: 13.75, y: 3.25))
            liquid.fill()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
