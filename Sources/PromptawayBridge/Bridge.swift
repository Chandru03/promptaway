import Darwin
import Foundation

/// Joins one Claude process to VS Code and, when it's running, Promptaway.
final class Bridge {
    private let claude: pid_t, input: Int32, output: Int32
    private let lock = NSLock()                 // guards the state below
    private let claudeWrite = NSLock(), editorWrite = NSLock()
    private let outside = DispatchQueue(label: "promptaway.bridge.app")
    private var pending: [String: Data] = [:]   // permission requests nobody has answered
    private var settled: Set<String> = []       // answered from the phone, so VS Code's late reply is dropped
    private var working = false, inputOpen = true
    private var asked: String?                  // VS Code's own question about models and agents
    private var changes: Set<String> = []       // VS Code's requests that change a setting
    private var facts: [String: Any]?, mode: String?
    private var tasks: [String: [String: Any]] = [:]       // what Claude is running, for an app that joins later
    private var background: [String: Any]?      // Claude's own list of what keeps running after the turn
    private var app: Int32 = -1, watching = false, queued = 0
    private var listener: Int32 = -1, path = ""
    private let relay = DispatchSemaphore(value: 0)

    init(claude: pid_t, input: Int32, output: Int32) { self.claude = claude; self.input = input; self.output = output }

    func start() {
        Thread.detachNewThread { [self] in
            var lines = Lines()
            while let data = readSome(STDIN_FILENO) { lines.add(data).forEach(fromEditor) }
            if !lines.rest.isEmpty { write(lines.rest, to: input, claudeWrite) }
            // VS Code closed the conversation, so Claude should finish too.
            claudeWrite.lock(); inputOpen = false; close(input); claudeWrite.unlock()
        }
        Thread.detachNewThread { [self] in
            var lines = Lines()
            while let data = readSome(output) { lines.add(data).forEach(fromClaude) }
            if !lines.rest.isEmpty { write(lines.rest, to: STDOUT_FILENO, editorWrite) }
            relay.signal()
        }
        listen()
    }

    func finish() {
        _ = relay.wait(timeout: .now() + 2)     // let the last output reach VS Code
        if !path.isEmpty { unlink(path) }
    }

    // MARK: Traffic

    private func fromEditor(_ line: Data) {
        if line.has("\"control_response\""), let row = parse(line), row["type"] as? String == "control_response",
           let id = (row["response"] as? [String: Any])?["request_id"] as? String {
            lock.lock()
            let late = settled.remove(id) != nil, shared = pending.removeValue(forKey: id) != nil
            lock.unlock()
            if late { return }
            if shared { tell(["type": "control_cancel_request", "request_id": id]) }
        } else if line.kind == "control_request", let row = parse(line), let id = row["request_id"] as? String {
            switch (row["request"] as? [String: Any])?["subtype"] as? String {
            case "interrupt": tell(["type": "bridge_stopping"])
            case "initialize": lock.lock(); asked = id; lock.unlock()
            case "set_model", "apply_flag_settings", "set_max_thinking_tokens", "set_permission_mode": lock.lock(); changes.insert(id); lock.unlock()
            default: break
            }
        } else if line.kind == "user" {
            setWorking(true)
            tell(["type": "assistant"])
        }
        write(line, to: input, claudeWrite)
    }

