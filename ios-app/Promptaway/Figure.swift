import SwiftUI

/// The Mac as a line drawing, with the phone beside it. It shows what's true: the lid is as open as the real one, the screen is
/// solid when the Mac can be reached, and a dashed line joins the two when they're connected.
/// Drawn from the side and above, in one weight of line, after the rules of Hairline by Lucas Marques. The code is our own.
struct MacFigure: View, Animatable {
    /// Degrees. 0 is closed.
    var lid: Double
    /// 0 is dark, 1 is lit.
    var lit: Double
    var linked = false, phone = true
    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(lid, lit) }
        set { lid = newValue.first; lit = newValue.second }
    }
    static let open = 108.0

    var body: some View {
        Canvas { context, size in Plan(size: size, phone: phone).draw(in: context, lid: lid, lit: lit, linked: linked, phone: phone) }
            .aspectRatio(phone ? 1 : 1.04, contentMode: .fit).accessibilityHidden(true)
    }
}

/// The lid follows a finger, up to open and down to close, and goes back when it's let go.
struct PlayfulMac: View {
    var lit: Bool, linked = false
    @State private var lid = MacFigure.open
    var body: some View {
        MacFigure(lid: lid, lit: lit ? 1 : 0, linked: linked)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 6)
                .onChanged { drag in withAnimation(.interactiveSpring) { lid = min(128, max(0, MacFigure.open - drag.translation.height * 0.7)) } }
                .onEnded { _ in withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) { lid = MacFigure.open } })
            .animation(Theme.ease, value: lit)
    }
}

/// Points in the room, put on paper. x runs down to the right, y down to the left, z up.
private struct Plan {
    private static let wide = 118.0, deep = 80.0, base = 5.0, thick = 3.0
    private let scale: Double, origin: CGPoint
    private typealias Edge = (at: SIMD2<Double>, out: SIMD2<Double>)

    init(size: CGSize, phone: Bool) {
        // The room the drawing takes with the lid open, so opening it never moves the rest.
        let left = -59.0, right = phone ? 118.0 : 104, top = -83.0, bottom = phone ? 95.0 : 73
        scale = min(size.width / (right - left), size.height / (bottom - top))
        origin = CGPoint(x: size.width / 2 - (left + right) / 2 * scale, y: size.height / 2 - (top + bottom) / 2 * scale)
    }

    private func at(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
        CGPoint(x: origin.x + (x - y) * 0.7071 * scale, y: origin.y + ((x + y) * 0.35355 - z * 0.8660) * scale)
    }

    /// A rounded rectangle, with the direction each point faces.
    private func ring(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ r: Double) -> [Edge] {
        [(x1 - r, y1 - r, 0.0), (x0 + r, y1 - r, 90), (x0 + r, y0 + r, 180), (x1 - r, y0 + r, 270)].flatMap { x, y, from in
            (0...6).map { step in
                let turn = (from + Double(step) * 15) * .pi / 180, out = SIMD2(cos(turn), sin(turn))
                return (SIMD2(x, y) + out * r, out)
            }
        }
    }
    private func closed(_ points: [CGPoint]) -> Path { var path = Path(); path.addLines(points); path.closeSubpath(); return path }
    /// The outline around all points.
    private func outline(_ points: [CGPoint]) -> Path {
        let sorted = points.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        func half(_ points: [CGPoint]) -> [CGPoint] {
            var out: [CGPoint] = []
            for p in points {
                while out.count > 1, (out[out.count - 1].x - out[out.count - 2].x) * (p.y - out[out.count - 2].y) - (out[out.count - 1].y - out[out.count - 2].y) * (p.x - out[out.count - 2].x) <= 0 { out.removeLast() }
                out.append(p)
            }
            return Array(out.dropLast())
        }
        return closed(half(sorted) + half(sorted.reversed()))
    }
    /// The part of an edge that faces us, as one line.
    private func near(_ ring: [Edge], _ place: (SIMD2<Double>) -> CGPoint) -> Path {
        let start = ring.firstIndex { $0.out.x + $0.out.y <= 0 } ?? 0
        var path = Path()
        path.addLines((ring[start...] + ring[..<start]).filter { $0.out.x + $0.out.y > 0.01 }.map { place($0.at) })
        return path
    }

