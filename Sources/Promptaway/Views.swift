import PromptawayCore
import SwiftUI

// MARK: Shared pieces

struct StatusMark: View {
    var status: SessionStatus
    var body: some View {
        Group {
            switch status {
            case .working: WorkingMark()
            case .needsYou, .waitingAtMac: Circle().fill(Theme.lamp).frame(width: 11, height: 11)
            case .idle: RoundedRectangle(cornerRadius: 3.5).fill(Theme.line).frame(width: 11, height: 11)
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}

extension SessionStatus {
    var words: String {
        switch self {
        case .needsYou, .waitingAtMac: "Needs an answer"
        case .working: "Working"
        case .idle: "Ready"
        }
    }
}

struct SessionRow: View {
    @Environment(AppModel.self) private var model
    var session: SessionInfo
    var showsActions = false
    @State private var copied = false
    var body: some View {
        HStack(spacing: 10) {
            StatusMark(status: session.status)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.title).font(.label).foregroundStyle(Theme.ink).lineLimit(1)
                Text("\(session.project), \(session.status.words.lowercased())\(session.startedFromPhone ? ", from your phone" : "")")
                    .font(.small).foregroundStyle(Theme.soft).lineLimit(1)
            }
            Spacer(minLength: 0)
            if showsActions, session.startedFromPhone {
                Button(copied ? "Copied" : "Continue here") {
                    let folder = (session.path as NSString).expandingTildeInPath.replacingOccurrences(of: "'", with: "'\\''")
                    model.copy("cd '\(folder)' && claude --resume \(session.id)")
                    copied = true
                    Task { try? await Task.sleep(for: .seconds(1.6)); copied = false }
                }
                .buttonStyle(PillStyle())
                .help("Copies a command. Paste it in Terminal to continue this session on your Mac.")
            }
        }
        .accessibilityElement(children: showsActions ? .contain : .combine)
    }
}

struct ApprovalCard: View {
    @Environment(AppModel.self) private var model
    var approval: Approval
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(approval.questions != nil ? "Claude has a question" : "Allow \(approval.tool)?").font(.label)
            ScrollView {
                Text(approval.questions != nil ? approval.summary : approval.detail)
                    .font(approval.questions != nil ? .text : .system(size: 11.5, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
            .frame(maxHeight: 110).fixedSize(horizontal: false, vertical: true)
            Text(approval.project).font(.small).opacity(0.8)
            if approval.questions != nil {
                Text("Answer this one on your phone.").font(.small)
            } else {
                HStack {
                    Button("Deny") { model.hub.answerFromMac(approval.id, allow: false) }.buttonStyle(PillStyle())
                    Button("Allow once") { model.hub.answerFromMac(approval.id, allow: true) }.buttonStyle(PillStyle(kind: .lamp))
                }
            }
        }
        .foregroundStyle(Theme.onLamp)
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.lampTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .transition(.scale(scale: 0.94).combined(with: .opacity))
    }
}

// MARK: Menu bar

struct Popover: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still

