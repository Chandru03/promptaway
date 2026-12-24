import SwiftUI

/// Black and white. Colour never carries meaning here: whatever needs the person is the one solid block on a screen (see `inverted`),
/// and everything else is ink on paper with thin lines. Android, the Mac app and the phone page still have the older dusk and lamp colours.
enum Theme {
    static let surface = dynamic(0xFFFFFF, 0x000000), low = dynamic(0xF5F5F5, 0x141414), high = dynamic(0xEAEAEA, 0x262626)
    static let ink = dynamic(0x0A0A0A, 0xFAFAFA), soft = dynamic(0x5E5E5E, 0xA3A3A3), line = dynamic(0xDEDEDE, 0x303030)
    /// The tile behind the four panes stays dark in both themes, so that a lit pane is always white.
    static let tile = dynamic(0x0A0A0A, 0x262626)
    /// One curve for everything that moves: quick to start, and it settles without a bounce.
    static let ease = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.36)
    /// Buttons, fields and tiles share one corner, and what holds them has a larger one.
    static let corner: CGFloat = 14, outer: CGFloat = 20

    private static func dynamic(_ light: Int, _ dark: Int) -> Color {
        func color(_ hex: Int) -> UIColor { UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
        return Color(uiColor: UIColor { color($0.userInterfaceStyle == .dark ? dark : light) })
    }
}

/// White on black in the light theme, black on white in the dark one. Everything inside follows by itself, so its buttons and fields need no colours of their own.
private struct Inverted: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View { content.foregroundStyle(Theme.ink).tint(Theme.ink).environment(\.colorScheme, scheme == .dark ? .light : .dark) }
}

/// The one container: a thin line around its content.
struct Framed: ViewModifier {
    var corner = Theme.outer
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        content.background(Theme.surface, in: shape).clipShape(shape).overlay(shape.strokeBorder(Theme.line).allowsHitTesting(false))
    }
}

extension View {
    /// Only for what needs the person.
    func inverted() -> some View { modifier(Inverted()) }
    func framed(_ corner: CGFloat = Theme.outer) -> some View { modifier(Framed(corner: corner)) }
}

/// Something went wrong. The sign and the words say so, not a colour.
struct Fault: View {
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Icon(.warn).frame(width: 20, height: 20)
            Text(text).face(.medium).frame(maxWidth: .infinity, alignment: .leading)
        }.foregroundStyle(Theme.ink).padding(.horizontal, 16).padding(.vertical, 12).background(Theme.low, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)).accessibilityElement(children: .combine)
    }
}

// MARK: Type

/// Google Sans, from the same file as the phone page. Scripts it leaves out use the phone's own font.
enum Face {
    case large, title, heading, group, body, medium, small, label, mono
    /// Size, line height and weight. Size leads the eye, so nothing is bolder than 600.
    var shape: (size: CGFloat, line: CGFloat, weight: Int) {
        switch self {
        case .large: (32, 40, 500)
        case .title: (26, 32, 500)
        case .heading: (17, 24, 500)
        case .group: (14, 20, 500)
        case .body: (16, 24, 400)
        case .medium: (14, 20, 400)
        case .small: (12, 16, 400)
        case .label: (15, 20, 500)
        case .mono: (13, 19, 400)
        }
    }
    func font(weight: Int? = nil, scale: CGFloat) -> UIFont {
        let size = shape.size * scale
        if self == .mono { return .monospacedSystemFont(ofSize: size, weight: .regular) }
        let axis = 0x77676874       // "wght"
        let variation = UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String)
        return UIFont(descriptor: UIFontDescriptor(fontAttributes: [.name: "PromptawaySans", variation: [axis: weight ?? shape.weight]]), size: size)
    }
}

private struct FaceModifier: ViewModifier {
    let face: Face, weight: Int?
    @ScaledMetric(relativeTo: .body) private var scale = 1.0
    func body(content: Content) -> some View {
        let font = face.font(weight: weight, scale: scale), extra = max(0, face.shape.line * scale - font.lineHeight)
        content.font(Font(font)).lineSpacing(extra).padding(.vertical, extra / 2)
    }
}
extension View {
    /// Follows the text size chosen in the phone's settings.
    func face(_ face: Face, weight: Int? = nil) -> some View { modifier(FaceModifier(face: face, weight: weight)) }
}

// MARK: Buttons

enum Tone {
    /// `main` is the one solid button of a screen. `plain` is only an outline.
    case main, quiet, plain
    var colors: (back: Color, front: Color) {
        switch self {
        case .main: (Theme.ink, Theme.surface)
        case .quiet: (Theme.high, Theme.ink)
        case .plain: (Theme.surface, Theme.ink)
        }
    }
}

