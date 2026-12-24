import Foundation
#if !targetEnvironment(macCatalyst)
import ActivityKit
import WidgetKit

/// Puts the agents on the Lock Screen and in the Dynamic Island. iOS allows a new one only while the app is in front,
/// and nobody can change it while the app is paused. The crabs run on by themselves then, until the news is too old.
@MainActor
final class LiveView {
    private var card: Activity<LiveAttributes>?
    private var note: LiveNote?
    /// Without news for this long it says "Open to check".
    private static let fresh = 10 * 60.0
    private func content(_ note: LiveNote) -> ActivityContent<LiveNote> { .init(state: note, staleDate: note.waits || note.works ? Date(timeIntervalSinceNow: Self.fresh) : nil, relevanceScore: 100) }

    var isShown: Bool { card != nil }

    /// Tells the widgets, but only when there's something new to see: iOS counts how often they change.
    static func board(_ board: Board) {
        let last = Board.read()
        // The same news again only keeps "Open to check" away, which is worth it when that's close.
        if board.looksLike(last), !board.active || board.at - last.at < Board.fresh * 0.7 { return }
        board.write(); WidgetCenter.shared.reloadTimelines(ofKind: "board")
    }

    func show(_ note: LiveNote) {
        guard card == nil, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        do { card = try Activity.request(attributes: LiveAttributes(), content: content(note)); self.note = note } catch { NSLog("Live: not shown (%@)", "\(error)") }
    }
    func update(_ note: LiveNote) async {
        guard note != self.note else { return }
        self.note = note
        await renew()
    }
    private func renew() async { if let card, let note { await card.update(content(note)) } }

    /// The app is about to be paused. What's over stays on the Lock Screen for a while, and work in progress stays until the news is too old.
    func leave(over: Bool) async {
        guard let card, let note else { return }
        if over { await card.end(.init(state: note, staleDate: nil), dismissalPolicy: .default) } else { await renew() }
    }
    /// The person is back. Also takes away those of an earlier run that iOS stopped.
    func end() async {
        card = nil; note = nil
        for one in Activity<LiveAttributes>.activities { await one.end(nil, dismissalPolicy: .immediate) }
    }
}
#else
@MainActor final class LiveView {
    let isShown = false
    static func board(_ board: Board) {}
    func show(_ note: LiveNote) {}
    func update(_ note: LiveNote) async {}
    func leave(over: Bool) async {}
    func end() async {}
}
#endif
