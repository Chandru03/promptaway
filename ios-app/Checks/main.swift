// Checks the iPhone app's logic on the Mac, without a phone or a simulator. Run with scripts/ios_checks.sh.
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import CoreMedia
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
let trip = Wire.state(Wire.object(Data(#"{"away":{"on":true,"ready":false,"steps":[{"id":"hotspot","state":"doing","title":"H","text":"T"},{"id":"x","state":"brandNew"}]},"notices":[{"id":"n","kind":"heat","title":"Hot","text":"97","at":5}]}"#.utf8)))
check("a trip keeps the phone listening", trip.needsWatching && !trip.isBusy && trip.away?.steps.map(\.state) == [.doing, .failed] && trip.notices == [MacNotice(id: "n", kind: "heat", title: "Hot", text: "97", at: 5)])
check("an older Mac app has no away mode", state.away == nil && state.notices.isEmpty)
func condition(_ json: String) -> String { Wire.state(Wire.object(Data(json.utf8))).condition }
check("a closed Mac on battery says so", condition(#"{"readiness":{"awake":true},"battery":45,"lidClosed":true}"#) == "Lid closed. Battery 45%")
check("a nearly empty one warns", condition(#"{"readiness":{"awake":true},"battery":14,"lidClosed":true}"#) == "Lid closed. Battery 14%, sleeps soon")
check("a closed Mac on power is awake", condition(#"{"readiness":{"awake":true,"power":true},"battery":80,"lidClosed":true}"#) == "Lid closed, still awake")
check("an open one shows its battery", condition(#"{"readiness":{"awake":true},"battery":45}"#) == "On battery, 45%")
check("an older Mac app still reads well", condition(#"{"readiness":{"awake":true}}"#) == "Running on battery" && condition(#"{"readiness":{"awake":true,"power":true}}"#) == "Awake and connected")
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

// The Mac's screen: the pure parts, as in the Android app's tests
func pad() -> (Trackpad, () -> [Input], () -> Void) { var out: [Input] = []; return (Trackpad { out.append($0) }, { out }, { out = [] }) }
do {
    let (t, out, _) = pad()
    t.down(1, 0, 0, 0); t.up(1, 80); t.down(1, 2, 1, 200); t.up(1, 260)
    check("taps click, and quick taps double click", out() == [.click(count: 1), .click(count: 2)])
    t.down(1, 0, 0, 2000); t.up(1, 2050); check("a later tap is a single one", out().last == .click(count: 1))
}
do {
    let (t, out, _) = pad()
    t.down(1, 0, 0, 0); t.move(1, 10, 0, 100); t.move(1, 20, 0, 200)
    let slow = out().last!.x
    t.move(1, 60, 0, 210); check("a faster finger moves the pointer further", out().last!.x / 40 > slow / 10 * 1.5)
    t.up(1, 300); check("moving isn't a click", !out().contains { $0.t == "click" })
}
do {
    let (t, out, clear) = pad()
    t.down(1, 0, 0, 0); t.down(2, 50, 0, 5); t.up(1, 90); t.up(2, 95); check("two fingers right-click", out() == [.click(right: true)])
    clear(); t.down(1, 0, 0, 1000); t.down(2, 50, 0, 1000)
    for i in 1...5 { t.move(1, 0, Double(i) * 10, 1000 + i * 16); t.move(2, 50, Double(i) * 10, 1000 + i * 16) }
    t.up(1, 1200); t.up(2, 1200); check("two fingers scroll", !out().isEmpty && out().allSatisfy { $0.t == "scroll" && $0.y > 0 })
}
do {
    let (t, out, _) = pad()
    for id in 1...3 { t.down(id, Double(id) * 30, 100, 0) }
    for step in 1...10 { for id in 1...3 { t.move(id, Double(id) * 30, 100 - Double(step) * 10, step * 10) } }
    for id in 1...3 { t.up(id, 200) }
    check("three fingers up open Mission Control once", out() == [.key(126, "ctrl")])
}
do {
    let (t, out, _) = pad()
    t.down(1, 0, 0, 0); t.tick(500); check("a long press picks up", t.locked)
    t.move(1, 30, 0, 600); t.up(1, 700); check("and drags", out().map(\.t) == ["down", "move"])
    t.down(1, 0, 0, 1000); t.move(1, 30, 0, 1100); t.up(1, 1200); check("lifting and sliding again still holds", t.locked)
    t.down(1, 0, 0, 2000); t.up(1, 2050); check("a tap lets go", out().last?.t == "up" && !t.locked)
}
do {
    let (t, out, _) = pad()
    t.down(1, 0, 0, 0); t.up(1, 50); t.down(1, 0, 0, 150); t.move(1, 30, 0, 200); t.cancel()
    check("touches taken away never leave the button down", out().filter { $0.t == "down" }.count == out().filter { $0.t == "up" }.count)
}
do {
    var out: [Input] = []
    let keys = Keys { out.append($0) }, c = KeyDef("c", 8), v = KeyDef("v", 9)
    keys.modDown("cmd"); keys.modUp("cmd", 0); keys.press(c); keys.press(v); check("a tapped modifier is for one key", out == [.key(8, "cmd"), .key(9)])
    out = []; keys.modDown("cmd"); keys.press(c); keys.modUp("cmd", 1000); keys.press(v); check("a held one is a chord", out == [.key(8, "cmd"), .key(9)])
    out = []; keys.modDown("shift"); keys.modUp("shift", 2000); keys.modDown("shift"); keys.modUp("shift", 2200); keys.press(c); keys.press(v)
    check("tapped twice it stays", out == [.key(8, "shift"), .key(9, "shift")])
    keys.modDown("shift"); keys.modUp("shift", 5000); check("until it's tapped again", !keys.isOn("shift"))
    out = []; keys.toggleCaps(); keys.press(c); keys.press(KeyDef("1", 18)); check("caps lock is for letters", out == [.key(8, "shift"), .key(18)])
}
do {
    var out: [Input] = []
    let touch = PictureTouch { out.append($0) }
    touch.resized(CGSize(width: 400, height: 500)); touch.shape = 1.6           // the picture is 400 x 250, from y 125
    touch.down(1, CGPoint(x: 100, y: 250), 0); touch.up(1, 60)
    check("a tap clicks where it lands", out == [Input(t: "to", x: 0.25, y: 0.5), .click()])
    out = []; touch.down(1, CGPoint(x: 100, y: 50), 2000); touch.up(1, 2060); check("beside the picture nothing happens", out.isEmpty)
    touch.down(1, CGPoint(x: 200, y: 250), 3000); touch.tick(3505); touch.up(1, 3600); check("a long press right-clicks once", out.map(\.t) == ["to", "click"] && out.last?.b == 1)
    out = []; touch.down(1, CGPoint(x: 200, y: 250), 5000); touch.move(1, CGPoint(x: 200, y: 270)); touch.up(1, 5100); check("one finger scrolls", out.map(\.t) == ["scroll"] && out[0].y > 0)
    out = []; touch.down(1, CGPoint(x: 150, y: 250), 7000); touch.down(2, CGPoint(x: 250, y: 250), 7000); touch.move(1, CGPoint(x: 100, y: 250)); touch.move(2, CGPoint(x: 300, y: 250)); touch.up(1, 7100); touch.up(2, 7100)
    check("two fingers zoom around their middle", abs(touch.zoom - 2) < 0.01 && out.isEmpty && abs((touch.toMac(CGPoint(x: 200, y: 250))?.x ?? 0) - 0.5) < 0.01)
    touch.resized(CGSize(width: 900, height: 300)); check("turning the phone keeps the picture in view", touch.pan.x >= 900 - 1800 && touch.pan.y >= 300 - 600)
}
let long = Input(t: "text", s: "வணக்கம்\nok").json, confirm = Input(t: "ack", c: 1_798_100_000_123).json
check("input is one line", !long.contains(10) && Wire.object(long)["s"] as? String == "வணக்கம்\nok")
check("confirmations are short enough for the Mac", confirm.count < 64 && (Wire.object(confirm)["c"] as? NSNumber)?.uint64Value == 1_798_100_000_123)
let merged2 = Input.lines([Input(t: "move", x: 1, y: 2), Input(t: "move", x: 3, y: 4), .click(), Input(t: "move", x: 5), Input(t: "scroll", x: 1)]).split(separator: 10).map { Wire.object(Data($0)) }
check("moves that pile up are added, and the order stays", merged2.map { $0["t"] as? String } == ["move", "click", "move", "scroll"] && merged2[0]["x"] as? Double == 4 && merged2[0]["y"] as? Double == 6)
check("every key on the Mac's keyboard has a code", (MacLayout.rows + MacLayout.compactLetters + MacLayout.compactSymbols + [MacLayout.bottom, MacLayout.function]).joined().allSatisfy { $0.code >= 0 || $0.mod != nil || $0.media != nil || $0.caps || $0.layer })
check("rows are as wide as the keyboard", MacLayout.rows.allSatisfy { abs($0.reduce(0) { $0 + $1.width } - 14.5) < 0.01 } && (MacLayout.compactLetters + MacLayout.compactSymbols).allSatisfy { abs($0.reduce(0) { $0 + $1.width } - 11) < 0.01 })

let start = Data([0, 0, 0, 20, 1, 0, 0, 1, 0x9a, 0, 0, 0, 7, 6, 0x20, 3, 0xfa])
check("frames are read", Packet.read(start)?.length == 7 && Packet.read(start)?.0 == Packet(flags: 1, captured: 0x19a_0000_0007, width: 0x620, height: 0x3fa))
check("nonsense lengths are refused", Packet.read(Data([0, 0, 0, 5] + [UInt8](repeating: 0, count: 13))) == nil && Packet.read(Data([0x7f, 0, 0, 0] + [UInt8](repeating: 0, count: 13))) == nil)
let units = NAL.split(Data([0, 0, 0, 1, 0x67, 1, 2, 0, 0, 0, 1, 0x68, 3, 0, 0, 1, 0x65, 0, 0, 3, 1, 9]))
check("video parts are split", units == [Data([0x67, 1, 2]), Data([0x68, 3]), Data([0x65, 0, 0, 3, 1, 9])] && NAL.joined(units) == Data([0, 0, 0, 6, 0x65, 0, 0, 3, 1, 9]))

/// Plays pieces of 20 ms, arriving at these milliseconds, through a `SoundBuffer` into a pretend speaker.
struct Speaker {
    var buffer = SoundBuffer(), dry = 0, played = 0, latest = 0
    init(_ arrivals: [Int], until: Int, buffer: SoundBuffer = SoundBuffer()) {
        self.buffer = buffer
        var next = 0, ahead = 0, playing = false, softly = false
        for t in 0...until {
            while next < arrivals.count, arrivals[next] <= t { self.buffer.put([Int16](repeating: 1, count: 20 * SoundBuffer.perMs)); next += 1 }
            while ahead < 40 {
                let gaps = self.buffer.gaps
                guard let piece = self.buffer.take(now: t, ahead: ahead) else { break }
                ahead += piece.count / SoundBuffer.perMs; playing = true; played += 1; softly = self.buffer.gaps > gaps
            }
            if ahead > 0 { ahead -= 1 } else if playing { if !softly { dry += 1 }; playing = false }
            latest = max(latest, self.buffer.queuedMs + ahead)
        }
    }
}
let steady = Speaker((0..<500).map { $0 * 20 + 30 }, until: 10_000)
check("sound is smooth on a steady link", steady.buffer.gaps == 0 && steady.dry == 0 && steady.played >= 495)
var lately = 0, seed = 7
let late = Speaker((0..<1500).map { i in seed = (seed * 1103515245 + 12345) & 0x7fffffff; lately = max(lately, i * 20 + seed / 65536 % 90); return lately }, until: 31_000)
check("sound rides out late pieces: \(late.buffer.gaps) gaps", late.dry == 0 && late.buffer.gaps <= 2)
let stalled = Speaker((0..<100).map { $0 * 20 } + (100..<300).map { max($0 * 20, 2_600) } + (300..<400).map { $0 * 20 }, until: 8_500)
check("a stall fades out, waits longer and catches up", stalled.dry == 0 && stalled.buffer.gaps >= 1 && stalled.buffer.target > 100 && stalled.buffer.dropped > 0 && stalled.latest <= SoundBuffer.most + SoundBuffer.catchUp + 60)
let calm = Speaker((0..<4000).map { $0 * 20 }, until: 80_000, buffer: SoundBuffer(target: 300))
check("the wait shrinks when calm", calm.buffer.target < 300 && calm.buffer.target >= SoundBuffer.least)
var edge = [Int16](repeating: -1000, count: 1920); SoundBuffer.fade(&edge, up: false)
check("fades are soft edges", edge[0] == -1000 && abs(edge[1919]) < 10)

// Photos and files that go with a prompt
func drawn(_ w: Int, _ h: Int, _ type: UTType, noise: Bool = false) -> Data {
    let page = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    page.setFillColor(CGColor(red: 0.1, green: 0.3, blue: 0.9, alpha: 1)); page.fill(CGRect(x: 0, y: 0, width: w, height: h))
    if noise { let bytes = page.data!.assumingMemoryBound(to: UInt32.self); for i in 0..<(page.bytesPerRow / 4 * h) { bytes[i] = UInt32.random(in: 0...0xffffff) | 0xff000000 } }
    let out = NSMutableData(), place: [CFString: Any] = [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 54.7, kCGImagePropertyGPSLatitudeRef: "N"]]
    let target = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(target, page.makeImage()!, place as CFDictionary); CGImageDestinationFinalize(target)
    return out as Data
}
func facts(_ data: Data) -> [CFString: Any] { CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:] }
func picked(_ data: Data, _ name: String) -> (Attachment, Data)? { if case .success(let one) = Picked.read(data, name: name) { one } else { nil } }
func refusal(_ data: Data, _ name: String) -> String { if case .failure(let why) = Picked.read(data, name: name) { why.text } else { "" } }
let heic = drawn(4032, 3024, .heic), photo = picked(heic, "IMG_1.HEIC")
check("an iPhone photo becomes a smaller JPEG", photo?.0.name == "IMG_1.jpg" && photo?.0.kind == .photo && facts(photo?.1 ?? Data())[kCGImagePropertyPixelWidth] as? Int == 2000)
check("without the place it was taken", facts(heic)[kCGImagePropertyGPSDictionary] != nil && facts(photo?.1 ?? Data())[kCGImagePropertyGPSDictionary] == nil)
let screenshot = picked(drawn(1170, 2532, .png), "Shot.png"), busyShot = picked(drawn(3000, 3000, .png, noise: true), "Noise.png")
check("a screenshot stays exact", screenshot?.0.name == "Shot.png" && facts(screenshot?.1 ?? Data())[kCGImagePropertyPixelHeight] as? Int == 2000)
check("the busiest picture still fits: \(busyShot?.0.size ?? 0)", (busyShot?.0.size ?? .max) < 3_750_000 && busyShot?.0.name == "Noise.jpg")
check("PDFs and tables go as they are", picked(Data("%PDF-1.4".utf8), "a.pdf")?.0.kind == .pdf && picked(Data("a,b".utf8), "a.csv")?.1 == Data("a,b".utf8))
check("Excel files say what to do", refusal(Data([0x50, 0x4b, 3, 4, 0]), "a.xlsx").contains("CSV or PDF") && refusal(Data(), "a").contains("empty"))
let ten = (0..<10).map { Attachment(name: "\($0)", kind: .text, size: 1) }
check("ten files and 20 MB at most", Attachment.full(ten, adding: 1) != nil && Attachment.full(Array(ten.dropLast()), adding: 1) == nil && Attachment.full([Attachment(name: "a", kind: .pdf, size: 19 << 20)], adding: 2 << 20) != nil)
check("files that wait are named", Wire.state(["files": true, "sessions": [["id": "a", "queue": [["id": "q", "text": "", "files": [["name": "a.csv"]]]]]]]).sessions[0].queue[0].files == ["a.csv"] && Wire.state(["files": true]).takesFiles && !Wire.state([:]).takesFiles)
let shelf = Shelf(folder: FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(getpid())"))
check("a picked file is kept, then tidied away", shelf.put(ten[0], Data([1])) && shelf.put(ten[1], Data([2])) && { shelf.tidy(keeping: [ten[0].id]); return shelf.data(ten[0].id) == Data([1]) && shelf.data(ten[1].id) == nil }())
try? FileManager.default.removeItem(at: shelf.folder)

// Endings and recaps
func recap(_ json: String) -> Recap { Wire.recap(Wire.object(Data(json.utf8))) }
let full = recap(#"{"seconds":372,"outcome":"done","files":["src/secret.ts","b.ts"],"agents":1,"tests":{"command":"npm test","result":"passed","editsAfter":false},"question":"Push it?"}"#)
check("a recap counts but never names", full.line == "Done in 6 min. 2 files changed, tests passed, it has a question for you")
var later = full; later.tests?.editsAfter = true
check("edits after the tests are said", later.line == "Done in 6 min. 2 files changed, tests passed before its last edits, it has a question for you")
check("a short recap", recap(#"{"seconds":45,"outcome":"done","files":[]}"#).line == "Done in 45 s")
check("a failed one", Recap(seconds: 3900, outcome: "failed", tests: .init(command: "x", result: "unclear", editsAfter: false)).line == "Stopped with an error after 1 h 5 min. Tests ran, result unclear")
check("durations", Recap.duration(60) == "1 min" && Recap.duration(7200) == "2 h" && Recap.duration(0) == "1 s")

// Agents at a glance
func runs(_ id: String, _ status: String, _ more: Wire.Object = [:]) -> Wire.Object { ["id": id, "title": "Title of \(id)", "status": status, "promptMode": "direct"].merging(more) { $1 } }
func glance(_ rows: Wire.Object...) -> Live? { Live.of(Wire.state(["sessions": rows]).sessions) }
let since: Wire.Object = ["workingSince": 100.5, "agents": 2], one = glance(runs("a", "working", since))
check("no agents, no Live Activity", glance() == nil)
check("one agent", one?.rows.map(\.title) == ["Title of a"] && one?.rows.first?.since == 100.5 && one?.helpers == 2 && one?.chip == nil && one?.since == 100.5 && one?.hidden == "An agent is working" && one?.session == "a")
check("one that asks", glance(runs("a", "needsYou", since)).map { $0.chip == "Needs you" && $0.rows.map(\.state) == [.asks] } == true)
check("a pause between two prompts isn't the end", glance(runs("a", "idle", ["workingSince": 100.0]))?.rows.map(\.state) == [.works] && Wire.state(["sessions": [runs("a", "idle", ["workingSince": 100.0])]]).isBusy)
check("one that's done", glance(runs("a", "idle", ["finishedAt": 130.0, "outcome": "done"])).map { $0.chip == "Done" && $0.since == nil && $0.isOver } == true)
check("one with an error", glance(runs("a", "idle", ["outcome": "failed"])).map { $0.chip == "Error" && $0.hidden == "An agent stopped with an error" } == true)
let four = glance(runs("a", "idle", ["outcome": "done"]), runs("b", "working", ["workingSince": 50.0]), runs("c", "needsYou", ["workingSince": 40.0]), runs("d", "working", ["workingSince": 60.0]))
check("several agents, whoever waits first", four?.hidden == "1 needs you, 2 working" && four?.rows.map(\.id) == ["c", "b", "d", "a"] && four?.rows.map(\.state) == [.asks, .works, .works, .done] && four?.parts == [.needsYou, .working, .working, .done])
check("the list has room for three and counts the rest", four?.note.rows.map(\.title) == ["Title of c", "Title of b", "Title of d"] && four?.note.more == 1 && four?.note.rows.first?.link == four?.note.link)
check("a tap opens the one that waits, and the Lock Screen names nobody", four?.session == "c" && four?.since == 40 && four?.hidden.contains("Title") == false && four?.isOver == false)
check("some finished", glance(runs("a", "working"), runs("b", "idle")).map { $0.hidden == "1 working, 1 finished" && $0.chip == "1 working" && $0.session == nil } == true)
check("some with an error", glance(runs("a", "working"), runs("b", "idle", ["outcome": "failed"]))?.rows.map(\.state) == [.works, .failed])
check("all over", glance(runs("b", "idle", ["outcome": "done"]), runs("a", "idle", ["outcome": "failed"])).map { $0.rows.map(\.id) == ["a", "b"] && $0.hidden == "1 with an error, 1 finished" && $0.chip == "1 error" } == true)
check("both", glance(runs("a", "idle"), runs("b", "idle"))?.hidden == "Both agents have finished")
check("2 need you", glance(runs("a", "needsYou"), runs("b", "needsYou"))?.chip == "2 need you")
func crabs(_ need: Int, _ work: Int, _ done: Int = 0, _ failed: Int = 0, _ stopped: Int = 0, helpers: Int = 0) -> Film.Scene {
    Crabs.scene([(Live.Part.needsYou, need), (.working, work), (.failed, failed), (.stopped, stopped), (.done, done)].flatMap { Array(repeating: $0.0, count: $0.1) }, helpers: helpers)
}
check("a crab for each at work", (1...5).map { crabs(0, $0) } == [.run, .chase, .relay, .pile, .pile])
check("helpers run along, but aren't mixed up with sessions", crabs(0, 1, helpers: 2) == .relay && crabs(0, 2, helpers: 2) == .chase && crabs(0, 1, 1, helpers: 2) == .run)
check("who needs you comes first", crabs(1, 0) == .need && crabs(1, 3, 1, 1) == .need)
check("work goes on beside others that ended", crabs(0, 2, 1, 1) == .chase)
check("all over, in pictures", crabs(0, 0, 1) == .done && crabs(0, 0, 1, 1) == .error && crabs(0, 0, 1, 0, 1) == .done && crabs(0, 0, 0, 0, 1) == .rest)
let plists = ["ios-app/Info.plist", "ios-app/Live/Info.plist"].map { (try? String(contentsOfFile: $0, encoding: .utf8)) ?? "" }
check("every scene has its film, and the app and the widgets both load it", Film.Scene.allCases.allSatisfy { scene in FileManager.default.fileExists(atPath: "ios-app/Shared/Crabs/pinch-\(scene.rawValue).ttc") && plists.allSatisfy { $0.contains("pinch-\(scene.rawValue).ttc") } })
let board = Live.board(Wire.state(["sessions": [runs("a", "working", ["workingSince": 50.0]), runs("b", "idle", ["outcome": "done"])]]).sessions)
check("the widgets count and name nobody", board.hidden == "An agent is working" && board.scene == "run" && board.active && board.since == 50)
check("nobody at work", Live.board([]).scene == "rest" && !Live.board([]).active && Live.board([]).looksLike(Board()))
func goesRound(_ runners: Int) -> Bool {
    let (seconds, all) = Lap.crabs(runners)
    return all.allSatisfy { crab in
        let first = Lap.way(crab, 0), last = Lap.way(crab, seconds), laps = (last - first) / Lap.round, a = Lap.at(first), b = Lap.at(last)
        return abs(laps - laps.rounded()) < 1e-9 && hypot(a.x - b.x, a.y - b.y) < 1e-6 && zip(crab.ways, crab.ways.dropFirst()).allSatisfy { $0.at < $1.at } && crab.poses.allSatisfy { $0.at < seconds }
    }
}
check("the crabs around the island go round without a jump", (0...4).allSatisfy(goesRound))
check("their feet stay on its edge", stride(from: -400.0, to: 700, by: 1).allSatisfy { let a = Lap.at($0), b = Lap.at($0 + 1); return abs(hypot(a.x - b.x, a.y - b.y) - 1) < 0.02 && abs(a.turn - b.turn) < 0.06 })
if let note = four?.note, let link = note.link {
    check("a tap finds its session", LiveNote.session(in: link) == "c" && LiveNote.session(in: URL(string: "promptaway://pair?link=x")!) == nil && LiveNote.session(in: URL(string: "promptaway://open")!) == "")
    let long = String(repeating: "ž", count: 900), rows = (0..<9).map { LiveNote.Row(id: "0123456789012345678901234567890123456\($0)", title: long, project: long, state: .works, since: 1.5) }
    check("it fits in one update", ((try? JSONEncoder().encode(Live(hidden: "9 agents working", chip: nil, since: 1.5, session: nil, rows: rows, parts: [.working]).note))?.count ?? 9999) < 3000)
}

// One window
final class Sent { var all: [Input] = [] }
let sent = Sent()
let windowsRow = #"{"apps":[{"id":"code","name":"VS Code","windows":[{"id":11,"title":"weather-app","detail":"forecast.ts"},{"id":13,"title":"recipes","detail":"","state":"Minimised"}]},{"id":"chrome","name":"Chrome","windows":[{"id":21,"title":"News","detail":""}]}],"view":{"window":0}}"#
func row(_ json: String) -> Wire.Object { Wire.object(Data(json.utf8)) }
func picker() -> WindowPicker { sent.all = []; let p = WindowPicker { sent.all.append($0) }; p.resized(PictureArea(w: 932, h: 352, px: 2184)); p.connecting(); return p }
var pick = picker()
check("an older Mac offers no windows", pick.apps == nil && sent.all.isEmpty)
pick.heard(row(windowsRow)); pick.tap("chrome")
check("a tap asks for the windows", sent.all.last?.t == "windows")
pick.heard(row(windowsRow))
check("the only window opens at once", sent.all.last.map { Wire.object($0.json) as NSDictionary } == ["t": "show", "window": 21, "w": 932, "h": 352, "px": 2184] && pick.list == nil)
pick.heard(row(#"{"view":{"window":21,"app":"chrome","title":"News","detail":""}}"#))
check("it shows", pick.view.title == "News" && pick.opening == nil)
pick.tap("code"); pick.heard(row(windowsRow.replacingOccurrences(of: "\"window\":0", with: "\"window\":21")))
check("several are listed", pick.list?.windows.map(\.title) == ["weather-app", "recipes"] && pick.list?.windows.last?.state == "Minimised")
pick.choose(pick.list!.windows[0])
check("one is chosen", pick.list == nil && sent.all.last?.c == 11)
pick.whole()
check("and the whole screen comes back", sent.all.last.map { Wire.object($0.json) as NSDictionary } == ["t": "show", "window": 0])
pick = picker(); pick.heard(row(windowsRow)); pick.choose(MacWindow(id: 11, title: "weather-app")); pick.heard(row(#"{"view":{"window":11,"app":"code","title":"weather-app"}}"#))
pick.connecting(); sent.all = []; pick.heard(row(windowsRow))
check("the window comes back after a dropped connection", sent.all.map(\.c) == [11])
pick.heard(row(#"{"view":{"window":11,"app":"code","title":"weather-app"}}"#)); sent.all = []
pick.resized(PictureArea(w: 475, h: 375, px: 1080)); pick.resized(PictureArea(w: 475, h: 375, px: 1080))
check("another shape is asked for once", sent.all.count == 1)
pick.heard(row(#"{"view":{"window":11,"app":"code","title":"weather-app","problem":"It was closed.","again":false}}"#)); sent.all = []; pick.resized(PictureArea(w: 1, h: 2, px: 3))
check("a window with a problem isn't asked for again by itself", sent.all.isEmpty && pick.view.problem == "It was closed.")
pick.heard(row(#"{"notice":"VS Code has no windows"}"#))
check("a notice is passed on", pick.note == "VS Code has no windows")

// The real server, when scripts/ios_checks.sh started them: ios-checks <port> <pairing code> <port and code of one with made-up windows>
if CommandLine.arguments.count >= 3, let port = Int(CommandLine.arguments[1]) {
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
    if let photo {
        let file = Attachment(id: photo.0.id, name: "Žiema & co.jpg", kind: .photo, size: photo.0.size)
        if case .ok(let json) = await mac.send(file, photo.1), let kept = json["file"] as? Wire.Object { check("the Mac keeps a photo under its name: \(kept["name"] ?? "")", kept["name"] as? String == "Žiema _ co.jpg" && kept["size"] as? Int == photo.1.count) } else { check("the Mac keeps a photo", false) }
        if case .ok = await mac.send(file, photo.1) { check("sending it again is fine", true) } else { check("sending it again is fine", false) }
    }
    if case .ok(let json) = await mac.send(Attachment(name: "big.csv", kind: .text, size: 0), Data(repeating: 65, count: 19 << 20)) { check("19 MB arrive", (json["file"] as? Wire.Object)?["large"] as? Bool == true) } else { check("19 MB arrive", false) }
    if case .refused(let status, let why) = await mac.send(Attachment(name: "a.xlsx", kind: .text, size: 0), Data([0x50, 0x4b, 0, 0])) { check("the Mac refuses what Claude can't use", status == 415 && why.contains("a.xlsx")) } else { check("the Mac refuses what Claude can't use", false) }
    if case .refused(let status, _) = await mac.recap("no-such-session") { check("no recap of a missing session", status == 404) } else { check("no recap of a missing session", false) }
    if case .refused(let status, _) = await mac.setup(folder: "/etc") { check("settings for an unknown folder are refused", status == 403) } else { check("settings for an unknown folder are refused", false) }
    if case .refused(let status, _) = await mac.change("no-such-session", Picks(mode: "plan")) { check("changing a missing session is refused", status == 404) } else { check("changing a missing session is refused", false) }
    // The Mac's screen, end to end: made-up pictures and a tone come down, and what's typed goes up. Nothing reaches the real Mac.
    final class Seen: @unchecked Sendable { let lock = NSLock(); var shown = 0, size = (0, 0), pixels = 0, stats: ScreenStats?; func add(_ s: CMSampleBuffer) { lock.lock(); shown += 1; if let image = CMSampleBufferGetImageBuffer(s) { pixels = CVPixelBufferGetWidth(image) }; lock.unlock() } }
    let seen = Seen(), screen = mac.screen(width: 1280, sound: true)
    let watching = Task { await screen.run(show: { seen.add($0) }, onSize: { seen.size = ($0, $1) }, onStats: { seen.stats = $0 }, onNews: { _ in }) }
    screen.send(Input(t: "to", x: 0.25, y: 0.75)); screen.send(Input(t: "text", s: "typed by ios-checks"))
    try? await Task.sleep(for: .seconds(3))
    watching.cancel()
    check("a closed screen says nothing", await watching.value == nil)
    check("pictures arrive and are decoded: \(seen.shown)", seen.shown > 15 && seen.pixels == seen.size.0 && seen.size.0 == 1280)
    check("the picture's speed is known: \(String(describing: seen.stats))", (seen.stats?.fps ?? 0) > 5)
    let gone = await MacApi(host: "127.0.0.1", port: 1, token: token).screen(width: 1280, sound: false).run(show: { _ in }, onSize: { _, _ in }, onStats: { _ in }, onNews: { _ in })
    check("a Mac that's gone is noticed", gone == ScreenLink.dropped)
    let stranger = await MacApi(host: "127.0.0.1", port: port, token: "wrong").screen(width: 1280, sound: false).run(show: { _ in }, onSize: { _, _ in }, onStats: { _ in }, onNews: { _ in })
    check("an unpaired phone gets no picture: \(stranger ?? "")", stranger != nil && stranger != ScreenLink.dropped)
    if case .ok(let json) = await mac.health() { let h = Wire.health(json); check("the Mac says how hard it works", h.memory > 0 && h.memoryTotal > 1e9 && !h.largest.isEmpty) } else { check("the Mac says how hard it works", false) }
    // This server only pretends, so the Mac's lid, power and Wi-Fi stay as they are.
    _ = await mac.away(true)
    let trips = Task { () -> [MacState] in
        var seen: [MacState] = []
        try? await mac.events(nil, quiet: true) { event in
            if case .state(let one) = event { seen.append(one); if !one.notices.isEmpty { withUnsafeCurrentTask { $0?.cancel() } } }
        }
        return seen
    }
    let limit = Task { if (try? await Task.sleep(for: .seconds(6))) != nil { trips.cancel() } }
    let ready = await trips.value.last
    limit.cancel()
    check("starting a trip ends with a notice", ready?.away?.on == true && ready?.notices.first?.title.contains("You can close your Mac") == true)
    _ = await mac.away(false)
    if case .ok = await mac.unlock("not a real password") { check("unlocking is accepted", true) } else { check("unlocking is accepted", false) }
    try? await Task.sleep(for: .seconds(1))
    if case .refused(let status, _) = await mac.unlock("not a real password") { check("an unlocked Mac types nothing", status == 409) } else { check("an unlocked Mac types nothing", false) }
    // One window: tap an app, get its picture in this phone's shape, turn the phone, and go back.
    if CommandLine.arguments.count == 5, let port = Int(CommandLine.arguments[3]), case .ok(let json) = await MacApi(host: "127.0.0.1", port: port, token: nil).pair(code: CommandLine.arguments[4], name: "Checks"), let token = json["token"] as? String {
        let link = MacApi(host: "127.0.0.1", port: port, token: token).screen(width: 1280, sound: false), seen = Seen(), picker = WindowPicker { link.send($0) }
        func until(_ ok: () -> Bool) async -> Bool { for _ in 0..<60 { if ok() { return true }; try? await Task.sleep(for: .milliseconds(100)) }; return ok() }
        func shaped(_ w: Double, _ h: Double) -> Bool { seen.size.1 > 0 && abs(Double(seen.size.0) / Double(seen.size.1) - w / h) < 0.06 }
        picker.resized(PictureArea(w: 430, h: 420, px: 1290))
        let watching = Task { await link.run(show: { seen.add($0) }, onSize: { seen.size = ($0, $1) }, onStats: { _ in }, onNews: { picker.heard($0) }) }
        check("the Mac offers its apps", await until { picker.apps?.map(\.id) == ["code", "chrome"] && shaped(1.54, 1) || picker.apps != nil && seen.shown > 0 })
        let whole = seen.size
        picker.tap("code")
        check("an app's windows are listed, or its only one opens", await until { picker.list != nil || picker.view.window != 0 })
        if let first = picker.list?.windows.first(where: { $0.state == nil }) { picker.choose(first) }
        check("the window shows: \(picker.view)", await until { picker.view.window != 0 && picker.view.app == "code" && picker.opening == nil })
        let fits = await until { shaped(430, 420) }
        check("in the shape of this phone's picture: \(seen.size)", fits)
        let before = seen.shown
        picker.resized(PictureArea(w: 800, h: 300, px: 2400))
        let turned = await until { shaped(800, 300) }
        check("turning the phone gives it another one: \(seen.size), \(picker.note ?? "no note")", turned && seen.shown > before)
        picker.whole()
        let back = await until { picker.view.window == 0 && seen.size == whole }
        check("the whole screen comes back: \(seen.size)", back)
        watching.cancel(); _ = await watching.value
    } else { check("the server with made-up windows answers", false) }
    if case .offline = await MacApi(host: "127.0.0.1", port: 1, token: nil).messages("x") { check("offline is noticed", true) } else { check("offline is noticed", false) }
}
print(failures == 0 ? "All \(count) checks passed" : "\(failures) of \(count) checks failed")
exit(failures == 0 ? 0 : 1)
