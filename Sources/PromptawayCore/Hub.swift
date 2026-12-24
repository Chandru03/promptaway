import AppKit
import Foundation
import Network

/// Owns all state. Everything here runs on one serial queue, so there are no locks.
public final class Hub: @unchecked Sendable {
    public struct MacState: Equatable, Sendable {
        public var snapshot = Snapshot()
        public var addresses = Addresses()
        public var devices: [Device] = []
        public var connectedPhones = 0
        public var available = true
        public var allowLocalNetwork = false
        public var claudeFound = true, claudeOutdated = false
        public var serverError: String?
        public var editor = EditorSetup.Status.notInstalled
        public var lid = LidStatus()
        public var joinsHotspot = true
        public init() {}
    }

    /// Called on the main queue, only when something changed.
    public var onChange: ((MacState) -> Void)?

    let queue = DispatchQueue(label: "promptaway.hub", qos: .userInitiated)
    let store: Store
    private let cli = ClaudeCLI()
    private let awake = AwakeKeeper()
    let lid: LidKeeper
    let away: AwayMode
    private let pathMonitor = NWPathMonitor()
    private var server: HTTPServer?
    private let webFolder: URL
    public let port: UInt16

    private var listed: [ClaudeCLI.Listed] = []
    private var runners: [String: Runner] = [:]
    private var own: [Int32: String] = [:]                // Claude processes we started, also ones still closing
    private var shared: [Int32: SharedSession] = [:]      // open in VS Code, by Claude's process id
    private var unreachable: [Int32: Date] = [:]          // since when joining has failed
    private var rejoinScheduled = false
    private var draining: Set<String> = [], closing: Set<Int32> = []
    private var approvals: [Approval] = []
    private var asked: [String: (input: [String: Any], by: Conversation)] = [:]
    private var editor = EditorSetup.Status.notInstalled
    private var errors: [String: String] = [:]
    private var modified: [String: Double] = [:]
    private var runs: [String: Run] = [:], endings: [String: String] = [:], settling = false
    private var saved: [Transcript.Saved] = [], lastScan = Date.distantPast, hasListed = false
    private var claudeFound = true, claudeOutdated = false, prepared = false
    private var serverError: String?
    private var addresses = Addresses()
    private var restartsAutomatically = false

    private var listeners: [UUID: Listener] = [:]
    private var followers: [String: Follower] = [:]
    private var drafts: [String: (reset: Bool, text: String)] = [:]
    private var agentNews: Set<String> = []
    private var looks: [String: (setup: Setup, at: Date)] = [:]        // by folder: what a session would start with
    private var looking: [String: [(Setup?) -> Void]] = [:]
    private var pairCodes: [String: Date] = [:]
    private var pairFailures: [Date] = []

    private var events: FSEventStreamRef?
    private var ticker: DispatchSourceTimer?
    private var listing = false, listAgain = false, lastListed = Date.distantPast, listScheduled = false
    private var publishScheduled = false, draftScheduled = false
    private var lastSent: MacState?
    private var screenLocked = InputControl.testing ? ProcessInfo.processInfo.environment["PROMPTAWAY_SCREEN_TEST"] != "windows" : Hub.isScreenLocked()
    private var lockWatchers: [NSObjectProtocol] = []
    /// Phones that watch the Mac's screen, and how to end each one's connection.
    private var watchers: [UUID: () -> Void] = [:], watchTurn = 0
    private var lidClosed: Bool?, lidMoved = Date.distantPast
    let spare = SpareDisplay()
    private let files: Files
    var patience = 20.0
    private var someoneLooks: Bool { listeners.values.contains { !$0.quiet } }

    /// A quiet one is a phone in a pocket: it hears only when an agent starts, stops or needs someone, and causes no extra work here.
    struct Listener { var device: String; var session: String?; var quiet = false; var send: (Data) -> Void; var close: () -> Void }

    public init(webFolder: URL, store: Store = Store()) {
        self.webFolder = webFolder
        self.store = store
        lid = LidKeeper(queue: queue, folder: store.folder)
        files = Files(store.folder.appendingPathComponent("files"))
        away = AwayMode(queue: queue, lid: lid)
        port = ProcessInfo.processInfo.environment["PROMPTAWAY_PORT"].flatMap(UInt16.init) ?? 4587
    }

    // MARK: Lifecycle

    public func start() {
        signal(SIGPIPE, SIG_IGN)
        // macOS says when the screen locks and unlocks, so phones can offer to unlock it.
        let center = DistributedNotificationCenter.default()
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            lockWatchers.append(center.addObserver(forName: Notification.Name(name), object: nil, queue: nil) { [weak self] _ in
                self?.queue.async { self?.screenLocked = locked; if !locked { self?.away.unlocked() }; self?.publish() }
            })
        }
        queue.async { [self] in
            addresses = .current()
            awake.set(store.state.available)
            lid.onChange = { [weak self] in self?.away.lidChanged(); self?.screenMayHaveMoved(); self?.publish() }
            lidClosed = lid.status.closed
            away.onChange = { [weak self] in self?.publish() }
            away.onSave = { [weak self] in self?.store.state.away = $0; self?.store.save() }
            away.joinsHotspot = store.state.joinsHotspot != false
            away.resume(store.state.away)
            for (pid, id) in store.state.running ?? [:] { if let pid = Int32(pid), Processes.isOurs(pid) { own[pid] = id } }
            editor = EditorSetup.status(home: store.folder)
            if editor == .on { EditorSetup.installLauncher(home: store.folder) }     // the app may have moved
            // Accept phones only once we know what's running, so none sees a half-empty list or has a prompt refused.
            cli.prepare { url in
                self.queue.async { [self] in
                    claudeFound = url != nil
                    claudeOutdated = cli.outdated
                    watchSessions()
                    refreshList()
                }
            }
            pathMonitor.pathUpdateHandler = { [weak self] _ in self?.networkChanged() }
            pathMonitor.start(queue: queue)
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 30, repeating: 30, leeway: .seconds(5))
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            ticker = timer
            publish()
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { [weak self] _ in
            self?.queue.async { self?.away.sleeps() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.queue.async { self?.away.woke(); self?.lid.update(); self?.restartServer(); self?.networkChanged(); self?.refreshList() }
        }
    }

    public func shutdown() {
        queue.sync {
            runners.values.forEach { $0.finish() }
            shared.values.forEach { $0.leave() }
            server?.stop()
            api?.close()
            awake.set(false)
            lid.leave()
            store.save()
        }
    }

    private func tick() {
        // Free Claude processes that have been quiet for five minutes. They resume on the next prompt.
        for runner in runners.values where canClose(runner) && runner.lastActive.timeIntervalSinceNow < -300 { release(runner) }
        scanSaved()
        if store.state.available, server?.isReady != true { restartServer() }
        editor = EditorSetup.status(home: store.folder)
        lid.update()         // macOS doesn't say when it clears the switch, so set it again
        away.look()
        networkChanged()
        refreshList()
    }

    private func networkChanged() {
        addresses = .current()
        publish()
    }

    private var api: API?

    private func startServer() {
        let api = api ?? API(hub: self, webFolder: webFolder)
        self.api = api
        let server = HTTPServer(port: port, queue: queue, admit: { [weak self] local, remote in
            guard let self else { return false }
            return AccessPolicy.allows(local: local, remote: remote, tailscale: self.addresses.tailscale, localNetwork: self.store.state.allowLocalNetwork)
        }, handler: { api.handle($0, $1) })
        server.limit = { [weak api] in api?.limit($0) ?? 0 }
        server.onState = { [weak self] error in self?.serverError = error; self?.publish() }
        self.server = server
        server.start()
    }