struct Pressable: ButtonStyle {
    var tone = Tone.quiet, corner = Theme.corner
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous), pressed = configuration.isPressed
        configuration.label
            .foregroundStyle(tone.colors.front)
            .background(tone.colors.back, in: shape)
            .overlay { if tone == .plain { shape.strokeBorder(Theme.ink.opacity(0.24)) } }
            .overlay(tone.colors.front.opacity(pressed ? 0.12 : 0), in: shape)
            .contentShape(shape)
            .scaleEffect(pressed ? 0.98 : 1)
            .opacity(enabled ? 1 : 0.35)
            .animation(.easeOut(duration: 0.14), value: pressed)
    }
}

struct Pill: View {
    let text: String
    var tone = Tone.plain, wide = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(text).face(.label).multilineTextAlignment(.center).padding(.horizontal, 20).padding(.vertical, 8).frame(maxWidth: wide ? .infinity : nil, minHeight: 48)
        }.buttonStyle(Pressable(tone: tone))
    }
}

/// A 48 point square button with one of the app's own line icons.
struct SquareButton: View {
    let icon: Icon, label: String
    var tone = Tone.quiet
    let action: () -> Void
    var body: some View {
        Button(action: action) { icon.frame(width: 22, height: 22).frame(width: 48, height: 48) }
            .buttonStyle(Pressable(tone: tone)).accessibilityLabel(label)
    }
}

/// A choice of a few, side by side.
struct Segments<Value: Hashable>: View {
    let options: [(id: Value, name: String)], chosen: Value?, pick: (Value) -> Void
    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.id) { option in
                let on = option.id == chosen
                Button { if !on { pick(option.id) } } label: {
                    Text(option.name).face(.medium, weight: 500).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 4).frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(on ? Theme.surface : Theme.soft).background(on ? Theme.ink : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }.padding(4).background(Theme.low, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)).animation(.easeOut(duration: 0.16), value: chosen)
    }
}

/// How full something is. Only one that's nearly full is drawn in ink, with the sign beside its number.
struct Meter: View {
    let name: String, value: String, share: Double, high: Bool, detail: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(name).face(.body).frame(maxWidth: .infinity, alignment: .leading)
                if high { Icon(.warn).frame(width: 18, height: 18).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 } }
                Text(value).face(.title).monospacedDigit()
            }
            GeometryReader { box in
                Capsule().fill(Theme.high)
                Capsule().fill(high ? Theme.ink : Theme.soft).frame(width: share <= 0 ? 0 : max(6, box.size.width * min(1, share)))
            }.frame(height: 6)
            if let detail { Text(detail).face(.small).foregroundStyle(Theme.soft) }
        }.accessibilityElement(children: .combine)
    }
}

/// The app's own line icons, on a 24 by 24 grid with one weight of line.
struct Icon: View {
    enum Name { case agents, away, back, bell, bellOn, below, check, close, down, more, next, page, panel, plus, screen, send, stop, warn }
    let name: Name
    init(_ name: Name) { self.name = name }

    var body: some View {
        GeometryReader { box in
            path(in: box.frame(in: .local)).stroke(style: StrokeStyle(lineWidth: (name == .more ? 3 : 1.75) * box.size.width / 24, lineCap: .round, lineJoin: .round))
            if name == .bellOn { bell(box.size.width / 24).fill() }
            if name == .stop { path(in: box.frame(in: .local)).fill() }
        }.accessibilityHidden(true)
    }

