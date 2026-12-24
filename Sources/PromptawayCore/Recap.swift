import Foundation

/// One stretch of work: from the first prompt until no turn, agent or waiting prompt is left.
struct Run: Equatable {
    /// Claude often goes on by itself a moment after a turn, so an end only counts once it has stayed quiet this long.
    static let settle = 2.0
    var startedAt: Double
    var quietSince: Double?
    var finishedAt: Double?
    var outcome: String?

    static func follow(_ run: Run?, busy: Bool, now: Double, outcome: String?) -> Run? {
        if busy {
            guard var run, run.finishedAt == nil else { return Run(startedAt: now) }
            run.quietSince = nil
            return run
        }
        guard var run, run.finishedAt == nil else { return run }
        let since = run.quietSince ?? now
        run.quietSince = since
        if now - since >= settle { run.finishedAt = since; run.outcome = outcome }
        return run
    }
}

extension SessionInfo {
    /// A turn, an agent or a prompt that will be sent by itself.
    var isBusy: Bool { status != .idle || agents > 0 || move == .pending || (queue.first.map { $0.held == nil } ?? false) }
}

/// What a finished run did, for someone who wasn't watching. Says only what the conversation shows.
public struct Recap: Codable, Equatable, Sendable {
    public struct Tests: Codable, Equatable, Sendable {
        public var command: String
        public var result: String        // passed, failed, or unclear when the command hides how the tests ended
        public var editsAfter: Bool      // files were changed after this run of the tests
    }
    public var seconds: Double
    public var outcome: String?
    public var files: [String] = []      // changed with Claude's own editing tools, in the order they were first touched
    public var agents = 0                // agents it used. What they changed isn't in this conversation
    public var tests: Tests?
    public var question: String?         // the last sentence of Claude's last message, if it asks something

    init(_ items: [TranscriptItem], cwd: String, seconds: Double, outcome: String?) {
        self.seconds = seconds; self.outcome = outcome
        var results: [String: TranscriptItem] = [:]
        for item in items where item.kind == "result" { if let id = item.toolId { results[id] = item } }
        for item in items where item.kind == "tool" {
            let result = item.toolId.flatMap { results[$0] }
            switch item.tool {
            case "Edit", "Write", "MultiEdit", "NotebookEdit":
                guard let result, result.failed != true else { continue }
                let path = item.text.hasPrefix(cwd + "/") ? String(item.text.dropFirst(cwd.count + 1)) : (item.text as NSString).abbreviatingWithTildeInPath
                if !files.contains(path) { files.append(path) }
                tests?.editsAfter = true
            case "Agent", "Task": agents += 1
            case "Bash":
                guard let found = Self.tests(in: item.command ?? item.text) else { continue }
                tests = Tests(command: found.command.clipped(200), result: Self.verdict(result, found.passShows, found.failShows), editsAfter: false)
            default: break
            }
        }
        if let last = items.last(where: { $0.kind == "assistant" || $0.kind == "tool" }), last.kind == "assistant",
           let line = last.text.split(whereSeparator: \.isNewline).last?.trimmingCharacters(in: CharacterSet(charactersIn: " *_`")), line.hasSuffix("?") {
            let start = line.matches(of: #/[.!?:]\s+(?=\p{Lu})/#).last?.range.upperBound ?? line.startIndex
            question = String(line[start...]).clipped(300)
        }
    }

    /// From the prompt that started the run. We may have joined a session that was already working, so if its prompt came earlier, go back to that.
    static func since(_ start: String, _ items: [TranscriptItem]) -> [TranscriptItem] {
        let first = items.firstIndex { ($0.time ?? start) >= start } ?? items.endIndex
        let prompt = items[first...].firstIndex { $0.kind == "user" || $0.kind == "tool" }
        if let prompt, items[prompt].kind == "user" { return Array(items[prompt...]) }
        return Array(items[(items[..<first].lastIndex { $0.kind == "user" } ?? first)...])
    }

    static func time(_ stamp: String) -> Double? { (try? Date(stamp, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))?.timeIntervalSince1970 }

    /// The same format as in conversation files, so times can be compared as text.
    static func stamp(_ time: Double) -> String { Date(timeIntervalSince1970: time).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }

    private static func verdict(_ result: TranscriptItem?, _ passShows: Bool, _ failShows: Bool) -> String {
        guard let result, !result.text.hasPrefix("Command running in background") else { return "unclear" }
        if result.failed != true { return passShows ? "passed" : "unclear" }
        return failShows && result.text.hasPrefix("Exit code") ? "failed" : "unclear"      // refused or timed out says nothing about the tests
    }

    /// Finds a test run in a command. `| tail` after it hides a failure, and in `build && test` the build may be what failed.
    static func tests(in command: String) -> (command: String, passShows: Bool, failShows: Bool)? {
        // Redirections such as 2>&1 hold an & that separates nothing.
        let plain = command.replacing(#/\d?>&\d?|&>/#, with: ">").replacing("\\\n", with: " ")
        var parts: [(text: String, next: String)] = [], rest = plain[...]
        while let mark = rest.firstMatch(of: #/&&|\|\||[;|&\n]/#) {
            parts.append((String(rest[..<mark.range.lowerBound]), String(mark.0)))
            rest = rest[mark.range.upperBound...]
        }
        parts.append((String(rest), ""))
        for (index, part) in parts.enumerated().reversed() {
            let text = part.text.trimmingCharacters(in: .whitespaces)
            guard text.firstMatch(of: runner) != nil else { continue }
            let before = parts[..<index].reversed().prefix { $0.next == "&&" }.allSatisfy { $0.text.trimmingCharacters(in: .whitespaces).hasPrefix("cd ") }
            return (text, parts[index...].dropLast().allSatisfy { $0.next == "&&" }, index == parts.count - 1 && before)
        }
        return nil
    }

    // Must start the command, so that reading a test file or installing a test tool doesn't count.
    nonisolated(unsafe) private static let runner = #/^(\w+=\S+\s+)*((time|sudo|npx|bunx|poetry run|uv run|pipenv run|bundle exec|python3? -m|pnpm exec|yarn)\s+)*(\S*/)?((npm|pnpm|yarn|bun)\s+(run\s+)?(test|t|[\w-]+:test|test:[\w:-]+)|pytest|py\.test|unittest|jest|vitest(?!\s+--version)|mocha|rspec|phpunit|ctest|tox|(go|cargo|swift|dotnet|mix|flutter|dart|deno|mvn|make|rails|playwright)\s+test|gradlew?\s(.*[\s:])?test\w*|xcodebuild\s.*\btest\b|bench\s.*\brun-tests|(python3?\s+)?manage\.py\s+test)(\s|$)/#.ignoresCase()
}
