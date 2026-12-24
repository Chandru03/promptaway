import Network
import SwiftUI

/// Everything the screens show.
@MainActor @Observable
final class AppModel {
    static let new = "new"

    @ObservationIgnored private let storage = Storage()
    private(set) var pairing: Pairing?
    private(set) var mac: MacState?
    private(set) var online = false
    private(set) var openId: String?
    private(set) var talk = Conversation()
    private(set) var loading = false
    /// The open session's model, effort and mode, and the agents working in it.
    private(set) var setup: Setup?
    private(set) var agents: [Agent] = []
    private(set) var unsent: [Unsent] = []
    /// iOS is keeping the app off the local network.
    private(set) var blocked = false
    /// Sessions with their bell on, and those that finished without being looked at since.
    private(set) var bells: Set<String> = []
    private(set) var unread: Set<String> = []
    /// What the open session did, shown once after it finished.
    var recap: Recap?
    var link: PairLink?
    /// A short message at the bottom of the screen.
    var notice: String?
    /// Away mode and the Mac's health are on screen.
    var showsMac = false
    /// Half-written prompts, kept per session.
    var typed: [String: String] = [:]
    /// Files picked for those prompts.
    private(set) var attached: [String: [Attachment]] = [:]
    /// Why the last one couldn't be added.
    var fileProblem: [String: String] = [:]
    /// The person was asked about notifications, and said no.
    private(set) var isSilent = false
    /// The session list beside a conversation on a wide screen. Remembered between visits.
    var listHidden = false { didSet { storage.listHidden = listHidden } }

    @ObservationIgnored private var sending = false
    @ObservationIgnored private var visit = 0
    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private var rest: Task<Void, Never>?
    @ObservationIgnored private let network = NWPathMonitor()
    @ObservationIgnored private let watch = Watch()
    @ObservationIgnored private var lastAct = Date.distantPast

    private var api: MacApi? { pairing.map { MacApi(host: $0.host, port: $0.port, token: $0.token) } }
    var session: Session? { mac?.sessions.first { $0.id == openId } }

