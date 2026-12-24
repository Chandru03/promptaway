import SwiftUI

/// The current mode, model and agents, beside the prompt. Each opens its own choices.
struct SetupChips: View {
    let setup: Setup?
    /// Nothing for a new session, which has no agents yet.
    let agents: [Agent]?
    var onAgent: (String) -> Void = { _ in }
    let change: (Picks) async -> String?
    @State private var open: Choices?
    enum Choices: String, Identifiable { case mode, model, agents; var id: String { rawValue } }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(short: false)
            row(short: true)
            ScrollView(.horizontal) { row(short: true) }.scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(item: $open) { which in
            Sheet {
                if let setup {
                    if let note = setup.note, which != .agents { Text("Settings").face(.title); Text(note).face(.body).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true) }
                    else {
                        switch which {
                        case .mode: Modes(setup: setup, change: change) { open = nil }
                        case .model: Models(setup: setup, change: change)
                        case .agents: Agents(offered: setup.agents, running: agents ?? []) { onAgent($0); open = nil }
                        }
                    }
                }
            }
        }
    }

    /// Agents come first, so they're always in view while they work.
    private func row(short: Bool) -> some View {
        HStack(spacing: 2) {
            if let setup {
                if let agents, setup.note == nil || !agents.isEmpty {
                    let busy = agents.filter { $0.state == .working }.count
                    Button { open = .agents } label: {
                        HStack(spacing: 7) {
                            if busy > 0 { StatusMark(status: .working) } else { Icon(.agents).frame(width: 20, height: 20) }
                            if short { if busy > 0 { Text("\(busy)").face(.label) } }
                            else { Text(busy == 0 ? "Agents" : busy == 1 ? "1 agent" : "\(busy) agents").face(.label).lineLimit(1) }
                        }.padding(.horizontal, 10).frame(minHeight: 44)
                    }.buttonStyle(ChipStyle()).accessibilityLabel(busy == 0 ? "Agents" : "Agents, \(busy) working")
                }
                if let note = setup.note {
                    // Connected before this feature existed.
                    chip("Settings", "Model, effort and mode") { open = .model }.accessibilityHint(note)
                } else {
                    chip(setup.modeName, "Mode: \(setup.modeName)") { open = .mode }
                    chip(setup.modelName + (setup.effortName.map { ", \($0.lowercased())" } ?? ""), "Model: \(setup.modelName)\(setup.effortName.map { ", effort: \($0)" } ?? "")") { open = .model }
                }
            }
        }.fixedSize()
    }

    private func chip(_ text: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) { Text(text).face(.medium, weight: 500).lineLimit(1); Icon(.down).frame(width: 12, height: 12).foregroundStyle(Theme.soft) }.padding(.horizontal, 10).frame(minHeight: 44)
        }.buttonStyle(ChipStyle()).accessibilityLabel(label)
    }
}

/// Words with a small arrow, so it's clear that they open something. They get a shade only while they're pressed.
private struct ChipStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(Theme.ink).background(configuration.isPressed ? Theme.high : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(Rectangle())
    }
}

/// As tall as its content, up to the whole screen.
private struct Sheet<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 420
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content }
                .padding(.init(top: 32, leading: 20, bottom: 16, trailing: 20)).frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize).foregroundStyle(Theme.ink)
        .presentationDetents([.height(height)]).presentationDragIndicator(.visible).presentationBackground(Theme.surface).presentationCornerRadius(28)
    }
}

private struct Modes: View {
    let setup: Setup, change: (Picks) async -> String?, done: () -> Void
    @State private var problem: String?
    var body: some View {
        Text("Mode").face(.title).accessibilityAddTraits(.isHeader)
        Grouped {
            ForEach(setup.usableModes) { mode in
                Pick(name: mode.name, detail: mode.detail, on: mode.id == setup.mode) {
                    guard mode.id != setup.mode else { return done() }
                    Task { problem = await change(Picks(mode: mode.id)); if problem == nil { done() } }
                }
            }
        }
        Problem(text: problem)
    }
}

private struct Models: View {
    let setup: Setup, change: (Picks) async -> String?
    @State private var problem: String?
    @State private var showOlder = false

