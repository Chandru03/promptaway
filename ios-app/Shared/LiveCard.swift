import SwiftUI

/// How the agents look on the Lock Screen, in the Dynamic Island and in the widgets. Always white on black, whatever the phone's theme.
enum Night { static let sky = Color.black, ink = Color.white, soft = Color(white: 0.64) }

extension Film {
    /// Without news nobody knows what the agents do, so the crab sleeps.
    static func scene(_ name: String, stale: Bool) -> Scene { stale ? .rest : Scene(rawValue: name) ?? .rest }
}

/// The time counts by itself. Without news from the app for a while, it says so instead of counting on.
struct LiveTime: View {
    let since: Double?, stale: Bool
    var body: some View {
        if stale { Text("Open to check") }
        else if let since { Text(Date(timeIntervalSince1970: since), style: .timer).monospacedDigit().multilineTextAlignment(.trailing).frame(maxWidth: 64, alignment: .trailing) }
    }
}

/// The Lock Screen. It counts and names nobody, because anyone can read it.
struct LiveCard: View {
    let note: LiveNote, stale: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(note.hidden).font(.headline).foregroundStyle(Night.ink).lineLimit(2)
                Spacer(minLength: 12)
                LiveTime(since: note.since, stale: stale).font(.subheadline).foregroundStyle(Night.soft)
            }
            Film(scene: Film.scene(note.scene, stale: stale), dot: 5 / 3).foregroundStyle(Night.ink).frame(maxWidth: .infinity)
        }.padding(.horizontal, 18).padding(.vertical, 16)
    }
}

/// What a long press on the Dynamic Island opens: the crab on the left, and on the right what it's working on. A question mark says where an answer is needed.
struct LiveList: View {
    let note: LiveNote, stale: Bool
    var body: some View {
        // One crab stands for everyone here, because the list shows them all.
        let scene = note.works && !stale ? .trot : Film.scene(note.scene, stale: stale)
        HStack(spacing: 14) {
            Film(scene: scene, wide: 32, dot: 2).foregroundStyle(Night.ink)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(note.rows, id: \.id) { row in if let link = row.link { Link(destination: link) { line(row) } } else { line(row) } }
                if stale { Text("Open to check").font(.caption).foregroundStyle(Night.soft) }
                else if note.more > 0 { Text("and \(note.more) more").font(.caption).foregroundStyle(Night.soft) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.horizontal, 6)
    }

    private func line(_ row: LiveNote.Row) -> some View {
        HStack(spacing: 8) {
            mark(row.state).frame(width: 20, height: 20)
            // iOS gives the opened island 160 points, and the camera takes the top of it. Three sessions fit with one line each.
            let lines = note.rows.count > 2 ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            lines {
                Text(row.title).font(.subheadline.weight(.semibold)).foregroundStyle(Night.ink).layoutPriority(1)
                if !row.project.isEmpty { Text(row.project).font(.caption).foregroundStyle(Night.soft) }
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Group {
                switch row.state {
                case .asks: Text("Answer").foregroundStyle(Night.ink)
                case .works: LiveTime(since: stale ? nil : row.since, stale: false)
                case .done: Text("Done")
                case .failed: Text("Error")
                case .stopped: Text("Stopped")
                }
            }.font(.caption).foregroundStyle(Night.soft).fixedSize(horizontal: row.state != .works, vertical: false)
        }.accessibilityElement(children: .combine)
    }

    /// Solid only where the person is needed, as everywhere in the app.
    @ViewBuilder private func mark(_ state: LiveNote.Row.State) -> some View {
        switch state {
        case .asks: Text("?").font(.footnote.weight(.bold)).foregroundStyle(Night.sky).frame(width: 20, height: 20).background(Night.ink, in: Circle()).accessibilityLabel("Needs your answer")
        case .works: Circle().strokeBorder(Night.soft, lineWidth: 1.5).frame(width: 12, height: 12).accessibilityLabel("Working")
        case .done: Image(systemName: "checkmark").font(.caption.weight(.semibold)).foregroundStyle(Night.soft).accessibilityHidden(true)
        case .failed: Image(systemName: "exclamationmark.triangle").font(.caption).foregroundStyle(Night.ink).accessibilityHidden(true)
        case .stopped: Image(systemName: "pause.fill").font(.caption2).foregroundStyle(Night.soft).accessibilityHidden(true)
        }
    }
}

/// The widgets on the Home Screen, and the wide one on the Lock Screen.
struct BoardCard: View {
    enum Size { case small, medium, line }
    let board: Board, stale: Bool, size: Size
    var body: some View {
        let lost = stale && board.active, scene = Film.scene(board.scene, stale: lost)
        VStack(alignment: .leading, spacing: size == .line ? 4 : 2) {
            Text(lost ? "Open to check" : board.hidden).font(size == .line ? .caption.weight(.semibold) : .headline).foregroundStyle(Night.ink).lineLimit(size == .small ? 2 : 1).minimumScaleFactor(0.8)
            if !lost, let since = board.since, size != .line { Text(Date(timeIntervalSince1970: since), style: .timer).font(.subheadline).monospacedDigit().foregroundStyle(Night.soft) }
            if size != .line { Spacer(minLength: 0) }
            switch size {
            case .small:
                // Two floors: they run out on the right at the top and come in on the left at the bottom.
                let half = Film.wide / 2, dot: CGFloat = 1.5
                if board.active, !lost { Film(scene: scene, wide: half, dot: dot) }
                Film(scene: scene, from: board.active && !lost ? half : 0, wide: half, dot: dot)
            case .medium: Film(scene: scene, dot: 5 / 3).frame(maxWidth: .infinity)
            case .line: Film(scene: scene, dot: 5 / 6)
            }
        }.foregroundStyle(Night.ink).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
