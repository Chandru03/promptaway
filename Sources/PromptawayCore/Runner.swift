import Foundation

/// A live Claude conversation: one we started, or one shared with VS Code.
protocol Conversation: AnyObject {
    var isWorking: Bool { get }
    /// Its settings and agents.
    var stream: ClaudeStream! { get }
    /// False when it certainly didn't arrive.
    func send(_ content: Content) -> Bool
    func answer(_ requestId: String, _ response: [String: Any])
    func interrupt()
    /// Moves running commands to the background, so the turn can go on.
    func background()
}

/// What a prompt holds. Text alone stays plain, so commands such as `/name` work as they always did.
enum Content {
    case text(String), parts([[String: Any]])
    var parts: [[String: Any]] { switch self { case .text(let text): [["type": "text", "text": text]]; case .parts(let parts): parts } }
}

/// Turns Claude's output into events. The hub's queue only.
final class ClaudeStream {
    enum Event {
        case working(Bool)
        case draft(reset: Bool, text: String)
        case ask(requestId: String, tool: String, input: [String: Any])
        case cancelAsk(requestId: String)
        case failed(String)
        case setup          // the settings changed, or are known now
        case agents
        case tasks
        case ended
    }

    private(set) var isWorking = false
    private(set) var lastActive = Date()
    var stopping = false
    private(set) var ending = "done"        // how the last turn ended: done, failed or stopped
    private(set) var setup = Setup()
    private(set) var agents: [AgentRun] = []
    private(set) var account: [String: Any] = [:]
    /// A bridge from before these features would never answer.
    private(set) var tellsUsage = true, movesTasks = true
    /// Agents can keep going after the turn ends, and closing Claude would stop them.
    var isBusy: Bool { isWorking || agents.contains { $0.state == "working" } }
    private var foreground: Set<String> = [], backgroundCount = 0
    var canBackground: Bool { isWorking && movesTasks && !foreground.isEmpty }
    /// Commands still running after their turn. Closing Claude would stop them.
    var hasBackground: Bool { backgroundCount > 0 }
    private var waiting: [String: (Result<[String: Any], HubError>) -> Void] = [:]
    private var over = false
    private let queue: DispatchQueue
    private var buffer = Data()
    private let onEvent: (Event) -> Void
    private let write: ([String: Any]) -> Void

    init(queue: DispatchQueue, write: @escaping ([String: Any]) -> Void, onEvent: @escaping (Event) -> Void) { self.queue = queue; self.write = write; self.onEvent = onEvent }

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

    // MARK: Settings

    /// Asks a new process what it offers. This sends no prompt and uses none of the person's plan.
    func begin() {
        request(["subtype": "initialize"]) { [weak self] result in
            guard let self, case .success(let reply) = result else { return }
            learn(reply, mode: reply["current_permission_mode"])
        }
    }

    private func learn(_ facts: [String: Any], mode: Any?) {
        setup.learn(models: facts["models"] as? [[String: Any]] ?? [], agents: facts["agents"] as? [[String: Any]] ?? [])
        account = facts["account"] as? [String: Any] ?? [:]
        setup.learn(commands: facts["commands"] as? [[String: Any]] ?? [])
        if let mode = mode as? String { setup.setMode(mode) }
        refresh()
    }

    /// Reads the model and effort in use, whoever chose them.
    private func refresh(then done: @escaping () -> Void = {}) {
        request(["subtype": "get_settings"]) { [weak self] result in
            guard let self else { return }
            // The rest of the reply can hold the person's keys. Never keep or log it.
            if case .success(let reply) = result, let applied = reply["applied"] as? [String: Any] { setup.apply(applied) }
            onEvent(.setup)
            done()
        }
    }

    /// Costs nothing from the plan. The details read this Mac's recent sessions, which takes a few seconds.
    func usage(details: Bool, done: @escaping (Result<Usage, HubError>) -> Void) {
        request(["subtype": "get_usage", "skip_behaviors": !details], patience: 40) { [weak self] result in
            done(result.map { Usage($0, account: self?.account ?? [:]) })
        }
    }

    func change(_ picks: Setup.Picks, done: @escaping (Result<Void, HubError>) -> Void) {
        var steps: [[String: Any]] = []
        if let model = picks.model { steps.append(["subtype": "set_model", "model": model]) }
        if let effort = picks.effort { steps.append(["subtype": "apply_flag_settings", "settings": ["effortLevel": effort]]) }
        if let mode = picks.mode { steps.append(["subtype": "set_permission_mode", "mode": mode]) }
        func next(_ rest: ArraySlice<[String: Any]>) {
            guard let step = rest.first else { return refresh { done(.success(())) } }
            request(step) { [weak self] result in
                switch result {
                case .success:
                    if let mode = step["mode"] as? String { self?.setup.setMode(mode) }
                    next(rest.dropFirst())
                case .failure(let error): self?.refresh { done(.failure(error)) }      // an earlier step may have worked
                }
            }
        }
        next(steps[...])
    }

    private func request(_ body: [String: Any], patience: Double = 10, _ done: @escaping (Result<[String: Any], HubError>) -> Void) {
        guard !over else { return done(.failure(HubError(503, "This session closed before the change was made."))) }
        let id = "promptaway-\(UUID().uuidString)"
        waiting[id] = done
        write(["type": "control_request", "request_id": id, "request": body])
        queue.asyncAfter(deadline: .now() + patience) { [weak self] in
            self?.waiting.removeValue(forKey: id)?(.failure(HubError(504, "Claude didn't answer. Try again in a moment.")))
        }
    }

