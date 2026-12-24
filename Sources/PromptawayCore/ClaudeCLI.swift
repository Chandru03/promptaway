import Foundation

/// Finds and calls the user's own, unmodified `claude` binary.
/// We never read or store Claude credentials.
public final class ClaudeCLI: @unchecked Sendable {
    public struct Listed: Equatable {
        public var id: String, cwd: String, name: String?, pid: Int32
        public var status: String, waitingFor: String?, startedAt: Double
    }

    private let work = DispatchQueue(label: "promptaway.cli", qos: .utility)
    public private(set) var binary: URL?
    /// Claude is installed, but no copy of it can list sessions.
    public private(set) var outdated = false
    private var environment: [String: String] = [:]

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
            self.environment = env
            // The same order as the person's terminal, then the usual places.
            let folders = path.split(separator: ":").map(String.init) + ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
            let installed = folders.map { URL(fileURLWithPath: $0).appendingPathComponent("claude") }
                .filter { FileManager.default.isExecutableFile(atPath: $0.path) }
            (self.binary, self.outdated) = Self.choose(installed) { Self.run($0, ["agents", "--json"], env: env, timeout: 15).flatMap(Self.parseList) != nil }
            done(self.binary)
        }
    }

    /// An old copy of Claude Code often stays behind after a new one is installed another way, and it can't list sessions.
    /// Takes the first copy that can. If none can, takes the first one and says it's outdated.
    public static func choose(_ installed: [URL], lists: (URL) -> Bool) -> (binary: URL?, outdated: Bool) {
        var tried = Set<String>()
        let copies = installed.filter { tried.insert($0.resolvingSymlinksInPath().path).inserted }
        if let good = copies.first(where: lists) { return (good, false) }
        return (copies.first, !copies.isEmpty)
    }

    /// `claude agents --json` is the documented way to read session state from outside.
    /// Returns nil when the call fails, so callers can keep the last good list.
    public func list(_ done: @escaping ([Listed]?) -> Void) {
        work.async {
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
        process.environment = environment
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