    private func fromClaude(_ line: Data) {
        switch line.kind {
        case "control_request":
            if let row = parse(line), let id = row["request_id"] as? String, (row["request"] as? [String: Any])?["subtype"] as? String == "can_use_tool" {
                lock.lock(); pending[id] = line; lock.unlock()
                send(line)
            }
        case "control_cancel_request":
            if let id = parse(line)?["request_id"] as? String {
                lock.lock(); pending[id] = nil; lock.unlock()
                send(line)
            }
        case "control_response":
            // Replies to Promptaway's own requests mean nothing to VS Code.
            if line.has("\"promptaway-"), let reply = parse(line)?["response"] as? [String: Any], let id = reply["request_id"] as? String, id.hasPrefix("promptaway-") {
                return pass(reply, id)
            }
            lock.lock(); let expected = asked != nil || !changes.isEmpty; lock.unlock()
            if expected, let reply = parse(line)?["response"] as? [String: Any], let id = reply["request_id"] as? String { learn(reply, id) }
        case "system":
            if line.has("\"permissionMode\"") || line.has("\"task_") || line.has("\"commands_changed\"") || line.has("\"background_tasks_changed\"") { follow(line) }
        case "assistant":
            setWorking(true)
            tell(["type": "assistant"])
        case "stream_event":
            lock.lock(); let wanted = watching; lock.unlock()
            if wanted { send(line) }
        case "result":
            setWorking(false)
            lock.lock()
            pending = [:]; settled = []
            tasks = tasks.filter { $0.value["is_backgrounded"] as? Bool == true }
            lock.unlock()
            send(line)
        default: break
        }
        write(line, to: STDOUT_FILENO, editorWrite)
    }

    private func fromApp(_ line: Data) {
        guard let row = parse(line) else { return }
        switch row["type"] as? String {
        case "bridge_watch":
            lock.lock(); watching = row["on"] as? Bool == true; lock.unlock()
        case "control_response":
            guard let id = (row["response"] as? [String: Any])?["request_id"] as? String else { return }
            lock.lock()
            let first = pending.removeValue(forKey: id) != nil
            if first { settled.insert(id) }
            lock.unlock()
            guard first else { return }         // VS Code answered first
            write(line, to: input, claudeWrite)
            if let cancel = encode(["type": "control_cancel_request", "request_id": id]) { write(cancel, to: STDOUT_FILENO, editorWrite) }
        case "user":
            setWorking(true)
            write(line, to: input, claudeWrite)
        case "control_request":
            guard let id = row["request_id"] as? String, id.hasPrefix("promptaway-"), let request = allowed(row["request"] as? [String: Any] ?? [:]),
                  let safe = encode(["type": "control_request", "request_id": id, "request": request]) else { return }
            write(safe, to: input, claudeWrite)
        default: break
        }
    }

    /// The only requests Promptaway may make, rebuilt from the parts we know. Switching permissions off isn't among them.
    private func allowed(_ request: [String: Any]) -> [String: Any]? {
        guard let subtype = request["subtype"] as? String else { return nil }
        switch subtype {
        case "interrupt", "get_settings", "background_tasks": return ["subtype": subtype]
        case "get_usage": return ["subtype": subtype, "skip_behaviors": request["skip_behaviors"] as? Bool == true]
        case "set_model": return (request["model"] as? String).map { ["subtype": subtype, "model": $0] }
        case "set_permission_mode":
            guard let mode = request["mode"] as? String, ["default", "acceptEdits", "plan", "auto"].contains(mode) else { return nil }
            return ["subtype": subtype, "mode": mode]
        case "apply_flag_settings":
            return ((request["settings"] as? [String: Any])?["effortLevel"] as? String).map { ["subtype": subtype, "settings": ["effortLevel": $0]] }
        default: return nil
        }
    }

    // MARK: Settings and tasks

    /// Claude's settings can hold the person's keys, so only the model and effort go any further. The other parts are plan usage.
    private func pass(_ reply: [String: Any], _ id: String) {
        var short: [String: Any] = ["subtype": reply["subtype"] ?? "error", "request_id": id]
        if let error = reply["error"] { short["error"] = error }
        if let answer = reply["response"] as? [String: Any] {
            var safe = answer.filter { ["subscription_type", "rate_limits_available", "rate_limits", "behaviors"].contains($0.key) }
            if let applied = answer["applied"] as? [String: Any] { safe["applied"] = applied.filter { ["model", "effort"].contains($0.key) } }
            short["response"] = safe
        }
        tell(["type": "control_response", "response": short])
    }

