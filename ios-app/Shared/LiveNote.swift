import Foundation
import Security
#if os(iOS) && !targetEnvironment(macCatalyst)
import ActivityKit
#endif

/// What the Live Activity and the widgets show. The app works it out in Live.swift, so the part that draws it knows nothing about sessions.
struct LiveNote: Codable, Hashable {
    /// One session in the list that a long press on the Dynamic Island opens. It names sessions, so it shows only there, on an unlocked phone.
    struct Row: Codable, Hashable {
        enum State: String, Codable { case asks, works, done, failed, stopped }
        var id: String, title: String, project: String, state: State, since: Double?
        var link: URL? { LiveNote.link(id) }
    }
    var rows: [Row]
    /// Sessions the list has no room for.
    var more = 0
    /// For the Lock Screen and the widgets. It only counts.
    var hidden: String
    /// A few words for the small island, when words say more than the crabs.
    var chip: String?, since: Double?
    /// What the crabs do, one of `Film.Scene`.
    var scene: String
    var waits: Bool, works: Bool
    /// What a tap opens: a session, or the list.
    var session: String?

    var link: URL? { Self.link(session) }
    private static func link(_ session: String?) -> URL? { URL(string: "promptaway://open" + (session?.addingPercentEncoding(withAllowedCharacters: .alphanumerics).map { "?session=" + $0 } ?? "")) }
    /// The session in such a link. Nil if it's another kind of link, and an empty text for the list.
    static func session(in link: URL) -> String? {
        guard link.scheme == "promptaway", link.host() == "open" else { return nil }
        return URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "session" }?.value ?? ""
    }
}

/// What the app leaves for the widgets, in the one place both can read. Counts only: no names, no addresses, no keys.
struct Board: Codable, Equatable {
    var hidden = "Nothing running", since: Double?, scene = "rest", active = false, at = Date().timeIntervalSince1970
    /// Without news for this long, nobody knows whether Claude still works.
    static let fresh = 10 * 60.0
    var ends: Date { Date(timeIntervalSince1970: at + Self.fresh) }

    /// A keychain entry of its own, because the widgets can read nothing else of the app without registering a shared folder with Apple.
    private static var place: [CFString: Any]? {
        (Bundle.main.object(forInfoDictionaryKey: "PromptawayGroup") as? String).map { [kSecClass: kSecClassGenericPassword, kSecAttrService: "board", kSecAttrAccount: "board", kSecAttrAccessGroup: $0] }
    }
    static func read() -> Board {
        var found: CFTypeRef?
        guard let place, SecItemCopyMatching(place.merging([kSecReturnData: true]) { a, _ in a } as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return Board() }
        return (try? JSONDecoder().decode(Board.self, from: data)) ?? Board()
    }
    func write() {
        guard let place = Self.place, let data = try? JSONEncoder().encode(self) else { return }
        let new = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly] as [CFString: Any]
        var result = SecItemUpdate(place as CFDictionary, new as CFDictionary)
        if result == errSecItemNotFound { result = SecItemAdd(place.merging(new) { a, _ in a } as CFDictionary, nil) }
        if result != errSecSuccess { NSLog("Board: not kept (%d)", result) }
    }
    /// The same thing to look at, whenever it was written.
    func looksLike(_ other: Board) -> Bool { hidden == other.hidden && since == other.since && scene == other.scene && active == other.active }
}

#if os(iOS) && !targetEnvironment(macCatalyst)
struct LiveAttributes: ActivityAttributes { typealias ContentState = LiveNote }
#endif
