import SwiftUI

/// Material 3 grouped rows: round at the ends of the group, tight between rows.
private func grouped(_ first: Bool, _ last: Bool) -> UnevenRoundedRectangle {
    let top: CGFloat = first ? 22 : 6, bottom: CGFloat = last ? 22 : 6
    return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous)
}

private func ago(_ seconds: Double) -> String {
    let gap = Int(Date().timeIntervalSince1970 - seconds)
    return gap < 60 ? "now" : gap < 3600 ? "\(gap / 60) min" : gap < 86_400 ? "\(gap / 3600) h" : "\(gap / 86_400) d"
}

struct Home: View {
    @Environment(AppModel.self) private var model
    let twoPane: Bool
    var onHide: (() -> Void)?
    @State private var starting = false
    @State private var typing = false
    private static let groups: [(name: String, kinds: [Status], closed: Bool)] = [
        ("Needs you", [.needsYou, .waitingAtMac], false), ("Working", [.working], false), ("Ready for a prompt", [.idle], false), ("Closed on your Mac", [.idle], true)]

    var body: some View {
        let sessions = model.mac?.sessions ?? []
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 3) {
                Header(onHide: onHide)
                ForEach(Self.groups, id: \.name) { group in
                    let rows = sessions.filter { group.kinds.contains($0.status) && $0.closed == group.closed }
                    if !rows.isEmpty {
                        Text(group.name).face(.group).foregroundStyle(Theme.soft).padding(.init(top: 18, leading: 4, bottom: 6, trailing: 4)).accessibilityAddTraits(.isHeader)
                        ForEach(rows) { session in
                            SessionRow(session: session, first: session.id == rows.first?.id, last: session.id == rows.last?.id, chosen: twoPane && model.openId == session.id) { model.open(session.id) }
                        }
                    }
                }
                if model.mac != nil, sessions.isEmpty {
                    Text("No Claude Code sessions are open. Start one on your Mac and it will appear here.").face(.body).foregroundStyle(Theme.soft).padding(.horizontal, 4).padding(.vertical, 24)
                }
            }
            .padding(.init(top: 12, leading: 16, bottom: 96, trailing: 16))
            .animation(Theme.bouncy, value: sessions.map { $0.id + $0.status.rawValue + ($0.closed ? "closed" : "") })
        }
        .overlay(alignment: .bottomTrailing) {
            // Not over the list while someone types beside it.
            if !sessions.isEmpty, !typing || starting {
                Button { starting = true } label: {
                    HStack(spacing: 10) { Icon(.plus).frame(width: 22, height: 22); Text("New session").face(.label) }
                        .padding(.leading, 18).padding(.trailing, 22).frame(minHeight: 60)
                }
                .buttonStyle(Pressable(tone: .lamp, corner: 20)).padding(16)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
        .sheet(isPresented: $starting) {
            NewSession(folders: sessions.reduce(into: []) { if !$0.contains($1.path) { $0.append($1.path) } }) { folder, text, picks in
                starting = false
                model.send(session: nil, folder: folder, text, picks: picks)
            }
        }
    }
}

private struct Header: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let onHide: (() -> Void)?
    @State private var leaving = false
    @State private var usage = false

    var body: some View {
        let ready = model.mac?.readiness ?? Readiness()
        HStack(spacing: onHide == nil ? 16 : 12) {
            LitWindow(ready: ready, on: model.online, size: onHide == nil ? 60 : 48)
            VStack(alignment: .leading, spacing: 0) {
                Text(model.mac?.macName ?? "Your Mac").face(onHide == nil ? .title : .heading).lineLimit(2).accessibilityAddTraits(.isHeader)
                Text(state(ready)).face(.medium).foregroundStyle(Theme.soft)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let onHide {
                Button(action: onHide) { Icon(.panel).frame(width: 24, height: 24).frame(width: 44, height: 48).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Hide sessions").padding(.trailing, -12)
            }
            Menu {
                Button("Plan usage") { usage = true }
                Button("Show Mac screen") { model.openScreen() }
                if model.passwordSaved { Button("Forget your Mac’s password") { model.forgetPassword() } }
                // iOS shows its own question only once. After that, only its settings can change it.
                if model.isSilent { Button("Turn on notifications") { openURL(URL(string: UIApplication.openNotificationSettingsURLString)!) } }
                Button("Unpair this phone", role: .destructive) { leaving = true }
            } label: { Icon(.more).frame(width: 24, height: 24).frame(width: 48, height: 48).contentShape(Rectangle()) }
                .foregroundStyle(Theme.ink).accessibilityLabel("More")
        }
        .padding(.init(top: 8, leading: 4, bottom: 4, trailing: 0))
        .sheet(isPresented: $usage) { UsageSheet(session: nil) }
        .alert("Unpair this phone?", isPresented: $leaving) {
            Button("Cancel", role: .cancel) {}
            Button("Unpair", role: .destructive) { model.forget() }
        } message: { Text("Unsent prompts are deleted. To block this phone completely, also remove it under Phones on your Mac.") }
    }

    private func state(_ ready: Readiness) -> String {
        if !model.online { return model.mac == nil ? "Connecting" : "Reconnecting" }
        if !ready.power { return ready.awake ? "Running on battery" : "Running on battery. May go to sleep" }
        return ready.awake ? "Awake and connected" : "May go to sleep"
    }
}

private struct SessionRow: View {
    let session: Session, first: Bool, last: Bool, chosen: Bool, action: () -> Void

    var body: some View {
        let needs = session.status == .needsYou || session.status == .waitingAtMac
        let front = chosen ? Theme.onTint : needs ? Theme.onLamp : Theme.ink, quiet = chosen || needs ? front.opacity(0.8) : Theme.soft
        Button(action: action) {
            HStack(spacing: 14) {
                StatusMark(status: session.status)
                VStack(alignment: .leading, spacing: 0) {
                    Text(session.title).face(.body, weight: 600).foregroundStyle(front).lineLimit(1)
                    Text(session.project + detail).face(.medium).foregroundStyle(quiet).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text(ago(session.updatedAt)).face(.small).foregroundStyle(quiet)
            }
            .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 68)
        }
        .buttonStyle(RowStyle(back: chosen ? Theme.duskTint : needs ? Theme.lampTint : Theme.low, shape: grouped(first, last)))
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        switch session.status {
        case .waitingAtMac: ", waiting for an answer on your Mac"
        case .needsYou: ", waiting for your answer"
        default: session.agents > 0 ? (session.agents == 1 ? ", 1 agent working" : ", \(session.agents) agents working") : session.fromPhone ? ", started from your phone" : ""
        }
    }
}

private struct RowStyle: ButtonStyle {
    let back: Color, shape: UnevenRoundedRectangle
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(back, in: shape).overlay(Theme.ink.opacity(configuration.isPressed ? 0.08 : 0), in: shape).contentShape(shape)
    }
}

