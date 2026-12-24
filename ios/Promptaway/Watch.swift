import UIKit
import UserNotifications

/// Says when Claude needs an answer or a chosen session is done just after the app was left, and shows the agents at work.
/// iOS pauses the app about half a minute later. More time would need a task that iOS shows in the Dynamic Island beside our crabs, and Hariharan didn't want that.
@MainActor
final class Watch: NSObject, UNUserNotificationCenterDelegate {
    /// Long enough for a prompt that was just sent to reach Claude, and for the next queued one to start.
    private static let linger = 20.0
    private static let giveUp = 2 * 60 * 60.0
    private static let alert = "answers", done = "done", failed = "failed"
    private static var center: UNUserNotificationCenter { .current() }

    /// A notification was tapped: the session to show, or nothing for the list.
    var onOpen: (String?) -> Void = { _ in }
    var onMac: () -> Void = {}
    var wasTold: (String) -> Bool = { _ in false }, told: (String) -> Void = { _ in }

    /// The last ending known of a session whose bell is on. Nil when it's off.
    var bell: (String) -> Double? = { _ in nil }
    /// A session with its bell on ended: when, and whether that's worth a recap.
    var ended: (String, Double, Bool) -> Void = { _, _, _ in }

    private var api: MacApi?
    private var job: Task<Void, Never>?, ending: Task<Void, Never>?
    private var grace = UIBackgroundTaskIdentifier.invalid
    private var seen: Set<String> = [], shown: Set<String> = [], telling: Set<String> = []
    /// Sessions that worked since the app was left. Finished ones stay in the list, so it reads as progress.
    private var met: Set<String> = []
    private var live: Live?
    private let view = LiveView()
    private var hidden = "An agent needs you"

    override init() { super.init(); Self.center.delegate = self }

    static func ask() async {
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }
    static func isSilent() async -> Bool { await center.notificationSettings().authorizationStatus == .denied }

    /// Call while the app is still in front. The requests in `seen` were already on screen, so they make no sound.
    func prepare(_ api: MacApi, _ mac: MacState) {
        guard job == nil else { return }        // coming back also passes through here
        self.api = api
        seen.formUnion(mac.approvals.map(\.id))
        live = glance(mac)
        if let live { view.show(live.note) }
    }

