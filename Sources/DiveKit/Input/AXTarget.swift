import AppKit
import ApplicationServices

/// The control under a click, read through Accessibility.
///
/// A label can suggest a correction within a single window. The caller must bind
/// the destination and check it again after pointer travel or user confirmation.
public struct AXElement: @unchecked Sendable, CustomStringConvertible {
    public let ref: AXUIElement
    public let role: String
    public let subrole: String
    /// What the control is called (title, description, value of a label, placeholder…).
    public let name: String
    /// Global points, top-left origin (Accessibility's own space, the same as CGEvent's).
    public let frame: CGRect
    public let pid: pid_t
    public let enabled: Bool
    public let actions: [String]

    public var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
    public var isText: Bool { AXTarget.textRoles.contains(role) }
    public var isSecure: Bool {
        [role, subrole].contains { $0.localizedCaseInsensitiveContains("secure") || $0.localizedCaseInsensitiveContains("password") }
    }
    public var pressable: Bool { actions.contains(kAXPressAction as String) }
    /// A control: a button, link, field… or anything a page made clickable (a list row is often a group that
    /// can be pressed).
    public var actionable: Bool { AXTarget.actionRoles.contains(role) || isText || (pressable && AXTarget.clickableRoles.contains(role)) }
    /// "button “Start New Game”", for logs and for Holo.
    public var description: String {
        let kind = AXTarget.kind(role: role, subrole: subrole)
        return name.isEmpty ? kind : "\(kind) “\(name.count > 60 ? String(name.prefix(60)) + "…" : name)”"
    }
}

public enum AXTarget {
    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"]
    static let actionRoles: Set<String> = [
        "AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXMenuItem", "AXMenuBarItem", "AXMenuButton", "AXPopUpButton",
        "AXDisclosureTriangle", "AXTab", "AXCell", "AXRow", "AXSlider", "AXIncrementor", "AXColorWell", "AXDockItem",
        "AXSwitch", "AXToggle",
    ]
    /// Containers that count as controls when they can be pressed (web rows and cards with a click handler).
    static let clickableRoles: Set<String> = ["AXGroup", "AXStaticText", "AXImage", "AXListItem", "AXGenericElement"]
    /// Seconds an app may take to answer one Accessibility request while walking a tree.
    static let timeout: Float = 0.12
    /// The hit test under a click can cross processes (a web page's content runs apart): a busy Mac gets longer.
    static let hitTimeout: Float = 0.3

    static func kind(role: String, subrole: String) -> String {
        if subrole == "AXSwitch" || role == "AXSwitch" { return "switch" }
        if subrole == "AXTabButton" { return "tab" }
        if subrole == "AXSearchField" { return "search field" }
        switch role {
        case "AXButton", "AXMenuButton", "AXPopUpButton": return "button"
        case "AXLink": return "link"
        case "AXCheckBox": return "checkbox"
        case "AXRadioButton": return "option"
        case "AXMenuItem", "AXMenuBarItem": return "menu item"
        case "AXTextField", "AXComboBox": return "field"
        case "AXTextArea": return "text area"
        case "AXSearchField": return "search field"
        case "AXCell", "AXRow": return "row"
        case "AXStaticText": return "text"
        case "AXImage": return "image"
        case "AXDockItem": return "Dock item"
        default: return role.hasPrefix("AX") ? String(role.dropFirst(2)).lowercased() : role
        }
    }

    // MARK: reading

    /// The element at a global point: the app's own answer when `pid` is given (it answers even when another
    /// window covers the point), else whatever is on top there. Raised to the control it belongs to (the
    /// label inside a button is the button).
    public static func element(at p: CGPoint, pid: pid_t? = nil) -> AXElement? {
        let root = pid.map { AXUIElementCreateApplication($0) } ?? AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(root, hitTimeout)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(root, Float(p.x), Float(p.y), &hit) == .success, let hit else { return nil }
        AXUIElementSetMessagingTimeout(hit, hitTimeout)
        var owner: pid_t = 0
        AXUIElementGetPid(hit, &owner)
        // Hover's own overlays (the orb, the companion) are not what Holo aims at: the app beneath them answers.
        if pid == nil, owner == ProcessInfo.processInfo.processIdentifier {
            guard let below = appBelow(p) else { return nil }
            return element(at: p, pid: below)
        }
        return control(from: hit)
    }

