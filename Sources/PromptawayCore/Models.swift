import Foundation

public enum SessionStatus: String, Codable, Sendable {
    case needsYou       // waiting for an answer we can give from the phone
    case working
    case waitingAtMac   // waiting for an answer only the Mac can give
    case idle
}

public enum PromptMode: String, Codable, Sendable {
    case direct         // the prompt goes into this very session
    case copy           // open elsewhere and not connected, so it can only continue in a copy
    case blocked        // open elsewhere and mid-turn
}

public struct SessionInfo: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var project: String
    public var path: String
    public var status: SessionStatus
    public var promptMode: PromptMode
    public var startedFromPhone: Bool
    public var updatedAt: Double
    public var error: String?
    public var closed = false            // not running, but a prompt opens the same conversation again
    public var note: String?             // why this very session can't be prompted, in words for the person
    public var needsReload = false       // reloading its VS Code window would connect it
    public var agents = 0                // agents working in it right now
}

public struct Question: Codable, Equatable, Sendable {
    public struct Option: Codable, Equatable, Sendable {
        public var label: String
        public var description: String?
    }
    public var question: String
    public var options: [Option]
    public var multiSelect: Bool
}

public struct Approval: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var sessionId: String
    public var sessionTitle: String
    public var project: String
    public var tool: String
    public var summary: String
    public var detail: String
    public var questions: [Question]?
    public var createdAt: Double
}

/// The four things that must be true before you can walk away from the Mac.
public struct Readiness: Codable, Equatable, Sendable {
    public var awake = false
    public var power = false
    public var restart = false
    public var reachable = false
    public init() {}
    public var count: Int { [awake, power, restart, reachable].filter { $0 }.count }
}

public struct Snapshot: Codable, Equatable, Sendable {
    public var macName = ""
    public var editorConnected = false   // VS Code shares the sessions it starts
    public var readiness = Readiness()
    public var sessions: [SessionInfo] = []
    public var approvals: [Approval] = []
    public init() {}
}

public struct TranscriptItem: Codable, Equatable, Sendable {
    public var id: String
    public var kind: String     // user, assistant, tool, result, note
    public var text: String
    public var tool: String?
    public var toolId: String?
    public var failed: Bool?
    public var time: String?
}

public struct Device: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var tokenHash: String
    public var pairedAt: Double
    public var lastSeen: Double
}

public struct HubError: Error, Equatable {
    public var status: Int
    public var message: String
    public init(_ status: Int, _ message: String) { self.status = status; self.message = message }
}

extension String {
    /// Cuts long text and says how much was cut, so nobody approves text they can't see.
    func clipped(_ limit: Int) -> String {
        count <= limit ? self : prefix(limit) + "\n… \(count - limit) more characters not shown"
    }
    var oneLine: String {
        split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }
}

func log(_ message: String) {
    NSLog("Promptaway: %@", message)
}
