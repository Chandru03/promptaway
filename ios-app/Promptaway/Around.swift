import SwiftUI

/// While the app is open, the crabs run around the outside of the Dynamic Island. iOS lets an app draw there only on its own screen.
/// Everything is worked out once and handed to Core Animation, so the app does nothing while they run.
struct Around: View {
    let sessions: [Session]
    /// Only for pictures of it: how much room there is at the top.
    var room: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase

    /// How many run, and whether one stands and waves because somebody has to answer.
    static func plan(_ sessions: [Session]) -> (runners: Int, waves: Bool) {
        let mine = sessions.filter { $0.mode == .direct }
        return (min(4, mine.filter { $0.isRunning && $0.status != .needsYou }.count), mine.contains { $0.status == .needsYou })
    }

    var body: some View {
        GeometryReader { box in
            let plan = Self.plan(sessions), top = room ?? box.safeAreaInsets.top
            // Phones with an island have at least this much room at the top, and hold it upright.
            if !calm, phase == .active || room != nil, top >= 51, box.size.height > box.size.width, plan.waves || plan.runners > 0 {
                Track(plan: Track.Plan(asks: plan.waves, runners: plan.waves ? 0 : plan.runners, middle: CGPoint(x: box.size.width / 2, y: top - 29), dark: scheme == .dark)).ignoresSafeArea()
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct Track: UIViewRepresentable {
    struct Plan: Equatable { var asks: Bool, runners: Int, middle: CGPoint, dark: Bool }
    let plan: Plan
    final class Stage: UIView { var shown: Plan? }
    func makeUIView(context: Context) -> Stage { let view = Stage(); view.isUserInteractionEnabled = false; return view }
    func updateUIView(_ view: Stage, context: Context) {
        guard view.shown != plan else { return }
        view.shown = plan
        view.layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        guard let strip = UIImage(named: "pinch-poses.png")?.withTintColor(plan.dark ? .white : .black, renderingMode: .alwaysOriginal),
              let ink = UIGraphicsImageRenderer(size: strip.size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image(actions: { _ in strip.draw(at: .zero) }).cgImage else { return }
        let wide = 34.0, high = 22.0, dot = 2.0 / 3, count = Double(ink.width) / wide
        let (seconds, crabs) = Lap.crabs(plan.runners)
        for crab in crabs {
            let layer = CALayer()
            layer.contents = ink; layer.magnificationFilter = .nearest; layer.minificationFilter = .nearest
            layer.bounds = CGRect(x: 0, y: 0, width: wide * dot, height: high * dot)
            layer.anchorPoint = CGPoint(x: 16 / wide, y: 1)             // between its feet, which stay on the island
            let times = (0...Int(seconds * Lap.rate * 3)).map { Double($0) / (Lap.rate * 3) }, spots = times.map { at in
                // Whoever asks stands upright below the island, so that its question mark can be read.
                plan.asks ? (x: 0, y: Lap.size.height / 2 + high * dot + 1, turn: 0) : Lap.at(Lap.way(crab, at))
            }
            func moves(_ key: String, _ values: [Any]) -> CAKeyframeAnimation { let a = CAKeyframeAnimation(keyPath: key); a.values = values; a.calculationMode = .linear; return a }
            let steps = (0..<Int(seconds * Lap.rate)).map { Lap.picture(Lap.pose(crab, Double($0) / Lap.rate), $0) }
            let film = CAKeyframeAnimation(keyPath: "contentsRect")
            film.values = steps.map { CGRect(x: Double($0) / count, y: 0, width: 1 / count, height: 1) }; film.calculationMode = .discrete
            film.keyTimes = (0...steps.count).map { NSNumber(value: Double($0) / Double(steps.count)) }
            let all = CAAnimationGroup()
            all.animations = [moves("position", spots.map { CGPoint(x: plan.middle.x + $0.x, y: plan.middle.y + $0.y) }), moves("transform.rotation.z", spots.map(\.turn)), film]
            all.duration = seconds; all.repeatCount = .infinity
            all.animations?.forEach { $0.duration = seconds }
            // Where it stands if nothing moves.
            layer.position = CGPoint(x: plan.middle.x + spots[0].x, y: plan.middle.y + spots[0].y); layer.contentsRect = CGRect(x: 0, y: 0, width: 1 / count, height: 1)
            view.layer.addSublayer(layer); layer.add(all, forKey: "lap")
        }
    }
}
