import AppKit
import SwiftUI

/// The Hover menu as a page of Settings. It reads the menu itself, so both always hold the same lines.
struct MenuPage: View {
    @ObservedObject var model: SetupModel
    @Environment(\.palette) private var p

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PageTitle(title: nil, lead: "Everything in the Hover menu, at the top left of your screen.")
                ForEach(Array(groups.enumerated()), id: \.offset) { _, items in
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                            if i > 0 { Rectangle().fill(p.hairline).frame(height: 1) }
                            MenuRow(model: model, item: item)
                        }
                    }
                    .panel()
                }
            }
            .padding(.horizontal, 48).padding(.top, 8).padding(.bottom, 32)
        }
    }

    /// The lines between two separators, without those every Mac app has and the one that opens this window.
    private var groups: [[NSMenuItem]] {
        let left: Set<Selector> = [
            #selector(NSApplication.orderFrontStandardAboutPanel(_:)), #selector(NSApplication.hide(_:)),
            #selector(NSApplication.terminate(_:)), #selector(AppDelegate.openSettings),
        ]
        return model.menu.split(whereSeparator: \.isSeparatorItem)
            .map { $0.filter { item in !(item.action.map(left.contains) ?? false) } }
            .filter { !$0.isEmpty }
    }
}

/// A line of the menu: a switch, a button that opens its submenu, or a button that does it.
private struct MenuRow: View {
    @ObservedObject var model: SetupModel
    let item: NSMenuItem
    @Environment(\.palette) private var p
    @State private var under = NSView()

    private static let switches: Set<Selector> = [
        #selector(AppDelegate.toggleRecording), #selector(AppDelegate.toggleBackground), #selector(AppDelegate.toggleLiveCaptions),
    ]
    /// Submenus where one line is chosen: the button says which.
    private static let choices: Set<Selector> = [
        #selector(AppDelegate.setSpeechEngine(_:)), #selector(AppDelegate.setSpokenInput(_:)),
    ]

    var body: some View {
        HStack(spacing: 14) {
            Text(item.title).font(SetupTheme.sans(13.5)).foregroundStyle(p.ink)
            Spacer()
            if let submenu = item.submenu {
                Button {
                    submenu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: under)
                } label: {
                    HStack(spacing: 7) {
                        Text(chosen(in: submenu) ?? "Show").lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(p.soft)
                    }
                }
                .buttonStyle(QuietButton())
                .background(Place(view: under))
                .accessibilityLabel(item.title)
                .accessibilityValue(chosen(in: submenu) ?? "")
            } else if let action = item.action, Self.switches.contains(action) {
                Toggle(item.title, isOn: Binding(get: { item.state == .on }, set: { _ in send() }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(p.accent)
            } else {
                Button(opens ? "Open" : "Run", action: send).buttonStyle(QuietButton()).accessibilityLabel(item.title)
            }
        }
        .padding(.horizontal, 16).frame(height: 48)
    }

    /// It shows something first; the others act at once.
    private var opens: Bool { item.title.hasSuffix("…") || item.action == #selector(AppDelegate.openBar) }

    private func chosen(in menu: NSMenu) -> String? {
        menu.items.first { $0.state == .on && ($0.action.map(Self.choices.contains) ?? false) }?.title
    }

    private func send() {
        guard let action = item.action else { return }
        NSApp.sendAction(action, to: item.target, from: item)
        model.objectWillChange.send()  // a switch goes back when the user cancels
    }
}

/// Where a button is, for the menu that opens under it.
private struct Place: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ view: NSView, context: Context) {}
}
