import CoreGraphics
import Foundation

/// A window as macOS lists it. Frames are in points from the top left of the main display.
struct RawWindow: Equatable {
    var id: CGWindowID, pid: pid_t, layer = 0, title = "", frame: CGRect, onScreen = true, alpha = 1.0
}

/// Why a window can't be seen just now.
enum WindowState { case open, minimised, hidden, away }

/// What one-window mode needs from macOS. `MacDesktop` is the real one, and `TestDesktop` a made-up one for tests.
/// Everything here runs on `OneWindow`'s own queue, because other apps may take a moment to answer.
protocol Desktop: AnyObject {
    var isLocked: Bool { get }
    /// Whether macOS lets us move and bring forward windows of other apps.
    var canControl: Bool { get }
    /// The process of an app, if it's running.
    func pid(of bundle: String) -> pid_t?
    /// Windows on screen, front to back.
    func visible() -> [RawWindow]
    /// The same, then the rest.
    func windows() -> [RawWindow]
    /// Only for a window that isn't on screen.
    func state(of window: RawWindow) -> WindowState
    func isFullScreen(_ window: RawWindow) -> Bool
    func isInFront(_ pid: pid_t) -> Bool
    /// Asks macOS to show the window in front of everything and give it the keyboard. It can take a moment to happen.
    func bringForward(_ window: RawWindow)
    func setFrame(_ window: RawWindow, _ frame: CGRect) -> Bool
    /// The part of the main display that the menu bar and the Dock leave free.
    var free: CGRect { get }
    /// The display that shows most of [frame], with how many pixels it has for a point.
    func display(for frame: CGRect) -> (bounds: CGRect, scale: Double)
}

/// Shows one VS Code or Chrome window instead of the whole screen. The window is brought to the front and given the shape of the
/// phone's picture, so its text is large there and no part of the video is spent on anything else. Its old size and place come back
/// afterwards: on leaving, on switching, when the phone is gone for a few seconds, and after a crash, from a small file.
///
/// Nothing is polled. A window that moves, changes its title or goes away also changes the picture, so each new frame, and each
/// tap or key, leads to one look shortly after.
///
/// Titles go to the phone and nowhere else: never into the log or the file.
final class OneWindow: @unchecked Sendable {
    struct App { var id: String, name: String, bundle: String }
    static let apps = [App(id: "code", name: "VS Code", bundle: "com.microsoft.VSCode"), App(id: "chrome", name: "Chrome", bundle: "com.google.Chrome")]

    /// The phone's picture: its size in the phone's points, and its width in pixels.
    struct Area: Equatable { var w: Double, h: Double, px: Int }

    private struct Current { var raw: RawWindow, app: App, area: Area?, crop: CGRect, hide: Set<CGWindowID>, problem: String?, closed = false }
    /// A window we resized: the frame to put back, and the size we gave it.
    struct Moved: Codable, Equatable { var id: UInt32, pid: Int32, old: CGRect, fitted: CGRect }

    private let queue = DispatchQueue(label: "promptaway.window", qos: .userInteractive)
    private let desktop: Desktop
    private let file: URL
    private let aim: (ScreenShare.Target?) -> Void
    private weak var input: InputControl?
    private var viewers: [UUID: ([String: Any]) -> Void] = [:]
    private var chooser: UUID?
    private var current: Current?
    private var moved: Moved?
    private var looking = false, lastRaise = 0.0, toldCovered = 0.0
    /// How long a phone may be gone before its window gets its old size back. A dropped connection returns within this.
    private let patience: Double

    init(desktop: Desktop, folder: URL, input: InputControl?, patience: Double = 4, aim: @escaping (ScreenShare.Target?) -> Void) {
        self.desktop = desktop; self.input = input; self.aim = aim; self.patience = patience
        file = folder.appendingPathComponent("window.json")
        input?.gate = { [weak self] kind, at in self?.ready(kind, at) ?? true }
        queue.async { [self] in
            // Promptaway stopped while a window had the phone's shape.
            guard let data = try? Data(contentsOf: file) else { return }
            moved = try? JSONDecoder().decode(Moved.self, from: data)
            if moved == nil { try? FileManager.default.removeItem(at: file) } else { restore() }
        }
    }

    // MARK: Phones

    func join(_ id: UUID, _ send: @escaping ([String: Any]) -> Void) {
        queue.async { [self] in
            viewers[id] = send
            send(["apps": list(), "view": view()])
        }
    }

