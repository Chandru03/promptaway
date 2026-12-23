import Foundation

enum Line: Identifiable, Equatable {
    case me(id: String, text: String)
    case claude(id: String, [Block])
    case step(id: String, tool: String, text: String, result: String?, failed: Bool)
    case note(id: String, text: String)

    var id: String {
        switch self { case .me(let id, _), .claude(let id, _), .step(let id, _, _, _, _), .note(let id, _): id }
    }
}

/// One open conversation. Pure, so the ordering rules in docs/API.md are easy to test.
struct Conversation {
    private var items: [Item] = [], draft = "", draftOpen = false
    private(set) var rows: [Line] = []

    var isWriting: Bool { rows.last?.id == "draft" }

    /// The Mac sends only the latest messages. Ones we already had from before those stay above, and ones that arrived live in the meantime stay below.
    func loaded(_ recent: [Item]) -> Conversation {
        let known = Set(recent.map(\.id)), older: ArraySlice<Item>, newer: [Item]
        if let meet = items.firstIndex(where: { known.contains($0.id) }) {
            older = items[..<meet]
            newer = items[meet...].filter { !known.contains($0.id) }
        } else {
            // Nothing in common, so there may be a gap. Keep only what's newer than the loaded messages.
            older = []
            let end = recent.last?.time ?? ""
            newer = items.filter { ($0.time ?? "~") >= end }       // "~" sorts after any date
        }
        return with(Array((older + recent + newer).suffix(400)), draft, draftOpen)
    }

    func added(_ more: [Item]) -> Conversation {
        let known = Set(items.map(\.id)), finished = more.contains { $0.kind == "assistant" }
        return with((items + more.filter { !known.contains($0.id) }).suffix(400), finished ? "" : draft, draftOpen && !finished)
    }

    func drafted(reset: Bool, _ text: String) -> Conversation {
        if reset { return with(items, text, true) }
        return draftOpen ? with(items, draft + text, true) : self   // otherwise trailing text for a message that's already saved
    }

    private func with(_ items: [Item], _ draft: String, _ open: Bool) -> Conversation {
        // Rows that didn't change are kept, so their Markdown is parsed only once.
        let old = Dictionary(rows.map { ($0.id, $0) }) { $1 }
        let results = Dictionary(items.compactMap { i in i.kind == "result" ? i.toolId.map { ($0, i) } : nil }) { $1 }
        var next = Conversation()
        next.items = items; next.draft = draft; next.draftOpen = open
        next.rows = items.compactMap { item in
            switch item.kind {
            case "user": return old[item.id] ?? .me(id: item.id, text: item.text)
            case "assistant": return old[item.id] ?? .claude(id: item.id, Markdown.parse(item.text))
            case "note": return old[item.id] ?? .note(id: item.id, text: item.text)
            case "tool":
                let result = item.toolId.flatMap { results[$0] }
                return .step(id: item.id, tool: item.tool ?? "Tool", text: item.text, result: result?.text, failed: result?.failed == true)
            default: return nil
            }
        }
        // The saved message can arrive just before the last of the live text. Don't show both.
        let saved = items.last { $0.kind == "assistant" }?.text ?? "", live = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !live.isEmpty, !saved.hasPrefix(live) { next.rows.append(.claude(id: "draft", Markdown.parse(Self.closed(live)))) }
        return next
    }

    /// Closes bold text that's still being written, so its asterisks don't flash on screen.
    private static func closed(_ text: String) -> String {
        let line = text.components(separatedBy: "\n").last ?? ""
        guard line.components(separatedBy: "**").count % 2 == 0 else { return text }
        if line.hasSuffix("**") { return String(text.dropLast(2)) }
        var trimmed = text
        while trimmed.hasSuffix("*") { trimmed.removeLast() }
        return trimmed + "**"
    }
}
