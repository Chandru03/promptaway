import CoreGraphics
import CoreText
import Foundation

/// A made-up desktop with made-up windows, so tests neither show nor move the real ones. Used with PROMPTAWAY_SCREEN_TEST=windows, and by the checks.
final class TestDesktop: Desktop, @unchecked Sendable {
    struct Paper { var raw: RawWindow, state = WindowState.open, fixed = false, full = false }

    private let lock = NSRecursiveLock()
    private var papers: [Paper]                    // front to back
    private var front: pid_t = 1
    var isLocked = false, canControl = true
    var running: Set<String> = ["com.microsoft.VSCode", "com.google.Chrome"]
    /// Everything asked of macOS, for the checks.
    private(set) var calls: [String] = []

    let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
    var free: CGRect { CGRect(x: 0, y: 33, width: 1470, height: 838) }

    init() {
        func paper(_ id: CGWindowID, _ pid: pid_t, _ title: String, _ frame: CGRect, _ state: WindowState = .open) -> Paper {
            Paper(raw: RawWindow(id: id, pid: pid, title: title, frame: frame, onScreen: state == .open), state: state)
        }
        papers = [
            paper(11, 100, "forecast.ts — weather-app", CGRect(x: 40, y: 60, width: 1200, height: 800)),
            paper(90, 900, "Notes", CGRect(x: 980, y: 90, width: 420, height: 620)),            // an app that phones never see
            paper(12, 100, "README.md — garden-planner", CGRect(x: 120, y: 100, width: 1200, height: 740)),
            paper(13, 100, "main.py — recipe-scraper", CGRect(x: 80, y: 80, width: 1100, height: 760), .minimised),
            paper(14, 100, "", CGRect(x: 0, y: 0, width: 500, height: 500), .away),               // a helper without a title
            paper(21, 200, "Weather in Tallinn - Google Chrome", CGRect(x: 200, y: 50, width: 1240, height: 810)),
        ]
    }

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

    func pid(of bundle: String) -> pid_t? { !running.contains(bundle) ? nil : bundle == "com.microsoft.VSCode" ? 100 : 200 }
    func visible() -> [RawWindow] { locked { papers.map(\.raw).filter(\.onScreen) } }
    func windows() -> [RawWindow] { locked { visible() + papers.map(\.raw).filter { !$0.onScreen } } }
    func state(of window: RawWindow) -> WindowState { locked { papers.first { $0.raw.id == window.id }?.state ?? .away } }
    func isFullScreen(_ window: RawWindow) -> Bool { locked { papers.first { $0.raw.id == window.id }?.full ?? false } }
    func isInFront(_ pid: pid_t) -> Bool { locked { front == pid } }
    func display(for frame: CGRect) -> (bounds: CGRect, scale: Double) { (screen, 2) }

    func bringForward(_ window: RawWindow) {
        locked {
            calls.append("forward \(window.id)")
            front = window.pid
            guard canControl, let at = papers.firstIndex(where: { $0.raw.id == window.id }), papers[at].state != .away else { return }
            var paper = papers.remove(at: at)
            paper.state = .open; paper.raw.onScreen = true
            papers.insert(paper, at: papers.firstIndex { $0.raw.layer == 0 } ?? 0)
        }
    }

    func setFrame(_ window: RawWindow, _ frame: CGRect) -> Bool {
        locked {
            calls.append("frame \(window.id) \(Int(frame.width))x\(Int(frame.height))")
            guard canControl, let at = papers.firstIndex(where: { $0.raw.id == window.id }), !papers[at].fixed else { return false }
            papers[at].raw.frame = frame
            return true
        }
    }

    /// What a person at the Mac might do.
    func change(_ id: CGWindowID, _ edit: (inout Paper) -> Void) { locked { if let at = papers.firstIndex(where: { $0.raw.id == id }) { edit(&papers[at]) } } }
    func add(_ raw: RawWindow) { locked { papers.insert(Paper(raw: raw), at: 0) } }
    func remove(_ id: CGWindowID) { locked { papers.removeAll { $0.raw.id == id } } }
    func setFront(_ pid: pid_t) { locked { front = pid } }

