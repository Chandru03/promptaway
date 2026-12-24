import AppKit
import ApplicationServices
import Foundation

/// Away mode, as the Mac and the phones show it. The Mac writes the words, so every app says the same.
public struct AwayStatus: Codable, Equatable, Sendable {
    public struct Step: Codable, Equatable, Identifiable, Sendable {
        public enum State: String, Codable, Sendable { case doing, done, failed, setup }     // setup: the person has to allow something on the Mac once
        public var id: String, state: State, title: String, text: String
    }
    public var on = false
    public var ready = false            // everything was tried
    public var steps: [Step] = []
    public init() {}
}

/// Something worth a notification that isn't a question from Claude.
public struct Notice: Codable, Equatable, Identifiable, Sendable {
    public var id: String, kind: String, title: String, text: String, at: Double
}

/// Low Power Mode, with what it was before, separately for battery and charger.
struct LowPower: Codable, Equatable {
    var battery: Int?, charger: Int?

    static func parse(_ text: String) -> LowPower {
        var result = LowPower(), onBattery = false
        for line in text.split(separator: "\n") {
            if line.hasPrefix("Battery Power") { onBattery = true } else if line.hasPrefix("AC Power") { onBattery = false }
            let words = line.split(separator: " ")
            guard words.count == 2, words[0] == "lowpowermode", let value = Int(words[1]) else { continue }
            if onBattery { result.battery = value } else { result.charger = value }
        }
        return result
    }
    static func current() -> LowPower { parse(PowerPermission.run("/usr/bin/pmset", ["-g", "custom"], limit: 5).text) }
    var isOn: Bool { (battery ?? 1) == 1 && (charger ?? 1) == 1 && self != LowPower() }

    /// Each call takes a moment, so never on the hub's queue. True when macOS confirms it.
    static func set(_ wanted: LowPower) -> Bool {
        let now = current()
        if let value = wanted.battery, value != now.battery { PowerPermission.pmset("-b lowpowermode \(value)") }
        if let value = wanted.charger, value != now.charger { PowerPermission.pmset("-c lowpowermode \(value)") }
        return current() == wanted
    }
    static func on(_ before: LowPower) -> Bool { set(LowPower(battery: before.battery.map { _ in 1 }, charger: before.charger.map { _ in 1 })) }
}

/// Joins the iPhone's hotspot the way a person does: by choosing the phone in the Wi-Fi menu, which also switches its hotspot on.
/// Apple keeps the direct way for its own apps. This one needs the Accessibility permission, like controlling the Mac from the phone.
enum Hotspot {
    enum Outcome { case joined, notAllowed, locked, notFound, failed }

    /// iPhones and iPads always hand out these addresses.
    static func isHotspot(_ address: String) -> Bool { address.hasPrefix("172.20.10.") }
    static var isJoined: Bool { Addresses.all().contains { $0.name.hasPrefix("en") && isHotspot($0.address) } }

    /// Takes up to a minute, so never on the hub's queue.
    static func join() -> Outcome {
        if isJoined { return .joined }
        guard AXIsProcessTrusted() else { return .notAllowed }
        guard !Hub.isScreenLocked() else { return .locked }
        guard let button = menuButton() else { return .notFound }
        AXUIElementPerformAction(button, kAXPressAction as CFString)
        defer { if menu() != nil { AXUIElementPerformAction(button, kAXPressAction as CFString) } }
        var phone: AXUIElement?
        for look in 0..<30 {
            Thread.sleep(forTimeInterval: 0.5)
            guard let menu = menu() else { continue }
            if look == 1, let toggle = all(menu).first(where: { text($0, kAXIdentifierAttribute) == "wifi-header" && text($0, kAXRoleAttribute) == kAXCheckBoxRole }), value(toggle, kAXValueAttribute) as? Int == 0 {
                AXUIElementPerformAction(toggle, kAXPressAction as CFString)       // Wi-Fi was off
            }
            let rows = all(menu).map { Row(role: text($0, kAXRoleAttribute), id: text($0, kAXIdentifierAttribute), words: text($0, kAXDescriptionAttribute) + text($0, kAXTitleAttribute)) }
            if let index = pick(rows) { phone = all(menu)[safe: index]; break }
        }
        guard let phone else { return .notFound }
        AXUIElementPerformAction(phone, kAXPressAction as CFString)
        for _ in 0..<80 { if isJoined { return .joined }; Thread.sleep(forTimeInterval: 0.5) }
        return .failed
    }

