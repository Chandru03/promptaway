import SwiftUI

/// The same colours as the Mac app, web/app.css and the Android app: an office window left lit at dusk.
enum Theme {
    static let surface = dynamic(0xF6F7FC, 0x131830), low = dynamic(0xECEFF9, 0x1D2444), high = dynamic(0xDDE2F3, 0x2A3360)
    static let ink = dynamic(0x1A2140, 0xE8EBFA), soft = dynamic(0x565E80, 0xAAB2D6), line = dynamic(0xC6CCE3, 0x38426F)
    static let dusk = dynamic(0x3B4E8C, 0xB6C4FF), onDusk = dynamic(0xFFFFFF, 0x1B2C66), duskTint = dynamic(0xD9E0FF, 0x33437F), onTint = dynamic(0x16255C, 0xDDE3FF)
    static let panel = dynamic(0x3B4E8C, 0x33437F)
    static let lamp = dynamic(0xFFC247, 0xFFC247), onLampFill = dynamic(0x3D2A00, 0x3D2A00), lampTint = dynamic(0xFFE7B3, 0x4A3810), onLamp = dynamic(0x3D2A00, 0xFFE2A3)
    static let bad = dynamic(0xA8261C, 0xFFB4A9), badTint = dynamic(0xFFDAD5, 0x5B1A14)
    static let bouncy = Animation.spring(response: 0.31, dampingFraction: 0.62)

    private static func dynamic(_ light: Int, _ dark: Int) -> Color {
        func color(_ hex: Int) -> UIColor { UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
        return Color(uiColor: UIColor { color($0.userInterfaceStyle == .dark ? dark : light) })
    }
}

// MARK: Type

/// Google Sans, from the same file as the phone page. Scripts it leaves out use the phone's own font.
enum Face {
    case large, title, heading, group, body, medium, small, label, mono
    /// Size, line height and weight, as on Android.
    var shape: (size: CGFloat, line: CGFloat, weight: Int) {
        switch self {
        case .large: (32, 38, 700)
        case .title: (24, 30, 700)
        case .heading: (17, 24, 600)
        case .group: (15, 20, 600)
        case .body: (16, 24, 400)
        case .medium: (14, 20, 400)
        case .small: (12, 16, 400)
        case .label: (14, 20, 500)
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
    case main, lamp, quiet, plain
    var colors: (back: Color, front: Color) {
        switch self {
        case .main: (Theme.dusk, Theme.onDusk)
        case .lamp: (Theme.lamp, Theme.onLampFill)
        case .quiet: (Theme.high, Theme.ink)
        case .plain: (Theme.surface, Theme.ink)
        }
    }
}

/// Corners tighten while pressed, then spring back, as on the Mac and Android.
struct Pressable: ButtonStyle {
    var tone = Tone.quiet, corner: CGFloat = 24
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: configuration.isPressed ? corner / 2 : corner, style: .continuous)
        configuration.label
            .foregroundStyle(tone.colors.front)
            .background(tone.colors.back, in: shape)
            .overlay(tone.colors.front.opacity(configuration.isPressed ? 0.1 : 0), in: shape)
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.4)
            .animation(Theme.bouncy, value: configuration.isPressed)
    }
}

struct Pill: View {
    let text: String
    var tone = Tone.quiet, wide = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(text).face(.label).multilineTextAlignment(.center).padding(.horizontal, 20).padding(.vertical, 6).frame(maxWidth: wide ? .infinity : nil, minHeight: 48)
        }.buttonStyle(Pressable(tone: tone))
    }
}

/// A 48 point round button with one of the app's own line icons.
struct RoundButton: View {
    let icon: Icon, label: String
    var tone = Tone.quiet
    let action: () -> Void
    var body: some View {
        Button(action: action) { icon.frame(width: 22, height: 22).frame(width: 48, height: 48) }
            .buttonStyle(Pressable(tone: tone)).accessibilityLabel(label)
    }
}

/// The Android app's icons, drawn on the same 24 by 24 grid.
struct Icon: View {
    enum Name { case agents, back, below, down, more, panel, plus, send, stop }
    let name: Name
    init(_ name: Name) { self.name = name }

    var body: some View {
        GeometryReader { box in
            path(in: box.frame(in: .local)).stroke(style: StrokeStyle(lineWidth: (name == .more ? 3.2 : 2.2) * box.size.width / 24, lineCap: .round, lineJoin: .round))
        }.accessibilityHidden(true)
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
        case .below: line((12, 4), (12, 13)); line((8, 9.5), (12, 13.5), (16, 9.5)); line((5, 19), (19, 19))
        case .down: line((6, 9), (12, 15), (18, 9))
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

/// The signature element. Each pane is one condition for leaving the Mac: awake, plugged in, restarts itself, reachable.
struct LitWindow: View {
    var ready: Readiness, on: Bool, size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let inside = size * 0.76, gap = inside * 0.1, side = (inside - gap) / 2
        VStack(spacing: gap) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<2, id: \.self) { column in
                        let index = row * 2 + column, lit = on && ready.panes[index]
                        let outer = side * 0.5, inner = side * (lit ? 0.14 : 0.24)
                        UnevenRoundedRectangle(topLeadingRadius: index == 0 ? outer : inner, bottomLeadingRadius: index == 2 ? outer : inner,
                                               bottomTrailingRadius: index == 3 ? outer : inner, topTrailingRadius: index == 1 ? outer : inner, style: .continuous)
                            .fill(lit ? Theme.lamp : Color.white.opacity(0.2))
                            .frame(width: side, height: side)
                            .scaleEffect(lit || still ? 1 : 0.94)
                            .animation(still ? nil : Theme.bouncy, value: lit)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: size * 0.32, style: .continuous))
        .accessibilityHidden(true)
    }
}

extension EnvironmentValues {
    /// True behind another screen, where nothing should move.
    @Entry var covered = false
}

/// Turns a quarter, then rests. A constantly spinning mark would redraw up to 120 times a second
/// for as long as Claude works, which is the most battery this app could waste.
struct StatusMark: View {
    let status: Status
    @State private var turn = 0.0
    @Environment(\.covered) private var covered
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Group {
            switch status {
            case .working: RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.dusk).rotationEffect(.degrees(turn))
            case .idle: RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.line)
            default: Circle().fill(Theme.lamp)
            }
        }
        .frame(width: 14, height: 14)
        .task(id: status == .working && !covered && !still) {
            guard status == .working, !covered, !still else { return }
            while !Task.isCancelled {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { turn += 90 }
                try? await Task.sleep(for: .seconds(2.2))
            }
        }
        .accessibilityHidden(true)
    }
}
