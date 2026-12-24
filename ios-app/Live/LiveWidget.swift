import ActivityKit
import SwiftUI
import WidgetKit

/// Draws the Live Activity and the widgets. It runs apart from the app and only knows what's in a `LiveNote` or on the `Board`.
@main
struct Widgets: WidgetBundle {
    var body: some Widget { LiveWidget(); BoardWidget() }
}

struct LiveWidget: Widget {
    /// How much of the strip fits on each side of the camera.
    private static let end = 38, dot: CGFloat = 4 / 3

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LiveAttributes.self) { context in
            LiveCard(note: context.state, stale: context.isStale)
                .activityBackgroundTint(Night.sky).activitySystemActionForegroundColor(Night.ink).widgetURL(context.state.link)
        } dynamicIsland: { context in
            let note = context.state, stale = context.isStale, scene = Film.scene(note.scene, stale: stale), runs = note.works && !stale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) { LiveList(note: note, stale: stale) }
            } compactLeading: {
                // The camera covers the middle of the strip, so they run in on one side and out on the other.
                Film(scene: scene, wide: Self.end, dot: Self.dot).foregroundStyle(Night.ink)
            } compactTrailing: {
                if runs { Film(scene: scene, from: Film.wide - Self.end, wide: Self.end, dot: Self.dot).foregroundStyle(Night.ink) }
                else if let chip = note.chip, !stale { Text(chip).font(.caption.weight(.semibold)).foregroundStyle(Night.ink).lineLimit(1) }
            } minimal: {
                Film(scene: runs ? .trot : scene, wide: 30, dot: 5 / 6).foregroundStyle(Night.ink)
            }
            .widgetURL(note.link).keylineTint(note.waits ? Night.ink : nil)
        }
    }
}

struct BoardWidget: Widget {
    struct Entry: TimelineEntry { let date: Date, board: Board, stale: Bool }
    struct Provider: TimelineProvider {
        func placeholder(in context: Context) -> Entry { Entry(date: .now, board: Board(), stale: false) }
        func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
            // The gallery shows what it's for, not an empty board.
            let sample = Board(hidden: "2 agents working", since: Date().timeIntervalSince1970 - 312, scene: "chase", active: true)
            let board = context.isPreview ? sample : Board.read()
            completion(Entry(date: .now, board: board, stale: board.ends < .now))
        }
        func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
            let board = Board.read(), now = Date()
            // The app says when something changes. Nothing is asked for here.
            var entries = [Entry(date: now, board: board, stale: board.ends <= now)]
            if board.active, board.ends > now { entries.append(Entry(date: board.ends, board: board, stale: true)) }
            completion(Timeline(entries: entries, policy: .never))
        }
    }

    private struct Face: View {
        @Environment(\.widgetFamily) private var family
        let entry: Entry
        var body: some View { BoardCard(board: entry.board, stale: entry.stale, size: family == .systemSmall ? .small : family == .systemMedium ? .medium : .line).widgetAccentable() }
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "board", provider: Provider()) { entry in
            Face(entry: entry).containerBackground(Night.sky, for: .widget).widgetURL(URL(string: "promptaway://open"))
        }
        .configurationDisplayName("Claude at work").description("Pinch the crab runs while Claude works, and waves when it needs you.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}