    private var summary: String {
        if !model.state.available { return "Your phone can't connect" }
        if let error = model.state.serverError { return error }
        if model.state.connectedPhones > 0 { return model.state.connectedPhones == 1 ? "1 phone connected" : "\(model.state.connectedPhones) phones connected" }
        let missing = 4 - model.readiness.count
        return missing == 0 ? "Ready to leave" : missing == 1 ? "1 thing left before you leave" : "\(missing) things left before you leave"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Button { model.showWindow(.leave) } label: {
                    LitWindow(lit: model.lights, size: 34).padding(6)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain).accessibilityLabel("Before you leave")
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.state.available ? "Available to your phone" : "Not available").font(.heading).foregroundStyle(Theme.ink)
                    Text(summary).font(.small).foregroundStyle(Theme.soft).contentTransition(.opacity)
                }
                Spacer(minLength: 0)
                Toggle("Available to your phone", isOn: Binding(get: { model.state.available }, set: { model.hub.setAvailable($0) }))
                    .toggleStyle(.switch).labelsHidden().tint(Theme.dusk)
            }
            ForEach(model.approvals.prefix(2)) { ApprovalCard(approval: $0) }
            let sessions = model.openSessions
            if sessions.isEmpty {
                Text(model.state.claudeOutdated ? "Claude Code on this Mac is too old to list its sessions. Update it, then reopen Promptaway." : model.state.claudeFound ? "No Claude Code sessions are open. Start one and it will appear here." : "Claude Code wasn't found on this Mac. Install it, then reopen Promptaway.")
                    .font(.text).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 10) {
                    ForEach(sessions.prefix(5)) { SessionRow(session: $0) }
                    if sessions.count > 5 {
                        Button("Show all \(sessions.count) sessions") { model.showWindow(.sessions) }
                            .buttonStyle(.plain).font(.label).foregroundStyle(Theme.dusk).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 28)
                    }
                }
            }
            HStack(spacing: 8) {
                Button("Pair a phone") { model.showWindow(.phones) }.buttonStyle(PillStyle(kind: model.state.devices.isEmpty ? .main : .quiet))
                Button("Open") { model.showWindow() }.buttonStyle(PillStyle())
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.plain).font(.label).foregroundStyle(Theme.soft).frame(minHeight: 34)
            }
        }
        .font(.text)
        .padding(16).frame(width: 340)
        .background(Theme.surface)
        .animation(still ? nil : Theme.spring, value: model.approvals)
        .onAppear { model.refreshRestart() }
    }
}

extension AppModel {
    var lights: [Bool] { state.available ? [readiness.awake, readiness.power, readiness.restart, readiness.reachable] : [false, false, false, false] }
}

// MARK: Window

struct MainWindow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var tabs

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            Lookout().frame(width: 290)
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 4) {
                    ForEach(AppModel.Page.allCases, id: \.self) { page in
                        let chosen = model.page == page
                        Button { withAnimation(still ? nil : Theme.spring) { model.page = page } } label: {
                            Text(page.rawValue).font(.label).foregroundStyle(chosen ? Theme.onDusk : Theme.ink)
                                .padding(.horizontal, 14).frame(height: 34)
                                .background {
                                    if chosen { RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Theme.dusk).matchedGeometryEffect(id: "tab", in: tabs) }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
                .padding(4).background(Theme.low, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                ScrollView {
                    Group {
                        switch model.page {
                        case .leave: LeavePage()
                        case .sessions: SessionsPage()
                        case .health: HealthPage()
                        case .phones: PhonesPage()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading).padding(.bottom, 24)
                }
                .scrollIndicators(.automatic)
            }
            .padding(.top, 24).padding(.horizontal, 26)
        }
        .font(.text)
        .frame(width: 860, height: 560)
        .background(Theme.surface)
        .ignoresSafeArea()
        .onAppear { model.refreshRestart() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refreshRestart() }
    }
}

/// The left panel answers one question: can I leave now?
struct Lookout: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let missing = 4 - model.readiness.count
        VStack(alignment: .leading, spacing: 0) {
            LitWindow(lit: model.lights, size: 176, symbols: ["cup.and.saucer.fill", "powerplug.fill", "arrow.clockwise", "house.fill"]).padding(.top, 34)
            Spacer()
            Text(!model.state.available ? "Off for now" : missing == 0 ? "Ready to leave" : missing == 1 ? "Almost ready" : "Not ready yet")
                .font(.display).foregroundStyle(.white).contentTransition(.opacity)
            Text(!model.state.available ? "Your phone can't reach this Mac, and it may go to sleep." : model.state.serverError ??
                 (missing == 0 ? "\(model.state.lid.exists ? model.readiness.lid ? "You can close the lid. " : "Keep the lid open, or start away mode. " : "")Your sessions are a tap away." :
                    "\(missing) of 4 windows \(missing == 1 ? "is" : "are") still dark. \(model.readiness.lid ? "You can close the lid." : "Closing the lid can put your Mac to sleep.")"))
                .font(.text).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            Toggle("Available to your phone", isOn: Binding(get: { model.state.available }, set: { model.hub.setAvailable($0) }))
                .toggleStyle(.switch).tint(Theme.lamp).font(.label).foregroundStyle(.white).padding(.top, 18)
        }
        .padding(26).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.panel)
        .environment(\.colorScheme, .dark)
    }
}

