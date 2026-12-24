import Foundation

/// Reads conversation files. Their format is internal to Claude Code and may change,
/// so anything unrecognised is skipped. All format knowledge lives in this file.
public enum Transcript {
    static let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"]
        ?? NSHomeDirectory() + "/.claude").appendingPathComponent("projects")

    public static func locate(id: String, cwd: String?) -> URL? {
        guard UUID(uuidString: id) != nil else { return nil }
        let fm = FileManager.default
        if let cwd {
            let guess = root.appendingPathComponent(encoded(cwd)).appendingPathComponent(id + ".jsonl")
            if fm.fileExists(atPath: guess.path) { return guess }
        }
        for folder in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            let file = folder.appendingPathComponent(id + ".jsonl")
            if fm.fileExists(atPath: file.path) { return file }
        }
        return nil
    }

    struct Saved: Equatable { var id: String, cwd: String, title: String, updatedAt: Double }
    private static var known: [String: (date: Date, saved: Saved?)] = [:]     // only used on `scanning`
    private static let scanning = DispatchQueue(label: "promptaway.saved", qos: .utility)

    /// Conversations people had in the last two weeks, newest first. Unchanged files aren't read again.
    static func recent(in root: URL = root, limit: Int = 40, _ done: @escaping ([Saved]) -> Void) {
        scanning.async {
            let fm = FileManager.default, oldest = Date().addingTimeInterval(-14 * 86_400)
            var files: [(url: URL, date: Date)] = []
            for folder in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
                for file in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where file.pathExtension == "jsonl" {
                    if let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, date > oldest { files.append((file, date)) }
                }
            }
            files.sort { $0.date > $1.date }
            var found: [Saved] = [], seen: [String: (date: Date, saved: Saved?)] = [:]
            for (url, date) in files {
                if found.count == limit { break }
                let saved: Saved?
                if let before = known[url.path], before.date == date { saved = before.saved }
                else { saved = autoreleasepool { describe(url, date) } }       // one file in memory at a time
                seen[url.path] = (date, saved)
                if let saved, fm.fileExists(atPath: saved.cwd) { found.append(saved) }
            }
            known = seen
            done(found)
        }
    }

    /// Reads only the start and end of the file. Returns nil for sessions that scripts and other apps ran.
    static func describe(_ url: URL, _ date: Date) -> Saved? {
        let id = url.deletingPathExtension().lastPathComponent
        guard UUID(uuidString: id) != nil, let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        let head = (try? file.read(upToCount: 1 << 17)) ?? Data()
        var tail = Data()
        if let size = try? file.seekToEnd(), size > UInt64(head.count) {
            try? file.seek(toOffset: max(UInt64(head.count), size - min(size, 1 << 18)))
            tail = (try? file.readToEnd()) ?? Data()
        }
        func rows(_ data: Data, with text: String) -> [[String: Any]] {
            let mark = Data(text.utf8)
            return data.split(separator: 10).filter { $0.range(of: mark) != nil }.compactMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
        let started = rows(head, with: "\"cwd\"")
        let folder = url.deletingLastPathComponent().lastPathComponent
        // Claude finds a conversation by the folder it started in, so use that one.
        guard let cwd = started.lazy.compactMap({ $0["cwd"] as? String }).first(where: { encoded($0) == folder }),
              started.lazy.compactMap({ $0["entrypoint"] as? String }).first?.hasPrefix("sdk") != true else { return nil }
        let late = rows(tail, with: "-title\"")
        let early = rows(head, with: "-title\"")
        func last(_ key: String) -> String? { (late.last { $0[key] is String } ?? early.last { $0[key] is String })?[key] as? String }
        let first = head.split(separator: 10).lazy.flatMap { parse(Data($0)) }.first { $0.kind == "user" }?.text
        guard let title = (last("customTitle") ?? last("aiTitle") ?? first)?.oneLine, !title.isEmpty else { return nil }
        return Saved(id: id, cwd: cwd, title: title.count > 60 ? title.prefix(60) + "…" : title, updatedAt: date.timeIntervalSince1970)
    }

    private static func encoded(_ cwd: String) -> String { String(cwd.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }) }

    /// Reads backwards from the end. Conversation files can exceed a gigabyte, so never read one whole.
    /// With `until`, it stops once it has read back to an item that matches.
    public static func tail(_ url: URL, limit: Int = 80, maxBytes: Int = 64 << 20, until: (TranscriptItem) -> Bool = { _ in false }) -> [TranscriptItem] {
        guard let file = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? file.close() }
        guard let size = try? file.seekToEnd() else { return [] }
        var position = size, carry: [Data] = [], groups: [[TranscriptItem]] = [], count = 0, read = 0, found = false
        while position > 0, count < limit, read < maxBytes, !found {
            let step = min(UInt64(1 << 19), position)
            position -= step
            read += Int(step)
            autoreleasepool {
                try? file.seek(toOffset: position)
                let chunk = (try? file.read(upToCount: Int(step))) ?? Data()
                // One line can be many megabytes, when it holds a photo or PDF. Its pieces are joined once.
                var body = Data(), start = chunk.startIndex
                if position > 0 {
                    guard let newline = chunk.firstIndex(of: 10) else { carry.append(chunk); return }
                    start = newline + 1
                }
                body.append(chunk[start...])
                carry.reversed().forEach { body.append($0) }
                carry = [Data(chunk[..<max(chunk.startIndex, start - 1)])]
                let items = body.split(separator: 10).flatMap { parse($0) }
                groups.append(items)
                count += items.count
                found = items.contains(where: until)
            }
        }
        return Array(groups.reversed().joined().suffix(limit))
    }

    /// Where the last finished line ends, so following never starts inside a line.
    static func lineEnd(_ url: URL) -> UInt64 {
        guard let file = try? FileHandle(forReadingFrom: url) else { return 0 }
        defer { try? file.close() }
        guard var position = try? file.seekToEnd() else { return 0 }
        while position > 0 {
            let step = min(UInt64(1 << 16), position)
            position -= step
            try? file.seek(toOffset: position)
            if let chunk = try? file.read(upToCount: Int(step)), let last = chunk.lastIndex(of: 10) { return position + UInt64(last - chunk.startIndex + 1) }
        }
        return 0
    }

    private static let wanted = [Data(#""type":"user""#.utf8), Data(#""type":"assistant""#.utf8)]

    public static func parse(_ line: Data) -> [TranscriptItem] {
        guard wanted.contains(where: { line.range(of: $0) != nil }),
              let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = row["type"] as? String, type == "user" || type == "assistant",
              row["isSidechain"] as? Bool != true, row["isMeta"] as? Bool != true,
              let uuid = row["uuid"] as? String,
              let message = row["message"] as? [String: Any] else { return [] }
        let time = row["timestamp"] as? String
        if row["isCompactSummary"] as? Bool == true {
            return [TranscriptItem(id: uuid, kind: "note", text: "Claude summarised the earlier conversation", time: time)]
        }
        if type == "user", let origin = row["origin"] as? [String: Any], let kind = origin["kind"] as? String, kind != "human" { return [] }

        let blocks: [[String: Any]]
        if let text = message["content"] as? String { blocks = [["type": "text", "text": text]] }
        else { blocks = message["content"] as? [[String: Any]] ?? [] }

        return blocks.enumerated().compactMap { index, block in
            let id = "\(uuid)-\(index)"
            switch block["type"] as? String {
            case "text":
                var text = block["text"] as? String ?? ""
                if type == "user" {
                    if let file = text.prefixMatch(of: #/<attached_file name="([^"]+)"/#) { return TranscriptItem(id: id, kind: "note", text: "\(file.1) attached", time: time) }
                    text = cleanUserText(text)
                }
                text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { return nil }
                return TranscriptItem(id: id, kind: type, text: text.clipped(40_000), time: time)
            case "document" where type == "user":
                return TranscriptItem(id: id, kind: "note", text: "\((block["title"] as? String ?? "Document").clipped(200)) attached", time: time)
            case "image" where type == "user":
                return TranscriptItem(id: id, kind: "note", text: "Image attached", time: time)
            case "tool_use":
                let name = block["name"] as? String ?? "Tool"
                return TranscriptItem(id: id, kind: "tool", text: ToolText.summary(name, block["input"] as? [String: Any] ?? [:]).clipped(400),
                                      tool: ToolText.title(name), toolId: block["id"] as? String, time: time,
                                      command: name == "Bash" ? (block["input"] as? [String: Any])?["command"] as? String : nil)
            case "tool_result":
                var text = block["content"] as? String ?? ""
                if let parts = block["content"] as? [[String: Any]] {
                    text = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
                }
                return TranscriptItem(id: id, kind: "result", text: text.clipped(2_000), toolId: block["tool_use_id"] as? String,
                                      failed: block["is_error"] as? Bool ?? false, time: time)
            default: return nil
            }
        }
    }

    /// Removes the context blocks that editors and Claude Code add around what the person typed.
    static func cleanUserText(_ text: String) -> String {
        guard text.contains("<") else { return text }
        if let command = text.firstMatch(of: #/<command-name>([^<]*)</command-name>/#) {
            let arguments = text.firstMatch(of: #/<command-args>([\s\S]*?)</command-args>/#).map { " " + $0.1 } ?? ""
            return String(command.1) + arguments
        }
        return text
            .replacing(#/<(system-reminder|ide_[a-z_]+|local-command-[a-z]+|task-notification|command-[a-z]+)(\s[^>]*)?>[\s\S]*?</\1>/#, with: "")
    }
}

public enum ToolText {
    static func title(_ name: String) -> String {
        guard name.hasPrefix("mcp__") else { return name }
        return name.dropFirst(5).components(separatedBy: "__").last?.replacingOccurrences(of: "_", with: " ") ?? name
    }

    static func summary(_ name: String, _ input: [String: Any]) -> String {
        for key in ["command", "file_path", "notebook_path", "pattern", "query", "url", "description", "skill", "prompt"] {
            if let value = input[key] as? String, !value.isEmpty { return value.oneLine }
        }
        if let questions = input["questions"] as? [[String: Any]] {
            return questions.compactMap { $0["question"] as? String }.joined(separator: " ")
        }
        return ""
    }

    /// Everything the person needs to judge a request.
    static func detail(_ name: String, _ input: [String: Any]) -> String {
        let text: String
        switch name {
        case "Bash":
            text = input["command"] as? String ?? ""
        case "Edit":
            text = "\(input["file_path"] ?? "")\n\nReplace:\n\(input["old_string"] ?? "")\n\nWith:\n\(input["new_string"] ?? "")"
        case "Write":
            text = "\(input["file_path"] ?? "")\n\n\(input["content"] ?? "")"
        case "ExitPlanMode":
            text = input["plan"] as? String ?? json(input)
        default:
            text = json(input)
        }
        return text.clipped(12_000)
    }

    static func json(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func questions(_ input: [String: Any]) -> [Question]? {
        guard let rows = input["questions"] as? [[String: Any]] else { return nil }
        return rows.map { row in
            Question(question: row["question"] as? String ?? "",
                     options: (row["options"] as? [[String: Any]] ?? []).map {
                         .init(label: $0["label"] as? String ?? "", description: $0["description"] as? String)
                     }, multiSelect: row["multiSelect"] as? Bool ?? false)
        }
    }
}

/// Watches one conversation file while a phone has it open, and reports new items.
final class Follower {
    private let queue: DispatchQueue
    private let find: () -> URL?
    private let onItems: ([TranscriptItem]) -> Void
    private var source: DispatchSourceFileSystemObject?
    private var retry: DispatchSourceTimer?
    private var file: FileHandle?
    private var offset: UInt64
    private var partial = Data()

    init(queue: DispatchQueue, from offset: UInt64, find: @escaping () -> URL?, onItems: @escaping ([TranscriptItem]) -> Void) {
        self.queue = queue; self.offset = offset; self.find = find; self.onItems = onItems
        open()
    }

    private func open() {
        guard let url = find(), let file = try? FileHandle(forReadingFrom: url) else {
            // A new session has no file until Claude writes its first line.
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 0.7, leeway: .milliseconds(200))
            timer.setEventHandler { [weak self] in self?.open() }
            timer.resume()
            retry = timer
            return
        }
        self.file = file
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: file.fileDescriptor, eventMask: [.write, .extend, .delete, .rename], queue: queue)
        source.setEventHandler { [weak self] in
            guard let self, let source = self.source else { return }
            if !source.data.isDisjoint(with: [.delete, .rename]) {
                self.close(); self.offset = 0; self.partial = Data(); self.open()
            } else { self.drain() }
        }
        source.setCancelHandler { try? file.close() }
        self.source = source
        source.resume()
        drain()
    }

    private func drain() {
        guard let file else { return }
        if let size = try? file.seekToEnd(), size < offset { offset = 0; partial = Data() }
        try? file.seek(toOffset: offset)
        var items: [TranscriptItem] = []
        while let chunk = try? file.read(upToCount: 1 << 20), !chunk.isEmpty {
            offset += UInt64(chunk.count)
            partial.append(chunk)
            guard chunk.contains(10), let last = partial.lastIndex(of: 10) else { continue }
            items += partial[...last].split(separator: 10).flatMap { Transcript.parse($0) }
            partial = Data(partial[(last + 1)...])
        }
        if !items.isEmpty { onItems(items) }
    }

    func close() {
        retry?.cancel(); retry = nil
        source?.cancel(); source = nil
        file = nil
    }
    deinit { close() }
}
