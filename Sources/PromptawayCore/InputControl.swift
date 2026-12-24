import AppKit
import ApplicationServices
import CoreGraphics
import IOKit.pwr_mgt

/// Turns what a phone sends into the Mac's own pointer and key events. macOS lets these through only after
/// the person allowed Promptaway under Privacy & Security, then Accessibility.
///
/// Each message is one line of JSON with a `t`:
/// `move` (x, y: points to move by), `to` (x, y: 0 to 1 across the picture: the main display, or the window that's shown), `down` and `up` (b: 0 left, 1 right),
/// `click` (b, n: 1 to 3), `scroll` (x, y: pixels), `key` (k: Mac key code, m: ["cmd", "shift", "opt", "ctrl"]),
/// `text` (s), `media` (k: volumeUp, volumeDown, mute, brightnessUp, brightnessDown, play, next, previous).
final class InputControl: @unchecked Sendable {
    /// Set by tests: nothing reaches the real Mac, and every message is written to standard output instead.
    static let testing = ["1", "busy", "apps", "windows"].contains(ProcessInfo.processInfo.environment["PROMPTAWAY_SCREEN_TEST"] ?? "")

    private let source = CGEventSource(stateID: .hidSystemState)
    private let queue = DispatchQueue(label: "promptaway.input", qos: .userInteractive)
    private var held: CGMouseButton?
    private var rest = CGPoint.zero          // scrolling in parts of a pixel adds up
    private var asked = false
    private var activity: IOPMAssertionID = 0
    /// Where the pointer is in the test picture, 0 to 1.
    private(set) var testPointer = CGPoint(x: 0.5, y: 0.5)

    private let lock = NSLock()
    private var part: CGRect?
    /// The part of the screen the phone sees, when that's one window. Taps count from its corner, and the pointer stays inside.
    var view: CGRect? {
        get { lock.lock(); defer { lock.unlock() }; return part }
        set { lock.lock(); part = newValue; lock.unlock() }
    }
    /// Asked before each action: may it go ahead, at this place? See `OneWindow`.
    var gate: ((String, CGPoint?) -> Bool)?
    private var bounds: CGRect { view ?? (Self.testing ? CGRect(x: 0, y: 0, width: 1470, height: 956) : CGDisplayBounds(CGMainDisplayID())) }
    /// Where the pointer is on the test screen, in points.
    var testPoint: CGPoint { lock.lock(); defer { lock.unlock() }; return testAt }
    private var testAt = CGPoint(x: 735, y: 478)

    /// [x] and [y] go from 0 to 1 across [part].
    static func place(_ x: Double, _ y: Double, in part: CGRect) -> CGPoint {
        CGPoint(x: part.minX + min(max(x, 0), 1) * (part.width - 1), y: part.minY + min(max(y, 0), 1) * (part.height - 1))
    }
    static func keep(_ point: CGPoint, in part: CGRect) -> CGPoint { CGPoint(x: min(max(point.x, part.minX), part.maxX - 1), y: min(max(point.y, part.minY), part.maxY - 1)) }

    static var allowed: Bool { testing || AXIsProcessTrusted() }

