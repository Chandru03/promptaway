import SwiftUI

struct Chat: View {
    @Environment(AppModel.self) private var model
    let id: String, back: (() -> Void)?
    @State private var typing = false

    var body: some View {
        // Not over the keyboard, which leaves little room.
        let session = model.mac?.sessions.first { $0.id == id }, recap = typing || session?.isRunning == true ? nil : model.recap, approval = model.mac?.approvals.first { $0.sessionId == id }
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if let back {
                    Button(action: back) { Icon(.back).frame(width: 24, height: 24).frame(width: 48, height: 48).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("All sessions")
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(session?.title ?? (id == AppModel.new ? "New session" : "Session closed")).face(.heading).lineLimit(1).accessibilityAddTraits(.isHeader)
                    if let session { Text(session.path).face(.small).foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.head) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                // Only for sessions this phone can prompt: the Mac knows when those are done.
                if let session, session.mode == .direct {
                    let on = model.bells.contains(id)
                    Button { UIImpactFeedbackGenerator(style: .light).impactOccurred(); model.ring(session, !on) } label: {
                        Icon(on ? .bellOn : .bell).frame(width: 24, height: 24).foregroundStyle(on ? Theme.ink : Theme.soft).frame(width: 48, height: 48).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Tell me when it’s done").accessibilityAddTraits(on ? [.isToggle, .isSelected] : .isToggle)
                }
            }.padding(.init(top: 4, leading: back == nil ? 20 : 4, bottom: 8, trailing: 8)).overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
            Log(id: id, session: session)
            ZStack {
                if let approval {
                    AskCard(approval: approval).id(approval.id).padding(.horizontal, 12).padding(.vertical, 4)
                        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                } else if let recap {
                    RecapCard(recap: recap) { model.recap = nil }.padding(.horizontal, 12).padding(.vertical, 4)
                        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                }
            }.layoutPriority(1).animation(Theme.ease, value: approval?.id).animation(Theme.ease, value: recap)
            // A question has its own field. Two at once is confusing, and the keyboard leaves little room.
            if approval?.questions == nil { Composer(id: id, session: session) }
        }.frame(maxWidth: 760).frame(maxWidth: .infinity)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
    }
}

/// What Claude did, for a session whose bell was on. Shown once.
private struct RecapCard: View {
    let recap: Recap, close: () -> Void
    @State private var open = false
    @State private var height: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                if recap.outcome == "failed" { Icon(.warn).frame(width: 20, height: 20).padding(.trailing, 10) }
                Text(recap.title).face(.heading).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
                Button(action: close) { Icon(.close).frame(width: 20, height: 20).foregroundStyle(Theme.soft).frame(width: 48, height: 48).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Close recap")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) { facts }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 20).onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
            }.frame(maxHeight: min(height, 316)).scrollBounceBehavior(.basedOnSize)
        }
        .padding(.leading, 20).padding(.top, 4).padding(.bottom, 20).framed()
    }

    @ViewBuilder private var facts: some View {
        if let question = recap.question {
            Text(question).face(.body).padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)).inverted()
        }
        if let tests = recap.tests, let tested = recap.tested {
            Text(tested.prefix(1).uppercased() + tested.dropFirst() + (tests.editsAfter ? ". Files were changed after that" : "")).face(.medium, weight: tests.result == "failed" ? 600 : 400)
            Text(tests.command).face(.mono).foregroundStyle(Theme.soft).lineLimit(1)
        }
        if let changed = recap.changed {
            let short = open || recap.files.count <= 4 ? recap.files : Array(recap.files.prefix(3))
            Text(changed).face(.medium).padding(.top, 4)
            ForEach(Array(short.enumerated()), id: \.offset) { Text($1).face(.mono).foregroundStyle(Theme.soft).lineLimit(1).truncationMode(.head) }
            if short.count < recap.files.count {
                Button { withAnimation(Theme.ease) { open = true } } label: { Text("Show \(recap.files.count - short.count) more").face(.label).underline().frame(minHeight: 44).contentShape(Rectangle()) }.buttonStyle(.plain)
            }
        } else { Text("No files changed with Claude’s editing tools").face(.medium).foregroundStyle(Theme.soft) }
        if recap.agents > 0 {
            Text(recap.agents == 1 ? "It also used an agent. Files that agent changed aren’t listed here." : "It also used \(recap.agents) agents. Files they changed aren’t listed here.").face(.small).foregroundStyle(Theme.soft)
        }
    }
}

private struct Log: View {
    @Environment(AppModel.self) private var model
    let id: String, session: Session?
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var atEnd = true