    func leave(_ id: UUID) {
        queue.async { [self] in
            guard viewers.removeValue(forKey: id) != nil, id == chooser || viewers.isEmpty else { return }
            queue.asyncAfter(deadline: .now() + patience) { [self] in
                // Someone who came back has chosen again by now.
                guard current != nil, chooser == id || viewers.isEmpty else { return }
                whole()
            }
        }
    }

    /// `windows`: the list again. `show`: one window, or with 0 the whole screen. Also sent when the phone's picture changes shape.
    func handle(_ row: [String: Any], from id: UUID) {
        let number = { (key: String) in (row[key] as? NSNumber)?.doubleValue ?? 0 }
        let window = CGWindowID(exactly: number("window")) ?? 0
        let area = Area(w: number("w"), h: number("h"), px: Int(min(max(number("px"), 0), 8192)))
        queue.async { [self] in
            guard let send = viewers[id] else { return }
            switch row["t"] as? String {
            case "windows": send(["apps": list()])
            case "show":
                if window == 0 { chooser = nil; return whole() }
                let known = (100...4000).contains(area.w) && (100...4000).contains(area.h) && area.px >= 320
                if let note = open(window, known ? area : nil, from: id) { send(["notice": note, "apps": list(), "view": view()]) }
            default: break
            }
        }
    }

    /// The Mac was unlocked. While it's locked macOS stops sending pictures of app windows, so the picture is asked for again.
    func unlocked() {
        queue.async { [self] in if let c = current { _ = open(c.raw.id, c.area, from: chooser) } }
    }

    /// Before Promptaway quits.
    func close() { queue.sync { restore() } }

    /// Something changed in the picture, or was tapped or typed.
    func noticed(after delay: Double = 0.25) {
        queue.async { [self] in
            guard current != nil, !looking else { return }
            looking = true
            queue.asyncAfter(deadline: .now() + delay) { [self] in looking = false; look() }
        }
    }

    /// For tests: waits until everything asked for so far is done.
    func settle() { queue.sync {} }

    // MARK: What there is

    /// Real windows only. Apps keep invisible helpers around, which have no title or are tiny.
    static func isReal(_ w: RawWindow) -> Bool {
        w.layer == 0 && w.alpha > 0.05 && w.frame.width >= 300 && w.frame.height >= 200 && (w.onScreen || !w.title.isEmpty)
    }

    /// The name people know a window by, and a second line. VS Code's title is "file — folder", and Chrome may add its own name.
    static func names(_ title: String, _ app: App) -> (String, String) {
        var text = title.trimmingCharacters(in: .whitespaces)
        if app.id == "chrome" {
            if let own = text.range(of: " - Google Chrome") { text = String(text[..<own.lowerBound]) }
            return (text.isEmpty ? app.name : text, "")
        }
        if text.hasPrefix("● ") { text = String(text.dropFirst(2)) }
        let parts = text.components(separatedBy: " — ").filter { !$0.isEmpty && $0 != "Visual Studio Code" }
        guard let last = parts.last else { return (app.name, "") }
        return (last, parts.count > 1 ? parts[0] : "")
    }

    private func list() -> [[String: Any]] {
        let all = desktop.windows()
        return Self.apps.map { app in
            var row: [String: Any] = ["id": app.id, "name": app.name]
            guard let pid = desktop.pid(of: app.bundle) else {
                row["windows"] = [Any](); row["note"] = "\(app.name) isn’t open on your Mac."
                return row
            }
            let rows: [[String: Any]] = all.filter { $0.pid == pid && Self.isReal($0) }.map { window in
                let (title, detail) = Self.names(window.title, app)
                var one: [String: Any] = ["id": Int(window.id), "title": title, "detail": detail]
                if !window.onScreen {
                    switch desktop.state(of: window) {
                    case .minimised: one["state"] = "Minimised"
                    case .hidden: one["state"] = "Hidden"
                    case .away: one["state"] = "On another desktop"
                    case .open: break
                    }
                }
                return one
            }
            row["windows"] = rows
            if rows.isEmpty { row["note"] = "\(app.name) is open on your Mac, but it has no windows." }
            return row
        }
    }

    private func view() -> [String: Any] {
        guard let c = current else { return ["window": 0] }
        let (title, detail) = Self.names(c.raw.title, c.app)
        var row: [String: Any] = ["window": Int(c.raw.id), "app": c.app.id, "title": title, "detail": detail]
        if let problem = c.problem { row["problem"] = problem; row["again"] = !c.closed }
        return row
    }

    private func tell(_ note: String? = nil) {
        var row: [String: Any] = ["view": view()]
        if let note { row["notice"] = note }
        viewers.values.forEach { $0(row) }
    }

    // MARK: Showing one

