import Foundation
import Network

/// Why the Mac might be out of reach, so the app can say what to do about it.
enum Reach {
    /// Tailscale's own address range. Other VPNs and mobile networks also use 100.64.0.0/10, so that range proves nothing.
    static var tailscaleOn: Bool {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return false }
        defer { freeifaddrs(list) }
        return sequence(first: list, next: { $0?.pointee.ifa_next }).contains { entry in
            guard let address = entry?.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET6) else { return false }
            return address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { six in
                withUnsafeBytes(of: six.pointee.sin6_addr) { $0.starts(with: [0xfd, 0x7a, 0x11, 0x5c, 0xa1, 0xe0]) }
            }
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
