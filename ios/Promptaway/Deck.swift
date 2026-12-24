import SwiftUI

/// The deck under the Mac's screen. Always black, whatever the phone's theme, so the screen above it stays the brightest thing.
/// A key lights up white while it's pressed, like a pane of the window in Promptaway's icon, then fades back.
enum Deck {
    static let top = hex(0x111111), bottom = hex(0x000000), key = hex(0x262626), keyDim = hex(0x1A1A1A), plate = hex(0x0D0D0D)
    static let edge = Color.white.opacity(0.1), ink = hex(0xFAFAFA), soft = hex(0x9C9C9C), modOn = hex(0x4A4A4A), onMod = hex(0xFFFFFF)
    static let lamp = hex(0xFFFFFF), onLamp = hex(0x000000), pad = hex(0x111111), padEdge = hex(0x303030), glow = hex(0xFFFFFF)
    private static func hex(_ v: Int) -> Color { Color(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255) }

    @MainActor private static var fonts: [Int: Font] = [:]
    /// Keys have a fixed size, so their letters don't follow the phone's text size.
    @MainActor static func font(_ size: CGFloat, _ weight: Int = 500) -> Font {
        let id = Int(size * 10) * 1000 + weight
        if let made = fonts[id] { return made }
        let made = Font(Face.body.font(weight: weight, scale: size / Face.body.shape.size))
        fonts[id] = made
        return made
    }
}

enum DeckMode { case keys, trackpad, type }

@MainActor enum Buzz {
    private static let light = UIImpactFeedbackGenerator(style: .light), firm = UIImpactFeedbackGenerator(style: .medium)
    static func key() { light.impactOccurred(intensity: 0.7); light.prepare() }
    static func feel(_ feel: Trackpad.Feel) { feel == .tap ? key() : firm.impactOccurred() }
}

/// Every finger, the moment it lands. SwiftUI's own gestures wait to see what a touch becomes, and follow one finger at a time.
struct Touches: UIViewRepresentable {
    enum Phase { case down, move, up, cancel }
    /// Phase, a number for the finger, where, and when in milliseconds on the clock of `now`.
    let handle: (Phase, Int, CGPoint, Int) -> Void
    static var now: Int { Int(ProcessInfo.processInfo.systemUptime * 1000) }

    func makeUIView(context: Context) -> Glass { let view = Glass(); view.handle = handle; return view }
    func updateUIView(_ view: Glass, context: Context) { view.handle = handle }

    final class Glass: UIView {
        var handle: (Phase, Int, CGPoint, Int) -> Void = { _, _, _, _ in }
        private var ids: [ObjectIdentifier: Int] = [:], count = 0
        override init(frame: CGRect) { super.init(frame: frame); isMultipleTouchEnabled = true; backgroundColor = .clear; isAccessibilityElement = false }
        required init?(coder: NSCoder) { fatalError() }
        // Three fingers mean the Mac's gestures here, not iOS's undo.
        override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

        private func send(_ phase: Phase, _ touches: Set<UITouch>) {
            for touch in touches {
                let key = ObjectIdentifier(touch)
                if phase == .down { count += 1; ids[key] = count }
                guard let id = ids[key] else { continue }
                if phase == .up || phase == .cancel { ids[key] = nil }
                handle(phase, id, touch.location(in: self), Int(touch.timestamp * 1000))
            }
        }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { send(.down, touches) }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { send(.move, touches) }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { send(.up, touches) }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { send(.cancel, touches) }
    }
}

struct DeckView: View {
    let remote: Remote
    @Binding var mode: DeckMode
    let width: CGFloat, height: CGFloat, onHide: () -> Void, onClose: () -> Void
    @State private var more: Bool

    init(remote: Remote, mode: Binding<DeckMode>, width: CGFloat, height: CGFloat, more: Bool = false, onHide: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.remote = remote; _mode = mode; self.width = width; self.height = height; self.onHide = onHide; self.onClose = onClose; _more = State(initialValue: more)
    }

