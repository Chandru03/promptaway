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
            UsageView(usage: usage, problem: problem, looking: looking) { tries += 1 }.padding(.init(top: 28, leading: 20, bottom: 24, trailing: 20))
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
        VStack(alignment: .leading, spacing: 14) {
            Text("Plan usage").face(.title).accessibilityAddTraits(.isHeader)
            if let usage {
                if let note = usage.note {
                    Text(note).face(.body).foregroundStyle(Theme.soft)
                    if !looking { Pill(text: "Try again", action: retry) }
                }
                if !usage.limits.isEmpty { VStack(spacing: 18) { ForEach(usage.limits.indices, id: \.self) { Bar(limit: usage.limits[$0]) } }.modifier(Card()) }
                contributing(usage)
                if !usage.account.isEmpty {
                    title("Account")
                    VStack(spacing: 10) {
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
        }.frame(maxWidth: .infinity, alignment: .leading).animation(Theme.bouncy, value: weekly).animation(.easeOut(duration: 0.2), value: usage)
    }

    @ViewBuilder private func contributing(_ usage: Usage) -> some View {
        if usage.day != nil || usage.week != nil {
            let period = weekly ? usage.week : usage.day
            VStack(alignment: .leading, spacing: 0) {
                title("What’s using it")
                Text("Approximate, and only sessions on this Mac. Shares overlap.").face(.small).foregroundStyle(Theme.soft)
            }
            HStack(spacing: 3) { choice("Last day", !weekly) { weekly = false }; choice("Last week", weekly) { weekly = true } }
            if let period, !(period.tips.isEmpty && period.groups.isEmpty) {
                if !period.tips.isEmpty { VStack(spacing: 14) { ForEach(period.tips.indices, id: \.self) { row(period.tips[$0]) } }.modifier(Card()) }
                ForEach(period.groups, id: \.name) { group in
                    title(group.name)
                    VStack(spacing: 10) { ForEach(group.items.indices, id: \.self) { row(group.items[$0]) } }.modifier(Card())
                }
            } else { Text("Nothing stands out in this period.").face(.body).foregroundStyle(Theme.soft) }
        } else if looking { Text("Looking at what’s using it").face(.medium).foregroundStyle(Theme.soft) }
    }

    private func title(_ text: String) -> some View { Text(text).face(.group).foregroundStyle(Theme.soft).padding(.top, 4).accessibilityAddTraits(.isHeader) }

    private func row(_ share: Usage.Share) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(share.name).face(.medium)
                if !share.detail.isEmpty { Text(share.detail).face(.small).foregroundStyle(Theme.soft) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text("\(Int(share.percent.rounded()))%").face(.medium, weight: 600).monospacedDigit()
        }.accessibilityElement(children: .combine)
    }

    private func choice(_ name: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name).face(.medium, weight: on ? 600 : 500).frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(on ? Theme.onDusk : Theme.ink)
                .background(on ? Theme.dusk : Theme.low, in: RoundedRectangle(cornerRadius: on ? 20 : 10, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct Bar: View {
    let limit: Usage.Limit
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(limit.name).face(.body, weight: 600).frame(maxWidth: .infinity, alignment: .leading)
                Text("\(Int(limit.percent.rounded()))%").face(.body, weight: 600).monospacedDigit().foregroundStyle(limit.high ? Theme.bad : Theme.ink)
            }
            GeometryReader { box in
                Capsule().fill(Theme.high)
                Capsule().fill(limit.high ? Theme.bad : Theme.dusk).frame(width: limit.percent <= 0 ? 0 : max(8, box.size.width * min(1, limit.percent / 100)))
            }.frame(height: 8)
            if let resets = limit.resetsAt { Text(Self.when(Date(timeIntervalSince1970: resets))).face(.small).foregroundStyle(Theme.soft) }
        }.accessibilityElement(children: .combine)
    }
    /// In the phone's own time zone and format.
    static func when(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) || date.timeIntervalSinceNow < 6 * 3600 { return "Resets at \(time)" }
        return "Resets \(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) at \(time)"
    }
}

private struct Card: ViewModifier {
    func body(content: Content) -> some View { content.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Theme.low, in: RoundedRectangle(cornerRadius: 20, style: .continuous)) }
}
