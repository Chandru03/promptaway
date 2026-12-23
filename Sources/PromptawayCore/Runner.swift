import Foundation

/// A live Claude conversation: one we started, or one shared with VS Code.
protocol Conversation: AnyObject {
    var isWorking: Bool { get }
    /// False when it certainly didn't arrive.
    func send(prompt: String) -> Bool
    func answer(_ requestId: String, _ response: [String: Any])
    func interrupt()
    /// Moves running commands to the background, so the turn can go on.
    func background()
    var canBackground: Bool { get }
    /// Commands still running after their turn. Closing Claude would stop them.
    var hasBackground: Bool { get }
}

/// Turns Claude's output into events. The hub's queue only.
final class ClaudeStream {
    enum Event {
        case working(Bool)
        case draft(reset: Bool, text: String)
        case ask(requestId: String, tool: String, input: [String: Any])
        case cancelAsk(requestId: String)
        case failed(String)
        case tasks
        case ended
    }

    private(set) var isWorking = false
    private(set) var lastActive = Date()
    var stopping = false
    fileprivate(set) var foreground: Set<String> = [], backgroundCount = 0
    private var buffer = Data()
    fileprivate let onEvent: (Event) -> Void
    private let write: ([String: Any]) -> Void

    init(write: @escaping ([String: Any]) -> Void, onEvent: @escaping (Event) -> Void) { self.write = write; self.onEvent = onEvent }

    func touch() { lastActive = Date() }

    func setWorking(_ value: Bool) {
        lastActive = Date()
        guard value != isWorking else { return }
        isWorking = value
        onEvent(.working(value))
    }

    func received(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 10) {
            let line = Data(buffer[buffer.startIndex..<newline])
            buffer = Data(buffer[(newline + 1)...])
            if let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { handle(row) }
        }
    }

    private func handle(_ row: [String: Any]) {
        switch row["type"] as? String {
        case "control_request":
            guard let id = row["request_id"] as? String, let request = row["request"] as? [String: Any] else { return }
            if request["subtype"] as? String == "can_use_tool" {
                onEvent(.ask(requestId: id, tool: request["tool_name"] as? String ?? "Tool", input: request["input"] as? [String: Any] ?? [:]))
            } else {
                write(["type": "control_response", "response": ["subtype": "error", "request_id": id, "error": "Not supported by Promptaway"]])
            }
        case "bridge_hello":
            setWorking(row["working"] as? Bool == true)
            (row["tasks"] as? [[String: Any]])?.forEach(handle)
            (row["pending"] as? [[String: Any]])?.forEach(handle)
        case "system": task(row)
        case "bridge_stopping": stopping = true
        case "control_cancel_request":
            if let id = row["request_id"] as? String { onEvent(.cancelAsk(requestId: id)) }
        case "stream_event":
            guard row["parent_tool_use_id"] is NSNull || row["parent_tool_use_id"] == nil,
                  let event = row["event"] as? [String: Any] else { return }
            if event["type"] as? String == "content_block_start",
               (event["content_block"] as? [String: Any])?["type"] as? String == "text" {
                onEvent(.draft(reset: true, text: ""))
            } else if let delta = event["delta"] as? [String: Any], delta["type"] as? String == "text_delta" {
                onEvent(.draft(reset: false, text: delta["text"] as? String ?? ""))
            }
        case "result":
            if row["is_error"] as? Bool == true, !stopping {
                onEvent(.failed((row["result"] as? String ?? "Claude stopped before finishing. Send your prompt again.").clipped(400)))
            }
            stopping = false
            foreground = []
            setWorking(false)
        case "assistant":
            setWorking(true)
        default: break
        }
    }
}

