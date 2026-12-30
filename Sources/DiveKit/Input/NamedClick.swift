import AppKit
import ApplicationServices

/// A click on a control Holo knows by its name and has not seen yet: after `open_app`, `go_to_url` or a click that opens something, in the
/// same reply. Hover waits for the control, then makes the click Holo would have made on a new screenshot, with every check of a click.
/// Never a guess: without one control of that exact name in the window in front, nothing is clicked and Holo looks.
enum NamedClick {
    static let name = "click_named"

    static let schema = HoloTools.tool(
        name,
        "Click a control that is not on this screenshot yet, by its exact name: in the same turn, right after a call that brings it up "
            + "(open_app, go_to_url, a click that opens a menu, a window or a page). It is waited for, and clicked only if exactly one control has that name. "
            + "Only for a name you are sure of, from the user's words or because this app always shows it. For what is on the screenshot, use click.",
        ["name": ["type": "string", "description": "The words written on the control, exactly, in the language of the app"]], ["name"])

    /// Beside the request: said in the system prompt or in the tool alone, Holo never uses it.
    static let hint =
        "When the user names several controls to go through (a menu then its item, a page then a tab then a button), do them in one turn: click the first, "
        + "then call click_named for each of the next ones, in order, with the user's words. Do not wait to see them."

    enum Found: Sendable {
        case one(AXElement)
        /// Why there is nothing to click, for Holo, and whether waiting could change it.
        case not(String, waits: Bool)
        /// The app shows no control to Accessibility.
        case blind
    }

    /// Seconds to wait for the control once the screen is still: an app that starts or a page that loads, or only the window in front.
    static func patience(_ navigated: Bool) -> Double { navigated ? 3 : 1 }
    /// The same for an app that shows nothing: many never will.
    static let blindPatience = 0.5
    /// The same for a control that was there before the last action, which may be about to take it away.
    static let stayPatience = 0.7

    /// A click with an effect is decided on a screen Holo has seen.
    static func needsLook(_ name: String) -> Bool { ActionGate.mayMatter(name) }

    static let boxes: Set<String> = ["AXCheckBox", "AXSwitch", "AXToggle"]

    /// The one control with this name. `controls`: all those of the window, also off the screen. `shown`: the part of the window on the display.
    static func pick(_ name: String, among controls: [AXElement], shown: CGRect) -> Found {
        let said = trimmed(name)
        let same = controls.filter { !$0.isSecure && AXTarget.exactLabel(said, trimmed($0.name)) }
        // A row and the link that fills it are one target: the inner one.
        let distinct = same.enumerated().filter { i, outer in
            !same.enumerated().contains { j, inner in
                i != j && outer.frame.insetBy(dx: -1, dy: -1).contains(inner.frame) && (outer.frame != inner.frame || j < i)
            }
        }.map(\.element)
        guard let control = distinct.first else { return .not("no control named “\(said)” showed up in the window in front.", waits: true) }
        guard distinct.count == 1 else { return .not("\(distinct.count) controls are named “\(said)”.", waits: true) }
        guard control.enabled else { return .not("“\(said)” is disabled.", waits: true) }
        guard !boxes.contains(control.role), control.subrole != "AXSwitch" else {
            return .not("“\(said)” is a box or a switch: read its state first.", waits: false)
        }
        guard shown.contains(aim(control)) else { return .not("“\(said)” is out of view.", waits: true) }
        return .one(control)
    }