struct LeavePage: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let ready = model.readiness
        VStack(alignment: .leading, spacing: 3) {
            CheckRow(symbol: "cup.and.saucer.fill", done: ready.awake, title: "Stays awake", first: true,
                     text: ready.awake ? "Your Mac won't go to sleep by itself. The screen can still turn off." : "Your Mac may go to sleep while you're away.") {
                if !ready.awake { Button("Keep awake") { model.hub.setAvailable(true) }.buttonStyle(PillStyle(kind: .main)) }
            }
            CheckRow(symbol: "powerplug.fill", done: ready.power, title: "Plugged in",
                     text: ready.power ? "Your Mac is on power." : "\(model.state.snapshot.battery.map { "The battery is at \($0)%. " } ?? "")Connect the charger, or it may run out while you're away.") { EmptyView() }
            CheckRow(symbol: "arrow.clockwise", done: ready.restart, title: "Comes back by itself",
                     text: model.restartNeedsApproval ? "Turn on Promptaway in Login Items to finish." :
                        ready.restart ? "Opens when you log in and restarts if it ever stops. After a full restart, someone still has to log in." : "Open Promptaway when you log in, and restart it if it ever stops.") {
                if model.restartNeedsApproval { Button("Open Settings") { model.openLoginSettings() }.buttonStyle(PillStyle(kind: .main)) }
                else { Button(ready.restart ? "Turn off" : "Turn on") { model.setRestart(!ready.restart) }.buttonStyle(PillStyle(kind: ready.restart ? .quiet : .main)) }
            }
            CheckRow(symbol: "house.fill", done: ready.reachable, title: "Reachable from home", last: true,
                     text: ready.reachable ? "Connected through Tailscale at \(model.state.addresses.tailscale ?? "")." :
                        "Tailscale is a private, encrypted network between your own devices. Install it on this Mac and your phone, and sign in to the same account on both.") {
                if !ready.reachable { Button("Get Tailscale") { NSWorkspace.shared.open(URL(string: "https://tailscale.com/download")!) }.buttonStyle(PillStyle(kind: .main)) }
            }
            if model.state.lid.exists { AwaySection().padding(.top, 10) }
            if let problem = model.problem { Text(problem).font(.text).foregroundStyle(Theme.bad).padding(.top, 10) }
            if model.state.devices.isEmpty {
                HStack {
                    Text("No phone is paired yet.").font(.text).foregroundStyle(Theme.soft)
                    Button("Pair a phone") { model.page = .phones }.buttonStyle(PillStyle(kind: .lamp))
                }
                .padding(.top, 16)
            }
        }
    }
}

