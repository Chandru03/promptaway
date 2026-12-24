import Foundation

enum Status: String { case needsYou, waitingAtMac, working, idle }
enum PromptMode: String { case direct, copy, blocked }

/// A prompt waiting on the Mac for Claude to finish. `held` says why it isn't sent by itself any more.
struct Trouble: Error { let text: String }

struct Queued: Identifiable, Equatable { var id: String, text: String, held: String?; var files: [String] = [] }
/// For a session this phone can't prompt yet: it can move here at once, after its turn, or is about to.
enum Move: String { case ready, busy, pending }

struct Session: Identifiable, Equatable {
    var id: String, title: String, project: String, path: String
    var status: Status, mode: PromptMode
    var fromPhone: Bool, updatedAt: Double, error: String?
    /// Not running on the Mac. A prompt opens the same conversation again.
    var closed = false
    /// The Mac's explanation of why this very session can't be prompted.
    var note: String?
    /// Agents working in it right now.
    var agents = 0
    var move: Move?
    var queue: [Queued] = []
    /// A command is running that can move to the background.
    var canBackground = false
    /// Set while a turn, an agent or a waiting prompt is left. Between two turns the status can be idle for a moment.
    var workingSince: Double?
    /// The Mac's time of the last ending, and how it went: done, failed or stopped.
    var finishedAt: Double?, outcome: String?
    var isRunning: Bool { workingSince != nil || status == .working }
}
/// What was done since the person's last prompt. The Mac says only what the conversation proves.
struct Recap: Equatable {
    struct Tests: Equatable { var command: String, result: String, editsAfter: Bool }
    var seconds: Double, outcome: String?, files: [String] = [], agents = 0, tests: Tests? = nil, question: String? = nil

    var title: String { (outcome == "failed" ? "Stopped with an error after " : "Done in ") + Self.duration(seconds) }
    var changed: String? { files.isEmpty ? nil : files.count == 1 ? "1 file changed" : "\(files.count) files changed" }
    var tested: String? { tests.map { $0.result == "passed" ? "tests passed" : $0.result == "failed" ? "tests failed" : "tests ran, result unclear" } }
    /// Only counts, never names or commands, so it can be in a notification.
    var line: String {
        let facts = [changed, tested.map { $0 + (tests?.editsAfter == true ? " before its last edits" : "") }, question == nil ? nil : "it has a question for you"].compactMap { $0 }.joined(separator: ", ")
        return title + (facts.isEmpty ? "" : ". " + facts.prefix(1).uppercased() + facts.dropFirst())
    }
    static func duration(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        return seconds < 60 ? "\(max(1, Int(seconds.rounded()))) s" : minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }
}
struct Choice: Equatable { var label: String, description: String? }
struct Question: Equatable { var text: String, choices: [Choice], many: Bool }
struct Approval: Identifiable, Equatable {
    var id: String, sessionId: String, sessionTitle: String, project: String, tool: String, detail: String
    var questions: [Question]?
}
struct Readiness: Equatable {
    var awake = false, power = false, restart = false, reachable = false
    var panes: [Bool] { [awake, power, restart, reachable] }
}
/// A trip with the Mac. The Mac writes the words, so every app says the same.
struct Away: Equatable {
    enum State: String { case doing, done, failed, setup }
    struct Step: Identifiable, Equatable { var id: String, state: State, title: String, text: String }
    var on = false, ready = false, steps: [Step] = []
}
/// Something the Mac wants to say that isn't a question from Claude: ready to be closed, or too hot.
struct MacNotice: Identifiable, Equatable { var id: String, kind: String, title: String, text: String, at: Double }
struct Health: Equatable {
    struct Row: Equatable { var name: String, cpu: Int, memory: Double }
    var cpu = 0, memory = 0, memoryUsed = 0.0, memoryTotal = 0.0, pressure = 1, temperature: Int?, heat = 0
    var peakCpu = 0, peakMemory = 0, peakTemperature: Int?, busiest: [Row] = [], largest: [Row] = []
}
struct MacState: Equatable {
    var macName = "Your Mac", readiness = Readiness(), sessions: [Session] = [], approvals: [Approval] = []
    /// The Mac's screen is locked.
    var locked = false
    /// The Mac accepts photos, PDFs and text files. An older app there doesn't.
    var takesFiles = false
    /// Percent, or nil when the Mac has no battery or an older app.
    var battery: Int?
    var lidClosed = false
    /// Nil when the Mac's app is older.
    var away: Away?
    var notices: [MacNotice] = []