    // The switch between the whole screen and one window: beside the other buttons where there's room, or where a row of its own would squeeze the keys.
    private var roomy: Bool { width >= 900 }
    private var inline: Bool { remote.windows.apps != nil && (roomy || height < 300) && width >= 610 }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            // Not while the phone's own keyboard takes half of the screen.
            if remote.windows.apps != nil, !inline, mode != .type {
                HStack(spacing: 4) { SourceSwitch(picker: remote.windows); WindowName(picker: remote.windows); Spacer(minLength: 0) }
            }
            ZStack(alignment: .topTrailing) {
                switch mode {
                case .keys: Keyboard(keys: remote.keys)
                case .trackpad: TrackpadView(trackpad: remote.trackpad, send: remote.send)
                case .type: TypeBar(send: remote.send) { mode = .keys }.frame(maxHeight: .infinity, alignment: .top)
                }
                if remote.voice.listening || remote.voice.problem != nil { VoiceCard(voice: remote.voice, cancel: remote.stopSpeaking).frame(maxWidth: .infinity) }
                if more { MorePanel(remote: remote, done: { more = false }, onHide: onHide, onClose: onClose) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.init(top: 2, leading: 8, bottom: 8, trailing: 8))
        .background(Deck.bottom.ignoresSafeArea(edges: [.bottom, .horizontal]))
    }

    // Modes on the left, the voice button in the middle, Return and app switching on the right, as on Android.
    private var toolbar: some View {
        ZStack {
            HStack(spacing: 2) {
                bare(.keyboard, "Keyboard", on: mode == .keys) { mode = .keys }
                bare(.trackpad, "Trackpad", on: mode == .trackpad) { mode = .trackpad }
                Button { mode = mode == .type ? .keys : .type } label: { Text("Aa").font(Deck.font(16, 600)).frame(width: 44, height: 44) }
                    .buttonStyle(Lit(back: mode == .type ? Deck.modOn : .clear, front: mode == .type ? Deck.onMod : Deck.ink, corner: 12))
                    .accessibilityLabel("Type with this phone’s keyboard").accessibilityAddTraits(mode == .type ? .isSelected : [])
                if inline { SourceSwitch(picker: remote.windows).padding(.leading, 8) }
                Spacer(minLength: 0)
                if inline, roomy { WindowName(picker: remote.windows).frame(maxWidth: 230, alignment: .trailing) }
                if inline, !roomy { microphone.padding(.trailing, 4) }
                // While one window shows, the Mac brings it back before each key, so ⌘ tab would lead nowhere.
                bare(.apps, remote.windows.view.window == 0 ? "Switch apps" : "Switch windows") { if remote.windows.view.window == 0 { remote.send(.key(48, "cmd")) } else { remote.windows.tap(remote.windows.view.app) } }
                bare(.back, "Return") { remote.send(.key(36)) }
                bare(.more, "More", on: more) { more.toggle() }
            }
            if !inline || roomy { microphone }
        }.frame(height: 54)
    }
    private var microphone: some View {
        Button { remote.speak() } label: { GlyphIcon(.mic).frame(width: 24, height: 24).frame(width: 46, height: 46) }
            .buttonStyle(Lit(back: remote.voice.listening ? Deck.lamp : Deck.ink, front: remote.voice.listening ? Deck.onLamp : Deck.bottom, corner: 14))
            .accessibilityLabel(remote.voice.listening ? "Type what you said" : "Speak to type")
    }
    private func bare(_ glyph: Glyph, _ name: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { GlyphIcon(glyph).frame(width: 22, height: 22).frame(width: 44, height: 44) }
            .buttonStyle(Lit(back: on ? Deck.modOn : .clear, front: on ? Deck.onMod : Deck.ink, corner: 12)).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Lights up while pressed, like a key, so everything on the deck feels the same under a finger.
struct Lit: ButtonStyle {
    var back = Deck.key, front = Deck.ink, corner: CGFloat = 12
    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isPressed, shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        configuration.label.foregroundStyle(on ? Deck.onLamp : front).background(on ? Deck.lamp : back, in: shape).contentShape(shape)
            .animation(on ? nil : .easeOut(duration: 0.3), value: on)
            .onChange(of: on) { if on { Buzz.key() } }
    }
}

private struct Chip: View {
    var text: String? = nil, glyph: Glyph? = nil
    let name: String
    var on = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Group { if let glyph { GlyphIcon(glyph).frame(width: 20, height: 20) } else { Text(text ?? "").font(Deck.font(14)).lineLimit(1).fixedSize() } }
                .padding(.horizontal, glyph == nil ? 14 : 11).frame(height: 40)
        }.buttonStyle(Lit(back: on ? Deck.modOn : Deck.key, front: on ? Deck.onMod : Deck.ink)).accessibilityLabel(name)
    }
}

