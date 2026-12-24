import CoreVideo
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

// `PromptawayChecks display` gives this Mac a second, software display for a few seconds and takes a picture of it, without keeping it.
// The screen flickers. It's what a phone gets while the lid is closed, except for the lid.
if CommandLine.arguments.dropFirst().first == "display" {
    let spare = SpareDisplay(), screen = ScreenShare(), before = CGMainDisplayID(), started = Date()
    screen.preferred = { spare.id }
    var failed = false, bytes = 0, frames = 0, width = 0, viewer: UUID?
    func say(_ ok: Bool, _ text: String) { print("\(ok ? "ok     " : "FAILED ") \(text)  (\(String(format: "%.1f", -started.timeIntervalSinceNow))s)"); if !ok { failed = true } }
    say(ScreenShare.allowed, "this program may record the screen")
    say(!spare.hasOtherScreen, "there's only the built-in display")
    spare.show { made in
        DispatchQueue.main.async {
            say(made, "a display is made")
            say(CGMainDisplayID() == spare.id, "it's the main one, so windows and the pointer are on it")
            say(!spare.hasOtherScreen, "it isn't taken for a real one")
            viewer = screen.add(width: 1600, .init(send: { packet, _ in
                DispatchQueue.main.async { frames += 1; bytes += packet.count; if packet.count > 17 { width = Int(packet[packet.startIndex + 13]) << 8 | Int(packet[packet.startIndex + 14]) } }
            }))
        }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
        say(frames > 0 && width > 640 && bytes > 5_000, "its picture arrives: \(frames) frames, \(width) wide, \(bytes / 1000) KB")
        if let viewer { screen.remove(viewer) }
        spare.remove { DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            say(spare.id == nil && SpareDisplay.others(than: nil).count == 1 && CGMainDisplayID() == before, "and everything is as it was")
            exit(failed ? 1 : 0)
        } }
    }
    withExtendedLifetime((spare, screen)) { RunLoop.main.run() }
}

// `PromptawayChecks closed` checks when a closed Mac shows a screen and when it stops, with a pretend lid and lock. The screen flickers.
if CommandLine.arguments.dropFirst().first == "closed" {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("promptaway-closed-\(getpid())")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let hub = Hub(webFolder: folder, store: Store(folder: folder)), started = Date()
    var locks = 0, failed = false
    hub.away.pretendLock = { locks += 1 }
    hub.lid.onChange = { hub.screenMayHaveMoved() }
    hub.patience = 3
    func say(_ ok: Bool, _ text: String) { print("\(ok ? "ok     " : "FAILED ") \(text)  (\(String(format: "%.1f", -started.timeIntervalSinceNow))s)"); if !ok { failed = true } }
    func on<T>(_ work: () -> T) -> T { hub.queue.sync(execute: work) }
    func ask() -> (error: String?, answered: Bool) {
        let done = DispatchSemaphore(value: 0); var error: String?
        on { hub.prepareScreen { error = $0?.message; done.signal() } }
        let answered = done.wait(timeout: .now() + 12) == .success
        return (error, answered)
    }
    func lid(_ closed: Bool) { on { hub.lid.pretend = closed; hub.lid.update() } }
    var ends = 0, phone: UUID?
    func watch() { on { phone = hub.watch { ends += 1; if let phone { hub.unwatch(phone) } } } }
    DispatchQueue.global().async {
        on { hub.screenMayHaveMoved() }
        var answer = ask()
        say(answer.answered && answer.error == nil && hub.spare.id == nil, "with the lid open, the Mac's own screen is shown")
        watch(); lid(true)
        say(ends == 1 && locks == 0, "closing the lid makes the phone connect again")
        let before = Date(); answer = ask()
        say(answer.answered && answer.error == nil && hub.spare.id != nil, "then it gets the software display")
        say(-before.timeIntervalSinceNow > 1.5, "but only once the lid had time to lock the Mac")
        watch(); on { hub.unwatch(phone!) }; Thread.sleep(forTimeInterval: 1.5)
        answer = ask(); watch(); Thread.sleep(forTimeInterval: 4)
        say(answer.error == nil && hub.spare.id != nil && locks == 0, "a short dropout changes nothing")
        on { hub.unwatch(phone!) }; Thread.sleep(forTimeInterval: 6.5)
        say(locks == 1 && hub.spare.id == nil, "when the phone stops looking, the Mac locks and the display goes")
        answer = ask(); watch(); ends = 0
        lid(false); Thread.sleep(forTimeInterval: 2.5)
        say(answer.error == nil && locks == 2 && ends == 1 && hub.spare.id == nil, "opening the lid locks the Mac and brings its own screen back")
        say(SpareDisplay.others(than: nil).count == 1, "and only the built-in display is left")
        try? FileManager.default.removeItem(at: folder)
        exit(failed ? 1 : 0)
    }
    withExtendedLifetime(hub) { RunLoop.main.run() }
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
    b.sessions = [info(.working, at: 1)]; b.sessions[0].agents = 2
    check("so does an agent it starts", a.quiet != b.quiet)
    check("the request's text stays on the Mac", a.quiet.approvals.count == 1 && a.quiet.approvals[0].detail.isEmpty && a.quiet.approvals[0].summary.isEmpty)
}

