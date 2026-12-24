import SwiftUI

@main
struct PromptawayApp: App {
    @State private var model = AppModel.launched()

    var body: some Scene {
        WindowGroup {
            Root()
                .environment(model)
                .foregroundStyle(Theme.ink)
                .tint(Theme.ink)
                // A pairing link only fills in the pairing screen. The person still has to agree there.
                .onOpenURL { if let id = LiveNote.session(in: $0) { model.show(id) } else if let link = PairLink.parse($0.absoluteString) { model.link = link } }
        }
    }
}

extension AppModel {
    static func launched() -> AppModel {
        #if DEBUG
        if let screen = ProcessInfo.processInfo.environment["PROMPTAWAY_DEMO"] {
            let model = Demo.model(screen)
            if Demo.live != nil { model.openScreen() }
            return model
        }
        #endif
        return AppModel()
    }
}

struct Root: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    #if DEBUG
    private static var drawing = false
    #endif
    private struct Connection: Equatable { var active: Bool, pairing: Pairing?, open: String? }

    var body: some View {
        ZStack(alignment: .bottom) {
            Theme.surface.ignoresSafeArea()
            if model.pairing == nil || model.link != nil { PairScreen() } else if let remote = model.remote { MacScreen(remote: remote) } else { Panes() }
            Notice()
            if model.pairing != nil, model.link == nil, model.remote == nil { Around(sessions: model.online ? model.mac?.sessions ?? [] : []) }
        }
        // The one connection to the Mac lives exactly as long as the app is on screen.
        .task(id: Connection(active: phase != .background, pairing: model.pairing, open: model.openId)) {
            #if DEBUG
            if ProcessInfo.processInfo.environment["PROMPTAWAY_DEMO"] != nil { return }
            #endif
            await model.stayConnected(phase != .background)
        }
        .onChange(of: phase, initial: true) { _, now in
            switch now {
            case .inactive: model.leaving()
            case .background: model.left()
            default: model.returned()
            }
        }
        #if DEBUG
        .task {
            guard let folder = ProcessInfo.processInfo.environment["PROMPTAWAY_SCREENS"], !Self.drawing, let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
            Self.drawing = true
            await Demo.draw(to: folder, in: scene)
        }
        #endif
    }
}

private struct Panes: View {
    @Environment(AppModel.self) private var model
    @State private var offline = false
    @State private var drag: CGFloat = 0

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            if offline { OfflineBanner().transition(.move(edge: .top).combined(with: .opacity)) }
            GeometryReader { box in
                // Side by side on an iPad, and on a large iPhone held sideways.
                if box.size.width >= 680 {
                    let list: CGFloat = box.size.width >= 840 ? 344 : 296, hidden = model.listHidden
                    HStack(spacing: 0) {
                        // The list keeps its full width and slides out, so its text never rewraps on the way.
                        Home(twoPane: true) { model.listHidden = true }.frame(width: list).overlay(alignment: .trailing) { Theme.line.frame(width: 1).ignoresSafeArea() }.environment(\.covered, hidden)
                            .frame(width: hidden ? 0 : list, alignment: .trailing).clipped().allowsHitTesting(!hidden).accessibilityHidden(hidden)
                        Group { if let id = model.openId { Chat(id: id, back: nil).id(id) } else { Inbox() } }
                            .padding(.leading, hidden ? 56 : 0).frame(maxWidth: .infinity)
                            .overlay(alignment: .topLeading) { if hidden { ShowList().padding(8) } }
                    }.animation(Theme.ease, value: hidden)
                } else { single(box.size.width) }
            }
        }
        .animation(Theme.ease, value: offline)
        .sheet(isPresented: $model.showsMac) { MacSheet() }
        // Waits a moment, so a quick reconnect when the app opens doesn't flash a warning.
        .task(id: model.online) {
            if model.online { offline = false } else if (try? await Task.sleep(for: .seconds(2))) != nil { offline = true }
        }
    }

    private func single(_ width: CGFloat) -> some View {
        ZStack {
            Home(twoPane: false).environment(\.covered, model.openId != nil).accessibilityHidden(model.openId != nil)
            if let id = model.openId {
                Chat(id: id, back: back)
                    .background(Theme.surface.ignoresSafeArea())
                    .overlay(alignment: .leading) { edge(width) }
                    .offset(x: drag)
                    .transition(.offset(x: width / 5).combined(with: .opacity))
                    .accessibilityAction(.escape, back)
            }
        }
        .animation(Theme.ease, value: model.openId == nil)
        .onChange(of: model.openId) { drag = 0 }
    }

    /// Swiping from the left edge goes back, as everywhere on iOS.
    private func edge(_ width: CGFloat) -> some View {
        Color.clear.frame(width: 22).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                .onChanged { drag = max(0, $0.translation.width) }
                .onEnded { end in if end.predictedEndTranslation.width > width / 2 { back() } else { withAnimation(Theme.ease) { drag = 0 } } })
            .accessibilityHidden(true)
    }

    private func back() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        model.open(nil)
    }
}

/// Brings the list back. A solid dot says that a session you can't see is waiting for you.
private struct ShowList: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let waiting = (model.mac?.sessions ?? []).contains { $0.id != model.openId && ($0.status == .needsYou || $0.status == .waitingAtMac) }
        Button { model.listHidden = false } label: {
            Icon(.panel).frame(width: 24, height: 24).frame(width: 48, height: 48).contentShape(Rectangle())
                .overlay(alignment: .topTrailing) { if waiting { Circle().fill(Theme.ink).frame(width: 11, height: 11).padding(7) } }
        }.buttonStyle(.plain).accessibilityLabel(waiting ? "Show sessions. One needs you" : "Show sessions")
    }
}

private struct OfflineBanner: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    var body: some View {
        HStack(spacing: 12) {
            Icon(.warn).frame(width: 20, height: 20)
            Text(text).face(.medium).frame(maxWidth: .infinity, alignment: .leading)
            if model.blocked { Pill(text: "Settings", tone: .main) { openURL(URL(string: UIApplication.openSettingsURLString)!) } }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(Theme.low.ignoresSafeArea(edges: [.top, .horizontal]))
    }
    private var text: String {
        if model.blocked { return "iOS is blocking your local network, so this phone can’t reach your Mac." }
        let waiting = model.unsent.filter { $0.failed == nil }.count
        return "Can’t reach your Mac. Retrying." + (waiting == 0 ? "" : waiting == 1 ? " Your prompt is saved and will send when it’s back." : " \(waiting) prompts are saved and will send when it’s back.")
    }
}

private struct Notice: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ZStack {
            if let text = model.notice {
                Text(text).face(.medium).foregroundStyle(Theme.surface).padding(.horizontal, 16).padding(.vertical, 12)
                    .background(Theme.ink, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
                    .padding(.horizontal, 16).padding(.bottom, 88)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onTapGesture { model.notice = nil }
            }
        }
        .animation(Theme.ease, value: model.notice)
        .task(id: model.notice) {
            guard let text = model.notice else { return }
            AccessibilityNotification.Announcement(text).post()
            if (try? await Task.sleep(for: .seconds(4))) != nil { model.notice = nil }
        }
    }
}
