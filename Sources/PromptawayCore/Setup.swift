import Foundation

/// What a session can be set to, and what it's set to now.
/// Read from the session's own Claude process, because each version offers other models.
public struct Setup: Codable, Equatable, Sendable {
    public struct Model: Codable, Equatable, Sendable {
        public var id: String, name: String, detail: String
        public var efforts: [String]        // empty when it has no effort setting
        public var auto: Bool               // can run in auto mode
        public var older: Bool
    }
    public struct Option: Codable, Equatable, Sendable { public var id: String, name: String, detail: String }
    /// A skill or command, used by starting a prompt with `/` and its name.
    public struct Command: Codable, Equatable, Sendable { public var name: String, detail: String, hint: String, aliases: [String] }
    /// What the person picked. Nil leaves that part as it is.
    public struct Picks: Codable, Equatable, Sendable {
        public var model: String?, effort: String?, mode: String?
        var isEmpty: Bool { model == nil && effort == nil && mode == nil }
    }

    public var models: [Model] = []
    public var efforts = Setup.allEfforts
    public var modes = Setup.offered
    public var agents: [Option] = []
    public var commands: [Command] = []
    public var model: String?, effort: String?, mode: String?
    public var note: String?                // why nothing can be changed, in words for the person

    private var resolved: [String: String] = [:]      // model id -> the full name Claude reports
    private enum CodingKeys: String, CodingKey { case models, efforts, modes, agents, commands, model, effort, mode, note }

    static let allEfforts = [("low", "Low"), ("medium", "Medium"), ("high", "High"), ("xhigh", "Extra high"), ("max", "Max")].map { Option(id: $0.0, name: $0.1, detail: "") }
    /// Bypassing permissions is never offered: a phone must not be able to switch the questions off.
    static let offered = [
        Option(id: "default", name: "Manual", detail: "Asks before edits and most commands"),
        Option(id: "acceptEdits", name: "Accept edits", detail: "Edits and deletes project files without asking"),
        Option(id: "plan", name: "Plan", detail: "Explores and presents a plan before editing"),
        Option(id: "auto", name: "Auto", detail: "Runs what it judges lower-risk, blocks the rest, rarely asks"),
    ]
    private static let others = [
        Option(id: "dontAsk", name: "Don't ask", detail: "Denies actions that need approval. Chosen on your Mac."),
        Option(id: "bypassPermissions", name: "Bypass permissions", detail: "Runs even dangerous commands without asking. Chosen on your Mac."),
    ]

    init() {}
    init(note: String) { self.note = note }

    var isKnown: Bool { !models.isEmpty }
    var picks: Picks { Picks(model: models.contains { $0.id == model } ? model : nil, effort: effort, mode: Self.offered.contains { $0.id == mode } ? mode : nil) }

    /// Claude's answer to `initialize`.
    mutating func learn(models list: [[String: Any]], agents found: [[String: Any]]) {
        note = nil
        models = []; resolved = [:]
        for row in list {
            guard let id = row["value"] as? String else { continue }
            // "Default" and the model it stands for are the same choice.
            let full = row["resolvedModel"] as? String ?? id
            guard !resolved.values.contains(full) else { continue }
            resolved[id] = full
            // Some versions put the model's name at the start of the description.
            let title = row["displayName"] as? String ?? id, about = row["description"] as? String ?? "", parts = about.components(separatedBy: " · ")
            let detail = parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : about
            models.append(Model(id: id, name: parts.count > 1 ? parts[0] : title, detail: id == "default" ? (detail.isEmpty ? "Default" : "Default. \(detail)") : detail,
                                efforts: row["supportedEffortLevels"] as? [String] ?? [], auto: row["supportsAutoMode"] as? Bool == true, older: row["overflow"] as? Bool == true))
        }
        let readable = found.compactMap { row -> Option? in
            guard let id = row["name"] as? String else { return nil }
            return Option(id: id, name: Self.readable(id), detail: Self.brief(row["description"] as? String ?? ""))
        }
        agents = readable.filter { !$0.id.contains(":") } + readable.filter { $0.id.contains(":") }     // the person's plugins last
    }

    /// Left out: commands for the Mac's own window, ones the phone has buttons for, and `clear`, which moves on to another conversation.
    private static let notForPhones: Set = ["clear", "model", "effort", "config", "color", "focus", "output-style", "heapdump", "agents", "extra-usage", "workflow-launch-exec", "auto-mode-setup"]

    /// In Claude's order, which puts the person's own skills near the top.
    mutating func learn(commands list: [[String: Any]]) {
        commands = list.compactMap { row in
            guard let name = row["name"] as? String, !name.isEmpty, !name.hasPrefix("_"), !Self.notForPhones.contains(name) else { return nil }
            var about = row["description"] as? String ?? ""
            // Claude marks where a skill comes from: "(plugin) Does this" or "Does this. (user)".
            if about.hasPrefix("("), let end = about.range(of: ") ") { about = String(about[end.upperBound...]) }
            for mark in [" (user)", " (project)", " (claude.ai sync)"] where about.hasSuffix(mark) { about.removeLast(mark.count) }
            return Command(name: name, detail: Self.brief(about), hint: (row["argumentHint"] as? String ?? "").clippedLine(60), aliases: row["aliases"] as? [String] ?? [])
        }
    }