    var body: some View {
        let talk = model.talk, queue = session?.queue ?? []
        // For a moment a prompt can be both on its way and waiting on the Mac. Show it once.
        let waiting = model.unsent.filter { entry in (entry.session == id || (entry.session == nil && id == AppModel.new)) && !queue.contains { $0.id == entry.id } }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if talk.rows.isEmpty, waiting.isEmpty, queue.isEmpty {
                    Text(model.loading ? "Loading messages" : "Messages will appear here.").face(.body).foregroundStyle(Theme.soft).frame(maxWidth: .infinity)
                }
                ForEach(talk.rows) { Row(line: $0).equatable() }
                ForEach(queue) { QueuedBubble(id: id, prompt: $0) }
                ForEach(waiting) { UnsentBubble(entry: $0) }
                if let error = session?.error {
                    Fault(text: error)
                }
                if session?.status == .working, !talk.isWriting {
                    HStack(spacing: 12) { StatusMark(status: .working); Text("Claude is working").face(.medium).foregroundStyle(Theme.soft) }
                }
            }.padding(.horizontal, 20).padding(.vertical, 16)
        }
        .defaultScrollAnchor(.bottom)
        .scrollPosition($position)
        .scrollDismissesKeyboard(.interactively)
        .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY >= $0.contentSize.height - 60 } action: { _, now in atEnd = now }
        // Follow the end, unless the person has scrolled up to read. Their own prompt always shows.
        .onChange(of: talk.rows.last) { if atEnd { position.scrollTo(edge: .bottom) } }
        .onChange(of: session?.status) { if atEnd { position.scrollTo(edge: .bottom) } }
        .onChange(of: waiting.count + queue.count) { old, new in if new > old || atEnd { position.scrollTo(edge: .bottom) } }
    }
}

private struct Row: View, Equatable {
    let line: Line
    var body: some View {
        switch line {
        case .me(_, let text): Bubble { Text(text).face(.body).textSelection(.enabled) }
        case .claude(_, let blocks): Blocks(blocks: blocks).textSelection(.enabled)
        case .step(_, let tool, let text, let result, let failed): Step(tool: tool, text: text, result: result, failed: failed)
        case .note(_, let text): Text(text).face(.medium).foregroundStyle(Theme.soft).multilineTextAlignment(.center).frame(maxWidth: .infinity)
        }
    }
}

private struct Bubble<Content: View>: View {
    var faded = false
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .foregroundStyle(Theme.ink).padding(.horizontal, 16).padding(.vertical, 12)
            // One that hasn't reached Claude yet is only an outline.
            .background {
                let shape = UnevenRoundedRectangle(topLeadingRadius: Theme.outer, bottomLeadingRadius: Theme.outer, bottomTrailingRadius: 6, topTrailingRadius: Theme.outer, style: .continuous)
                if faded { shape.strokeBorder(Theme.soft, style: StrokeStyle(lineWidth: 1, dash: [4, 4])) } else { shape.fill(Theme.high) }
            }
            .padding(.leading, 48).frame(maxWidth: .infinity, alignment: .trailing)
    }
}

private struct UnsentBubble: View {
    @Environment(AppModel.self) private var model
    let entry: Unsent
    var body: some View {
        Bubble(faded: true) {
            if !entry.text.isEmpty { Text(entry.text).face(.body) }
            FileNames(names: entry.files?.map(\.name) ?? [])
            Text(entry.failed.map { "Not sent. \($0)" } ?? (model.online ? sending : "Will send when your Mac is back")).face(.small).foregroundStyle(Theme.soft)
            if entry.failed != nil {
                HStack(spacing: 8) {
                    Pill(text: "Try again", tone: .plain) { model.retry(entry.id) }
                    Pill(text: "Remove", tone: .plain) { model.discard(entry.id) }
                }.padding(.top, 8)
            }
        }
    }
    private var sending: String {
        guard let files = entry.files, files.count > 1, let index = files.firstIndex(where: { !$0.sent }) else { return "Sending" }
        return "Sending file \(index + 1) of \(files.count)"
    }
}

private struct FileNames: View {
    let names: [String]
    var body: some View {
        ForEach(Array(names.enumerated()), id: \.offset) { _, name in
            HStack(spacing: 8) { Icon(.page).frame(width: 18, height: 18); Text(name).face(.medium).lineLimit(1).truncationMode(.middle) }.padding(.vertical, 2)
        }
    }
}

