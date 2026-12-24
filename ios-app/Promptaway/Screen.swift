import AVFoundation
import SwiftUI

/// What the Mac's screen, the keys and the trackpad share while the screen is open.
@MainActor @Observable
final class Remote {
    private(set) var stats = ScreenStats()
    var problem: String?
    var notice: String?
    private(set) var shape = 1.54
    private(set) var connected = false
    let voice = Dictation()
    /// One window instead of the whole screen.
    @ObservationIgnored private(set) var windows: WindowPicker!
    @ObservationIgnored let layer = ScreenLayer()
    @ObservationIgnored private(set) var keys: Keys!
    @ObservationIgnored private(set) var trackpad: Trackpad!
    @ObservationIgnored private(set) var picture: PictureTouch!
    @ObservationIgnored private var link: ScreenLink?
    @ObservationIgnored private let remember: (Bool) -> Void
    var sound: Bool { didSet { remember(sound); hear() } }

    init(sound: Bool, remember: @escaping (Bool) -> Void) {
        self.sound = sound; self.remember = remember
        keys = Keys { [weak self] in self?.send($0) }
        windows = WindowPicker { [weak self] in self?.send($0) }
        trackpad = Trackpad { [weak self] in self?.send($0) }
        picture = PictureTouch { [weak self] in self?.send($0) }
        picture.onFeel = { Buzz.feel($0) }
    }

    func send(_ input: Input) { link?.send(input) }
    /// The Mac's sound would be heard by the microphone, so it waits while someone speaks.
    private func hear() { link?.setSound(sound && !voice.listening) }

    /// Listens, and on the second tap types what was said on the Mac.
    func speak() {
        Task {
            if voice.listening {
                let said = await voice.finish()
                if !said.isEmpty { send(Input(t: "text", s: said)) }
            } else { link?.setSound(false); await voice.start() }
            hear()
        }
    }

    func stopSpeaking() { voice.cancel(); hear() }

    /// A dropped connection comes back by itself, on a new link. A refusal waits for the person.
    func run(_ make: (Bool) -> ScreenLink?) async {
        while !Task.isCancelled {
            guard let made = make(sound && !voice.listening) else { problem = "This phone isn’t paired."; return }
            windows.connecting()
            link = made
            let layer = layer
            let ended = await made.run(show: { layer.show($0) },
                                       onSize: { [weak self] w, h in guard let self, h > 0 else { return }; problem = nil; connected = true; shape = Double(w) / Double(h); picture.shape = shape },
                                       onStats: { [weak self] in self?.stats = $0 }, onNews: { [weak self] in self?.heard($0) })
            link = nil
            if Task.isCancelled { return }
            problem = ended
            guard ended == ScreenLink.dropped else { return }
            try? await Task.sleep(for: .seconds(1.5))
        }
    }

    /// An older Mac app never says which apps it can show. Then only its notices count.
    private func heard(_ row: Wire.Object) {
        if windows.apps == nil, row["apps"] == nil { if let text = row["notice"] as? String { notice = text } } else { windows.heard(row) }
    }

    #if DEBUG
    func demo(_ row: Wire.Object) { heard(row) }
    /// Uses the controls by themselves, the way fingers would, for scripts/ios_live.sh.
    func demonstrate(_ second: Int) {
        let frame = picture.frame, t = second * 1000
        switch second {
        case 4: picture.down(1, CGPoint(x: frame.minX + frame.width * 0.25, y: frame.midY), t); picture.up(1, t + 50)
        case 5: keys.modDown("cmd"); keys.press(MacLayout.compactLetters[2][3]); keys.modUp("cmd", t)
        case 6: send(Input(t: "text", s: "Labas, வணக்கம் 👋"))
        case 10: trackpad.down(1, 50, 50, t); for i in 1...20 { trackpad.move(1, 50 + Double(i) * 6, 50 - Double(i) * 2, t + i * 8) }; trackpad.up(1, t + 200)
        case 11: trackpad.down(1, 50, 50, t); trackpad.down(2, 90, 50, t); trackpad.up(1, t + 60); trackpad.up(2, t + 65)
        default: break
        }
    }
    func setDemo(shape: Double = 1.54) { connected = true; self.shape = shape; picture.shape = shape; stats = ScreenStats(fps: 58, delay: 74, kbps: 2900, width: 1568, height: 1018) }
    #endif
}

