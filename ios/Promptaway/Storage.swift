import Foundation
import Security

struct Pairing: Equatable { var host: String, port: Int, token: String }

/// A prompt waits here until the Mac confirms it. Its id stops a retry from running twice.
struct Unsent: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var session: String?
    var folder: String?
    var text: String
    var failed: String?
    var picks: Picks?
    var files: [Attachment]?
}

/// The address and unsent prompts are in a file that stays out of backups. The token is in the Keychain.
final class Storage {
    private struct Saved: Codable {
        var host: String?
        var port: Int?
        var unsent: [Unsent] = []
        var listHidden: Bool?
        var macSound: Bool?
        var told: [String]?
        var tell: [String: Double]?
        var unread: Set<String>?
    }
    private let file: URL
    let shelf: Shelf
    private var saved: Saved { didSet { write() } }

    init() {
        var folder = URL.applicationSupportDirectory.appending(path: "Private")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        file = folder.appending(path: "state.json")
        shelf = Shelf(folder: folder.appending(path: "Files"))
        saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        shelf.tidy(keeping: Set(saved.unsent.flatMap { $0.files ?? [] }.map(\.id)))
    }

    private func write() { try? JSONEncoder().encode(saved).write(to: file, options: [.atomic, .completeFileProtection]) }

    var pairing: Pairing? {
        get {
            guard let host = saved.host, let port = saved.port, let token = Self.token() else { return nil }
            return Pairing(host: host, port: port, token: token)
        }
        set {
            Self.keep(token: newValue?.token)
            saved = newValue.map { Saved(host: $0.host, port: $0.port, unsent: saved.unsent, listHidden: saved.listHidden, macSound: saved.macSound, told: saved.told, tell: saved.tell, unread: saved.unread) } ?? Saved()
        }
    }
    var listHidden: Bool { get { saved.listHidden ?? false } set { saved.listHidden = newValue } }
    /// Play the Mac's sound while its screen is open.
    var macSound: Bool { get { saved.macSound ?? true } set { saved.macSound = newValue } }
    /// The Mac's notices this phone has shown, so none comes twice.
    var told: [String] { get { saved.told ?? [] } set { saved.told = newValue.suffix(30) } }
    /// Sessions with their bell on, and the last ending of each that this phone knows of.
    var tell: [String: Double] {
        get { saved.tell ?? [:] }
        set { saved.tell = newValue.count > 100 ? Dictionary(uniqueKeysWithValues: newValue.sorted { $0.value > $1.value }.prefix(100).map { ($0.key, $0.value) }) : newValue }
    }
    /// Those that finished and weren't opened since.
    var unread: Set<String> { get { saved.unread ?? [] } set { if newValue != unread { saved.unread = newValue } } }
    var unsent: [Unsent] { get { saved.unsent } set { saved.unsent = newValue } }

    // The pairing token can run prompts on the Mac, so it never leaves this phone, not even in a backup.
    private static let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "Promptaway pairing", kSecAttrAccount: "mac"]

    private static func token() -> String? {
        var found: CFTypeRef?
        guard SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found) == errSecSuccess else { return nil }
        return (found as? Data).map { String(decoding: $0, as: UTF8.self) }
    }
    private static func keep(token: String?) {
        SecItemDelete(item as CFDictionary)
        guard let token else { return }
        SecItemAdd(item.merging([kSecValueData: Data(token.utf8), kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 } as CFDictionary, nil)
    }
}
