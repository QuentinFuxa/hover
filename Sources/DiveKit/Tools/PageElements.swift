import AppKit
import ApplicationServices

/// The elements of the web page in front (its DOM as Accessibility gives it): links, buttons, fields, headings and texts, also those
/// off the screen. Read without a script in the page, so no browser setting is needed.
struct PageElement: @unchecked Sendable {
    let ref: AXUIElement
    let role: String, name: String
    /// What a field holds, or whether a box is ticked. Never for a password.
    var value: String?
    var url: String?
    var enabled = true

    /// A password field: its content is never read, and Holo does not fill it.
    static let secret = "password"

    var isField: Bool { ["field", "text area", "search field"].contains(role) }

    func line(_ id: Int) -> String {
        "\(id) \(role) “\(name)”" + (value.map { " = “\($0.prefix(120))”" } ?? "") + (enabled ? "" : " (disabled)") + (url.map { " → \($0)" } ?? "")
    }
    func json(_ id: Int) -> [String: Any] {
        ["id": id, "role": role, "name": name, "value": value as Any? ?? NSNull(), "url": url as Any? ?? NSNull(), "enabled": enabled]
    }

    /// Every word of the query is in its role, its name, its value or its address.
    func matches(_ query: String) -> Bool {
        let words = Self.fold(query).split(separator: " ")
        let text = Self.fold([role, name, value ?? "", url ?? ""].joined(separator: " "))
        return words.allSatisfy { text.contains($0) }
    }
    private static func fold(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased() }
}

struct PageElements: Sendable {
    var address: String?
    var title = ""
    var elements: [PageElement] = []
    /// Too long to read whole.
    var cut = false

    static let most = 3000

    /// Nil when the app shows no web page.
    static func read(pid: pid_t, seconds: Double = 8) -> PageElements? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        // A browser builds this view of a page when it is first asked for it: that first time, there is nothing yet.
        for attempt in 0..<5 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.4) }
            if let window = AXRead.node(app, kAXFocusedWindowAttribute), let page = read(window: window, seconds: seconds), !page.elements.isEmpty {
                return page
            }
        }
        return nil
    }

    static func read(window: AXUIElement, seconds: Double) -> PageElements? {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        guard let web = web(in: window, end: end) else { return nil }
        var page = PageElements(
            address: PageTable.address(AXRead.attr(web, kAXURLAttribute) as? URL), title: String(AXRead.string(web, kAXTitleAttribute).prefix(200)))
        page.walk(web, depth: 0, end: end)
        return page
    }

    private static func children(_ e: AXUIElement) -> [AXUIElement] {
        AXUIElementSetMessagingTimeout(e, 0.5)
        return AXRead.attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func web(in window: AXUIElement, end: TimeInterval) -> AXUIElement? {
        var level = [window]
        for _ in 0..<40 where !level.isEmpty {
            var next: [AXUIElement] = []
            for e in level {
                guard ProcessInfo.processInfo.systemUptime < end else { return nil }
                AXUIElementSetMessagingTimeout(e, 0.5)
                let role = AXRead.string(e, kAXRoleAttribute)
                if role == "AXWebArea" { return e }
                if !["AXToolbar", "AXTabGroup", "AXMenuBar"].contains(role) { next += children(e) }
            }
            level = next
        }
        return nil
    }

    private mutating func walk(_ e: AXUIElement, depth: Int, end: TimeInterval) {
        guard depth < 80 else { return }
        guard elements.count < Self.most, ProcessInfo.processInfo.systemUptime < end else { cut = true; return }
        AXUIElementSetMessagingTimeout(e, 0.5)
        guard let found = AXTarget.read(e) else { return }
        let role = found.role
        if role == "AXStaticText" {
            if !found.name.isEmpty { elements.append(PageElement(ref: e, role: "text", name: found.name)) }
            return
        }
        if found.isSecure {
            elements.append(PageElement(ref: e, role: PageElement.secret, name: Self.label(e, found), enabled: found.enabled))
            return
        }
        if role == "AXHeading" {
            let name = found.name.isEmpty ? AXTarget.childText(e, depth: 4) : found.name
            elements.append(PageElement(ref: e, role: "heading", name: name))
            // A heading that is a link leads somewhere: its inside is read too.
            for child in Self.children(e) where AXRead.string(child, kAXRoleAttribute) == "AXLink" { walk(child, depth: depth + 1, end: end) }
            return
        }
        let isControl =
            found.isText
            || [
                "AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXMenuItem", "AXTab",
                "AXSlider", "AXSwitch", "AXToggle",
            ].contains(role)
        guard isControl else {
            for child in Self.children(e) { walk(child, depth: depth + 1, end: end) }
            return
        }
        var element = PageElement(ref: e, role: AXTarget.kind(role: role, subrole: found.subrole), name: Self.label(e, found), enabled: found.enabled)
        switch role {
        case "AXLink": element.url = PageTable.address(AXRead.attr(e, kAXURLAttribute) as? URL)
        case "AXCheckBox", "AXRadioButton", "AXSwitch", "AXToggle":
            element.value = (AXRead.attr(e, kAXValueAttribute) as? NSNumber).map { $0.intValue == 1 ? "on" : $0.intValue == 0 ? "off" : "mixed" }
        default:
            if found.isText || role == "AXPopUpButton" || role == "AXSlider" {
                element.value = AXRead.attr(e, kAXValueAttribute).map { String("\($0)".prefix(2000)) }
            }
        }
        elements.append(element)
    }

    /// Safari names a field by another element, its label.
    private static func label(_ e: AXUIElement, _ found: AXElement) -> String {
        if let title = AXRead.node(e, kAXTitleUIElementAttribute) {
            AXUIElementSetMessagingTimeout(title, 0.5)
            let name = AXTarget.read(title).map { $0.name.isEmpty ? AXTarget.childText(title) : $0.name } ?? ""
            // A label around its field holds the field too, which has the same name.
            let words = name.split(separator: " "), half = words.count / 2
            if words.count > 1, words.count % 2 == 0, words[..<half] == words[half...] { return words[..<half].joined(separator: " ") }
            if !name.isEmpty { return name }
        }
        return found.name
    }

    /// Brings an element into view, and tells where it now is. Nil when it is gone.
    static func reveal(_ element: PageElement) async -> CGRect? {
        AXUIElementSetMessagingTimeout(element.ref, 0.5)
        AXUIElementPerformAction(element.ref, "AXScrollToVisible" as CFString)
        var last = AXRead.rect(element.ref)
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(60))  // smooth scrolling
            let now = AXRead.rect(element.ref)
            if now == last { return now }
            last = now
        }
        return last
    }
}
