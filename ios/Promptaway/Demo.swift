#if DEBUG
import SwiftUI

/// Made-up content, so every screen can be checked on a real phone without showing anyone's sessions. See scripts/ios_screens.sh.
enum Demo {
    /// The whole way: the app's own screen view, connected to a test server that shows a made-up Mac. "<address> <port> <token>", see scripts/ios_live.sh.
    static let live: ScreenLink? = {
        let parts = (ProcessInfo.processInfo.environment["PROMPTAWAY_LIVE"] ?? "").split(separator: " ").map(String.init)
        return parts.count == 3 ? Int(parts[1]).map { ScreenLink(host: parts[0], port: $0, token: parts[2], width: 1600, sound: true) } : nil
    }()

    /// Draws every screen to PNG files, then quits.
    @MainActor static func draw(to folder: String, in scene: UIWindowScene) async {
        let phone = CGSize(width: 430, height: 932), small = CGSize(width: 375, height: 667), wide = CGSize(width: 1024, height: 768)
        let shots: [(String, CGSize, UIUserInterfaceStyle)] = ["pair", "link", "home", "lid", "mac", "trip", "chat", "ask", "question", "move", "busy", "queue", "closed", "offline", "mode", "model", "agents", "skills", "match", "files", "usage", "keys", "trackpad", "more", "locked", "refused", "window", "windows", "gone", "recap", "failed", "done", "live", "crabs", "around", "empty", "new"].map { ($0, phone, .light) } + ["home", "ask", "question", "pair", "queue"].map { ($0, small, .light) } + [("empty", phone, .dark)]
            + ["home", "trip", "chat", "ask", "move", "queue", "model", "agents", "skills", "files", "usage", "recap", "done"].map { ($0, phone, .dark) } + ["home", "ask", "hidden", "keys", "window"].map { ($0, wide, .light) } + ["keys", "window"].map { ($0, CGSize(width: 932, height: 430), .light) }
        // All at once, with time for the offline banner, which waits two seconds.
        let windows = shots.map { screen, size, style in
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: size)
            window.overrideUserInterfaceStyle = style
            let sheet = SetupChips.Choices(rawValue: screen)
            let view = Group { if let sheet { SetupDemo(which: sheet, setup: setup, agents: agents) } else if screen == "new" { NewSession(folders: ["/Users/sam/Code/weather-app", "/Users/sam/Code/trail-guide", "/Users/sam/Code/album"]) { _, _, _ in }.background(Theme.surface) } else if screen == "mac" || screen == "trip" { MacSheet().background(Theme.surface) } else if screen == "usage" { ScrollView { UsageView(usage: usage, problem: nil, looking: false) {}.padding(.init(top: 28, leading: 20, bottom: 24, trailing: 20)) }.background(Theme.surface) } else if screen == "live" { LiveDemo() } else if screen == "crabs" { CrabsDemo() } else if screen == "around" { AroundDemo() } else if ["keys", "trackpad", "more", "locked", "refused", "window", "windows", "gone"].contains(screen) { MacScreen(remote: remote(screen), mode: screen == "trackpad" ? .trackpad : .keys, more: screen == "more") } else { Root() } }
            window.rootViewController = UIHostingController(rootView: view.environment(model(screen)).foregroundStyle(Theme.ink).tint(Theme.ink))
            window.isHidden = false
            return window
        }
        try? await Task.sleep(for: .seconds(3.5))
        for ((screen, size, style), window) in zip(shots, windows) {
            let image = UIGraphicsImageRenderer(size: size).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            try? image.pngData()?.write(to: URL(filePath: folder).appending(path: "\(screen)\(style == .dark ? "-dark" : "")\(size == small ? "-small" : size == wide ? "-wide" : size.width > size.height ? "-sideways" : "").png"))
        }
        // What moves, a few times in a row, without the others in the way.
        for (shot, window) in zip(shots, windows) where shot.0 != "crabs" && shot.0 != "around" { window.isHidden = true; window.rootViewController = nil }
        for step in 0..<12 {
            for ((screen, size, _), window) in zip(shots, windows) where screen == "crabs" || screen == "around" {
                let image = UIGraphicsImageRenderer(size: size).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
                try? image.pngData()?.write(to: URL(filePath: folder).appending(path: "\(screen)-\(String(format: "%02d", step)).png"))
            }
            try? await Task.sleep(for: .seconds(0.8))
        }
        exit(0)
    }

    /// A made-up Mac screen, because nothing here connects.
    @MainActor private static func remote(_ screen: String) -> Remote {
        let remote = Remote(sound: true) { _ in }
        if screen == "refused" { remote.problem = "Allow Promptaway to record your Mac’s screen. On the Mac, open System Settings, then Privacy & Security, then Screen & System Audio Recording, switch on Promptaway, and choose Quit & Reopen."; return remote }
        remote.setDemo(shape: ["window", "windows", "gone"].contains(screen) ? 0.93 : 1.54)
        if ["keys", "trackpad", "window", "windows", "gone"].contains(screen) {
            let apps: [Wire.Object] = [["id": "code", "name": "VS Code", "windows": [["id": 11, "title": "weather-app", "detail": "forecast.ts"], ["id": 12, "title": "trail-guide", "detail": "map.swift"], ["id": 13, "title": "album", "detail": "", "state": "Minimised"]]],
                                       ["id": "chrome", "name": "Chrome", "windows": [["id": 21, "title": "Weather station", "detail": ""]]]]
            var shown: Wire.Object = ["window": 11, "app": "code", "title": "weather-app", "detail": "forecast.ts"]
            if screen == "gone" { shown["problem"] = "This window was minimised on your Mac."; shown["again"] = true }
            if screen == "keys" || screen == "trackpad" { shown = ["window": 0] }
            remote.demo(["apps": apps, "view": shown] as Wire.Object)
            if screen == "windows" { remote.windows.tap("code"); remote.demo(["apps": apps] as Wire.Object) }
        }
        remote.layer.backgroundColor = UIColor(red: 0.35, green: 0.45, blue: 0.7, alpha: 1)
        return remote
    }

    static let setup = Setup(models: [
        .init(id: "default", name: "Opus 5.6", detail: "Default. For complex work and everyday tasks", efforts: ["low", "medium", "high", "xhigh", "max"], auto: true, older: false),
        .init(id: "sonnet", name: "Sonnet 5.6", detail: "Most efficient for simpler tasks", efforts: ["low", "medium", "high", "xhigh", "max"], auto: true, older: false),
        .init(id: "haiku", name: "Haiku 5.5", detail: "Fastest for quick answers", efforts: ["low", "medium", "high"], auto: true, older: false),
        .init(id: "old", name: "Opus 5.5", detail: "For complex work and everyday tasks", efforts: ["high"], auto: true, older: true),
    ], efforts: [("low", "Low"), ("medium", "Medium"), ("high", "High"), ("xhigh", "Extra high"), ("max", "Max")].map { .init(id: $0.0, name: $0.1, detail: "") }, modes: [
        .init(id: "default", name: "Manual", detail: "Asks before edits and most commands"),
        .init(id: "acceptEdits", name: "Accept edits", detail: "Edits and deletes project files without asking"),
        .init(id: "plan", name: "Plan", detail: "Explores and presents a plan before editing"),
        .init(id: "auto", name: "Auto", detail: "Runs what it judges lower-risk, blocks the rest, rarely asks"),
    ], agents: [
        .init(id: "Explore", name: "Explore", detail: "Fast read-only search agent for locating code."),
        .init(id: "Plan", name: "Plan", detail: "Software architect agent for designing implementation plans."),
        .init(id: "general-purpose", name: "General purpose", detail: "For researching complex questions and multi-step tasks."),
    ], model: "default", effort: "high", mode: "acceptEdits", commands: [
        .init(name: "release-notes", detail: "Writes release notes from the merged pull requests.", hint: "[version]", aliases: []),
        .init(name: "check-forecast", detail: "Compares the forecast with the weather station.", hint: "", aliases: []),
        .init(name: "team:raise-pr", detail: "Opens a pull request in the team's style.", hint: "", aliases: ["raise-pr"]),
        .init(name: "team:record-demo", detail: "Records a short video of a feature.", hint: "", aliases: ["record-demo"]),
        .init(name: "code-review", detail: "Reviews the current changes for bugs.", hint: "[low|medium|high]", aliases: ["review"]),
        .init(name: "simplify", detail: "Tidies up the changed code.", hint: "[target]", aliases: []),
        .init(name: "compact", detail: "Frees up context by summarizing the conversation so far.", hint: "", aliases: []),
    ])
    static var usage: Usage {
        let now = Date().timeIntervalSince1970
        return Usage(account: [.init(name: "Email", value: "sam@example.com"), .init(name: "Plan", value: "Claude Max")],
                     limits: [.init(name: "Session (5 hours)", percent: 28, resetsAt: now + 3600, high: false), .init(name: "Weekly (7 days)", percent: 82, resetsAt: now + 300_000, high: true),
                              .init(name: "Weekly Fable", percent: 16, resetsAt: now + 300_000, high: false)],
                     day: .init(tips: [.init(name: "Start fresh when you switch tasks", detail: "run /clear", percent: 87), .init(name: "Run fewer sessions at once", detail: "up to 7 at once", percent: 24)],
                                groups: [.init(name: "Skills", items: [.init(name: "/release-notes", detail: "", percent: 6)]), .init(name: "Agents", items: [.init(name: "Explore", detail: "", percent: 5)])]))
    }
    static let agents = [
        Agent(id: "1", name: "Explore", task: "Find where rain times are formatted", doing: "Reading src/forecast.ts", steps: 4, state: .working, startedAt: 0),
        Agent(id: "2", name: "General purpose", task: "Check the station time zones", doing: "Running npm test", steps: 2, state: .working, startedAt: 0),
        Agent(id: "3", name: "Explore", task: "List the forecast tests", doing: nil, steps: 6, state: .done, startedAt: 0),
    ]

    /// A picture to attach.
    @MainActor private static func chart() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 600, height: 800)).pngData { page in
            UIColor(red: 0.93, green: 0.95, blue: 1, alpha: 1).setFill(); page.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
            UIColor(red: 0.25, green: 0.35, blue: 0.75, alpha: 1).setFill()
            for (index, height) in [220, 400, 310, 520, 180].enumerated() { page.fill(CGRect(x: 60 + index * 100, y: 700 - height, width: 70, height: height)) }
        }
    }

    @MainActor static func model(_ screen: String) -> AppModel {
        let now = Date().timeIntervalSince1970
        func session(_ id: String, _ title: String, _ project: String, _ status: Status, _ mode: PromptMode, _ age: Double, phone: Bool = false, closed: Bool = false) -> Session {
            Session(id: id, title: title, project: project, path: "/Users/sam/Code/\(project)", status: status, mode: mode, fromPhone: phone, updatedAt: now - age, error: nil, closed: closed,
                    note: mode == .copy ? "VS Code started this session without Promptaway, so it has to move before you can prompt it. It stays the same conversation, but commands it left running in the background stop. To use it in VS Code again later, send a message in the same tab." : nil,
                    move: mode == .copy ? (status == .idle ? .ready : .busy) : nil)
        }
        let ask = Approval(id: "a", sessionId: "1", sessionTitle: "Fix the rain forecast", project: "weather-app", tool: "Bash", detail: "npm test -- --watch=false forecast", questions: nil)
        let question = Approval(id: "q", sessionId: "1", sessionTitle: "Fix the rain forecast", project: "weather-app", tool: "AskUserQuestion", detail: "", questions: [
            Question(text: "Which units should the forecast use?", choices: [Choice(label: "Metric", description: "Celsius and millimetres"), Choice(label: "Imperial", description: "Fahrenheit and inches")], many: false)])
        var sessions = [
            session("1", "Fix the rain forecast", "weather-app", screen == "chat" || screen == "queue" ? .working : .needsYou, .direct, 40),
            session("2", "Add offline maps", "trail-guide", .working, .direct, 190),
            session("3", "Tidy up the settings page", "weather-app", .idle, .direct, 1500, phone: true),
            session("4", "Write the release notes for spring", "trail-guide", screen == "busy" ? .working : .idle, .copy, 9000),
            session("5", "Speed up the photo import", "album", .idle, .direct, 100_000, closed: true),
        ]
        if screen == "empty" { sessions = [] }
        if screen == "queue" {
            sessions[0].canBackground = true
            sessions[0].queue = [Queued(id: "q1", text: "Then update the changelog", held: nil), Queued(id: "q2", text: "Also check the snow forecast", held: "Not sent, because you stopped Claude.")]
        }
        let items = [
            Item(id: "1", kind: "user", text: "The forecast shows rain a day late. Can you find out why?"),
            Item(id: "2", kind: "tool", text: "src/forecast.ts", tool: "Read", toolId: "t1"), Item(id: "3", kind: "result", text: "120 lines", toolId: "t1"),
            Item(id: "4", kind: "tool", text: "npm test", tool: "Bash", toolId: "t2"), Item(id: "5", kind: "result", text: "1 failed", toolId: "t2", failed: true),
            Item(id: "6", kind: "assistant", text: """
            ### Found it
            The dates are read as **UTC**, then shown in local time by `formatDay`. See [the docs](https://example.com).

            - Times after 22:00 move to the next day
            - Only rain is affected

            | Hour | Shown | Right |
            |---|---|---|
            | 21:00 | Mon | Mon |
            | 23:00 | Tue | Mon |

            ```ts
            const day = toLocalDay(reading.time, station.zone)
            ```
            Shall I fix it and add a test?
            """),
            Item(id: "7", kind: "user", text: "Yes please"),
        ]
        var state = MacState(macName: "Sam’s MacBook", readiness: Readiness(awake: true, power: true, restart: false, reachable: true), sessions: sessions)
        state.locked = screen == "locked"
        state.takesFiles = true
        state.away = Away()
        if screen == "lid" || screen == "trip" {
            state.away = Away(on: true, ready: screen == "lid", steps: [.init(id: "lid", state: .done, title: "Works with the lid closed", text: "Down to 10% battery."),
                .init(id: "power", state: .done, title: "Low Power Mode", text: "On. The battery lasts longer and the Mac stays cooler."),
                .init(id: "hotspot", state: screen == "lid" ? .done : .doing, title: "Your iPhone’s hotspot", text: screen == "lid" ? "Your Mac is connected to it." : "Looking for your iPhone")])
        }
        if screen == "lid" { state.readiness.power = false; state.battery = 45; state.lidClosed = true }
        if screen == "ask" { state.approvals = [ask] }
        if screen == "question" { state.approvals = [question] }
        let open = ["chat": "1", "ask": "1", "question": "1", "move": "4", "busy": "4", "queue": "1", "closed": "5", "hidden": "2", "skills": "3", "match": "3", "files": "3", "recap": "3", "failed": "3"][screen]
        let model = AppModel(demo: state, open: open, items: open == nil ? [] : items, online: screen != "offline", setup: setup, agents: screen == "chat" ? agents : [])
        if screen == "skills" { model.typed["3"] = "/" }
        if screen == "files" {
            model.typed["3"] = "Do these numbers match the chart?"
            model.fileProblem["3"] = "Claude can’t use “Budget.xlsx”. Photos, PDFs, CSV and other text files work. Save Excel and Word files as CSV or PDF first."
            Task {
                let problem = model.fileProblem["3"]
                await model.attach(chart(), name: "Photo", to: "3")
                await model.attach(Data("day,rain\n".utf8) + Data(repeating: 49, count: 48_000), name: "rain per day.csv", to: "3")
                await model.attach(Data("%PDF-1.4".utf8) + Data(repeating: 49, count: 2_300_000), name: "Weather report December.pdf", to: "3")
                model.fileProblem["3"] = problem
            }
        }
        if screen == "match" { model.typed["3"] = "/re" }
        model.setDemo(listHidden: screen == "hidden")
        if screen == "done" || screen == "recap" || screen == "failed" {
            let files = ["src/forecast.ts", "src/stations/zones.ts", "src/components/RainChart.tsx", "tests/forecast.test.ts", "CHANGELOG.md"]
            model.setDemo(bells: ["3"], unread: screen == "done" ? ["3"] : [], recap: screen == "done" ? nil : screen == "recap"
                ? Recap(seconds: 1122, outcome: "done", files: files, agents: 2, tests: .init(command: "npm test -- --watch=false", result: "passed", editsAfter: false), question: "Should I also update the snow forecast?")
                : Recap(seconds: 51, outcome: "failed", tests: .init(command: "npm test", result: "failed", editsAfter: true)))
        }
        let hot = screen == "mac"
        model.demoHealth = Health(cpu: hot ? 96 : 34, memory: 71, memoryUsed: 12_200_000_000, memoryTotal: 17_179_869_184, temperature: hot ? 97 : 58, heat: 0, peakCpu: 97, peakMemory: 83, peakTemperature: 98,
                                  busiest: [.init(name: "node", cpu: 61, memory: 0), .init(name: "Xcode", cpu: 12, memory: 0)], largest: [.init(name: "node", cpu: 0, memory: 3_100_000_000), .init(name: "Xcode", cpu: 0, memory: 1_900_000_000)])
        if screen == "pair" || screen == "link" { model.forgetDemo() }
        if screen == "link" { model.link = PairLink(host: "100.64.0.1", port: 4587, code: "demo-code") }
        return model
    }
}

