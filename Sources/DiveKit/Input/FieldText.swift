import AppKit
import ApplicationServices
import Carbon

/// What is in the field the agent is about to type into.
///
/// A search bar that still holds an earlier query ("Hover", a first name on LinkedIn) must be
/// replaced, not added to: typing after it makes "Hover Best AI", then loops. Before typing,
/// the focused element is read through Accessibility; a single-line field (text field, search field,
/// combo box) that holds other text gets all of it selected, so the typing replaces it. Multi-line
/// areas (a message being written, a mail body) are never cleared: the user's draft is safe.
public enum FieldText {
    /// Selects the focused single-line field's text when it is not already `text`. Returns what was
    /// there (to tell Holo it was replaced), or nil when nothing was done.
    @MainActor
    public static func prepareReplace(with text: String, input: InputDriver) async -> String? {
        exposeWebContent()
        guard let field = focusedElement() else { return nil }
        let role = string(field, kAXRoleAttribute) ?? ""
        let subrole = string(field, kAXSubroleAttribute) ?? ""
        let singleLine = ["AXTextField", "AXComboBox", "AXSearchField"].contains(role) || subrole == "AXSearchField"
        guard singleLine, subrole != "AXSecureTextField" else { return nil }
        let value = (string(field, kAXValueAttribute) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value != text.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        // Select everything in the field; the typing then replaces it.
        var range = CFRange(location: 0, length: (string(field, kAXValueAttribute) ?? "").utf16.count)
        if let axRange = AXValueCreate(.cfRange, &range),
            AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, axRange) == .success,
            selectedLength(field) == range.length
        {
            return value
        }
        try? await input.press(["cmd", "a"])
        return value
    }

    /// Where Hover last clicked in a page, while nothing since then can have moved the focus.
    @MainActor static var clicked: CGPoint?

    /// The element that takes the keys. While a page highlights a suggestion under a field, Chrome gives the suggestion, a plain text,
    /// as the focused element, and says of the field that it has no focus. A text takes no keys: the caret is still in the field Hover
    /// just clicked. A button or a day of a calendar can really have the focus, so nothing is assumed there.
    @MainActor static func takesKeys(_ focused: AXUIElement) -> AXUIElement {
        guard AXRead.string(focused, kAXRoleAttribute) == "AXStaticText", let clicked, let pid = AXRead.pid(focused),
            let field = AXTarget.element(at: clicked, pid: pid), field.isText, !field.isSecure, field.enabled, field.pid == pid
        else { return focused }
        return field.ref
    }

    @MainActor private static func focusedElement() -> AXUIElement? {
        AXRead.node(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute).map(takesKeys)
    }

    /// The focused editable element (field, text area, combo box), if any.
    @MainActor static func focusedField() -> AXUIElement? {
        exposeWebContent()
        guard let field = focusedElement() else { return nil }
        guard ["AXTextArea", "AXTextField", "AXSearchField", "AXComboBox"].contains(string(field, kAXRoleAttribute) ?? ""),
            string(field, kAXSubroleAttribute) != "AXSecureTextField"
        else { return nil }
        return field
    }

    /// What has the focus, if macOS says so.
    @MainActor static func focusedRole() -> String? {
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &focused) == .success,
            let element = focused, CFGetTypeID(element) == AXUIElementGetTypeID()
        else { return nil }
        return string(element as! AXUIElement, kAXRoleAttribute)
    }

    /// A password is asked for: secure input is on, and its field has the focus, or macOS does not say what has it. Secure input
    /// alone proves nothing: a terminal can keep it on all day.
    @MainActor static func awaitsPassword() -> Bool {
        guard IsSecureEventInputEnabled() else { return false }
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &focused) == .success,
            let element = focused, CFGetTypeID(element) == AXUIElementGetTypeID()
        else { return true }
        return string(element as! AXUIElement, kAXSubroleAttribute) == "AXSecureTextField"
    }

    /// The focused field holds several lines: return adds one, and submits nothing.
    @MainActor static func multiline() -> Bool { focusedField().flatMap { string($0, kAXRoleAttribute) } == kAXTextAreaRole }

    /// Selects all the focused field's text, whatever its kind (a draft is replaced only because Holo asked to);
    /// cmd+a where Accessibility cannot select (a canvas editor, some web editors).
    @MainActor public static func selectAll(input: InputDriver) async {
        if let field = focusedField() {
            let length = (string(field, kAXValueAttribute) ?? "").utf16.count
            var range = CFRange(location: 0, length: length)
            if length == 0 { return }
            if let ax = AXValueCreate(.cfRange, &range),
                AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, ax) == .success,
                selectedLength(field) == length
            {
                return
            }
        }
        try? await input.press(["cmd", "a"])
    }

    /// Puts the caret at the end of the focused field's text.
    @MainActor public static func caretToEnd(input: InputDriver) async {
        if let field = focusedField() {
            var range = CFRange(location: (string(field, kAXValueAttribute) ?? "").utf16.count, length: 0)
            if let ax = AXValueCreate(.cfRange, &range),
                AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, ax) == .success
            {
                return
            }
        }
        try? await input.press(["cmd", "down"])
    }

    /// What the focused field holds now (for Holo: did the text land as meant?), nil if it is not a readable field.
    @MainActor public static func focusedValue() -> String? {
        guard let field = focusedField() else { return nil }
        return string(field, kAXValueAttribute)
    }

    /// A text being edited right there (the caret is in an editable field or text area that covers `point`):
    /// clicking it again would only move the caret and lose a selection made with cmd+a.
    @MainActor
    public static func editing(at point: CGPoint) -> Bool {
        exposeWebContent()
        guard let field = focusedElement() else { return false }
        let role = string(field, kAXRoleAttribute) ?? ""
        guard ["AXTextArea", "AXTextField", "AXSearchField", "AXComboBox"].contains(role), let frame = Displays.frame(of: field) else { return false }
        return frame.insetBy(dx: -12, dy: -12).contains(point)
    }

    private static func string(_ e: AXUIElement, _ attribute: String) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, attribute as CFString, &v) == .success else { return nil }
        return v as? String
    }

    private static func selectedLength(_ e: AXUIElement) -> Int {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, kAXSelectedTextRangeAttribute as CFString, &v) == .success, let value = v,
            CFGetTypeID(value) == AXValueGetTypeID()
        else { return -1 }
        var range = CFRange()
        AXValueGetValue(value as! AXValue, .cfRange, &range)
        return range.length
    }

    /// The page or web view of the app in front, readable from now on (AXTarget.expose).
    @MainActor static func exposeWebContent() {
        if let app = NSWorkspace.shared.frontmostApplication { AXTarget.expose(app.processIdentifier) }
    }
}
