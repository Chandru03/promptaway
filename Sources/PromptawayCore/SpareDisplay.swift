import CoreGraphics
import Foundation
import IOKit.pwr_mgt
import PromptawayDisplay

/// Gives a Mac with a closed lid a screen that a phone can see and use, only while one looks at it.
/// macOS turns the built-in display off when the lid closes, and without another one there's no picture. So we add one made of software,
/// the size of the built-in one, and make it the main display, with all windows on it.
final class SpareDisplay: @unchecked Sendable {
    /// The display to show, while there is one. Only changed on `queue`.
    private(set) var id: CGDirectDisplayID?

    private let queue = DispatchQueue(label: "promptaway.display", qos: .userInitiated, autoreleaseFrequency: .workItem)     // so a removed display really goes
    private var display: SoftwareDisplay?
    private var staysOn: IOPMAssertionID = 0
    private var size = SpareDisplay.builtInSize() ?? (1470, 956)

    /// Every display macOS knows, except ours.
    static func others(than ours: CGDirectDisplayID?) -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).filter { $0 != ours }
    }

    /// With the lid closed, macOS may still count the built-in display, although it's off.
    var hasOtherScreen: Bool { Self.others(than: id).contains { CGDisplayIsBuiltin($0) == 0 } }

    /// Every display is off. With the lid closed, macOS then wakes them only for its own programs.
    static var isAsleep: Bool { let all = others(than: nil); return !all.isEmpty && all.allSatisfy { CGDisplayIsAsleep($0) != 0 } }

    /// Works with the lid open. With it closed, only while the Mac is charging, if at all.
    static func wake() {
        var id: IOPMAssertionID = 0
        IOPMAssertionDeclareUserActivity("Promptaway shows the screen" as CFString, kIOPMUserActiveLocal, &id)
    }

    private static func builtInSize() -> (UInt32, UInt32)? {
        guard let builtIn = others(than: nil).first(where: { CGDisplayIsBuiltin($0) != 0 }), let mode = CGDisplayCopyDisplayMode(builtIn),
              mode.width >= 640, mode.height >= 400 else { return nil }
        return (UInt32(mode.width), UInt32(mode.height))
    }

    /// Takes about half a second. Tells whether there's a display to show now.
    func show(_ done: @escaping (Bool) -> Void) {
        queue.async { [self] in
            stayOn()                    // first: macOS arranges no displays while they're asleep
            if display == nil { make() }
            if display == nil, staysOn != 0 { IOPMAssertionRelease(staysOn); staysOn = 0 }
            done(display != nil)
        }
    }

    func remove(_ done: @escaping () -> Void = {}) {
        queue.async { [self] in
            defer { done() }
            if staysOn != 0 { IOPMAssertionRelease(staysOn); staysOn = 0 }
            guard display != nil, let old = id else { return }
            autoreleasepool {
                arrange { config, builtIn in CGConfigureDisplayMirrorOfDisplay(config, builtIn, kCGNullDirectDisplay) }
                display = nil; id = nil
            }
            // Without this, macOS keeps a display that another one copied until our app quits, although we let go of it.
            CGRestorePermanentDisplayConfiguration()
            let gone = wait { !Self.others(than: nil).contains(old) }
            LidKeeper.note(gone ? "the software display is gone" : "the software display didn't go")
        }
    }

    private func make() {
        if let now = Self.builtInSize() { size = now }
        let started = Date(), slept = Self.isAsleep
        guard let made = SoftwareDisplay(width: size.0, height: size.1) else { return LidKeeper.note("macOS made no software display") }
        let new = made.displayID
        guard wait(for: { CGDisplayIsOnline(new) != 0 }) else { return LidKeeper.note("the software display didn't come up") }
        if slept {
            // With another display there, macOS may count the closed Mac as a desktop one, and then this wakes it.
            Self.wake()
            guard wait(for: { !Self.others(than: new).contains { CGDisplayIsAsleep($0) != 0 } }) else { return LidKeeper.note("the displays are asleep, and macOS doesn't wake them") }
        }
        display = made; id = new
        // The built-in display copies it, so every window moves over and goes back later. Without a built-in one, it's the main display anyway.
        arrange { config, builtIn in CGConfigureDisplayMirrorOfDisplay(config, builtIn, new) }
        let main = wait { CGMainDisplayID() == new }
        LidKeeper.note("software display \(size.0) x \(size.1) after \(Int(-started.timeIntervalSinceNow * 1000)) ms, main \(main), asleep \(CGDisplayIsAsleep(new) != 0), others \(Self.others(than: new).count)")
    }

    /// For this app only, so macOS undoes it if we crash.
    private func arrange(_ change: (CGDisplayConfigRef?, CGDirectDisplayID) -> CGError) {
        guard let builtIn = Self.others(than: id).first(where: { CGDisplayIsBuiltin($0) != 0 }) else { return }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return }
        guard change(config, builtIn) == .success else { CGCancelDisplayConfiguration(config); return LidKeeper.note("the displays couldn't be arranged") }
        let result = CGCompleteDisplayConfiguration(config, .forAppOnly)
        if result != .success { LidKeeper.note("the displays couldn't be arranged: \(result.rawValue)") }
    }

    /// A display that's asleep has no picture, and nobody can move the mouse of a closed Mac.
    private func stayOn() {
        Self.wake()
        guard staysOn == 0 else { return }
        IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Promptaway shows the screen" as CFString, &staysOn)
    }

    private func wait(for ready: () -> Bool) -> Bool {
        for _ in 0..<60 { if ready() { return true }; usleep(50_000) }
        return ready()
    }
}
