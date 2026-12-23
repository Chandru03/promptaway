import Darwin
import Foundation

/// A conversation that's open in VS Code, joined through the bridge that started it.
/// Both sides use the same Claude process, so nothing is copied and nothing can drift apart.
final class SharedSession: Conversation {
    let pid: Int32
    var isWorking: Bool { stream.isWorking }
    var canBackground: Bool { isWorking && !stream.foreground.isEmpty }
    var hasBackground: Bool { stream.backgroundCount > 0 }
    var watching = false { didSet { if watching != oldValue { write(["type": "bridge_watch", "on": watching]) } } }

    private let descriptor: Int32
    private let source: DispatchSourceRead
    private var stream: ClaudeStream!
    private var closed = false
    private let onEvent: (ClaudeStream.Event) -> Void

    static func socketPath(pid: Int32, home: URL) -> String { home.appendingPathComponent("bridges/\(pid).sock").path }

    /// True for a session that was started through the bridge, whether or not we've joined it yet.
    static func canJoin(pid: Int32, home: URL) -> Bool { FileManager.default.fileExists(atPath: socketPath(pid: pid, home: home)) }

    /// Returns nil when this session can't be joined right now.
    init?(pid: Int32, home: URL, queue: DispatchQueue, onEvent: @escaping (ClaudeStream.Event) -> Void) {
        let path = Self.socketPath(pid: pid, home: home)
        var address = sockaddr_un()
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path), FileManager.default.fileExists(atPath: path) else { return nil }
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        var size: Int32 = 1 << 20, limit = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_SNDBUF, &size, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        let joined = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard joined == 0 else {
            close(descriptor)
            if kill(pid, 0) != 0, errno == ESRCH { unlink(path) }      // left behind by a bridge that was killed
            return nil
        }
        self.pid = pid; self.descriptor = descriptor; self.onEvent = onEvent
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        stream = ClaudeStream(write: { _ in }, onEvent: onEvent)
        source.setEventHandler { [weak self] in self?.readable() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    deinit { if !closed { source.cancel() } }

    func send(prompt: String) -> Bool {
        guard write(["type": "user", "uuid": UUID().uuidString.lowercased(), "session_id": "", "parent_tool_use_id": NSNull(), "origin": ["kind": "human"],
               "message": ["role": "user", "content": [["type": "text", "text": prompt]]]]) else { return false }
        stream.setWorking(true)
        return true
    }

    func answer(_ requestId: String, _ response: [String: Any]) {
        write(["type": "control_response", "response": ["subtype": "success", "request_id": requestId, "response": response]])
    }

    func interrupt() {
        stream.stopping = true
        write(["type": "control_request", "request_id": "promptaway-\(UUID().uuidString)", "request": ["subtype": "interrupt"]])
    }

    func background() { write(["type": "control_request", "request_id": "promptaway-\(UUID().uuidString)", "request": ["subtype": "background_tasks"]]) }

    /// Claude's own list says it's idle. Believe it if the live connection has been quiet too.
    func confirmIdle() { if stream.lastActive.timeIntervalSinceNow < -10 { stream.setWorking(false) } }

    func leave() {
        guard !closed else { return }
        closed = true
        source.cancel()
    }

    private func readable() {
        var buffer = [UInt8](repeating: 0, count: 65_536)
        let count = read(descriptor, &buffer, buffer.count)
        if count > 0 { stream.received(Data(buffer[0..<count])) }
        else if count == 0 || (errno != EINTR && errno != EAGAIN) { end() }
    }

    private func end() {
        guard !closed else { return }
        leave()
        onEvent(.ended)
    }

    @discardableResult
    private func write(_ object: [String: Any]) -> Bool {
        guard !closed, var data = try? JSONSerialization.data(withJSONObject: object) else { return false }
        data.append(10)
        stream.touch()
        let sent = data.withUnsafeBytes { bytes -> Bool in
            var done = 0
            while done < bytes.count {
                let count = Darwin.write(descriptor, bytes.baseAddress! + done, bytes.count - done)
                if count < 0 { if errno == EINTR { continue }; return false }
                done += count
            }
            return true
        }
        if !sent { end() }
        return sent
    }
}