    init() {
        pairing = storage.pairing
        unsent = storage.unsent
        listHidden = storage.listHidden
        bells = Set(storage.tell.keys); unread = storage.unread
        network.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            MainActor.assumeIsolated { self?.rest?.cancel() }
        }
        network.start(queue: .main)
        watch.onOpen = { [weak self] id in self?.show(id ?? "") }
        watch.onMac = { [weak self] in self?.closeScreen(); self?.showsMac = true }
        watch.wasTold = { [storage] in storage.told.contains($0) }
        watch.told = { [storage] in storage.told.append($0) }
        watch.bell = { [storage] in storage.tell[$0] }
        watch.ended = { [weak self] id, end, worth in self?.ended(id, end, worth) }
    }

    #if DEBUG
    /// Made-up content for screenshots. Never connects.
    init(demo: MacState, open: String?, items: [Item], online: Bool = true, setup: Setup? = nil, agents: [Agent] = []) {
        self.setup = setup; self.agents = agents
        mac = demo; openId = open; self.online = online
        pairing = Pairing(host: "100.64.0.1", port: 4587, token: "")
        talk = Conversation().loaded(items)
    }
    func setDemo(listHidden: Bool) { self.listHidden = listHidden }
    func setDemo(bells: Set<String>, unread: Set<String>, recap: Recap?) { self.bells = bells; self.unread = unread; self.recap = recap }
    func forgetDemo() { pairing = nil; mac = nil; online = false }
    #endif

    // MARK: Connection

    /// Runs only while the app is on screen.
    /// Root starts it again whenever the pairing or the open session changes.
    func stayConnected(_ active: Bool) async {
        guard active, let api else { online = false; return }
        let id = openId
        var attempt = 0
        while !Task.isCancelled {
            var first = true
            do {
                try await api.events(id == Self.new ? nil : id) { event in
                    await self.receive(event, opening: first)
                    first = false
                }
            } catch let refused as Refused where refused.status == 401 && !Task.isCancelled {
                return forget("This phone was removed on your Mac. Pair it again to reconnect.")
            } catch {}
            if Task.isCancelled { return }
            if !first { attempt = 0 }
            online = false
            blocked = await Reach.blocked(host: api.host, port: api.port)
            if Task.isCancelled { return }
            // Retry soon at first, then every 15 seconds, or at once when the network returns.
            let wait = min(15, 0.6 * pow(2, Double(min(attempt, 5))))
            let pause = Task { _ = try? await Task.sleep(for: .seconds(wait)) }
            rest = pause
            await withTaskCancellationHandler { await pause.value } onCancel: { pause.cancel() }
            attempt += 1
        }
    }

    private func receive(_ event: Event, opening: Bool) async {
        guard !Task.isCancelled else { return }
        if opening {
            // Load after the stream opens, so nothing falls in between.
            online = true; blocked = false
            Task { await Watch.ask(); isSilent = await Watch.isSilent() }      // iOS shows its question only once
            if let id = openId, id != Self.new { Task { await load(id) } }
            flush()
        }
        switch event {
        case .state(let state):
            if state.takesFiles, mac?.takesFiles == false { fileProblem = [:] }        // the Mac was updated meanwhile, so "update it first" no longer holds
            if state != mac { mac = state }
            LiveView.board(Live.board(state.sessions))
            heed(state)
            for one in await watch.tell(state.notices) { notice = one.title }      // notifications are off, so say it here
        case .items(let id, let items): if id == openId { await update { $0.added(items) } }
        case .draft(let id, let reset, let text): if id == openId { await update { $0.drafted(reset: reset, text) } }
        case .setup(let id, let new): if id == openId, new != setup { setup = new }
        case .agents(let id, let new): if id == openId, new != agents { agents = new }
        case .ping: break
        }
    }

    // MARK: Endings

    /// Switches the bell of a session. Something it finished before doesn't count.
    func ring(_ session: Session, _ on: Bool) {
        storage.tell[session.id] = on ? session.finishedAt ?? 0 : nil
        bells = Set(storage.tell.keys)
        notice = !on ? "You won’t be told when this is done" : isSilent ? "You’ll see it here when this is done. Notifications are off for this app" : "You’ll see it here when this is done. After you leave, iOS lets the app tell you for only about 30 seconds"
    }

    /// Work that ended while the app is open, or while nothing was watching.
    private func heed(_ mac: MacState) {
        for session in mac.sessions {
            if session.id == openId, session.isRunning, recap != nil { recap = nil }
            guard let end = session.finishedAt, let known = storage.tell[session.id], end > known else { continue }
            let worth = session.outcome == "done" || session.outcome == "failed"
            ended(session.id, end, worth)
            if !worth { continue }
            if session.id == openId { Task { await recall(session.id) } } else { notice = "\(session.title): \(session.outcome == "failed" ? "stopped with an error" : "done")" }
        }
    }
    private func ended(_ id: String, _ end: Double, _ worth: Bool) {
        if storage.tell[id] != nil { storage.tell[id] = end }
        if worth { storage.unread.insert(id); unread = storage.unread }
    }

    private func recall(_ id: String) async {
        guard storage.unread.contains(id) else { return }
        watch.forget(id)
        guard let reply = await api?.recap(id), id == openId else { return }
        if case .offline = reply { return }
        // Refused means the Mac restarted, or the session is working again. Either way there's nothing to show.
        storage.unread.remove(id); unread = storage.unread
        if case .ok(let json) = reply, let found = json["recap"] as? Wire.Object { recap = Wire.recap(found) }
    }

    // MARK: Out of sight

    /// The app is about to go out of sight. iOS only grants more time while the app is still in front.
    func leaving() {
        guard let api, let mac, mac.needsWatching || lastAct.timeIntervalSinceNow > -15 else { return }
        watch.prepare(api, mac)
    }
    func left() { watch.start() }
    func returned() {
        watch.stop()
        Task { isSilent = await Watch.isSilent() }
    }

    /// One change at a time, in order, with the Markdown read away from the main thread.
    private func update(_ change: @escaping @Sendable (Conversation) -> Conversation) async {
        let before = updates, visit = visit
        let task = Task {
            await before?.value
            guard visit == self.visit else { return }
            let now = talk
            let next = await Task.detached { change(now) }.value
            if visit == self.visit { talk = next }
        }
        updates = task
        await task.value
    }

    private func load(_ id: String) async {
        guard let reply = await api?.messages(id), id == openId else { return }
        switch reply {
        case .ok(let json):
            let items = Wire.items(json["items"])
            await update { $0.loaded(items) }
        case .refused(_, let message): notice = message
        case .offline: return
        }
        if id == openId { loading = false; await recall(id) }
    }

    // MARK: Navigation

    /// From a notification or the Live Activity: this session, or the list without one.
    func show(_ id: String) {
        guard pairing != nil else { return }
        closeScreen(); showsMac = false; open(id.isEmpty ? nil : id)
    }

    func open(_ id: String?) {
        guard id != openId else { return }
        visit += 1
        talk = Conversation()
        setup = nil; agents = []; recap = nil
        loading = id != nil && id != Self.new
        openId = id
    }

    // MARK: The Mac's screen

    /// Exists while the Mac's screen is open.
    private(set) var remote: Remote?
    // MARK: Away mode

    /// Says what went wrong, or nil.
    func setAway(_ on: Bool) async -> String? {
        switch await api?.away(on) {
        case .ok: return nil
        case .refused(let status, let message): return status == 404 ? "Update Promptaway on your Mac first." : message
        case .offline, nil: return "Your Mac can’t be reached right now."
        }
    }
    func health() async -> Health? {
        guard online, case .ok(let json) = await api?.health() else { return nil }
        return Wire.health(json)
    }
    var demoHealth: Health?

    func openScreen() { remote = Remote(sound: storage.macSound) { [storage] in storage.macSound = $0 } }
    func closeScreen() { remote = nil }
    /// Asks for about the width of this screen, so text stays sharp.
    func screenLink(sound: Bool) -> ScreenLink? {
        let size = UIScreen.main.nativeBounds.size
        return api?.screen(width: min(max(Int(max(size.width, size.height)), 1280), 2560), sound: sound)
    }

    @ObservationIgnored private let vault = Vault()
    private(set) var passwordSaved = Vault().saved
    /// The password is only ever sent through Tailscale, which encrypts it.
    var canUnlock: Bool { pairing.map { PairLink.isTailscale($0.host) } == true }

    /// Returns what went wrong, or nothing.
    func savePassword(_ password: String) -> String? {
        let problem = vault.save(password)
        passwordSaved = vault.saved
        return problem
    }
    func forgetPassword() { vault.forget(); passwordSaved = false }

    /// Asks for the face, then has the Mac type its password at the lock screen. Returns what went wrong, or nothing.
    func unlockMac() async -> String? {
        guard canUnlock else { return "Your Mac’s password is only sent through Tailscale. Pair this phone over Tailscale to unlock from here." }
        // Mobile networks use the same addresses, so without Tailscale the password could go to a stranger.
        guard Reach.tunnelOn else { return "Tailscale is off on this phone. Switch it on, then try again." }
        switch await vault.open("Unlock your Mac") {
        case .cancelled: return nil
        case .failed(let message): passwordSaved = vault.saved; return message
        case .done(let password):
            switch await api?.unlock(password) {
            case .ok: return nil
            case .refused(_, let message): return message
            case .offline, nil: return "Can’t reach your Mac right now."
            }
        }
    }

    // MARK: Model, effort, mode and agents

    /// Shows the choice at once, and takes it back if the Mac refuses. Returns what went wrong, or nothing.
    func change(_ picks: Picks) async -> String? {
        guard let id = openId, let before = setup, let api else { return nil }
        let wanted = before.with(picks)
        setup = wanted
        let reply = await api.change(id, picks)
        guard id == openId else { return nil }
        switch reply {
        case .ok(let json):
            // A later choice may already be on its way. The Mac reports every change, so the last one wins.
            if setup == wanted, let now = json["setup"] as? Wire.Object { setup = Wire.setup(now) }
            return nil
        case .refused(_, let message): if setup == wanted { setup = before }; return message
        case .offline: if setup == wanted { setup = before }; return "Can’t reach your Mac right now."
        }
    }

    /// What a new session in this folder would start with.
    func setup(folder: String) async -> Setup? {
        guard case .ok(let json)? = await api?.setup(folder: folder), let found = json["setup"] as? Wire.Object else { return nil }
        return Wire.setup(found)
    }

    /// Plan usage, from the session's own login, or the Mac's without one. Nothing is kept on the phone.
    func usage(_ session: String?, details: Bool) async -> Result<Usage, Trouble> {
        switch await api?.usage(session, details: details) {
        case .ok(let json): .success(Wire.usage(json["usage"] as? Wire.Object ?? [:]))
        case .refused(_, let message): .failure(Trouble(text: message))
        case .offline, nil: .failure(Trouble(text: "Can’t reach your Mac right now."))
        }
    }

    /// Names an agent at the start of the half-written prompt.
    func ask(agent: String) {
        guard let id = openId else { return }
        let half = (typed[id] ?? "").replacing(/^@agent-\S+\s*/, with: "")
        typed[id] = "@agent-\(agent) \(half)"
    }

    // MARK: Prompts

    /// The Mac takes files only through Tailscale, like its password. Says why not, or nil.
    var whyNoFiles: String? {
        if mac?.takesFiles != true { return "Update Promptaway on your Mac first. Then you can send photos and files." }
        if !canUnlock { return "Files are only sent through Tailscale. Pair this phone over Tailscale to send them." }
        return nil
    }

    /// Takes what the person picked. `key` is the session, or `new`.
    func attach(_ data: Data, name: String, to key: String) async {
        switch await Task.detached(operation: { Picked.read(data, name: name) }).value {
        case .failure(let trouble): fileProblem[key] = trouble.text
        case .success(let (file, data)):
            if let problem = Attachment.full(attached[key] ?? [], adding: file.size) { fileProblem[key] = problem }
            else if storage.shelf.put(file, data) { attached[key, default: []].append(file) }
            else { fileProblem[key] = "This phone couldn’t keep “\(file.name)”. Its storage may be full." }
        }
    }
    func detach(_ id: String, from key: String) { fileProblem[key] = nil; attached[key]?.removeAll { $0.id == id }; storage.shelf.remove([id]) }
    func dropFiles(_ key: String) { fileProblem[key] = nil; storage.shelf.remove((attached.removeValue(forKey: key) ?? []).map(\.id)) }
    func preview(_ id: String) -> Data? { storage.shelf.data(id) }

    func send(session: String?, folder: String? = nil, _ text: String, picks: Picks? = nil) {
        let files = attached.removeValue(forKey: session ?? Self.new) ?? []
        fileProblem[session ?? Self.new] = nil
        save(unsent + [Unsent(session: session, folder: folder, text: text.trimmingCharacters(in: .whitespacesAndNewlines), picks: picks, files: files.isEmpty ? nil : files)])
        if session == nil { open(Self.new) }
        flush()
    }

    /// The Mac may have lost the files meanwhile, so they go again. It ignores the ones it still has.
    func retry(_ id: String) { change(id) { $0.failed = nil; $0.files = $0.files?.map { var f = $0; f.sent = false; return f } }; flush() }
    func discard(_ id: String) {
        storage.shelf.remove(unsent.first { $0.id == id }?.files?.map(\.id) ?? [])
        save(unsent.filter { $0.id != id })
    }
    private func change(_ id: String, _ how: (inout Unsent) -> Void) { save(unsent.map { var u = $0; if u.id == id { how(&u) }; return u }) }
    private func save(_ list: [Unsent]) { unsent = list; storage.unsent = list }

    private func flush() {
        if unsent.contains(where: { $0.failed == nil }) { lastAct = Date() }
        guard !sending else { return }
        sending = true
        Task {
            defer { sending = false }
            while let next = unsent.first(where: { $0.failed == nil }), let api {
                switch await sendFiles(next, api) {
                case .done: break
                case .refused(let why): change(next.id) { $0.failed = why }; continue
                case .offline:
                    // Live updates may still work, and then nothing else would try again.
                    if online { try? await Task.sleep(for: .seconds(3)); if online { continue } }
                    return
                }
                guard unsent.contains(where: { $0.id == next.id }) else { continue }       // removed while its files were on their way
                var body: Wire.Object = ["id": next.id, "text": next.text]
                if let files = next.files { body["files"] = files.map(\.id) }
                if let picks = next.picks { body.merge(picks.body) { $1 } }
                let reply: Reply
                if let session = next.session { reply = await api.prompt(session, body) } else { body["folder"] = next.folder ?? ""; reply = await api.start(body) }
                switch reply {
                case .ok(let json):
                    guard let target = json["session"] as? String else { return }
                    discard(next.id)
                    let from = next.session ?? Self.new
                    if target != next.session, openId == from {
                        if let half = typed.removeValue(forKey: from) { typed[target] = half }
                        if let files = attached.removeValue(forKey: from) { attached[target] = files }
                        open(target)
                    }
                case .refused(_, let message): change(next.id) { $0.failed = message }
                case .offline: return
                }
            }
        }
    }

    private enum Way { case done, refused(String), offline }
    private func sendFiles(_ prompt: Unsent, _ api: MacApi) async -> Way {
        for file in prompt.files ?? [] where !file.sent {
            if let why = whyNoFiles { return .refused(why) }
            // Mobile networks use the same addresses, so without Tailscale the file could go to a stranger.
            guard Reach.tunnelOn else { return .refused("Tailscale is off on this phone. Switch it on, then try again.") }
            guard let data = storage.shelf.data(file.id) else { return .refused("“\(file.name)” is no longer on this phone. Remove this prompt and attach it again.") }
            switch await api.send(file, data) {
            case .ok: change(prompt.id) { $0.files = $0.files?.map { var f = $0; if f.id == file.id { f.sent = true }; return f } }
            case .refused(_, let message): return .refused(message)
            case .offline: return .offline
            }
        }
        return .done
    }

    /// Closes a session where it's open on the Mac and carries on with the same conversation here. False if it failed.
    func move(_ id: String, now: Bool) async -> Bool { await act { await $0.move(id, now: now) } }
    func sendNow(_ id: String, _ prompt: String) { Task { await act { await $0.sendNow(id, prompt) } } }
    func unqueue(_ id: String, _ prompt: String) { Task { await act { await $0.unqueue(id, prompt) } } }
    func background(_ id: String) { Task { await act { await $0.background(id) } } }
    func stop(_ id: String) { Task { await act { await $0.stop(id) } } }

    /// False if it failed, so the buttons can be used again.
    func answer(_ approval: Approval, allow: Bool, answers: [String: String]? = nil) async -> Bool {
        var body: Wire.Object = ["allow": allow]
        if let answers { body["answers"] = answers }
        return await act { await $0.answer(approval.id, body) }
    }

    @discardableResult
    private func act(_ call: (MacApi) async -> Reply) async -> Bool {
        lastAct = Date()
        guard let api else { return settled(nil) }
        return settled(await call(api))
    }

    private func settled(_ reply: Reply?) -> Bool {
        switch reply {
        case .ok: return true
        case .refused(_, let message): notice = message
        case .offline, nil: notice = "Can’t reach your Mac right now."
        }
        return false
    }

    // MARK: Pairing

    /// Returns what went wrong, or nothing.
    func pair(_ link: PairLink, name: String) async -> String? {
        if await Reach.blocked(host: link.host, port: link.port, patience: 12) {
            return "Promptaway needs local network access to reach your Mac over Wi-Fi. Switch it on in Settings, under Apps, Promptaway. Tailscale works without it."
        }
        switch await MacApi(host: link.host, port: link.port, token: nil).pair(code: link.code, name: name) {
        case .ok(let json):
            guard let token = json["token"] as? String, !token.isEmpty else { return "Something went wrong. Try again." }
            let new = Pairing(host: link.host, port: link.port, token: token)
            storage.pairing = new
            mac = nil
            open(nil)
            self.link = nil
            pairing = new
            return nil
        case .refused(_, let message): return message
        case .offline:
            return PairLink.isTailscale(link.host) ? "Can’t reach your Mac. Check that Tailscale is on, and signed in to the same account, on both this phone and the Mac."
                                                   : "Can’t reach your Mac. Check that this phone is on the same Wi-Fi, then try again."
        }
    }

    func forget(_ message: String? = nil) {
        storage.pairing = nil       // also clears unsent prompts
        closeScreen()
        forgetPassword()
        mac = nil; online = false; unsent = []; typed = [:]; bells = []; unread = []
        watch.stop()
        open(nil)
        pairing = nil
        if let message { notice = message }
    }
}
