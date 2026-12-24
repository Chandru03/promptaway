import Foundation
import IOKit

/// How hard the Mac is working. Measured only while someone looks or while it's away.
public struct Health: Codable, Equatable, Sendable {
    public struct Row: Codable, Equatable, Sendable {
        public var name: String, cpu: Int, memory: Int64      // percent of the whole Mac, bytes
    }
    public var cpu = 0                      // percent of all cores together
    public var memory = 0                   // percent
    public var memoryUsed: Int64 = 0, memoryTotal: Int64 = 0, swap: Int64 = 0
    public var pressure = 1                 // what macOS says about memory: 1 fine, 2 tight, 4 critical
    public var temperature: Int?            // the hottest part of the chip, in °C
    public var heat = 0                     // what macOS says: 0 fine, 1 warm, 2 hot and slowing down, 3 critical
    public var peakCpu = 0, peakMemory = 0, peakTemperature: Int?
    public var busiest: [Row] = [], largest: [Row] = []       // programs of this user, same names added up
    public init() {}
}

/// What to warn about. High for a while, not for a moment, because building something uses everything for a few seconds.
public enum Stress: String, Codable, CaseIterable, Sendable {
    case cpu, memory, heat

    static let patience = 120.0

    func isHigh(_ h: Health) -> Bool {
        switch self {
        case .cpu: h.cpu >= 90
        case .memory: h.memory >= 90 || h.pressure >= 4
        case .heat: (h.temperature ?? 0) >= 95 || h.heat >= 2
        }
    }
    /// macOS itself says it's serious, so don't wait.
    func isUrgent(_ h: Health) -> Bool {
        switch self {
        case .cpu: false
        case .memory: h.pressure >= 4
        case .heat: h.heat >= 2
        }
    }
    func isCalm(_ h: Health) -> Bool {
        switch self {
        case .cpu: h.cpu < 75
        case .memory: h.memory < 85 && h.pressure < 4
        case .heat: (h.temperature ?? 0) < 88 && h.heat < 2
        }
    }

    func notice(_ h: Health) -> (title: String, text: String) {
        let who: String
        switch self {
        case .cpu, .heat: who = h.busiest.first.map { $0.cpu >= 10 ? " \($0.name) is using the most, \($0.cpu)% of the processor." : "" } ?? ""
        case .memory: who = h.largest.first.map { " \($0.name) is using the most, \(Self.size($0.memory))." } ?? ""
        }
        switch self {
        case .cpu: return ("Your Mac is working very hard", "The processor is at \(h.cpu)%.\(who)")
        case .memory: return ("Your Mac is running out of memory", "\(h.memory)% is in use.\(who)")
        case .heat: return ("Your Mac is getting hot", (h.temperature.map { "It’s at \($0) °C." } ?? "macOS is slowing it down.") + who)
        }
    }
    static func size(_ bytes: Int64) -> String { String(format: "%.1f GB", locale: Locale(identifier: "en_US"), Double(bytes) / 1_073_741_824) }
}

/// Remembers since when something is high, and says each thing once until it has calmed down.
struct StressWatch {
    private var since: [Stress: Date] = [:]
    private(set) var told: Set<Stress> = []

    /// What to warn about now.
    mutating func look(_ h: Health, at now: Date = Date()) -> [Stress] {
        var fresh: [Stress] = []
        for one in Stress.allCases {
            if one.isHigh(h) {
                let start = since[one] ?? now
                since[one] = start
                if !told.contains(one), one.isUrgent(h) || now.timeIntervalSince(start) >= Stress.patience { told.insert(one); fresh.append(one) }
            } else {
                since[one] = nil
                if one.isCalm(h) { told.remove(one) }
            }
        }
        return fresh
    }
}

