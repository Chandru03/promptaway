import SwiftUI

/// Pinch, our crab, in motion where iOS lets nothing move by itself: in the Dynamic Island, on the Lock Screen and in widgets.
/// The one thing that runs there is a time. So each picture is a letter of a font (scripts/make-crabs.py), and a time shown in that font is a film.
/// A time changes once a second. For eight pictures a second, sixteen of them run an eighth of a second apart, and a shutter shows each only for its moment.
/// The system does all of it, so the app does nothing and may even be paused.
struct Film: View {
    enum Scene: String, CaseIterable { case run, chase, relay, pile, need, done, error, rest, trot }
    let scene: Scene
    /// Which part of the strip to show, in dots. The small island shows its two ends.
    var from = 0, wide = Film.wide
    /// The size of one dot.
    let dot: CGFloat
    static let wide = 170, high = 22
    /// Dots that each letter leaves free before its picture.
    private static let space = 2
    private static let rate = 8
    /// Each picture stays a moment longer than its turn. Two at once can't be seen, but a gap between them can.
    private static let longer = 0.04

    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        ZStack(alignment: .topLeading) {
            // A dimmed screen changes only once a minute, which would leave nothing to see.
            if dimmed || calm { letter(Text(verbatim: ":02"), "Pinch-\(scene.rawValue)-0") } else {
                ForEach(0..<2 * Self.rate, id: \.self) { part in
                    let start = Double(part) / Double(Self.rate)
                    // On for the second that begins at its moment, and the shutter for the one that ends an eighth later. Both together last an eighth.
                    letter(Text(Self.zero + start, style: .timer), "Pinch-\(scene.rawValue)-\(part)")
                        .mask(alignment: .topLeading) { letter(Text(Self.zero + start + 1 / Double(Self.rate) + Self.longer - 1, style: .timer), "Pinch-shutter") }
                }
            }
        }
        .environment(\.locale, Locale(identifier: "en_US_POSIX")).environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    /// The same for everything that's drawn within the hour, so an update doesn't start the film again.
    private static var zero: Date { Date(timeIntervalSinceReferenceDate: ((Date().timeIntervalSinceReferenceDate - 10) / 3600).rounded(.down) * 3600) }

    private func letter(_ text: Text, _ font: String) -> some View {
        text.font(.custom(font, fixedSize: 25 * dot)).lineLimit(1).multilineTextAlignment(.trailing)       // 25 dots make the font's own square
            // Room for the minutes, which are a picture too. Only the last one, the seconds, is seen.
            .frame(width: CGFloat(2 * (Self.wide + Self.space)) * dot, height: CGFloat(Self.high) * dot, alignment: .trailing)
            .offset(x: -CGFloat(Self.wide + 2 * Self.space + from) * dot)
            .frame(width: CGFloat(wide) * dot, height: CGFloat(Self.high) * dot, alignment: .topLeading).clipped()
    }
}
