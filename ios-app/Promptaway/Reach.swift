import Foundation
import Network

/// Why the Mac might be out of reach, so the app can say what to do about it.
enum Reach {
    /// Tailscale's own address range. Other VPNs and mobile networks also use 100.64.0.0/10, so that range proves nothing.
    static var tailscaleOn: Bool { hasAddress { _, bytes in bytes.count == 16 && bytes.starts(with: [0xfd, 0x7a, 0x11, 0x5c, 0xa1, 0xe0]) } }

    /// The same, or an address from the shared range on a VPN tunnel, for a tailnet with IPv6 switched off. A mobile network's own isn't on one.
    static var tunnelOn: Bool { tailscaleOn || hasAddress { name, bytes in name.hasPrefix("utun") && bytes.count == 4 && bytes[0] == 100 && (64...127).contains(bytes[1]) } }

    private static func hasAddress(_ fits: (String, [UInt8]) -> Bool) -> Bool {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return false }
        defer { freeifaddrs(list) }
        return sequence(first: list, next: { $0?.pointee.ifa_next }).contains { entry in
            guard let entry, let address = entry.pointee.ifa_addr else { return false }
            let bytes: [UInt8]
            switch Int32(address.pointee.sa_family) {
            case AF_INET: bytes = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) } }
            case AF_INET6: bytes = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) } }
            default: return false
            }
            return fits(String(cString: entry.pointee.ifa_name), bytes)
        }
    }

    /// Whether iOS is keeping this app off the local network. The first call makes iOS ask the person,
    /// and with `patience` it waits for their answer.
    static func blocked(host: String, port: Int, patience: Double = 0) async -> Bool {
        guard PairLink.isLocalNetwork(host), let port = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return false }
        let connection = NWConnection(host: .init(host), port: port, using: .tcp)
        let answers = AsyncStream<Bool> { out in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready, .failed, .cancelled: out.yield(false); out.finish()
                case .waiting:
                    if connection.currentPath?.unsatisfiedReason == .localNetworkDenied { out.yield(true) } else { out.yield(false); out.finish() }
                default: break
                }
            }
        }
        connection.start(queue: .global())
        let limit = Task { try? await Task.sleep(for: .seconds(max(patience, 2))); connection.cancel() }
        defer { limit.cancel(); connection.cancel() }
        var denied = false
        for await answer in answers {
            if limit.isCancelled { break }
            // Cancelling after the wait also reports "not blocked", so remember what came before it.
            if case .cancelled = connection.state { break }
            denied = answer
            if denied, patience == 0 { break }
        }
        return denied
    }
}
