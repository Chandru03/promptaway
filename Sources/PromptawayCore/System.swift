import Foundation
import IOKit.ps
import IOKit.pwr_mgt

/// Where this Mac can be reached.
public struct Addresses: Equatable, Sendable {
    public var tailscale: String?
    public var local: String?

    public init(tailscale: String? = nil, local: String? = nil) { self.tailscale = tailscale; self.local = local }

    public static func current() -> Addresses {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return Addresses() }
        defer { freeifaddrs(head) }
        var found: [(name: String, address: String)] = []
        for pointer in sequence(first: head, next: { $0?.pointee.ifa_next }) {
            guard let entry = pointer?.pointee, let address = entry.ifa_addr, entry.ifa_flags & UInt32(IFF_UP) != 0,
                  [UInt8(AF_INET), UInt8(AF_INET6)].contains(address.pointee.sa_family) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            found.append((String(cString: entry.ifa_name), String(cString: host)))
        }
        return pick(from: found)
    }

    /// Other VPNs, such as ExpressVPN, also use 100.64.0.0/10. Only Tailscale also has an address
    /// in its own IPv6 range, so require both on the same interface.
    static func pick(from found: [(name: String, address: String)]) -> Addresses {
        let tailscale = Set(found.filter { $0.address.lowercased().hasPrefix("fd7a:115c:a1e0:") }.map(\.name))
        return Addresses(tailscale: found.first { tailscale.contains($0.name) && IPv4($0.address)?.isTailscale == true }?.address,
                         local: found.first { $0.name.hasPrefix("en") && IPv4($0.address)?.isPrivate == true }?.address)
    }
}

public struct IPv4: Equatable {
    let value: UInt32
    public init?(_ text: String) {
        // Drop an interface suffix such as "%en0".
        let pieces = text.prefix { $0 != "%" }.split(separator: ".", omittingEmptySubsequences: false)
        let parts = pieces.compactMap { UInt8($0) }
        guard pieces.count == 4, parts.count == 4 else { return nil }
        value = parts.reduce(0) { $0 << 8 | UInt32($1) }
    }
    private func inside(_ base: UInt32, _ bits: UInt32) -> Bool { value >> (32 - bits) == base >> (32 - bits) }
    public var isLoopback: Bool { inside(0x7F00_0000, 8) }
    public var isTailscale: Bool { inside(0x6440_0000, 10) }
    public var isPrivate: Bool { inside(0x0A00_0000, 8) || inside(0xAC10_0000, 12) || inside(0xC0A8_0000, 16) }
}

public enum AccessPolicy {
    /// Only this Mac, its private Tailscale network and, if switched on, the local network may connect.
    public static func allows(local: String, remote: String, tailscale: String?, localNetwork: Bool) -> Bool {
        let isTailscale = tailscale.flatMap { IPv4($0) }.map { $0 == IPv4(local) } ?? false
        guard let local = IPv4(local), let remote = IPv4(remote) else { return false }
        if remote.isLoopback { return local.isLoopback }
        if isTailscale { return remote.isTailscale }
        return localNetwork && local.isPrivate && remote.isPrivate
    }

    /// Stops a website from reaching this server through a hostname it controls.
    public static func allows(host: String) -> Bool {
        let name = host.split(separator: ":").first.map(String.init)?.lowercased() ?? ""
        return IPv4(name) != nil || name == "localhost" || name.hasSuffix(".ts.net") || name.hasSuffix(".local")
    }
}

/// Stops idle sleep. The display may still turn off. Closing the lid still sleeps the Mac, unless it has power and an external display.
final class AwakeKeeper {
    private var assertion: IOPMAssertionID = 0
    private(set) var isHeld = false

    func set(_ on: Bool) {
        guard on != isHeld else { return }
        if on {
            isHeld = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 "Promptaway is available to your phone" as CFString, &assertion) == kIOReturnSuccess
        } else {
            IOPMAssertionRelease(assertion)
            isHeld = false
        }
    }
}

enum Power {
    static var isPluggedIn: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return true }
        return (type as String) == kIOPMACPowerKey
    }
}