    /// Shows macOS's own question on the Mac, once per run of the app.
    func ask() {
        guard !asked else { return }
        asked = true
        DispatchQueue.main.async { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary) }
    }

    /// Returns false when Accessibility isn't allowed, so the phone can say so.
    func handle(_ line: Data) -> Bool {
        guard Self.allowed else { ask(); return false }
        guard let row = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], let kind = row["t"] as? String else { return true }
        queue.async { [self] in
            if Self.testing { return test(kind, row, line) }
            // Someone is using the Mac, so the display stays on.
            IOPMAssertionDeclareUserActivity("Promptaway remote control" as CFString, kIOPMUserActiveLocal, &activity)
            apply(kind, row)
        }
        return true
    }

    private func number(_ row: [String: Any], _ key: String) -> Double { (row[key] as? NSNumber)?.doubleValue ?? 0 }
    private func button(_ row: [String: Any]) -> CGMouseButton { (row["b"] as? Int) == 1 ? .right : .left }

    private func apply(_ kind: String, _ row: [String: Any]) {
        let bounds = bounds
        let at = CGEvent(source: nil)?.location ?? CGPoint(x: bounds.midX, y: bounds.midY)
        guard gate?(kind, at) ?? true else { held = nil; return }
        // The pointer was left outside the window that's shown. Bring it in, and don't click where nobody aimed.
        if view != nil, ["click", "down", "scroll"].contains(kind), !bounds.contains(at) {
            mouse(.mouseMoved, CGPoint(x: bounds.midX, y: bounds.midY), .left)
            if kind != "scroll" { return }
        }
        switch kind {
        case "move":
            let to = Self.keep(CGPoint(x: at.x + number(row, "x"), y: at.y + number(row, "y")), in: bounds)
            mouse(held == .right ? .rightMouseDragged : held == .left ? .leftMouseDragged : .mouseMoved, to, held ?? .left)
        case "to":
            let to = Self.place(number(row, "x"), number(row, "y"), in: bounds)
            mouse(held == .right ? .rightMouseDragged : held == .left ? .leftMouseDragged : .mouseMoved, to, held ?? .left)
        case "down":
            let b = button(row); held = b
            mouse(b == .right ? .rightMouseDown : .leftMouseDown, at, b)
        case "up":
            let b = held ?? button(row); held = nil
            mouse(b == .right ? .rightMouseUp : .leftMouseUp, at, b)
        case "click":
            let b = button(row), count = min(max((row["n"] as? Int) ?? 1, 1), 3)
            for n in 1...count {
                mouse(b == .right ? .rightMouseDown : .leftMouseDown, at, b, clicks: Int64(n))
                mouse(b == .right ? .rightMouseUp : .leftMouseUp, at, b, clicks: Int64(n))
            }
        case "scroll":
            rest.x += number(row, "x"); rest.y += number(row, "y")
            let x = rest.x.rounded(.towardZero), y = rest.y.rounded(.towardZero)
            rest.x -= x; rest.y -= y
            if x != 0 || y != 0 {
                CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: Int32(y), wheel2: Int32(x), wheel3: 0)?.post(tap: .cghidEventTap)
            }
        case "key":
            guard let code = row["k"] as? Int, (0...127).contains(code) else { return }
            key(CGKeyCode(code), (row["m"] as? [String]) ?? [])
        case "text":
            guard let text = row["s"] as? String, text.count <= 10_000 else { return }
            type(text)
        case "media":
            guard let name = row["k"] as? String, let code = Self.media[name] else { return }
            media(code)
        default: break
        }
    }

    private func mouse(_ type: CGEventType, _ at: CGPoint, _ button: CGMouseButton, clicks: Int64 = 1) {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: at, mouseButton: button) else { return }
        event.setIntegerValueField(.mouseEventClickState, value: clicks)
        event.post(tap: .cghidEventTap)
    }

    static let modifiers: [String: (code: CGKeyCode, flag: CGEventFlags)] = [
        "cmd": (55, .maskCommand), "shift": (56, .maskShift), "opt": (58, .maskAlternate), "ctrl": (59, .maskControl),
    ]

    /// Modifiers are pressed as real keys around the key, because some system shortcuts ignore flags alone.
    private func key(_ code: CGKeyCode, _ names: [String]) {
        let mods = names.compactMap { Self.modifiers[$0] }
        var flags = CGEventFlags()
        for mod in mods {
            flags.insert(mod.flag)
            post(mod.code, down: true, flags)
        }
        if ![55, 56, 58, 59].contains(code) {
            post(code, down: true, flags)
            post(code, down: false, flags)
        }
        for mod in mods.reversed() {
            flags.remove(mod.flag)
            post(mod.code, down: false, flags)
        }
    }

    private func post(_ code: CGKeyCode, down: Bool, _ flags: CGEventFlags) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        event.flags = flags
        event.post(tap: .cghidEventTap)
    }

    /// Any text in any script, as if typed. New lines press Return.
    private func type(_ text: String) {
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            if index > 0 { key(36, []) }
            let units = Array(line.utf16)
            var start = 0
            while start < units.count {
                var end = min(start + 16, units.count)
                if end < units.count, UTF16.isLeadSurrogate(units[end - 1]) { end -= 1 }     // never split a character
                let part = Array(units[start..<end])
                for down in [true, false] {
                    guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                    event.keyboardSetUnicodeString(stringLength: part.count, unicodeString: part)
                    event.post(tap: .cghidEventTap)
                }
                start = end
            }
        }
    }

    static let media: [String: Int] = ["volumeUp": 0, "volumeDown": 1, "brightnessUp": 2, "brightnessDown": 3, "mute": 7, "play": 16, "next": 17, "previous": 18]

    /// The keys above the numbers on a Mac keyboard aren't ordinary keys, and arrive as system events.
    private func media(_ code: Int) {
        for down in [true, false] {
            let state = down ? 0xa00 : 0xb00
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state)), timestamp: 0,
                               windowNumber: 0, context: nil, subtype: 8, data1: (code << 16) | state, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    /// Types the Mac's password at its lock screen and presses Return. The caller checked that the screen is locked.
    /// Ordinary keys where the character has one, so the lock screen's secure field gets real key presses.
    func unlock(_ password: String) -> Bool {
        guard Self.allowed else { ask(); return false }
        queue.async { [self] in
            if Self.testing { return FileHandle.standardOutput.write(Data("unlock \(password.count) characters\n".utf8)) }
            IOPMAssertionDeclareUserActivity("Promptaway unlocking" as CFString, kIOPMUserActiveLocal, &activity)   // wakes the display
            usleep(700_000)
            post(56, down: true, [.maskShift]); post(56, down: false, [])     // brings up the password field and types nothing
            usleep(400_000)
            for character in password {
                if let (code, shift) = Self.keys[character] { key(code, shift ? ["shift"] : []) } else { type(String(character)) }
                usleep(12_000)
            }
            usleep(150_000)
            key(36, [])
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) {      // only whether it worked, for the log
                LidKeeper.note("typed the password, the Mac is \(Hub.isScreenLocked() ? "still locked" : "unlocked"), displays asleep \(SpareDisplay.isAsleep)")
            }
        }
        return true
    }

    /// Characters on the Mac's US layout, and whether each needs shift.
    static let keys: [Character: (CGKeyCode, Bool)] = {
        let codes: [CGKeyCode] = [50, 18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24, 12, 13, 14, 15, 17, 16, 32, 34, 31, 35, 33, 30, 42,
                                  0, 1, 2, 3, 5, 4, 38, 40, 37, 41, 39, 6, 7, 8, 9, 11, 45, 46, 43, 47, 44]
        var map: [Character: (CGKeyCode, Bool)] = [" ": (49, false)]
        for (index, character) in "`1234567890-=qwertyuiop[]\\asdfghjkl;'zxcvbnm,./".enumerated() { map[character] = (codes[index], false) }
        for (index, character) in "~!@#$%^&*()_+QWERTYUIOP{}|ASDFGHJKL:\"ZXCVBNM<>?".enumerated() { map[character] = (codes[index], true) }
        return map
    }()

    private func test(_ kind: String, _ row: [String: Any], _ line: Data) {
        let bounds = bounds, at = testPoint
        guard gate?(kind, at) ?? true else { return FileHandle.standardOutput.write(Data("refused ".utf8) + line + Data("\n".utf8)) }
        if kind == "move" || kind == "to" {
            let to = kind == "to" ? Self.place(number(row, "x"), number(row, "y"), in: bounds) : Self.keep(CGPoint(x: at.x + number(row, "x"), y: at.y + number(row, "y")), in: bounds)
            lock.lock(); testAt = to; lock.unlock()
        }
        switch kind {
        case "move": testPointer = CGPoint(x: min(max(testPointer.x + number(row, "x") / 1470, 0), 1), y: min(max(testPointer.y + number(row, "y") / 956, 0), 1))
        case "to": testPointer = CGPoint(x: number(row, "x"), y: number(row, "y"))
        default: break
        }
        FileHandle.standardOutput.write(Data("input ".utf8) + line + Data("\n".utf8))
    }
}
