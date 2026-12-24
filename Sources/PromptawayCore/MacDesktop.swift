import AppKit
import ApplicationServices
import CoreGraphics

/// The Mac's real windows. Listing them needs only Screen Recording. Moving and bringing them forward needs Accessibility, as taps and keys do.
final class MacDesktop: Desktop {
    /// Kept while a window is in use, because Accessibility lists only the windows of the current desktop, and the minimised ones.
    private var elements: [CGWindowID: AXUIElement] = [:]

    var isLocked: Bool { Hub.isScreenLocked() }
    var canControl: Bool { AXIsProcessTrusted() }

    func pid(of bundle: String) -> pid_t? { NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first { !$0.isTerminated }?.processIdentifier }

    func visible() -> [RawWindow] { Self.read(.optionOnScreenOnly) }

    func windows() -> [RawWindow] {
        let front = visible(), seen = Set(front.map(\.id))
        return front + Self.read(.optionAll).filter { !seen.contains($0.id) }
    }

    private static func read(_ option: CGWindowListOption) -> [RawWindow] {
        let rows = CGWindowListCopyWindowInfo([option, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return rows.compactMap { row in
            guard let id = row[kCGWindowNumber] as? CGWindowID, let pid = row[kCGWindowOwnerPID] as? pid_t,
                  let bounds = row[kCGWindowBounds] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return RawWindow(id: id, pid: pid, layer: row[kCGWindowLayer] as? Int ?? 0, title: row[kCGWindowName] as? String ?? "", frame: frame,
                             onScreen: row[kCGWindowIsOnscreen] as? Bool ?? false, alpha: row[kCGWindowAlpha] as? Double ?? 1)
        }
    }

    func state(of window: RawWindow) -> WindowState {
        if window.onScreen { return .open }
        if NSRunningApplication(processIdentifier: window.pid)?.isHidden == true { return .hidden }
        if let element = element(window), let small: Bool = value(element, kAXMinimizedAttribute), small { return .minimised }
        return .away
    }

    func isFullScreen(_ window: RawWindow) -> Bool {
        if let element = element(window), let full: Bool = value(element, "AXFullScreen") { return full }
        return window.frame.size == display(for: window.frame).bounds.size
    }

    func isInFront(_ pid: pid_t) -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }

    func bringForward(_ window: RawWindow) {
        let app = NSRunningApplication(processIdentifier: window.pid)
        if app?.isHidden == true { app?.unhide() }
        let owner = application(window.pid)
        if let element = element(window) {
            if let small: Bool = value(element, kAXMinimizedAttribute), small { AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
            AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        } else { chooseInMenu(owner, window.title) }
        // Since macOS 14 an app in the background can't always activate another one. Accessibility still can.
        AXUIElementSetAttributeValue(owner, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        app?.activate()
    }

    func setFrame(_ window: RawWindow, _ frame: CGRect) -> Bool {
        guard let element = element(window) else { return false }
        var origin = frame.origin, size = frame.size
        guard let place = AXValueCreate(.cgPoint, &origin), let shape = AXValueCreate(.cgSize, &size) else { return false }
        // The size is limited by where the window is, so: move, resize, and move again to where the new size belongs.
        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, place)
        let result = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, shape)
        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, place)
        if result != .success { log("A window couldn't be resized (\(result.rawValue))") }
        return result == .success
    }

    var free: CGRect {
        let screen = CGDisplayBounds(CGMainDisplayID())
        guard let main = NSScreen.screens.first else { return screen }
        // AppKit counts from the bottom.
        let visible = main.visibleFrame
        return CGRect(x: visible.minX, y: main.frame.maxY - visible.maxY, width: visible.width, height: visible.height).intersection(screen)
    }

    func display(for frame: CGRect) -> (bounds: CGRect, scale: Double) {
        let id = Self.displayID(for: frame), bounds = CGDisplayBounds(id)
        let pixels = CGDisplayCopyDisplayMode(id).map { Double($0.pixelWidth) } ?? bounds.width
        return (bounds, max(1, pixels / bounds.width))
    }

    static func displayID(for frame: CGRect) -> CGDirectDisplayID {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8), count: UInt32 = 0
        guard CGGetDisplaysWithRect(frame, 8, &ids, &count) == .success else { return CGMainDisplayID() }
        let share = { (id: CGDirectDisplayID) -> Double in let part = CGDisplayBounds(id).intersection(frame); return part.isNull ? 0 : part.width * part.height }
        guard let best = ids.prefix(Int(count)).max(by: { share($0) < share($1) }) else { return CGMainDisplayID() }
        // One that only copies another gives no picture of its own: the built-in one of a closed Mac copies the software display.
        let copied = CGDisplayMirrorsDisplay(best)
        return copied == kCGNullDirectDisplay ? best : copied
    }

    // MARK: Accessibility

    private func application(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)        // an app that hangs must not take us along
        return app
    }

    private func value<T>(_ element: AXUIElement, _ name: String) -> T? {
        var found: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &found) == .success ? found as? T : nil
    }

    private func frame(_ element: AXUIElement) -> CGRect? {
        var place: CFTypeRef?, shape: CFTypeRef?, origin = CGPoint.zero, size = CGSize.zero
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &place) == .success, AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &shape) == .success,
              let place, let shape, CFGetTypeID(place) == AXValueGetTypeID(), CFGetTypeID(shape) == AXValueGetTypeID(),
              AXValueGetValue(place as! AXValue, .cgPoint, &origin), AXValueGetValue(shape as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// Accessibility doesn't say which window number an element has. Its place and size do, and its title where two are in the same spot.
    private func element(_ window: RawWindow) -> AXUIElement? {
        guard canControl else { return nil }
        if let known = elements[window.id], frame(known) != nil { return known }
        let all: [AXUIElement] = value(application(window.pid), kAXWindowsAttribute) ?? []
        let titled = { (one: AXUIElement) in Self.same(self.value(one, kAXTitleAttribute) ?? "", window.title) }
        let there = all.filter { frame($0).map { abs($0.minX - window.frame.minX) < 2 && abs($0.minY - window.frame.minY) < 2 && abs($0.width - window.frame.width) < 2 && abs($0.height - window.frame.height) < 2 } ?? false }
        let match = there.first(where: titled) ?? (there.count == 1 ? there[0] : nil) ?? (window.onScreen ? nil : all.first(where: titled))
        if elements.count > 20 { elements = [:] }
        elements[window.id] = match
        return match
    }

    /// Chrome adds its own name to the title that Accessibility gives.
    static func same(_ a: String, _ b: String) -> Bool { !a.isEmpty && !b.isEmpty && (a == b || a.hasPrefix(b) || b.hasPrefix(a)) }

    /// A window on another desktop can't be reached directly. The app's Window menu lists it, and choosing it there also brings its desktop.
    private func chooseInMenu(_ app: AXUIElement, _ title: String) {
        guard canControl, !title.isEmpty else { return }
        var found: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &found) == .success, let found, CFGetTypeID(found) == AXUIElementGetTypeID() else { return }
        let menus: [AXUIElement] = value(found as! AXUIElement, kAXChildrenAttribute) ?? []
        for menu in menus.reversed().prefix(4) {        // near the end, whatever the language
            for list in (value(menu, kAXChildrenAttribute) as [AXUIElement]?) ?? [] {
                for item in (value(list, kAXChildrenAttribute) as [AXUIElement]?) ?? [] where (value(item, kAXTitleAttribute) as String?) == title {
                    AXUIElementPerformAction(item, kAXPressAction as CFString)
                    return
                }
            }
        }
    }
}