/// Fills the right side of a wide screen until a session is chosen: everything waiting for an answer, in one place.
struct Inbox: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let approvals = model.mac?.approvals ?? []
        if approvals.isEmpty {
            VStack(spacing: 6) {
                LitWindow(ready: model.mac?.readiness ?? Readiness(), on: model.online, size: 148).padding(.bottom, 18)
                Text("Nothing needs you").face(.title)
                Text("Choose a session to read it or send a prompt.").face(.body).foregroundStyle(Theme.soft).multilineTextAlignment(.center)
            }.padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(approvals.count == 1 ? "1 session needs you" : "\(approvals.count) requests need you").face(.title).padding(.horizontal, 4)
                    ForEach(approvals) { AskCard(approval: $0, showSession: true) }
                }.padding(.horizontal, 16).padding(.vertical, 20).frame(maxWidth: 640)
            }
        }
    }
}

/// Material's radio button and checkbox.
struct Tick: View {
    let on: Bool
    var square = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: square ? 4 : 10, style: .continuous)
        ZStack {
            shape.strokeBorder(on ? Theme.dusk : Theme.soft, lineWidth: 2)
            if on, square { shape.fill(Theme.dusk); Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(Theme.onDusk) }
            else if on { Circle().fill(Theme.dusk).padding(5) }
        }
        .frame(width: 20, height: 20).animation(Theme.bouncy, value: on).accessibilityHidden(true)
    }
}

private struct NewSession: View {
    @Environment(AppModel.self) private var model
    let folders: [String], start: (String, String, Picks?) -> Void
    @State private var setup: Setup?
    @State private var picks = Picks()
    @State private var folder: String
    @State private var text = ""
    @State private var listHeight: CGFloat = 0

    init(folders: [String], start: @escaping (String, String, Picks?) -> Void) {
        self.folders = folders; self.start = start
        _folder = State(initialValue: folders.first ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New session").face(.title).accessibilityAddTraits(.isHeader)
            // Skills take the place of the projects while one is being chosen, so the keyboard leaves room for them.
            let skills = (setup?.matches(text) ?? []).filter { !Setup.isUsage("/\($0.name)") }       // that's in the main menu
            if !skills.isEmpty { Skills(found: skills) { text = Setup.replace(slashIn: text, with: $0 + " ") } } else {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(folders, id: \.self) { path in
                        Button { folder = path } label: {
                            HStack(spacing: 12) {
                                Tick(on: folder == path)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(path.split(separator: "/").last.map(String.init) ?? path).face(.body, weight: 600)
                                    Text(path).face(.small).foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.head)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }.padding(.horizontal, 16).padding(.vertical, 6).frame(minHeight: 52).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(folder == path ? .isSelected : [])
                    }
                }.onGeometryChange(for: CGFloat.self, of: \.size.height) { listHeight = $0 }
            }
            .frame(maxHeight: min(listHeight, 220)).background(Theme.low).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)).scrollBounceBehavior(.basedOnSize)
            }
            Field(text: $text, hint: "What should Claude do?", lines: 3)
            // The room is kept while the Mac looks, so nothing jumps.
            SetupChips(setup: setup.map { $0.with(picks) }, agents: nil) { picks = picks.adding($0); return nil }.frame(minHeight: 40)
            Pill(text: "Start session", tone: .main, wide: true) { start(folder, text, picks == Picks() ? nil : picks) }.disabled(text.allSatisfy(\.isWhitespace))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.top, 28).padding(.bottom, 12)
        .foregroundStyle(Theme.ink)
        .task(id: folder) {
            let found = await model.setup(folder: folder)
            guard !Task.isCancelled else { return }
            setup = found
            // Another project can offer something else.
            if let id = picks.model, found?.models.contains(where: { $0.id == id }) != true { picks = Picks(mode: picks.mode) }
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible).presentationBackground(Theme.surface).presentationCornerRadius(28)
    }
}

struct Field: View {
    @Binding var text: String
    let hint: String
    var lines = 1
    var body: some View {
        TextField("", text: $text, prompt: Text(hint).foregroundStyle(Theme.soft), axis: lines == 1 ? .horizontal : .vertical)
            .lineLimit(lines == 1 ? 1...1 : lines...8).face(.body).padding(16)
            .background(Theme.low, in: RoundedRectangle(cornerRadius: 18, style: .continuous)).accessibilityLabel(hint)
    }
}