/// Everything else, out of the way until needed.
private struct MorePanel: View {
    let remote: Remote, done: () -> Void, onHide: () -> Void, onClose: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            row {
                Chip(text: "esc", name: "Escape", action: act(.key(53)))
                Chip(glyph: .search, name: "Spotlight", action: act(.key(49, "cmd")))
                Chip(glyph: .mission, name: "Mission Control", action: act(.key(126, "ctrl")))
                Chip(glyph: .lock, name: "Lock screen", action: act(.key(12, "cmd", "ctrl")))
            }
            row {
                Chip(text: "⌘ C", name: "Copy", action: act(.key(8, "cmd")))
                Chip(text: "⌘ V", name: "Paste", action: act(.key(9, "cmd")))
                Chip(text: "⌘ Z", name: "Undo", action: act(.key(6, "cmd")))
                Chip(text: "⌘ W", name: "Close window", action: act(.key(13, "cmd")))
            }
            row {
                Chip(glyph: remote.sound ? .volumeUp : .mute, name: remote.sound ? "Turn the Mac’s sound off" : "Turn the Mac’s sound on", on: remote.sound) { remote.sound.toggle() }
                Chip(text: "Hide controls", name: "Hide controls") { done(); onHide() }
                Chip(text: "Close", name: "Close Mac screen") { done(); onClose() }
            }
            if remote.stats.fps > 0 {
                Text("\(remote.stats.fps) frames a second, \(max(0, remote.stats.delay)) ms, \(String(format: "%.1f", Double(remote.stats.kbps) / 1000)) Mbit/s").font(Deck.font(12, 400)).foregroundStyle(Deck.soft).padding(.leading, 4)
            }
        }
        .padding(14).background(Deck.top, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Deck.padEdge)).padding(.top, 4).fixedSize()
    }
    private func row(@ViewBuilder _ content: () -> some View) -> some View { HStack(spacing: 6, content: content) }
    private func act(_ input: Input) -> () -> Void { { remote.send(input); done() } }
}

/// What the phone has heard so far. Nothing reaches the Mac until the person taps the microphone again.
private struct VoiceCard: View {
    let voice: Dictation, cancel: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(voice.problem ?? (voice.text.isEmpty ? "Listening" : voice.text)).font(Deck.font(16, 400)).foregroundStyle(Deck.ink).lineLimit(4).truncationMode(.head)
            if voice.problem == nil { Text("Tap the microphone again to type it on your Mac.").font(Deck.font(12, 400)).foregroundStyle(Deck.soft) }
            Chip(text: voice.problem == nil ? "Cancel" : "OK", name: voice.problem == nil ? "Cancel speaking" : "OK", action: cancel)
        }
        .frame(maxWidth: 420, alignment: .leading).padding(16).background(Deck.top, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Deck.padEdge)).padding(.top, 4)
    }
}

// MARK: Keyboard

@Observable private final class KeyLight { var on = false }

/// Where each key is, which finger is on it, and what repeats. Nothing here redraws the keyboard: a press changes only that key's light.
@MainActor private final class Plate {
    struct Slot { var def: KeyDef, frame: CGRect, light: KeyLight }
    var slots: [Slot] = []
    private var shape = "", touched: [Int: Int] = [:], repeats: [Int: Task<Void, Never>] = [:]