    /// Worth staying connected for while the app is out of sight.
    var needsWatching: Bool { isBusy || away?.on == true }

    /// One line about the Mac while it's connected.
    var condition: String {
        if !readiness.power {
            let charge = battery.map { "\($0)%" }
            if lidClosed, let battery, let charge, battery <= 20 { return "Lid closed. Battery \(charge), sleeps soon" }
            if lidClosed { return charge.map { "Lid closed. Battery \($0)" } ?? "Lid closed, on battery" }
            let text = charge.map { "On battery, \($0)" } ?? "Running on battery"
            return readiness.awake ? text : "\(text). May go to sleep"
        }
        if !readiness.awake { return "May go to sleep" }
        return lidClosed ? "Lid closed, still awake" : "Awake and connected"
    }

    /// An agent is working, waiting for this phone, or about to start on a prompt that waits.
    var isBusy: Bool {
        !approvals.isEmpty || sessions.contains { s in
            s.mode == .direct && (s.isRunning || s.status == .needsYou || s.move == .pending || s.queue.contains { $0.held == nil })
        }
    }
}

/// What the notification says. It never holds the question or command itself, because iOS may show it on a locked screen.
struct Alert: Equatable {
    var title: String, text: String, hidden: String, session: String?

    static func of(_ approvals: [Approval]) -> Alert? {
        guard let one = approvals.first else { return nil }
        if approvals.count == 1 {
            let what = one.questions != nil ? "is waiting for your answer" : one.tool == "ExitPlanMode" ? "has a plan ready for you" : "needs your permission to go on"
            return Alert(title: one.sessionTitle, text: "This agent \(what)", hidden: "An agent \(what)", session: one.sessionId)
        }
        let title = "\(approvals.count) \(approvals.allSatisfy { $0.questions != nil } ? "questions" : "requests") are waiting"
        let sessions = approvals.map(\.sessionId).unique { $0 }
        return Alert(title: title, text: approvals.map(\.sessionTitle).unique { $0 }.joined(separator: ", "), hidden: title, session: sessions.count == 1 ? sessions[0] : nil)
    }
}

extension Array {
    /// The first of each. A list must never show the same id twice.
    func unique<Key: Hashable>(_ key: (Element) -> Key) -> [Element] { var seen = Set<Key>(); return filter { seen.insert(key($0)).inserted } }
}

struct Item: Equatable { var id: String, kind: String, text: String, tool: String? = nil, toolId: String? = nil, failed = false, time: String? = nil }

/// What a session can be set to, and what it's set to now. The Mac sends the wording too.
struct Setup: Equatable {
    struct Model: Equatable, Identifiable { var id: String, name: String, detail: String, efforts: [String], auto: Bool, older: Bool }
    struct Option: Equatable, Identifiable { var id: String, name: String, detail: String }
    /// A skill or command, used by starting a prompt with `/` and its name.
    struct Command: Equatable, Identifiable { var name: String, detail: String, hint: String, aliases: [String]; var id: String { name } }
    var models: [Model] = [], efforts: [Option] = [], modes: [Option] = [], agents: [Option] = []
    var model: String?, effort: String?, mode: String?
    /// Why nothing can be changed.
    var note: String?
    var commands: [Command] = []

