import SwiftUI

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
            LazyVStack(alignment: .leading, spacing: 0) {
                Header(onHide: onHide)
                AwayNote().padding(.top, 20)
                ForEach(Self.groups, id: \.name) { group in
                    let rows = sessions.filter { group.kinds.contains($0.status) && $0.closed == group.closed }
                    if !rows.isEmpty {
                        Text(group.name).face(.group).foregroundStyle(Theme.soft).padding(.init(top: 24, leading: 0, bottom: 8, trailing: 0)).accessibilityAddTraits(.isHeader)
                        ForEach(rows) { session in
                            let needs = group.name == "Needs you"
                            if !needs, session.id != rows.first?.id { Theme.line.frame(height: 1).padding(.leading, 32) }
                            SessionRow(session: session, needs: needs, chosen: twoPane && model.openId == session.id) { model.open(session.id) }.padding(.bottom, needs && session.id != rows.last?.id ? 8 : 0)
                        }
                    }
                }
                if model.mac != nil, sessions.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        PlayfulMac(lit: model.online, linked: model.online).frame(maxWidth: 260).frame(maxWidth: .infinity).padding(.vertical, 16)
                        Text("No sessions are open").face(.title)
                        Text("Start Claude Code on your Mac and it will appear here.").face(.body).foregroundStyle(Theme.soft)
                    }.padding(.top, 16)
                }
            }
            .padding(.init(top: 8, leading: 20, bottom: 24, trailing: 20))
            .animation(Theme.ease, value: sessions.map { $0.id + $0.status.rawValue + ($0.closed ? "closed" : "") })
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Not over the list while someone types beside it.
            if !typing || starting { Dock(canStart: !sessions.isEmpty) { starting = true } }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
        .sheet(isPresented: $starting, onDismiss: { if model.openId != AppModel.new { model.dropFiles(AppModel.new) } }) {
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
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                LitWindow(ready: model.mac?.readiness ?? Readiness(), on: model.online, size: 44)
                Spacer()
                if let onHide {
                    Button(action: onHide) { Icon(.panel).frame(width: 24, height: 24).frame(width: 48, height: 48).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("Hide sessions")
                }
                Menu {
                    Button("Plan usage") { usage = true }
                    if model.passwordSaved { Button("Forget your Mac’s password") { model.forgetPassword() } }
                    // iOS shows its own question only once. After that, only its settings can change it.
                    if model.isSilent { Button("Turn on notifications") { openURL(URL(string: UIApplication.openNotificationSettingsURLString)!) } }
                    Button("Unpair this phone", role: .destructive) { leaving = true }
                } label: { Icon(.more).frame(width: 24, height: 24).frame(width: 48, height: 48).contentShape(Rectangle()) }
                    .foregroundStyle(Theme.ink).accessibilityLabel("More").padding(.trailing, -12)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(model.mac?.macName ?? "Your Mac").face(onHide == nil ? .large : .title).lineLimit(2).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                Text(state).face(.body).foregroundStyle(Theme.soft)
            }
        }
        .padding(.top, 4)
        .sheet(isPresented: $usage) { UsageSheet(session: nil) }
        .alert("Unpair this phone?", isPresented: $leaving) {
            Button("Cancel", role: .cancel) {}
            Button("Unpair", role: .destructive) { model.forget() }
        } message: { Text("Unsent prompts are deleted. To block this phone completely, also remove it under Phones on your Mac.") }
    }

    private var state: String {
        guard let mac = model.mac else { return "Connecting" }
        return model.online ? mac.condition : "Reconnecting"
    }
}

/// What someone reaches for with a thumb: the Mac's screen, leaving it closed, and a new session.
private struct Dock: View {
    @Environment(AppModel.self) private var model
    let canStart: Bool, start: () -> Void
    var body: some View {
        // The names stay as long as they can: a smaller phone first gets a shorter one for the new session.
        ViewThatFits(in: .horizontal) { row(names: true, "New session"); row(names: true, "New"); row(names: false, "New session"); row(names: false, "New") }
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 8).frame(maxWidth: .infinity)
            .background(Theme.surface.ignoresSafeArea()).overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }
    private func row(names: Bool, _ new: String) -> some View {
        HStack(spacing: 8) {
            tool(.screen, "Screen", "Show Mac screen", names) { model.openScreen() }
            if let away = model.mac?.away { tool(.away, "Away", away.on ? "Away mode, on. Mac health" : "Away mode and Mac health", names) { model.showsMac = true } }
            Button(action: start) {
                HStack(spacing: 8) { Icon(.plus).frame(width: 20, height: 20); Text(new).face(.label).lineLimit(1).fixedSize() }.padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 52)
            }.buttonStyle(Pressable(tone: .main)).disabled(!canStart).accessibilityLabel("New session")
        }
    }
    private func tool(_ icon: Icon.Name, _ name: String, _ label: String, _ named: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) { Icon(icon).frame(width: 22, height: 22); if named { Text(name).face(.label).lineLimit(1).fixedSize() } }.padding(.horizontal, named ? 12 : 15).frame(minHeight: 52)
        }.buttonStyle(Pressable(tone: .plain)).accessibilityLabel(label)
    }
}

private struct SessionRow: View {
    @Environment(AppModel.self) private var model
    let session: Session, needs: Bool, chosen: Bool, action: () -> Void

