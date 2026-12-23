import Foundation

/// Turns VS Code's own `claudeCode.claudeProcessWrapper` setting on and off.
/// The file belongs to the user, so we change one line, keep a backup and leave comments alone.
public enum EditorSetup {
    public enum Status: Equatable, Sendable { case notInstalled, off, on, usedByAnotherApp }
    static let key = "claudeCode.claudeProcessWrapper"

    static var settings: URL {
        if let path = ProcessInfo.processInfo.environment["PROMPTAWAY_EDITOR_SETTINGS"] { return URL(fileURLWithPath: path) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Code/User/settings.json")
    }
    static func launcher(in home: URL) -> URL { home.appendingPathComponent("claude-bridge") }

    static func status(home: URL) -> Status {
        guard FileManager.default.fileExists(atPath: settings.deletingLastPathComponent().path) else { return .notInstalled }
        guard let text = try? String(contentsOf: settings, encoding: .utf8), let found = SettingsText.value(of: key, in: text), !found.isEmpty else { return .off }
        return found == launcher(in: home).path ? .on : .usedByAnotherApp
    }

    static func set(_ on: Bool, home: URL) -> String? {
        let file = settings.resolvingSymlinksInPath()
        let exists = FileManager.default.fileExists(atPath: file.path)
        guard let text = exists ? try? String(contentsOf: file, encoding: .utf8) : "{}" else { return "VS Code's settings couldn't be read." }
        if on, status(home: home) == .usedByAnotherApp { return "VS Code already starts Claude Code through another program. Promptaway left that as it is." }
        if on, !installLauncher(home: home) { return "Promptaway couldn't save the file VS Code needs." }
        guard let changed = SettingsText.setting(key, to: on ? launcher(in: home).path : nil, in: text) else {
            return "VS Code's settings have a mistake in them, so Promptaway didn't change them. Fix the file, then try again."
        }
        do {
            if exists { try text.write(to: home.appendingPathComponent("vscode-settings-backup.json"), atomically: true, encoding: .utf8) }
            try changed.write(to: file, atomically: true, encoding: .utf8)
            return nil
        } catch { return "VS Code's settings couldn't be saved. \(error.localizedDescription)" }
    }

    /// VS Code points at this small script rather than into the app, so deleting Promptaway never breaks Claude Code.
    @discardableResult
    static func installLauncher(home: URL) -> Bool {
        guard let folder = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent() else { return false }
        let bridge = folder.appendingPathComponent("PromptawayBridge").path.replacingOccurrences(of: "'", with: "'\\''")
        let script = """
        #!/bin/sh
        # Lets Promptaway share Claude Code conversations with VS Code. Made by Promptaway.
        bridge='\(bridge)'
        [ -x "$bridge" ] && exec "$bridge" "$@"
        exec "$@"

        """
        let file = launcher(in: home)
        if (try? String(contentsOf: file, encoding: .utf8)) == script { return true }
        do {
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            return true
        } catch { return false }
    }
}

/// Edits one top-level setting in VS Code's JSON, which may contain comments and trailing commas.
public enum SettingsText {
    private struct Entry { var key: String, start: Int, value: Range<Int>, comma: Int? }

    public static func value(of key: String, in text: String) -> String? {
        let units = Array(text.utf8)
        guard let entry = scan(units)?.entries.last(where: { $0.key == key }) else { return nil }
        return decode(units[entry.value])
    }