    /// The process or the connection is gone.
    func ended() {
        over = true
        let left = waiting
        waiting = [:]
        left.values.forEach { $0(.failure(HubError(503, "This session closed before the change was made."))) }
        agents = []
    }

    private func handle(_ row: [String: Any]) {
        switch row["type"] as? String {
        case "control_response":
            guard let reply = row["response"] as? [String: Any], let done = (reply["request_id"] as? String).flatMap({ waiting.removeValue(forKey: $0) }) else { return }
            if reply["subtype"] as? String == "success" { done(.success(reply["response"] as? [String: Any] ?? [:])) }
            else { done(.failure(HubError(409, "Claude didn't accept that change: \((reply["error"] as? String ?? "no reason given").clipped(200))"))) }
        case "system":
            if let mode = row["permissionMode"] as? String, setup.isKnown {
                let before = setup
                setup.setMode(mode)
                if setup != before { onEvent(.setup) }
            }
            if row["subtype"] as? String == "commands_changed", let list = row["commands"] as? [[String: Any]] {
                let before = setup
                setup.learn(commands: list)
                if setup.isKnown, setup != before { onEvent(.setup) }
            }
            if AgentRun.follow(row, &agents) { onEvent(.agents) }
            task(row)
        case "bridge_setup": learn(row, mode: row["mode"])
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
            tellsUsage = row["usage"] as? Bool == true
            movesTasks = row["tasks"] != nil
            if row["setup"] as? Bool != true {
                // The bridge started before this feature existed, and it lives as long as its session.
                setup = Setup(note: "To choose the model, effort and mode from your phone, reload this session's VS Code window once: press Cmd+Shift+P and choose Reload Window.")
                onEvent(.setup)
            }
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
            ending = stopping ? "stopped" : row["is_error"] as? Bool == true ? "failed" : "done"
            stopping = false
            if AgentRun.settle(&agents) { onEvent(.agents) }
            foreground = []
            setWorking(false)
        case "assistant":
            setWorking(true)
        default: break
        }
    }

    /// Follows running commands, to know what can move to the background and what's still there after the turn.
    private func task(_ row: [String: Any]) {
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
    enum Start {
        case new, resume, copy(of: String)
        case look       // no conversation: only reads what this Claude offers in this folder
    }

    let sessionId: String
    var isWorking: Bool { stream.isWorking }
    var lastActive: Date { stream.lastActive }
    var pid: Int32 { process.processIdentifier }

    private let queue: DispatchQueue
    private let process: Process
    private let writer = DispatchQueue(label: "promptaway.runner.write", qos: .userInitiated)
    private var writing = 0
    private let input = Pipe(), output = Pipe(), errors = Pipe()
    private let onEvent: (Event) -> Void
    private(set) var stream: ClaudeStream!
    private var errorTail = Data()
    private var closed = false

    init?(cli: ClaudeCLI, sessionId: String, cwd: String, start: Start, picks: Setup.Picks? = nil, queue: DispatchQueue, onEvent: @escaping (Event) -> Void) {
        var arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                         "--include-partial-messages", "--permission-prompt-tool", "stdio"]
        switch start {
        case .new: arguments += ["--session-id", sessionId]
        case .resume: arguments += ["--resume", sessionId]
        case .copy(let source): arguments += ["--resume", source, "--fork-session", "--session-id", sessionId]
        case .look: arguments += ["--no-session-persistence", "--strict-mcp-config", "--settings", #"{"disableAllHooks":true}"#]
        }
        if let model = picks?.model, model != "default" { arguments += ["--model", model] }
        if let effort = picks?.effort { arguments += ["--effort", effort] }
        if let mode = picks?.mode { arguments += ["--permission-mode", mode] }
        guard let process = cli.makeProcess(arguments, cwd: cwd) else { return nil }
        self.process = process; self.sessionId = sessionId; self.queue = queue; self.onEvent = onEvent
        stream = ClaudeStream(queue: queue, write: { [weak self] in self?.write($0) }, onEvent: onEvent)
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
        stream.begin()
    }

    func send(_ content: Content) -> Bool {
        let body: Any
        switch content { case .text(let text): body = text; case .parts(let parts): body = parts }
        guard write(["type": "user", "message": ["role": "user", "content": body]]) else { return false }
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
        let end = input.fileHandleForWriting
        writer.async { try? end.close() }           // after anything still on its way
        let process = process
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) { if process.isRunning { process.terminate() } }
    }

    @discardableResult
    private func write(_ object: [String: Any]) -> Bool {
        guard !closed, var data = try? JSONSerialization.data(withJSONObject: object) else { return false }
        data.append(10)
        stream.touch()
        let end = input.fileHandleForWriting
        // A Claude that's just starting doesn't read yet, and a photo doesn't fit in the pipe. The whole app must not wait for that.
        guard data.count > 60_000 || writing > 0 else {
            do { try end.write(contentsOf: data); return true } catch { log("write to claude failed"); return false }
        }
        writing += 1
        writer.async { [weak self, queue] in
            do { try end.write(contentsOf: data) } catch { log("write to claude failed") }       // Claude ended, which is reported by itself
            queue.async { self?.writing -= 1 }
        }
        return true
    }

    private func ended(_ status: Int32) {
        if isWorking {
            let reason = String(decoding: errorTail, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            onEvent(.failed(reason.isEmpty ? "Claude closed unexpectedly (code \(status)). Send your prompt again." : String(reason.suffix(400))))
        }
        closed = true
        stream.setWorking(false)
        stream.ended()
        onEvent(.ended)
    }
}
