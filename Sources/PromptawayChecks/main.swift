import Foundation
@testable import PromptawayCore

// `PromptawayChecks`         runs the checks.
// `PromptawayChecks serve`   runs the server without the Mac interface, for scripts/integration.py.
setvbuf(stdout, nil, _IOLBF, 0)

if CommandLine.arguments.dropFirst().first == "serve" {
    guard ProcessInfo.processInfo.environment["PROMPTAWAY_HOME"] != nil else { print("Set PROMPTAWAY_HOME to a test folder first."); exit(2) }
    let hub = Hub(webFolder: URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("web"))
    hub.start()
    signal(SIGTERM, SIG_IGN)
    let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    term.setEventHandler { hub.shutdown(); exit(0) }
    term.resume()
    hub.makePairingCode { print("pair \($0)") }
    hub.makePairingCode { print("pair \($0)") }
    withExtendedLifetime(term) { dispatchMain() }
}

// Takes the place of the app's connection to a bridge for a moment, to test that the app comes back.
if CommandLine.arguments.dropFirst().first == "interrupt", CommandLine.arguments.count == 3 {
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: CommandLine.arguments[2].utf8.prefix(103)) }
    let joined = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    var first = UInt8(0)
    exit(joined == 0 && read(descriptor, &first, 1) == 1 ? 0 : 1)
}

var failures = 0, total = 0
func check(_ name: String, _ condition: @autoclosure () -> Bool) {
    total += 1
    if !condition() { failures += 1; print("FAILED  \(name)") }
}
func line(_ object: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: object) }

// The same conversation open twice is one session. Phones may rely on ids being unique.
do {
    func row(_ id: String, _ pid: Int32, _ status: String) -> ClaudeCLI.Listed { .init(id: id, cwd: "/", name: nil, pid: pid, status: status, waitingFor: nil, startedAt: 0) }
    let rows = [row("a", 1, "idle"), row("b", 2, "idle"), row("a", 3, "busy"), row("b", 4, "idle")]
    check("a session open twice is listed once", Hub.onePerSession(rows) { _ in false }.map(\.pid).sorted() == [2, 3])
    check("the reachable one is preferred", Hub.onePerSession(rows) { $0.pid == 4 || $0.pid == 1 }.map(\.pid).sorted() == [1, 4])
}

// A phone in a pocket is only told what decides whether to notify someone
do {
    func info(_ status: SessionStatus, at time: Double, closed: Bool = false) -> SessionInfo { .init(id: "s", title: "T", project: "p", path: "/p", status: status, promptMode: .direct, startedFromPhone: false, updatedAt: time, closed: closed) }
    var a = Snapshot(), b = Snapshot()
    a.sessions = [info(.working, at: 1)]; b.sessions = [info(.working, at: 2)]; b.readiness.power = true
    check("times and power don't wake the phone", a.quiet == b.quiet && a != b)
    b.sessions = [info(.idle, at: 1)]
    check("an agent finishing does", a.quiet != b.quiet)
    a.approvals = [Approval(id: "x", sessionId: "s", sessionTitle: "T", project: "p", tool: "Bash", summary: "rm", detail: "rm secret", questions: nil, createdAt: 0)]
    check("the request's text stays on the Mac", a.quiet.approvals.count == 1 && a.quiet.approvals[0].detail.isEmpty && a.quiet.approvals[0].summary.isEmpty)
}

// Unlocking: the password is typed with ordinary keys wherever the US layout has them
check("lower and upper case keys", InputControl.keys["a"].map { $0 == (0, false) } == true && InputControl.keys["A"].map { $0 == (0, true) } == true)
check("symbols need shift where they should", InputControl.keys["!"].map { $0 == (18, true) } == true && InputControl.keys["/"].map { $0 == (44, false) } == true && InputControl.keys["\\"].map { $0 == (42, false) } == true)
check("every printable ASCII character has a key", (32...126).allSatisfy { InputControl.keys[Character(UnicodeScalar(UInt8($0)))] != nil })