    struct Row { var role: String, id: String, words: String }
    /// The first hotspot in the menu: one that's named so, or the first row under a heading about hotspots.
    static func pick(_ rows: [Row]) -> Int? {
        func isRow(_ r: Row) -> Bool { [kAXCheckBoxRole, kAXButtonRole, kAXMenuItemRole].contains(r.role) && r.id != "wifi-header" }
        if let named = rows.firstIndex(where: { isRow($0) && $0.id.lowercased().contains("hotspot") }) { return named }
        guard let heading = rows.firstIndex(where: { $0.role == "AXHeading" && $0.words.lowercased().contains("hotspot") }) else { return nil }
        for index in rows.indices.dropFirst(heading + 1) {
            if rows[index].role == "AXHeading" { return nil }
            if isRow(rows[index]) { return index }
        }
        return nil
    }

    private static func menuButton() -> AXUIElement? {
        // The menu bar has its own process since macOS 27. Before that it was Control Center's.
        for id in ["com.apple.MenuBarAgent", "com.apple.controlcenter"] {
            guard let app = app(id), let bar = value(app, "AXExtrasMenuBar") else { continue }
            if let found = all(bar as! AXUIElement).first(where: { text($0, kAXIdentifierAttribute) == "com.apple.menuextra.wifi" }) { return found }
        }
        return nil
    }
    private static func menu() -> AXUIElement? {
        guard let app = app("com.apple.controlcenter"), let windows = value(app, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        return windows.first { all($0).contains { text($0, kAXIdentifierAttribute) == "wifi-header" } }
    }
    private static func app(_ id: String) -> AXUIElement? {
        guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else { return nil }
        let app = AXUIElementCreateApplication(running.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 2)
        return app
    }
    private static func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var result: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
    }
    private static func text(_ element: AXUIElement, _ name: String) -> String { value(element, name) as? String ?? "" }
    private static func all(_ element: AXUIElement, _ depth: Int = 0) -> [AXUIElement] {
        [element] + (depth > 12 ? [] : (value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []).flatMap { all($0, depth + 1) })
    }
}

private extension Array { subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil } }

/// Everything that happens between "I'm leaving" and "I'm back". Runs on the hub's queue.
final class AwayMode {
    /// Kept in the state file, so a restart in the middle of a trip carries on.
    struct Saved: Codable {
        var since: Double, wasClosed: Bool
        var power: LowPower? = nil          // what to put back
    }

    private(set) var status = AwayStatus()
    private(set) var notices: [Notice] = []
    let lid: LidKeeper, meter = HealthMeter()
    var saved: Saved? { didSet { onSave(saved) } }
    var onSave: (Saved?) -> Void = { _ in }, onChange: () -> Void = {}
    var joinsHotspot = true

    private let queue: DispatchQueue, slow = DispatchQueue(label: "promptaway.away", qos: .userInitiated)
    /// Tests must not touch the lid, the battery setting or the Wi-Fi of the Mac they run on.
    private let pretend = InputControl.testing
    private var stress = StressWatch(), pressure: DispatchSourceMemoryPressure?, trip = 0, lastLid: Bool?, asleep: Date?, lastPause: LidStatus.Pause?

    init(queue: DispatchQueue, lid: LidKeeper) { self.queue = queue; self.lid = lid }

