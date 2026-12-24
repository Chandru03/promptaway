import AppKit
import CoreImage.CIFilterBuiltins
import Observation
#if DEBUG
@testable import PromptawayCore   // sample content below needs internal initialisers
#else
import PromptawayCore
#endif
import ServiceManagement
import UserNotifications

@MainActor @Observable
final class AppModel {
    private(set) var state = Hub.MacState()
    fileprivate(set) var pairingLink: String?
    fileprivate(set) var pairingImage: NSImage?
    private(set) var restartNeedsApproval = false
    private(set) var problem: String?
    var page: Page = .leave
    var windowRequest = 0
    @ObservationIgnored let hub: Hub
    @ObservationIgnored private var pairingTimer: Timer?

    enum Page: String, CaseIterable { case leave = "Before you leave", sessions = "Sessions", health = "Mac health", phones = "Phones" }

    init(hub: Hub) {
        self.hub = hub
        hub.onChange = { [weak self] state in MainActor.assumeIsolated { self?.received(state) } }
    }

    func received(_ new: Hub.MacState) {
        let addressChanged = new.addresses != state.addresses || new.allowLocalNetwork != state.allowLocalNetwork
        let told = Set(state.snapshot.notices.map(\.id))
        state = new
        for notice in new.snapshot.notices where !told.contains(notice.id) { show(notice) }
        if addressChanged, pairingTimer != nil { newPairingLink() }
    }

    var readiness: Readiness { state.snapshot.readiness }
    /// The phone also lists closed sessions. On the Mac you can open those yourself.
    var openSessions: [SessionInfo] { state.snapshot.sessions.filter { !$0.closed } }
    var approvals: [Approval] { state.snapshot.approvals }

    // MARK: Reachability

    /// Tailscale works from anywhere and is encrypted, so it always wins.
    var address: String? { state.addresses.tailscale ?? (state.allowLocalNetwork ? state.addresses.local : nil) }