    private func bell(_ unit: CGFloat) -> Path {
        var path = Path()
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * unit, y: y * unit) }
        path.move(to: p(6, 16.5)); path.addLine(to: p(6, 10.5))
        path.addArc(center: p(12, 10.5), radius: 6 * unit, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
        path.addLines([p(18, 10.5), p(18, 16.5), p(19.5, 18), p(4.5, 18), p(6, 16.5)])
        path.closeSubpath()
        return path
    }

    private func path(in rect: CGRect) -> Path {
        let unit = rect.width / 24
        var path = Path()
        func line(_ points: (CGFloat, CGFloat)...) { path.addLines(points.map { CGPoint(x: rect.minX + $0.0 * unit, y: rect.minY + $0.1 * unit) }) }
        switch name {
        // One worker leading two others.
        case .agents:
            for (x, y, r) in [(12.0, 6.5, 2.8), (5.5, 17.5, 2.5), (18.5, 17.5, 2.5)] {
                path.addEllipse(in: CGRect(x: rect.minX + (x - r) * unit, y: rect.minY + (y - r) * unit, width: 2 * r * unit, height: 2 * r * unit))
            }
            line((10.4, 9), (7, 15.1)); line((13.6, 9), (17, 15.1))
        case .bell, .bellOn:
            path.addPath(bell(unit)); line((10, 21), (14, 21))
            // It rings.
            if name == .bellOn { line((2.5, 8.5), (3.3, 6.1), (5, 4)); line((21.5, 8.5), (20.7, 6.1), (19, 4)) }
        // A Mac's lid on its way down.
        case .away: line((3, 18.5), (21, 18.5)); line((5.5, 18.5), (8.5, 9), (20.5, 9), (18.5, 15))
        case .screen:
            path.addRoundedRect(in: CGRect(x: rect.minX + 5 * unit, y: rect.minY + 5 * unit, width: 14 * unit, height: 10 * unit), cornerSize: CGSize(width: 2 * unit, height: 2 * unit))
            line((2.5, 19), (21.5, 19))
        case .check: line((5, 12.5), (10, 17.5), (19, 7))
        case .next: line((9.5, 5.5), (16, 12), (9.5, 18.5))
        case .warn: line((12, 4), (21, 19.5), (3, 19.5)); path.closeSubpath(); line((12, 10), (12, 14)); line((12, 16.9), (12, 16.91))
        case .below: line((12, 4), (12, 13)); line((8, 9.5), (12, 13.5), (16, 9.5)); line((5, 19), (19, 19))
        case .down: line((6, 9), (12, 15), (18, 9))
        case .close: line((6.5, 6.5), (17.5, 17.5)); line((17.5, 6.5), (6.5, 17.5))
        case .page: line((13.5, 4), (6.5, 4), (6.5, 20), (17.5, 20), (17.5, 8), (13.5, 4), (13.5, 8), (17.5, 8))
        case .back: line((15, 5), (8, 12), (15, 19))
        case .more: for y in [5.5, 12, 18.5] { line((12, y), (12, y + 0.01)) }
        case .panel:
            path.addRoundedRect(in: CGRect(x: rect.minX + 4 * unit, y: rect.minY + 4.5 * unit, width: 16 * unit, height: 15 * unit), cornerSize: CGSize(width: 3 * unit, height: 3 * unit))
            line((9.5, 4.5), (9.5, 19.5))
        case .plus: line((12, 5), (12, 19)); line((5, 12), (19, 12))
        case .send: line((12, 19), (12, 5)); line((6, 11), (12, 5), (18, 11))
        case .stop: line((8, 8), (16, 8), (16, 16), (8, 16)); path.closeSubpath()
        }
        return path
    }
}

// MARK: Signature

/// Four panes, as in the app's icon. Each is one condition for leaving the Mac: awake, plugged in, restarts itself, reachable.
struct LitWindow: View {
    var ready: Readiness, on: Bool, size: CGFloat
    var body: some View {
        let inside = size * 0.6, gap = inside * 0.12, side = (inside - gap) / 2
        VStack(spacing: gap) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<2, id: \.self) { column in
                        let lit = on && ready.panes[row * 2 + column]
                        RoundedRectangle(cornerRadius: side * 0.24, style: .continuous).fill(.white.opacity(lit ? 1 : 0.24)).frame(width: side, height: side).animation(Theme.ease, value: lit)
                    }
                }
            }
        }
        .frame(width: size, height: size).background(Theme.tile, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)).accessibilityHidden(true)
    }
}

extension EnvironmentValues {
    /// True behind another screen, where nothing should move.
    @Entry var covered = false
}

/// The same four panes, small, say how a session is: all solid when it needs the person, one solid pane that goes round while Claude works,
/// and faint ones when it's quiet. It moves a quarter, then rests. A constantly spinning mark would redraw up to 120 times a second
/// for as long as Claude works, which is the most battery this app could waste.
struct StatusMark: View {
    let status: Status
    @State private var turn = 0.0
    @Environment(\.covered) private var covered
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 2) { pane(status != .idle); pane(needs) }
            HStack(spacing: 2) { pane(needs); pane(needs) }
        }
        .rotationEffect(.degrees(turn))
        .frame(width: 16, height: 16)
        .task(id: status == .working && !covered && !still) {
            guard status == .working, !covered, !still else { return }
            while !Task.isCancelled {
                withAnimation(Theme.ease) { turn += 90 }
                try? await Task.sleep(for: .seconds(2.2))
            }
        }
        .accessibilityHidden(true)
    }
    private var needs: Bool { status == .needsYou || status == .waitingAtMac }
    private func pane(_ solid: Bool) -> some View { RoundedRectangle(cornerRadius: 2, style: .continuous).fill(solid ? Theme.ink : Theme.line).frame(width: 7, height: 7) }
}