/// One trip with the Mac: started by hand each time, and over when the person is back.
struct AwaySection: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let away = model.state.snapshot.away
        VStack(spacing: 3) {
            CheckRow(symbol: "figure.walk", done: away.on, title: "Away mode", first: true, last: false, text: text(away)) {
                if model.state.available { Button(away.on ? "End" : "Start") { model.hub.setAway(!away.on) }.buttonStyle(PillStyle(kind: away.on ? .quiet : .lamp)) }
            }
            ForEach(away.steps) { step in
                HStack(spacing: 14) {
                    Group {
                        switch step.state {
                        case .doing: ProgressView().controlSize(.small)
                        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.dusk)
                        case .failed, .setup: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.bad)
                        }
                    }.font(.system(size: 17)).frame(width: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(step.title).font(.label).foregroundStyle(Theme.ink)
                        Text(step.text).font(.small).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).padding(.vertical, 9).background(Theme.low, in: UnevenRoundedRectangle.group(first: false, last: false))
                .accessibilityElement(children: .combine)
            }
            if model.needsPower {
                CheckRow(symbol: "lock.open", done: false, title: "Let it work with the lid closed", text: model.powerProblem ??
                         "Allows Promptaway to stop sleep and use Low Power Mode, and nothing else. macOS asks for your password once. Without this, any notification can put a closed Mac to sleep.") {
                    Button("Allow") { model.setPower(allowed: true) }.buttonStyle(PillStyle(kind: .main)).disabled(model.askingForPower)
                }
            }
            if model.state.joinsHotspot, model.needsAccess {
                CheckRow(symbol: "personalhotspot", done: false, title: "Let it join your iPhone's hotspot", text: "Allow Promptaway under Accessibility, so it can choose your iPhone in the Wi-Fi menu.") {
                    Button("Allow") { model.askForAccess() }.buttonStyle(PillStyle(kind: .main))
                }
            }
            HStack {
                Toggle("Join my iPhone's hotspot when it starts", isOn: Binding(get: { model.state.joinsHotspot }, set: { model.hub.setJoinsHotspot($0) }))
                    .toggleStyle(.checkbox).font(.text).foregroundStyle(Theme.ink)
                Spacer()
                if !model.needsPower {
                    Button("Take back permission") { model.setPower(allowed: false) }.buttonStyle(.plain).font(.text).foregroundStyle(Theme.soft).disabled(model.askingForPower || model.state.snapshot.away.on)
                        .help("Promptaway may no longer change sleep or Low Power Mode")
                }
            }
            .padding(14).background(Theme.low, in: UnevenRoundedRectangle.group(first: false, last: true))
        }
        .onAppear { model.refreshAway() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refreshAway() }
    }

    private func text(_ away: AwayStatus) -> String {
        if !model.state.available { return "Make this Mac available to your phone first." }
        if away.on { return "It ends when you open the lid and unlock your Mac. Don't put a working Mac in a closed bag: it can get very hot." }
        return "For taking your Mac with you. Claude keeps working with the lid closed, also on battery. It saves power and joins your iPhone's hotspot. You can also start it on your phone."
    }
}

/// How hard the Mac works. It measures only while this page is on screen, or during a trip.
struct HealthPage: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let health = model.health {
                Meter(symbol: "cpu", title: "Processor", value: "\(health.cpu)%", share: Double(health.cpu) / 100, high: health.cpu >= 90, first: true, text: "Highest: \(health.peakCpu)%")
                Meter(symbol: "memorychip", title: "Memory", value: "\(health.memory)%", share: Double(health.memory) / 100, high: health.memory >= 90 || health.pressure >= 4,
                      text: "\(size(health.memoryUsed)) of \(size(health.memoryTotal)). Highest: \(health.peakMemory)%.\(health.swap > 1 << 30 ? " \(size(health.swap)) moved to the disk." : "")")
                Meter(symbol: "thermometer.medium", title: "Temperature", value: health.temperature.map { "\($0) °C" } ?? "Not known", share: Double(health.temperature ?? 0) / 110,
                      high: (health.temperature ?? 0) >= 95 || health.heat >= 2, last: true,
                      text: health.heat >= 2 ? "macOS is slowing your Mac down to cool it." : health.peakTemperature.map { "Highest: \($0) °C, in the hottest part of the chip" } ?? "This Mac doesn't say how hot its chip is.")
                HStack(alignment: .top, spacing: 10) {
                    Programs(title: "Uses the processor most", rows: health.busiest.map { ($0.name, "\($0.cpu)%") })
                    Programs(title: "Uses memory most", rows: health.largest.map { ($0.name, size($0.memory)) })
                }.padding(.top, 10)
                Text("During a trip, your phone is told when one of these stays high for two minutes, or at once when macOS slows down.")
                    .font(.text).foregroundStyle(Theme.soft).padding(.top, 10).fixedSize(horizontal: false, vertical: true)
            } else { Text("Measuring").font(.text).foregroundStyle(Theme.soft) }
        }
        .task {
            while !Task.isCancelled { model.readHealth(); try? await Task.sleep(for: .seconds(3)) }
        }
    }
    private func size(_ bytes: Int64) -> String { String(format: "%.1f GB", Double(bytes) / 1_073_741_824) }

    private struct Programs: View {
        var title: String, rows: [(String, String)]
        var body: some View {
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.label).foregroundStyle(Theme.soft)
                ForEach(rows.indices, id: \.self) { index in
                    HStack { Text(rows[index].0).lineLimit(1).truncationMode(.middle); Spacer(minLength: 8); Text(rows[index].1).monospacedDigit().foregroundStyle(Theme.soft) }.font(.text).foregroundStyle(Theme.ink)
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .topLeading).background(Theme.low, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }
}