    private func learn(_ reply: [String: Any], _ id: String) {
        lock.lock()
        var news = changes.remove(id) != nil
        if id == asked {
            asked = nil
            if let answer = reply["response"] as? [String: Any], let models = answer["models"] {
                facts = ["models": models, "agents": answer["agents"] ?? [], "commands": answer["commands"] ?? [],
                         "account": (answer["account"] as? [String: Any] ?? [:]).filter { ["email", "organization", "subscriptionType"].contains($0.key) }]
                mode = answer["current_permission_mode"] as? String ?? mode
                news = true
            }
        }
        let message = news ? setup : nil
        lock.unlock()
        if let message { tell(message) }
    }

    /// Call with the lock held.
    private var setup: [String: Any]? { facts.map { $0.merging(["type": "bridge_setup", "mode": mode ?? NSNull()]) { $1 } } }

    private func follow(_ line: Data) {
        guard var row = parse(line) else { return }
        if let new = row["permissionMode"] as? String {
            lock.lock(); let changed = new != mode; mode = new; lock.unlock()
            if changed { tell(["type": "system", "subtype": "status", "permissionMode": new]) }
        }
        if row["subtype"] as? String == "commands_changed", let commands = row["commands"] {
            lock.lock(); facts?["commands"] = commands; lock.unlock()
            tell(["type": "system", "subtype": "commands_changed", "commands": commands])
        }
        if row["subtype"] as? String == "background_tasks_changed" {
            lock.lock(); background = row; lock.unlock()
            return tell(row)
        }
        guard let id = row["task_id"] as? String else { return }
        row["prompt"] = nil         // can be long, and nobody needs it
        lock.lock()
        switch row["subtype"] as? String {
        case "task_started": tasks[id] = row
        case "task_notification": tasks[id] = nil
        case "task_updated":
            let patch = row["patch"] as? [String: Any]
            if let status = patch?["status"] as? String, status != "running", status != "pending" { tasks[id] = nil }
            else if let moved = patch?["is_backgrounded"] as? Bool { tasks[id]?["is_backgrounded"] = moved }
        default: break
        }
        lock.unlock()
        tell(row)
    }

    private func setWorking(_ value: Bool) { lock.lock(); working = value; lock.unlock() }

    // MARK: Promptaway's side