/// Reads everything on its own queue, because looking at every process takes a few milliseconds.
final class HealthMeter {
    private let queue = DispatchQueue(label: "promptaway.health", qos: .utility)
    private var ticks: (busy: UInt64, all: UInt64)?, times: [Int32: UInt64] = [:], last = Date.distantPast, latest = Health()
    private let sensors = Sensors()
    private static let scale: Double = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) / 1e9 }()

    func resetPeaks() { queue.async { [self] in latest.peakCpu = 0; latest.peakMemory = 0; latest.peakTemperature = nil } }

    func read(_ done: @escaping (Health) -> Void) {
        queue.async { [self] in
            // Load is a difference between two moments. An old first one would hide what's happening now.
            if last.timeIntervalSinceNow < -45 { measure(); Thread.sleep(forTimeInterval: 1) }
            if last.timeIntervalSinceNow < -0.9 { measure() }
            done(latest)
        }
    }

    private func measure() {
        let now = Date(), gap = now.timeIntervalSince(last)
        var h = Health()
        h.peakCpu = latest.peakCpu; h.peakMemory = latest.peakMemory; h.peakTemperature = latest.peakTemperature

        var load = host_cpu_load_info(), count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        _ = withUnsafeMutablePointer(to: &load) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) } }
        let idle = UInt64(load.cpu_ticks.2), all = UInt64(load.cpu_ticks.0) + UInt64(load.cpu_ticks.1) + idle + UInt64(load.cpu_ticks.3)
        if let ticks, all > ticks.all, all - idle >= ticks.busy { h.cpu = min(100, Int(Double(all - idle - ticks.busy) / Double(all - ticks.all) * 100 + 0.5)) }
        ticks = (all - idle, all)

        var vm = vm_statistics64(), size = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &vm) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { host_statistics64(host, HOST_VM_INFO64, $0, &size) } }
        // The same sum as Activity Monitor's "Memory Used".
        let pages = Int64(vm.internal_page_count) - Int64(vm.purgeable_count) + Int64(vm.wire_count) + Int64(vm.compressor_page_count)
        h.memoryUsed = max(0, pages) * Int64(getpagesize())
        h.memoryTotal = Int64(ProcessInfo.processInfo.physicalMemory)
        h.memory = min(100, Int(h.memoryUsed * 100 / max(1, h.memoryTotal)))
        var level: Int32 = 1, length = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &length, nil, 0) == 0 { h.pressure = Int(level) }
        var swap = xsw_usage(); length = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &length, nil, 0) == 0 { h.swap = Int64(swap.xsu_used) }

        h.temperature = sensors.hottest()
        h.heat = ProcessInfo.processInfo.thermalState.rawValue
        programs(&h, gap: gap)
        h.peakCpu = max(h.peakCpu, h.cpu); h.peakMemory = max(h.peakMemory, h.memory)
        if let t = h.temperature { h.peakTemperature = max(h.peakTemperature ?? t, t) }
        latest = h; last = now
    }

    private func programs(_ h: inout Health, gap: Double) {
        var pids = [Int32](repeating: 0, count: 4096)
        let found = Int(proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, Int32(pids.count * 4))) / 4
        var sums: [String: (cpu: Double, memory: Int64)] = [:], now: [Int32: UInt64] = [:]
        let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
        for pid in pids.prefix(max(0, found)) where pid > 0 {
            var usage = rusage_info_v4()
            guard withUnsafeMutablePointer(to: &usage, { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }) == 0 else { continue }
            var text = [CChar](repeating: 0, count: 256)
            guard proc_name(pid, &text, 256) > 0 else { continue }
            let total = usage.ri_user_time &+ usage.ri_system_time, name = String(cString: text)
            now[pid] = total
            var sum = sums[name] ?? (0, 0)
            if let before = times[pid], total >= before, gap > 0 { sum.cpu += Double(total - before) * Self.scale / gap / cores * 100 }
            sum.memory += Int64(usage.ri_phys_footprint)
            sums[name] = sum
        }
        times = now
        let rows = sums.map { Health.Row(name: $0.key, cpu: min(100, Int($0.value.cpu + 0.5)), memory: $0.value.memory) }
        h.busiest = Array(rows.filter { $0.cpu >= 1 }.sorted { ($0.cpu, $0.memory) > ($1.cpu, $1.memory) }.prefix(4))
        h.largest = Array(rows.sorted { $0.memory > $1.memory }.prefix(4))
    }
}

/// The chip's own temperature sensors. macOS has no documented way to read them, so everything is looked up by name and may be missing.
private final class Sensors {
    private typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias Match = @convention(c) (AnyObject, CFDictionary) -> Void
    private typealias Services = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias Property = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?
    private typealias Event = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias Value = @convention(c) (AnyObject, Int32) -> Double
    private var client: AnyObject?, services: [AnyObject] = [], event: Event?, value: Value?, ready = false

    private static func find<T>(_ name: String, _ type: T.Type) -> T? { dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) } }

    private func prepare() {
        ready = true
        guard let create = Self.find("IOHIDEventSystemClientCreate", Create.self), let match = Self.find("IOHIDEventSystemClientSetMatching", Match.self),
              let list = Self.find("IOHIDEventSystemClientCopyServices", Services.self), let property = Self.find("IOHIDServiceClientCopyProperty", Property.self),
              let client = create(kCFAllocatorDefault)?.takeRetainedValue() else { return }
        event = Self.find("IOHIDServiceClientCopyEvent", Event.self); value = Self.find("IOHIDEventGetFloatValue", Value.self)
        match(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        self.client = client
        services = (list(client)?.takeRetainedValue() as? [AnyObject] ?? []).filter {
            guard let name = property($0, "Product" as CFString)?.takeRetainedValue() as? String else { return false }
            return name.contains("tdie") || name.contains("MTR Temp")       // the chip itself, on newer and older Macs
        }
    }

    func hottest() -> Int? {
        if !ready { prepare() }
        guard let event, let value else { return nil }
        return services.compactMap { event($0, 15, 0, 0)?.takeRetainedValue() }.map { value($0, 15 << 16) }.filter { $0 > 0 && $0 < 130 }.max().map { Int($0.rounded()) }
    }
}