// Who may connect
check("this Mac may connect", AccessPolicy.allows(local: "127.0.0.1", remote: "127.0.0.1", tailscale: "100.101.1.2", localNetwork: false))
check("Tailscale may connect", AccessPolicy.allows(local: "100.101.1.2", remote: "100.90.3.4", tailscale: "100.101.1.2", localNetwork: false))
check("Tailscale address refuses other sources", !AccessPolicy.allows(local: "100.101.1.2", remote: "192.168.1.9", tailscale: "100.101.1.2", localNetwork: true))
check("local network is refused by default", !AccessPolicy.allows(local: "192.168.1.5", remote: "192.168.1.9", tailscale: "100.101.1.2", localNetwork: false))
check("local network works when switched on", AccessPolicy.allows(local: "192.168.1.5", remote: "192.168.1.9", tailscale: "100.101.1.2", localNetwork: true))
check("internet is always refused", !AccessPolicy.allows(local: "192.168.1.5", remote: "8.8.8.8", tailscale: "100.101.1.2", localNetwork: true))
check("interface suffix is accepted", AccessPolicy.allows(local: "192.168.1.5%en0", remote: "192.168.1.9%en0", tailscale: "100.101.1.2", localNetwork: true))
check("172.32 is not private", IPv4("172.32.0.1")?.isPrivate == false)
check("100.128 is not Tailscale", IPv4("100.128.0.1")?.isTailscale == false)
check("bad addresses are refused", IPv4("1.2.3") == nil && IPv4("1.2.3.999") == nil && IPv4("a.b.c.d") == nil)
check("unknown hostnames are refused", !AccessPolicy.allows(host: "evil.example:4587") && !AccessPolicy.allows(host: ""))
check("own hostnames are accepted", AccessPolicy.allows(host: "100.1.2.3:4587") && AccessPolicy.allows(host: "mac.tail1.ts.net"))

check("another VPN's address is refused", !AccessPolicy.allows(local: "100.64.100.6", remote: "100.90.3.4", tailscale: nil, localNetwork: true))
let other = Addresses.pick(from: [("utun6", "100.64.100.6"), ("en0", "192.168.1.5")])
check("another VPN isn't mistaken for Tailscale", other.tailscale == nil && other.local == "192.168.1.5")
let both = Addresses.pick(from: [("utun6", "100.64.100.6"), ("utun4", "100.101.1.2"), ("utun4", "fd7a:115c:a1e0::1"), ("en0", "8.8.4.4")])
check("Tailscale is found next to another VPN", both.tailscale == "100.101.1.2" && both.local == nil)

// HTTP parsing
func parse(_ text: String) -> Request.Parsed { Request.parse(Data(text.utf8)) }
if case .request(let r, let used) = parse("POST /api/x?a=1 HTTP/1.1\r\nHost: h\r\nContent-Length: 2\r\n\r\n{}EXTRA") {
    check("request parts", r.method == "POST" && r.path == "/api/x" && r.query["a"] == "1" && r.headers["host"] == "h" && r.body.count == 2)
    check("next request is left alone", used == "POST /api/x?a=1 HTTP/1.1\r\nHost: h\r\nContent-Length: 2\r\n\r\n{}".utf8.count)
} else { check("request parses", false) }
if case .incomplete = parse("GET / HTTP/1.1\r\nHost:") {} else { check("partial request waits", false) }
if case .incomplete = parse("POST / HTTP/1.1\r\nContent-Length: 9\r\n\r\nabc") {} else { check("partial body waits", false) }
if case .invalid = parse("POST / HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n") {} else { check("huge body refused", false) }
if case .invalid = parse("POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n") {} else { check("negative length refused", false) }
if case .invalid = parse("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n") {} else { check("chunked refused", false) }
if case .invalid = parse(String(repeating: "a", count: 40_000)) {} else { check("endless header refused", false) }