/// Shows each picture the moment it's decoded.
final class ScreenLayer: UIView {
    private let video = AVSampleBufferDisplayLayer()
    private nonisolated(unsafe) let renderer: AVSampleBufferVideoRenderer      // made to be fed from any thread
    override init(frame: CGRect) {
        renderer = video.sampleBufferRenderer
        super.init(frame: frame)
        video.videoGravity = .resize
        layer.addSublayer(video)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() { super.layoutSubviews(); CATransaction.begin(); CATransaction.setDisableActions(true); video.frame = bounds; CATransaction.commit() }

    #if DEBUG
    var state: String { "\(renderer.status == .rendering ? "rendering" : renderer.status == .failed ? "FAILED" : "unknown")\(renderer.error.map { " \($0)" } ?? "")" }
    #endif

    /// Called on the decoder's queue.
    nonisolated func show(_ picture: CMSampleBuffer) {
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding { renderer.flush() }
        renderer.enqueue(picture)
    }
}
private struct ScreenLayerView: UIViewRepresentable {
    let layer: ScreenLayer
    func makeUIView(context: Context) -> ScreenLayer { layer }
    func updateUIView(_ view: ScreenLayer, context: Context) {}
}

/// The Mac's screen with a keyboard and trackpad below it, like a small laptop.
/// The connection lives exactly as long as the picture is on screen.
struct MacScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    let remote: Remote
    @State private var mode: DeckMode
    @State private var deckShown = true
    @State private var saving = false
    @State private var attempt = 0
    @State private var full = CGSize.zero
    @Environment(\.displayScale) private var scale
    private struct Run: Equatable { var active: Bool, attempt: Int }

    private let more: Bool
    init(remote: Remote, mode: DeckMode = .keys, more: Bool = false) { self.remote = remote; _mode = State(initialValue: mode); self.more = more }

    var body: some View {
        GeometryReader { box in
            let deck = deckShown && !saving
            VStack(spacing: 0) {
                PictureView(remote: remote, deckShown: deck, again: { attempt += 1 }) { model.closeScreen() }
                    .overlay(alignment: .bottom) { if model.mac?.locked == true { LockCard(saving: $saving).transition(.move(edge: .bottom).combined(with: .opacity)) } }
                if deck {
                    DeckView(remote: remote, mode: $mode, width: box.size.width, height: height(box.size.height), more: more, onHide: { deckShown = false }) { model.closeScreen() }
                        .frame(height: height(box.size.height)).transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .overlay { WindowList(picker: remote.windows) }
            .overlay(alignment: .bottom) { if !deckShown, !saving, model.mac?.locked != true { ShowControls { deckShown = true } } }
            .animation(Theme.ease, value: deck).animation(Theme.ease, value: model.mac?.locked)
        }
        .background { Color.clear.onGeometryChange(for: CGSize.self, of: \.size) { full = $0 }.ignoresSafeArea(.keyboard) }
        .background(Color.black.ignoresSafeArea())
        // The room a window should fill. While typing with the phone's keyboard it stays the same, so the Mac's window doesn't jump around.
        .task(id: room) {
            if remote.windows.view.window != 0, (try? await Task.sleep(for: .milliseconds(400))) == nil { return }
            remote.windows.resized(room)
        }
        .task(id: remote.windows.note) { if remote.windows.note != nil, (try? await Task.sleep(for: .seconds(8))) != nil { remote.windows.note = nil } }
        .environment(\.colorScheme, .dark).dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .statusBarHidden().persistentSystemOverlays(.hidden).defersSystemGestures(on: .all)
        .task(id: Run(active: phase != .background, attempt: attempt)) {
            #if DEBUG
            if let live = Demo.live {
                let report = Task {
                    for second in 1... {
                        try? await Task.sleep(for: .seconds(1))
                        if Task.isCancelled { return }
                        let front = UIApplication.shared.applicationState == .active
                        print("live: \(front ? "front" : "away") \(second) s, \(remote.stats), \(remote.problem ?? "no problem"), picture \(remote.layer.state)")
                        if front { remote.demonstrate(second); if second == 9 { mode = .trackpad } }
                    }
                }
                await remote.run { _ in live }
                return report.cancel()
            }
            if ProcessInfo.processInfo.environment["PROMPTAWAY_DEMO"] != nil { return }
            #endif
            if phase != .background { await remote.run { model.screenLink(sound: $0) } }
        }
        .onChange(of: phase) { if phase == .background { remote.voice.cancel() } }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            remote.voice.cancel()
        }
    }

    /// Half and half. On a phone held sideways, half is too little for keys.
    private func height(_ all: CGFloat) -> CGFloat { mode == .type ? 170 : keysHeight(all) }
    private func keysHeight(_ all: CGFloat) -> CGFloat { max(all * 0.5, min(238, all * 0.62)) }
    private var room: PictureArea { PictureArea(w: Int(full.width), h: Int(full.height - (deckShown ? keysHeight(full.height) : 0)), px: Int(full.width * scale)) }
}

private struct ShowControls: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) { GlyphIcon(.show).frame(width: 18, height: 18); Text("Controls").font(Deck.font(14)) }.padding(.horizontal, 18).frame(height: 44)
        }.buttonStyle(Lit(back: Deck.top.opacity(0.88), corner: 14)).padding(.bottom, 14).accessibilityLabel("Show controls")
    }
}