    /// A restart of the Mac ends the trip: someone had to log in.
    static func continues(_ saved: Saved, booted: Double) -> Bool { saved.since > booted }
    private static var booted: Double {
        var time = timeval(), size = MemoryLayout<timeval>.size
        return sysctlbyname("kern.boottime", &time, &size, nil, 0) == 0 ? Double(time.tv_sec) : 0
    }

    func resume(_ old: Saved?) {
        guard let old, Self.continues(old, booted: Self.booted) else {
            if let power = old?.power { slow.async { _ = LowPower.set(power) } }
            saved = nil
            return lid.start(wanted: false)
        }
        saved = old
        status.on = true
        lid.start(wanted: true)
        begin(announce: false)
    }

    func start() {
        guard !status.on else { return }
        saved = Saved(since: Date().timeIntervalSince1970, wasClosed: false)
        status = AwayStatus(); status.on = true
        notices = []
        meter.resetPeaks()
        if pretend { return beginPretending() }
        lid.want(true)
        begin(announce: true)
    }

    func stop(because reason: String) {
        guard status.on else { return }
        note("away mode ends: \(reason)")
        trip += 1
        let power = saved?.power
        saved = nil
        status = AwayStatus(); notices = []
        stress = StressWatch(); pressure?.cancel(); pressure = nil
        // Low Power Mode first: the Mac may fall asleep the moment the lid may close it again.
        slow.async { [self] in
            if let power { _ = LowPower.set(power) }
            queue.async { [self] in if !status.on, !pretend { lid.want(false) }; onChange() }
        }
        onChange()
    }

    private func beginPretending() {
        set("lid", .done, "Works with the lid closed", "Down to \(LidStatus.lowest)% battery.")
        set("hotspot", .doing, "Your iPhone’s hotspot", "Looking for your iPhone")
        trip += 1
        let mine = trip
        queue.asyncAfter(deadline: .now() + 1) { [self] in
            guard mine == trip else { return }
            set("hotspot", .done, "Your iPhone’s hotspot", "Your Mac is connected to it.")
            status.ready = true
            tell("ready", "Wi-Fi is connected. You can close your Mac now", "Claude keeps working.")
        }
    }

    private static let howToAllow = "On your Mac, open Promptaway and click Allow under Away mode. You only do this once."