// Conversations
func user(_ content: Any, _ extra: [String: Any] = [:]) -> [TranscriptItem] {
    Transcript.parse(line(["type": "user", "uuid": "u", "message": ["role": "user", "content": content]].merging(extra) { $1 }))
}
check("typed text", user("hello").first?.text == "hello")
check("context blocks are removed", user("<system-reminder>x\ny</system-reminder>\n<ide_selection>z</ide_selection>hi").first?.text == "hi")
check("ordinary tags are kept", user("use <div> here").first?.text == "use <div> here")
check("commands are readable", user("<command-name>/review</command-name><command-args>12</command-args>").first?.text == "/review 12")
check("background messages are hidden", user("x", ["origin": ["kind": "task-notification"]]).isEmpty && user("x", ["isMeta": true]).isEmpty)
check("typed origin is shown", user("x", ["origin": ["kind": "human"]]).count == 1)
check("failed tool result", user([["type": "tool_result", "tool_use_id": "t", "content": "no", "is_error": true]]).first?.failed == true)
let tool = Transcript.parse(line(["type": "assistant", "uuid": "a", "message": ["content": [["type": "tool_use", "id": "t", "name": "Bash", "input": ["command": "ls\n-la"]]]]]))
check("tool call", tool.first?.tool == "Bash" && tool.first?.text == "ls -la" && tool.first?.toolId == "t")
check("unknown rows are skipped", Transcript.parse(Data(#"{"type":"future","x":1}"#.utf8)).isEmpty && Transcript.parse(Data("not json".utf8)).isEmpty)
check("cut text says so", "abcdef".clipped(3).contains("3 more characters"))

let folder = FileManager.default.temporaryDirectory.appendingPathComponent("promptaway-checks-\(UUID().uuidString)")
try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let file = folder.appendingPathComponent("t.jsonl")
var data = Data()
for n in 0..<3000 {
    data += line(["type": "assistant", "uuid": "m\(n)", "message": ["content": [["type": "text", "text": "message \(n) é"]]]]) + Data([10])
    if n % 500 == 0 { data += line(["type": "attachment", "x": String(repeating: "z", count: 700_000)]) + Data([10]) }
}
let whole = data.count
data += Data(#"{"type":"assistant","unfin"#.utf8)
try! data.write(to: file)
let tail = Transcript.tail(file, limit: 700)
check("tail is in order across chunks", tail.count == 700 && tail.first?.id == "m2300-0" && tail.last?.id == "m2999-0")
check("following starts after the last finished line", Transcript.lineEnd(file) == UInt64(whole))
check("tail of a missing file", Transcript.tail(folder.appendingPathComponent("none")).isEmpty)

// Following a file while it grows
let queue = DispatchQueue(label: "checks"), got = DispatchSemaphore(value: 0)
var seen: [String] = []
let grow = folder.appendingPathComponent("grow.jsonl")
var follower: Follower? = queue.sync { Follower(queue: queue, from: 0, find: { FileManager.default.fileExists(atPath: grow.path) ? grow : nil }) { seen += $0.map(\.id); got.signal() } }
let row = line(["type": "assistant", "uuid": "g1", "message": ["content": "hey"]]) + Data([10])
try! Data(row.prefix(20)).write(to: grow)
Thread.sleep(forTimeInterval: 1.2)
check("half a line is not reported", queue.sync { seen.isEmpty })
let handle = try! FileHandle(forWritingTo: grow)
try! handle.seekToEnd(); try! handle.write(contentsOf: row.dropFirst(20))
_ = got.wait(timeout: .now() + 3)
check("finished line is reported once", queue.sync { seen } == ["g1-0"])
queue.sync { follower?.close(); follower = nil }

// Closed sessions
let projects = folder.appendingPathComponent("projects"), place = folder.appendingPathComponent("My app")
let name = String(place.path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
try! FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
try! FileManager.default.createDirectory(at: projects.appendingPathComponent(name), withIntermediateDirectories: true)
func save(_ id: String, _ rows: [[String: Any]]) {
    try! Data(rows.map { line($0) + Data([10]) }.joined()).write(to: projects.appendingPathComponent(name).appendingPathComponent(id + ".jsonl"))
}
func said(_ text: String, _ entry: String, _ cwd: String) -> [String: Any] { ["type": "user", "uuid": "u", "cwd": cwd, "entrypoint": entry, "message": ["content": text]] }
let filler: [String: Any] = ["type": "assistant", "uuid": "f", "message": ["content": String(repeating: "x", count: 400_000)]]
let ids = (1...4).map { "4B2D7C1E-0000-4000-8000-00000000000\($0)" }
save(ids[0], [said("hello there", "claude-vscode", place.path), ["type": "ai-title", "aiTitle": "Old"], filler, ["type": "ai-title", "aiTitle": "New"]])
save(ids[1], [said("hi", "sdk-cli", place.path)])
save(ids[2], [said("first words", "cli", place.path)])
save(ids[3], [said("x", "cli", "/somewhere/else")])
var recent: [Transcript.Saved] = []
let scanned = DispatchSemaphore(value: 0)
Transcript.recent(in: projects) { recent = $0; scanned.signal() }
_ = scanned.wait(timeout: .now() + 5)
check("closed sessions have their newest title", recent.first { $0.id == ids[0] }?.title == "New")
check("a session without a title uses its first prompt", recent.first { $0.id == ids[2] }?.title == "first words" && recent.first { $0.id == ids[2] }?.cwd == place.path)
check("script sessions and moved folders are left out", recent.count == 2)

// Listing
let listing = #"[{"sessionId":"4B2D7C1E-0000-4000-8000-000000000001","cwd":"/a","status":"busy","pid":7},{"sessionId":"../x","cwd":"/b"},{"cwd":"/c"}]"#
check("listing keeps valid rows only", ClaudeCLI.parseList(Data(listing.utf8))?.map(\.pid) == [7])
check("bad listing is an error, not an empty list", ClaudeCLI.parseList(Data("oops".utf8)) == nil)

// Saved state
let store = Store(folder: folder)
for n in 0..<250 { store.remember(receipt: "r\(n)", session: "s") }
store.save()
let again = Store(folder: folder)
check("receipts are kept but bounded", again.state.receipts.count == 200 && again.state.receipts["r249"] == "s" && again.state.receipts["r0"] == nil)
let mode = try! FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("state.json").path)[.posixPermissions] as! NSNumber
check("state is private to this user", mode.intValue == 0o600)
check("tokens are long and unique", Store.randomToken().count >= 43 && Store.randomToken() != Store.randomToken())

// VS Code's settings file belongs to the user
let k = "claudeCode.claudeProcessWrapper"
let mine = "// mine\n{\n    \"a\": [1, {\"b\": \"}\"}], // note\n    /* x */ \"c\": \"q\\\"\",\n}\n"
let added = SettingsText.setting(k, to: "/x y/z", in: mine)
check("setting is added and comments stay", SettingsText.value(of: k, in: added ?? "") == "/x y/z" && added!.contains("// note") && added!.contains("/* x */") && added!.hasPrefix("// mine"))
check("removing it restores the file exactly", SettingsText.setting(k, to: nil, in: added ?? "") == mine)
check("setting is replaced in place", SettingsText.setting(k, to: "/n", in: added!).map { SettingsText.value(of: k, in: $0) == "/n" && $0.components(separatedBy: k).count == 2 } == true)
check("a last entry without a comma is removed cleanly", SettingsText.setting(k, to: nil, in: "{\n    \"a\": 1,\n    \"\(k)\": \"/x\"\n}") == "{\n    \"a\": 1\n}")
check("empty and missing files work", ["", "{}", " \n"].allSatisfy { SettingsText.value(of: k, in: SettingsText.setting(k, to: "/x", in: $0) ?? "") == "/x" })
check("a nested key isn't mistaken for the setting", SettingsText.value(of: k, in: "{\"o\": {\"\(k)\": \"/x\"}}") == nil)
check("broken settings are never changed", ["{", "{\"a\" 1}", "{\"a\": 1 \"b\": 2}", "[1]", "{} extra"].allSatisfy { SettingsText.setting(k, to: "/x", in: $0) == nil })

// Pairing
let hub = Hub(webFolder: folder, store: Store(folder: folder.appendingPathComponent("pair")))
var code = ""
let made = DispatchSemaphore(value: 0)
DispatchQueue.global().async { hub.makePairingCode { code = $0; made.signal() } }
while made.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
hub.queue.sync {
    if case .success(let token) = hub.pair(code: code, name: "Phone") {
        check("paired phone is known", hub.device(token: token)?.name == "Phone")
        check("token itself is not stored", hub.store.state.devices.first?.tokenHash != token)
    } else { check("pairing works", false) }
    if case .success = hub.pair(code: code, name: "Again") { check("code works only once", false) }
    for _ in 0..<12 { _ = hub.pair(code: "guess", name: "x") }
    if case .failure(let e) = hub.pair(code: "guess", name: "x") { check("guessing is slowed", e.status == 429) }
}
try? FileManager.default.removeItem(at: folder)
print(failures == 0 ? "All \(total) checks passed" : "\(failures) of \(total) checks failed")
exit(failures == 0 ? 0 : 1)