    private func restartServer() {
        guard store.state.available, prepared else { return }
        server?.stop()
        startServer()
    }

    // MARK: Settings used by the Mac app

    public func setAvailable(_ on: Bool) {
        queue.async { [self] in
            store.state.available = on
            store.save()
            awake.set(on)
            if !on { away.stop(because: "the Mac isn't available any more") }
            if on { restartServer() } else {
                listeners.values.forEach { $0.close() }
                listeners = [:]
                server?.stop(); server = nil; serverError = nil
                pruneFollowers()
            }
            publish()
        }
    }

    /// Away mode: works with the lid closed, saves power and joins the iPhone's hotspot, until the person is back.
    public func setAway(_ on: Bool) {
        queue.async { [self] in
            if on { if store.state.available { away.start() } } else { away.stop(because: "someone switched it off") }
            publish()
        }
    }

    public func setJoinsHotspot(_ on: Bool) {
        queue.async { [self] in
            store.state.joinsHotspot = on
            store.save()
            away.joinsHotspot = on
            publish()
        }
    }

    /// The person allowed or took back changing power settings.
    public func powerPermissionChanged() { queue.async { [self] in away.permissionChanged(); publish() } }

    /// Calls back on the main queue.
    public func readHealth(_ done: @escaping (Health) -> Void) { away.meter.read { health in DispatchQueue.main.async { done(health) } } }

    public func setAllowLocalNetwork(_ on: Bool) {
        queue.async { [self] in
            store.state.allowLocalNetwork = on
            store.save()
            restartServer()      // drops connections the new setting would refuse
            publish()
        }
    }

    /// Calls back on the main queue with a problem to show, or nil.
    public func setSharesWithEditor(_ on: Bool, _ done: @escaping (String?) -> Void) {
        queue.async { [self] in
            let problem = EditorSetup.set(on, home: store.folder)
            editor = EditorSetup.status(home: store.folder)
            publish()
            DispatchQueue.main.async { done(problem) }
        }
    }

    public func setRestartsAutomatically(_ on: Bool) {
        queue.async { [self] in restartsAutomatically = on; publish() }
    }

    public func removeDevice(_ id: String) {
        queue.async { [self] in
            store.state.devices.removeAll { $0.id == id }
            store.save()
            for (key, listener) in listeners where listener.device == id { listener.close(); listeners[key] = nil }
            publish()
        }
    }

    /// A pairing link works once and expires after five minutes.
    public func makePairingCode(_ done: @escaping (String) -> Void) {
        queue.async { [self] in
            let code = Store.randomToken()
            pairCodes = pairCodes.filter { $0.value > Date() }
            pairCodes[code] = Date().addingTimeInterval(300)
            DispatchQueue.main.async { done(code) }
        }
    }

    // MARK: Pairing and devices (hub queue)

    func pair(code: String, name: String) -> Result<String, HubError> {
        pairFailures.removeAll { $0.timeIntervalSinceNow < -60 }
        guard pairFailures.count < 10 else { return .failure(HubError(429, "Too many attempts. Wait a minute, then try again.")) }
        guard let expiry = pairCodes.removeValue(forKey: code), expiry > Date() else {
            pairFailures.append(Date())
            return .failure(HubError(403, "This pairing link has expired. Show a new code on your Mac."))
        }
        let token = Store.randomToken(), now = Date().timeIntervalSince1970
        store.state.devices.append(Device(id: UUID().uuidString, name: String(name.oneLine.prefix(40)), tokenHash: Store.hash(token), pairedAt: now, lastSeen: now))
        store.save()
        publish()
        return .success(token)
    }

    func device(token: String) -> Device? {
        let hash = Store.hash(token)
        guard let index = store.state.devices.firstIndex(where: { $0.tokenHash == hash }) else { return nil }
        let now = Date().timeIntervalSince1970
        if now - store.state.devices[index].lastSeen > 60 {
            store.state.devices[index].lastSeen = now
            store.save()
            publish()
        }
        return store.state.devices[index]
    }

    // MARK: Session list