    /// The `applied` part of Claude's answer to `get_settings`.
    mutating func apply(_ applied: [String: Any]) {
        if let full = applied["model"] as? String {
            func plain(_ name: String) -> String { name.components(separatedBy: "[")[0] }        // "[1m]" is only the context size
            model = models.first { resolved[$0.id] == full }?.id ?? models.first { plain(resolved[$0.id] ?? "") == plain(full) }?.id ?? full
        }
        effort = applied["effort"] as? String
    }

    mutating func setMode(_ value: String) {
        mode = value == "manual" ? "default" : value
        modes = Self.offered + Self.others.filter { $0.id == mode }
    }

    /// For a session that isn't running yet: how it will start.
    func with(_ picks: Picks?) -> Setup {
        guard let picks else { return self }
        var result = self
        if let id = picks.model, models.contains(where: { $0.id == id }) { result.model = id }
        if let level = picks.effort { result.effort = level }
        if let mode = picks.mode { result.setMode(mode) }
        if let now = models.first(where: { $0.id == result.model }) {
            if !now.efforts.contains(result.effort ?? "") { result.effort = now.efforts.contains(effort ?? "") ? effort : now.efforts.contains("high") ? "high" : nil }
            if !now.auto, result.mode == "auto" { result.setMode("default") }
        }
        return result
    }

    /// Nil if the picks can be used, otherwise what's wrong.
    func problem(with picks: Picks) -> String? {
        if let id = picks.model, !models.contains(where: { $0.id == id }) { return "This session can't use that model." }
        let now = models.first { $0.id == picks.model ?? model }
        if let level = picks.effort, !(now?.efforts ?? Self.allEfforts.map(\.id)).contains(level) { return "This model doesn't have that effort setting." }
        if let mode = picks.mode {
            guard Self.offered.contains(where: { $0.id == mode }) else { return "That mode can only be chosen on your Mac." }
            if mode == "auto", let now, !now.auto { return "\(now.name) can't run in Auto mode. Choose another model first." }
        }
        return nil
    }

    static func readable(_ id: String) -> String {
        let name = (id.components(separatedBy: ":").last ?? id).replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    /// The first sentence, since agent descriptions are written for Claude and can be very long.
    private static func brief(_ text: String) -> String {
        let line = text.components(separatedBy: .newlines).first ?? "", end = line.range(of: ". ")
        let first = end.map { String(line[..<$0.lowerBound]) + "." } ?? line
        return first.clippedLine(160)
    }
}

/// An agent Claude started inside a session.
public struct AgentRun: Codable, Equatable, Sendable {
    public var id: String, name: String, task: String
    public var doing: String?               // its latest step
    public var steps = 0
    public var state = "working"            // working, done, failed or stopped
    public var startedAt: Double
    var background = false
    private enum CodingKeys: String, CodingKey { case id, name, task, doing, steps, state, startedAt }

    /// Follows Claude's task messages. Returns false for messages that change nothing.
    static func follow(_ row: [String: Any], _ runs: inout [AgentRun], now: Double = Date().timeIntervalSince1970) -> Bool {
        guard let id = row["task_id"] as? String else { return false }
        let known = runs.firstIndex { $0.id == id }
        switch row["subtype"] as? String {
        case "task_started":
            guard known == nil, (row["task_type"] as? String)?.contains("agent") == true else { return false }
            runs.append(AgentRun(id: id, name: Setup.readable(row["subagent_type"] as? String ?? "Agent"), task: row["description"] as? String ?? "", startedAt: now,
                                 background: row["is_backgrounded"] as? Bool == true))
        case "task_progress":
            guard let known, runs[known].state == "working" else { return false }
            runs[known].doing = row["description"] as? String
            runs[known].steps = (row["usage"] as? [String: Any])?["tool_uses"] as? Int ?? runs[known].steps
        case "task_updated":
            guard let known, let patch = row["patch"] as? [String: Any] else { return false }
            if let background = patch["is_backgrounded"] as? Bool { runs[known].background = background }
            guard let status = patch["status"] as? String else { return false }
            return finish(known, status, &runs)
        case "task_notification":
            guard let known else { return false }
            return finish(known, row["status"] as? String ?? "completed", &runs)
        default: return false
        }
        return true
    }

    /// The turn is over. Agents that weren't moved to the background are over too.
    static func settle(_ runs: inout [AgentRun]) -> Bool {
        let before = runs
        for index in runs.indices where runs[index].state == "working" && !runs[index].background { runs[index].state = "stopped" }
        return runs != before
    }

    private static func finish(_ index: Int, _ status: String, _ runs: inout [AgentRun]) -> Bool {
        let state = ["completed": "done", "failed": "failed", "killed": "stopped", "stopped": "stopped"][status]
        guard let state, runs[index].state != state else { return false }
        runs[index].state = state
        // Keep the last few finished ones, so the person can see what happened.
        let finished = runs.filter { $0.state != "working" }
        if finished.count > 6, let oldest = finished.first { runs.removeAll { $0.id == oldest.id } }
        return true
    }
}

private extension String {
    func clippedLine(_ limit: Int) -> String { let line = components(separatedBy: .newlines)[0]; return line.count > limit ? line.prefix(limit) + "…" : line }
}