struct Meter: View {
    var symbol: String, title: String, value: String, share: Double, high: Bool
    var first = false, last = false
    var text: String
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(high ? Theme.surface : Theme.soft).frame(width: 40, height: 40)
                .background(high ? Theme.bad : Theme.high, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) { Text(title).font(.heading); Spacer(); Text(value).font(.heading).monospacedDigit().foregroundStyle(high ? Theme.bad : Theme.ink) }.foregroundStyle(Theme.ink)
                GeometryReader { box in
                    Capsule().fill(Theme.high)
                    Capsule().fill(high ? Theme.bad : Theme.dusk).frame(width: max(6, box.size.width * min(1, max(0, share))))
                }.frame(height: 6)
                Text(text).font(.small).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14).background(Theme.low, in: UnevenRoundedRectangle.group(first: first, last: last))
        .accessibilityElement(children: .combine)
    }
}

struct CheckRow<Action: View>: View {
    var symbol: String, done: Bool, title: String
    var first = false, last = false
    var text: String
    @ViewBuilder var action: Action
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(done ? Color(hex: 0x3D2A00) : Theme.soft).frame(width: 40, height: 40)
                .background(done ? Theme.lamp : Theme.high, in: RoundedRectangle(cornerRadius: done ? 9 : 20, style: .continuous))
                .animation(still ? nil : Theme.spring, value: done)
                .accessibilityLabel(done ? "Done" : "Not done")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.heading).foregroundStyle(Theme.ink)
                Text(text).font(.text).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            action
        }
        .padding(14).background(Theme.low, in: UnevenRoundedRectangle.group(first: first, last: last))
    }
}

extension UnevenRoundedRectangle {
    /// Material 3 grouped rows: round at the ends of the group, tight between rows.
    static func group(first: Bool, last: Bool) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: first ? 20 : 5, bottomLeadingRadius: last ? 20 : 5, bottomTrailingRadius: last ? 20 : 5, topTrailingRadius: first ? 20 : 5, style: .continuous)
    }
}

struct SessionsPage: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let sessions = model.openSessions
        LazyVStack(spacing: 3) {
            ForEach(model.approvals) { ApprovalCard(approval: $0).padding(.bottom, 8) }
            if model.state.editor != .notInstalled { EditorCard().padding(.bottom, 10) }
            if sessions.isEmpty {
                Text(model.state.claudeOutdated ? "Claude Code on this Mac is too old to list its sessions. Update it, then reopen Promptaway." : "No Claude Code sessions are open. Start one and it will appear here.").font(.text).foregroundStyle(Theme.soft).frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                SessionRow(session: session, showsActions: true).padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Theme.low, in: UnevenRoundedRectangle.group(first: index == 0, last: index == sessions.count - 1))
            }
        }
    }
}