    private func watchSessions() {
        guard events == nil else { return }
        let folder = Transcript.root.deletingLastPathComponent().appendingPathComponent("sessions").path
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        // The folder only tells us *when* to look. The documented command tells us *what* is running.
        guard let stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            Unmanaged<Hub>.fromOpaque(info!).takeUnretainedValue().refreshList()
        }, &context, [folder] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0,
           FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents)) else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        events = stream
    }

    func refreshList() {
        if listing { listAgain = true; return }
        // Look often while a phone is connected, rarely when nobody is watching.
        let gap = someoneLooks ? 2.0 : 12.0
        let wait = gap - Date().timeIntervalSince(lastListed)
        if wait > 0 {
            guard !listScheduled else { return }
            listScheduled = true
            queue.asyncAfter(deadline: .now() + wait) { self.listScheduled = false; self.refreshList() }
            return
        }
        listing = true
        cli.list { rows in
            self.queue.async { [self] in
                listing = false
                lastListed = Date()
                if let rows { claudeOutdated = false; apply(rows) }
                if !prepared {
                    prepared = true
                    if store.state.available { startServer() }
                }
                if listAgain { listAgain = false; refreshList() }
            }
        }
    }

    private func apply(_ rows: [ClaudeCLI.Listed]) {
        let openBefore = Set(listed.map(\.id))
        // The answer can be a moment old, and a joined session is open for as long as its process lives.
        let known = Set(rows.map(\.pid))
        // Ours first: one that exits between these two lines must not look like someone else's.
        let ours = own.filter { Processes.isOurs($0.key) }
        listed = rows.filter { $0.pid == 0 || Processes.isAlive($0.pid) }
            + listed.filter { shared[$0.pid] != nil && !known.contains($0.pid) && Processes.isAlive($0.pid) }
        if ours != own { own = ours; saveOwn() }
        hasListed = true
        if !openBefore.isSubset(of: listed.map(\.id)) { lastScan = .distantPast }      // one was closed, so look for it
        joinShared()
        // Someone opened a session we had continued. It's theirs again as soon as the turn is over.
        for row in elsewhere { if let runner = runners[row.id], !runner.stream.isBusy { release(runner) } }
        for row in elsewhere where moving.contains(row.id) && (isIdle(row) || canJoin(row)) { takeOver(row) { _ in } }
        for id in moving where !listed.contains(where: { $0.id == id }) { setMoving(id, false) }
        updateModified()
        scanSaved()
        (store.state.queues ?? [:]).keys.forEach(drain)
        publish()
    }

    private func saveOwn() {
        store.state.running = Dictionary(uniqueKeysWithValues: own.map { (String($0.key), $0.value) })
        store.save()
    }

    /// An earlier process for this conversation that hasn't finished closing. Never start a second one beside it.
    private func isClosing(_ id: String) -> Bool {
        own.contains { $0.value == id && $0.key != runners[id]?.pid && Processes.isOurs($0.key) }
    }

    /// Nothing runs in it that closing would stop.
    private func canClose(_ runner: Runner) -> Bool { !runner.stream.isBusy && !runner.stream.hasBackground }

    /// From here on nothing is sent to it, so a prompt can't be lost while it closes.
    private func release(_ runner: Runner) {
        runner.finish()
        if runners[runner.sessionId] === runner { runners[runner.sessionId] = nil }
    }

    /// Looks for closed sessions, but only while a phone is there to see them.
    private func scanSaved() {
        guard someoneLooks, lastScan.timeIntervalSinceNow < -20 else { return }
        lastScan = Date()
        Transcript.recent { found in self.queue.async { self.saved = found; self.publish() } }
    }

    private var closed: [Transcript.Saved] {
        guard hasListed else { return [] }       // until then, an open session could look closed
        let others = Set(listed.map(\.id) + store.state.sessions.map(\.id))
        return Array(saved.lazy.filter { !others.contains($0.id) }.prefix(15))
    }

    /// A process can exit at any moment. Its session is closed then, not open somewhere we can't reach.
    private func dropExited() {
        let gone = listed.filter { $0.pid != 0 && !Processes.isAlive($0.pid) }
        guard !gone.isEmpty else { return }
        listed.removeAll { row in gone.contains { $0.pid == row.pid } }
        for row in gone where !saved.contains(where: { $0.id == row.id }) {
            saved.insert(.init(id: row.id, cwd: row.cwd, title: row.name ?? "Untitled session", updatedAt: modified[row.id] ?? row.startedAt / 1000), at: 0)
        }
        lastScan = .distantPast; scanSaved()
    }

    /// Joins conversations that VS Code started through our bridge.
    private func joinShared() {
        dropExited()
        for row in elsewhere {
            if let session = shared[row.pid] { if row.status == "idle" { session.confirmIdle() }; continue }
            let pid = row.pid
            shared[pid] = SharedSession(pid: pid, home: store.folder, queue: queue) { [weak self] event in
                guard let self, let session = self.shared[pid] else { return }
                // The person can switch conversations inside VS Code, so look the id up each time.
                guard let id = self.listed.first(where: { $0.pid == pid })?.id else { return }
                self.handle(event, session: id, from: session)
            }
            if shared[pid] != nil { unreachable[pid] = nil }
            else if canJoin(row) { if unreachable[pid] == nil { unreachable[pid] = Date() }; rejoinSoon() }
        }
        for (pid, session) in shared where !listed.contains(where: { $0.pid == pid }) { session.leave(); shared[pid] = nil }
        unreachable = unreachable.filter { entry in listed.contains { $0.pid == entry.key } }
        updateWatching()
    }

    private func canJoin(_ row: ClaudeCLI.Listed) -> Bool { SharedSession.canJoin(pid: row.pid, home: store.folder) }

    /// Tries again quickly for ten seconds. After that the regular look at the list keeps trying.
    private func rejoinSoon() {
        guard !rejoinScheduled, unreachable.values.contains(where: { $0.timeIntervalSinceNow > -10 }) else { return }
        rejoinScheduled = true
        queue.asyncAfter(deadline: .now() + 0.3) { self.rejoinScheduled = false; self.joinShared(); self.publish() }
    }

    private func isIdle(_ row: ClaudeCLI.Listed) -> Bool { row.status == "idle" && row.waitingFor == nil }

    /// Why a session that's open elsewhere can't be prompted. Says only what we know to be true.
    private func note(for row: ClaudeCLI.Listed) -> (text: String, needsReload: Bool) {
        let path = Processes.path(row.pid)
        if canJoin(row) { return ("Your Mac can't reach this session right now. It keeps trying.", false) }
        if path.contains("/.vscode/extensions/") {
            return ("VS Code started this session without Promptaway, so it has to move before you can prompt it. It stays the same conversation, but commands it left running in the background stop. To use it in VS Code again later, send a message in the same tab.", editor == .on)
        }
        return ("This session is open in \(path.contains("/extensions/") ? "another editor" : "a terminal"), so it has to move before you can prompt it. It stays the same conversation, but it closes there, and commands it left running in the background stop.", false)
    }

    /// Live text is only sent across while a phone has that conversation open.
    private func updateWatching() {
        let open = Set(listeners.values.compactMap(\.session))
        for row in listed { shared[row.pid]?.watching = open.contains(row.id) }
    }

    private func updateModified() {
        for (id, cwd) in listed.map({ ($0.id, $0.cwd) }) + store.state.sessions.map({ ($0.id, $0.cwd) }) {
            guard let url = Transcript.locate(id: id, cwd: cwd),
                  let date = try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date else { continue }
            modified[id] = date.timeIntervalSince1970
        }
    }

    /// Sessions open in an editor or terminal, not ones Promptaway runs.
    private var elsewhere: [ClaudeCLI.Listed] { listed.filter { own[$0.pid] == nil } }

    static func onePerSession(_ rows: [ClaudeCLI.Listed], reachable: (ClaudeCLI.Listed) -> Bool) -> [ClaudeCLI.Listed] {
        var seen = Set<String>()
        return (rows.filter(reachable) + rows.filter { !reachable($0) && $0.status != "idle" } + rows).filter { seen.insert($0.id).inserted }
    }

    private func sessions() -> [SessionInfo] {
        let home = NSHomeDirectory()
        func short(_ path: String) -> String { path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path }
        // The same conversation can be open twice, such as in VS Code and a terminal. List it once, and prefer the one we can reach.
        let outside = Self.onePerSession(elsewhere) { shared[$0.pid] != nil || canJoin($0) }
        let outsideIds = Set(outside.map(\.id))
        let week = Date().timeIntervalSince1970 - 7 * 86_400

        // Ours, but from before a restart: it can still be finishing its turn.
        let finishing = Set(listed.filter { own[$0.pid] != nil && $0.status != "idle" }.map(\.id))

        var result = store.state.sessions.filter { !outsideIds.contains($0.id) && ($0.updatedAt > week || runners[$0.id] != nil) }.suffix(20).map { session in
            SessionInfo(id: session.id, title: session.title, project: (session.cwd as NSString).lastPathComponent, path: short(session.cwd),
                        status: approvals.contains { $0.sessionId == session.id } ? .needsYou : (runners[session.id]?.isWorking ?? finishing.contains(session.id)) ? .working : .idle,
                        promptMode: .direct, startedFromPhone: session.reopened != true, updatedAt: max(session.updatedAt, modified[session.id] ?? 0), error: errors[session.id],
                        agents: working(runners[session.id]), queue: waiting(for: session.id), canBackground: runners[session.id]?.stream.canBackground == true)
        }
        result += outside.map { row in
            if let live = shared[row.pid] {
                let mine = approvals.contains { $0.sessionId == row.id }
                return SessionInfo(id: row.id, title: row.name ?? "Untitled session", project: (row.cwd as NSString).lastPathComponent, path: short(row.cwd),
                                   status: mine ? .needsYou : live.isWorking ? .working : .idle, promptMode: .direct, startedFromPhone: false,
                                   updatedAt: modified[row.id] ?? row.startedAt / 1000, error: errors[row.id], agents: working(live),
                                   queue: waiting(for: row.id), canBackground: live.stream.canBackground)
            }
            // The connection dropped for a moment. Prompts wait for it, so nothing changes for the person.
            if canJoin(row), (unreachable[row.pid] ?? Date()).timeIntervalSinceNow > -10 {
                return SessionInfo(id: row.id, title: row.name ?? "Untitled session", project: (row.cwd as NSString).lastPathComponent, path: short(row.cwd),
                                   status: row.status == "idle" ? .idle : .working, promptMode: .direct, startedFromPhone: false,
                                   updatedAt: modified[row.id] ?? row.startedAt / 1000, queue: waiting(for: row.id))
            }
            let isMoving = moving.contains(row.id)
            let note = note(for: row)
            let status: SessionStatus = row.waitingFor != nil || row.status == "waiting" ? .waitingAtMac : row.status == "idle" ? .idle : .working
            return SessionInfo(id: row.id, title: row.name ?? "Untitled session", project: (row.cwd as NSString).lastPathComponent, path: short(row.cwd),
                               status: status, promptMode: isMoving ? .direct : status == .idle && !canJoin(row) ? .copy : .blocked, startedFromPhone: false,
                               updatedAt: modified[row.id] ?? row.startedAt / 1000, error: errors[row.id], note: isMoving ? nil : note.text, needsReload: note.needsReload,
                               move: isMoving ? .pending : canJoin(row) ? nil : status == .idle ? .ready : .busy, queue: waiting(for: row.id))
        }
        result += closed.map {
            SessionInfo(id: $0.id, title: $0.title, project: ($0.cwd as NSString).lastPathComponent, path: short($0.cwd), status: .idle,
                        promptMode: .direct, startedFromPhone: false, updatedAt: $0.updatedAt, closed: true, queue: waiting(for: $0.id))
        }
        let order: [SessionStatus: Int] = [.needsYou: 0, .waitingAtMac: 1, .working: 2, .idle: 3]
        return result.sorted { (order[$0.status]!, -$0.updatedAt) < (order[$1.status]!, -$1.updatedAt) }
    }

    private func working(_ live: Conversation?) -> Int { live?.stream.agents.filter { $0.state == "working" }.count ?? 0 }

    func snapshot() -> Snapshot {
        dropExited()
        var result = Snapshot()
        result.macName = Host.current().localizedName ?? "Mac"
        result.editorConnected = editor == .on
        result.readiness.awake = awake.isHeld
        result.locked = screenLocked
        result.readiness.power = lid.power.plugged
        result.readiness.lid = lid.status.holds && lid.status.sure
        result.battery = lid.power.battery
        result.lidClosed = lid.status.closed
        result.away = away.status
        result.notices = away.notices
        result.readiness.restart = restartsAutomatically
        result.readiness.reachable = store.state.available && addresses.tailscale != nil && serverError == nil
        result.sessions = followRuns(sessions())
        result.approvals = approvals
        return result
    }

    /// Adds since when each session works, or when it was done.
    private func followRuns(_ sessions: [SessionInfo]) -> [SessionInfo] {
        let now = Date().timeIntervalSince1970
        if runs.count > 200 { let known = Set(sessions.map(\.id)); runs = runs.filter { known.contains($0.key) } }
        let result = sessions.map { session in
            var session = session
            // While a connection is being repaired we don't know, so nothing starts or ends.
            if !listed.contains(where: { $0.id == session.id && unreachable[$0.pid] != nil }) {
                runs[session.id] = Run.follow(runs[session.id], busy: session.isBusy, now: now, outcome: endings[session.id])
            }
            guard let run = runs[session.id] else { return session }
            if let end = run.finishedAt { session.finishedAt = end; session.outcome = run.outcome } else { session.workingSince = run.startedAt }
            return session
        }
        if !settling, runs.values.contains(where: { $0.quietSince != nil && $0.finishedAt == nil }) {
            settling = true
            queue.asyncAfter(deadline: .now() + Run.settle + 0.1) { self.settling = false; self.publish() }
        }
        return result
    }

    /// Folders a phone may start a new session in: only ones already in use with Claude.
    private func folder(for path: String) -> String? {
        let known = Set(listed.map(\.cwd) + store.state.sessions.map(\.cwd) + closed.map(\.cwd))
        return known.first { $0 == path || ($0 as NSString).abbreviatingWithTildeInPath == path }
    }

    // MARK: The screen of a closed Mac

    /// Makes sure there's a screen to show. With the lid closed and no other display, that's one made of software.
    func prepareScreen(_ done: @escaping (HubError?) -> Void) {
        guard !InputControl.testing, lid.status.closed, !spare.hasOtherScreen else { return done(nil) }
        // Adding and removing a display makes macOS decide anew whether a closed Mac may sleep. Only away mode with its approval survives that.
        guard lid.status.sure else {
            return done(HubError(409, PowerPermission.isAllowed
                ? "Your Mac’s lid is closed, so its screen is off. Start away mode to see it from here."
                : "Your Mac’s lid is closed, so its screen is off. To see it from here, open Promptaway on your Mac once and click Allow under Away mode."))
        }
        watchTurn += 1
        // A lid that just closed is still turning its display off and locking.
        queue.asyncAfter(deadline: .now() + max(0, 3 + lidMoved.timeIntervalSinceNow)) { [self] in
            spare.show { [weak self] works in
                self?.queue.async {
                    guard let self else { return }
                    if !self.lid.status.closed { self.spare.remove(); return done(nil) }      // opened meanwhile
                    if self.watchers.isEmpty { self.leaveSpare() }                            // in case the phone is gone already
                    done(works ? nil : HubError(409, SpareDisplay.isAsleep ? Self.asleep : "Your Mac’s lid is closed, and macOS didn’t give it another screen. Your sessions still work."))
                }
            }
        }
    }

    static let asleep = "Your Mac’s screen went to sleep with the lid closed, and macOS only wakes it when someone opens the lid. Your sessions still work."

    func watch(_ end: @escaping () -> Void) -> UUID { let id = UUID(); watchers[id] = end; watchTurn += 1; return id }
    func unwatch(_ id: UUID) { if watchers.removeValue(forKey: id) != nil, watchers.isEmpty { leaveSpare() } }

    /// Phones come back by themselves, and then get the screen there is now.
    func restartWatchers() { Array(watchers.values).forEach { $0() } }

    /// A phone that lost its connection for a moment finds everything as it was. After that, the Mac locks and the display goes.
    private func leaveSpare() {
        watchTurn += 1
        let turn = watchTurn
        queue.asyncAfter(deadline: .now() + patience) { [self] in
            guard turn == watchTurn, spare.id != nil else { return }
            if lid.status.closed { away.lock() }
            queue.asyncAfter(deadline: .now() + 1.5) { [self] in if turn == watchTurn { removeSpare() } }
        }
    }

    private func removeSpare() { spare.remove { [weak self] in self?.queue.async { self?.lid.update() } } }

    func screenMayHaveMoved() {
        guard lid.status.closed != lidClosed else { return }
        lidClosed = lid.status.closed
        lidMoved = Date()
        if !lid.status.closed, spare.id != nil {
            // Whoever opens the lid must not find a Mac that the phone unlocked.
            away.lock()
            removeSpare()
        }
        restartWatchers()
    }

    static func isScreenLocked() -> Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
    }

    /// Asked right before a password is typed, rather than trusting the last notification.
    var isLocked: Bool { InputControl.testing ? screenLocked : Hub.isScreenLocked() }

    /// Tests have no real lock screen: unlocking just says it worked.
    func testUnlocked() { queue.asyncAfter(deadline: .now() + 0.5) { self.screenLocked = false; self.publish() } }

    /// Through Tailscale's encryption or from this Mac itself. The local network option is plain HTTP.
    func isEncrypted(local: String, remote: String) -> Bool {
        guard let remote = IPv4(remote) else { return false }
        if remote.isLoopback { return true }
        return remote.isTailscale && addresses.tailscale.flatMap(IPv4.init) == IPv4(local)
    }

    // MARK: Publishing

    func publish() {
        guard !publishScheduled else { return }
        publishScheduled = true
        queue.asyncAfter(deadline: .now() + 0.15) { [self] in
            publishScheduled = false
            var state = MacState()
            state.snapshot = snapshot()
            state.addresses = addresses
            state.devices = store.state.devices
            state.connectedPhones = Set(listeners.values.map(\.device)).count
            state.available = store.state.available
            state.allowLocalNetwork = store.state.allowLocalNetwork
            state.claudeFound = claudeFound
            state.claudeOutdated = claudeOutdated
            state.serverError = serverError
            state.editor = editor
            state.lid = lid.status
            state.joinsHotspot = away.joinsHotspot
            guard state != lastSent else { return }
            if state.snapshot != lastSent?.snapshot {
                broadcast(["type": "state", "state": Hub.object(state.snapshot)]) { !$0.quiet }
                let quiet = state.snapshot.quiet
                if quiet != lastSent?.snapshot.quiet { broadcast(["type": "state", "state": Hub.object(quiet)]) { $0.quiet } }
            }
            lastSent = state
            DispatchQueue.main.async { self.onChange?(state) }
        }
    }

    static func object<T: Encodable>(_ value: T) -> Any {
        (try? JSONEncoder().encode(value)).flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? NSNull()
    }

    private func broadcast(_ message: [String: Any], session: String) { broadcast(message) { $0.session == session } }

    private func broadcast(_ message: [String: Any], to wanted: (Listener) -> Bool) {
        let those = listeners.values.filter(wanted)
        guard !those.isEmpty, let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        those.forEach { $0.send(data) }
    }

    func addListener(_ listener: Listener) -> UUID {
        let id = UUID()
        listeners[id] = listener
        if let session = listener.session { follow(session) }
        updateWatching()
        if let data = try? JSONSerialization.data(withJSONObject: ["type": "state", "state": Hub.object(listener.quiet ? snapshot().quiet : snapshot())]) { listener.send(data) }
        if let session = listener.session { showSetup(session) }
        refreshList()
        scanSaved()
        publish()
        return id
    }

    func removeListener(_ id: UUID) {
        guard listeners.removeValue(forKey: id) != nil else { return }
        pruneFollowers()
        publish()
    }

    private func pruneFollowers() {
        let open = Set(listeners.values.compactMap(\.session))
        for (id, follower) in followers where !open.contains(id) { follower.close(); followers[id] = nil }
        updateWatching()
    }

    // MARK: Conversations

    private func cwd(of id: String) -> String? {
        listed.first { $0.id == id }?.cwd ?? store.state.sessions.first { $0.id == id }?.cwd ?? saved.first { $0.id == id }?.cwd
    }

    /// Reads recent messages away from the hub queue, because files can be large.
    func messages(_ id: String, done: @escaping (Result<[TranscriptItem], HubError>) -> Void) {
        guard let cwd = cwd(of: id) else { return done(.failure(HubError(404, "This session is no longer on your Mac."))) }
        DispatchQueue.global(qos: .userInitiated).async {
            let items = Transcript.locate(id: id, cwd: cwd).map { Transcript.tail($0) } ?? []
            self.queue.async { done(.success(items)) }
        }
    }

    /// What the last finished run did, read from the conversation when someone asks.
    func recap(_ id: String, done: @escaping (Result<Recap, HubError>) -> Void) {
        guard let cwd = cwd(of: id) else { return done(.failure(HubError(404, "This session is no longer on your Mac."))) }
        guard let run = runs[id], let end = run.finishedAt else { return done(.failure(HubError(409, "This session hasn't finished anything yet."))) }
        DispatchQueue.global(qos: .userInitiated).async {
            let since = Recap.stamp(run.startedAt - 5)       // Claude's clock and ours note the same moment slightly apart
            let items = Transcript.locate(id: id, cwd: cwd).map { Transcript.tail($0, limit: .max) { $0.kind == "user" && ($0.time ?? since) < since } } ?? []
            let own = Recap.since(since, items), started = min(run.startedAt, own.first?.time.flatMap(Recap.time) ?? run.startedAt)
            let recap = Recap(own, cwd: cwd, seconds: end - started, outcome: run.outcome)
            self.queue.async { done(.success(recap)) }
        }
    }

    /// Starts with the live connection, before the phone loads messages, so nothing falls in between.
    private func follow(_ id: String) {
        guard followers[id] == nil, let cwd = cwd(of: id) else { return }
        let start = Transcript.locate(id: id, cwd: cwd).map { Transcript.lineEnd($0) } ?? 0
        followers[id] = Follower(queue: queue, from: start, find: { Transcript.locate(id: id, cwd: cwd) }) { [weak self] items in
            self?.broadcast(["type": "items", "session": id, "items": Hub.object(items)], session: id)
        }
    }

    // MARK: Model, effort, mode and agents

    /// Tells a phone that just opened a session what it's set to and which agents it has.
    private func showSetup(_ id: String) {
        if let live = conversation(id) {
            if live.stream.setup.isKnown || live.stream.setup.note != nil { sendSetup(live.stream.setup, id) }       // otherwise it follows when Claude answers
            sendAgents(id)
        } else if !elsewhere.contains(where: { $0.id == id }), let cwd = cwd(of: id) {
            look(cwd) { [self] setup in if let setup, conversation(id) == nil { sendSetup(setup.with(store.state.picks?[id]), id) } }
        }
    }

    private func sendSetup(_ setup: Setup, _ id: String) {
        func send(_ setup: Setup) { broadcast(["type": "setup", "session": id, "setup": Hub.object(setup)], session: id) }
        send(setup)
        // A session whose bridge is older than the list of skills. The same folder gives the same skills.
        guard setup.commands.isEmpty, listeners.values.contains(where: { $0.session == id }), let cwd = cwd(of: id) else { return }
        look(cwd) { [self] found in
            guard let found, !found.commands.isEmpty else { return }
            var full = conversation(id)?.stream.setup ?? setup
            if full.commands.isEmpty { full.commands = found.commands }
            send(full)
        }
    }
    private func sendAgents(_ id: String) { broadcast(["type": "agents", "session": id, "agents": Hub.object(conversation(id)?.stream.agents ?? [])], session: id) }

    /// Asks Claude Code what it offers in a folder, without a conversation. Takes under a second, and is kept for five minutes.
    private func look(_ cwd: String, done: @escaping (Setup?) -> Void) {
        if let known = looks[cwd], known.at.timeIntervalSinceNow > -300 { return done(known.setup) }
        if looking[cwd] != nil { looking[cwd]!.append(done); return }
        looking[cwd] = [done]
        visit(cwd) { [self] runner in
            if let setup = runner?.stream.setup, setup.isKnown { looks[cwd] = (setup, Date()) }
            runner?.finish()
            looking.removeValue(forKey: cwd)?.forEach { $0(looks[cwd]?.setup) }
        }
    }

    /// Starts Claude without a conversation and hands it over once it's ready. Whoever gets it must finish it.
    private func visit(_ cwd: String, use: @escaping (Runner?) -> Void) {
        var runner: Runner?, handed = false
        func hand(_ ready: Runner?) {
            guard !handed else { return }
            handed = true
            if ready == nil { runner?.finish() }
            use(ready)
        }
        runner = Runner(cli: cli, sessionId: "", cwd: cwd, start: .look, queue: queue) { [weak self] event in
            switch event {
            case .setup: hand(runner)
            case .ended:
                if let pid = runner?.pid { self?.own[pid] = nil; self?.saveOwn() }
                hand(nil)
                runner = nil
            default: break
            }
        }
        guard let runner else { return hand(nil) }
        own[runner.pid] = "look"            // so it's never listed as someone's session
        saveOwn()
        queue.asyncAfter(deadline: .now() + 12) { hand(nil) }
    }

    /// Asks the session's own Claude, because sessions can have different logins. Without one, a short-lived Claude answers for this Mac's login.
    func usage(_ id: String?, details: Bool, done: @escaping (Result<[String: Any], HubError>) -> Void) {
        func answer(_ result: Result<Usage, HubError>) { done(result.map { ["usage": Hub.object($0)] }) }
        if let id, let stream = conversation(id)?.stream, stream.tellsUsage, stream.setup.isKnown { return stream.usage(details: details, done: answer) }
        visit(id.flatMap(cwd(of:)) ?? NSHomeDirectory()) { runner in
            guard let runner else { return answer(.failure(HubError(503, "Your Mac couldn't ask Claude for your usage. Try again."))) }
            runner.stream.usage(details: details) { runner.finish(); answer($0) }
        }
    }

    /// For the new session screen.
    func setup(folder path: String, done: @escaping (Result<[String: Any], HubError>) -> Void) {
        guard let cwd = folder(for: path) else { return done(.failure(HubError(403, "Choose a project that's already open on your Mac."))) }
        look(cwd) { done($0.map { .success(["setup": Hub.object($0)]) } ?? .failure(HubError(503, "Your Mac couldn't read Claude's settings. Try again."))) }
    }

    func change(_ id: String, _ picks: Setup.Picks, done: @escaping (Result<[String: Any], HubError>) -> Void) {
        func answer(_ setup: Setup) { done(.success(["setup": Hub.object(setup)])) }
        if let live = conversation(id) {
            let now = live.stream.setup
            guard now.isKnown else { return done(.failure(HubError(409, now.note ?? "Claude is still starting. Try again in a moment."))) }
            if let problem = now.problem(with: picks) { return done(.failure(HubError(400, problem))) }
            return live.stream.change(picks) { result in
                switch result {
                case .success: answer(live.stream.setup)
                case .failure(let error): done(.failure(error))
                }
            }
        }
        if let row = elsewhere.first(where: { $0.id == id }) { return done(.failure(HubError(409, note(for: row).text))) }
        guard let cwd = cwd(of: id) else { return done(.failure(HubError(404, "This session is no longer on your Mac."))) }
        look(cwd) { [self] base in
            guard conversation(id) == nil else { return change(id, picks, done: done) }      // it started meanwhile
            guard let base else { return done(.failure(HubError(503, "Your Mac couldn't read Claude's settings. Try again."))) }
            let now = base.with(store.state.picks?[id])
            if let problem = now.problem(with: picks) { return done(.failure(HubError(400, problem))) }
            let next = now.with(picks)
            remember(next.picks, for: id)
            sendSetup(next, id)
            answer(next)
        }
    }

    /// Kept per session, so it opens again with the same model, effort and mode.
    private func remember(_ picks: Setup.Picks, for id: String) {
        guard !picks.isEmpty, store.state.picks?[id] != picks else { return }
        var all = store.state.picks ?? [:]
        all[id] = picks
        if all.count > 200 {
            let known = Set(listed.map(\.id) + store.state.sessions.map(\.id) + saved.map(\.id) + [id])
            all = all.filter { known.contains($0.key) }
        }
        store.state.picks = all
        store.save()
    }

    // MARK: Actions

    private func conversation(_ id: String) -> Conversation? {
        runners[id] ?? listed.first { $0.id == id && shared[$0.pid] != nil }.flatMap { shared[$0.pid] }     // the one we can reach, if it's open twice
    }

    // Prompts written while Claude works. We hold them, not Claude, so they can be seen, removed and survive a restart.

    private func waiting(for id: String) -> [QueuedPrompt] { store.state.queues?[id] ?? [] }

    private func setQueue(_ id: String, _ prompts: [QueuedPrompt]) {
        var all = store.state.queues ?? [:]
        all[id] = prompts.isEmpty ? nil : prompts
        store.state.queues = all
        store.save()
        publish()
    }

    /// Stops the queue until the person decides, because what came before didn't end well.
    private func hold(_ id: String, _ reason: String) {
        var prompts = waiting(for: id)
        guard !prompts.isEmpty else { return }
        prompts[0].held = reason
        setQueue(id, prompts)
    }

    func prompt(_ id: String, _ prompt: Prompt, receipt: String, copy: Bool, done: @escaping (Result<String, HubError>) -> Void) {
        if let earlier = store.state.receipts[receipt] { return done(.success(earlier)) }
        guard !copy, conversation(id)?.isWorking == true || moving.contains(id) || !waiting(for: id).isEmpty else {
            return open(id, prompt, receipt: receipt, copy: copy, done: done)
        }
        guard waiting(for: id).count < 20 else { return done(.failure(HubError(409, "20 prompts are already waiting. Remove one first."))) }
        store.remember(receipt: receipt, session: id)
        setQueue(id, waiting(for: id) + [QueuedPrompt(id: receipt, text: prompt.text, files: prompt.files.isEmpty ? nil : prompt.files)])
        done(.success(id))
        drain(id)
    }

    /// Sends the next waiting prompt when Claude is free.
    private func drain(_ id: String) { drain(id, patience: 5) }
    private func drain(_ id: String, patience: Double) {
        guard let next = waiting(for: id).first, next.held == nil, !draining.contains(id), !moving.contains(id), hasListed else { return }
        if let live = conversation(id) {
            // Just after joining we don't know yet whether it's working, so ask the list too.
            guard !live.isWorking, live is Runner || listed.contains(where: { $0.id == id && isIdle($0) }) else { return }
        }
        draining.insert(id)
        // If the session has just closed, give an editor that's reloading time to open it again.
        queue.asyncAfter(deadline: .now() + (conversation(id) == nil ? patience : 0)) { [self] in
            guard waiting(for: id).first == next, conversation(id)?.isWorking != true else { draining.remove(id); return }
            open(id, Prompt(text: next.text, files: next.files ?? []), receipt: "queued-" + next.id, copy: false) { [self] result in
                draining.remove(id)
                switch result {
                case .success: setQueue(id, waiting(for: id).filter { $0.id != next.id })
                case .failure(let error): hold(id, error.message)
                }
            }
        }
    }

    /// Puts one prompt first and stops the current turn, so it goes at once.
    func sendNow(_ id: String, _ promptId: String) -> Result<Void, HubError> {
        var prompts = waiting(for: id)
        guard let index = prompts.firstIndex(where: { $0.id == promptId }) else { return .failure(HubError(409, "This prompt was already sent or removed.")) }
        var first = prompts.remove(at: index)
        first.held = nil
        setQueue(id, [first] + prompts)
        if moving.contains(id), let row = elsewhere.first(where: { $0.id == id }) { takeOver(row) { _ in } }
        else if let live = conversation(id), live.isWorking { interrupt(id, live) }
        else { drain(id) }
        return .success(())
    }

    func unqueue(_ id: String, _ promptId: String) -> Result<Void, HubError> {
        guard waiting(for: id).contains(where: { $0.id == promptId }) else { return .failure(HubError(409, "This prompt was already sent.")) }
        let held = waiting(for: id).first?.held
        waiting(for: id).first { $0.id == promptId }?.files?.forEach { files.remove($0.id) }
        setQueue(id, waiting(for: id).filter { $0.id != promptId })
        if let held { hold(id, held) }       // removing one prompt doesn't release the others
        drain(id)
        return .success(())
    }

    func background(_ id: String) -> Result<Void, HubError> {
        guard let live = conversation(id), live.stream.canBackground else { return .failure(HubError(409, "Nothing is running that can move to the background.")) }
        live.background()
        return .success(())
    }

    // Moving a session we can't join. The old process always ends before ours starts, so there's never a second one.

    private var moving: [String] { store.state.moving ?? [] }

    private func setMoving(_ id: String, _ on: Bool) {
        store.state.moving = moving.filter { $0 != id } + (on ? [id] : [])
        store.save()
        publish()
    }

    func move(_ id: String, now: Bool, done: @escaping (Result<Void, HubError>) -> Void) {
        cli.list { rows in
            self.queue.async { [self] in
                guard let rows else { return done(.failure(HubError(503, "Your Mac couldn't check this session. Try again."))) }
                apply(rows)
                guard let row = elsewhere.first(where: { $0.id == id }), !canJoin(row) else { return done(.success(())) }    // nothing in the way any more
                guard now || isIdle(row) else { setMoving(id, true); return done(.success(())) }
                takeOver(row, done)
            }
        }
    }

    /// Asks the other Claude to close, and carries on with its conversation once it has. Only ever because the person asked.
    /// SIGINT first: Claude then ends any turn the way Stop does and exits with 0, which VS Code takes as a normal end
    /// and shows nothing. SIGTERM (exit 143) makes VS Code say "Claude Code stopped unexpectedly", so it's only the fallback.
    /// Neither makes VS Code start Claude again by itself. Never SIGKILL.
    private func takeOver(_ row: ClaudeCLI.Listed, _ done: @escaping (Result<Void, HubError>) -> Void) {
        guard !canJoin(row) else { setMoving(row.id, false); return done(.success(())) }
        guard closing.insert(row.pid).inserted else { return done(.success(())) }
        let isTheirs = { [self] in row.pid > 1 && own[row.pid] == nil && Processes.path(row.pid).contains("claude") }
        guard isTheirs(), kill(row.pid, SIGINT) == 0 || errno == ESRCH else {
            closing.remove(row.pid); setMoving(row.id, false)
            return done(.failure(HubError(503, "Your Mac couldn't close this session, so nothing changed.")))
        }
        let total = 50, firmer = 35     // 0.2 s each: SIGTERM after 3 s, give up after 10 s
        func check(_ left: Int) {
            if left == firmer, Processes.isAlive(row.pid), isTheirs() { kill(row.pid, SIGTERM) }
            guard Processes.isAlive(row.pid) else {
                closing.remove(row.pid)
                listed.removeAll { $0.pid == row.pid }
                if !store.state.sessions.contains(where: { $0.id == row.id }) { addSession(row.id, cwd: row.cwd, title: row.name ?? "Untitled session", reopened: true) }
                setMoving(row.id, false)
                showSetup(row.id)           // a phone that's looking can choose the model and mode from now on
                drain(row.id, patience: 0)
                return done(.success(()))
            }
            guard left > 0 else {
                closing.remove(row.pid); setMoving(row.id, false)
                return done(.failure(HubError(503, "This session didn't close on your Mac, so nothing changed. Try again.")))
            }
            queue.asyncAfter(deadline: .now() + 0.2) { check(left - 1) }
        }
        check(total)
    }

    /// Before opening a conversation that isn't running, asks Claude Code again whether something else has it open.
    private func open(_ id: String, _ prompt: Prompt, receipt: String, copy: Bool, until: Date = Date().addingTimeInterval(10), done: @escaping (Result<String, HubError>) -> Void) {
        // A dropped connection or a process that's still closing is over in a moment, so wait for it.
        let joining = conversation(id) == nil && elsewhere.contains { $0.id == id && canJoin($0) }
        if store.state.receipts[receipt] == nil, joining || isClosing(id) {
            guard until > Date() else { return done(.failure(HubError(503, "This session is still busy on your Mac. Your prompt wasn't sent. Try again in a moment."))) }
            if joining { joinShared() }
            queue.asyncAfter(deadline: .now() + 0.25) { self.open(id, prompt, receipt: receipt, copy: copy, until: until, done: done) }
            return
        }
        let isOpen = conversation(id) != nil || elsewhere.contains { $0.id == id }
        guard !isOpen, store.state.receipts[receipt] == nil, claudeFound, cwd(of: id) != nil else { return done(submit(id, prompt, receipt: receipt, copy: copy)) }
        cli.list { rows in
            self.queue.async { [self] in
                guard let rows else { return done(.failure(HubError(503, "Your Mac couldn't check whether this session is open. Try again."))) }
                apply(rows)
                if !store.state.sessions.contains(where: { $0.id == id }), let old = closed.first(where: { $0.id == id }) {
                    addSession(id, cwd: old.cwd, title: old.title, reopened: true)
                }
                // What it's set to must be something this Claude offers. Known already if a phone has the session open.
                guard conversation(id) == nil, store.state.picks?[id] != nil, let cwd = cwd(of: id) else { return done(submit(id, prompt, receipt: receipt, copy: copy)) }
                look(cwd) { _ in done(self.submit(id, prompt, receipt: receipt, copy: copy)) }
            }
        }
    }

    private func submit(_ id: String, _ prompt: Prompt, receipt: String, copy: Bool) -> Result<String, HubError> {
        if let earlier = store.state.receipts[receipt] { return .success(earlier) }
        guard claudeFound else { return .failure(HubError(503, "Claude Code wasn't found on this Mac.")) }
        let target: String, runner: Conversation

        if let live = conversation(id), runners[id] == nil {
            target = id
            runner = live
        } else if let outside = elsewhere.first(where: { $0.id == id }) {
            // Two processes writing one conversation can lose messages, so never resume it here.
            guard copy else { return .failure(HubError(409, "This session isn't connected to your phone. Choose Continue on this phone first.")) }
            guard outside.status == "idle", outside.waitingFor == nil else {
                return .failure(HubError(409, "This session is still working on your Mac. Try again when it finishes."))
            }
            target = UUID().uuidString.lowercased()
            guard let started = startRunner(target, cwd: outside.cwd, start: .copy(of: id)) else { return .failure(startError) }
            runner = started
            addSession(target, cwd: outside.cwd, title: "Copy of \(outside.name ?? prompt.title)")
        } else if let known = store.state.sessions.first(where: { $0.id == id }) {
            guard !isClosing(id) else { return .failure(HubError(503, "This session is still busy on your Mac. Your prompt wasn't sent. Try again in a moment.")) }
            target = id
            if let running = runners[id] { runner = running }
            else {
                // A session whose first prompt never got going has no file to resume.
                let start: Runner.Start = Transcript.locate(id: id, cwd: known.cwd) == nil ? .new : .resume
                guard let started = startRunner(id, cwd: known.cwd, start: start) else { return .failure(startError) }
                runner = started
            }
        } else { return .failure(HubError(404, "This session is no longer on your Mac.")) }
        return deliver(prompt, to: runner, session: target, receipt: receipt)
    }

    func newSession(folder path: String, _ prompt: Prompt, picks: Setup.Picks, receipt: String, done: @escaping (Result<String, HubError>) -> Void) {
        guard !picks.isEmpty, store.state.receipts[receipt] == nil, let cwd = folder(for: path) else { return done(newSession(folder: path, prompt, picks: nil, receipt: receipt)) }
        look(cwd) { [self] setup in
            if let problem = setup?.problem(with: picks) { return done(.failure(HubError(400, problem))) }
            done(newSession(folder: path, prompt, picks: picks, receipt: receipt))
        }
    }

    private func newSession(folder path: String, _ prompt: Prompt, picks: Setup.Picks?, receipt: String) -> Result<String, HubError> {
        if let earlier = store.state.receipts[receipt] { return .success(earlier) }
        guard let cwd = folder(for: path) else { return .failure(HubError(403, "Choose a project that's already open on your Mac.")) }
        let id = UUID().uuidString.lowercased()
        if let picks { remember(picks, for: id) }
        guard let runner = startRunner(id, cwd: cwd, start: .new) else { return .failure(startError) }
        addSession(id, cwd: cwd, title: prompt.title)
        return deliver(prompt, to: runner, session: id, receipt: receipt)
    }

    private var startError: HubError { HubError(503, "Claude couldn't start. Wait for another session to finish, then try again.") }

    struct Prompt {
        var text: String, files: [Attached] = []
        var title: String { text.isEmpty ? files.map(\.name).joined(separator: ", ") : text }
    }

    /// The files a prompt names must be here already. Nothing if one isn't.
    func attached(_ ids: [String]) -> [Attached]? {
        let found = ids.compactMap(files.find)
        return found.count == ids.count ? found : nil
    }

    func keepFile(id: String, name: String, _ data: Data) -> Result<Attached, HubError> {
        files.tidy(keeping: Set((store.state.queues ?? [:]).values.joined().flatMap { $0.files ?? [] }.map(\.id)))
        return files.add(id: id, name: name, data)
    }

    private func deliver(_ prompt: Prompt, to runner: Conversation, session: String, receipt: String) -> Result<String, HubError> {
        var content = Content.text(prompt.text)
        if !prompt.files.isEmpty {
            guard let parts = files.content(prompt.text, prompt.files) else { return .failure(HubError(410, "The files for this prompt are no longer on your Mac. Attach them again.")) }
            content = .parts(parts)
        }
        guard runner.send(content) else { return .failure(HubError(503, "Your prompt didn't reach Claude. Try again.")) }
        prompt.files.filter { !$0.large }.forEach { files.remove($0.id) }       // Claude keeps them in the conversation from here
        errors[session] = nil
        store.remember(receipt: receipt, session: session)
        if let index = store.state.sessions.firstIndex(where: { $0.id == session }) {
            store.state.sessions[index].updatedAt = Date().timeIntervalSince1970
        }
        store.save()
        publish()
        return .success(session)
    }

    private func addSession(_ id: String, cwd: String, title: String, reopened: Bool? = nil) {
        let now = Date().timeIntervalSince1970, line = title.oneLine
        store.state.sessions.append(ManagedSession(id: id, cwd: cwd, title: line.count > 60 ? line.prefix(60) + "…" : line, createdAt: now, updatedAt: now, reopened: reopened))
        if store.state.sessions.count > 100 { store.state.sessions.removeFirst() }
    }

    private func startRunner(_ id: String, cwd: String, start: Runner.Start) -> Runner? {
        if runners.count >= 6 {
            guard let quiet = runners.values.filter(canClose).min(by: { $0.lastActive < $1.lastActive }) else { return nil }
            release(quiet)
        }
        var picks = store.state.picks?[id]
        if let wanted = picks?.model, let offered = looks[cwd]?.setup, !offered.models.contains(where: { $0.id == wanted }) { picks?.model = nil }     // chosen in another version
        weak var created: Runner?
        guard let runner = Runner(cli: cli, sessionId: id, cwd: cwd, start: start, picks: picks, queue: queue, onEvent: { [weak self] event in
            if let created { self?.handle(event, session: id, from: created) }
        }) else { return nil }
        created = runner
        runners[id] = runner
        own[runner.pid] = id
        saveOwn()
        return runner
    }

    private func handle(_ event: ClaudeStream.Event, session id: String, from source: Conversation) {
        switch event {
        case .working(let working):
            if !working { refreshList() }
            if !working { queue.async { self.drain(id) } }
            if working { errors[id] = nil; endings[id] = nil }
            else { endings[id] = errors[id] != nil ? "failed" : source.stream.ending; dropApprovals { $0.sessionId == id }; broadcast(["type": "draft", "session": id, "reset": true, "text": ""], session: id) }
        case .draft(let reset, let text):
            // Send streamed text at most ten times a second.
            var pending = drafts[id] ?? (false, "")
            pending = reset ? (true, "") : (pending.reset, pending.text + text)
            drafts[id] = pending
            if !draftScheduled {
                draftScheduled = true
                queue.asyncAfter(deadline: .now() + 0.1) { [self] in
                    draftScheduled = false
                    for (id, draft) in drafts { broadcast(["type": "draft", "session": id, "reset": draft.reset, "text": draft.text], session: id) }
                    drafts = [:]
                }
            }
            return
        case .ask(let requestId, let tool, let input):
            let title = store.state.sessions.first { $0.id == id }?.title ?? listed.first { $0.id == id }?.name ?? "Session"
            let key = "\(id):\(requestId)"
            guard asked[key] == nil else { return }       // told again after reconnecting
            asked[key] = (input, source)
            approvals.append(Approval(id: key, sessionId: id, sessionTitle: title, project: ((cwd(of: id) ?? "") as NSString).lastPathComponent,
                                      tool: ToolText.title(tool), summary: ToolText.summary(tool, input).clipped(300), detail: ToolText.detail(tool, input),
                                      questions: tool == "AskUserQuestion" ? ToolText.questions(input) : nil, createdAt: Date().timeIntervalSince1970))
        case .cancelAsk(let requestId): dropApprovals { $0.id == "\(id):\(requestId)" }
        case .setup:
            remember(source.stream.setup.picks, for: id)
            return sendSetup(source.stream.setup, id)
        case .agents:
            // Several agents can report many steps a second.
            if agentNews.insert(id).inserted { queue.asyncAfter(deadline: .now() + 0.3) { [self] in agentNews.remove(id); sendAgents(id) } }
        case .failed(let message):
            errors[id] = message
            hold(id, "Not sent, because Claude's last turn ended with an error.")
        case .tasks: break
        case .ended:
            dropApprovals { $0.sessionId == id }
            sendAgents(id)
            if let runner = source as? Runner {
                own[runner.pid] = nil; listed.removeAll { $0.pid == runner.pid }
                saveOwn()
                if runners[id] === runner { runners[id] = nil }
            } else if let session = source as? SharedSession {
                shared[session.pid] = nil
                queue.async { self.joinShared(); self.publish() }     // it may only have been the connection
            }
            refreshList()
        }
        publish()
    }

    private func dropApprovals(_ match: (Approval) -> Bool) {
        for approval in approvals where match(approval) { asked[approval.id] = nil }
        approvals.removeAll(where: match)
    }

    func answer(_ approvalId: String, allow: Bool, answers: [String: String]?, note: String?) -> Result<Void, HubError> {
        guard let approval = approvals.first(where: { $0.id == approvalId }), let request = asked[approvalId] else {
            return .failure(HubError(409, "This request was already answered or cancelled."))
        }
        var input = request.input
        if allow, let questions = approval.questions {
            guard let answers, questions.allSatisfy({ !(answers[$0.question] ?? "").isEmpty }) else {
                return .failure(HubError(400, "Answer every question first."))
            }
            input["answers"] = answers
        }
        let requestId = String(approvalId.dropFirst(approval.sessionId.count + 1))
        request.by.answer(requestId, allow ? ["behavior": "allow", "updatedInput": input]
                                       : ["behavior": "deny", "message": note.flatMap { $0.isEmpty ? nil : $0 } ?? "The user denied this request."])
        dropApprovals { $0.id == approvalId }
        publish()
        return .success(())
    }

    public func answerFromMac(_ approvalId: String, allow: Bool) {
        queue.async { _ = self.answer(approvalId, allow: allow, answers: nil, note: nil) }
    }

    func stop(_ id: String) -> Result<Void, HubError> {
        if moving.contains(id), let row = elsewhere.first(where: { $0.id == id }) { hold(id, "Not sent, because you stopped Claude."); takeOver(row) { _ in }; return .success(()) }
        guard let runner = conversation(id), runner.isWorking else { return .failure(HubError(409, "This session isn't running from Promptaway.")) }
        hold(id, "Not sent, because you stopped Claude.")
        interrupt(id, runner)
        return .success(())
    }

    private func interrupt(_ id: String, _ runner: Conversation) {
        // Claude waits for pending requests, so close them before interrupting.
        for approval in approvals where approval.sessionId == id { _ = answer(approval.id, allow: false, answers: nil, note: "The user stopped this turn.") }
        runner.interrupt()
    }
}