    /// Laid out again only when the size or the layer changes.
    func lay(_ size: CGSize, symbols: Bool) -> [Slot] {
        let id = "\(size.width)x\(size.height)\(symbols)"
        if id != shape { shape = id; slots = Self.layout(size, symbols: symbols).map { Slot(def: $0.0, frame: $0.1, light: KeyLight()) } }
        return slots
    }
    static func isSmall(_ size: CGSize) -> Bool { size.width < 560 || size.height < 192 }

    private static func layout(_ size: CGSize, symbols: Bool) -> [(KeyDef, CGRect)] {
        let small = isSmall(size), gap: CGFloat = small ? 6 : 5, units: CGFloat = small ? 11 : 14.5
        var out: [(KeyDef, CGRect)] = []
        // A key several units wide also covers the gaps between them.
        let unit = (size.width - gap * (small ? 10 : 13.5)) / units
        func wide(_ keys: CGFloat) -> CGFloat { unit * keys + gap * (keys - 1) }
        func put(_ keys: [KeyDef], _ y: CGFloat, _ height: CGFloat) -> CGFloat {
            var x: CGFloat = 0
            for key in keys { out.append((key, CGRect(x: x, y: y, width: wide(key.width), height: height))); x += wide(key.width) + gap }
            return x
        }
        if small {
            let height = min(max((size.height - gap * 3) / 4, 34), 72)
            var y = max(0, (size.height - height * 4 - gap * 3) / 2)
            for row in symbols ? MacLayout.compactSymbols : MacLayout.compactLetters { _ = put(row, y, height); y += height + gap }
        } else {
            // Five full rows and a short one for the function keys, sized to whatever room the deck has.
            let height = min(max((size.height - gap * 5) / 5.55, 30), 68), short = height * 0.55
            var y = max(0, (size.height - height * 5.55 - gap * 5) / 2)
            _ = put(MacLayout.function, y, short); y += short + gap
            for row in MacLayout.rows { _ = put(row, y, height); y += height + gap }
            let x = put(MacLayout.bottom, y, height), half = (height - 2) / 2
            out.append((MacLayout.left, CGRect(x: x, y: y + half + 2, width: unit, height: half)))
            out.append((MacLayout.up, CGRect(x: x + unit + gap, y: y, width: unit, height: half)))
            out.append((MacLayout.down, CGRect(x: x + unit + gap, y: y + half + 2, width: unit, height: half)))
            out.append((MacLayout.right, CGRect(x: x + (unit + gap) * 2, y: y + half + 2, width: unit, height: half)))
        }
        return out
    }

    /// The key goes out before anything is drawn.
    func touch(_ phase: Touches.Phase, _ finger: Int, _ at: CGPoint, _ t: Int, _ keys: Keys, layer: () -> Void) {
        switch phase {
        case .move: return
        case .down:
            guard let index = slots.indices.min(by: { away(slots[$0].frame, at) < away(slots[$1].frame, at) }), away(slots[index].frame, at) < 12 else { return }
            let slot = slots[index], def = slot.def
            touched[finger] = index
            if let mod = def.mod { keys.modDown(mod) } else if def.caps { keys.toggleCaps() } else if !def.layer { keys.press(def) }
            slot.light.on = true
            Buzz.key()
            // Held down, delete, space and the arrows repeat, as on the Mac.
            if def.repeats { repeats[finger] = Task { try? await Task.sleep(for: .milliseconds(380)); while !Task.isCancelled { keys.press(def); try? await Task.sleep(for: .milliseconds(40)) } } }
            if def.layer { slot.light.on = false; touched[finger] = nil; layer() }
        case .up, .cancel:
            repeats.removeValue(forKey: finger)?.cancel()
            guard let index = touched.removeValue(forKey: finger), slots.indices.contains(index) else { return }
            slots[index].light.on = false
            if let mod = slots[index].def.mod { phase == .up ? keys.modUp(mod, t) : keys.modCancel(mod) }
        }
    }
    private func away(_ frame: CGRect, _ at: CGPoint) -> CGFloat { hypot(max(frame.minX - at.x, at.x - frame.maxX, 0), max(frame.minY - at.y, at.y - frame.maxY, 0)) }