/// The picture. With the deck showing, it's touched directly. With the deck hidden, all of it is a trackpad.
private struct PictureView: View {
    let remote: Remote, deckShown: Bool, again: () -> Void, onClose: () -> Void
    @State private var hold: Task<Void, Never>?
    @State private var holding = false

    var body: some View {
        let touch = remote.picture!
        GeometryReader { box in
            ZStack(alignment: .topLeading) {
                ScreenLayerView(layer: remote.layer).aspectRatio(remote.shape, contentMode: .fit)
                    .frame(width: box.size.width, height: box.size.height)
                    .scaleEffect(touch.zoom, anchor: .topLeading).offset(x: touch.pan.x, y: touch.pan.y)
                    .accessibilityElement().accessibilityLabel("Your Mac’s screen")
                if !remote.connected, remote.problem == nil { Text("Connecting to your Mac’s screen").font(Deck.font(14, 400)).foregroundStyle(Deck.soft).frame(maxWidth: .infinity, maxHeight: .infinity) }
                if deckShown {
                    Touches { phase, id, at, t in
                        switch phase {
                        case .down:
                            touch.down(id, at, t); hold?.cancel()
                            hold = Task { if (try? await Task.sleep(for: .milliseconds(PictureTouch.holdAfter + 5))) != nil { touch.tick(Touches.now) } }
                        case .move: touch.move(id, at)
                        case .up: touch.up(id, t); hold?.cancel()
                        case .cancel: touch.cancel(); hold?.cancel()
                        }
                    }
                } else { TrackpadTouches(trackpad: remote.trackpad, send: remote.send) { _, on in if holding != on { holding = on } } }
            }
            .onChange(of: box.size, initial: true) { touch.resized(box.size) }
            .onChange(of: remote.windows.view.window) { touch.fit() }
        }
        .clipped()
        .overlay { if remote.problem == nil { WindowStatus(picker: remote.windows) } }
        .overlay(alignment: .top) {
            HStack(alignment: .top, spacing: 8) {
                Button(action: onClose) { GlyphIcon(.close).frame(width: 20, height: 20).frame(width: 40, height: 40) }.buttonStyle(Lit(back: Deck.top.opacity(0.85))).accessibilityLabel("Close Mac screen")
                ZStack { Color.clear.frame(height: 1); message }.frame(maxWidth: .infinity)
                if touch.zoom > 1.01 {
                    Button { withAnimation(Theme.ease) { touch.fit() } } label: { HStack(spacing: 6) { GlyphIcon(.fit).frame(width: 16, height: 16); Text("Fit").font(Deck.font(13)) }.padding(.horizontal, 12).frame(height: 40) }
                        .buttonStyle(Lit(back: Deck.top.opacity(0.85))).accessibilityLabel("Show the whole picture")
                } else { Color.clear.frame(width: 40, height: 1) }
            }.padding(10)
        }
    }

