import AppKit
import SwiftUI

/// Material 3 colour roles, built from one idea: an office window left lit at dusk.
/// The same values live in web/app.css.
enum Theme {
    static let surface = dynamic(0xF6F7FC, 0x131830)
    static let low = dynamic(0xECEFF9, 0x1D2444)
    static let high = dynamic(0xDDE2F3, 0x2A3360)
    static let ink = dynamic(0x1A2140, 0xE8EBFA)
    static let soft = dynamic(0x565E80, 0xAAB2D6)
    static let line = dynamic(0xC6CCE3, 0x38426F)
    static let dusk = dynamic(0x3B4E8C, 0xB6C4FF)
    static let onDusk = dynamic(0xFFFFFF, 0x1B2C66)
    static let panel = dynamic(0x2C3B70, 0x1D2850)
    static let lamp = Color(hex: 0xFFC247)
    static let lampTint = dynamic(0xFFE7B3, 0x4A3810)
    static let onLamp = dynamic(0x3D2A00, 0xFFE2A3)
    static let bad = dynamic(0xA8261C, 0xFFB4A9)
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.62)

    private static func dynamic(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light) })
    }
}

extension NSColor {
    convenience init(hex: Int) {
        self.init(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}
extension Color { init(hex: Int) { self.init(nsColor: NSColor(hex: hex)) } }

extension Font {
    static let display = Font.system(size: 30, weight: .bold).width(.expanded)
    static let heading = Font.system(size: 15, weight: .semibold).width(.expanded)
    static let label = Font.system(size: 13, weight: .semibold)
    static let text = Font.system(size: 13)
    static let small = Font.system(size: 12)
}

/// Material 3 Expressive buttons: corners tighten while pressed, then spring back.
struct PillStyle: ButtonStyle {
    enum Kind { case main, lamp, quiet }
    var kind: Kind = .quiet
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration: Configuration) -> some View {
        let colors: (Color, Color) = switch kind {
        case .main: (Theme.dusk, Theme.onDusk)
        case .lamp: (Theme.lamp, Color(hex: 0x3D2A00))
        case .quiet: (Theme.high, Theme.ink)
        }
        configuration.label
            .font(.label).foregroundStyle(colors.1)
            .padding(.horizontal, 16).frame(minHeight: 34)
            .background(colors.0, in: RoundedRectangle(cornerRadius: configuration.isPressed ? 9 : 17, style: .continuous))
            .scaleEffect(configuration.isPressed && !still ? 0.97 : 1)
            .opacity(enabled ? 1 : 0.45)
            .animation(still ? nil : Theme.spring, value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

/// The signature element. Each pane is one condition for leaving the Mac; it lights when met.
struct LitWindow: View {
    var lit: [Bool]
    var size: CGFloat
    var symbols: [String] = []
    var frame: Color = .clear
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let gap = size * 0.06, pane = (size - gap) / 2
        VStack(spacing: gap) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<2, id: \.self) { column in
                        let index = row * 2 + column, on = lit[index]
                        let outer = size * 0.2, inner = on ? size * 0.05 : size * 0.12
                        UnevenRoundedRectangle(topLeadingRadius: index == 0 ? outer : inner, bottomLeadingRadius: index == 2 ? outer : inner,
                                               bottomTrailingRadius: index == 3 ? outer : inner, topTrailingRadius: index == 1 ? outer : inner, style: .continuous)
                            .fill(on ? Theme.lamp : Color.white.opacity(0.14))
                            .overlay {
                                if symbols.indices.contains(index) {
                                    Image(systemName: symbols[index]).font(.system(size: size * 0.13, weight: .semibold))
                                        .foregroundStyle(on ? Color(hex: 0x3D2A00) : .white.opacity(0.65))
                                }
                            }
                            .frame(width: pane, height: pane)
                            .scaleEffect(on || still ? 1 : 0.94)
                            .animation(still ? nil : Theme.spring.delay(Double(index) * 0.06), value: on)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Turns while Claude works. Core Animation runs it, so the app itself uses no CPU per frame.
struct WorkingMark: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Spinner() }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Spinner: NSView {
        private let shape = CALayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.addSublayer(shape)
        }
        required init?(coder: NSCoder) { nil }
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            shape.bounds = CGRect(x: 0, y: 0, width: 11, height: 11)
            shape.position = CGPoint(x: bounds.midX, y: bounds.midY)
            CATransaction.commit()
        }
        override func updateLayer() { effectiveAppearance.performAsCurrentDrawingAppearance { shape.backgroundColor = NSColor(Theme.dusk).cgColor } }
        override var wantsUpdateLayer: Bool { true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            shape.removeAllAnimations()
            shape.cornerRadius = 4
            guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.toValue = -Double.pi * 2
            let round = CAKeyframeAnimation(keyPath: "cornerRadius")
            round.values = [3, 5.5, 3]
            let group = CAAnimationGroup()
            group.animations = [turn, round]
            for part in [turn, round] as [CAAnimation] { part.duration = 2.4; part.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut) }
            group.duration = 2.4
            group.repeatCount = .infinity
            shape.add(group, forKey: "work")
        }
    }
}
