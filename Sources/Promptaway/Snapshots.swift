#if DEBUG
import AppKit
import SwiftUI

/// Draws every screen with sample content to PNG files, so design changes can be reviewed without screen recording access.
@MainActor
enum Snapshots {
    static func write(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for dark in [false, true] {
            for ready in [false, true] {
                let suffix = "\(ready ? "ready" : "setup")-\(dark ? "dark" : "light")"
                draw(Popover().environment(AppModel.sample(ready: ready)), dark, folder.appendingPathComponent("menu-\(suffix).png"))
                for page in AppModel.Page.allCases {
                    let model = AppModel.sample(ready: ready)
                    model.page = page
                    draw(MainWindow().environment(model), dark, folder.appendingPathComponent("window-\(page)-\(suffix).png"))
                }
            }
        }
    }

    private static func draw(_ view: some View, _ dark: Bool, _ file: URL) {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?.write(to: file)
    }
}
#endif
