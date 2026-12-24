import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt
import notify
import os

/// The battery and the charger. A Mac without a battery has no percentage.
struct PowerSource: Equatable {
    var plugged = true
    var battery: Int?

    static func current() -> PowerSource {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return PowerSource() }
        var result = PowerSource()
        if let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() { result.plugged = (type as String) == kIOPMACPowerKey }
        for source in IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] ?? [] {
            guard let row = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  row[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = row[kIOPSCurrentCapacityKey] as? Int, let full = row[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
            result.battery = min(100, now * 100 / full)
        }
        return result
    }
}

/// What the Mac app shows about working with the lid closed.
public struct LidStatus: Equatable, Sendable {
    public enum Pause: String, Sendable { case battery, heat, failed }
    public var exists = false       // only laptops have one
    public var wanted = false       // away mode is on
    public var holds = false        // closing the lid won't stop anything right now
    public var sure = false         // and nothing macOS does by itself can change that
    public var closed = false
    public var pause: Pause?        // why it doesn't hold although it's wanted
    public init() {}

    /// Below this the Mac may sleep, so work is kept instead of lost when the battery runs out.
    static let lowest = 10, enoughAgain = 15

    static func pause(_ power: PowerSource, heat: ProcessInfo.ThermalState, before: Pause?) -> Pause? {
        if heat == .critical || (heat == .serious && before == .heat) { return .heat }
        guard !power.plugged, let battery = power.battery else { return nil }
        return battery <= lowest || (before == .battery && battery < enoughAgain) ? .battery : nil
    }
}

/// Keeps the Mac running with its lid closed, also on battery, with two switches in macOS:
/// - the lid switch that external displays use. It needs no password, but macOS clears it by itself, for example ten seconds after a notification
///   lit the display of a closed, locked Mac, and then the Mac falls asleep in that same moment. Setting it again is too late.
/// - `SleepDisabled`, which nothing overrides. It needs the person's permission once (see PowerPermission).
/// Both stay on if we crash, so a tiny guard process (PromptawayLid) clears it when we're gone and nobody took over.
final class LidKeeper {
    private(set) var status = LidStatus()
    private(set) var power = PowerSource.current()
    var onChange: () -> Void = {}
    /// Set only by checks: a lid that's closed or open, on a Mac that is allowed to keep working.
    var pretend: Bool?

    private let queue: DispatchQueue, folder: URL
    private let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    private var connection: io_connect_t = 0
    private var claim: Int32 = -1                         // locked while we hold the lid, so an old guard knows someone took over
    private var guardian: (pid: pid_t, line: Int32, exit: DispatchSourceProcess)?
    private var port: IONotificationPortRef?, interest: io_object_t = 0
    private var tokens: [Int32] = [], heatWatcher: NSObjectProtocol?

    init(queue: DispatchQueue, folder: URL) {
        self.queue = queue
        self.folder = folder
        readLid()
    }

