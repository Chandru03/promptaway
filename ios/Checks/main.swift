// Checks the iPhone app's logic on the Mac, without a phone or a simulator. Run with scripts/ios_checks.sh.
import Foundation

setvbuf(stdout, nil, _IONBF, 0)
var count = 0, failures = 0
func check(_ name: String, _ ok: Bool) { count += 1; if !ok { failures += 1; print("FAILED  \(name)") } }
func said(_ id: String, _ text: String) -> Item { Item(id: id, kind: "assistant", text: text) }
func ids(_ talk: Conversation) -> [String] { talk.rows.map(\.id) }
func plain(_ spans: [Span]) -> String { spans.map(\.text).joined() }

// Pairing links
check("link", PairLink.parse(" http://100.101.1.2:4587/pair#pair=abcdefgh1 ") == PairLink(host: "100.101.1.2", port: 4587, code: "abcdefgh1"))
check("link from the browser", PairLink.parse("promptaway://pair?link=http%3A%2F%2F192.168.1.5%3A4587%2Fpair%23pair%3Dabcdefgh1")?.host == "192.168.1.5")
check("Tailscale name", PairLink.parse("http://mac.tail1.ts.net:4587/pair#pair=abcdefgh1")?.host == "mac.tail1.ts.net")
for bad in ["http://8.8.8.8:4587/pair#pair=abcdefgh1", "http://ts.net.evil.example/pair#pair=abcdefgh1", "http://010.1.1.1:4587/pair#pair=abcdefgh1", "http://a@8.8.8.8/pair#pair=abcdefgh1",
            "https://example.com", "https://192.168.1.5:4587/pair#pair=abcdefgh1", "http://192.168.1.5:4587/pair", "http://192.168.1.5:4587/pair#pair=short", ""] {
    check("refused: \(bad)", PairLink.parse(bad) == nil)
}
check("Tailscale range", PairLink.isTailscale("100.64.0.1") && !PairLink.isTailscale("100.128.0.1") && !PairLink.isTailscale("100.63.0.1"))
check("local range", PairLink.isLocalNetwork("172.31.0.1") && !PairLink.isLocalNetwork("172.32.0.1") && !PairLink.isLocalNetwork("100.101.1.2"))
check("not addresses", !PairLink.isPrivate("300.1.1.1") && !PairLink.isPrivate("1.2.3") && !PairLink.isPrivate("localhost.evil") && !PairLink.isPrivate("10.1.1.1.evil"))

// Conversation
var talk = Conversation().drafted(reset: true, "").drafted(reset: false, "Hello wor")
check("live text shows", talk.isWriting)
talk = talk.added([said("1", "Hello world")])
check("saved message replaces live text", ids(talk) == ["1"])
talk = talk.drafted(reset: false, "ld")
check("late live text is dropped", ids(talk) == ["1"])
talk = talk.drafted(reset: true, "").drafted(reset: false, "Next")
check("next live text shows", ids(talk) == ["1", "draft"])
check("late draft of a saved message is hidden", !Conversation().added([said("1", "Hello world")]).drafted(reset: true, "Hello world").isWriting)
let merged = Conversation().added([said("2", "b"), said("3", "c")]).loaded([said("1", "a"), said("2", "b")])
check("loading keeps live messages once and in order", ids(merged) == ["1", "2", "3"] && merged.added([said("3", "c")]).rows.count == 3)
func at(_ n: Int) -> Item { Item(id: "\(n)", kind: "assistant", text: "m\(n)", time: String(format: "2026-01-01T00:%02d:00.000Z", n)) }
let back = Conversation().loaded((1...5).map(at)).loaded((4...8).map(at))
check("coming back keeps older messages above", ids(back) == (1...8).map(String.init))
check("live messages stay below", ids(Conversation().loaded((1...5).map(at)).added([at(9)]).loaded((4...8).map(at))) == (1...9).map(String.init))
check("after a long time away, no gap and no old messages at the end", ids(Conversation().loaded((1...3).map(at)).added([at(30)]).loaded((20...29).map(at))) == (20...30).map(String.init))
let before = Conversation().added([Item(id: "t", kind: "tool", text: "ls", tool: "Bash", toolId: "x")])
check("tool without a result", before.rows == [.step(id: "t", tool: "Bash", text: "ls", result: nil, failed: false)])
check("result joins its tool", before.added([Item(id: "r", kind: "result", text: "nope", toolId: "x", failed: true)]).rows == [.step(id: "t", tool: "Bash", text: "ls", result: "nope", failed: true)])
func live(_ text: String) -> [Span] { if case .claude(_, let b)? = Conversation().drafted(reset: true, text).rows.first, case .paragraph(let s)? = b.first { s } else { [] } }
check("half-written bold", live("a **Barcod") == [Span(text: "a "), Span(text: "Barcod", bold: true)])
check("opening asterisks are hidden", plain(live("a **")).trimmingCharacters(in: .whitespaces) == "a")
check("finished bold", live("a **b** c") == [Span(text: "a "), Span(text: "b", bold: true), Span(text: " c")])

