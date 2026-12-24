import Foundation

/// The agents being watched, at a glance: on the Lock Screen and in the Dynamic Island. Names sessions, never what they ask or run.
struct Live: Equatable {
    enum Part: Int, Comparable {
        case needsYou, working, failed, stopped, done
        static func < (a: Part, b: Part) -> Bool { a.rawValue < b.rawValue }
        var label: String { ["Needs you", "Working", "Stopped with an error", "Stopped", "Done"][rawValue] }
        var state: LiveNote.Row.State { [.asks, .works, .failed, .stopped, .done][rawValue] }
    }
    /// `hidden` only counts, for the Lock Screen. `rows` name the sessions, those that wait first.
    var hidden: String, chip: String?, since: Double?, session: String?, rows: [LiveNote.Row], parts: [Part], helpers = 0
    /// More don't fit into the opened island.
    static let room = 3

    /// Nothing is left to do, so it stays true without a connection.
    var isOver: Bool { !parts.contains { $0 == .needsYou || $0 == .working } }
    var note: LiveNote {
        // An update may hold 4 KB, and nobody reads long names at a glance.
        let shown = rows.prefix(Self.room).map { LiveNote.Row(id: $0.id, title: String($0.title.prefix(80)), project: String($0.project.prefix(40)), state: $0.state, since: $0.since) }
        return LiveNote(rows: shown, more: rows.count - shown.count, hidden: hidden, chip: chip, since: since,
                        scene: Crabs.scene(parts, helpers: helpers).rawValue, waits: parts.contains(.needsYou), works: !parts.contains(.needsYou) && parts.contains(.working), session: session)
    }

    /// For the widgets. Without anyone at work or waiting, the crab sleeps.
    static func board(_ sessions: [Session]) -> Board {
        guard let note = of(sessions.filter { $0.mode == .direct && ($0.isRunning || $0.status == .needsYou) })?.note else { return Board() }
        return Board(hidden: note.hidden, since: note.since, scene: note.scene, active: true)
    }

    private static func part(_ s: Session) -> Part {
        s.status == .needsYou ? .needsYou : s.isRunning ? .working : s.outcome == "failed" ? .failed : s.outcome == "stopped" ? .stopped : .done
    }

    static func of(_ sessions: [Session]) -> Live? {
        let groups = Dictionary(grouping: sessions, by: part), order = groups.keys.sorted()
        guard let first = order.first else { return nil }
        let parts = order.flatMap { part in groups[part]!.map { _ in part } }
        let rows = order.flatMap { part in groups[part]!.map { LiveNote.Row(id: $0.id, title: $0.title, project: $0.project, state: part.state, since: $0.isRunning ? $0.workingSince : nil) } }
        let since = sessions.filter(\.isRunning).compactMap(\.workingSince).min()
        if sessions.count == 1 {
            return Live(hidden: "An agent " + (first == .needsYou ? "needs you" : first == .working ? "is working" : first == .failed ? "stopped with an error" : "is done"),
                        chip: first == .working && since != nil ? nil : first == .failed ? "Error" : first.label, since: since, session: sessions[0].id, rows: rows, parts: parts, helpers: first == .working ? sessions[0].agents : 0)
        }
        func count(_ part: Part) -> Int { groups[part]?.count ?? 0 }
        let waiting = count(.needsYou), working = count(.working), failed = count(.failed), all = sessions.count
        let title = waiting > 0 && working > 0 ? "\(waiting) \(waiting == 1 ? "needs" : "need") you, \(working) working"
            : waiting > 0 ? "\(waiting) \(waiting == 1 ? "agent needs" : "agents need") you"
            : working > 0 && failed > 0 ? "\(working) working, \(failed) with an error"
            : working > 0 && working < all ? "\(working) working, \(all - working) finished"
            : working > 0 ? "\(working) agents working"
            : failed == all ? "\(failed) agents stopped with an error"
            : failed > 0 ? "\(failed) with an error, \(all - failed) finished"
            : all == 2 ? "Both agents have finished" : "All \(all) agents have finished"
        let chip = waiting > 1 ? "\(waiting) need you" : waiting > 0 ? "Needs you" : working > 0 ? "\(working) working" : failed == 1 ? "1 error" : failed > 0 ? "\(failed) errors" : "Done"
        return Live(hidden: title, chip: chip, since: since, session: waiting == 1 ? groups[.needsYou]?.first?.id : nil, rows: rows, parts: parts)
    }
}

/// What the crabs do for these agents. Whoever needs the person comes first, then those at work, one crab for each up to four, then how it ended.
enum Crabs {
    static func scene(_ parts: [Live.Part], helpers: Int = 0) -> Film.Scene {
        if parts.contains(.needsYou) { return .need }
        // A single session runs with its helpers. With several there's one crab for each, as the text counts them.
        let busy = parts.filter { $0 == .working }.count, runners = busy == 1 && parts.count == 1 ? 1 + helpers : busy
        if runners > 0 { return runners == 1 ? .run : runners == 2 ? .chase : runners == 3 ? .relay : .pile }
        return parts.contains(.failed) ? .error : parts.contains(.done) ? .done : .rest
    }
}