extension ClaudeStream {
    fileprivate func task(_ row: [String: Any]) {
        let before = (foreground, backgroundCount), id = row["task_id"] as? String ?? ""
        switch row["subtype"] as? String {
        case "task_started": if row["is_backgrounded"] as? Bool != true { foreground.insert(id) }
        case "task_updated":
            let patch = row["patch"] as? [String: Any]
            if patch?["is_backgrounded"] as? Bool == true || patch?["end_time"] != nil { foreground.remove(id) }
        case "task_notification": foreground.remove(id)
        case "background_tasks_changed": backgroundCount = (row["tasks"] as? [[String: Any]])?.filter { $0["ambient"] as? Bool != true }.count ?? 0
        default: return
        }
        if before != (foreground, backgroundCount) { onEvent(.tasks) }
    }
}

/// One `claude` process that Promptaway owns. Runs entirely on the hub's queue.
final class Runner: Conversation {
    typealias Event = ClaudeStream.Event
    enum Start { case new, resume, copy(of: String) }

    let sessionId: String
    var isWorking: Bool { stream.isWorking }
    var lastActive: Date { stream.lastActive }
    var canBackground: Bool { isWorking && !stream.foreground.isEmpty }
    var hasBackground: Bool { stream.backgroundCount > 0 }
    var pid: Int32 { process.processIdentifier }

    private let queue: DispatchQueue
    private let process: Process
    private let input = Pipe(), output = Pipe(), errors = Pipe()
    private let onEvent: (Event) -> Void
    private var stream: ClaudeStream!
    private var errorTail = Data()
    private var closed = false

    init?(cli: ClaudeCLI, sessionId: String, cwd: String, start: Start, queue: DispatchQueue, onEvent: @escaping (Event) -> Void) {
        var arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                         "--include-partial-messages", "--permission-prompt-tool", "stdio"]
        switch start {
        case .new: arguments += ["--session-id", sessionId]
        case .resume: arguments += ["--resume", sessionId]
        case .copy(let source): arguments += ["--resume", source, "--fork-session", "--session-id", sessionId]
        }
        guard let process = cli.makeProcess(arguments, cwd: cwd) else { return nil }
        self.process = process; self.sessionId = sessionId; self.queue = queue; self.onEvent = onEvent
        stream = ClaudeStream(write: { [weak self] in self?.write($0) }, onEvent: onEvent)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            queue.async { self?.stream.received(data) }
        }
        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            queue.async {
                guard let self else { return }
                self.errorTail = Data((self.errorTail + data).suffix(1500))
            }
        }
        process.terminationHandler = { [weak self] process in
            // Give the last output a moment to arrive before reporting the end.
            queue.asyncAfter(deadline: .now() + 0.2) { self?.ended(process.terminationStatus) }
        }
        do { try process.run() } catch { return nil }
    }

    func send(prompt: String) -> Bool {
        guard write(["type": "user", "message": ["role": "user", "content": prompt]]) else { return false }
        stream.setWorking(true)
        return true
    }

    func answer(_ requestId: String, _ response: [String: Any]) {
        write(["type": "control_response", "response": ["subtype": "success", "request_id": requestId, "response": response]])
    }

    func interrupt() {
        stream.stopping = true
        write(["type": "control_request", "request_id": UUID().uuidString, "request": ["subtype": "interrupt"]])
    }

    func background() { write(["type": "control_request", "request_id": UUID().uuidString, "request": ["subtype": "background_tasks"]]) }

    /// Closing input lets Claude finish writing and exit cleanly.
    func finish() {
        guard !closed else { return }
        closed = true
        try? input.fileHandleForWriting.close()
        let process = process
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) { if process.isRunning { process.terminate() } }
    }

    @discardableResult
    private func write(_ object: [String: Any]) -> Bool {
        guard !closed, var data = try? JSONSerialization.data(withJSONObject: object) else { return false }
        data.append(10)
        stream.touch()
        do { try input.fileHandleForWriting.write(contentsOf: data); return true } catch { log("write to claude failed"); return false }
    }

    private func ended(_ status: Int32) {
        if isWorking {
            let reason = String(decoding: errorTail, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            onEvent(.failed(reason.isEmpty ? "Claude closed unexpectedly (code \(status)). Send your prompt again." : String(reason.suffix(400))))
        }
        closed = true
        stream.setWorking(false)
        onEvent(.ended)
    }
}