    /// The keyboard went away under someone's fingers: nothing may keep repeating or stay held.
    func letGo(_ keys: Keys) {
        repeats.values.forEach { $0.cancel() }; repeats = [:]
        for index in touched.values where slots.indices.contains(index) { slots[index].light.on = false; if let mod = slots[index].def.mod { keys.modCancel(mod) } }
        touched = [:]
    }
}

/// The keys sit on one rounded plate, like a MacBook's keyboard deck. With enough room it's the full Mac keyboard.
/// Otherwise it's a phone-sized one with bigger keys, and a 123 key for numbers and symbols.
private struct Keyboard: View {
    let keys: Keys
    @State private var symbols = false
    @State private var plate = Plate()
    var body: some View {
        GeometryReader { box in
            let slots = plate.lay(box.size, symbols: symbols), narrow = Plate.isSmall(box.size) || box.size.width < 700
            ZStack(alignment: .topLeading) {
                ForEach(slots.indices, id: \.self) { index in
                    KeyCap(def: slots[index].def, light: slots[index].light, keys: keys, narrow: narrow) { if slots[index].def.layer { symbols.toggle() } }
                        .frame(width: slots[index].frame.width, height: slots[index].frame.height)
                        .offset(x: slots[index].frame.minX, y: slots[index].frame.minY)
                }
                Touches { plate.touch($0, $1, $2, $3, keys) { symbols.toggle() } }
            }.id(symbols)
        }
        .padding(7)
        .background(Deck.plate, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Deck.edge)).padding(.top, 2)
        .onDisappear { plate.letGo(keys) }
    }
}

private struct KeyCap: View {
    let def: KeyDef, light: KeyLight, keys: Keys, narrow: Bool, layer: () -> Void
    var body: some View {
        let on = def.mod.map(keys.isOn) ?? (def.caps && keys.caps), stays = def.mod.map(keys.locked.contains) ?? (def.caps && keys.caps)
        let lit = light.on, shape = RoundedRectangle(cornerRadius: lit ? 5 : 8, style: .continuous)
        ZStack {
            shape.fill(lit ? Deck.lamp : on ? Deck.modOn : def.bare ? .clear : def.small || def.layer ? Deck.keyDim : Deck.key)
            label.foregroundStyle(lit ? Deck.onLamp : on ? Deck.onMod : Deck.ink)
            if stays { Circle().fill(Deck.lamp).frame(width: 5, height: 5).padding(6).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing) }
        }
        .animation(lit ? nil : .easeOut(duration: 0.3), value: lit)
        .accessibilityElement(children: .ignore).accessibilityLabel(def.name).accessibilityAddTraits(.isKeyboardKey).accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityAction {
            if let mod = def.mod { keys.modDown(mod); keys.modUp(mod, Touches.now) } else if def.caps { keys.toggleCaps() } else if def.layer { layer() } else { keys.press(def) }
        }
    }

    private static let symbols = ["⇧": "shift", "⇪": "capslock", "⇥": "arrow.right.to.line", "⌫": "delete.left", "⌃": "control", "⌥": "option", "⌘": "command",
                                  "←": "arrow.left", "→": "arrow.right", "↑": "arrow.up", "↓": "arrow.down"]

    @ViewBuilder private var label: some View {
        if let glyph = def.glyph { GlyphIcon(glyph).frame(width: 18, height: 18) }
        else if let upper = def.upper, def.label.first?.isLetter != true {
            VStack(spacing: 0) {
                Text(upper).font(Deck.font(11)).opacity(keys.shifted ? 1 : 0.6)
                Text(def.label).font(Deck.font(16)).opacity(keys.shifted ? 0.6 : 1)
            }
        } else if def.small {
            Text(narrow && def.label == "caps lock" ? "caps" : def.label).font(Deck.font(narrow ? 10 : 11)).lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, narrow ? 4 : 7).padding(.vertical, 5).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        } else if let symbol = Self.symbols[def.label] {
            // The phone's fallback font draws these characters tiny, so they're Apple's symbols.
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).minimumScaleFactor(0.5)
        } else if def.label != " " {
            // Capital letters, as printed on a Mac's keys. What's typed still follows shift and caps lock.
            Text(def.label.uppercased()).font(Deck.font(def.mod != nil || def.label.count > 1 ? 17 : 19)).minimumScaleFactor(0.5).lineLimit(1)
        }
    }
}