    func startPairing() {
        newPairingLink()
        pairingTimer?.invalidate()
        // Links last five minutes. Replace them a little earlier while the code is on screen.
        pairingTimer = Timer.scheduledTimer(withTimeInterval: 270, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.newPairingLink() } }
    }

    func stopPairing() {
        pairingTimer?.invalidate()
        pairingTimer = nil; pairingLink = nil; pairingImage = nil
    }

    private func newPairingLink() {
        guard let address else { pairingLink = nil; pairingImage = nil; return }
        hub.makePairingCode { [weak self] code in
            MainActor.assumeIsolated {
                guard let self, self.pairingTimer != nil else { return }
                let link = "http://\(address):\(self.hub.port)/pair#pair=\(code)"
                self.pairingLink = link
                self.pairingImage = Self.qr(link)
            }
        }
    }

    static func qr(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage, let image = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: output.extent.size)
    }

    // MARK: Staying available

    private static let agent = SMAppService.agent(plistName: "com.promptaway.mac.agent.plist")

    func refreshRestart() {
        let status = Self.agent.status
        restartNeedsApproval = status == .requiresApproval
        hub.setRestartsAutomatically(status == .enabled)
    }

    func setRestart(_ on: Bool) {
        problem = nil
        do {
            if on {
                UserDefaults.standard.set(true, forKey: "openWindowOnce")   // the background copy takes over and reopens the window
                try Self.agent.register()
            } else { try Self.agent.unregister() }
        } catch { problem = "macOS didn't allow that change. \(error.localizedDescription)" }
        refreshRestart()
    }

    private(set) var editorProblem: String?
    func setSharesWithEditor(_ on: Bool) {
        editorProblem = nil
        hub.setSharesWithEditor(on) { [weak self] problem in MainActor.assumeIsolated { self?.editorProblem = problem } }
    }

    // MARK: Away mode

    private(set) var needsPower = false
    private(set) var askingForPower = false
    private(set) var powerProblem: String?
    private(set) var needsAccess = false
    private(set) var health: Health?

    func refreshAway() {
        needsAccess = !AXIsProcessTrusted()
        needsPower = !PowerPermission.isAllowed
    }

    /// macOS asks for the password in its own window.
    func setPower(allowed: Bool) {
        askingForPower = true; powerProblem = nil
        Task {
            powerProblem = await Task.detached { allowed ? PowerPermission.ask() : PowerPermission.remove() }.value
            askingForPower = false
            refreshAway()
            hub.powerPermissionChanged()
        }
    }

    func askForAccess() { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }

    func readHealth() { hub.readHealth { [weak self] health in MainActor.assumeIsolated { self?.health = health } } }

    /// Also on the Mac, because a trip may be started here.
    private func show(_ notice: Notice) {
        guard Bundle.main.bundleIdentifier != nil, ProcessInfo.processInfo.environment["PROMPTAWAY_SNAPSHOTS"] == nil else { return }
        let content = UNMutableNotificationContent()
        content.title = notice.title; content.body = notice.text; content.sound = .default
        let request = UNNotificationRequest(identifier: notice.kind, content: content, trigger: nil)
        Task {
            let center = UNUserNotificationCenter.current()
            if (try? await center.requestAuthorization(options: [.alert, .sound])) == true { try? await center.add(request) }
        }
    }

    func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }

    func showWindow(_ page: Page? = nil) {
        if let page { self.page = page }
        windowRequest += 1
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

#if DEBUG
extension AppModel {
    /// Sample content for scripts/snapshots.sh.
    static func sample(ready: Bool) -> AppModel {
        let model = AppModel(hub: Hub(webFolder: URL(fileURLWithPath: "/"), store: Store(folder: FileManager.default.temporaryDirectory.appendingPathComponent("promptaway-sample"))))
        var state = Hub.MacState(), now = Date().timeIntervalSince1970
        func session(_ id: String, _ title: String, _ project: String, _ status: SessionStatus, phone: Bool = false) -> SessionInfo {
            now -= 700
            return SessionInfo(id: id, title: title, project: project, path: "~/code/\(project)", status: status, promptMode: .direct, startedFromPhone: phone, updatedAt: now, error: nil)
        }
        state.snapshot.sessions = [session("1", "Fix login redirect loop", "storefront", .needsYou, phone: true), session("2", "Migrate billing tests to the new fixtures and clean up", "billing-service", .working),
                                   session("3", "Release notes for 4.2", "storefront", .idle, phone: true), session("4", "Explore cache options", "api-gateway", .idle)]
        state.editor = ready ? .on : .off
        state.snapshot.readiness.awake = true
        state.snapshot.readiness.power = true
        state.snapshot.readiness.restart = ready
        state.snapshot.readiness.reachable = ready
        state.snapshot.readiness.lid = ready
        state.lid.exists = true; state.lid.wanted = ready; state.lid.holds = ready; state.lid.sure = ready
        if ready {
            state.snapshot.away.on = true; state.snapshot.away.ready = true
            state.snapshot.away.steps = [.init(id: "lid", state: .done, title: "Works with the lid closed", text: "Down to 10% battery."),
                                         .init(id: "power", state: .done, title: "Low Power Mode", text: "On. The battery lasts longer and the Mac stays cooler."),
                                         .init(id: "hotspot", state: .doing, title: "Your iPhone’s hotspot", text: "Looking for your iPhone")]
        } else { model.needsPower = true; model.needsAccess = true }
        var health = Health()
        health.cpu = ready ? 34 : 96; health.peakCpu = 97; health.memory = 71; health.peakMemory = 83; health.memoryUsed = 12_200_000_000; health.memoryTotal = 17_179_869_184
        health.temperature = ready ? 58 : 97; health.peakTemperature = 98
        health.busiest = [.init(name: "node", cpu: 18, memory: 0), .init(name: "Code Helper", cpu: 6, memory: 0)]
        health.largest = [.init(name: "node", cpu: 0, memory: 3_100_000_000), .init(name: "Code Helper", cpu: 0, memory: 1_900_000_000)]
        model.health = health
        if ready {
            state.addresses = Addresses(tailscale: "100.101.1.2")
            state.devices = [Device(id: "d", name: "iPhone", tokenHash: "", pairedAt: now, lastSeen: now)]
            state.snapshot.approvals = [Approval(id: "a", sessionId: "1", sessionTitle: "Fix login redirect loop", project: "storefront", tool: "Bash", summary: "npm test", detail: "npm test -- --run login", questions: nil, createdAt: now)]
            model.pairingLink = "http://100.101.1.2:4587/pair#pair=sample"
            model.pairingImage = qr(model.pairingLink!)
        }
        model.received(state)
        return model
    }
}
#endif