    /// The largest window with the shape of the phone's picture that fits on the Mac, but no larger than needed for text to be about
    /// three quarters of its size on the Mac. Bottom right, because menus open down and to the right: at the edge of the screen macOS
    /// flips them, so they stay inside the window, and inside the picture.
    static func fit(_ area: Area, in free: CGRect) -> CGRect {
        var w = area.w / 0.75, h = area.h / 0.75
        let grow = max(1, 640 / w, 480 / h)             // both apps get cramped below this
        w *= grow; h *= grow
        let shrink = min(1, free.width / w, (free.height - 6) / h)
        w = max(w * shrink, min(500, free.width)).rounded(.down); h = max(h * shrink, min(360, free.height)).rounded(.down)
        // Not quite at the bottom, where the pointer would call up a hidden Dock.
        return CGRect(x: free.maxX - w, y: free.maxY - 6 - h, width: w, height: h)
    }

    /// Returns a sentence for the person if something didn't go as asked.
    private func open(_ id: CGWindowID, _ area: Area?, from viewer: UUID?) -> String? {
        guard !desktop.isLocked else { return "Your Mac is locked. Unlock it, then choose the window." }
        guard var raw = find(id), let app = Self.apps.first(where: { desktop.pid(of: $0.bundle) == raw.pid }), Self.isReal(raw) else {
            if current?.raw.id == id { look(); return nil }
            return "That window was closed on your Mac."
        }
        let before = raw.onScreen ? WindowState.open : desktop.state(of: raw)
        if !raw.onScreen || !isInFront(raw, hide: nil) {
            desktop.bringForward(raw)
            lastRaise = Date().timeIntervalSince1970
            // Another desktop slides in, or the window grows out of the Dock.
            for _ in 0..<30 {
                if let now = find(id) { raw = now; if now.onScreen { break } } else { break }
                usleep(50_000)
            }
        }
        guard raw.onScreen else {
            if !desktop.canControl { return Self.permission }
            return before == .away ? "That window is on another desktop on your Mac, and it couldn’t be brought here. Show the whole screen and swipe to it with three fingers."
                                   : "That window is \(before == .hidden ? "hidden" : "minimised") on your Mac, and it couldn’t be opened from here."
        }
        chooser = viewer
        if current?.raw.id != id { restore() }
        var note: String?
        if let area {
            if desktop.isFullScreen(raw) { if current?.raw.id != id { note = "This window is full screen on your Mac, so it keeps its size." } }
            else if !resize(&raw, area), current?.raw.id != id {
                note = desktop.canControl ? "Your Mac didn’t let this window change its size, so it’s shown as it is." : Self.permission
            }
        }
        let hide = current?.raw.id == id ? current!.hide : Set(desktop.windows().filter { $0.pid == raw.pid && $0.id != id && Self.isReal($0) }.map(\.id))
        current = Current(raw: raw, app: app, area: area, crop: .null, hide: hide, problem: nil)
        frame(raw)
        tell(note)
        return nil
    }

    static let permission = "To choose windows and control your Mac from here, allow Promptaway on the Mac: System Settings, then Privacy & Security, then Accessibility."

    private func find(_ id: CGWindowID) -> RawWindow? { desktop.visible().first { $0.id == id } ?? desktop.windows().first { $0.id == id } }

    private func whole() {
        let had = current != nil
        current = nil
        input?.view = nil
        restore()
        if had { aim(nil) }
        tell()
    }

    /// Gives the window the shape of the phone's picture. The old frame is on disk before anything changes.
    private func resize(_ raw: inout RawWindow, _ area: Area) -> Bool {
        let goal = Self.fit(area, in: desktop.free)
        let old = moved?.id == raw.id ? moved!.old : raw.frame
        moved = Moved(id: raw.id, pid: raw.pid, old: old, fitted: goal)
        save()
        guard desktop.setFrame(raw, goal) else {
            if old == raw.frame { moved = nil; save() }
            return false
        }
        // An app may need a moment, or refuse to be that small. What it really became is what counts.
        var last = CGRect.null
        for _ in 0..<12 {
            guard let now = find(raw.id) else { break }
            raw = now
            if now.frame == last, now.frame.size == goal.size || last != old { break }
            last = now.frame
            usleep(40_000)
        }
        moved?.fitted = raw.frame
        save()
        return raw.frame.size != old.size || old.size == goal.size || current?.raw.id == raw.id
    }

    private func save() {
        guard let moved, let data = try? JSONEncoder().encode(moved) else { return (try? FileManager.default.removeItem(at: file)) ?? () }
        try? data.write(to: file, options: .atomic)
    }