    /// The process whose control is at a point.
    static func owner(at p: CGPoint) -> pid_t? {
        let root = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(root, hitTimeout)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(root, Float(p.x), Float(p.y), &hit) == .success, let hit else { return nil }
        return AXRead.pid(hit)
    }

    /// The app that owns the topmost window at a point, other than Hover.
    static func appBelow(_ p: CGPoint) -> pid_t? {
        let own = ProcessInfo.processInfo.processIdentifier
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list {
            guard let owner = w[kCGWindowOwnerPID as String] as? Int32, owner != own,
                (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.05, let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0).contains(p)
            else { continue }
            return owner
        }
        return nil
    }

    /// `e` or the nearest ancestor that is a control (at most 5 levels up); `e` itself when none is.
    static func control(from e: AXUIElement) -> AXElement? {
        guard let first = read(e) else { return nil }
        if first.actionable { return first.role == "AXImage" && first.name.isEmpty ? button(around: first, e) ?? first : first }
        var node = e
        for _ in 0..<5 {
            guard let parent: AXUIElement = attribute(node, kAXParentAttribute) else { break }
            guard let r = read(parent) else { break }
            if ["AXWindow", "AXApplication", "AXWebArea", "AXScrollArea"].contains(r.role) { break }
            if r.actionable { return r.name.isEmpty && !first.name.isEmpty ? r.renamed(first.name) : r }
            node = parent
        }
        return first
    }

    /// The icon button that holds a drawing without a name: in a bar of icons, the button has the name and the drawing is under the pointer.
    private static func button(around drawing: AXElement, _ e: AXUIElement) -> AXElement? {
        var node = e
        for _ in 0..<3 {
            guard let parent: AXUIElement = attribute(node, kAXParentAttribute), let r = read(parent) else { return nil }
            if isIcon(r) { return holds(r, drawing) ? r : nil }
            if r.actionable { return nil }
            node = parent
        }
        return nil
    }

    static func holds(_ button: AXElement, _ drawing: AXElement) -> Bool {
        button.pid == drawing.pid && !drawing.frame.isEmpty && button.frame.insetBy(dx: -2, dy: -2).contains(drawing.frame)
    }