// MARK: Trackpad

/// Passes touches to a `Trackpad`, and looks once whether a finger rested. Also used on the picture when the controls are hidden.
struct TrackpadTouches: View {
    let trackpad: Trackpad, send: (Input) -> Void
    var changed: ([CGPoint], Bool) -> Void = { _, _ in }
    @State private var fingers = Fingers()
    private final class Fingers { var at: [Int: CGPoint] = [:], hold: Task<Void, Never>?, glide: Task<Void, Never>? }

    var body: some View {
        Touches { phase, id, at, t in
            switch phase {
            case .down:
                fingers.glide?.cancel()
                trackpad.down(id, at.x, at.y, t)
                fingers.at[id] = at
                fingers.hold?.cancel()
                fingers.hold = Task { if (try? await Task.sleep(for: .milliseconds(Trackpad.holdAfter + 5))) != nil { trackpad.tick(Touches.now); report() } }
            case .move: trackpad.move(id, at.x, at.y, t); fingers.at[id] = at
            case .up: trackpad.up(id, t); fingers.at[id] = nil
            case .cancel: trackpad.cancel(); fingers.at = [:]
            }
            if fingers.at.isEmpty { fingers.hold?.cancel() }
            report()
        }
        .onAppear {
            trackpad.onFeel = { Buzz.feel($0) }
            // After a quick two-finger scroll the page glides on and slows, as on a Mac.
            trackpad.onFling = { vx, vy in
                fingers.glide?.cancel()
                fingers.glide = Task {
                    var x = vx, y = vy
                    while !Task.isCancelled, abs(x) + abs(y) > 0.03 { send(Input(t: "scroll", x: x * 16, y: y * 16)); x *= 0.92; y *= 0.92; try? await Task.sleep(for: .milliseconds(16)) }
                }
            }
        }
        .onDisappear { fingers.hold?.cancel(); fingers.glide?.cancel(); trackpad.cancel() }
    }
    private func report() { changed(Array(fingers.at.values), trackpad.locked) }
}

private struct TrackpadView: View {
    let trackpad: Trackpad, send: (Input) -> Void
    @State private var touches: [CGPoint] = []
    @State private var holding = false
    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                // A soft light under each finger, drawn only while touching.
                Canvas { context, _ in
                    for at in touches { context.fill(Path(ellipseIn: CGRect(x: at.x - 70, y: at.y - 70, width: 140, height: 140)), with: .radialGradient(Gradient(colors: [Deck.glow.opacity(0.32), .clear]), center: at, startRadius: 0, endRadius: 70)) }
                }
                if touches.isEmpty, !holding {
                    Text("Two fingers scroll, tap with two to right-click, three fingers swipe").font(Deck.font(11, 400)).foregroundStyle(Deck.soft.opacity(0.75)).multilineTextAlignment(.center)
                        .padding(10).frame(maxHeight: .infinity, alignment: .bottom)
                }
                if holding { HoldingNote().padding(10).frame(maxHeight: .infinity, alignment: .top) }
                TrackpadTouches(trackpad: trackpad, send: send) { touches = $0; if holding != $1 { holding = $1 } }
            }
            .background(Deck.pad).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Deck.padEdge).allowsHitTesting(false))
            .accessibilityElement().accessibilityLabel("Trackpad").accessibilityAddTraits(.allowsDirectInteraction)
            ScrollRail(send: send).frame(width: 38)
        }.padding(.top, 2).onAppear { holding = trackpad.locked }
    }
}

struct HoldingNote: View {
    var body: some View { Text("Holding. Tap to let go").font(Deck.font(13)).foregroundStyle(Deck.onLamp).padding(.horizontal, 12).padding(.vertical, 6).background(Deck.lamp, in: RoundedRectangle(cornerRadius: 10, style: .continuous)) }
}

