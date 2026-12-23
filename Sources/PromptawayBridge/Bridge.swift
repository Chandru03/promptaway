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
    private var tasks: [String: Data] = [:]     // what's running, for an app that joins later
    private var working = false, inputOpen = true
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
        } else if line.has("\"interrupt\""), let row = parse(line), (row["request"] as? [String: Any])?["subtype"] as? String == "interrupt" {
            tell(["type": "bridge_stopping"])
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
            if line.has("\"promptaway-"), let id = (parse(line)?["response"] as? [String: Any])?["request_id"] as? String, id.hasPrefix("promptaway-") { return }
        case "assistant":
            setWorking(true)
            tell(["type": "assistant"])
        case "system":
            guard line.has("\"task_"), let row = parse(line), let subtype = row["subtype"] as? String,
                  ["task_started", "task_updated", "task_notification", "background_tasks_changed"].contains(subtype) else { break }
            lock.lock()
            if subtype == "background_tasks_changed" { tasks[subtype] = line }
            else if let id = row["task_id"] as? String { tasks[id] = subtype == "task_started" ? line : nil }
            lock.unlock()
            send(line)
        case "stream_event":
            lock.lock(); let wanted = watching; lock.unlock()
            if wanted { send(line) }
        case "result":
            setWorking(false)
            lock.lock(); pending = [:]; settled = []; tasks = tasks.filter { $0.key == "background_tasks_changed" }; lock.unlock()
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
            guard ((row["request"] as? [String: Any])?["subtype"] as? String).map({ ["interrupt", "background_tasks"].contains($0) }) == true else { return }
            write(line, to: input, claudeWrite)
        default: break
        }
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
        let hello: [String: Any] = ["type": "bridge_hello", "working": working, "tasks": tasks.values.compactMap(parse), "pending": pending.values.compactMap(parse)]
        lock.unlock()
        if old >= 0 { shutdown(old, SHUT_RDWR) }
        tell(hello)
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