    /// Skills that fit the word being typed, such as "/ra", best first. Nothing once the name is finished.
    func matches(_ text: String) -> [Command] {
        guard let word = Self.slash(text) else { return [] }
        let wanted = word.dropFirst().lowercased()
        if wanted.isEmpty { return commands }
        func rank(_ command: Command) -> Int? {
            let names = ([command.name] + command.aliases).map { $0.lowercased() }
            if names.contains(where: { $0.hasPrefix(wanted) }) { return 0 }
            // The start of a word inside the name, as in "pr" for "raise-pr".
            if names.contains(where: { $0.split(whereSeparator: { "-:_".contains($0) }).contains { $0.hasPrefix(wanted) } }) { return 1 }
            return names.contains { $0.contains(wanted) } ? 2 : nil
        }
        return commands.enumerated().compactMap { index, command in rank(command).map { ($0, index, command) } }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }

    var current: Model? { models.first { $0.id == model } }
    /// Only what the chosen model can do.
    var usableEfforts: [Option] { efforts.filter { current?.efforts.contains($0.id) ?? false } }
    var usableModes: [Option] { modes.filter { $0.id != "auto" || current?.auto != false } }
    var modelName: String { current?.name ?? model ?? "Model" }
    var effortName: String? { effort.flatMap { id in efforts.first { $0.id == id }?.name } }
    var modeName: String { modes.first { $0.id == mode }?.name ?? "Mode" }

    /// How it will look once the Mac agrees.
    func with(_ picks: Picks) -> Setup {
        var next = self
        if let model = picks.model { next.model = model }
        if let effort = picks.effort { next.effort = effort }
        if let mode = picks.mode { next.mode = mode }
        let levels = next.usableEfforts.map(\.id)
        if !levels.contains(next.effort ?? "") { next.effort = levels.contains("high") ? "high" : levels.last }
        if !next.usableModes.contains(where: { $0.id == next.mode }) { next.mode = "default" }
        return next
    }
}
extension Setup {
    /// The last word, if it's a skill's name being typed.
    static func slash(_ text: String) -> Substring? {
        let word = text[(text.lastIndex(where: \.isWhitespace).map(text.index(after:)) ?? text.startIndex)...]
        return word.first == "/" ? word : nil
    }
    /// Puts something else in place of that word.
    static func replace(slashIn text: String, with new: String) -> String { text.dropLast(slash(text)?.count ?? 0) + new }
    /// `/usage` and its other names open a window instead of being sent.
    static func isUsage(_ text: String) -> Bool { ["/usage", "/cost", "/stats"].contains(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }
}

/// How much of the person's plan is used. The Mac writes the names.
struct Usage: Equatable {
    struct Fact: Equatable { var name: String, value: String }
    struct Limit: Equatable { var name: String, percent: Double, resetsAt: Double?, high: Bool }
    struct Share: Equatable { var name: String, detail: String, percent: Double }
    struct Part: Equatable { var name: String, items: [Share] }
    struct Period: Equatable { var tips: [Share], groups: [Part] }
    var account: [Fact] = [], limits: [Limit] = [], note: String?, day: Period?, week: Period?
}
/// What the person chose. Nothing means leave it as it is.
struct Picks: Codable, Equatable {
    var model: String?, effort: String?, mode: String?
    var body: [String: Any] { ["model": model, "effort": effort, "mode": mode].compactMapValues { $0 } }
    func adding(_ more: Picks) -> Picks { Picks(model: more.model ?? model, effort: more.effort ?? effort, mode: more.mode ?? mode) }
}
/// An agent Claude started inside a session.
struct Agent: Equatable, Identifiable {
    enum State: String { case working, done, failed, stopped }
    var id: String, name: String, task: String, doing: String?, steps: Int, state: State, startedAt: Double
}

enum Event: Equatable {
    case setup(session: String, Setup), agents(session: String, [Agent])
    case state(MacState), items(session: String, [Item]), draft(session: String, reset: Bool, text: String), ping
}

/// Reads the Mac's JSON. The format is described in docs/API.md. Missing fields never break the rest.
enum Wire {
    typealias Object = [String: Any]

    static func object(_ data: Data) -> Object { (try? JSONSerialization.jsonObject(with: data)) as? Object ?? [:] }
    private static func text(_ value: Any?) -> String { value as? String ?? "" }
    private static func flag(_ value: Any?) -> Bool { value as? Bool ?? false }
    private static func list(_ value: Any?) -> [Object] { value as? [Object] ?? [] }