    /// Puts the window we resized back, unless someone gave it another size since. That was a decision.
    private func restore() {
        guard let m = moved else { return }
        if let raw = find(m.id), raw.pid == m.pid, abs(raw.frame.width - m.fitted.width) < 3, abs(raw.frame.height - m.fitted.height) < 3 {
            // While that isn't possible, for example because it's on another desktop, the file keeps it for the next time.
            guard desktop.setFrame(raw, m.old) else { return log("A window's old size couldn't be put back yet") }
        }
        moved = nil
        save()
    }

    // MARK: Following it

    /// Points the picture and the taps at the window, and at any menu or dialog of it that sticks out.
    private func frame(_ raw: RawWindow) {
        guard var c = current else { return }
        let all = desktop.visible(), display = desktop.display(for: raw.frame)
        // The app's other windows stay out of the picture, with anything behind ours. What's in front of ours belongs to it.
        let place = all.firstIndex { $0.id == raw.id } ?? 0
        c.hide.formUnion(all.enumerated().filter { $1.pid == raw.pid && $1.id != raw.id && $1.layer == 0 && $0 > place }.map(\.element.id))
        let extras = all.filter { $0.pid == raw.pid && $0.id != raw.id && $0.alpha > 0.05 && !c.hide.contains($0.id) && (0...101).contains($0.layer) && $0.layer != 25
            && $0.frame.width >= 60 && $0.frame.height >= 24 }
        var crop = raw.frame
        for extra in extras where !crop.insetBy(dx: -12, dy: -12).contains(extra.frame) { crop = crop.union(extra.frame) }
        crop = crop.intersection(display.bounds)
        guard !crop.isNull, crop.width >= 100, crop.height >= 100 else { return }
        c.raw = raw; c.crop = crop
        current = c
        input?.view = crop
        aim(.init(id: raw.id, pid: raw.pid, rect: crop, px: min(Int(crop.width * display.scale), c.area?.px ?? 2560, 2560), hide: c.hide))
    }

    /// Has the window changed, or gone?
    private func look() {
        guard let c = current, !desktop.isLocked else { return }
        guard let raw = find(c.raw.id) else {
            moved = nil; save()
            current?.closed = true
            return trouble("That window was closed on your Mac.")
        }
        guard raw.onScreen else {
            switch desktop.state(of: raw) {
            case .minimised: return trouble("That window was minimised on your Mac.")
            case .hidden: return trouble("\(c.app.name) was hidden on your Mac.")
            case .away, .open: return trouble("Your Mac is showing another desktop.")
            }
        }
        if raw.title != c.raw.title || c.problem != nil {
            current?.raw.title = raw.title; current?.problem = nil
            tell()
        }
        frame(raw)
    }

    private func trouble(_ text: String) {
        guard current?.problem != text else { return }
        current?.problem = text
        tell()
    }

    // MARK: Taps and keys

    /// Ours is the app's front window, or one that opened from it is. [hide]: the app's other windows, if known.
    private func isInFront(_ raw: RawWindow, hide: Set<CGWindowID>?) -> Bool {
        guard desktop.isInFront(raw.pid), let top = desktop.visible().first(where: { $0.pid == raw.pid && Self.isReal($0) }) else { return false }
        return top.id == raw.id || hide.map { !$0.contains(top.id) } ?? false
    }

    /// Makes sure that what comes next lands in the window. False: it wouldn't, so it must not be sent. Called on the input queue.
    private func ready(_ kind: String, _ at: CGPoint?) -> Bool {
        queue.sync {
            guard let c = current else { return true }
            guard c.problem == nil else { return desktop.isLocked }         // typing the password by hand
            guard ["click", "down", "key", "text"].contains(kind), !desktop.isLocked else { return true }
            let now = Date().timeIntervalSince1970
            defer { noticed(after: 0.12) }                                  // a menu may have opened
            if now - lastRaise > 1, !isInFront(c.raw, hide: c.hide) {
                lastRaise = now
                desktop.bringForward(c.raw)
                for _ in 0..<10 where !isInFront(c.raw, hide: c.hide) { usleep(20_000) }
            }
            guard ["click", "down"].contains(kind), let at else { return true }
            // Something of another app that floats above everything would get this click. The phone doesn't show it.
            let top = desktop.visible().first { $0.alpha > 0.05 && ((0..<20).contains($0.layer) || $0.layer == 101) && $0.frame.contains(at) }
            guard let top, top.pid != c.raw.pid, top.frame.size != desktop.display(for: top.frame).bounds.size else { return true }
            if now - toldCovered > 5 { toldCovered = now; tell("A window of another app covers that spot on your Mac, so nothing was clicked.") }
            return false
        }
    }
}