// Markdown
let blocks = Markdown.parse("# Title\nOne **bold** and `code`\nmore\n\n- a\n  still a\n- b\n1. c\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\n```swift\nlet x = 1\n\n- not a list\n```\nend https://x.dev/a")
check("blocks", blocks == [
    .heading([Span(text: "Title")]),
    .paragraph([Span(text: "One "), Span(text: "bold", bold: true), Span(text: " and "), Span(text: "code", code: true), Span(text: "\nmore")]),
    .point(marker: "•", depth: 0, [Span(text: "a still a")]), .point(marker: "•", depth: 0, [Span(text: "b")]), .point(marker: "1.", depth: 0, [Span(text: "c")]),
    .table([[[Span(text: "A")], [Span(text: "B")]], [[Span(text: "1")], [Span(text: "2")]]]),
    .code("let x = 1\n\n- not a list"),
    .paragraph([Span(text: "end "), Span(text: "https://x.dev/a", link: "https://x.dev/a")]),
])
check("unfinished code still shows", Markdown.parse("```\nhalf") == [.code("half")])
check("named link and emoji", Markdown.spans("👩‍💻 [docs](https://x.dev) ok") == [Span(text: "👩‍💻 "), Span(text: "docs", link: "https://x.dev"), Span(text: " ok")])

