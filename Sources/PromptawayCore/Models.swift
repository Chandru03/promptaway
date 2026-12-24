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

/// A prompt waiting for Claude to finish. `held` says why it isn't sent by itself any more.
public struct QueuedPrompt: Codable, Equatable, Sendable {
    public var id: String
    public var text: String
    public var held: String?
    public var files: [Attached]?
}

/// For a session we can't join: closing it where it's open and carrying on with the same conversation here.
public enum Move: String, Codable, Sendable {
    case ready          // idle, so it can move at once
    case busy           // mid-turn: move when it finishes, or stop it now
    case pending        // asked for, and waiting for the turn to finish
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
    public var move: Move?
    public var queue: [QueuedPrompt] = []
    public var canBackground = false     // a command is running that can move to the background
    public var workingSince: Double?     // only while there's something left to do, including waiting prompts and agents
    public var finishedAt: Double?       // when all of that was over, if we saw it happen
    public var outcome: String?          // how it ended: done, failed or stopped. Empty if we can't tell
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
    public var lid = false               // closing the lid won't stop anything. Not one of the four.
    public init() {}
    public var count: Int { [awake, power, restart, reachable].filter { $0 }.count }
}

public struct Snapshot: Codable, Equatable, Sendable {
    public var macName = ""
    public var editorConnected = false   // VS Code shares the sessions it starts
    public var readiness = Readiness()
    public var files = true              // takes photos, PDFs and text files with a prompt
    public var locked = false            // the Mac's screen is locked
    public var battery: Int?             // percent, nil without a battery
    public var lidClosed = false
    public var away = AwayStatus()
    public var notices: [Notice] = []
    public var sessions: [SessionInfo] = []
    public var approvals: [Approval] = []
    public init() {}

    /// Only what decides whether to notify someone, so a phone in a pocket is woken rarely. Requests are cut, so never show them from this.
    var quiet: Snapshot {
        var result = Snapshot()
        result.macName = macName
        result.away.on = away.on             // the phone keeps listening during a trip
        result.notices = notices
        result.sessions = sessions.filter { !$0.closed }.map {
            SessionInfo(id: $0.id, title: $0.title, project: $0.project, path: "", status: $0.status, promptMode: $0.promptMode, startedFromPhone: $0.startedFromPhone,
                        updatedAt: 0, agents: $0.agents, move: $0.move, queue: $0.queue.map { QueuedPrompt(id: $0.id, text: "", held: $0.held) },
                        workingSince: $0.workingSince, finishedAt: $0.finishedAt, outcome: $0.outcome)
        }.sorted { $0.id < $1.id }
        result.approvals = approvals.map { var one = $0; one.detail = ""; one.summary = ""; one.questions = one.questions.map { _ in [] }; return one }
        return result
    }
}

public struct TranscriptItem: Codable, Equatable, Sendable {
    public var id: String
    public var kind: String     // user, assistant, tool, result, note
    public var text: String
    public var tool: String?
    public var toolId: String?
    public var failed: Bool?
    public var time: String?
    /// A command exactly as it was run, line breaks included. Only for the recap, so it isn't sent.
    var command: String?
    private enum CodingKeys: String, CodingKey { case id, kind, text, tool, toolId, failed, time }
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