    private func listen() {
        let home = ProcessInfo.processInfo.environment["PROMPTAWAY_HOME"] ?? NSHomeDirectory() + "/Library/Application Support/Promptaway"
        let folder = home + "/bridges", name = "\(folder)/\(claude).sock"
        var address = sockaddr_un()
        guard name.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(folder, 0o700)
        unlink(name)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: name.utf8) }
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else { return }
        _ = fcntl(listener, F_SETFD, FD_CLOEXEC)
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard bound == 0, chmod(name, 0o600) == 0, Darwin.listen(listener, 4) == 0 else { close(listener); unlink(name); return }
        path = name
        Thread.detachNewThread { [self] in
            while true {
                let client = accept(listener, nil, nil)
                if client < 0 { if errno == EINTR || errno == ECONNABORTED { continue }; return }
                _ = fcntl(client, F_SETFD, FD_CLOEXEC)
                guard isPromptaway(client) else { close(client); continue }
                serve(client)
            }
        }
    }

    /// Only the app this bridge ships with may join. Otherwise a command Claude runs could approve its own requests.
    private func isPromptaway(_ client: Int32) -> Bool {
        var peer: pid_t = 0, size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(client, SOL_LOCAL, LOCAL_PEERPID, &peer, &size) == 0, let theirs = executable(peer), let ours = executable(getpid()) else { return false }
        return (theirs as NSString).deletingLastPathComponent == (ours as NSString).deletingLastPathComponent
            && ["Promptaway", "PromptawayChecks"].contains((theirs as NSString).lastPathComponent)
    }

    private func executable(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
    }

    private func serve(_ client: Int32) {
        var limit = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        lock.lock()
        let old = app
        app = client; watching = false; queued = 0
        let hello: [String: Any] = ["type": "bridge_hello", "working": working, "pending": pending.values.compactMap(parse), "setup": true, "usage": true,
                                    "tasks": Array(tasks.values) + [background].compactMap { $0 }]
        let more = [setup].compactMap { $0 }
        lock.unlock()
        if old >= 0 { shutdown(old, SHUT_RDWR) }
        tell(hello)
        more.forEach(tell)
        Thread.detachNewThread { [self] in
            var lines = Lines()
            while let data = readSome(client) { lines.add(data).forEach(fromApp) }
            leave(client)
            outside.async { close(client) }     // after any write still using it
        }
    }

    private func leave(_ client: Int32) {
        lock.lock()
        if app == client { app = -1; watching = false }
        lock.unlock()
        shutdown(client, SHUT_RDWR)
    }

    private func tell(_ message: [String: Any]) { if let line = encode(message) { send(line) } }

    /// Never waits. If Promptaway falls behind it's disconnected, and it can join again.
    private func send(_ line: Data) {
        lock.lock()
        let client = app
        let full = queued > 16_000_000
        if client >= 0, !full { queued += line.count }
        lock.unlock()
        guard client >= 0 else { return }
        if full { return leave(client) }
        outside.async { [self] in
            lock.lock()
            let current = app == client
            if current { queued -= line.count }
            lock.unlock()
            if current, !writeAll(line, to: client) { leave(client) }
        }
    }

    // MARK: Helpers

    private func write(_ data: Data, to descriptor: Int32, _ guardLock: NSLock) {
        guardLock.lock()
        if descriptor != input || inputOpen { _ = writeAll(data, to: descriptor) }
        guardLock.unlock()
    }

    private func writeAll(_ data: Data, to descriptor: Int32) -> Bool {
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = Darwin.write(descriptor, bytes.baseAddress! + sent, bytes.count - sent)
                if count < 0 {
                    if errno == EINTR { continue }
                    // A socket to Promptaway may time out. VS Code and Claude are always waited for.
                    guard errno == EAGAIN, descriptor == input || descriptor == STDOUT_FILENO else { return false }
                    var ready = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                    poll(&ready, 1, -1)
                    continue
                }
                sent += count
            }
            return true
        }
    }

    private func readSome(_ descriptor: Int32) -> Data? {
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            if count > 0 { return Data(buffer[0..<count]) }
            if count < 0, errno == EINTR { continue }
            return nil
        }
    }

    private func parse(_ line: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] }
    private func encode(_ row: [String: Any]) -> Data? { (try? JSONSerialization.data(withJSONObject: row)).map { $0 + [10] } }
}

/// Splits a byte stream into whole lines, each still ending in its newline.
struct Lines {
    private(set) var rest = Data()
    mutating func add(_ data: Data) -> [Data] {
        guard let last = data.lastIndex(of: 10) else { rest.append(data); return [] }
        let whole = rest + data[data.startIndex...last]
        rest = Data(data[(last + 1)...])
        return whole.split(separator: 10, omittingEmptySubsequences: false).dropLast().map { Data($0) + [10] }
    }
}

extension Data {
    func has(_ text: String) -> Bool { range(of: Data(text.utf8)) != nil }

    /// The message type without decoding the whole line, which can be megabytes.
    var kind: String {
        let start = Data("{\"type\":\"".utf8)
        guard starts(with: start) else {
            return ((try? JSONSerialization.jsonObject(with: self)) as? [String: Any])?["type"] as? String ?? ""
        }
        let name = self[(startIndex + start.count)...].prefix(40)
        return String(decoding: name.prefix { $0 != 34 }, as: UTF8.self)
    }
}