// Working with the lid closed, and when to let the Mac sleep after all
do {
    func pause(_ battery: Int?, plugged: Bool = false, heat: ProcessInfo.ThermalState = .nominal, before: LidStatus.Pause? = nil) -> LidStatus.Pause? {
        LidStatus.pause(PowerSource(plugged: plugged, battery: battery), heat: heat, before: before)
    }
    check("a closed Mac works on battery", pause(45) == nil && pause(11) == nil)
    check("until the battery is nearly empty", pause(10) == .battery && pause(3) == .battery)
    check("an almost empty one works on power", pause(3, plugged: true) == nil && pause(3, plugged: true, before: .battery) == nil)
    check("it doesn't switch back and forth around the limit", pause(12, before: .battery) == .battery && pause(15, before: .battery) == nil)
    check("a very hot Mac may sleep, also on power", pause(90, plugged: true, heat: .critical) == .heat && pause(90, heat: .serious) == nil)
    check("and works again once it has cooled down", pause(90, heat: .serious, before: .heat) == .heat && pause(90, heat: .fair, before: .heat) == nil)
    var a = Snapshot(), b = Snapshot()
    a.battery = 50; b.battery = 49; b.lidClosed = true
    check("the battery doesn't wake a phone in a pocket", a.quiet == b.quiet && a != b)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("promptaway-lid-\(getpid())")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    check("away mode is off until someone asks", Store(folder: folder).state.away == nil)
    // Only the half that leaves macOS's switch alone: this may run on a closed Mac that must stay awake.
    let lock = folder.appendingPathComponent("lid.lock").path, claim = open(lock, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    flock(claim, LOCK_EX)
    let watcher = Process(), line = Pipe()
    watcher.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("PromptawayLid")
    watcher.arguments = [lock, "0"]
    watcher.standardInput = line
    try? watcher.run()
    usleep(200_000)
    check("the lid's guard waits while Promptaway runs", watcher.isRunning)
    try? line.fileHandleForWriting.close()
    watcher.waitUntilExit()
    check("and leaves the lid alone when a new copy took over", watcher.terminationStatus == 3)
    close(claim)
    try? FileManager.default.removeItem(at: folder)
}

// Away mode
do {
    typealias Row = Hotspot.Row
    func row(_ role: String, _ id: String = "", _ words: String = "") -> Row { Row(role: role, id: id, words: words) }
    let header = [row("AXStaticText", "wifi-header"), row("AXCheckBox", "wifi-header", "Wi-Fi")], known = [row("AXHeading", "", "Known Networks"), row("AXCheckBox", "wifi-network-Office", "Office")]
    check("the phone under its heading is chosen", Hotspot.pick(header + [row("AXHeading", "", "Personal Hotspot"), row("AXCheckBox", "x", "My iPhone")] + known) == 3)
    check("one that's named a hotspot too", Hotspot.pick(header + known + [row("AXCheckBox", "wifi-hotspot-abc", "My iPhone")]) == 4)
    check("an ordinary network never is", Hotspot.pick(header + known) == nil && Hotspot.pick(header + [row("AXHeading", "", "Personal Hotspot")] + known) == nil)
    check("an iPhone's hotspot is known by its addresses", Hotspot.isHotspot("172.20.10.4") && !Hotspot.isHotspot("172.20.1.4"))
    check("a trip survives our restart but not the Mac's", AwayMode.continues(.init(since: 100, wasClosed: true), booted: 50) && !AwayMode.continues(.init(since: 100, wasClosed: true), booted: 150))

    let custom = "Battery Power:\n Sleep On Power Button 1\n lowpowermode         1\nAC Power:\n lowpowermode         0\n"
    check("Low Power Mode is read for battery and charger", LowPower.parse(custom) == LowPower(battery: 1, charger: 0) && !LowPower.parse(custom).isOn && LowPower(battery: 1, charger: 1).isOn && !LowPower().isOn)
    check("only listed power commands get through", !PowerPermission.pmset("-a sleep 0") && !PowerPermission.pmset("-a disablesleep 1; id") && PowerPermission.commands.count == 8)
    // macOS's own checkers, on copies: a broken rule file could lock a person out of sudo.
    let copies = FileManager.default.temporaryDirectory.appendingPathComponent("promptaway-rule-\(getpid())")
    try? FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
    let ruleCopy = copies.appendingPathComponent("rule"), resetCopy = copies.appendingPathComponent("reset.plist")
    try? PowerPermission.ruleText(user: getuid()).write(to: ruleCopy, atomically: true, encoding: .utf8)
    try? PowerPermission.resetText.write(to: resetCopy, atomically: true, encoding: .utf8)
    check("the rule is valid", PowerPermission.run("/usr/sbin/visudo", ["-cf", ruleCopy.path], limit: 10).ok)
    check("so is the job that resets it", PowerPermission.run("/usr/bin/plutil", ["-lint", resetCopy.path], limit: 10).ok)
    check("and the script that adds both", PowerPermission.run("/bin/sh", ["-n", "-c", PowerPermission.installScript(user: getuid())], limit: 10).ok)
    try? FileManager.default.removeItem(at: copies)

    var watch = StressWatch(), busy = Health(), hot = Health(), calm = Health()
    busy.cpu = 97; hot.heat = 2; calm.cpu = 80
    let start = Date()
    check("a busy moment isn't worth a notification", watch.look(busy, at: start).isEmpty && watch.look(busy, at: start + 60).isEmpty)
    check("two busy minutes are", watch.look(busy, at: start + 121) == [.cpu])
    check("it's said once", watch.look(busy, at: start + 600).isEmpty && watch.look(calm, at: start + 630).isEmpty && watch.look(busy, at: start + 900).isEmpty)
    calm.cpu = 20
    check("and again after it was calm", watch.look(calm, at: start + 1000).isEmpty && watch.look(busy, at: start + 1010).isEmpty && watch.look(busy, at: start + 1140) == [.cpu])
    check("macOS slowing down for heat is said at once", watch.look(hot, at: start + 1200) == [.heat])
    var full = Health(); full.memory = 93; full.largest = [.init(name: "node", cpu: 0, memory: 3_221_225_472)]
    check("the notice names the program", Stress.memory.notice(full).text == "93% is in use. node is using the most, 3.0 GB.")
    var here = Snapshot(), trip = Snapshot()
    trip.away.on = true
    check("a phone in a pocket hears of a trip", here.quiet != trip.quiet)
    here.away.on = true; here.notices = [Notice(id: "1", kind: "heat", title: "Hot", text: "", at: 0)]
    check("and of a hot Mac", here.quiet != trip.quiet)

    let meter = HealthMeter(), wait = DispatchSemaphore(value: 0)
    var now = Health()
    meter.read { now = $0; wait.signal() }
    wait.wait()
    check("this Mac's health can be read", now.memoryTotal > 0 && now.memory > 5 && now.memory <= 100 && (0...100).contains(now.cpu) && !now.largest.isEmpty)
    print("        cpu \(now.cpu)%, memory \(now.memory)%, swap \(Stress.size(now.swap)), pressure \(now.pressure), \(now.temperature.map { "\($0) °C" } ?? "no temperature"), heat \(now.heat), most \(now.busiest.first?.name ?? "-")")
}

// When a run of work is over
do {
    var run = Run.follow(nil, busy: false, now: 1, outcome: nil)
    check("an idle session has no run", run == nil)
    run = Run.follow(run, busy: true, now: 10, outcome: nil)
    run = Run.follow(run, busy: false, now: 20, outcome: "done")
    check("a pause isn't the end", run?.finishedAt == nil && run?.startedAt == 10)
    run = Run.follow(run, busy: true, now: 21, outcome: nil)
    run = Run.follow(run, busy: false, now: 30, outcome: "done")
    run = Run.follow(run, busy: false, now: 32.5, outcome: "done")
    check("staying quiet is, from when it went quiet", run == Run(startedAt: 10, quietSince: 30, finishedAt: 30, outcome: "done"))
    check("it ends only once", Run.follow(run, busy: false, now: 90, outcome: "failed") == run)
    check("the next prompt starts a new one", Run.follow(run, busy: true, now: 99, outcome: nil) == Run(startedAt: 99))
    var session = SessionInfo(id: "s", title: "T", project: "p", path: "/p", status: .idle, promptMode: .direct, startedFromPhone: false, updatedAt: 0)
    check("idle is over", !session.isBusy)
    session.agents = 1; check("an agent still working isn't", session.isBusy); session.agents = 0
    session.queue = [QueuedPrompt(id: "q", text: "x")]; check("nor a prompt about to go", session.isBusy)
    session.queue[0].held = "Stopped"; check("a held one waits for the person", !session.isBusy)
}

// The recap says only what's certain
do {
    func call(_ id: String, _ name: String, _ input: [String: Any], _ result: String, failed: Bool = false) -> [TranscriptItem] {
        Transcript.parse(line(["type": "assistant", "uuid": "c" + id, "message": ["content": [["type": "tool_use", "id": id, "name": name, "input": input]]]]))
            + user([["type": "tool_result", "tool_use_id": id, "content": result, "is_error": failed]])
    }
    func says(_ text: String) -> [TranscriptItem] { Transcript.parse(line(["type": "assistant", "uuid": "z", "message": ["content": text]])) }
    func recap(_ items: [TranscriptItem]) -> Recap { Recap(items, cwd: "/w/app", seconds: 60, outcome: "done") }
    func tests(_ command: String, _ result: String = "ok", failed: Bool = false) -> String? { recap(call("1", "Bash", ["command": command], result, failed: failed)).tests?.result }

    let all = recap(call("1", "Edit", ["file_path": "/w/app/src/a.ts"], "ok") + call("2", "Edit", ["file_path": "/w/app/src/a.ts"], "ok")
        + call("3", "Write", ["file_path": "/w/app/no.ts"], "refused", failed: true) + call("4", "Write", ["file_path": "/other/b.ts"], "ok")
        + call("5", "Bash", ["command": "npm test"], "ok") + call("6", "Agent", ["prompt": "look"], "ok") + says("All done.\n\n**Shall I open a pull request?**"))
    check("changed files are listed once, refused ones never", all.files == ["src/a.ts", "/other/b.ts"])
    check("its question is found", all.question == "Shall I open a pull request?")
    check("agents are counted, tests recognised", all.agents == 1 && all.tests == .init(command: "npm test", result: "passed", editsAfter: false))
    check("only the question itself", recap(says("Both are done, see v1.2. The tests passed. Shall I commit this?")).question == "Shall I commit this?")
    check("no question when it only reports", recap(says("Why did it fail?\nThe date was wrong.")).question == nil)
    check("edits after the tests are noticed", recap(call("1", "Bash", ["command": "pytest"], "ok") + call("2", "Edit", ["file_path": "/w/app/x"], "ok")).tests?.editsAfter == true)
    check("tests that failed", tests("cd app && npm run test:unit 2>&1", "Exit code 1\nnope", failed: true) == "failed")
    check("a pipe hides how tests ended", tests("npm test 2>&1 | tail -5") == "unclear" && tests("npm test || true") == "unclear" && tests("npm test; echo hi") == "unclear")
    check("so does a line after them", tests("npm test\necho finished") == "unclear")
    check("a refused or background run proves nothing", tests("npm test", "The user denied this", failed: true) == "unclear" && tests("npm test", "Command running in background with ID: b1") == "unclear")
    check("a failed build isn't a failed test", tests("npm run build && npm test", "Exit code 2", failed: true) == "unclear" && tests("npm run build && npm test") == "passed")
    check("tests are recognised", ["swift test", "CI=1 npx vitest run", "python3 -m pytest -q", "./gradlew :app:testDebugUnitTest", "bench --site a run-tests", "go test ./...", "vendor/bin/phpunit"].allSatisfy { tests($0) == "passed" })
    check("things that only look like tests aren't", ["cat test.txt", "npm install jest", "grep -r pytest .", "git commit -m 'npm test'", "ls tests", "npm run build"].allSatisfy { tests($0) == nil })
    func at(_ second: Int, _ kind: String, _ id: String) -> TranscriptItem { TranscriptItem(id: id, kind: kind, text: "", time: Recap.stamp(1_766_570_400 + Double(second))) }
    let old = [at(0, "user", "old"), at(1, "tool", "t0"), at(18, "assistant", "a0")]
    func from(_ items: [TranscriptItem]) -> [String] { Recap.since(Recap.stamp(1_766_570_417), old + items).map(\.id) }
    check("a run starts at its prompt", from([at(23, "user", "new"), at(25, "tool", "t1")]) == ["new", "t1"])
    let late = [at(0, "user", "old"), at(1, "tool", "t0"), at(10, "user", "new"), at(12, "tool", "t1"), at(30, "tool", "t2"), at(31, "user", "more"), at(33, "tool", "t3")]
    check("also when we joined after it began", Recap.since(Recap.stamp(1_766_570_425), late).map(\.id) == ["new", "t1", "t2", "more", "t3"])
    check("times are read back", Recap.time(Recap.stamp(1_766_570_400.5)) == 1_766_570_400.5)
    check("times compare as text", Recap.stamp(1_766_570_400.5) == "2025-12-24T10:00:00.500Z")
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

// Model, effort, mode and agents
let offers: [[String: Any]] = [
    ["value": "default", "resolvedModel": "big-2[1m]", "displayName": "Default (recommended)", "description": "Big 2 · For hard work", "supportedEffortLevels": ["low", "high", "max"], "supportsAutoMode": true],
    ["value": "big", "resolvedModel": "big-2[1m]", "displayName": "Big 2", "description": "For hard work", "supportedEffortLevels": ["low", "high"], "supportsAutoMode": true],
    ["value": "small", "resolvedModel": "small-1", "displayName": "Small 1", "description": "Quick", "overflow": true]]
var setup = Setup()
setup.learn(models: offers, agents: [["name": "kit:kit-design", "description": "Looks at design. Then more."], ["name": "Explore", "description": "Searches"]])
setup.apply(["model": "big-2", "effort": "high"]); setup.setMode("manual")
check("models are named and listed once", setup.models.map(\.name) == ["Big 2", "Small 1"] && setup.models[0].detail == "Default. For hard work" && setup.models[1].older)
check("the current model is recognised", setup.model == "default" && setup.effort == "high" && setup.mode == "default")
check("agents are readable, plugins last", setup.agents.map(\.name) == ["Explore", "Kit design"] && setup.agents[1].detail == "Looks at design.")
check("a model without effort or auto", setup.with(.init(model: "small", mode: "auto")).effort == nil && setup.with(.init(model: "small", mode: "auto")).mode == "default")
check("only what's offered can be picked", setup.problem(with: .init(model: "huge")) != nil && setup.problem(with: .init(effort: "xhigh")) != nil && setup.problem(with: .init(model: "small", effort: "low")) != nil
      && setup.problem(with: .init(model: "small", mode: "auto")) != nil && setup.problem(with: .init(model: "default", effort: "max", mode: "auto")) == nil)
check("permissions can't be switched off", setup.problem(with: .init(mode: "bypassPermissions")) != nil && !setup.modes.contains { $0.id == "bypassPermissions" })
setup.setMode("bypassPermissions")
check("but the phone sees it when the Mac did", setup.modes.last?.id == "bypassPermissions" && setup.picks.mode == nil)

setup.learn(commands: [["name": "raise-pr", "description": "Opens a pull request. Then more. (user)", "argumentHint": "[branch]"], ["name": "kit:demo", "description": "(kit) Records a demo", "aliases": ["demo"]],
                       ["name": "clear", "description": "x"], ["name": "__inner", "description": "x"], ["description": "no name"]])
check("skills are readable, and Mac-only commands are left out", setup.commands.map(\.name) == ["raise-pr", "kit:demo"] && setup.commands.map(\.detail) == ["Opens a pull request.", "Records a demo"] && setup.commands[0].hint == "[branch]")

let noon = Date(timeIntervalSince1970: 1_800_000_000)
let usage = Usage(["rate_limits": ["meter": ["warning": 75, "critical": 90], "limits": [
    ["kind": "session", "group": "session", "percent": 28, "resets_at": "2027-01-15T10:00:00+00:00"], ["kind": "weekly_all", "group": "weekly", "percent": 80],
    ["kind": "weekly_scoped", "group": "weekly", "percent": 95.5, "scope": ["model": ["display_name": "Big"]]], ["kind": "session", "percent": 50, "resets_at": "2020-01-01T00:00:00.123456+00:00"]]],
    "behaviors": ["day": ["recommendations": [["title": "Do less", "pct": 40]], "skills": [["name": "a", "pct": 1], ["name": "b", "pct": 9]]], "week": ["behaviors": [["key": "cron", "pct": 7], ["key": "new", "pct": 9]]]]],
    account: ["email": "e", "subscriptionType": "Max", "secret": "no"], now: noon)
check("limits are named and rated", usage.limits.map(\.name) == ["Session (5 hours)", "Weekly (7 days)", "Weekly Big", "Session (5 hours)"] && usage.limits.map(\.level) == ["normal", "high", "full", "normal"])
check("a limit that has reset starts at zero", usage.limits[0].resetsAt == 1_800_007_200 && usage.limits[3].percent == 0 && usage.limits[3].resetsAt == nil)
check("only account details meant to be seen", usage.account.map(\.name) == ["Email", "Plan"])
check("what used the plan", usage.day?.tips.first?.name == "Do less" && usage.day?.groups.first?.items.map(\.name) == ["/b", "/a"] && usage.week?.tips.map(\.percent) == [7])
let older = Usage(["rate_limits": ["five_hour": ["utilization": 12]]], account: [:]), none = Usage(["rate_limits_available": false], account: [:])
check("older and missing limits", older.limits.map(\.percent) == [12] && older.note == nil && none.limits.isEmpty && none.note != nil)

var runs: [AgentRun] = []
func task(_ kind: String, _ id: String, _ more: [String: Any]) -> Bool { AgentRun.follow(["subtype": kind, "task_id": id].merging(more) { $1 }, &runs, now: 5) }
_ = task("task_started", "a", ["task_type": "local_agent", "subagent_type": "Explore", "description": "Look around"])
_ = task("task_started", "b", ["task_type": "local_agent", "description": "Wait", "is_backgrounded": true])
check("commands aren't agents", !task("task_started", "c", ["task_type": "local_bash"]) && runs.map(\.name) == ["Explore", "Agent"])
_ = task("task_progress", "a", ["description": "Reading x", "usage": ["tool_uses": 3]])
check("an agent's latest step", runs[0].doing == "Reading x" && runs[0].steps == 3)
check("a stopped turn ends its agents, not background ones", AgentRun.settle(&runs) && runs.map(\.state) == ["stopped", "working"])
check("an agent finishes once", task("task_notification", "b", ["status": "completed"]) && !task("task_updated", "b", ["patch": ["status": "completed"]]) && runs[1].state == "done")
for n in 0..<9 { _ = task("task_started", "n\(n)", ["task_type": "local_agent"]); _ = task("task_notification", "n\(n)", ["status": "failed"]) }
check("only the last few finished agents stay", runs.count == 6)

do {
    let work = DispatchQueue(label: "checks.stream")
    var sent: [[String: Any]] = [], heard = 0, outcome: Result<Void, HubError>?
    let stream = ClaudeStream(queue: work, write: { sent.append($0) }, onEvent: { if case .setup = $0 { heard += 1 } })
    func say(_ row: [String: Any]) { stream.received(line(row) + Data([10])) }
    func reply(_ kind: String, _ more: [String: Any]) { say(["type": "control_response", "response": ["subtype": kind, "request_id": sent.last?["request_id"] ?? ""].merging(more) { $1 }]) }
    work.sync {
        say(["type": "bridge_hello", "working": false])
        check("a session from before this feature says what to do", stream.setup.note?.contains("Reload Window") == true && heard == 1)
        say(["type": "bridge_setup", "models": offers, "agents": [], "mode": "plan"])
        reply("success", ["response": ["applied": ["model": "small-1"]]])
        check("a connected session is known", stream.setup.model == "small" && stream.setup.mode == "plan" && stream.setup.note == nil && heard == 2)
        say(["type": "system", "subtype": "status", "permissionMode": "acceptEdits"])
        check("a mode changed on the Mac is noticed", stream.setup.mode == "acceptEdits" && heard == 3)
        say(["type": "system", "subtype": "commands_changed", "commands": [["name": "new-skill"]]])
        check("a new skill is noticed", stream.setup.commands.map(\.name) == ["new-skill"] && heard == 4)
        stream.change(.init(model: "default", effort: "low")) { outcome = $0 }
        reply("success", [:])
        check("changes go one at a time", (sent.last?["request"] as? [String: Any])?["subtype"] as? String == "apply_flag_settings" && outcome == nil)
        reply("error", ["error": "no"]); reply("success", ["response": ["applied": ["model": "big-2[1m]"]]])
        if case .failure? = outcome { check("a refusal is reported with the real state", stream.setup.model == "default") } else { check("a refusal is reported with the real state", false) }
        outcome = nil
        stream.change(.init(mode: "auto")) { outcome = $0 }
        stream.ended()
        if case .failure? = outcome {} else { check("a closed session doesn't leave the phone waiting", false) }
    }
}

// Listing
let listing = #"[{"sessionId":"4B2D7C1E-0000-4000-8000-000000000001","cwd":"/a","status":"busy","pid":7},{"sessionId":"../x","cwd":"/b"},{"cwd":"/c"}]"#
check("listing keeps valid rows only", ClaudeCLI.parseList(Data(listing.utf8))?.map(\.pid) == [7])
check("bad listing is an error, not an empty list", ClaudeCLI.parseList(Data("oops".utf8)) == nil)
let old = URL(fileURLWithPath: "/old/claude"), new = URL(fileURLWithPath: "/new/claude")
let numbers: [URL: [Int]] = [old: [2, 1, 119], new: [2, 1, 274]]
func ranked(_ copies: [URL], _ lists: (URL) -> Bool) -> [URL] { ClaudeCLI.rank(copies, version: { numbers[$0] ?? [] }, lists: lists).copies }
check("the newest copy wins, wherever it is", ranked([old, new]) { _ in true } == [new, old] && ranked([new, old]) { _ in true } == [new, old])
check("a copy that can't list is skipped, even if it's newer", ranked([old, new]) { $0 == old } == [old])
check("equal versions keep the terminal's order", ClaudeCLI.rank([old, new], version: { _ in [2, 1, 9] }, lists: { _ in true }).copies == [old, new])
check("only old copies are reported", ClaudeCLI.rank([old, new], version: { numbers[$0] ?? [] }, lists: { _ in false }) == ([old], true))
check("no copy isn't called old", ClaudeCLI.rank([], version: { _ in [] }, lists: { _ in true }) == ([], false))
let someHome = FileManager.default.temporaryDirectory.appendingPathComponent("pa-editors-\(UUID().uuidString)")
func extensionCopy(_ version: String) -> URL { someHome.appendingPathComponent(".vscode/extensions/anthropic.claude-code-\(version)-darwin-arm64/resources/native-binary/claude") }
for version in ["2.1.99", "2.1.357"] {
    try? FileManager.default.createDirectory(at: extensionCopy(version).deletingLastPathComponent(), withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: extensionCopy(version).path, contents: Data(), attributes: [.posixPermissions: 0o755])
}
check("the newest extension's copy is found", ClaudeCLI.inEditors(home: someHome).map(\.path) == [extensionCopy("2.1.357").path])
try? FileManager.default.removeItem(at: extensionCopy("2.1.357"))
check("and another one once an update removed it", ClaudeCLI.inEditors(home: someHome).map(\.path) == [extensionCopy("2.1.99").path])
try? FileManager.default.removeItem(at: someHome)
check("versions compare as numbers", ClaudeCLI.version("2.1.99 (Claude Code)").lexicographicallyPrecedes(ClaudeCLI.version("anthropic.claude-code-2.1.357-darwin-arm64")) && ClaudeCLI.version("none") == [])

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

// Files from a phone
do {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("promptaway-files-\(getpid())"), files = Files(home)
    defer { try? FileManager.default.removeItem(at: home) }
    func kind(_ name: String, _ data: Data) -> Attached? { if case .success(let one) = Files.look(id: "x", name: name, data) { one } else { nil } }
    func why(_ name: String, _ data: Data) -> String { if case .failure(let error) = Files.look(id: "x", name: name, data) { error.message } else { "" } }
    let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!, csv = Data("item,price\ncafé,3".utf8)
    check("a photo is known by what's inside", kind("x.txt", png)?.kind == .photo && kind("x.txt", png)?.media == "image/png")
    check("a CSV is text, also in Excel's older encoding", kind("a.csv", csv)?.kind == .text && Files.text(Data([0x63, 0x61, 0x66, 0xe9])) == "café" && Files.text(Data([0xff, 0xfe, 0x61, 0])) == "a")
    check("Excel, broken and empty files are refused with a reason", why("a.xlsx", Data([0x50, 0x4b, 3, 4, 0, 0])).contains("CSV or PDF") && why("a.png", png.prefix(20)).contains("can’t be read") && why("a.pdf", Data("%PDF-1.4 junk".utf8)).contains("can’t be read") && why("a", Data()).contains("empty"))
    check("a big table isn't put in the conversation", kind("a.csv", Data(repeating: 65, count: 100_001))?.large == true && kind("a.csv", csv)?.large == false)
    check("names can't leave the folder or the tag", Files.clean("../../a\"b>.csv") == "_.._.._a_b_.csv" || !Files.clean("../../a\"b>.csv").contains("/"))
    check("long names keep their ending", Files.clean(String(repeating: "ą", count: 200) + ".csv").hasSuffix(".csv") && Files.clean(String(repeating: "ą", count: 200) + ".csv").utf8.count <= 120)
    let id = UUID().uuidString, big = UUID().uuidString
    _ = files.add(id: id, name: "a.csv", csv); _ = files.add(id: id, name: "other.csv", Data("other".utf8)); _ = files.add(id: big, name: "big.csv", Data(repeating: 65, count: 200_000))
    let kept = files.find(id), large = files.find(big)
    check("a repeated upload changes nothing", kept?.name == "a.csv" && kept?.size == csv.count)
    check("only this user can read them", ((try? FileManager.default.attributesOfItem(atPath: home.path))?[.posixPermissions] as? Int) == 0o700)
    check("no path can stand in for an id", files.find("../state") == nil)
    if let kept, let large, let parts = files.content("Add it up", [kept, large]) {
        check("Claude gets them as VS Code sends them, then the text", parts.map { $0["type"] as? String } == ["document", "text", "text"] && parts[0]["title"] as? String == "a.csv" && (parts[0]["source"] as? [String: String])?["data"] == "item,price\ncafé,3" && parts[2]["text"] as? String == "Add it up")
        let row = try! JSONSerialization.data(withJSONObject: ["type": "user", "uuid": "u", "message": ["role": "user", "content": parts]])
        check("the chat names them", Transcript.parse(row).map(\.text) == ["a.csv attached", "big.csv attached", "Add it up"])
        // A photo makes one line of many megabytes.
        let url = home.appendingPathComponent("talk.jsonl")
        let short = Data(#"{"type":"user","uuid":"s","message":{"role":"user","content":"first"}}"#.utf8) + [10], last = Data(#"{"type":"user","uuid":"l","message":{"role":"user","content":"last"}}"#.utf8) + [10]
        let photo = try! JSONSerialization.data(withJSONObject: ["type": "user", "uuid": "p", "message": ["role": "user", "content": [["type": "image", "source": ["data": String(repeating: "A", count: 27_000_000)]]]]]) + [10]
        try! (short + photo + last).write(to: url)
        let start = Date(), items = Transcript.tail(url)
        check("a huge photo doesn't hide earlier messages", items.map(\.text) == ["first", "Image attached", "last"])
        print("        read in \(Int(-start.timeIntervalSinceNow * 1000)) ms")
    } else { check("files are kept", false) }
    files.remove(id); check("and gone once sent", files.find(id) == nil && files.content("", [kept!]) == nil)
    func ask(_ path: String, _ size: Int) -> Data { Data("POST \(path) HTTP/1.1\r\nContent-Length: \(size)\r\n\r\n".utf8) }
    let limit: (Request) -> Int = { $0.path.hasPrefix("/api/files/") ? Files.mostBytes : 1 << 20 }
    func fits(_ data: Data) -> Bool { if case .incomplete = Request.parse(data, limit: limit) { true } else { false } }
    check("only files may be large", fits(ask("/api/files/x", 5 << 20)) && !fits(ask("/api/files/x", 21 << 20)) && !fits(ask("/api/pair", 5 << 20)))
}
func picture(_ paint: (Int, Int) -> UInt8) -> CVPixelBuffer {
    var made: CVPixelBuffer?
    CVPixelBufferCreate(nil, 1972, 1282, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &made)
    let buffer = made!
    CVPixelBufferLockBaseAddress(buffer, [])
    let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!, row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
    for y in 0..<1282 { for x in 0..<1972 { base.storeBytes(of: paint(x, y), toByteOffset: y * row + x, as: UInt8.self) } }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    return buffer
}
let blank = picture { (_: Int, _: Int) -> UInt8 in 30 }
let same = picture { (_: Int, _: Int) -> UInt8 in 30 }
let typed = picture { (x: Int, y: Int) -> UInt8 in
    let inLine = y >= 600 && y < 624 && x > 200 && x < 900
    return inLine && x % 3 == 0 ? 200 : 30
}
let opened = picture { (x: Int, y: Int) -> UInt8 in
    let inside = x > 300 && x < 1500 && y > 200 && y < 1000
    return inside ? 230 : 30
}
func page(_ shift: Int) -> CVPixelBuffer {
    picture { (x: Int, y: Int) -> UInt8 in
        let line = (y + shift) / 14
        let ink = line % 2 == 0 && (x * 31 + line * 17) % 5 < 2
        return ink ? 40 : 230
    }
}
check("a picture equal to the last one hasn't changed", ScreenShare.changed(blank, same) == 0)
check("a typed line of text is a small change", ScreenShare.changed(blank, typed) < 0.04)
check("an opening window is a big one", ScreenShare.changed(blank, opened) > 0.3)
check("so is a page of text that scrolls", ScreenShare.changed(page(0), page(9)) > 0.04)

// One window instead of the whole screen, on a made-up desktop
do {
    let inner = OneWindow.Area(w: 932, h: 352, px: 2184), cover = OneWindow.Area(w: 475, h: 375, px: 1080), tall = OneWindow.Area(w: 932, h: 704, px: 2184)
    let free = CGRect(x: 0, y: 33, width: 1470, height: 838)
    for (name, area) in [("unfolded", inner), ("cover", cover), ("without controls", tall)] {
        let f = OneWindow.fit(area, in: free)
        check("a window fits the picture, \(name)", abs(f.width / f.height - area.w / area.h) < 0.02 && free.contains(f) && f.maxX == free.maxX)
        check("and its text stays readable, \(name)", area.w / f.width > 0.65 && f.width >= 640 && f.height >= 479)
    }
    check("a tiny screen still gives a usable size", OneWindow.fit(inner, in: CGRect(x: 0, y: 25, width: 1024, height: 640)).height >= 360)

    let code = OneWindow.apps[0], chrome = OneWindow.apps[1]
    check("a VS Code window is known by its folder", OneWindow.names("● main.swift — garden", code) == ("garden", "main.swift"))
    check("or by whatever its title says", OneWindow.names("Welcome", code) == ("Welcome", "") && OneWindow.names("", code) == ("VS Code", ""))
    check("Chrome's own name is left out", OneWindow.names("News - Today - Google Chrome - Work", chrome) == ("News - Today", ""))

    let home = folder.appendingPathComponent("windows")
    try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    let saved = home.appendingPathComponent("window.json")
    let desk = TestDesktop(), input = InputControl(), phone = UUID()
    var target: ScreenShare.Target?, heard: [[String: Any]] = []
    let guarding = NSLock()
    func made(_ desktop: TestDesktop) -> OneWindow { OneWindow(desktop: desktop, folder: home, input: input, patience: 0.2) { target = $0 } }
    let one = made(desk)
    func show(_ id: Int, _ area: OneWindow.Area = inner) { one.handle(["t": "show", "window": id, "w": area.w, "h": area.h, "px": area.px], from: phone); one.settle() }
    func at(_ id: CGWindowID) -> CGRect { desk.windows().first { $0.id == id }!.frame }
    func view() -> [String: Any] { guarding.lock(); defer { guarding.unlock() }; return heard.last { $0["view"] != nil }?["view"] as? [String: Any] ?? [:] }
    func said() -> String { guarding.lock(); defer { guarding.unlock() }; return heard.last?["notice"] as? String ?? "" }
    func look() { one.noticed(after: 0.01); Thread.sleep(forTimeInterval: 0.08); one.settle() }
    one.join(phone) { row in guarding.lock(); heard.append(row); guarding.unlock() }
    one.settle()

    let apps = heard.first?["apps"] as? [[String: Any]] ?? []
    let windows = apps.map { $0["windows"] as? [[String: Any]] ?? [] }
    check("only VS Code and Chrome are offered", apps.compactMap { $0["id"] as? String } == ["code", "chrome"])
    check("with their real windows, and what's minimised", windows.map(\.count) == [3, 1] && windows[0].last?["state"] as? String == "Minimised" && windows[0][0]["title"] as? String == "weather-app")

    let before = at(11), second = at(12)
    show(11)
    check("a chosen window gets the shape of the phone's picture", at(11) == OneWindow.fit(inner, in: desk.free) && target?.rect == at(11) && target?.px == 2184)
    check("the app's other windows aren't in the picture", target?.hide.isSuperset(of: [12]) == true && target?.pid == 100)
    check("the phone hears which one it is", view()["window"] as? Int == 11 && view()["title"] as? String == "weather-app" && view()["problem"] == nil)
    check("its old size is kept, without its title", (try? String(contentsOf: saved, encoding: .utf8)).map { $0.contains("old") && !$0.contains("weather") } == true)
    check("taps count from its corner", InputControl.place(0.5, 0, in: input.view!) == CGPoint(x: at(11).minX + (at(11).width - 1) / 2, y: at(11).minY))
    check("and the pointer stays in it", InputControl.keep(.zero, in: input.view!) == at(11).origin)

    show(11, cover)
    check("folding gives it a new shape", at(11) == OneWindow.fit(cover, in: desk.free) && target?.px == 1080)
    show(12)
    check("switching puts the first one back", at(11) == before && at(12) != second && target?.id == 12)

    // What a person at the Mac may do meanwhile
    desk.change(12) { $0.raw.frame.origin = CGPoint(x: 10, y: 50) }; look()
    check("a moved window is followed", target?.rect.origin == CGPoint(x: 10, y: 50) && input.view?.origin == CGPoint(x: 10, y: 50))
    desk.change(12) { $0.raw.title = "notes.md — garden-planner" }; look()
    check("so is its title", view()["detail"] as? String == "notes.md")
    desk.add(RawWindow(id: 50, pid: 100, layer: 101, frame: CGRect(x: at(12).maxX - 40, y: 100, width: 220, height: 200))); look()
    check("a menu that sticks out is in the picture", target?.rect.maxX == at(12).maxX + 180)
    desk.remove(50); look()
    check("and then it's the window again", target?.rect == at(12))
    desk.change(12) { $0.state = .minimised; $0.raw.onScreen = false }; look()
    check("a minimised one is said to be", (view()["problem"] as? String)?.contains("minimised") == true)
    check("and nothing is typed anywhere else", input.gate?("key", nil) == false)
    show(12)
    check("choosing it again opens it", view()["problem"] == nil && desk.windows().first { $0.id == 12 }?.onScreen == true)
    desk.change(12) { $0.state = .away; $0.raw.onScreen = false }; look()
    check("so is another desktop", (view()["problem"] as? String)?.contains("another desktop") == true)
    desk.change(12) { $0.state = .open; $0.raw.onScreen = true }; look()
    check("back by itself, it's shown again", view()["problem"] == nil)

    desk.setFront(900); Thread.sleep(forTimeInterval: 1.1)
    check("typing brings the window forward first", input.gate?("key", nil) == true && desk.isInFront(100))
    desk.add(RawWindow(id: 60, pid: 900, layer: 3, frame: CGRect(x: 0, y: 40, width: 300, height: 300)))
    check("a click under another app's floating window isn't made", input.gate?("click", CGPoint(x: 100, y: 100)) == false && said().contains("covers"))
    check("but one beside it is", input.gate?("click", CGPoint(x: 600, y: 300)) == true)
    desk.remove(60)

    show(0)
    check("the whole screen again, and the window as it was", target == nil && input.view == nil && at(12) == second && !FileManager.default.fileExists(atPath: saved.path))
    show(21)
    check("Chrome works the same", target?.pid == 200 && view()["title"] as? String == "Weather in Tallinn")
    desk.change(21) { $0.raw.frame.size = CGSize(width: 900, height: 700) }
    show(0)
    check("a size someone chose since is left alone", at(21).size == CGSize(width: 900, height: 700))

    // When something can't be done
    show(77); check("a window that's gone", said() == "That window was closed on your Mac." && target == nil)
    show(14); check("a helper can't be asked for", target == nil)
    show(90); check("nor another app", target == nil)
    desk.change(13) { $0.state = .away }
    show(13); check("one that stays on another desktop", said().contains("another desktop") && target == nil)
    desk.change(11) { $0.fixed = true }
    show(11); check("one that can't be resized is still shown", target?.rect == before && said().contains("as it is"))
    desk.change(11) { $0.fixed = false; $0.full = true; $0.raw.frame = desk.screen }
    show(0); show(11); check("a full screen one keeps its size", target?.rect == desk.screen && said().contains("full screen"))
    desk.change(11) { $0.full = false; $0.raw.frame = before }
    show(0); desk.isLocked = true
    show(11); check("a locked Mac says so", target == nil && said().contains("locked")); desk.isLocked = false
    desk.running = ["com.microsoft.VSCode"]
    one.handle(["t": "windows"], from: phone); one.settle()
    check("an app that isn't open says so", ((heard.last?["apps"] as? [[String: Any]])?.last?["note"] as? String) == "Chrome isn’t open on your Mac.")

    // The phone goes away, and Promptaway stops
    show(11); one.leave(phone); one.settle()
    check("a short break keeps the window", at(11) != before)
    Thread.sleep(forTimeInterval: 0.35); one.settle()
    check("a longer one puts it back", at(11) == before && target == nil)
    one.join(phone) { _ in }; show(11)
    let again = made(desk); again.settle()
    check("after a crash the old size comes back", at(11) == before && !FileManager.default.fileExists(atPath: saved.path))
    show(0); show(11); desk.remove(11); look()
    check("a closed window is said to be, and forgotten", !FileManager.default.fileExists(atPath: saved.path))
    show(12); one.close()
    check("quitting puts it back too", at(12) == second)
    check("a window's picture has its shape", ScreenShare.pixels(.init(id: 1, pid: 1, rect: CGRect(x: 0, y: 0, width: 1271, height: 480), px: 2184, hide: [])) == (2184, 824))
    try? FileManager.default.removeItem(at: folder)
}

print(failures == 0 ? "All \(total) checks passed" : "\(failures) of \(total) checks failed")
exit(failures == 0 ? 0 : 1)