/// Sharing needs a change to VS Code's settings, so it's always the person's choice.
struct EditorCard: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let status = model.state.editor
        let waiting = Set(model.openSessions.filter(\.needsReload).map(\.project)).sorted()
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(status == .on ? "VS Code is connected" : "Use the same sessions on your phone").font(.heading).foregroundStyle(Theme.ink)
                Text(status == .usedByAnotherApp ? "VS Code already starts Claude Code through another program, so Promptaway can't share its sessions." :
                     status == .on ? (!waiting.isEmpty ? "Not connected yet: \(waiting.joined(separator: ", ")). In \(waiting.count == 1 ? "its VS Code window" : "their VS Code windows"), press Cmd+Shift+P and choose Reload Window. You only do this once." :
                        "Prompts, replies and approvals stay in step on both.") :
                        "Connect VS Code to keep prompts, replies and approvals in step on both. This adds one line to VS Code's settings. While it's on, Claude Code can't look at your open tabs or terminal by itself.")
                    .font(.text).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
                if let problem = model.editorProblem { Text(problem).font(.text).foregroundStyle(Theme.bad).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            if status == .on { Button("Disconnect") { model.setSharesWithEditor(false) }.buttonStyle(PillStyle()) }
            else if status == .off { Button("Connect") { model.setSharesWithEditor(true) }.buttonStyle(PillStyle(kind: .main)) }
        }
        .padding(14).background(Theme.low, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct PhonesPage: View {
    @Environment(AppModel.self) private var model
    @State private var copied = false
    @State private var removing: Device?
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let image = model.pairingImage, let link = model.pairingLink {
                HStack(alignment: .center, spacing: 22) {
                    Image(nsImage: image).interpolation(.none).resizable().frame(width: 164, height: 164).padding(12)
                        .background(.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .accessibilityLabel("Pairing code")
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Scan with your phone's camera").font(.heading).foregroundStyle(Theme.ink)
                        Text(model.state.addresses.tailscale != nil ? "Turn on Tailscale on your phone first. The code works once and changes every few minutes."
                             : "Your phone must be on the same Wi-Fi. The code works once and changes every few minutes.")
                            .font(.text).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
                        Button(copied ? "Copied" : "Copy link") {
                            model.copy(link); copied = true
                            Task { try? await Task.sleep(for: .seconds(1.6)); copied = false }
                        }
                        .buttonStyle(PillStyle())
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Your phone needs a way to reach this Mac").font(.heading).foregroundStyle(Theme.ink)
                    Text(model.state.available ? "Set up Tailscale to connect from anywhere, or allow this Wi-Fi to try it now." : "Turn on Available to your phone first.")
                        .font(.text).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
                    if model.state.available { Button("Set up Tailscale") { model.page = .leave }.buttonStyle(PillStyle(kind: .main)) }
                }
            }
            Toggle(isOn: Binding(get: { model.state.allowLocalNetwork }, set: { model.hub.setAllowLocalNetwork($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Allow phones on this Wi-Fi").font(.label).foregroundStyle(Theme.ink)
                    Text("This traffic isn't encrypted, so others on the network could read it. Use it only on Wi-Fi you trust, and turn it off at the office.")
                        .font(.text).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch).tint(Theme.dusk).padding(14).background(Theme.low, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            if !model.state.devices.isEmpty {
                VStack(spacing: 3) {
                    ForEach(Array(model.state.devices.enumerated()), id: \.element.id) { index, device in
                        HStack(spacing: 12) {
                            Image(systemName: "iphone").foregroundStyle(Theme.dusk).frame(width: 20)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(device.name).font(.label).foregroundStyle(Theme.ink)
                                Text("Last seen \(Date(timeIntervalSince1970: device.lastSeen).formatted(.relative(presentation: .named)))").font(.small).foregroundStyle(Theme.soft)
                            }
                            Spacer()
                            Button("Remove") { removing = device }.buttonStyle(PillStyle())
                        }
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Theme.low, in: UnevenRoundedRectangle.group(first: index == 0, last: index == model.state.devices.count - 1))
                    }
                }
            }
        }
        .onAppear { model.startPairing() }
        .onDisappear { model.stopPairing() }
        .confirmationDialog("Remove \(removing?.name ?? "this phone")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove phone", role: .destructive) { if let removing { model.hub.removeDevice(removing.id) } }
        } message: { Text("It's disconnected right away and must be paired again to reconnect.") }
    }
}