    func draw(in context: GraphicsContext, lid: Double, lit: Double, linked: Bool, phone: Bool) {
        let w = Self.wide, d = Self.deep, h = Self.base
        func ink(_ path: Path) { context.fill(path, with: .color(Theme.surface)); context.stroke(path, with: .color(Theme.ink), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round)) }
        func thin(_ path: Path) { context.stroke(path, with: .color(Theme.soft.opacity(0.7)), style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round)) }
        func slab(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ r: Double, _ height: Double) {
            let edge = ring(x0, y0, x1, y1, r)
            ink(outline(edge.map { at($0.at.x, $0.at.y, 0) } + edge.map { at($0.at.x, $0.at.y, height) }))
            thin(near(ring(x0 + 1.4, y0 + 1.4, x1 - 1.4, y1 - 1.4, r - 1)) { at($0.x, $0.y, height) })
        }

        // What joins them lies on the table, so it comes first.
        if phone, linked {
            var path = Path(); path.move(to: at(w + 2, 48, 0)); path.addLine(to: at(w + 28, 48, 0))
            context.stroke(path, with: .color(Theme.ink), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [1, 5]))
        }

        slab(0, 0, w, d, 7, h)
        // Its keys and trackpad, until the lid covers them.
        if lid > 4 {
            let gap = 2.0, key = (w - 16 - gap * 11) / 12
            for row in 0..<4 {
                var x = 8.0
                for column in 0..<12 {
                    // The space bar takes the place of five.
                    if row == 3, (4..<8).contains(column) { continue }
                    let width = row == 3 && column == 3 ? key * 5 + gap * 4 : key
                    thin(closed(ring(x, 9 + Double(row) * 9, x + width, 16 + Double(row) * 9, 1.4).map { at($0.at.x, $0.at.y, h) }))
                    x += width + gap
                }
            }
            thin(closed(ring(38, 50, 80, 74, 3).map { at($0.at.x, $0.at.y, h) }))
        }

        // The lid turns around the far edge of the Mac.
        let angle = lid * .pi / 180
        func onLid(_ p: SIMD2<Double>, _ lift: Double) -> CGPoint { at(p.x, p.y * cos(angle) - lift * sin(angle), h + p.y * sin(angle) + lift * cos(angle)) }
        let edge = ring(0, 1, w, d, 7)
        ink(outline(edge.map { onLid($0.at, 0) } + edge.map { onLid($0.at, Self.thick) }))
        // Its screen side can be seen from about 40 degrees on.
        if tan(min(angle, 1.5)) > 0.82 || angle >= 1.5 {
            let glass = closed(ring(5, 6, w - 5, d - 5, 3.5).map { onLid($0.at, 0) })
            context.fill(glass, with: .color(Theme.ink.opacity(lit)))
            if lit < 1 { thin(glass) }
            for column in 0..<2 { for row in 0..<2 {
                let x = w / 2 - 17 + Double(column) * 18, y = d / 2 - 16 + Double(row) * 18
                let pane = closed(ring(x, y, x + 16, y + 16, 3.6).map { onLid($0.at, 0) })
                context.fill(pane, with: .color(Theme.surface.opacity(lit)))
                if lit < 1 { thin(pane) }
            } }
        } else { thin(near(ring(1.4, 2.4, w - 1.4, d - 1.4, 6)) { onLid($0, Self.thick) }) }

        if phone {
            let x = w + 30, y = 18.0
            slab(x, y, x + 32, y + 62, 6, 3)
            func row(_ from: Double, _ to: Double, _ length: Double) -> Path { closed(ring(x + 5, y + from, x + 5 + length, y + to, min(2, (to - from) / 2 - 0.1)).map { at($0.at.x, $0.at.y, 3) }) }
            // The one that needs you, then the rest.
            context.fill(row(10, 23, 22), with: .color(Theme.ink))
            for line in 0..<3 { thin(row(29 + Double(line) * 8, 33 + Double(line) * 8, [22, 18, 20][line])) }
        }
    }
}