    /// One read of what matters, in a single round trip to the app.
    static func read(_ e: AXUIElement) -> AXElement? {
        let names =
            [
                kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute,
                kAXPlaceholderValueAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXEnabledAttribute,
            ] as [CFString]
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(e, names as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &values) == .success,
            let list = values as? [Any], list.count == names.count
        else { return nil }
        func string(_ i: Int) -> String {
            guard let s = list[i] as? String else { return "" }
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let role = AXRead.role(string(0), of: e)
        guard !role.isEmpty else { return nil }
        let subrole = string(1)
        var point = CGPoint.zero, size = CGSize.zero
        if CFGetTypeID(list[6] as CFTypeRef) == AXValueGetTypeID() { AXValueGetValue(list[6] as! AXValue, .cgPoint, &point) }
        if CFGetTypeID(list[7] as CFTypeRef) == AXValueGetTypeID() { AXValueGetValue(list[7] as! AXValue, .cgSize, &size) }
        let enabled = (list[8] as? Bool) ?? true
        // A field's value is what was typed in it, not its name; a password is never read.
        let isField = textRoles.contains(role)
        var name = [string(2), string(3)].first { !$0.isEmpty } ?? ""
        if name.isEmpty, !isField, subrole != "AXSecureTextField" { name = string(4) }
        if name.isEmpty { name = string(5) }
        var actions: CFArray?
        AXUIElementCopyActionNames(e, &actions)
        let canPress = ((actions as? [String]) ?? []).contains(kAXPressAction as String)
        if name.isEmpty, actionRoles.contains(role) || (canPress && clickableRoles.contains(role)) { name = childText(e) }
        var pid: pid_t = 0
        AXUIElementGetPid(e, &pid)
        if (role + subrole).range(of: "secure|password", options: [.regularExpression, .caseInsensitive]) != nil { name = "" }
        return AXElement(
            ref: e, role: role, subrole: subrole, name: String(name.prefix(200)), frame: CGRect(origin: point, size: size),
            pid: pid, enabled: enabled, actions: (actions as? [String]) ?? [])
    }

    /// The text inside a control without a name of its own (a web link, a cell): its first few labels.
    static func childText(_ e: AXUIElement, depth: Int = 2) -> String {
        guard depth > 0, let children: [AXUIElement] = attribute(e, kAXChildrenAttribute) else { return "" }
        var parts: [String] = []
        for c in children.prefix(6) {
            AXUIElementSetMessagingTimeout(c, timeout)
            let role: String = attribute(c, kAXRoleAttribute) ?? ""
            if role == "AXStaticText", let v: String = attribute(c, kAXValueAttribute) {
                parts.append(v)
            } else if let t: String = attribute(c, kAXTitleAttribute), !t.isEmpty {
                parts.append(t)
            } else if let d: String = attribute(c, kAXDescriptionAttribute), !d.isEmpty {
                parts.append(d)
            } else {
                let inner = childText(c, depth: depth - 1); if !inner.isEmpty { parts.append(inner) }
            }
            if parts.joined(separator: " ").count > 80 { break }
        }
        return parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func attribute<T>(_ e: AXUIElement, _ name: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success, let v else { return nil }
        return v as? T
    }

    /// The window an element sits in.
    static func window(of e: AXUIElement) -> AXUIElement? { attribute(e, kAXWindowAttribute) ?? attribute(e, kAXTopLevelUIElementAttribute) }

    /// Every named control of a window (or of the app's windows), closest to `near` first, within a node and
    /// time budget so a huge page cannot hold the click up.
    public static func controls(
        pid: pid_t, around near: CGPoint, within radius: CGFloat = 320,
        maxNodes: Int = 3000, budget: TimeInterval = 0.08, inWindow: AXUIElement? = nil
    ) -> [AXElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        var roots: [AXUIElement] = []
        if let inWindow { roots = [inWindow] } else if let windows: [AXUIElement] = attribute(app, kAXWindowsAttribute) { roots = windows }
        if roots.isEmpty, let w: AXUIElement = attribute(app, kAXFocusedWindowAttribute) { roots = [w] }
        let deadline = ProcessInfo.processInfo.systemUptime + budget
        var stack = roots.reversed() as [AXUIElement]
        var found: [AXElement] = []
        var seen = 0
        while let node = stack.popLast(), seen < maxNodes, ProcessInfo.processInfo.systemUptime < deadline {
            seen += 1
            AXUIElementSetMessagingTimeout(node, timeout)
            guard let r = read(node) else { continue }
            if r.isSecure { continue }
            // Off this area: a container whose frame is known and far away is not walked.
            let far = inWindow == nil && r.frame.width > 0 && r.frame.height > 0 && !r.frame.insetBy(dx: -radius, dy: -radius).contains(near)
            if far && r.role != "AXWindow" { continue }
            if r.actionable, !r.name.isEmpty || r.isText, r.frame.width > 1, r.frame.height > 1 { found.append(r) }
            if let children: [AXUIElement] = attribute(node, kAXChildrenAttribute) { stack.append(contentsOf: children.reversed()) }
        }
        // A truncated search cannot prove that a nearby name is unique.
        if inWindow != nil, !stack.isEmpty { return [] }
        return found.sorted { hypot($0.center.x - near.x, $0.center.y - near.y) < hypot($1.center.x - near.x, $1.center.y - near.y) }
    }

    // MARK: matching

    static let filler: Set<String> = [
        "the", "a", "an", "of", "in", "on", "at", "to", "for", "and", "or", "with", "by", "from", "this", "that", "its", "button",
        "link", "icon", "field", "tab", "menu", "item", "option", "checkbox", "toggle", "switch", "label",
        "text", "row", "cell", "element", "control", "area", "zone", "top", "bottom", "left", "right", "corner", "page",
        "window", "dialog", "panel", "bar", "toolbar", "sidebar", "next", "near", "blue", "red", "green", "grey", "gray", "white",
        "black", "purple", "primary", "secondary", "main", "small", "large", "big", "first", "second", "upper", "lower", "header",
    ]

    static func words(_ s: String) -> [String] {
        s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 2 || Int($0) != nil }
    }

    /// How well a control's name fits Holo's description of its target, 0…1: the share of the name's words
    /// the description uses ("Start New Game" in "Start New Game button in the dialog" is 1; "Cancel" is 0).
    public static func match(description: String, name: String) -> Double {
        let named = words(name).filter { !filler.contains($0) }
        guard !named.isEmpty else { return 0 }
        let said = Set(words(description))
        return Double(named.filter { said.contains($0) }.count) / Double(named.count)
    }

    // MARK: the click

    public struct Resolution: Sendable {
        public enum Kind: String, Sendable { case confirmed, snapped, ambiguous, mismatch, unnamed, none }
        public var kind: Kind
        /// The control that takes the click (the one at the point, or the one snapped to).
        public var element: AXElement?
        /// What was at Holo's point, when it was not the control that takes the click.
        public var under: AXElement?
        public var ms: Double
    }

    /// The control a click at `p` should land on, given Holo's description of it.
    public static func resolve(point p: CGPoint, described: String, pid: pid_t? = nil) -> Resolution {
        let t0 = ProcessInfo.processInfo.systemUptime
        func ms() -> Double { (ProcessInfo.processInfo.systemUptime - t0) * 1000 }
        // Right after a page changed, WebKit rebuilds its tree and a hit test can fail once.
        var first = element(at: p, pid: pid)
        if first == nil, pid != nil { usleep(40_000); first = element(at: p, pid: pid) }
        guard var hit = first else { return Resolution(kind: .none, ms: ms()) }
        if hit.actionable {
            if exactLabel(described, hit.name) { return Resolution(kind: .confirmed, element: hit, ms: ms()) }
            // A control without a name (an icon button): Holo aimed at it, pixels decide.
            if hit.name.isEmpty { return Resolution(kind: .unnamed, element: hit, ms: ms()) }
        }
        // A correction must stay in the same window and be unambiguous. Distance alone
        // cannot break ties, and word overlap cannot distinguish "Next" from "Previous".
        if !hit.isSecure, pid == nil || pid == hit.pid, !described.isEmpty,
            let window = hit.role == "AXWindow" ? hit.ref : window(of: hit.ref)
        {
            let hits = controls(pid: hit.pid, around: p, within: 220, inWindow: window).filter {
                $0.pid == hit.pid && !$0.isSecure && exactLabel(described, $0.name)
            }
            if hits.count == 1, let best = hits.first, best.enabled,
                hypot(best.center.x - p.x, best.center.y - p.y) <= 220,
                !hit.actionable || best.role == hit.role,
                let owner = self.window(of: best.ref), CFEqual(owner, window),
                !CFEqual(hit.ref, best.ref)
            {
                return Resolution(kind: .snapped, element: best, under: hit, ms: ms())
            }
            if !hits.isEmpty { return Resolution(kind: .ambiguous, element: hit, ms: ms()) }
        }
        // Chrome answers a first question about a place from memory, which can be the map under a bar of icons: by now it knows.
        if let now = element(at: p, pid: pid), now.pid == hit.pid { hit = now }
        if hit.actionable, exactLabel(described, hit.name) { return Resolution(kind: .confirmed, element: hit, ms: ms()) }
        if let best = numbered(near: hit, at: p, described: described) ?? iconNamed(near: hit, at: p, described: described) {
            return Resolution(kind: .snapped, element: best, under: hit, ms: ms())
        }
        return Resolution(kind: hit.actionable ? .mismatch : .unnamed, element: hit, ms: ms())
    }

    // MARK: small numbers

    static let cell: CGFloat = 64, reach: CGFloat = 70

    /// A day of a small calendar or a page number is about 24 points wide, and Holo can land on the one next to it. When its
    /// description has one number and the control at `p` has another, the click goes to the only neighbour with that number.
    /// A control that has the number, or none, keeps the click.
    static func numbered(near hit: AXElement, at p: CGPoint, described: String) -> AXElement? {
        guard let n = number(in: described), let other = number(in: hit.name), other != n, !hit.isSecure else { return nil }
        // The grid around the point: the first element that holds a few cells each way.
        let around = CGRect(x: p.x - cell, y: p.y - cell / 2, width: 2 * cell, height: cell)
        return pick(n, among: group(around: hit, at: p, within: reach) { $0.contains(around) }, at: p)
    }

    /// The controls around `hit`: those of its first container that `holds` enough of them, up to `reach` from `p`. Empty when the
    /// search is cut short, which cannot prove that a control is the only one of its kind.
    static func group(around hit: AXElement, at p: CGPoint, within reach: CGFloat, holds: (CGRect) -> Bool) -> [AXElement] {
        var grid = hit.ref
        for _ in 0..<8 {
            guard let parent: AXUIElement = attribute(grid, kAXParentAttribute), let r = read(parent), !["AXWindow", "AXApplication"].contains(r.role)
            else { break }
            grid = parent
            if holds(r.frame) { break }
        }
        var stack = [grid], found: [AXElement] = [], seen = 0
        let deadline = ProcessInfo.processInfo.systemUptime + 0.08
        while let node = stack.popLast() {
            seen += 1
            guard seen < 500, ProcessInfo.processInfo.systemUptime < deadline else { return [] }
            AXUIElementSetMessagingTimeout(node, timeout)
            guard let r = read(node), r.pid == hit.pid else { continue }
            if !r.frame.isEmpty, !r.frame.insetBy(dx: -reach, dy: -reach).contains(p) { continue }
            if r.actionable { found.append(r) }
            if let children: [AXUIElement] = attribute(node, kAXChildrenAttribute) { stack.append(contentsOf: children) }
        }
        return found
    }

    /// The only small control within reach that is called by the number `n`: the button rather than the table cell around it.
    static func pick(_ n: Int, among controls: [AXElement], at p: CGPoint) -> AXElement? {
        let named = controls.filter {
            !$0.isSecure && !$0.isText && $0.frame.width > 1 && $0.frame.height > 1 && $0.frame.width <= cell && $0.frame.height <= cell
                && hypot($0.center.x - p.x, $0.center.y - p.y) <= reach && number(in: $0.name) == n
        }
        let inner = named.filter { outer in !named.contains { $0.frame != outer.frame && outer.frame.contains($0.frame) } }
        guard let first = inner.first, inner.allSatisfy({ $0.frame == first.frame }) else { return nil }
        let best = inner.first { $0.role == "AXButton" } ?? first
        return best.enabled ? best : nil
    }

    // MARK: bars of icons

    /// An icon has no words on the screen, and Holo can press the one next to the icon it describes ("Elevation icon in the left
    /// sidebar" on "Extract contents"). When the names of a bar's icons tell them apart, the click goes to the one that was described.
    static func iconNamed(near hit: AXElement, at p: CGPoint, described: String) -> AXElement? {
        guard isIcon(hit), !iconWords(described).isEmpty else { return nil }
        let bar = group(around: hit, at: p, within: barReach) { max($0.width / hit.frame.width, $0.height / hit.frame.height) >= 3 }
        return pickIcon(described, instead: hit, among: bar, at: p)
    }

    static let barReach: CGFloat = 220

    static func isIcon(_ e: AXElement) -> Bool {
        e.role == "AXButton" && !e.isSecure && !e.name.isEmpty && e.frame.width > 1 && e.frame.height > 1 && e.frame.width <= cell && e.frame.height <= cell
    }

    /// The only icon in line with `hit`, of its size, whose name has a word of the description. Nil when `hit` has one too.
    static func pickIcon(_ described: String, instead hit: AXElement, among bar: [AXElement], at p: CGPoint) -> AXElement? {
        let said = iconWords(described)
        func fits(_ e: AXElement) -> Bool { !said.isDisjoint(with: words(e.name)) }
        guard !said.isEmpty, isIcon(hit), !fits(hit) else { return nil }
        let named = bar.filter {
            isIcon($0) && abs($0.frame.width - hit.frame.width) <= 6 && abs($0.frame.height - hit.frame.height) <= 6
                && min(abs($0.center.x - hit.center.x), abs($0.center.y - hit.center.y)) <= 4
                && hypot($0.center.x - p.x, $0.center.y - p.y) <= barReach && fits($0)
        }
        guard let best = named.first, named.allSatisfy({ $0.frame == best.frame }), best.enabled else { return nil }
        return best
    }

    /// The words that name an icon in Holo's description, without the place it is in ("in the left sidebar"). None when it is about
    /// closing or deleting: such a click never moves.
    static func iconWords(_ described: String) -> Set<String> {
        let place = #"(?i)\s+(in|on|of|at|from|next to|near|below|above|under|beside|for|to)\s.*$|\(.*?\)"#
        let said = words(described.replacingOccurrences(of: place, with: " ", options: .regularExpression))
        guard Set(said).isDisjoint(with: ["close", "dismiss", "cancel", "delete", "remove", "clear", "trash", "discard", "send", "buy", "pay"]) else {
            return []
        }
        return Set(said.filter { $0.count >= 4 && Int($0) == nil && !filler.contains($0) })
    }

    /// The day or page number in a name ("17", "17, Thursday", "Day 17 in the mini calendar"). Nil when it has none, several, only
    /// a time, a price or a year, or a number that stands for another place ("the day after 16").
    static func number(in text: String) -> Int? {
        let digits = #"(?<![\p{L}\d€$£])(?<!\d[:.,/-])(\d{1,2})(?:st|nd|rd|th|er|e|ème)?(?![\p{L}\d]|[:.,/-]\d|\s?[%€$£]|\s?[aApP]\.?[mM]\b)"#
        guard text.range(of: #"(?i)\b(after|before|next to|beside|below|above|under)\s+(the\s+)?(day\s+|number\s+)?\d"#, options: .regularExpression) == nil,
            let regex = try? NSRegularExpression(pattern: digits)
        else { return nil }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        let found = matches.compactMap { Range($0.range(at: 1), in: text).flatMap { Int(text[$0]) } }
        return Set(found).count == 1 ? found.first : nil
    }

    /// The share of Holo's words (other than "button", "the"…) that the name holds.
    public static func covers(description: String, name: String) -> Double {
        let said = Set(words(description).filter { !filler.contains($0) })
        guard !said.isEmpty else { return 0 }
        let named = Set(words(name))
        return Double(said.filter { named.contains($0) }.count) / Double(said.count)
    }

    static func exactLabel(_ description: String, _ name: String) -> Bool {
        func clean(_ text: String) -> String {
            text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let said = clean(description), label = clean(name)
        guard label.count >= 2 else { return false }
        if said == label { return true }
        return ["button", "checkbox", "field", "tab", "link"].contains {
            said == "\($0) \(label)" || said == "\(label) \($0)"
        }
    }

    // MARK: acting without the pointer

    /// Presses a button, link, checkbox… through Accessibility. `wait`: how long the app has to answer, in seconds. It answers once its
    /// button has moved, which takes longer than finding it.
    static func press(_ e: AXElement, wait: Float? = nil) -> Pressed {
        guard e.enabled, e.pressable else { return .refused }
        if let wait { AXUIElementSetMessagingTimeout(e.ref, wait) }
        return Pressed(AXUIElementPerformAction(e.ref, kAXPressAction as CFString))
    }

    /// What macOS says of a press. An app too slow to answer has often taken it (the = of Calculator): only the errors that come before
    /// any press say that there was none.
    enum Pressed: Sendable {
        case done, unconfirmed, refused

        init(_ code: AXError) {
            switch code {
            case .success: self = .done
            case .actionUnsupported, .notImplemented, .apiDisabled, .illegalArgument: self = .refused
            default: self = .unconfirmed
            }
        }
    }

    /// Puts the keyboard focus in a field (never a password field).
    @discardableResult
    public static func focus(_ e: AXElement) -> Bool {
        guard e.isText, !e.isSecure else { return false }
        return AXUIElementSetAttributeValue(e.ref, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
    }

    /// Web views build their Accessibility tree on the first request, and it is empty for about a second: asked
    /// once when a task starts (off the critical path), so the tree is there by the first click.
    public static func warm(_ pid: pid_t) {
        expose(pid)
        DispatchQueue.global(qos: .userInitiated).async {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, timeout)
            var stack: [(AXUIElement, Int)] = ((attribute(app, kAXWindowsAttribute) as [AXUIElement]?) ?? []).map { ($0, 0) }
            var seen = 0
            while let (node, depth) = stack.popLast(), seen < 400 {
                seen += 1
                AXUIElementSetMessagingTimeout(node, timeout)
                guard depth < 8, let children: [AXUIElement] = attribute(node, kAXChildrenAttribute) else { continue }
                stack.append(contentsOf: children.prefix(20).map { ($0, depth + 1) })
            }
        }
    }

    /// Chrome and Electron apps expose their pages to Accessibility only when asked; asked once per process.
    /// Electron has an attribute for it. Chrome refuses that one and starts when the application's role is read: the
    /// basic mode, unlike AXEnhancedUserInterface, which turns on full screen reader support (`chromePages`). An app with
    /// Chromium inside (Spotify) knows only that last one.
    struct Exposure {
        let at = ProcessInfo.processInfo.systemUptime
        var enhanced = false
        /// Each request and its AXError code, for the log: "manual=-25205 role=0".
        var codes = ""
        /// Until then an unreadable page may only be late.
        var ready: TimeInterval { at + (enhanced ? 3.5 : 1.5) }
    }
    nonisolated(unsafe) private static var exposed: [pid_t: Exposure] = [:]
    private static let exposedLock = NSLock()
    static func exposure(_ pid: pid_t) -> Exposure? { exposedLock.withLock { exposed[pid] } }

    public static func expose(_ pid: pid_t) {
        let first = exposedLock.withLock { () -> Bool in
            guard exposed[pid] == nil else { return false }
            exposed[pid] = Exposure()
            return true
        }
        guard first else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        let manual = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var codes = "manual=\(manual.rawValue)", enhanced = false
        let how = Preferences.chromePages
        let running = NSRunningApplication(processIdentifier: pid), browser = running?.localizedName.map(Browser.isBrowser) ?? false
        if how == "enhanced" && browser || how != "off" && !browser && WebShell.of(running) == .embedded {
            enhanced = true
            codes += " enhanced=\(AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue).rawValue)"
        } else if how != "off" {
            var role: CFTypeRef?
            codes += " role=\(AXUIElementCopyAttributeValue(app, kAXRoleAttribute as CFString, &role).rawValue)"
        }
        exposedLock.withLock {
            exposed[pid]?.codes = codes; exposed[pid]?.enhanced = enhanced
        }
    }
}

extension AXElement {
    func renamed(_ name: String) -> AXElement {
        AXElement(ref: ref, role: role, subrole: subrole, name: name, frame: frame, pid: pid, enabled: enabled, actions: actions)
    }
}
