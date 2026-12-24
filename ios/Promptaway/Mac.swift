import SwiftUI

/// At the top of the list while a trip is on, so nobody forgets it. It's started from the bar at the bottom.
struct AwayNote: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let away = model.mac?.away, away.on {
            Button { model.showsMac = true } label: {
                HStack(spacing: 16) {
                    MacFigure(lid: model.mac?.lidClosed == true ? 0 : MacFigure.open, lit: model.online ? 1 : 0, phone: false).frame(width: 64)
                        // Closed, it lies low in the room that's kept for its lid.
                        .offset(y: model.mac?.lidClosed == true ? -14 : 0)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Away mode is on").face(.body, weight: 500)
                        Text(line(away)).face(.medium).foregroundStyle(Theme.soft).lineLimit(2).multilineTextAlignment(.leading)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Icon(.next).frame(width: 18, height: 18).foregroundStyle(Theme.soft)
                }
                .foregroundStyle(Theme.ink).padding(.leading, 12).padding(.trailing, 16).padding(.vertical, 12).frame(minHeight: 68).framed().contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityHint("Away mode and how hard your Mac is working")
        }
    }

    private func line(_ away: Away) -> String {
        if !away.ready { return "Getting your Mac ready" }
        if away.steps.contains(where: { $0.state != .done }) { return "Something needs a look" }
        return model.mac?.lidClosed == true ? "Your Mac is closed and working" : "You can close your Mac"
    }
}

/// Away mode and the Mac's health, in one place.
struct MacSheet: View {
    @Environment(AppModel.self) private var model
    @State private var health: Health?
    @State private var asking = false
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(model.mac?.macName ?? "Your Mac").face(.title).accessibilityAddTraits(.isHeader)
                if let away = model.mac?.away { card(away) }
                Text("How hard it’s working").face(.heading).padding(.top, 16).accessibilityAddTraits(.isHeader)
                if let health = health ?? model.demoHealth { HealthView(health: health) }
                else { Text(model.online ? "Measuring" : "Your Mac can’t be reached right now.").face(.body).foregroundStyle(Theme.soft) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.init(top: 32, leading: 20, bottom: 24, trailing: 20))
        }
        .scrollBounceBehavior(.basedOnSize).foregroundStyle(Theme.ink)
        .task {
            // Nothing announces how busy a processor is, so ask, but only while someone looks.
            while !Task.isCancelled {
                if let now = await model.health() { health = now }
                try? await Task.sleep(for: .seconds(4))
            }
        }
        .alert("End away mode?", isPresented: $asking) {
            Button("Cancel", role: .cancel) {}
            Button("End it", role: .destructive) { set(false) }
        } message: { Text("Your Mac’s lid is closed, so it goes to sleep and Claude stops. This phone can’t reach it until someone opens it.") }
        .presentationDetents([.large]).presentationDragIndicator(.visible).presentationBackground(Theme.surface).presentationCornerRadius(28)
    }

    private func set(_ on: Bool) {
        busy = true; problem = nil
        Task { problem = await model.setAway(on); busy = false }
    }

    private func card(_ away: Away) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            // The lid here is as open as the real one.
            MacFigure(lid: model.mac?.lidClosed == true ? 0 : MacFigure.open, lit: model.online ? 1 : 0, phone: false).frame(maxWidth: 200).frame(maxWidth: .infinity).animation(.easeInOut(duration: 0.7), value: model.mac?.lidClosed)
            VStack(alignment: .leading, spacing: 4) {
                Text(away.on ? "Away mode is on" : "Away mode").face(.heading)
                Text(away.on ? "It ends when you open the lid and unlock your Mac. Don’t put a working Mac in a closed bag: it can get very hot."
                     : "Claude keeps working with the lid closed, also on battery. Your Mac saves power and joins this iPhone’s hotspot. You’ll be told when you can close it.")
                    .face(.medium).foregroundStyle(Theme.soft)
            }
            ForEach(away.steps) { step in
                HStack(alignment: .top, spacing: 12) {
                    Group {
                        switch step.state {
                        case .doing: ProgressView().controlSize(.small)
                        case .done: Icon(.check)
                        case .failed, .setup: Icon(.warn)
                        }
                    }.frame(width: 20, height: 20).frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(step.title).face(.body, weight: 500)
                        Text(step.text).face(.medium).foregroundStyle(Theme.soft)
                    }
                }.accessibilityElement(children: .combine)
            }
            if let problem { Fault(text: problem) }
            Pill(text: away.on ? "End away mode" : "Start away mode", tone: away.on ? .plain : .main, wide: true) {
                if away.on, model.mac?.lidClosed == true { asking = true } else { set(!away.on) }
            }.disabled(busy || !model.online)
        }.modifier(Card())
    }
}

struct HealthView: View {
    let health: Health
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 24) {
                meter("Processor", "\(health.cpu)%", Double(health.cpu) / 100, high: health.cpu >= 90, "Highest: \(health.peakCpu)%")
                meter("Memory", "\(health.memory)%", Double(health.memory) / 100, high: health.memory >= 90 || health.pressure >= 4,
                      "\(Self.size(health.memoryUsed)) of \(Self.size(health.memoryTotal)). Highest: \(health.peakMemory)%")
                meter("Temperature", health.temperature.map { "\($0) °C" } ?? "Not known", Double(health.temperature ?? 0) / 110, high: (health.temperature ?? 0) >= 95 || health.heat >= 2,
                      health.heat >= 2 ? "macOS is slowing your Mac down to cool it" : health.peakTemperature.map { "Highest: \($0) °C, in the hottest part of the chip" } ?? "This Mac doesn’t say how hot its chip is")
            }.modifier(Card())
            programs("Uses the processor most", health.busiest.map { ($0.name, "\($0.cpu)%") })
            programs("Uses memory most", health.largest.map { ($0.name, Self.size($0.memory)) })
        }
    }

    static func size(_ bytes: Double) -> String { String(format: "%.1f GB", bytes / 1_073_741_824) }

    private func meter(_ name: String, _ value: String, _ share: Double, high: Bool, _ text: String) -> some View { Meter(name: name, value: value, share: share, high: high, detail: text) }

    @ViewBuilder private func programs(_ title: String, _ rows: [(name: String, value: String)]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).face(.medium).foregroundStyle(Theme.soft)
                ForEach(rows.indices, id: \.self) { index in
                    HStack(spacing: 16) {
                        Text(rows[index].name).face(.medium).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                        Text(rows[index].value).face(.medium).monospacedDigit().foregroundStyle(Theme.soft)
                    }.accessibilityElement(children: .combine)
                }
            }.modifier(Card())
        }
    }
}
