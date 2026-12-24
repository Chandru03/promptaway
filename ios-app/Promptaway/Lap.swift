import Foundation

/// Where each crab is and what it does over one round, as plain numbers.
enum Lap {
    /// The outline of the island, clockwise from where its flat top begins.
    static let size = CGSize(width: 126, height: 37.3)
    static var flat: Double { size.width - size.height }
    static var bend: Double { .pi * size.height / 2 }
    static var round: Double { 2 * (flat + bend) }
    /// The middle of the underside, where there's room to fall over.
    static var under: Double { flat + bend + flat / 2 }

    /// The place on the outline and how far a crab standing there is turned.
    static func at(_ way: Double) -> (x: Double, y: Double, turn: Double) {
        let laps = (way / round).rounded(.down), s = way - laps * round, r = size.height / 2, full = laps * 2 * .pi
        if s < flat { return (s - flat / 2, -r, full) }
        if s < flat + bend { let a = (s - flat) / r; return (flat / 2 + r * sin(a), -r * cos(a), full + a) }
        if s < 2 * flat + bend { return (flat / 2 - (s - flat - bend), r, full + .pi) }
        let a = .pi + (s - 2 * flat - bend) / r
        return (-flat / 2 + r * sin(a), -r * cos(a), full + a)
    }

    enum Pose { case work, run, dizzy, cry, wave, stand }
    /// Pictures in pinch-poses.png.
    static func picture(_ pose: Pose, _ step: Int) -> Int {
        switch pose { case .work: step % 4; case .run: 4 + step % 4; case .dizzy: step % 6 < 2 ? 8 : 9; case .cry: 10 + step / 2 % 4; case .wave: 14 + step / 2 % 2; case .stand: 3 }
    }
    struct Crab { var ways: [(at: Double, way: Double)], poses: [(at: Double, pose: Pose)] }
    static let rate = 10.0

    /// Everyone ends where someone started, so it goes round for ever.
    static func crabs(_ runners: Int) -> (seconds: Double, crabs: [Crab]) {
        switch runners {
        case 0: return (2.4, [Crab(ways: [(0, under), (2.4, under)], poses: [(0, .wave)])])
        case 1: return (9, [Crab(ways: [(0, 0), (2.4, flat), (4, under), (6, under + 46), (9, 2 * round)], poses: [(0, .work)])])
        case 2:
            // One runs behind the other, they crash, one cries, the other dashes on, and then both run again.
            return (10, [Crab(ways: [(0, 0), (4, under), (4.4, under + 9), (7.4, under + 9), (10, round)], poses: [(0, .work), (4, .dizzy), (4.7, .cry), (7.2, .stand), (7.4, .work)]),
                         Crab(ways: [(0, -70), (4, under - 18), (4.4, under - 24), (5.4, under - 24), (10, 2 * round - 70)], poses: [(0, .run), (4, .dizzy), (5.4, .run)])])
        default:
            // The first one stops, the others run into it, and off they go again.
            return (10, (0..<min(runners, 4)).map { n in
                let gap = Double(n) * 34, heap = under - Double(n) * 13, hit = 3 + Double(n) * 0.4, go = 6.4 + Double(n) * 0.35
                return Crab(ways: [(0, -gap), (hit, heap), (hit + 0.3, heap - (n == 0 ? 0 : 5)), (go, heap - (n == 0 ? 0 : 5)), (10, round - gap)],
                            poses: [(0, n == 0 ? .work : .run), (hit, n == 0 ? .stand : .dizzy), (5, n == 0 ? .cry : .dizzy), (go - 0.3, .stand), (go, n == 0 ? .work : .run)])
            })
        }
    }
    static func way(_ crab: Crab, _ t: Double) -> Double {
        for (a, b) in zip(crab.ways, crab.ways.dropFirst()) where t < b.at { return a.way + (b.way - a.way) * (t - a.at) / (b.at - a.at) }
        return crab.ways.last?.way ?? 0
    }
    static func pose(_ crab: Crab, _ t: Double) -> Pose { crab.poses.last { $0.at <= t }?.pose ?? .run }
}