// Wire
let state = Wire.state(Wire.object(Data("""
{"macName":"M","readiness":{"awake":true},"sessions":[{"id":"1","title":"t","status":"brandNew","promptMode":"brandNew"}],
"approvals":[{"id":"1:a","sessionId":"1","tool":"AskUserQuestion","detail":"","questions":[{"question":"Tea?","multiSelect":false,"options":[{"label":"Yes","description":null}]}]}]}
""".utf8)))
check("state", state.readiness.awake && !state.readiness.power && state.approvals[0].questions?[0].choices == [Choice(label: "Yes", description: nil)])
check("unknown modes can't be prompted", state.sessions[0].mode == .blocked && state.sessions[0].status == .idle && state.sessions[0].error == nil)
let two = Wire.state(Wire.object(Data(#"{"sessions":[{"id":"a","promptMode":"direct","closed":true},{"id":"b","promptMode":"copy","note":"Why"}]}"#.utf8))).sessions
check("closed sessions and reasons", two.map(\.closed) == [true, false] && two.map(\.note) == [nil, "Why"])
// Waiting prompts, moving and notifications, as in the Android app's tests
let moves = Wire.state(Wire.object(Data("""
{"sessions":[{"id":"a","promptMode":"direct","canBackground":true,"queue":[{"id":"q1","text":"first"},{"id":"q2","text":"second","held":"Stopped"}]},
{"id":"b","promptMode":"copy","move":"ready","note":"Why"},{"id":"c","promptMode":"blocked","move":"brandNew"}]}
""".utf8))).sessions
check("waiting prompts are read", moves[0].queue == [Queued(id: "q1", text: "first", held: nil), Queued(id: "q2", text: "second", held: "Stopped")] && moves[0].canBackground && moves[0].move == nil)
check("a session can offer to move, and an unknown kind of move offers nothing", moves[1].move == .ready && moves[1].queue.isEmpty && moves[2].move == nil)
let twice = Wire.state(Wire.object(Data("""
{"sessions":[{"id":"a","title":"one","queue":[{"id":"q","text":"x"},{"id":"q","text":"x"}]},{"id":"a","title":"two"}],"approvals":[{"id":"p","sessionId":"a"},{"id":"p","sessionId":"a"}]}
""".utf8)))
check("repeated ids never reach a list", twice.sessions.map(\.title) == ["one"] && twice.sessions[0].queue.count == 1 && twice.approvals.count == 1 && Wire.items([["id": "i"], ["id": "i"]]).count == 1)
func asks(_ id: String, _ session: String, _ tool: String = "AskUserQuestion", question: Bool = true) -> Approval {
    Approval(id: id, sessionId: session, sessionTitle: "Title of \(session)", project: "p", tool: tool, detail: "secret command", questions: question ? [] : nil)
}
check("nothing waits, nothing is said", Alert.of([]) == nil)
check("one question", Alert.of([asks("1", "a")]) == Alert(title: "Title of a", text: "This agent is waiting for your answer", hidden: "An agent is waiting for your answer", session: "a"))
check("one permission or plan", Alert.of([asks("1", "a", "Bash", question: false)])?.text == "This agent needs your permission to go on" && Alert.of([asks("1", "a", "ExitPlanMode", question: false)])?.text == "This agent has a plan ready for you")
let several = Alert.of([asks("1", "a"), asks("2", "b"), asks("3", "b")]), mixed = Alert.of([asks("1", "a"), asks("2", "b", "Bash", question: false)])
check("several say how many and where", several?.title == "3 questions are waiting" && several?.text == "Title of a, Title of b" && several?.session == nil && Alert.of([asks("2", "b"), asks("3", "b")])?.session == "b")
check("a notification never holds the request", mixed?.title == "2 requests are waiting" && !"\(String(describing: mixed))".contains("secret"))
func busy(_ session: String) -> Bool { Wire.state(Wire.object(Data("{\"sessions\":[\(session)]}".utf8))).isBusy }
check("connected only while an agent is busy", !busy(#"{"id":"a","status":"idle","promptMode":"direct"}"#) && busy(#"{"id":"a","status":"working","promptMode":"direct"}"#))
check("a waiting prompt counts, a held one doesn't", busy(#"{"id":"a","status":"idle","promptMode":"direct","queue":[{"id":"q"}]}"#) && !busy(#"{"id":"a","status":"idle","promptMode":"direct","queue":[{"id":"q","held":"Stopped"}]}"#))
check("a session this phone can't answer doesn't", !busy(#"{"id":"a","status":"working","promptMode":"blocked"}"#))
let offered = Wire.setup(Wire.object(Data("""
{"models":[{"id":"big","name":"Big 2","detail":"d","efforts":["low","high"],"auto":true,"older":false},{"id":"small","name":"Small 1","efforts":[]}],
"efforts":[{"id":"low","name":"Low"},{"id":"high","name":"High"},{"id":"max","name":"Max"}],"modes":[{"id":"default","name":"Manual"},{"id":"auto","name":"Auto"}],
"agents":[{"id":"Explore","name":"Explore","detail":"Searches"}],"model":"big","effort":"low","mode":"auto"}
""".utf8)))
check("settings are named", offered.modelName == "Big 2" && offered.effortName == "Low" && offered.modeName == "Auto" && offered.agents.map(\.id) == ["Explore"])
check("only what the model can do is offered", offered.usableEfforts.map(\.id) == ["low", "high"] && offered.with(Picks(model: "small")).usableEfforts.isEmpty)
check("changing the model fixes what no longer fits", offered.with(Picks(model: "small")).mode == "default" && offered.with(Picks(model: "small")).effort == nil && offered.with(Picks(effort: "high")).mode == "auto")
check("picks add up and leave the rest out", Picks(model: "a").adding(Picks(mode: "plan")) == Picks(model: "a", mode: "plan") && Picks(mode: "plan").body.count == 1)
func command(_ name: String, _ aliases: [String] = []) -> Setup.Command { .init(name: name, detail: "", hint: "", aliases: aliases) }
let skilled = Setup(commands: [command("store-prep"), command("kit:raise-pr", ["raise-pr"]), command("price-feed"), command("raise")])
func found(_ text: String) -> [String] { skilled.matches(text).map(\.name) }
check("a slash lists every skill", found("/").count == 4 && found("").isEmpty && found("a/ra").isEmpty)
check("a skill can follow other words", found("please /ra").count == 2 && Setup.replace(slashIn: "please /ra", with: "/raise ") == "please /raise " && Setup.replace(slashIn: "/", with: "") == "")
check("usage opens a window", Setup.isUsage(" /Usage ") && Setup.isUsage("/cost") && !Setup.isUsage("/usage now") && !Setup.isUsage("/usage-credits"))
let used = Wire.usage(["limits": [["name": "Session", "percent": 28, "resetsAt": 5.0, "level": "normal"], ["name": "Weekly", "percent": 91.5, "level": "full"]], "week": ["tips": [["name": "t", "percent": 3]], "groups": []]])
check("usage is read", used.limits.map(\.high) == [false, true] && used.limits[0].percent == 28 && used.day == nil && used.week?.tips.count == 1 && Wire.usage([:]).limits.isEmpty)
check("the best match is first", found("/pr") == ["price-feed", "store-prep", "kit:raise-pr"] && found("/RAI") == ["kit:raise-pr", "raise"] && found("/zzz").isEmpty)
check("a finished name closes the list", found("/raise ").isEmpty && found("/raise now").isEmpty)
check("skills are read", Wire.setup(["commands": [["name": "a", "detail": "d", "hint": "[x]", "aliases": ["b"]], ["detail": "no name"]]]).commands == [.init(name: "a", detail: "d", hint: "[x]", aliases: ["b"])])
check("missing settings don't break it", Wire.setup([:]).modeName == "Mode" && Wire.setup(["model": "raw-name"]).modelName == "raw-name")
if case .agents("s", let list)? = Wire.event(Data(#"{"type":"agents","session":"s","agents":[{"id":"1","name":"Explore","task":"Look","steps":2,"state":"working"},{"id":"2","state":"new"}]}"#.utf8)) {
    check("agents", list.map(\.state) == [.working, .done] && list[0].steps == 2)
} else { check("agents", false) }
check("events", Wire.event(Data(#"{"type":"future"}"#.utf8)) == nil && Wire.event(Data(#"{"type":"ping"}"#.utf8)) == .ping && Wire.event(Data("junk".utf8)) == nil)

// The real server, when scripts/ios_checks.sh started one: ios-checks <port> <pairing code>
if CommandLine.arguments.count == 3, let port = Int(CommandLine.arguments[1]) {
    let open = MacApi(host: "127.0.0.1", port: port, token: nil)
    do { try await open.events(nil) { _ in }; check("unpaired phone is refused", false) } catch { check("unpaired phone is refused", (error as? Refused)?.status == 401) }
    if case .refused(let status, let message) = await open.pair(code: "wrong-code", name: "Checks") { check("wrong code is refused", status == 403 && !message.isEmpty) } else { check("wrong code is refused", false) }
    guard case .ok(let json) = await open.pair(code: CommandLine.arguments[2], name: "Checks"), let token = json["token"] as? String else { print("FAILED  pairing"); exit(1) }
    let mac = MacApi(host: "127.0.0.1", port: port, token: token)
    let first = Task { () -> Event? in
        var got: Event?
        try? await mac.events(nil) { event in if got == nil { got = event; withUnsafeCurrentTask { $0?.cancel() } } }
        return got
    }
    if case .state(let s)? = await first.value { check("live state arrives", !s.macName.isEmpty) } else { check("live state arrives", false) }
    let hush = Task { () -> Event? in
        var got: Event?
        try? await mac.events(nil, quiet: true) { event in if got == nil { got = event; withUnsafeCurrentTask { $0?.cancel() } } }
        return got
    }
    if case .state(let s)? = await hush.value { check("the quiet stream leaves paths out", s.sessions.allSatisfy { $0.path.isEmpty && !$0.closed }) } else { check("the quiet stream answers", false) }
    if case .refused(let status, _) = await mac.sendNow("no-such-session", "none") { check("sending a prompt that isn't waiting is refused", status == 409) } else { check("sending a prompt that isn't waiting is refused", false) }
    if case .refused(let status, _) = await mac.unqueue("no-such-session", "none") { check("removing one too", status == 409) } else { check("removing one too", false) }
    if case .refused(let status, _) = await mac.background("no-such-session") { check("nothing to move to the background", status == 409) } else { check("nothing to move to the background", false) }
    if case .ok = await mac.move("no-such-session", now: false) { check("moving a session that isn't open changes nothing", true) } else { check("moving a session that isn't open changes nothing", false) }
    if case .refused(let status, _) = await mac.prompt("no-such-session", ["id": UUID().uuidString, "text": "hi"]) { check("prompt to a missing session is refused", status >= 400) } else { check("prompt to a missing session is refused", false) }
    if case .refused(let status, _) = await mac.setup(folder: "/etc") { check("settings for an unknown folder are refused", status == 403) } else { check("settings for an unknown folder are refused", false) }
    if case .refused(let status, _) = await mac.change("no-such-session", Picks(mode: "plan")) { check("changing a missing session is refused", status == 404) } else { check("changing a missing session is refused", false) }
    if case .offline = await MacApi(host: "127.0.0.1", port: 1, token: nil).messages("x") { check("offline is noticed", true) } else { check("offline is noticed", false) }
}
print(failures == 0 ? "All \(count) checks passed" : "\(failures) of \(count) checks failed")
exit(failures == 0 ? 0 : 1)
