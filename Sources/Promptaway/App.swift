import AppKit
import PromptawayCore
import SwiftUI

@main
struct PromptawayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            Popover().environment(delegate.model)
        } label: {
            MenuLabel().environment(delegate.model)
        }
        .menuBarExtraStyle(.window)

        Window("Promptaway", id: "main") {
            MainWindow().environment(delegate.model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

/// Always on screen, so it also opens the window when the model asks.
struct MenuLabel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Image(nsImage: MenuIcon.image(lit: model.state.available && model.state.serverError == nil, alert: !model.approvals.isEmpty))
            .accessibilityLabel(model.approvals.isEmpty ? "Promptaway" : "Promptaway, Claude needs you")
            .onChange(of: model.windowRequest, initial: true) { _, count in
                guard count > 0 else { return }
                NSApp.setActivationPolicy(.regular)
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
    }
}

enum MenuIcon {
    /// Four window panes: solid when available, outlined when off, one pane turned into a dot when Claude needs you.
    static func image(lit: Bool, alert: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.set()
            for index in 0..<4 {
                let rect = NSRect(x: 2 + CGFloat(index % 2) * 7.5, y: 2 + CGFloat(index / 2) * 7.5, width: 6.5, height: 6.5)
                if alert, index == 1 { NSBezierPath(ovalIn: rect.insetBy(dx: -0.6, dy: -0.6)).fill(); continue }
                let path = NSBezierPath(roundedRect: lit && !alert ? rect : rect.insetBy(dx: 0.6, dy: 0.6), xRadius: 1.8, yRadius: 1.8)
                if lit && !alert { path.fill() } else { path.lineWidth = 1.2; path.stroke() }
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The phone page, and the font it shares with this app.
    nonisolated static let webFolder: URL = {
        let packed = (Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")).appendingPathComponent("web")
        // Debug builds run straight from the repository.
        return FileManager.default.fileExists(atPath: packed.path) ? packed : URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("web")
    }()
    let model = AppModel(hub: Hub(webFolder: AppDelegate.webFolder))
    private var started = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if let folder = ProcessInfo.processInfo.environment["PROMPTAWAY_SNAPSHOTS"] { Snapshots.write(to: URL(fileURLWithPath: folder)); exit(0) }
        #endif
        guard let id = Bundle.main.bundleIdentifier else { return }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0 != .current }
        guard !others.isEmpty else { return }
        if CommandLine.arguments.contains("--agent") {
            // macOS restarts the background copy after a crash, so it takes over from one opened by hand.
            others.forEach { $0.terminate() }
            let deadline = Date().addingTimeInterval(8)
            while others.contains(where: { !$0.isTerminated }), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        } else {
            others.first?.activate()
            exit(0)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        started = true
        model.hub.start()
        model.refreshRestart()
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                // Back to a menu bar app once the window is gone.
                if (note.object as? NSWindow)?.identifier?.rawValue.hasPrefix("main") == true { NSApp.setActivationPolicy(.accessory) }
            }
        }
        let once = UserDefaults.standard.bool(forKey: "openWindowOnce")
        if once || !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            UserDefaults.standard.set(false, forKey: "openWindowOnce")
            model.showWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { model.showWindow(); return false }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { if started { model.hub.shutdown() } }
}