/// The Lock Screen card for several situations. The Dynamic Island itself can only be seen on a phone.
private struct LiveDemo: View {
    var body: some View {
        let now = Date().timeIntervalSince1970
        func run(_ id: String, _ status: Status, _ outcome: String? = nil, agents: Int = 0) -> Session {
            Session(id: id, title: "Add offline maps", project: "", path: "", status: status, mode: .direct, fromPhone: false, updatedAt: now, error: nil, agents: agents, workingSince: outcome == nil ? now - 754 : nil, outcome: outcome)
        }
        let all: [[Session]] = [[run("a", .working)], [run("a", .working, agents: 2)], [run("a", .needsYou), run("b", .working), run("c", .working), run("d", .idle, "done")],
                                (0..<7).map { run("\($0)", .working) } + [run("x", .idle, "failed")], [run("a", .idle, "done"), run("b", .idle, "done")], [run("a", .idle, "stopped")]]
        return VStack(spacing: 10) {
            ForEach(all.indices, id: \.self) { index in
                if let note = Live.of(all[index])?.note { LiveCard(note: note, stale: index == 1).background(Night.sky, in: RoundedRectangle(cornerRadius: 24, style: .continuous)) }
            }
        }.padding(12).frame(maxHeight: .infinity).background(Color.gray)
    }
}

