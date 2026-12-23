import AppKit
import ApplicationServices
import Foundation

/// A list of choices (a page's <select>, a pop-up button) opens as a system menu, over the user's screen. While it is open
/// it takes the keys the user types, and their next click closes it. So in the background it is open for an instant only: once
/// to read the choices, once to pick one.
/// A button can also open a menu that the page draws in its own window: that one stays open, and Holo clicks in it as usual.
/// The app in front and its window, before a menu opens: macOS brings the menu's own window over it.
@MainActor private struct UserWindow {
    let pid: pid_t, target: pid_t, window: AXUIElement

    /// nil when the target is in front, or already on top: nothing to put back.
    init?(besides target: BackgroundTarget) {
        guard let app = NSWorkspace.shared.frontmostApplication?.processIdentifier, app != target.pid else { return nil }
        let root = AXUIElementCreateApplication(app)
        AXUIElementSetMessagingTimeout(root, AXTarget.timeout)
        guard BackgroundTarget.isAbove(app, target.pid), let window = AXRead.node(root, kAXFocusedWindowAttribute) else { return nil }
        self.pid = app; self.target = target.pid; self.window = window
    }
    func backOnTop() {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, BackgroundTarget.isAbove(target, pid) else { return }
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }
}

extension BackgroundTarget {
    /// The first app's front window lies above the other's.
    static func isAbove(_ a: pid_t, _ b: pid_t) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return above(a, b, in: list.filter { ($0[kCGWindowLayer as String] as? Int) == 0 }.compactMap { $0[kCGWindowOwnerPID as String] as? Int32 })
    }
    /// `owners`: whose window each is, from the top.
    static func above(_ a: pid_t, _ b: pid_t, in owners: [pid_t]) -> Bool { owners.first { $0 == a || $0 == b } == a }
}

extension Executor {
    enum Opened { case refused, inPage, menu(AXUIElement, [AXElement]) }

    /// `known`: the list read just before. A write clicks it again, and it need not open for that.
    func readList(_ list: AXElement, known: (element: AXElement, choices: [String]?)?, target: BackgroundTarget) async throws -> String {
        var choices = known.flatMap { CFEqual($0.element.ref, list.ref) ? $0.choices : nil }
        if choices == nil {
            let user = UserWindow(besides: target)
            defer { user?.backOnTop() }
            switch await openMenu(of: list, target: target) {
            case .refused: throw InputError("Could not confirm the background press. Inspect the window before retrying.")
            case .inPage:
                backgroundList = (list, nil)
                return "pressed \(list)"
            case .menu(let menu, let items):
                AXUIElementPerformAction(menu, kAXCancelAction as CFString)
                choices = items.map(\.name)
            }
        }
        backgroundList = (list, choices)
        return "\(list) is a list, which cannot stay open in the background. Its choices: \(Self.shown(choices ?? [])). "
            + "To pick one, call write at the same point with that choice as the text"
    }

    func pick(_ text: String, from list: (element: AXElement, choices: [String]?), target: BackgroundTarget) async throws -> String {
        backgroundList = nil
        guard list.element.pid == target.pid, list.choices != nil else {
            throw InputError("Nothing typed: that is a button, not a field. If it opened a menu in the page, click the choice there.")
        }
        guard !HoloTools.isRisky(text) else { throw InputError("Only the user can pick “\(text.prefix(40))”. Tell them.") }
        let user = UserWindow(besides: target)
        defer { user?.backOnTop() }
        guard case .menu(let menu, let items) = await openMenu(of: list.element, target: target) else {
            throw InputError("The list did not open. Inspect the window.")
        }
        guard let i = Self.choice(text, among: items.map(\.name)), items[i].enabled,
            AXUIElementPerformAction(items[i].ref, kAXPressAction as CFString) == .success
        else {
            AXUIElementPerformAction(menu, kAXCancelAction as CFString)
            throw InputError("“\(text.prefix(60))” is not in the list. Its choices: \(Self.shown(items.map(\.name)))")
        }
        // The menu blinks before it closes. A key of the user's in between can pick another choice: read what it shows.
        for _ in 0..<40 {
            guard target.hasMenuOpen() else { break }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        let now = AXRead.string(list.element.ref, kAXValueAttribute)
        return "picked “\(items[i].name)”" + (now.isEmpty ? "" : "; the list now shows “\(now.prefix(60))”")
    }

    /// Opens the list. A system menu is a window of its own, over the button; the app takes a moment to show it.
    private func openMenu(of list: AXElement, target: BackgroundTarget) async -> Opened {
        guard AXTarget.press(list) else { return .refused }
        var open = false
        for _ in 0..<30 {
            open = open || target.hasMenuOpen()
            for p in open ? [list.center, CGPoint(x: list.center.x, y: list.frame.maxY + 12)] : [] {
                guard let item = AXTarget.element(at: p, pid: target.pid), item.role == "AXMenuItem", let menu = AXRead.node(item.ref, kAXParentAttribute)
                else { continue }
                let items = (AXRead.attr(menu, kAXChildrenAttribute) as? [AXUIElement] ?? []).compactMap(AXTarget.read).filter { !$0.name.isEmpty }
                return .menu(menu, items)
            }
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
        guard open else { return .inPage }
        // A menu that cannot be read must not stay over the user's screen.
        try? await ProcessInput.press(["escape"], to: target)
        return .refused
    }

    nonisolated static func shown(_ names: [String]) -> String {
        names.prefix(40).map { "“\($0)”" }.joined(separator: ", ") + (names.count > 40 ? " and \(names.count - 40) more" : "")
    }

    /// The choice called `text`, else the only one that contains it.
    nonisolated static func choice(_ text: String, among names: [String]) -> Int? {
        let said = Agent.normalize(text), all = names.map(Agent.normalize)
        guard !said.isEmpty else { return nil }
        if let exact = names.firstIndex(of: text) ?? all.firstIndex(of: said) { return exact }
        let near = all.indices.filter { (" " + all[$0] + " ").contains(" " + said + " ") }
        return near.count == 1 ? near[0] : nil
    }
}