    /// Returns nil when the text can't be understood, so nothing is ever half changed.
    public static func setting(_ key: String, to value: String?, in text: String) -> String? {
        let blank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var units = Array((blank ? "{}" : text).utf8)
        guard let found = scan(units) else { return nil }
        let encoded = value.map { Array(encode($0).utf8) }
        if let entry = found.entries.last(where: { $0.key == key }) {
            if let encoded { units.replaceSubrange(entry.value, with: encoded) }
            else {
                var from = entry.start, to = (entry.comma ?? entry.value.upperBound - 1) + 1
                if entry.comma == nil, let index = found.entries.lastIndex(where: { $0.start == entry.start }), index > 0, let comma = found.entries[index - 1].comma {
                    units.remove(at: comma); from -= 1; to -= 1
                }
                while from > 0, units[from - 1] == 32 || units[from - 1] == 9 { from -= 1 }
                if from > 0, units[from - 1] == 10 { from -= 1; if from > 0, units[from - 1] == 13 { from -= 1 } }
                units.removeSubrange(from..<to)
            }
        } else if let encoded {
            let line = Array("\n    \(encode(key)): ".utf8) + encoded + Array((found.entries.isEmpty ? "\n" : ",").utf8)
            units.insert(contentsOf: line, at: found.open + 1)
        }
        let result = String(decoding: units, as: UTF8.self)
        return scan(Array(result.utf8)) != nil && self.value(of: key, in: result) == value ? result : nil
    }

    private static func encode(_ text: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        return String(decoding: data ?? Data("\"\"".utf8), as: UTF8.self)
    }
    private static func decode(_ units: ArraySlice<UInt8>) -> String? {
        (try? JSONSerialization.jsonObject(with: Data(units), options: .fragmentsAllowed)) as? String
    }

    private static func scan(_ u: [UInt8]) -> (open: Int, entries: [Entry])? {
        var i = u.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        func skip() -> Bool {      // spaces and comments
            while i < u.count {
                if [32, 9, 10, 13].contains(u[i]) { i += 1 }
                else if u[i] == 47, i + 1 < u.count, u[i + 1] == 47 { while i < u.count, u[i] != 10 { i += 1 } }
                else if u[i] == 47, i + 1 < u.count, u[i + 1] == 42 {
                    i += 2
                    while i + 1 < u.count, !(u[i] == 42 && u[i + 1] == 47) { i += 1 }
                    guard i + 1 < u.count else { return false }
                    i += 2
                } else { return true }
            }
            return true
        }
        func string() -> Bool {
            i += 1
            while i < u.count, u[i] != 34 { if u[i] == 10 { return false }; i += u[i] == 92 ? 2 : 1 }
            guard i < u.count else { return false }
            i += 1
            return true
        }
        func value() -> Bool {
            guard i < u.count else { return false }
            if u[i] == 34 { return string() }
            if u[i] == 123 || u[i] == 91 {
                var closers: [UInt8] = []
                repeat {
                    guard skip(), i < u.count else { return false }
                    switch u[i] {
                    case 34: guard string() else { return false }; continue
                    case 123: closers.append(125)
                    case 91: closers.append(93)
                    case 125, 93: guard closers.popLast() == u[i] else { return false }
                    default: break
                    }
                    i += 1
                } while !closers.isEmpty
                return true
            }
            let from = i
            while i < u.count, ![44, 125, 93, 32, 9, 10, 13, 47].contains(u[i]) { i += 1 }
            return i > from
        }
        guard skip(), i < u.count, u[i] == 123 else { return nil }
        let open = i
        var entries: [Entry] = []
        i += 1
        while true {
            guard skip(), i < u.count else { return nil }
            if u[i] == 125 { i += 1; break }
            if let last = entries.last, last.comma == nil { return nil }
            guard u[i] == 34 else { return nil }
            let start = i
            guard string(), let key = decode(u[start..<i]), skip(), i < u.count, u[i] == 58 else { return nil }
            i += 1
            guard skip() else { return nil }
            let from = i
            guard value() else { return nil }
            var entry = Entry(key: key, start: start, value: from..<i, comma: nil)
            guard skip(), i < u.count else { return nil }
            if u[i] == 44 { entry.comma = i; i += 1 }
            entries.append(entry)
        }
        guard skip(), i == u.count else { return nil }
        return (open, entries)
    }
}