/// A slim strip at the edge for scrolling with one thumb. Its ridges move with the finger.
private struct ScrollRail: View {
    let send: (Input) -> Void
    @State private var shift: CGFloat = 0
    @State private var last: CGFloat?
    var body: some View {
        ZStack {
            Canvas { context, size in
                let step: CGFloat = 9
                var y = shift.truncatingRemainder(dividingBy: step)
                if y < 0 { y += step }
                while y < size.height {
                    let fade = max(0, min(1, 1 - abs(y / size.height - 0.5) * 1.6))
                    var line = Path(); line.move(to: CGPoint(x: size.width * 0.3, y: y)); line.addLine(to: CGPoint(x: size.width * 0.7, y: y))
                    context.stroke(line, with: .color(Deck.soft.opacity(0.35 * fade)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    y += step
                }
            }.padding(.vertical, 14)
            Touches { phase, _, at, _ in
                switch phase {
                case .down: last = at.y
                case .move: if let before = last { shift += at.y - before; send(Input(t: "scroll", x: 0, y: (at.y - before) * 3)); last = at.y }
                default: last = nil
                }
            }
        }
        .background(last == nil ? Deck.pad : Deck.key).clipShape(Capsule()).overlay(Capsule().strokeBorder(Deck.padEdge).allowsHitTesting(false))
        .accessibilityElement().accessibilityLabel("Scroll").accessibilityAdjustableAction { send(Input(t: "scroll", x: 0, y: $0 == .increment ? 200 : -200)) }
    }
}

// MARK: Typing

/// Typing with the phone's own keyboard: any language, suggestions and dictation.
private struct TypeBar: View {
    let send: (Input) -> Void, done: () -> Void
    @State private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                TextField("", text: $text, prompt: Text("Type here, then send it to the Mac").foregroundStyle(Deck.soft), axis: .vertical).lineLimit(1...3).font(Deck.font(16, 400)).foregroundStyle(Deck.ink).tint(Deck.lamp)
                    .padding(.horizontal, 18).padding(.vertical, 12).background(Deck.key, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .focused($focused).submitLabel(.send).accessibilityLabel("Text for the Mac")
                    .onChange(of: text) { before, now in
                        // In a field that grows, the return key types a new line instead of sending.
                        if now.count == before.count + 1, now.filter(\.isNewline).count > before.filter(\.isNewline).count { text = before; type(enter: false) }
                    }
                Chip(text: "Type", name: "Type it on the Mac") { type(enter: false) }
                Chip(glyph: .back, name: "Type it and press Return") { type(enter: true) }
            }
            HStack(spacing: 6) {
                Chip(text: "delete", name: "Delete") { send(.key(51)) }
                Chip(text: "tab", name: "Tab") { send(.key(48)) }
                Chip(text: "Mac keys", name: "Back to the Mac keyboard", action: done)
            }
            Text("Nothing is sent until you tap Type.").font(Deck.font(12, 400)).foregroundStyle(Deck.soft).padding(.horizontal, 8)
        }.onAppear { focused = true }
    }
    private func type(enter: Bool) {
        if !text.isEmpty { send(Input(t: "text", s: text)) }
        if enter { send(.key(36)) }
        text = ""
    }
}

// MARK: Glyphs

/// The deck's icons, drawn on the same 24 by 24 grid and with the same shapes as on Android. They take the colour around them.
struct GlyphIcon: View {
    let glyph: Glyph
    init(_ glyph: Glyph) { self.glyph = glyph }
    var body: some View {
        GeometryReader { box in
            let u = box.size.width / 24, shapes = Self.paths(glyph, u)
            ZStack { shapes.line.stroke(style: StrokeStyle(lineWidth: 1.8 * u, lineCap: .round, lineJoin: .round)); shapes.fill.fill() }
        }.accessibilityHidden(true)
    }