    static func health(_ json: Object) -> Health {
        func rows(_ value: Any?) -> [Health.Row] { list(value).map { Health.Row(name: text($0["name"]), cpu: $0["cpu"] as? Int ?? 0, memory: $0["memory"] as? Double ?? 0) } }
        func number(_ key: String) -> Int { json[key] as? Int ?? 0 }
        return Health(cpu: number("cpu"), memory: number("memory"), memoryUsed: json["memoryUsed"] as? Double ?? 0, memoryTotal: json["memoryTotal"] as? Double ?? 0,
                      pressure: number("pressure"), temperature: json["temperature"] as? Int, heat: number("heat"),
                      peakCpu: number("peakCpu"), peakMemory: number("peakMemory"), peakTemperature: json["peakTemperature"] as? Int, busiest: rows(json["busiest"]), largest: rows(json["largest"]))
    }

    static func state(_ json: Object) -> MacState {
        let ready = json["readiness"] as? Object ?? [:]
        return MacState(
            macName: json["macName"] as? String ?? "Your Mac",
            readiness: Readiness(awake: flag(ready["awake"]), power: flag(ready["power"]), restart: flag(ready["restart"]), reachable: flag(ready["reachable"])),
            sessions: list(json["sessions"]).compactMap { s in
                guard let id = s["id"] as? String else { return nil }
                // An unknown mode from a newer Mac app must never allow a prompt we don't understand.
                return Session(id: id, title: text(s["title"]), project: text(s["project"]), path: text(s["path"]),
                               status: Status(rawValue: text(s["status"])) ?? .idle, mode: PromptMode(rawValue: text(s["promptMode"])) ?? .blocked,
                               fromPhone: flag(s["startedFromPhone"]), updatedAt: s["updatedAt"] as? Double ?? 0, error: s["error"] as? String,
                               closed: flag(s["closed"]), note: s["note"] as? String, agents: s["agents"] as? Int ?? 0,
                               move: Move(rawValue: text(s["move"])), queue: list(s["queue"]).compactMap { q in
                                   (q["id"] as? String).map { Queued(id: $0, text: text(q["text"]), held: q["held"] as? String, files: list(q["files"]).map { text($0["name"]) }) }
                               }.unique(\.id), canBackground: flag(s["canBackground"]),
                               workingSince: s["workingSince"] as? Double, finishedAt: s["finishedAt"] as? Double, outcome: s["outcome"] as? String)
            }.unique(\.id),
            approvals: list(json["approvals"]).compactMap { a in
                guard let id = a["id"] as? String, let session = a["sessionId"] as? String else { return nil }
                return Approval(id: id, sessionId: session, sessionTitle: text(a["sessionTitle"]), project: text(a["project"]), tool: text(a["tool"]), detail: text(a["detail"]),
                                questions: (a["questions"] as? [Object])?.map { q in
                                    Question(text: text(q["question"]), choices: list(q["options"]).map { Choice(label: text($0["label"]), description: $0["description"] as? String) },
                                             many: flag(q["multiSelect"]))
                                })
            }.unique(\.id),
            locked: flag(json["locked"]), takesFiles: flag(json["files"]), battery: json["battery"] as? Int, lidClosed: flag(json["lidClosed"]),
            away: (json["away"] as? Object).map { a in
                Away(on: flag(a["on"]), ready: flag(a["ready"]), steps: list(a["steps"]).compactMap { s in
                    (s["id"] as? String).map { Away.Step(id: $0, state: Away.State(rawValue: text(s["state"])) ?? .failed, title: text(s["title"]), text: text(s["text"])) }
                }.unique(\.id))
            },
            notices: list(json["notices"]).compactMap { n in
                (n["id"] as? String).map { MacNotice(id: $0, kind: text(n["kind"]), title: text(n["title"]), text: text(n["text"]), at: n["at"] as? Double ?? 0) }
            }.unique(\.id))
    }