    var body: some View {
        // The one in use always shows, even if it's an older one.
        let main = setup.models.filter { !$0.older || $0.id == setup.model }, older = setup.models.filter { $0.older && $0.id != setup.model }
        Text("Model").face(.title).accessibilityAddTraits(.isHeader)
        Grouped {
            ForEach(main) { row($0) }
            if !older.isEmpty {
                if showOlder { ForEach(older) { row($0) } }
                else {
                    Button { withAnimation(Theme.ease) { showOlder = true } } label: {
                        HStack { Text("Older models").face(.body); Spacer(); Icon(.down).frame(width: 16, height: 16).foregroundStyle(Theme.soft) }
                            .padding(.horizontal, 16).frame(minHeight: 52).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
        let levels = setup.usableEfforts
        if !levels.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Effort").face(.heading).accessibilityAddTraits(.isHeader)
                Text("Higher effort thinks longer and uses more of your plan.").face(.small).foregroundStyle(Theme.soft)
            }.padding(.top, 8)
            Segments(options: levels.map { ($0.id, $0.name) }, chosen: setup.effort) { pick(Picks(effort: $0)) }
        }
        Problem(text: problem)
    }

    private func row(_ model: Setup.Model) -> some View {
        Pick(name: model.name, detail: model.detail, on: model.id == setup.model) { if model.id != setup.model { pick(Picks(model: model.id)) } }
    }
    private func pick(_ picks: Picks) { Task { problem = await change(picks) } }
}

private struct Agents: View {
    let offered: [Setup.Option], running: [Agent], ask: (String) -> Void
    var body: some View {
        Text("Agents").face(.title).accessibilityAddTraits(.isHeader)
        let busy = running.filter { $0.state == .working }, over = Array(running.filter { $0.state != .working }.reversed())
        if !busy.isEmpty { section("Working now"); Grouped { ForEach(busy) { Run(agent: $0) } } }
        if !over.isEmpty { section("Finished"); Grouped { ForEach(over) { Run(agent: $0) } } }
        if !offered.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                section("Ask an agent")
                Text("Claude also picks agents by itself. Tap one to use it for your next prompt.").face(.small).foregroundStyle(Theme.soft)
            }
            Grouped {
                ForEach(offered) { agent in
                    Button { ask(agent.id) } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(agent.name).face(.body, weight: 500)
                            if !agent.detail.isEmpty { Text(agent.detail).face(.small).foregroundStyle(Theme.soft).lineLimit(2) }
                        }.multilineTextAlignment(.leading).padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 60, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("Adds it to your prompt")
                }
            }
        }
    }
    private func section(_ name: String) -> some View { Text(name).face(.heading).padding(.top, 8).accessibilityAddTraits(.isHeader) }
}

private struct Run: View {
    let agent: Agent
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            StatusMark(status: agent.state == .working ? .working : .idle).padding(.top, 4)
            VStack(alignment: .leading, spacing: 0) {
                Text(agent.name).face(.body, weight: 500)
                Text(agent.task).face(.medium).lineLimit(2)
                Text(state).face(.small).foregroundStyle(agent.state == .failed ? Theme.ink : Theme.soft).lineLimit(1)
            }
            if agent.state == .failed { Spacer(minLength: 0); Icon(.warn).frame(width: 18, height: 18).padding(.top, 4) }
        }.padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
    private var state: String {
        let steps = agent.steps == 0 ? "" : agent.steps == 1 ? ", 1 step" : ", \(agent.steps) steps"
        switch agent.state {
        case .working: return agent.doing ?? "Starting"
        case .done: return "Done" + steps
        case .failed: return "Failed" + steps
        case .stopped: return "Stopped" + steps
        }
    }
}

/// The person's skills, while a prompt starts with "/". The best match is at the top.
struct Skills: View {
    let found: [Setup.Command], pick: (String) -> Void      // gets "/name"
    @State private var height: CGFloat = 0
    @ScaledMetric(relativeTo: .body) private var most = 280.0      // more than four, with the next one peeking out

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(found) { command in
                    if command.id != found.first?.id { Theme.line.frame(height: 1).padding(.leading, 16) }
                    Button { pick("/\(command.name)") } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 6) {
                                Text("/\(command.name)").face(.body, weight: 500).layoutPriority(1)
                                if !command.hint.isEmpty { Text(command.hint).face(.small).foregroundStyle(Theme.soft) }
                            }.lineLimit(1)
                            if !command.detail.isEmpty { Text(command.detail).face(.small).foregroundStyle(Theme.soft).lineLimit(1) }
                        }.padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 60, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityHint("Adds it to your prompt")
                }
            }.onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .id(found.first?.id)        // back to the top when the best match changes
        .frame(height: min(max(height, 52), most)).scrollBounceBehavior(.basedOnSize)
        .framed().accessibilityLabel("Skills")
    }
}

// MARK: Parts

private struct Grouped<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        // A thin line between the rows, whatever they are.
        VStack(spacing: 0) {
            SwiftUI.Group(subviews: content) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Theme.line.frame(height: 1).padding(.leading, 16) }
                    row
                }
            }
        }.framed()
    }
}

private struct Pick: View {
    let name: String, detail: String, on: Bool, action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Tick(on: on)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).face(.body, weight: 500)
                    if !detail.isEmpty { Text(detail).face(.small).foregroundStyle(Theme.soft) }
                }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 64).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct Problem: View {
    let text: String?
    var body: some View {
        if let text {
            Fault(text: text)
        }
    }
}

#if DEBUG
/// The sheets by themselves, for scripts/ios_screens.sh.
struct SetupDemo: View {
    let which: SetupChips.Choices, setup: Setup, agents: [Agent]
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch which {
            case .mode: Modes(setup: setup, change: { _ in nil }) {}
            case .model: Models(setup: setup) { _ in nil }
            case .agents: Agents(offered: setup.agents, running: agents) { _ in }
            }
            Spacer(minLength: 0)
        }.padding(.init(top: 32, leading: 20, bottom: 16, trailing: 20)).background(Theme.surface)
    }
}
#endif