    func start() {
        guard let api, job == nil else { return }
        grace = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.finish() } }
        job = Task {
            if await Self.center.notificationSettings().authorizationStatus == .authorized || view.isShown { await watch(api) }
            if !Task.isCancelled { finish() }
        }
    }

    /// The person is back, so nothing needs saying.
    func stop() {
        finish(back: true)
        seen = []; shown = []; met = []; live = nil
        Self.center.removeDeliveredNotifications(withIdentifiers: [Self.alert])
    }

    /// The session is open now, so its notification has done its work.
    func forget(_ session: String) { Self.center.removeDeliveredNotifications(withIdentifiers: [Self.done + "." + session]) }

    private func finish(back: Bool = false) {
        api = nil
        job?.cancel(); job = nil
        ending?.cancel(); ending = nil
        let rest = grace
        grace = .invalid
        // iOS may pause the app right after this, so the Lock Screen comes first.
        Task {
            if back { await view.end() } else { await view.leave(over: live?.isOver == true) }
            if rest != .invalid { UIApplication.shared.endBackgroundTask(rest) }
        }
    }

    // MARK: Watching

    private func watch(_ api: MacApi) async {
        var lost = Date(), attempt = 0
        while !Task.isCancelled {
            do {
                try await api.events(nil, quiet: true) { event in
                    attempt = 0; lost = Date()
                    if case .state(let state) = event { await update(state) }
                }
            } catch let refused as Refused where refused.status == 401 {
                return Self.center.removeDeliveredNotifications(withIdentifiers: [Self.alert])
            } catch {}
            ending?.cancel(); ending = nil
            if Task.isCancelled || lost.timeIntervalSinceNow < -Self.giveUp { return }
            try? await Task.sleep(for: .seconds(min(300, pow(2, Double(min(attempt, 9))))))
            attempt += 1
        }
    }

    private func update(_ mac: MacState) async {
        guard !Task.isCancelled else { return }
        await tell(mac.approvals)
        _ = await tell(mac.notices)
        LiveView.board(Live.board(mac.sessions))
        if let now = glance(mac), now != live {
            live = now
            await view.update(now.note)
        }
        for session in mac.sessions where session.mode == .direct { tell(session) }
        if mac.needsWatching { ending?.cancel(); ending = nil }
        else if ending == nil { ending = Task { if (try? await Task.sleep(for: .seconds(Self.linger))) != nil { finish() } } }
    }

    private func glance(_ mac: MacState) -> Live? {
        let mine = mac.sessions.filter { $0.mode == .direct }
        met.formUnion(mine.filter { $0.isRunning || $0.status == .needsYou }.map(\.id))
        return Live.of(mine.filter { met.contains($0.id) })
    }

    /// Shown instead of the text when previews are hidden, which is how iOS starts out on a locked phone. The title is hidden too.
    private func setHidden() {
        Self.center.setNotificationCategories(Set([(Self.alert, hidden), (Self.done, "An agent is done"), (Self.failed, "An agent stopped with an error")].map {
            UNNotificationCategory(identifier: $0.0, actions: [], intentIdentifiers: [], hiddenPreviewsBodyPlaceholder: $0.1)
        }))
    }

    /// Says that a session with its bell on is done. The times are the Mac's, so an ending during a lost connection still counts.
    private func tell(_ session: Session) {
        guard let known = bell(session.id) else { return }
        if session.isRunning { forget(session.id) }
        guard let end = session.finishedAt, end > known, let api, telling.insert(session.id).inserted else { return }
        Task {
            defer { telling.remove(session.id) }
            // Stopping Claude yourself is no news.
            guard session.outcome == "done" || session.outcome == "failed" else { return ended(session.id, end, false) }
            var recap: Recap?
            if case .ok(let json) = await api.recap(session.id), let found = json["recap"] as? Wire.Object { recap = Wire.recap(found) }
            guard job != nil else { return }        // the person came back meanwhile, and the app says it itself
            ended(session.id, end, true)
            guard await Self.center.notificationSettings().authorizationStatus == .authorized else { return }
            setHidden()
            let failed = session.outcome == "failed", content = UNMutableNotificationContent()
            content.title = session.title; content.body = recap?.line ?? (failed ? "Stopped with an error" : "Done")
            content.categoryIdentifier = failed ? Self.failed : Self.done
            content.userInfo = ["session": session.id]; content.sound = .default
            try? await Self.center.add(UNNotificationRequest(identifier: Self.done + "." + session.id, content: content, trigger: nil))
        }
    }

    /// One notification for everything waiting. It makes a sound only for a request the person hasn't been told about.
    private func tell(_ approvals: [Approval]) async {
        let ids = Set(approvals.map(\.id))
        guard ids != shown else { return }
        let fresh = !ids.isSubset(of: seen), before = shown
        shown = ids; seen.formUnion(ids)
        guard let alert = Alert.of(approvals) else { return Self.center.removeDeliveredNotifications(withIdentifiers: [Self.alert]) }
        if !fresh, !before.isEmpty, await !Self.center.deliveredNotifications().contains(where: { $0.request.identifier == Self.alert }) { return }      // swiped away
        hidden = alert.hidden; setHidden()
        let content = UNMutableNotificationContent()
        content.title = alert.title; content.body = alert.text
        content.categoryIdentifier = Self.alert
        if let session = alert.session { content.userInfo = ["session": session] }
        if fresh { content.sound = .default } else { content.interruptionLevel = .passive }
        guard !Task.isCancelled else { return }
        try? await Self.center.add(UNNotificationRequest(identifier: Self.alert, content: content, trigger: nil))
    }

    /// What the Mac itself says, also while the app is in front. Each notice is told once. Returns those that couldn't be shown.
    func tell(_ notices: [MacNotice]) async -> [MacNotice] {
        var unseen: [MacNotice] = []
        for one in notices where !wasTold(one.id) {
            told(one.id)
            guard Date().timeIntervalSince1970 - one.at < 15 * 60 else { continue }        // old news
            guard await Self.center.notificationSettings().authorizationStatus == .authorized else { unseen.append(one); continue }
            let content = UNMutableNotificationContent()
            content.title = one.title; content.body = one.text; content.sound = .default
            content.userInfo = ["mac": true]
            try? await Self.center.add(UNNotificationRequest(identifier: "mac." + one.kind, content: content, trigger: nil))
        }
        return unseen
    }

    /// Questions are already on screen while the app is in front. What the Mac says isn't.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        notification.request.content.userInfo["mac"] as? Bool == true ? [.banner, .list, .sound] : []
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        if response.notification.request.content.userInfo["mac"] as? Bool == true { return await MainActor.run { onMac() } }
        let session = response.notification.request.content.userInfo["session"] as? String
        await MainActor.run { onOpen(session) }
    }
}
