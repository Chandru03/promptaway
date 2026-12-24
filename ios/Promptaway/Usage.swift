import SwiftUI

/// The plan's limits, like the window `/usage` opens on the Mac. The limits come first, and what used them a few seconds later.
struct UsageSheet: View {
    @Environment(AppModel.self) private var model
    let session: String?
    @State private var usage: Usage?
    @State private var problem: String?
    @State private var looking = true
    @State private var tries = 0

    var body: some View {
        ScrollView {
            UsageView(usage: usage, problem: problem, looking: looking) { tries += 1 }.padding(.init(top: 32, leading: 20, bottom: 24, trailing: 20))
        }
        .scrollBounceBehavior(.basedOnSize).foregroundStyle(Theme.ink)
        .task(id: tries) {
            problem = nil; looking = true
            switch await model.usage(session, details: false) {
            case .success(let quick): if usage == nil { usage = quick }
            case .failure(let trouble): problem = trouble.text; looking = false; return
            }
            // The limits are already on screen, so a failure here only leaves out the rest.
            if case .success(let full) = await model.usage(session, details: true) { usage = full }
            if !Task.isCancelled { looking = false }
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible).presentationBackground(Theme.surface).presentationCornerRadius(28)
    }
}

struct UsageView: View {
    let usage: Usage?, problem: String?, looking: Bool, retry: () -> Void
    @State private var weekly = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Plan usage").face(.title).accessibilityAddTraits(.isHeader)
            if let usage {
                if let note = usage.note {
                    Text(note).face(.body).foregroundStyle(Theme.soft)
                    if !looking { Pill(text: "Try again", action: retry) }
                }
                if !usage.limits.isEmpty { VStack(spacing: 24) { ForEach(usage.limits.indices, id: \.self) { bar(usage.limits[$0]) } }.modifier(Card()) }
                contributing(usage)
                if !usage.account.isEmpty {
                    title("Account")
                    VStack(spacing: 12) {
                        ForEach(usage.account, id: \.name) { fact in
                            HStack(alignment: .firstTextBaseline, spacing: 16) {
                                Text(fact.name).face(.medium).foregroundStyle(Theme.soft)
                                Text(fact.value).face(.medium).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .trailing)
                            }.accessibilityElement(children: .combine)
                        }
                    }.modifier(Card())
                }
            } else if let problem {
                Text(problem).face(.body).foregroundStyle(Theme.soft)
                Pill(text: "Try again", action: retry)
            } else { Text("Asking Claude on your Mac").face(.body).foregroundStyle(Theme.soft) }
        }.frame(maxWidth: .infinity, alignment: .leading).animation(Theme.ease, value: weekly).animation(.easeOut(duration: 0.2), value: usage)
    }

    @ViewBuilder private func contributing(_ usage: Usage) -> some View {
        if usage.day != nil || usage.week != nil {
            let period = weekly ? usage.week : usage.day
            VStack(alignment: .leading, spacing: 0) {
                title("What’s using it")
                Text("Approximate, and only sessions on this Mac. Shares overlap.").face(.small).foregroundStyle(Theme.soft)
            }
            Segments(options: [(false, "Last day"), (true, "Last week")], chosen: weekly) { weekly = $0 }
            if let period, !(period.tips.isEmpty && period.groups.isEmpty) {
                if !period.tips.isEmpty { VStack(spacing: 16) { ForEach(period.tips.indices, id: \.self) { row(period.tips[$0]) } }.modifier(Card()) }
                ForEach(period.groups, id: \.name) { group in
                    title(group.name)
                    VStack(spacing: 12) { ForEach(group.items.indices, id: \.self) { row(group.items[$0]) } }.modifier(Card())
                }
            } else { Text("Nothing stands out in this period.").face(.body).foregroundStyle(Theme.soft) }
        } else if looking { Text("Looking at what’s using it").face(.medium).foregroundStyle(Theme.soft) }
    }

    private func title(_ text: String) -> some View { Text(text).face(.heading).padding(.top, 12).accessibilityAddTraits(.isHeader) }

    private func row(_ share: Usage.Share) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(share.name).face(.medium)
                if !share.detail.isEmpty { Text(share.detail).face(.small).foregroundStyle(Theme.soft) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text("\(Int(share.percent.rounded()))%").face(.medium, weight: 500).monospacedDigit()
        }.accessibilityElement(children: .combine)
    }

    private func bar(_ limit: Usage.Limit) -> some View {
        Meter(name: limit.name, value: "\(Int(limit.percent.rounded()))%", share: limit.percent / 100, high: limit.high, detail: limit.resetsAt.map { Self.when(Date(timeIntervalSince1970: $0)) })
    }
    /// In the phone's own time zone and format.
    static func when(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) || date.timeIntervalSinceNow < 6 * 3600 { return "Resets at \(time)" }
        return "Resets \(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) at \(time)"
    }
}

struct Card: ViewModifier {
    func body(content: Content) -> some View { content.padding(20).frame(maxWidth: .infinity, alignment: .leading).framed() }
}