/// Waits on the Mac, so it goes out even if this phone is off.
private struct QueuedBubble: View {
    @Environment(AppModel.self) private var model
    let id: String, prompt: Queued
    var body: some View {
        Bubble(faded: true) {
            if !prompt.text.isEmpty { Text(prompt.text).face(.body) }
            FileNames(names: prompt.files)
            Text(prompt.held ?? "Waiting for Claude to finish").face(.small).foregroundStyle(Theme.soft)
            HStack(spacing: 8) {
                Pill(text: "Send now", tone: .plain) { model.sendNow(id, prompt.id) }
                Pill(text: "Remove", tone: .plain) { model.unqueue(id, prompt.id) }
            }.padding(.top, 8)
        }
    }
}

private struct Step: View {
    let tool: String, text: String, result: String?, failed: Bool
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(Theme.ease) { open.toggle() } } label: {
                HStack(spacing: 8) {
                    if failed { Icon(.warn).frame(width: 16, height: 16) }
                    Text(failed ? "\(tool) failed" : tool).face(.medium, weight: 500).lineLimit(1).layoutPriority(1)
                    Text(text.replacingOccurrences(of: "\n", with: " ")).face(.medium).foregroundStyle(Theme.soft).lineLimit(1)
                    Spacer(minLength: 0)
                    Icon(.down).frame(width: 14, height: 14).foregroundStyle(Theme.soft).rotationEffect(.degrees(open ? 180 : 0))
                }.frame(minHeight: 32).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityHint(open ? "Hides details" : "Shows details")
            if open {
                Text(text + (result.map { $0.isEmpty ? "" : "\n\n" + $0 } ?? "")).face(.mono).textSelection(.enabled)
                    .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.low, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            }
        }
    }
}

// MARK: Markdown

private struct Styled: View {
    let spans: [Span]
    var face = Face.body, weight: Int? = nil
    @ScaledMetric(relativeTo: .body) private var scale = 1.0

    var body: some View {
        Text(spans.reduce(into: AttributedString()) { whole, span in
            var part = AttributedString(span.text)
            if span.code {
                part.font = .system(size: (face == .body ? 14 : 13) * scale, design: .monospaced)
                part.backgroundColor = Theme.low
            } else if span.bold { part.font = Font(face.font(weight: 600, scale: scale)) }
            if let link = span.link, let url = URL(string: link) { part.link = url; part.foregroundColor = Theme.ink; part.underlineStyle = .single }
            whole += part
        }).face(face, weight: weight)
    }
}

private struct Blocks: View {
    let blocks: [Block]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let spans): Styled(spans: spans)
                case .heading(let spans): Styled(spans: spans, face: .heading).padding(.top, 6).accessibilityAddTraits(.isHeader)
                case .code(let text):
                    ScrollView(.horizontal) { Text(text).face(.mono).fixedSize().padding(.horizontal, 16).padding(.vertical, 12) }
                        .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                        .frame(maxWidth: .infinity, alignment: .leading).background(Theme.low).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                case .point(let marker, let depth, let spans):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(marker).face(.body).foregroundStyle(Theme.soft).frame(minWidth: 16, alignment: .leading)
                        Styled(spans: spans)
                    }.padding(.leading, CGFloat(depth) * 18)
                case .table(let rows): Grid(rows: rows)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Grid: View {
    let rows: [[[Span]]]
    @ScaledMetric(relativeTo: .body) private var scale = 1.0
    var body: some View {
        // Column widths follow the longest cell, within reason.
        let widths = (0..<(rows.map(\.count).max() ?? 0)).map { c in
            min(240, max(64, CGFloat(rows.map { $0.indices.contains(c) ? $0[c].reduce(0) { $0 + $1.text.count } : 0 }.max() ?? 0) * 8 + 20)) * scale
        }
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows.indices, id: \.self) { r in
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(rows[r].indices, id: \.self) { c in Styled(spans: rows[r][c], face: .medium, weight: r == 0 ? 500 : nil).padding(.trailing, 12).frame(width: widths[c], alignment: .leading) }
                    }.padding(.vertical, 6)
                    Theme.line.frame(width: widths.reduce(0, +), height: 1)
                }
            }
        }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }
}

// MARK: Answering Claude