    /// "Export…" is said "Export".
    private static func trimmed(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ".…"))
            .trimmingCharacters(in: .whitespaces)
    }

    /// Seconds to read a window. AT-SPI is asked for one thing at a time, and is slower.
    #if os(macOS)
        static let budget = 0.6
    #else
        static let budget = 1.5
    #endif

    /// Looks for it in what is in front in an app. What covers the control, or hides it in a scrolled page, answers the hit test instead.
    static func find(_ name: String, pid: pid_t, display: CGRect) -> Found {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let window = AXRead.node(app, kAXFocusedWindowAttribute) else { return .blind }
        let menu = openMenu(app, window: window), front = menu ?? window
        guard let place = AXTarget.read(front)?.frame else { return .blind }
        let started = ProcessInfo.processInfo.systemUptime
        let controls = AXTarget.controls(pid: pid, around: CGPoint(x: place.midX, y: place.midY), maxNodes: 6000, budget: budget, inWindow: front)
        guard !controls.isEmpty else {
            let cut = ProcessInfo.processInfo.systemUptime - started >= budget
            return cut ? .not("there is too much in this window to look for a name.", waits: false) : .blind
        }
        let found = pick(name, among: controls, shown: menu == nil ? place.intersection(display) : display)
        guard case .one(let control) = found else { return found }
        #if !os(macOS)
            // A menu there is a window of its own, and the app answers for the one under it.
            if menu != nil { return AXTarget.appBelow(aim(control)) == pid ? found : .not("something covers “\(trimmed(name))”.", waits: true) }
        #endif
        guard let there = AXTarget.element(at: aim(control)), there.pid == pid,
            CFEqual(there.ref, control.ref) || AXTarget.exactLabel(trimmed(name), trimmed(there.name))
        else { return .not("something covers “\(trimmed(name))”.", waits: true) }
        return found
    }

    /// Whether it is still where it was found.
    static func stays(_ control: AXElement) -> Bool { AXTarget.read(control.ref)?.frame == control.frame }

    /// The menu that is open: the names in it are the ones that were just brought up. On a Mac it is in no window. Elsewhere it is under its
    /// title, in the menu bar of the window, and the lines of a closed one have no place.
    private static func openMenu(_ app: AXUIElement, window: AXUIElement) -> AXUIElement? {
        func children(_ e: AXUIElement) -> [AXUIElement] { AXRead.attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
        func role(_ e: AXUIElement) -> String { AXRead.string(e, kAXRoleAttribute) }
        #if os(macOS)
            func menu(in e: AXUIElement) -> AXUIElement? { children(e).first { role($0) == "AXMenu" } }
            if let bar = AXRead.node(app, "AXMenuBar"), let open = children(bar).first(where: { AXRead.attr($0, "AXSelected") as? Bool == true }) {
                return menu(in: open)
            }
            return menu(in: app)
        #else
            var level = [window], bar: AXUIElement?
            for _ in 0..<4 where bar == nil && !level.isEmpty {
                level = level.flatMap { children($0).prefix(8) }
                bar = level.first { role($0) == "AXMenuBar" }
            }
            func shows(_ line: AXUIElement) -> Bool {
                guard ["AXMenu", "AXMenuItem"].contains(role(line)), let place = AXTarget.read(line)?.frame else { return false }
                return place.width > 1 && place.height > 1
            }
            return bar.map(children)?.first { children($0).contains(where: shows) }
        #endif
    }

    /// Where to click: the words of a line of a menu or a list, which are at its start. On the way to its middle the pointer can touch the next
    /// title of the menu bar, which opens that menu instead.
    static func aim(_ control: AXElement) -> CGPoint {
        let box = control.frame
        guard ["AXMenuItem", "AXRow", "AXCell"].contains(control.role) else { return control.center }
        return CGPoint(x: box.minX + min(box.width / 2, box.height * 2), y: box.midY)
    }

    /// The click Holo would have made on a screenshot with the control on it.
    static func click(_ call: HoloClient.ToolCall, on control: AXElement, frame: Frame) -> HoloClient.ToolCall? {
        var element = control.name
        #if !os(macOS)
            if control.role == "AXMenuItem" { element += " menu item" }  // not the name of what the app says is there (`find`)
        #endif
        guard let (x, y) = frame.grid(aim(control)),
            let arguments = try? JSONSerialization.data(withJSONObject: ["element": element, "x": x, "y": y], options: .sortedKeys)
        else { return nil }
        return .init(id: call.id, name: "click", arguments: String(decoding: arguments, as: UTF8.self))
    }
}
