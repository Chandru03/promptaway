import SwiftUI

/// A little window pane that's lit for what the picture shows, as in Promptaway's icon.
private struct Pane: View {
    let lit: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 2.5, style: .continuous)
        shape.fill(lit ? Deck.lamp : .clear).overlay(shape.strokeBorder(lit ? Deck.lamp : Deck.soft, lineWidth: 1.3)).frame(width: 11, height: 9)
    }
}

/// Whole screen, VS Code or Chrome. 48 points to touch, a little less to look at.
struct SourceSwitch: View {
    let picker: WindowPicker
    var body: some View {
        HStack(spacing: 0) {
            choice("Screen", "Whole screen", picker.view.window == 0) { picker.whole() }
            ForEach(picker.apps ?? []) { app in choice(app.name, app.name, picker.view.window != 0 && picker.view.app == app.id) { picker.tap(app.id) } }
        }
        .padding(.horizontal, 2)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Deck.plate).strokeBorder(Deck.edge).padding(.vertical, 4))
        .fixedSize()
    }
    private func choice(_ name: String, _ label: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Buzz.key(); action() } label: {
            HStack(spacing: 7) { Pane(lit: on); Text(name).font(Deck.font(13.5)).foregroundStyle(on ? Deck.onMod : Deck.ink).lineLimit(1) }
                .padding(.horizontal, 11).frame(height: 36).background(on ? Deck.modOn : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .frame(height: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain).animation(.easeOut(duration: 0.2), value: on).accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Which window is shown. Tapping it lists the app's others.
struct WindowName: View {
    let picker: WindowPicker
    var body: some View {
        let now = picker.view, more = (picker.apps?.first { $0.id == now.app }?.windows.count ?? 0) > 1
        if now.window != 0 {
            Button { Buzz.key(); picker.tap(now.app) } label: {
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(now.title).font(Deck.font(14)).foregroundStyle(Deck.ink).lineLimit(1)
                        if !now.detail.isEmpty { Text(now.detail).font(Deck.font(12, 400)).foregroundStyle(Deck.soft).lineLimit(1) }
                    }
                    if more { GlyphIcon(.show).frame(width: 18, height: 18).rotationEffect(.degrees(180)).foregroundStyle(Deck.soft) }
                }.padding(.horizontal, 8).frame(height: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(!more).accessibilityLabel("Showing \(now.title)" + (more ? ". Choose another window" : ""))
        }
    }
}

/// An app's windows, over the controls.
struct WindowList: View {
    let picker: WindowPicker
    @State private var height: CGFloat = 0
    var body: some View {
        ZStack(alignment: .bottom) {
            if let app = picker.list {
                Color.black.opacity(0.5).ignoresSafeArea().onTapGesture { picker.closeList() }.transition(.opacity)
                    .accessibilityLabel("Close the list").accessibilityAddTraits(.isButton)
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(app.name) windows").font(Deck.font(18, 600)).foregroundStyle(Deck.ink).padding(.init(top: 10, leading: 12, bottom: 8, trailing: 12)).accessibilityAddTraits(.isHeader)
                    ScrollView {
                        VStack(spacing: 0) { ForEach(app.windows) { row($0) } }.onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
                    }.frame(maxHeight: min(height, 340)).scrollBounceBehavior(.basedOnSize)
                }
                .padding(8).background(Deck.top, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Deck.padEdge))
                .frame(maxWidth: 520).padding(12).transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityAction(.escape) { picker.closeList() }
            }
        }.animation(Theme.ease, value: picker.list?.id)
    }
    private func row(_ window: MacWindow) -> some View {
        let on = window.id == picker.view.window
        return Button { Buzz.key(); picker.choose(window) } label: {
            HStack(spacing: 14) {
                Pane(lit: on)
                VStack(alignment: .leading, spacing: 0) {
                    Text(window.title).font(Deck.font(16)).foregroundStyle(Deck.ink).lineLimit(1)
                    if !window.detail.isEmpty { Text(window.detail).font(Deck.font(13, 400)).foregroundStyle(Deck.soft).lineLimit(1) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if let state = on ? "Showing" : window.state { Text(state).font(Deck.font(13, 400)).foregroundStyle(Deck.soft).lineLimit(1) }
            }.padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 60)
        }.buttonStyle(Lit(back: on ? Deck.key : .clear, corner: 12)).accessibilityElement(children: .combine).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Over the picture: that something is opening, or why the window can't be seen and what to do about it.
struct WindowStatus: View {
    let picker: WindowPicker
    @State private var slow = false
    var body: some View {
        ZStack {
            if let problem = picker.view.problem {
                VStack(spacing: 14) {
                    Text(problem).font(Deck.font(17)).foregroundStyle(Deck.ink).multilineTextAlignment(.center)
                    HStack(spacing: 8) {
                        if picker.view.again { button("Show it again", main: true) { picker.again() } } else { button("Other windows", main: true) { picker.tap(picker.view.app) } }
                        button("Whole screen", main: false) { picker.whole() }
                    }
                }.padding(20).frame(maxWidth: 460).frame(maxWidth: .infinity, maxHeight: .infinity).background(Deck.bottom.opacity(0.86)).contentShape(Rectangle())
            }
            if slow, let opening = picker.opening {
                Text("Opening \(opening)").font(Deck.font(14, 400)).foregroundStyle(Deck.ink).lineLimit(1).padding(.horizontal, 16).padding(.vertical, 9)
                    .background(Deck.top.opacity(0.92), in: RoundedRectangle(cornerRadius: 14, style: .continuous)).frame(maxWidth: 420).padding(12)
                    .frame(maxHeight: .infinity, alignment: .bottom).transition(.opacity).allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.2), value: slow)
        // A window that opens at once needs no message.
        .task(id: picker.opening) { slow = false; if picker.opening != nil, (try? await Task.sleep(for: .milliseconds(300))) != nil { slow = true } }
    }
    private func button(_ text: String, main: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(text).font(Deck.font(15)).padding(.horizontal, 20).frame(minHeight: 48) }.buttonStyle(Lit(back: main ? Deck.lamp : Deck.key, front: main ? Deck.onLamp : Deck.ink, corner: 14))
    }
}