    private var signals: [DispatchSourceSignal] = []
    /// Lets a test act as the person at the Mac: SIGUSR1 minimises the front VS Code window, and SIGUSR2 closes it.
    func listen() {
        for (number, closes) in [(SIGUSR1, false), (SIGUSR2, true)] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { [weak self] in
                guard let self, let front = self.visible().first(where: { $0.pid == 100 }) else { return }
                if closes { self.remove(front.id) } else { self.change(front.id) { $0.state = .minimised; $0.raw.onScreen = false } }
            }
            source.resume(); signals.append(source)
        }
    }

    // MARK: Drawing it

    /// Draws the desktop, or only what [target] shows, into a picture of [w] by [h] pixels.
    func draw(_ context: CGContext, _ w: Int, _ h: Int, _ target: ScreenShare.Target?, pointer: CGPoint) {
        let shown = target?.rect ?? screen, scale = Double(w) / shown.width
        context.setFillColor(CGColor(red: 0.16, green: 0.2, blue: 0.42, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.saveGState()
        // Points from the top left, as macOS lists windows.
        context.translateBy(x: 0, y: Double(h)); context.scaleBy(x: scale, y: -scale); context.translateBy(x: -shown.minX, y: -shown.minY)
        let rows = windows().filter { $0.onScreen && (target == nil || ($0.pid == target!.pid && !target!.hide.contains($0.id))) }
        for raw in rows.reversed() { draw(context, raw) }
        context.setFillColor(CGColor(red: 1, green: 0.76, blue: 0.28, alpha: 1)); context.fillEllipse(in: CGRect(x: pointer.x - 6, y: pointer.y - 6, width: 12, height: 12))
        context.restoreGState()
    }

    static let scrolls = ProcessInfo.processInfo.environment["PROMPTAWAY_SCREEN_MOVES"] == "1"
    /// The text of window 11 scrolls for 2 of every 6 seconds, if asked for. Otherwise nothing moves.
    static var moving: Bool { scrolls && Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 6) < 2 }

    private func draw(_ context: CGContext, _ raw: RawWindow) {
        let f = raw.frame, dark = raw.pid == 100
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: 1) }
        func text(_ string: String, _ x: Double, _ y: Double, _ size: Double, _ color: CGColor) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName((dark ? "Menlo" : "Helvetica") as CFString, size, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color]))
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1); context.textPosition = CGPoint(x: x, y: y); CTLineDraw(line, context)
        }
        context.saveGState(); context.clip(to: f)
        context.setFillColor(dark ? rgb(0.12, 0.12, 0.13) : rgb(1, 1, 1)); context.fill(f)
        let scrolled = Self.moving && raw.id == 11 ? Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 6) * 420 : 0
        let page = Self.scrolls && raw.id == 11 ? Int(Date().timeIntervalSince1970 / 6) : 0, row = 18.0
        let left = f.minX + (dark ? 210 : 40), first = Int(scrolled / row)
        for n in first..<(first + Int(f.height / row) + 2) {
            let y = f.minY + 86 + Double(n) * row - scrolled, seed = (n &+ page &* 131 &+ Int(raw.id) &* 17) &* 104_729
            if dark { text("\(n + 1)", left - 34, y, 12, rgb(0.4, 0.42, 0.46)) }
            let words = ["let", "forecast", "=", "await", "fetch", "(city)", "return", "days.map", "=>", "{", "temperature", "wind", "}", "const", "if", "rain"]
            let count = 2 + abs(seed) % 9, indent = dark ? Double(abs(seed) / 7 % 4) * 18 : 0
            text((0..<count).map { words[abs(seed &+ $0 &* 7919) % words.count] }.joined(separator: " "), left + indent, y, 13, dark ? [rgb(0.8, 0.82, 0.86), rgb(0.6, 0.78, 0.55), rgb(0.55, 0.7, 0.95)][abs(seed) / 3 % 3] : rgb(0.15, 0.16, 0.2))
        }
        if dark {
            context.setFillColor(rgb(0.09, 0.09, 0.1)); context.fill(CGRect(x: f.minX, y: f.minY, width: 170, height: f.height))
            for (n, name) in ["src", "forecast.ts", "city.ts", "wind.ts", "tests", "package.json", "README.md"].enumerated() { text(name, f.minX + 18, f.minY + 70 + Double(n) * 24, 12.5, rgb(0.72, 0.74, 0.8)) }
        }
        context.setFillColor(dark ? rgb(0.2, 0.2, 0.22) : rgb(0.87, 0.89, 0.93)); context.fill(CGRect(x: f.minX, y: f.minY, width: f.width, height: 38))
        for (n, color) in [rgb(1, 0.37, 0.34), rgb(1, 0.74, 0.18), rgb(0.16, 0.79, 0.25)].enumerated() { context.setFillColor(color); context.fillEllipse(in: CGRect(x: f.minX + 14 + Double(n) * 20, y: f.minY + 13, width: 12, height: 12)) }
        text(raw.title, f.minX + 90, f.minY + 24, 13, dark ? rgb(0.85, 0.86, 0.9) : rgb(0.2, 0.22, 0.28))
        context.restoreGState()
    }
}
