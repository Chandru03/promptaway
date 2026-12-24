import Foundation

/// The link in the Mac's QR code: `http://<address>:<port>/pair#pair=<code>`.
struct PairLink: Equatable {
    var host: String, port: Int, code: String

    static func parse(_ text: String) -> PairLink? {
        var link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if link.hasPrefix("promptaway:") { link = URLComponents(string: link)?.queryItems?.first { $0.name == "link" }?.value ?? "" }
        guard let url = URLComponents(string: link), url.scheme == "http", let host = url.host, isPrivate(host),
              let code = url.fragment?.components(separatedBy: "pair=").dropFirst().first, code.count >= 8 else { return nil }
        return PairLink(host: host, port: url.port ?? 4587, code: code)
    }

    /// Four plain decimal numbers. A leading zero is refused, because some systems read it as octal and would go to another address.
    private static func bytes(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { p in p.allSatisfy { $0.isASCII && $0.isNumber } && (p == "0" || !p.hasPrefix("0")) ? Int(p) : nil }
        return parts.count == 4 && numbers.count == 4 && numbers.allSatisfy { $0 <= 255 } ? numbers : nil
    }

    /// Traffic is plain HTTP, so it may only go to private networks. Tailscale encrypts its own.
    static func isPrivate(_ host: String) -> Bool { bytes(host)?[0] == 127 || isTailscale(host) || isLocalNetwork(host) }

    static func isTailscale(_ host: String) -> Bool {
        host.hasSuffix(".ts.net") || bytes(host).map { $0[0] == 100 && (64...127).contains($0[1]) } == true
    }

    /// iOS asks the person before an app may reach these.
    static func isLocalNetwork(_ host: String) -> Bool {
        bytes(host).map { $0[0] == 10 || ($0[0] == 172 && (16...31).contains($0[1])) || ($0[0] == 192 && $0[1] == 168) } == true
    }
}