    /// Low Power Mode, then the hotspot, then "you can close it". One failing doesn't stop the others.
    private func begin(announce: Bool) {
        trip += 1
        let mine = trip
        lastLid = nil
        note("away mode begins")
        pressure?.cancel()
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: queue)
        source.setEventHandler { [weak self] in self?.look() }
        source.resume()
        pressure = source
        setLidStep()
        set("power", .doing, "Low Power Mode", "Switching it on")
        if joinsHotspot { set("hotspot", .doing, "Your iPhone’s hotspot", "Looking for your iPhone") }
        if !lid.status.closed { SpareDisplay.wake() }       // started from the phone, the displays may be asleep, and later nobody can wake them
        lidChanged()
        look()
        slow.async { [self] in
            let before = LowPower.current(), allowed = PowerPermission.isAllowed
            // Remember it first, so a crash in between can still put it back.
            guard queue.sync(execute: { () -> Bool in
                guard mine == trip else { return false }
                if allowed, saved?.power == nil, !before.isOn { saved?.power = before }
                return true
            }) else { return }
            let power = before.isOn || (allowed && LowPower.on(before))
            queue.sync {
                guard mine == trip else { return }
                if power { set("power", .done, "Low Power Mode", "On. The battery lasts longer and the Mac stays cooler.") }
                else if !allowed { set("power", .setup, "Low Power Mode", Self.howToAllow) }
                else { set("power", .failed, "Low Power Mode", "macOS didn’t switch it on.") }
            }
            guard queue.sync(execute: { mine == trip }) else { return }       // ending the trip puts it back, after this
            if joinsHotspot, announce || Hotspot.isJoined {
                let hotspot = Hotspot.join()
                note("hotspot: \(hotspot)")
                queue.sync {
                    guard mine == trip else { return }
                    let title = "Your iPhone’s hotspot"
                    switch hotspot {
                    case .joined: set("hotspot", .done, title, "Your Mac is connected to it.")
                    case .notAllowed: set("hotspot", .setup, title, "On your Mac, allow Promptaway under Accessibility, so it can choose your iPhone in the Wi-Fi menu.")
                    case .locked: set("hotspot", .failed, title, "Your Mac is locked, so its Wi-Fi menu can’t be used. Unlock it and try again.")
                    case .notFound: set("hotspot", .failed, title, "Your iPhone isn’t in the Mac’s Wi-Fi menu. Keep it close, with Bluetooth and Wi-Fi on and the same Apple account.")
                    case .failed: set("hotspot", .failed, title, "Your Mac chose your iPhone but didn’t connect. Try again, or choose it yourself in the Wi-Fi menu.")
                    }
                }
            } else { queue.sync { if mine == trip { status.steps.removeAll { $0.id == "hotspot" } } } }
            queue.async { [self] in
                guard mine == trip else { return }
                status.ready = true
                if announce { announceReady() }
                onChange()
            }
        }
        onChange()
    }

    private func announceReady() {
        let online = status.steps.first { $0.id == "hotspot" }?.state == .done, power = status.steps.first { $0.id == "power" }?.state == .done
        if lid.status.exists, lid.status.holds, !lid.status.sure {
            return tell("ready", "Don’t rely on a closed Mac yet", "Any notification can put it to sleep. On your Mac, open Promptaway and click Allow under Away mode.")
        }
        guard lid.status.holds || !lid.status.exists else { return tell("ready", "Keep your Mac open", "Closing the lid would put it to sleep right now.") }
        if joinsHotspot, !online { return tell("ready", "Check your Mac’s Wi-Fi before you leave", "It isn’t on your iPhone’s hotspot. Away mode is on, so closing the lid is fine if it has another network.") }
        tell("ready", online ? "Wi-Fi is connected. You can close your Mac now" : "You can close your Mac now", power ? "Claude keeps working, and Low Power Mode is on." : "Claude keeps working. Low Power Mode is off.")
    }

    // MARK: On the way

    /// The hub calls this whenever the lid, the battery or the lock changed.
    func lidChanged() {
        guard status.on else { return }
        setLidStep()
        let closed = lid.status.closed
        defer { lastLid = closed; lastPause = lid.status.pause }
        if let pause = lid.status.pause, pause != lastPause, closed {
            if pause == .battery { tell("lid", "Your Mac is going to sleep", "Its battery is at \(lid.power.battery ?? 0)%.") }
            if pause == .heat { tell("lid", "Your Mac is going to sleep", "It’s too hot to keep working with the lid closed.") }
        }
        if closed, lastLid != true {
            saved?.wasClosed = true
            lock()
        } else if !closed, lastLid == true {
            // It may not have been locked at all. Then opening the lid is all there is.
            queue.asyncAfter(deadline: .now() + 2) { [self] in if !Hub.isScreenLocked() { unlocked() } }
        }
    }

    /// The person just allowed what was missing, so finish what a running trip couldn't do.
    func permissionChanged() {
        lid.update()
        guard status.on, !status.steps.contains(where: { $0.state == .doing }) else { return }
        begin(announce: true)
    }

    /// Back at the Mac: the lid is open and the person unlocked it. Opening it alone may be someone else, or just a look.
    func unlocked() {
        guard status.on, saved?.wasClosed == true, !lid.status.closed else { return }
        stop(because: "the lid is open and the Mac unlocked")
    }

    /// It should never happen during a trip, so leave a trace.
    func sleeps() { asleep = Date(); if status.on { note("the Mac goes to sleep during a trip, sure \(lid.status.sure)") } }
    func woke() { if let asleep, status.on { note("the Mac slept for \(Int(-asleep.timeIntervalSinceNow)) s during a trip") }; asleep = nil }

    var pretendLock: (() -> Void)?       // for checks, so they never lock the Mac

    /// Staying awake also means staying unlocked, so lock it. The displays stay on where that's any use: with the lid closed, macOS lets nobody
    /// but its own programs wake them, so once they're off, a phone gets no picture and can't unlock the Mac until someone opens the lid.
    func lock() {
        if let pretend = pretendLock { return pretend() }
        guard !Hub.isScreenLocked() else { return }
        guard lid.status.sure, Self.lockNow() else { return lockByDisplay() }
        queue.asyncAfter(deadline: .now() + 2) { [self] in
            if Hub.isScreenLocked() { return note("locked with the displays on, asleep \(SpareDisplay.isAsleep)") }
            note("macOS didn't lock at once")
            lockByDisplay()              // a locked Mac matters more than a picture
        }
    }

    /// What Lock Screen in the Apple menu does. It isn't documented, so it's looked up by name.
    private static func lockNow() -> Bool {
        guard let library = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY), let found = dlsym(library, "SACLockScreenImmediate") else { return false }
        _ = unsafeBitCast(found, to: (@convention(c) () -> Int32).self)()
        return true
    }

    /// Turns the display off. macOS then locks as its settings say.
    private func lockByDisplay() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        try? process.run()
        let mine = trip
        queue.asyncAfter(deadline: .now() + 8) { [self] in
            let locked = Hub.isScreenLocked()
            note("displays turned off, screen \(locked ? "locked" : "not locked")")
            guard mine == trip, lid.status.closed, !locked else { return }
            tell("lock", "Your Mac isn’t locked", "Anyone who opens it can use it. In System Settings, Lock Screen, ask for the password as soon as the display is off.")
        }
    }

    /// Every half minute, and at once when macOS says memory is short.
    func look() {
        guard status.on else { return }
        let mine = trip
        meter.read { [self] health in
            queue.async { [self] in
                guard mine == trip, status.on else { return }
                for one in stress.look(health) {
                    let words = one.notice(health)
                    note("stress: \(words.title). \(words.text)")
                    tell(one.rawValue, words.title, words.text)
                }
                let over = notices.filter { row in Stress(rawValue: row.kind).map { !stress.told.contains($0) } ?? false }.map(\.id)
                if !over.isEmpty { notices.removeAll { over.contains($0.id) }; onChange() }
            }
        }
    }

    private func tell(_ kind: String, _ title: String, _ text: String) {
        notices.removeAll { $0.kind == kind }
        notices.append(Notice(id: UUID().uuidString, kind: kind, title: title, text: text, at: Date().timeIntervalSince1970))
        onChange()
    }

    private func setLidStep() {
        guard lid.status.exists else { return }
        switch lid.status.pause {
        case nil where lid.status.holds && !lid.status.sure:
            set("lid", .setup, "Works with the lid closed", "Not reliably: any notification can put a closed Mac to sleep. " + Self.howToAllow)
        case nil where lid.status.holds: set("lid", .done, "Works with the lid closed", "Down to \(LidStatus.lowest)% battery.")
        case .battery: set("lid", .failed, "Works with the lid closed", "Not now: the battery is nearly empty. Connect the charger.")
        case .heat: set("lid", .failed, "Works with the lid closed", "Not now: your Mac is too hot.")
        default: set("lid", .failed, "Works with the lid closed", "macOS didn’t allow it just now. Promptaway keeps trying.")
        }
    }
    private func set(_ id: String, _ state: AwayStatus.Step.State, _ title: String, _ text: String) {
        let step = AwayStatus.Step(id: id, state: state, title: title, text: text)
        if let index = status.steps.firstIndex(where: { $0.id == id }) { if status.steps[index] != step { status.steps[index] = step; onChange() } }
        else { status.steps.append(step); onChange() }
    }
    private func note(_ text: String) { LidKeeper.note(text) }
}