    @ViewBuilder private var message: some View {
        if let text = remote.problem ?? remote.notice ?? remote.windows.note {
            VStack(alignment: .leading, spacing: 8) {
                Text(text).font(Deck.font(14, 400)).fixedSize(horizontal: false, vertical: true)
                // A dropped connection is already being tried again.
                if remote.problem == nil { Button("OK") { remote.notice = nil; remote.windows.note = nil }.font(Deck.font(14, 600)).frame(minHeight: 32) }
                else if text != ScreenLink.dropped { Button("Try again") { remote.problem = nil; again() }.font(Deck.font(14, 600)).frame(minHeight: 32) }
            }
            .foregroundStyle(Deck.onLamp).buttonStyle(.plain).padding(.horizontal, 16).padding(.vertical, 10).background(Deck.lamp, in: RoundedRectangle(cornerRadius: 14, style: .continuous)).frame(maxWidth: 560)
        } else if holding, !deckShown { HoldingNote() }
    }
}

/// Slides up over the lock screen: unlock with Face ID, or save the password first.
private struct LockCard: View {
    @Environment(AppModel.self) private var model
    @Binding var saving: Bool
    @State private var password = ""
    @State private var message: String?
    @State private var busy = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                GlyphIcon(.lock).frame(width: 24, height: 24).foregroundStyle(Deck.lamp)
                Text(busy ? "Unlocking your Mac" : "Your Mac is locked").font(Deck.font(18, 600)).foregroundStyle(Deck.ink)
            }
            if !model.canUnlock { quiet("Unlocking from here works only through Tailscale, so the password is always encrypted on the way.") }
            else if saving {
                quiet("Type your Mac’s login password once. It’s saved only on this phone, and only \(Vault.way == "passcode" ? "this phone’s passcode" : "\(Vault.way) or this phone’s passcode") can read it back. Your Mac types it only at its lock screen and doesn’t keep it.")
                SecureField("", text: $password, prompt: Text("Mac password").foregroundStyle(Deck.soft)).font(Deck.font(16, 400)).foregroundStyle(Deck.ink).tint(Deck.lamp).focused($focused)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done).onSubmit(save).accessibilityLabel("Mac password")
                    .padding(.horizontal, 16).padding(.vertical, 13).background(Deck.key, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                HStack(spacing: 8) {
                    button("Not now", main: false) { saving = false; password = "" }
                    button("Save", main: true, action: save).disabled(password.isEmpty).opacity(password.isEmpty ? 0.4 : 1)
                }
            } else if model.passwordSaved { button(busy ? "Unlocking" : Vault.way == "passcode" ? "Unlock with this phone’s passcode" : "Unlock with \(Vault.way)", main: true, action: unlock).disabled(busy) }
            else { button("Set up unlocking from this phone", main: true) { message = nil; saving = true; focused = true } }
            if let message { Text(message).font(Deck.font(14, 400)).foregroundStyle(Deck.lamp) }
            if !saving { Text("After a restart, someone has to sign in at the Mac once.").font(Deck.font(12, 400)).foregroundStyle(Deck.soft) }
        }
        .padding(.horizontal, 20).padding(.vertical, 18).frame(maxWidth: 460, alignment: .leading)
        .background(Deck.top.opacity(0.94), in: RoundedRectangle(cornerRadius: 20, style: .continuous)).padding(12)
        .onDisappear { saving = false; password = "" }
    }

    private func quiet(_ text: String) -> some View { Text(text).font(Deck.font(14, 400)).foregroundStyle(Deck.soft).fixedSize(horizontal: false, vertical: true) }
    private func button(_ text: String, main: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(text).font(Deck.font(15)).padding(.horizontal, 20).frame(maxWidth: .infinity, minHeight: 48) }.buttonStyle(Lit(back: main ? Deck.lamp : Deck.key, front: main ? Deck.onLamp : Deck.ink, corner: 14))
    }
    private func save() {
        guard !password.isEmpty else { return }
        message = model.savePassword(password)
        if message == nil { password = ""; saving = false; unlock() }
    }
    private func unlock() {
        guard !busy else { return }
        busy = true; message = nil
        Task { message = await model.unlockMac(); busy = false }
    }
}
