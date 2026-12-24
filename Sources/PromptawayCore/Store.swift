import CryptoKit
import Foundation

public struct ManagedSession: Codable, Equatable {
    public var id: String, cwd: String, title: String
    public var createdAt: Double, updatedAt: Double
    public var reopened: Bool?      // started on the Mac and continued by us after it was closed
}

/// Small state file, readable only by this user. Phone tokens are stored as hashes.
public final class Store {
    struct State: Codable {
        var devices: [Device] = []
        var sessions: [ManagedSession] = []
        var receipts: [String: String] = [:]     // prompt id -> session id, so retries never send twice
        var receiptOrder: [String] = []
        var available = true
        var allowLocalNetwork = false
        var away: AwayMode.Saved?                // a trip that has begun and not ended
        var joinsHotspot: Bool?                  // away mode also joins the iPhone's hotspot, unless this is false
        var picks: [String: Setup.Picks]?        // session id -> model, effort and mode, so it opens again the way it was
        var queues: [String: [QueuedPrompt]]?    // by session
        var moving: [String]?                    // sessions to take over when their turn ends
        var running: [String: String]?           // our own Claude processes and their sessions, in case we restart
    }

    var state = State()
    let folder: URL
    private let file: URL

    public static var defaultFolder: URL {
        if let path = ProcessInfo.processInfo.environment["PROMPTAWAY_HOME"] { return URL(fileURLWithPath: path) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Promptaway")
    }

    public init(folder: URL = Store.defaultFolder) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        self.folder = folder
        file = folder.appendingPathComponent("state.json")
        guard let data = try? Data(contentsOf: file) else { return }
        if let saved = try? JSONDecoder().decode(State.self, from: data) { state = saved }
        else { try? FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("state-unreadable-\(Int(Date().timeIntervalSince1970)).json")) }
    }

    func save() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        do {
            try data.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch { log("could not save state: \(error.localizedDescription)") }
    }

    func remember(receipt: String, session: String) {
        state.receipts[receipt] = session
        state.receiptOrder.append(receipt)
        while state.receiptOrder.count > 200 { state.receipts[state.receiptOrder.removeFirst()] = nil }
    }

    static func hash(_ token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func randomToken() -> String {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<32).map { _ in UInt8.random(in: 0...255, using: &generator) })
            .base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
