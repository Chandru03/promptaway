import Foundation

/// Finds and calls the user's own, unmodified `claude` binary.
/// We never read or store Claude credentials.
public final class ClaudeCLI: @unchecked Sendable {
    public struct Listed: Equatable {
        public var id: String, cwd: String, name: String?, pid: Int32
        public var status: String, waitingFor: String?, startedAt: Double
    }

    private let work = DispatchQueue(label: "promptaway.cli", qos: .utility)
    private let lock = NSLock()               // guards the next three: they can change while the app runs
    private var ranked: [URL] = []
    private var old = false
    private var environment: [String: String] = [:]
    private var folders: [String] = [], seen = ""     // only used on `work`

    /// The copy in use: the newest one that can list sessions and is still there. An editor removes its copy when it updates.
    public var binary: URL? {
        lock.lock(); defer { lock.unlock() }
        return ranked.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
    /// Claude is installed, but no copy of it can list sessions.
    public var outdated: Bool { lock.lock(); defer { lock.unlock() }; return old }

    public init() {}

    public func prepare(_ done: @escaping (URL?) -> Void) {
        work.async {
            let home = NSHomeDirectory()
            // Apps opened from Finder get a bare PATH. Claude's tools need the user's real one.
            let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
            let out = Self.run(URL(fileURLWithPath: shell), ["-lic", "printf '\\n__PATH__%s\\n' \"$PATH\""],
                               env: ProcessInfo.processInfo.environment, timeout: 8)
            let found = String(decoding: out ?? Data(), as: UTF8.self)
                .split(separator: "\n").last { $0.hasPrefix("__PATH__") }.map { String($0.dropFirst(8)) }
            let path = found ?? "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

            var env = ["HOME": home, "PATH": path, "SHELL": shell, "LANG": "en_US.UTF-8"]
            for key in ["USER", "LOGNAME", "TMPDIR", "SSH_AUTH_SOCK", "CLAUDE_CONFIG_DIR"] {
                env[key] = ProcessInfo.processInfo.environment[key]
            }
            self.lock.lock(); self.environment = env; self.lock.unlock()
            self.folders = path.split(separator: ":").map(String.init) + ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
            self.look()
            done(self.binary)
        }
    }

    /// Finds the copies again, but only if something was installed, updated or removed since the last time. Runs on `work`.
    private func look() {
        let files = FileManager.default
        let copies = folders.map { URL(fileURLWithPath: $0).appendingPathComponent("claude") }.filter { files.isExecutableFile(atPath: $0.path) }
            + Self.inEditors(home: URL(fileURLWithPath: NSHomeDirectory()))
        let now = copies.map { $0.resolvingSymlinksInPath().path }.joined(separator: "\n")
        guard now != seen else { return }
        seen = now
        let env = environment
        let (good, outdated) = Self.rank(copies, version: { copy in
            Self.version(String(decoding: Self.run(copy, ["--version"], env: env, timeout: 10) ?? Data(), as: UTF8.self))
        }, lists: { Self.run($0, ["agents", "--json"], env: env, timeout: 15).flatMap(Self.parseList) != nil })
        lock.lock(); ranked = good; old = outdated; lock.unlock()
        log("Claude Code: \(good.first?.path ?? "none found")")
    }

    /// The newest copy that each editor's Claude Code extension brought along. It's often newer than the terminal's, and has newer models.
    static func inEditors(home: URL) -> [URL] {
        [".vscode", ".vscode-insiders", ".cursor", ".windsurf"].compactMap { editor in
            let folder = home.appendingPathComponent("\(editor)/extensions")
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix("anthropic.claude-code-") }
            return names.sorted { version($1).lexicographicallyPrecedes(version($0)) }
                .map { folder.appendingPathComponent("\($0)/resources/native-binary/claude") }
                .first { FileManager.default.isExecutableFile(atPath: $0.path) }
        }
    }

    /// The first number like 2.1.357 in [text]. Empty if there's none, which sorts before every version.
    public static func version(_ text: String) -> [Int] {
        guard let found = text.range(of: #"\d+\.\d+\.\d+"#, options: .regularExpression) else { return [] }
        return text[found].split(separator: ".").compactMap { Int($0) }
    }

    /// Every copy that can list sessions, newest first, so new sessions get the newest models. Equal ones keep the terminal's order.
    /// An old copy often stays behind and can't list sessions. If none can, returns the first and says it's outdated.
    public static func rank(_ installed: [URL], version: (URL) -> [Int], lists: (URL) -> Bool) -> (copies: [URL], outdated: Bool) {
        var tried = Set<String>()
        let copies = installed.filter { tried.insert($0.resolvingSymlinksInPath().path).inserted }
        let sorted = copies.enumerated().map { ($0.offset, version($0.element), $0.element) }
            .sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $1.1.lexicographicallyPrecedes($0.1) }.map(\.2)
        let good = sorted.filter(lists)
        return good.isEmpty ? (Array(copies.prefix(1)), !copies.isEmpty) : (good, false)
    }

    /// `claude agents --json` is the documented way to read session state from outside.
    /// Returns nil when the call fails, so callers can keep the last good list.
    public func list(_ done: @escaping ([Listed]?) -> Void) {
        work.async {
            self.look()       // a few file checks, unless something changed
            guard let binary = self.binary,
                  let data = Self.run(binary, ["agents", "--json"], env: self.environment, timeout: 15) else { return done(nil) }
            done(Self.parseList(data))
        }
    }

    public static func parseList(_ data: Data) -> [Listed]? {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        return rows.compactMap { row in
            guard let id = row["sessionId"] as? String, UUID(uuidString: id) != nil,
                  let cwd = row["cwd"] as? String else { return nil }
            let waiting = row["waitingFor"].flatMap { $0 is NSNull ? nil : "\($0)" }
            return Listed(id: id, cwd: cwd, name: row["name"] as? String,
                          pid: (row["pid"] as? NSNumber)?.int32Value ?? 0,
                          status: (row["status"] as? String) ?? (row["state"] as? String) ?? "idle",
                          waitingFor: waiting, startedAt: (row["startedAt"] as? NSNumber)?.doubleValue ?? 0)
        }
    }

    func makeProcess(_ arguments: [String], cwd: String) -> Process? {
        guard let binary else { return nil }
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        lock.lock(); process.environment = environment; lock.unlock()
        process.currentDirectoryURL = URL(fileURLWithPath: cwd)
        return process
    }

    static func run(_ tool: URL, _ arguments: [String], env: [String: String], timeout: Double) -> Data? {
        let process = Process(), out = Pipe()
        process.executableURL = tool
        process.arguments = arguments
        process.environment = env
        process.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()
        return process.terminationStatus == 0 ? data : nil
    }
}