    var body: some View {
        // The one solid thing on the screen is what waits for the person.
        if needs { row.background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.outer, style: .continuous)).inverted() } else { row }
    }

    private var row: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                StatusMark(status: session.status)
                VStack(alignment: .leading, spacing: 0) {
                    Text(session.title).face(.body, weight: 500).lineLimit(1)
                    Text(session.project + detail).face(.medium).foregroundStyle(Theme.soft).lineLimit(needs ? 2 : 1).multilineTextAlignment(.leading)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if needs { Icon(.next).frame(width: 18, height: 18) } else { Text(ago(session.updatedAt)).face(.small).monospacedDigit().foregroundStyle(Theme.soft) }
            }
            .foregroundStyle(Theme.ink).padding(.horizontal, needs ? 16 : 0).padding(.vertical, needs ? 16 : 12).frame(minHeight: 68)
        }
        .buttonStyle(RowStyle(chosen: chosen, inset: needs ? 0 : 12)).accessibilityElement(children: .combine)
    }

    /// What Claude wants, so it's clear before opening it.
    private var asks: String {
        guard let approval = model.mac?.approvals.first(where: { $0.sessionId == session.id }) else { return ", waiting for your answer" }
        if approval.questions != nil { return ", has a question for you" }
        switch approval.tool {
        case "ExitPlanMode": return ", has a plan ready"
        case "Bash": return ", asks to run a command"
        default: return ", asks to use \(approval.tool)"
        }
    }

    private var detail: String {
        switch session.status {
        case .waitingAtMac: ", waiting for an answer on your Mac"
        case .needsYou: asks
        default: session.agents > 0 ? (session.agents == 1 ? ", 1 agent working" : ", \(session.agents) agents working")
            : model.unread.contains(session.id) ? (session.outcome == "failed" ? ", stopped with an error" : ", done") : session.fromPhone ? ", started from your phone" : ""
        }
    }
}

private struct RowStyle: ButtonStyle {
    let chosen: Bool, inset: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: inset == 0 ? Theme.outer : Theme.corner, style: .continuous)
        // The rows reach the edge of the text, and the shade of a chosen one a little further.
        configuration.label.background(shape.fill(chosen && inset > 0 ? Theme.high : configuration.isPressed ? Theme.low : .clear).padding(.horizontal, -inset)).contentShape(Rectangle())
    }
}

/// Fills the right side of a wide screen until a session is chosen: everything waiting for an answer, in one place.
struct Inbox: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let approvals = model.mac?.approvals ?? []
        if approvals.isEmpty {
            VStack(spacing: 8) {
                PlayfulMac(lit: model.online, linked: model.online).frame(maxWidth: 320).padding(.bottom, 16)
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

/// Chosen or not: round for one of several, square where more than one can be chosen.
struct Tick: View {
    let on: Bool
    var square = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: square ? 6 : 11, style: .continuous)
        ZStack {
            shape.fill(on ? Theme.ink : .clear)
            shape.strokeBorder(on ? Theme.ink : Theme.soft, lineWidth: 1.5)
            if on { Icon(.check).foregroundStyle(Theme.surface).frame(width: 15, height: 15) }
        }
        .frame(width: 22, height: 22).animation(.easeOut(duration: 0.14), value: on).accessibilityHidden(true)
    }
}

struct NewSession: View {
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
        VStack(alignment: .leading, spacing: 16) {
            Text("New session").face(.title).accessibilityAddTraits(.isHeader)
            // Skills take the place of the projects while one is being chosen, so the keyboard leaves room for them.
            let skills = (setup?.matches(text) ?? []).filter { !Setup.isUsage("/\($0.name)") }       // that's in the main menu
            if !skills.isEmpty { Skills(found: skills) { text = Setup.replace(slashIn: text, with: $0 + " ") } } else {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(folders, id: \.self) { path in
                        if path != folders.first { Theme.line.frame(height: 1).padding(.leading, 54) }
                        Button { folder = path } label: {
                            HStack(spacing: 16) {
                                Tick(on: folder == path)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(path.split(separator: "/").last.map(String.init) ?? path).face(.body, weight: 500)
                                    Text(path).face(.small).foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.head)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }.padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 60).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(folder == path ? .isSelected : [])
                    }
                }.onGeometryChange(for: CGFloat.self, of: \.size.height) { listHeight = $0 }
            }
            .frame(maxHeight: min(listHeight, 216)).scrollBounceBehavior(.basedOnSize).framed()
            }
            AttachStrip(key: AppModel.new)
            Field(text: $text, hint: "What should Claude do?", lines: 3)
            // The room is kept while the Mac looks, so nothing jumps.
            HStack(spacing: 6) {
                AttachButton(key: AppModel.new)
                SetupChips(setup: setup.map { $0.with(picks) }, agents: nil) { picks = picks.adding($0); return nil }.frame(minHeight: 40)
            }
            Pill(text: "Start session", tone: .main, wide: true) { start(folder, text, picks == Picks() ? nil : picks) }.disabled(text.allSatisfy(\.isWhitespace) && model.attached[AppModel.new]?.isEmpty != false)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.top, 32).padding(.bottom, 12)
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
            .framed(Theme.corner).accessibilityLabel(hint)
    }
}