struct AskCard: View {
    @Environment(AppModel.self) private var model
    let approval: Approval
    var showSession = false
    @State private var busy = false
    @State private var answers: [Int: String] = [:]
    @State private var height: CGFloat = 0
    @FocusState private var field: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).face(.heading).accessibilityAddTraits(.isHeader)
            if showSession {
                Button { model.open(approval.sessionId) } label: { Text("\(approval.sessionTitle), \(approval.project)").face(.medium).multilineTextAlignment(.leading) }.buttonStyle(.plain)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let questions = approval.questions {
                        ForEach(questions.indices, id: \.self) { index in
                            let last = index == questions.count - 1
                            QuestionFields(question: questions[index], index: index, last: last, field: $field, onReturn: { if last { sendAnswers() } else { field = index + 1 } }) { answers[index] = $0 }
                        }
                    } else {
                        Text(approval.detail).face(.mono).foregroundStyle(Theme.ink).textSelection(.enabled).padding(.horizontal, 16).padding(.vertical, 12)
                            .frame(maxWidth: .infinity, alignment: .leading).background(Theme.high, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
                    }
                }.onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
            }
            .frame(maxHeight: min(height, 300)).scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
            HStack(spacing: 8) {
                Pill(text: approval.questions == nil ? "Deny" : "Skip", tone: .plain, wide: true) { reply(false) }.disabled(busy)
                if approval.questions != nil { Pill(text: "Send answer", tone: .main, wide: true, action: sendAnswers).disabled(!ready) }
                else { Pill(text: "Allow once", tone: .main, wide: true) { reply(true) }.disabled(busy) }
            }
        }
        .padding(20).background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.outer, style: .continuous)).inverted()
    }

    private var title: String {
        if approval.questions != nil { return "Claude has a question" }
        switch approval.tool {
        case "ExitPlanMode": return "Claude has a plan ready"
        case "Bash": return "Run this command on your Mac?"
        default: return "Allow \(approval.tool)?"
        }
    }

    private var ready: Bool { !busy && approval.questions?.indices.allSatisfy { answers[$0]?.isEmpty == false } == true }
    private func sendAnswers() {
        guard ready, let questions = approval.questions else { return }
        reply(true, Dictionary(questions.indices.map { (questions[$0].text, answers[$0] ?? "") }) { $1 })
    }
    private func reply(_ allow: Bool, _ given: [String: String]? = nil) {
        busy = true
        UINotificationFeedbackGenerator().notificationOccurred(allow ? .success : .warning)
        Task { if await !model.answer(approval, allow: allow, answers: given) { busy = false } }
    }
}

private struct QuestionFields: View {
    let question: Question, index: Int, last: Bool
    let field: FocusState<Int?>.Binding, onReturn: () -> Void, onAnswer: (String) -> Void
    @State private var picked: Set<String> = []
    @State private var own = ""

    var body: some View {
        Text(question.text).face(.body, weight: 500)
        ForEach(question.choices, id: \.label) { choice in
            let on = picked.contains(choice.label)
            Button {
                if !question.many { picked = [choice.label] } else if on { picked.remove(choice.label) } else { picked.insert(choice.label) }
                own = ""
                report()
            } label: {
                HStack(spacing: 16) {
                    Tick(on: on, square: question.many)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(choice.label).face(.body).foregroundStyle(Theme.ink)
                        if let more = choice.description { Text(more).face(.small).foregroundStyle(Theme.soft) }
                    }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                }.padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 56)
                    .background(Theme.high, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(on ? .isSelected : [])
        }
        TextField("", text: $own, prompt: Text("Something else").foregroundStyle(Theme.soft), axis: .vertical).face(.body).foregroundStyle(Theme.ink)
            .padding(.horizontal, 16).padding(.vertical, 12).background(Theme.high, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            .accessibilityLabel("Your own answer").lineLimit(1...5).focused(field, equals: index).submitLabel(last ? .send : .next)
            .onChange(of: own) { before, now in
                // In a field that grows, the return key types a new line instead of sending.
                if now.count == before.count + 1, now.filter(\.isNewline).count > before.filter(\.isNewline).count { own = before; return onReturn() }
                if !own.allSatisfy(\.isWhitespace) { picked = [] }; report() }
    }

    private func report() {
        let mine = own.trimmingCharacters(in: .whitespacesAndNewlines)
        onAnswer(mine.isEmpty ? question.choices.map(\.label).filter(picked.contains).joined(separator: ", ") : mine)
    }
}

private struct Composer: View {
    @Environment(AppModel.self) private var model
    let id: String, session: Session?
    @FocusState private var writing: Bool
    @State private var usage = false

    var body: some View {
        // No text field where nothing can be sent.
        if let session, session.mode != .direct { MoveHere(session: session).id(session.move) } else { box }
    }