    static func recap(_ json: Object) -> Recap {
        Recap(seconds: json["seconds"] as? Double ?? 0, outcome: json["outcome"] as? String, files: json["files"] as? [String] ?? [], agents: json["agents"] as? Int ?? 0,
              tests: (json["tests"] as? Object).map { Recap.Tests(command: text($0["command"]), result: text($0["result"]), editsAfter: flag($0["editsAfter"])) }, question: json["question"] as? String)
    }

    static func setup(_ json: Object) -> Setup {
        func options(_ value: Any?) -> [Setup.Option] { list(value).compactMap { o in (o["id"] as? String).map { Setup.Option(id: $0, name: o["name"] as? String ?? $0, detail: text(o["detail"])) } } }
        return Setup(models: list(json["models"]).compactMap { m in
            (m["id"] as? String).map { Setup.Model(id: $0, name: m["name"] as? String ?? $0, detail: text(m["detail"]), efforts: m["efforts"] as? [String] ?? [], auto: flag(m["auto"]), older: flag(m["older"])) }
        }, efforts: options(json["efforts"]), modes: options(json["modes"]), agents: options(json["agents"]),
                     model: json["model"] as? String, effort: json["effort"] as? String, mode: json["mode"] as? String, note: json["note"] as? String,
                     commands: list(json["commands"]).compactMap { c in
                         (c["name"] as? String).map { Setup.Command(name: $0, detail: text(c["detail"]), hint: text(c["hint"]), aliases: c["aliases"] as? [String] ?? []) }
                     }.unique(\.id))
    }

    static func usage(_ json: Object) -> Usage {
        func number(_ value: Any?) -> Double { (value as? NSNumber)?.doubleValue ?? 0 }
        func shares(_ value: Any?) -> [Usage.Share] { list(value).map { Usage.Share(name: text($0["name"]), detail: text($0["detail"]), percent: number($0["percent"])) } }
        func period(_ value: Any?) -> Usage.Period? {
            (value as? Object).map { p in Usage.Period(tips: shares(p["tips"]), groups: list(p["groups"]).map { Usage.Part(name: text($0["name"]), items: shares($0["items"])) }) }
        }
        return Usage(account: list(json["account"]).map { Usage.Fact(name: text($0["name"]), value: text($0["value"])) },
                     limits: list(json["limits"]).map { Usage.Limit(name: text($0["name"]), percent: number($0["percent"]), resetsAt: $0["resetsAt"] as? Double, high: ["high", "full"].contains(text($0["level"]))) },
                     note: json["note"] as? String, day: period(json["day"]), week: period(json["week"]))
    }

    static func agents(_ value: Any?) -> [Agent] {
        list(value).compactMap { a in
            (a["id"] as? String).map { Agent(id: $0, name: a["name"] as? String ?? "Agent", task: text(a["task"]), doing: a["doing"] as? String, steps: a["steps"] as? Int ?? 0,
                                             state: Agent.State(rawValue: text(a["state"])) ?? .done, startedAt: a["startedAt"] as? Double ?? 0) }
        }.unique(\.id)
    }

    static func items(_ value: Any?) -> [Item] {
        list(value).compactMap { i in
            (i["id"] as? String).map { Item(id: $0, kind: text(i["kind"]), text: text(i["text"]), tool: i["tool"] as? String, toolId: i["toolId"] as? String, failed: flag(i["failed"]), time: i["time"] as? String) }
        }.unique(\.id)
    }

    static func event(_ data: Data) -> Event? {
        let json = object(data)
        switch text(json["type"]) {
        case "state": return (json["state"] as? Object).map { .state(state($0)) }
        case "items": return .items(session: text(json["session"]), items(json["items"]))
        case "draft": return .draft(session: text(json["session"]), reset: flag(json["reset"]), text: text(json["text"]))
        case "setup": return (json["setup"] as? Object).map { .setup(session: text(json["session"]), setup($0)) }
        case "agents": return .agents(session: text(json["session"]), agents(json["agents"]))
        case "ping": return .ping
        default: return nil
        }
    }
}
