import AppKit
import CoreImage.CIFilterBuiltins
import Observation
#if DEBUG
@testable import PromptawayCore   // sample content below needs internal initialisers
#else
import PromptawayCore
#endif
import ServiceManagement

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

    enum Page: String, CaseIterable { case leave = "Before you leave", sessions = "Sessions", phones = "Phones" }

    init(hub: Hub) {
        self.hub = hub
        hub.onChange = { [weak self] state in MainActor.assumeIsolated { self?.received(state) } }
    }

    func received(_ new: Hub.MacState) {
        let addressChanged = new.addresses != state.addresses || new.allowLocalNetwork != state.allowLocalNetwork
        state = new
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