    private var box: some View {
        let text = model.typed[id] ?? "", skills = session == nil ? [] : model.setup?.matches(text) ?? [], blank = text.allSatisfy(\.isWhitespace) && model.attached[id]?.isEmpty != false
        let working = session?.status == .working || session?.status == .needsYou
        // Sending again with nothing typed pushes the first waiting prompt through, as in Claude Code.
        let push = blank ? session?.queue.first : nil
        return VStack(alignment: .leading, spacing: 8) {
            if !skills.isEmpty { Skills(found: skills) { name in
                let isUsage = Setup.isUsage(name)
                model.typed[id] = Setup.replace(slashIn: text, with: isUsage ? "" : name + " ")
                if isUsage { showUsage() } else { writing = true }
            }.transition(.opacity) }
            else if let hint { Text(hint).face(.small).foregroundStyle(Theme.soft).padding(.horizontal, 12) }
            if session?.canBackground == true {
                Button { model.background(id) } label: {
                    HStack(spacing: 8) { Icon(.below).frame(width: 20, height: 20); Text("Run in background").face(.label) }
                        .padding(.leading, 16).padding(.trailing, 20).frame(minHeight: 48)
                }.buttonStyle(Pressable(tone: .plain)).transition(.opacity)
            }
            AttachStrip(key: id)
            VStack(spacing: 0) {
                TextField("", text: Binding { model.typed[id] ?? "" } set: { model.typed[id] = $0 }, prompt: Text(working ? "Queue a prompt" : session != nil && model.setup?.commands.isEmpty == false ? "Ask Claude, or type / for skills" : "Ask Claude").foregroundStyle(Theme.soft), axis: .vertical)
                    .lineLimit(1...7).face(.body).padding(.init(top: 10, leading: 10, bottom: 10, trailing: 10)).frame(minHeight: 44).accessibilityLabel("Prompt").focused($writing)
                HStack(spacing: 6) {
                    if session != nil { AttachButton(key: id) }
                    SetupChips(setup: session == nil ? nil : model.setup, agents: model.agents, onAgent: { model.ask(agent: $0); writing = true }) { await model.change($0) }
                    // With nothing to send, stopping is the only thing left to do, so it takes the main place and leaves the room to the choices.
                    let only = working && blank && push == nil
                    if working { SquareButton(icon: Icon(.stop), label: "Stop Claude", tone: only ? .main : .quiet) { model.stop(id) }.transition(.opacity) }
                    if !only { SquareButton(icon: Icon(.send), label: push != nil ? "Send waiting prompt now" : working ? "Queue prompt" : "Send prompt", tone: .main) {
                        if let push { return model.sendNow(id, push.id) }
                        model.typed[id] = nil
                        if Setup.isUsage(text) { return showUsage() }
                        model.send(session: id, text)
                    }.disabled(session == nil || (blank && push == nil)).keyboardShortcut(.return, modifiers: .command).transition(.opacity) }
                }
            }
            .padding(6).framed()
            .animation(Theme.ease, value: session?.status)
            .animation(.easeOut(duration: 0.2), value: model.setup == nil)
        }.animation(.easeOut(duration: 0.2), value: model.attached[id]).animation(.easeOut(duration: 0.2), value: model.fileProblem[id]).animation(.easeOut(duration: 0.2), value: session?.canBackground).padding(.init(top: 4, leading: 12, bottom: 10, trailing: 12))
        .sheet(isPresented: $usage) { UsageSheet(session: id) }
    }

    private func showUsage() { writing = false; usage = true }

    private var hint: String? {
        guard let session else { return id == AppModel.new ? "Starting on your Mac" : model.mac == nil ? nil : "This session was closed on your Mac." }
        if session.closed { return "This session is closed on your Mac. Your prompt opens it again, in the same conversation." }
        if session.move == .pending { return "This session moves to your phone when Claude finishes this turn. Prompts wait until then. Stop moves it now." }
        return nil
    }
}

/// For a session that's open on the Mac outside Promptaway. Its messages arrive live, but to prompt it, it has to move here.
private struct MoveHere: View {
    @Environment(AppModel.self) private var model
    let session: Session
    @State private var busy = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(session.note ?? "This session can’t be prompted from your phone right now.").face(.medium).foregroundStyle(Theme.soft)
            switch session.move {
            case .ready: Pill(text: "Continue on this phone", tone: .main, wide: true) { move(true) }.disabled(busy)
            case .busy:
                if session.status == .waitingAtMac { Text("Claude is waiting for an answer on your Mac. Moving now drops that request.").face(.medium).foregroundStyle(Theme.soft) }
                else { Pill(text: "Continue here when Claude finishes", tone: .main, wide: true) { move(false) }.disabled(busy) }
                Pill(text: "Stop Claude and continue now", wide: true) { move(true) }.disabled(busy)
            default: EmptyView()
            }
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading).framed().padding(.init(top: 4, leading: 12, bottom: 10, trailing: 12))
    }

    private func move(_ now: Bool) { busy = true; Task { if await !model.move(session.id, now: now) { busy = false } } }
}
