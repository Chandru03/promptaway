import AVFoundation
import SwiftUI

struct PairScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var pasted = ""
    @State private var name = UIDevice.current.name
    @State private var busy = false
    @State private var problem: String?
    @State private var scanning = false
    @State private var cameraRefused = false
    @State private var tailscale = Reach.tailscaleOn

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if scanning, model.link == nil {
                    Scanner(onCode: scanned) { scanning = false; problem = "The camera couldn’t be opened. Paste the link instead." }
                } else { PlayfulMac(lit: model.link != nil, linked: model.link != nil).frame(maxWidth: 290).frame(maxWidth: .infinity).padding(.bottom, 8) }
                Text(model.pairing == nil ? "Pair this phone" : "Pair again?").face(.large).accessibilityAddTraits(.isHeader)
                if let link = model.link { confirm(link) } else { find }
                if let problem { Fault(text: problem) }
                if cameraRefused, model.link == nil { Pill(text: "Allow the camera in Settings", wide: true) { openURL(URL(string: UIApplication.openSettingsURLString)!) } }
            }
            .padding(24).frame(maxWidth: 460).frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment).scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
        // Checked again on return, because the person may have just switched it on.
        .onChange(of: phase) { if phase == .active { tailscale = Reach.tailscaleOn } }
        .onChange(of: model.link) { scanning = false; cameraRefused = false }
    }

    @ViewBuilder private var find: some View {
        Text("On your Mac, open Promptaway from the menu bar and choose Pair a phone.").face(.body).foregroundStyle(Theme.soft)
        if scanning {
            Pill(text: "Close camera", wide: true) { scanning = false; problem = nil }
        } else {
            Pill(text: "Scan the code", tone: .main, wide: true) {
                problem = nil
                Task {
                    scanning = await AVCaptureDevice.requestAccess(for: .video)
                    cameraRefused = !scanning
                    if !scanning { problem = "Without the camera, you can paste the link from your Mac instead." }
                }
            }
        }
        Field(text: $pasted, hint: "Or paste the link from your Mac")
            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            .onChange(of: pasted) { if let link = PairLink.parse(pasted) { problem = nil; model.link = link; pasted = "" } }
        if pasted.count > 12 { Fault(text: "That isn’t a Promptaway pairing link. Use Copy link on your Mac.") }
    }

    @ViewBuilder private func confirm(_ link: PairLink) -> some View {
        Text("This phone will be able to read your Claude Code sessions and run prompts on the Mac at \(link.host). Only continue if you just scanned your own Mac’s code."
             + (model.pairing == nil ? "" : " It replaces the Mac this phone is paired with now.")).face(.body).foregroundStyle(Theme.soft)
        if PairLink.isTailscale(link.host), !tailscale || problem != nil { TailscaleStep(on: tailscale) }
        Field(text: $name, hint: "Phone name").onChange(of: name) { name = String(name.prefix(40)) }
        Pill(text: busy ? "Pairing" : "Pair phone", tone: .main, wide: true) { pair(link) }.disabled(busy)
        Pill(text: model.pairing == nil ? "Use another code" : "Keep the current Mac", wide: true) { model.link = nil; problem = nil }.disabled(busy)
    }

    private func scanned(_ text: String) {
        guard model.link == nil else { return }
        guard let link = PairLink.parse(text) else { problem = "That isn’t a Promptaway code. Use the one under Phones on your Mac."; return }
        problem = nil
        tailscale = Reach.tailscaleOn
        model.link = link
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        // Scanning here was the decision. Ask again only when something is still missing.
        if model.pairing == nil, tailscale || !PairLink.isTailscale(link.host) { pair(link) }
    }

    private func pair(_ link: PairLink) {
        busy = true; problem = nil
        Task {
            let name = name.trimmingCharacters(in: .whitespaces)
            problem = await model.pair(link, name: name.isEmpty ? UIDevice.current.name : name)
            tailscale = Reach.tailscaleOn
            busy = false
        }
    }
}

/// The Mac's address only works inside Tailscale, so say what's missing before the person tries and fails.
private struct TailscaleStep: View {
    let on: Bool
    @Environment(\.openURL) private var openURL
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(on ? "Is Tailscale on?" : "This phone needs Tailscale").face(.heading)
            Text("It’s the private, encrypted link to your Mac. Install it, sign in to the same account as on your Mac, switch it on, then come back here.").face(.medium)
            // The App Store page shows Open when it's already installed.
            Pill(text: "Get or open Tailscale", tone: .plain) { openURL(URL(string: "https://apps.apple.com/app/tailscale/id1470499037")!) }
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.outer, style: .continuous)).inverted()
    }
}

/// A small viewfinder that reads QR codes. The camera is on only while this is on screen.
private struct Scanner: View {
    let onCode: (String) -> Void, onProblem: () -> Void
    var body: some View {
        Camera(onCode: onCode, onProblem: onProblem).frame(height: 300).frame(maxWidth: .infinity).background(Theme.tile)
            .clipShape(RoundedRectangle(cornerRadius: Theme.outer, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: Theme.outer, style: .continuous).strokeBorder(.white, lineWidth: 2).frame(width: 196, height: 196) }
            .accessibilityElement().accessibilityLabel("Camera view")
    }
}

private struct Camera: UIViewRepresentable {
    let onCode: (String) -> Void, onProblem: () -> Void

    func makeUIView(context: Context) -> Finder {
        let finder = Finder()
        finder.onCode = onCode
        if !finder.start() { DispatchQueue.main.async(execute: onProblem) }
        return finder
    }
    func updateUIView(_ finder: Finder, context: Context) { finder.onCode = onCode }
    static func dismantleUIView(_ finder: Finder, coordinator: ()) { finder.stop() }

    final class Finder: UIView, AVCaptureMetadataOutputObjectsDelegate {
        var onCode: (String) -> Void = { _ in }
        private let capture = AVCaptureSession()
        private let queue = DispatchQueue(label: "camera")      // starting and stopping would block the screen
        private var upright: AVCaptureDevice.RotationCoordinator?
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        private var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        func start() -> Bool {
            let output = AVCaptureMetadataOutput()
            guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device),
                  capture.canAddInput(input), capture.canAddOutput(output) else { return false }
            capture.addInput(input)
            capture.addOutput(output)
            guard output.availableMetadataObjectTypes.contains(.qr) else { return false }
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
            preview.session = capture
            preview.videoGravity = .resizeAspectFill
            upright = .init(device: device, previewLayer: preview)
            queue.async { [capture] in capture.startRunning() }
            return true
        }
        func stop() { queue.async { [capture] in capture.stopRunning() } }

        override func layoutSubviews() {
            super.layoutSubviews()
            if let angle = upright?.videoRotationAngleForHorizonLevelPreview, let connection = preview.connection, connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            if let text = objects.lazy.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first { onCode(text) }
        }
    }
}