/// The small island as the phone puts it together, with the camera over the middle, and the widgets.
private struct CrabsDemo: View {
    var body: some View {
        let all: [Film.Scene] = [.run, .chase, .pile], start = Date().timeIntervalSince1970 - 312
        return VStack(spacing: 8) {
            ForEach(all, id: \.self) { scene in
                HStack(spacing: 0) {
                    Film(scene: scene, wide: 38, dot: 4 / 3)
                    Color(white: 0.12).frame(width: 126, height: 30)
                    Film(scene: scene, from: Film.wide - 38, wide: 38, dot: 4 / 3)
                }.foregroundStyle(.white).padding(.horizontal, 6).frame(height: 37).background(alignment: .leading) { Capsule().fill(.black).frame(width: 240) }
            }
            // Opened with a long press.
            ForEach([true, false], id: \.self) { asks in
                let rows: [LiveNote.Row] = [.init(id: "1", title: "Fix the rain forecast", project: "weather-app", state: asks ? .asks : .works, since: start), .init(id: "2", title: "Add offline maps", project: "trail-guide", state: .works, since: start + 200)] + (asks ? [.init(id: "3", title: "Speed up the photo import", project: "album", state: .done, since: nil)] : [])
                LiveList(note: LiveNote(rows: rows, more: asks ? 1 : 0, hidden: "", scene: asks ? "need" : "chase", waits: asks, works: !asks), stale: false).padding(.horizontal, 16).padding(.vertical, 20).frame(width: 408).background(.black, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
            }
            HStack(spacing: 12) {
                card(Board(hidden: "2 agents working", since: start, scene: "chase", active: true), .small, 170, 170)
                card(Board(), .small, 170, 170)
            }
            card(Board(hidden: "1 needs you, 2 working", since: start, scene: "need", active: true), .medium, 364, 170)
            card(Board(hidden: "An agent is working", since: start, scene: "run", active: true), .line, 172, 76)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.gray)
    }
    private func card(_ board: Board, _ size: BoardCard.Size, _ wide: CGFloat, _ high: CGFloat) -> some View {
        BoardCard(board: board, stale: false, size: size).padding(size == .line ? 8 : 16).frame(width: wide, height: high).background(.black, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

/// The island from outside, twice as large as on the phone.
private struct AroundDemo: View {
    var body: some View {
        VStack(spacing: 0) {
            ForEach([1, 2, 4, 0], id: \.self) { count in
                let list = (0..<max(count, 1)).map { Session(id: "\($0)", title: "", project: "", path: "", status: count == 0 ? .needsYou : .working, mode: .direct, fromPhone: false, updatedAt: 0, error: nil) }
                ZStack(alignment: .top) { Capsule().fill(.black).frame(width: 126, height: 37.3).padding(.top, 11.3); Around(sessions: list, room: 59.3) }
                    .frame(width: 215, height: 216).scaleEffect(2, anchor: .top).frame(height: 200, alignment: .top)
            }
        }.padding(.top, 60).frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.surface)
    }
}
#endif