    private static func paths(_ glyph: Glyph, _ u: CGFloat) -> (line: Path, fill: Path) {
        var line = Path(), fill = Path()
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * u, y: y * u) }
        func draw(_ points: (CGFloat, CGFloat)..., close: Bool = false) { line.addLines(points.map { p($0.0, $0.1) }); if close { line.closeSubpath() } }
        func solid(_ points: (CGFloat, CGFloat)...) { fill.addLines(points.map { p($0.0, $0.1) }); fill.closeSubpath() }
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path { Path(roundedRect: CGRect(x: x * u, y: y * u, width: w * u, height: h * u), cornerRadius: r * u) }
        func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: (x - r) * u, y: (y - r) * u, width: 2 * r * u, height: 2 * r * u)) }
        /// Part of an ellipse, clockwise from `from` degrees.
        func arc(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ from: Double, _ sweep: Double) {
            line.addLines((0...20).map { i in let a = (from + sweep * Double(i) / 20) * .pi / 180; return p(x + rx * cos(a), y + ry * sin(a)) })
        }
        func speaker() { draw((4, 9.5), (7.5, 9.5), (12, 5.5), (12, 18.5), (7.5, 14.5), (4, 14.5), close: true) }
        func sun(_ rays: CGFloat) {
            line.addPath(dot(12, 12, 3.6))
            for i in 0..<8 { let a = Double(i) * .pi / 4, c = cos(a), s = sin(a); draw((12 + c * 6.6, 12 + s * 6.6), (12 + c * (6.6 + rays), 12 + s * (6.6 + rays))) }
        }
        switch glyph {
        case .keyboard: line.addPath(rect(2.5, 6, 19, 12, 3)); for x in [6.5, 10, 13.5, 17] { fill.addPath(dot(x, 10, 0.9)) }; draw((8, 14.2), (16, 14.2))
        case .trackpad: line.addPath(rect(3, 5, 18, 14, 3.5)); draw((3.5, 15), (20.5, 15)); draw((12, 15), (12, 18.5))
        case .search: line.addPath(dot(10.5, 10.5, 5.6)); draw((14.7, 14.7), (19.5, 19.5))
        case .mission: line.addPath(rect(3, 4.5, 8, 6, 1.6)); line.addPath(rect(13, 4.5, 8, 6, 1.6)); line.addPath(rect(3, 13.5, 18, 6, 1.6))
        case .apps: for x in [5.0, 12, 19] { for y in [5.0, 12, 19] { fill.addPath(dot(x, y, 1.6)) } }
        case .brightDown: sun(1.4)
        case .brightUp: sun(3)
        case .previous: solid((12, 7), (6, 12), (12, 17)); solid((19, 7), (13, 12), (19, 17))
        case .next: solid((5, 7), (11, 12), (5, 17)); solid((12, 7), (18, 12), (12, 17))
        case .play: solid((5, 6.5), (12, 12), (5, 17.5)); fill.addPath(rect(14, 7, 2.2, 10, 1)); fill.addPath(rect(18, 7, 2.2, 10, 1))
        case .mute: speaker(); draw((15, 9.5), (20, 14.5)); draw((20, 9.5), (15, 14.5))
        case .volumeDown: speaker(); arc(14, 12, 3, 3.5, -50, 100)
        case .volumeUp: speaker(); arc(14, 12, 3, 3.5, -50, 100); arc(16, 12, 5, 6.5, -55, 110)
        case .show: draw((6, 14.5), (12, 8.5), (18, 14.5))
        case .close: draw((7, 7), (17, 17)); draw((17, 7), (7, 17))
        case .fit: draw((4, 9), (4, 4), (9, 4)); draw((15, 4), (20, 4), (20, 9)); draw((20, 15), (20, 20), (15, 20)); draw((9, 20), (4, 20), (4, 15))
        case .mic: fill.addPath(rect(9, 3.5, 6, 11, 3)); arc(12, 12.5, 6.5, 5.5, 0, 180); draw((12, 18), (12, 21))
        case .back: draw((19, 5), (19, 13), (6, 13)); draw((10, 9), (6, 13), (10, 17))
        case .more: for x in [6.0, 12, 18] { fill.addPath(dot(x, 12, 1.8)) }
        case .lock: line.addPath(rect(5, 10.5, 14, 10, 2.5)); arc(12, 9, 4, 5, 180, 180); fill.addPath(dot(12, 15.5, 1.3))
        }
        return (line, fill)
    }
}