    /// Everything here runs on the hub's queue.
    func start(wanted: Bool) {
        for name in [kIOPSNotifyPowerSource, kIOPSNotifyTimeRemaining] {
            var token: Int32 = 0
            if notify_register_dispatch(name, &token, queue, { [weak self] _ in self?.update() }) == NOTIFY_STATUS_OK { tokens.append(token) }
        }
        _ = ProcessInfo.processInfo.thermalState          // macOS sends changes only after it was read once
        heatWatcher = NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.queue.async { self?.update() }
        }
        if status.exists, let port = IONotificationPortCreate(kIOMainPortDefault) {
            self.port = port
            IONotificationPortSetDispatchQueue(port, queue)
            IOServiceAddInterestNotification(port, root, kIOGeneralInterest, { context, _, _, _ in
                Unmanaged<LidKeeper>.fromOpaque(context!).takeUnretainedValue().lidMayHaveMoved()
            }, Unmanaged.passUnretained(self).toOpaque(), &interest)
        }
        if !wanted, wasLeft { allowSleep() }       // a guard that couldn't do its work
        want(wanted)
    }

    func want(_ on: Bool) {
        status.wanted = on
        update()
    }

    /// Looks again at the lid, battery and heat, and sets macOS's switch to match.
    func update() {
        let before = (status, power)
        readLid()
        power = .current()
        if status.wanted, status.exists {
            status.pause = LidStatus.pause(power, heat: ProcessInfo.processInfo.thermalState, before: status.pause)
            if status.pause == nil {
                status.holds = hold()
                if !status.holds { status.pause = .failed }
            } else { release() }
        } else {
            status.pause = nil
            release()
        }
        if let pretend { status.closed = pretend; status.sure = pretend }
        guard before != (status, power) else { return }
        if before.0 != status { Self.note("lid \(status.closed ? "closed" : "open"), wanted \(status.wanted), holds \(status.holds), sure \(status.sure), pause \(status.pause?.rawValue ?? "none"), \(power.plugged ? "plugged in" : "on battery"), \(power.battery ?? -1)%") }
        onChange()
    }

    /// When we quit, the guard clears the switch a little later. A restarted copy can take over before that, so the Mac doesn't fall asleep in between.
    func leave() {
        if claim >= 0 { close(claim); claim = -1 }
        if let guardian { guardian.exit.cancel(); close(guardian.line) }
        guardian = nil
    }

    /// Readable in macOS's log afterwards, because nobody watches a closed Mac. NSLog's text didn't show up there.
    static func note(_ text: String) { Logger(subsystem: "com.promptaway.mac", category: "lid").notice("\(text, privacy: .public)") }

    private func readLid() {
        let state = property("AppleClamshellState")
        status.exists = state != nil
        status.closed = state ?? false
    }

    private func property(_ name: String) -> Bool? { IORegistryEntryCreateCFProperty(root, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool }

    private func lidMayHaveMoved() {
        guard property("AppleClamshellState") != status.closed else { return }
        update()
        // macOS works this out at each move of the lid, so it's the one honest answer to "will it sleep?".
        Self.note("macOS says a closed lid \(property("AppleClamshellCausesSleep") == true ? "causes" : "doesn't cause") sleep")
    }

    // MARK: macOS's switch

    private func hold() -> Bool {
        if claim < 0 {
            let file = open(folder.appendingPathComponent("lid.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
            guard file >= 0 else { return false }
            guard flock(file, LOCK_EX | LOCK_NB) == 0 else { close(file); return false }
            claim = file
        }
        // Never without the guard: a Mac that can't sleep in a bag is worse than one that does.
        guard guardian != nil || startGuard() else { release(); return false }
        guard flip(true) else { return false }
        if PowerPermission.isAllowed, property("SleepDisabled") != true {
            FileManager.default.createFile(atPath: mark, contents: nil)       // so the guard knows it was us
            if PowerPermission.pmset("-a disablesleep 1") { for _ in 0..<20 where property("SleepDisabled") != true { usleep(50_000) } }
        }
        status.sure = property("SleepDisabled") == true
        return true
    }

    private var mark: String { folder.appendingPathComponent("lid.lock.sleep").path }
    private var wasLeft: Bool { FileManager.default.fileExists(atPath: mark) }
    private func allowSleep() {
        guard wasLeft else { return }
        if PowerPermission.pmset("-a disablesleep 0") { try? FileManager.default.removeItem(atPath: mark) } else { Self.note("couldn't allow sleep again") }
        for _ in 0..<20 where property("SleepDisabled") == true { usleep(50_000) }
    }

    private func release() {
        status.holds = false; status.sure = false
        guard claim >= 0 else { return }
        allowSleep()             // first: macOS looks at a closed lid when the other switch goes off
        _ = flip(false)
        if let guardian { guardian.exit.cancel(); kill(guardian.pid, SIGKILL); waitpid(guardian.pid, nil, 0); close(guardian.line) }
        guardian = nil
        close(claim)
        claim = -1
    }

    private func flip(_ on: Bool) -> Bool {
        if connection == 0, IOServiceOpen(root, mach_task_self_, 0, &connection) != kIOReturnSuccess { connection = 0; return false }
        var value: UInt64 = on ? 1 : 0
        return IOConnectCallScalarMethod(connection, UInt32(kPMSetClamshellSleepState), &value, 1, nil, nil) == kIOReturnSuccess
    }

    private func startGuard() -> Bool {
        guard let program = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("PromptawayLid").path else { return false }
        var ends: [Int32] = [0, 0]
        guard pipe(&ends) == 0 else { return false }
        ends.forEach { _ = fcntl($0, F_SETFD, FD_CLOEXEC) }       // Claude must not inherit our end, or it would never close
        var actions: posix_spawn_file_actions_t?, attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions); posix_spawnattr_init(&attributes)
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes) }
        posix_spawn_file_actions_adddup2(&actions, ends[0], 0)
        for descriptor in [Int32(1), 2] { posix_spawn_file_actions_addopen(&actions, descriptor, "/dev/null", O_WRONLY, 0) }
        // Its own session: macOS ends everything in our group together with us.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        var arguments: [UnsafeMutablePointer<CChar>?] = [strdup(program), strdup(folder.appendingPathComponent("lid.lock").path), nil]
        defer { arguments.forEach { free($0) } }
        var pid: pid_t = 0
        let started = posix_spawn(&pid, program, &actions, &attributes, &arguments, environ) == 0
        close(ends[0])
        guard started else { close(ends[1]); log("the lid guard didn't start"); return false }
        let exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
        exit.setEventHandler { [weak self] in
            waitpid(pid, nil, 0)
            guard let self, self.guardian?.pid == pid else { return }
            close(self.guardian!.line)
            self.guardian = nil
            self.update()
        }
        exit.resume()
        guardian = (pid, ends[1], exit)
        return true
    }
}
