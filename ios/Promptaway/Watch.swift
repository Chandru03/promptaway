import BackgroundTasks
import UIKit
import UserNotifications

/// Says when Claude needs an answer while the app is out of sight, but only while an agent works or waits.
/// iOS has nothing like Android's service. From iOS 26 an app may ask to finish something it started, which shows on the Lock Screen
/// while it runs and which iOS or the person can end. Before that, and if it's refused, about half a minute is left.
@MainActor
final class Watch: NSObject, UNUserNotificationCenterDelegate {
    /// Long enough for a prompt that was just sent to reach Claude, and for the next queued one to start.
    private static let linger = 20.0
    private static let giveUp = 2 * 60 * 60.0
    private static let alert = "answers"
    private static let name = (Bundle.main.bundleIdentifier ?? "") + ".watch.now"
    private static var center: UNUserNotificationCenter { .current() }

    /// A notification was tapped: the session to show, or nothing for the list.
    var onOpen: (String?) -> Void = { _ in }
    var onMac: () -> Void = {}
    var wasTold: (String) -> Bool = { _ in false }, told: (String) -> Void = { _ in }

    private var api: MacApi?
    private var job: Task<Void, Never>?, ending: Task<Void, Never>?
    private var grace = UIBackgroundTaskIdentifier.invalid
    private var longer: BGTask?, registered = false, asked = false
    private var seen: Set<String> = [], shown: Set<String> = []

    override init() { super.init(); Self.center.delegate = self }

    static func ask() async {
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }
    static func isSilent() async -> Bool { await center.notificationSettings().authorizationStatus == .denied }

    /// Call while the app is still in front. The requests in `seen` were already on screen, so they make no sound.
    func prepare(_ api: MacApi, seen: [String]) {
        guard job == nil else { return }        // coming back also passes through here
        self.api = api
        self.seen.formUnion(seen)
        requestLonger()
    }

    func start() {
        guard let api, job == nil else { return }
        grace = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.graceOver() } }
        job = Task {
            if await Self.center.notificationSettings().authorizationStatus == .authorized { await watch(api) }
            if !Task.isCancelled { finish() }
        }
    }

    /// The person is back, so nothing needs saying.
    func stop() {
        finish()
        seen = []; shown = []
        Self.center.removeDeliveredNotifications(withIdentifiers: [Self.alert])
    }

    private func finish(done: Bool = true) {
        api = nil
        job?.cancel(); job = nil
        ending?.cancel(); ending = nil
        if asked { asked = false; BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.name) }
        longer?.setTaskCompleted(success: done); longer = nil
        endGrace()
    }

    /// iOS is about to pause the app. End cleanly, unless it has granted more time.
    private func graceOver() { if longer == nil { finish() } else { endGrace() } }
    private func endGrace() {
        guard grace != .invalid else { return }
        UIApplication.shared.endBackgroundTask(grace)
        grace = .invalid
    }

    // MARK: More time

    private func requestLonger() {
        #if !targetEnvironment(macCatalyst)
        guard #available(iOS 26, *), !asked, longer == nil else { return }
        if !registered {
            registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.name, using: .main) { [weak self] task in
                MainActor.assumeIsolated { if let self { self.granted(task) } else { task.setTaskCompleted(success: true) } }
            }
        }
        let request = BGContinuedProcessingTaskRequest(identifier: Self.name, title: "Claude is working", subtitle: "You’ll be told if it needs you")
        request.strategy = .fail        // now or not at all
        do { try BGTaskScheduler.shared.submit(request); asked = true } catch { NSLog("Watch: no extra time (%@)", "\(error)") }
        #endif
    }

    private func granted(_ task: BGTask) {
        guard asked else { return task.setTaskCompleted(success: true) }       // the person came back meanwhile
        asked = false; longer = task
        task.expirationHandler = { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { if self?.longer === task { self?.finish(done: false) } } } }
        #if !targetEnvironment(macCatalyst)
        guard #available(iOS 26, *), let task = task as? BGContinuedProcessingTask else { return }
        // iOS ends a task whose progress stands still. Nobody knows how long Claude needs, so it shows the time that has passed.
        task.progress.totalUnitCount = Int64(Self.giveUp / 5)
        Task { [weak self] in
            while self?.longer === task, task.progress.completedUnitCount < task.progress.totalUnitCount {
                task.progress.completedUnitCount += 1
                try? await Task.sleep(for: .seconds(5))
            }
        }
        #endif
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
        if mac.needsWatching { ending?.cancel(); ending = nil }
        else if ending == nil { ending = Task { if (try? await Task.sleep(for: .seconds(Self.linger))) != nil { finish() } } }
    }

    /// One notification for everything waiting. It makes a sound only for a request the person hasn't been told about.
    private func tell(_ approvals: [Approval]) async {
        let ids = Set(approvals.map(\.id))
        guard ids != shown else { return }
        let fresh = !ids.isSubset(of: seen), before = shown
        shown = ids; seen.formUnion(ids)
        guard let alert = Alert.of(approvals) else { return Self.center.removeDeliveredNotifications(withIdentifiers: [Self.alert]) }
        if !fresh, !before.isEmpty, await !Self.center.deliveredNotifications().contains(where: { $0.request.identifier == Self.alert }) { return }      // swiped away
        // Shown instead of the text when previews are hidden, which is how iOS starts out on a locked phone. The title is hidden too.
        Self.center.setNotificationCategories([UNNotificationCategory(identifier: Self.alert, actions: [], intentIdentifiers: [], hiddenPreviewsBodyPlaceholder: alert.hidden)])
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
