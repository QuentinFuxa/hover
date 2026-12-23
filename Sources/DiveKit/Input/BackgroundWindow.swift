import AppKit
import ApplicationServices

/// An individual AX window, pinned once by the user. No desktop executor,
/// keyboard events, change of the app in front, screenshot or pasteboard fallback.
public final class BackgroundWindow: @unchecked Sendable {
    public let name: String
    public let application: String
    public let bundleID: String?
    public let pid: pid_t
    private let window: AXUIElement
    private let process: NSRunningApplication

    private init(_ app: NSRunningApplication, _ ref: AXUIElement) {
        process = app
        pid = app.processIdentifier
        window = ref
        application = app.localizedName ?? "App"
        bundleID = app.bundleIdentifier
        name = String(AXRead.string(ref, kAXTitleAttribute).prefix(120))
    }

    /// Only read the window titles of the application the user selected.
    public static func choices(for app: NSRunningApplication) async -> [BackgroundWindow] {
        await Task.detached(priority: .userInitiated) {
            guard !app.isTerminated, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return [] }
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.12)
            let refs = AXRead.attr(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
            return refs.prefix(30).compactMap { ref -> BackgroundWindow? in
                AXUIElementSetMessagingTimeout(ref, 0.045)
                guard AXRead.pid(ref) == app.processIdentifier, AXRead.string(ref, kAXRoleAttribute) == "AXWindow",
                    AXRead.attr(ref, kAXMinimizedAttribute) as? Bool == false, !HiddenWindows.hides(ref)
                else { return nil }
                return BackgroundWindow(app, ref)
            }
        }.value
    }

    struct Item: @unchecked Sendable {
        let ref: AXUIElement
        let control: ControlIdentity
    }
    struct Sample: Sendable {
        let items: [Item]
        let rect: CGRect
        let title: String
        /// What the window says besides its controls ("Saved", a calculator's display): it shows that a press did something.
        /// Compared here, never sent.
        var words: [String] = []
        var controls: [ControlIdentity] { items.map(\.control) }
        func unique(_ index: Int) -> Bool {
            guard items.indices.contains(index) else { return false }
            let target = items[index].control
            let key = Agent.normalize(target.publicName)
            guard !key.isEmpty else { return false }
            // State is evidence about the result, never a disambiguator.
            return items.lazy.filter {
                $0.control.role == target.role && Agent.normalize($0.control.publicName) == key
            }.prefix(2).count == 1
        }
        func matches(_ other: Self) -> Bool {
            rect == other.rect && title == other.title && items.count == other.items.count
                && zip(items, other.items).allSatisfy { CFEqual($0.ref, $1.ref) && $0.control.unchanged($1.control) }
        }
    }

    private func requireBackground() throws {
        try Task.checkCancellation()
        guard !process.isTerminated, !process.isHidden, !process.isActive,
            NSWorkspace.shared.frontmostApplication?.processIdentifier != pid
        else {
            throw InputError("Background app unavailable or now in use. Stopped.")
        }
    }

    private func checkWindow() throws -> CGRect {
        try requireBackground()
        guard AXRead.pid(window) == pid, AXRead.attr(window, kAXMinimizedAttribute) as? Bool == false,
            let rect = AXRead.rect(window)
        else {
            throw InputError("Background window unavailable or now in use. Stopped.")
        }
        guard !HiddenWindows.hides(window) else { throw InputError("This window shows a private or sensitive page, hidden from Holo.") }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.08)
        guard let windows = AXRead.attr(root, kAXWindowsAttribute) as? [AXUIElement],
            windows.count <= 30, windows.contains(where: { CFEqual($0, window) }),
            !windows.contains(where: { ref in
                AXUIElementSetMessagingTimeout(ref, 0.045)
                return AXRead.string(ref, kAXRoleAttribute) == "AXSheet" || AXRead.attr(ref, kAXModalAttribute) as? Bool == true
            })
        else {
            throw InputError("The chosen window changed or needs attention.")
        }
        return rect
    }

    private func inspect() throws -> Sample {
        let rect = try checkWindow()
        let deadline = ProcessInfo.processInfo.systemUptime + 0.65
        var pending: [(AXUIElement, Int)] = [(window, 0)]
        var items: [Item] = [], words: [String] = []
        var visited = 0
        while let (ref, depth) = pending.popLast() {
            try Task.checkCancellation()
            visited += 1
            guard visited <= 750, depth <= 24, ProcessInfo.processInfo.systemUptime < deadline,
                items.count <= 80
            else { throw InputError("Window too complex for background controls.") }
            AXUIElementSetMessagingTimeout(ref, 0.045)
            let role = AXRead.string(ref, kAXRoleAttribute)
            if role == "AXSheet" || role == "AXDialog" { throw InputError("A dialog needs attention.") }
            if [
                "AXButton", "AXTextField", "AXTextArea", "AXSearchField", "AXRadioButton", "AXCheckBox",
                "AXSwitch", "AXLink", "AXTab", "AXDisclosureTriangle",
            ].contains(role) {
                guard let c = AXRead.read(ref, forBackground: true), c.pid == pid, c.operable,
                    !["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"].contains(c.subrole),
                    rect.contains(c.frame), let owner = AXRead.node(ref, kAXWindowAttribute), CFEqual(owner, window)
                else { continue }
                guard items.count < 80 else { throw InputError("Too many controls in this window.") }
                items.append(Item(ref: ref, control: c))
                continue
            }
            if role == "AXStaticText" { words.append(AXRead.string(ref, kAXValueAttribute)) }
            if ["AXStaticText", "AXImage", "AXScrollBar", "AXMenu", "AXWindow"].contains(role) && depth != 0 { continue }
            // Avoid unbounded copies of long lists. Refuse truncated results rather
            // than treating a partial tree as evidence that a label is unique.
            var count: CFIndex = 0
            let status = AXUIElementGetAttributeValueCount(ref, kAXChildrenAttribute as CFString, &count)
            if status == .attributeUnsupported || status == .noValue { continue }
            guard status == .success, count <= 750 - visited - pending.count else { throw InputError("Incomplete control list.") }
            if count > 0 {
                guard let children = AXRead.attr(ref, kAXChildrenAttribute) as? [AXUIElement], children.count == count else {
                    throw InputError("Window changed during inspection.")
                }
                pending.append(contentsOf: children.reversed().map { ($0, depth + 1) })
            }
        }
        guard !items.isEmpty else { throw InputError("No accessible, enabled controls in the chosen window.") }
        let title = AXRead.string(window, kAXTitleAttribute)
        try requireBackground()
        return Sample(items: items, rect: rect, title: title, words: words)
    }

    func sample() async throws -> Sample {
        // Preserve the caller's cancellation throughout the traversal.
        let result = try inspect()
        guard String(result.title.prefix(120)) == name else { throw InputError("Window changed since selection.") }
        return result
    }

    enum Change: Equatable, Sendable {
        case press(Int)
        case replace(Int, String)
        var index: Int {
            switch self {
            case .press(let n), .replace(let n, _): return n
            }
        }
        func allowed(_ control: ControlIdentity) -> Bool {
            guard control.operable else { return false }
            switch self {
            case .press:
                return !control.isField && control.canPress && (!control.isToggle || ["0", "1"].contains(control.state))
            case .replace(_, let text):
                return control.isField && !text.isEmpty && text.count <= 1000 && control.state != text && text.rangeOfCharacter(from: .controlCharacters) == nil
            }
        }
    }

    // Runs on the generic executor. Keep the final identity check and the AX
    // mutation together, in the caller's task (cancellation must propagate).
    func perform(_ change: Change, from original: Sample) async throws -> Sample {
        try Task.checkCancellation()
        let i = change.index
        guard original.unique(i), change.allowed(original.items[i].control) else {
            throw InputError("Ambiguous, missing or unsupported control.")
        }
        let current = try inspect()
        guard current.matches(original), current.unique(i) else {
            throw InputError("The window changed during planning. No input sent.")
        }
        let item = current.items[i]
        guard try checkWindow() == original.rect,
            let now = AXRead.read(item.ref, forBackground: true), item.control.unchanged(now),
            let owner = AXRead.node(item.ref, kAXWindowAttribute), CFEqual(owner, window)
        else {
            throw InputError("The target changed. No input sent.")
        }
        try requireBackground()
        // AXPress can wait for an AppKit button animation. Never retry a timeout.
        AXUIElementSetMessagingTimeout(item.ref, 0.9)
        let status: AXError
        switch change {
        case .press:
            status = AXUIElementPerformAction(item.ref, kAXPressAction as CFString)
        case .replace(_, let text):
            // A page takes text only in the field that has its focus. The app itself stays behind.
            AXUIElementSetAttributeValue(item.ref, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            status = AXUIElementSetAttributeValue(item.ref, kAXValueAttribute as CFString, text as CFString)
        }
        guard status == .success else {
            throw InputError("AX error \(status.rawValue). The app did not acknowledge the action. Check the window before retrying.")
        }
        // Never repeat a dispatched action on a timeout or ambiguous result.
        for delay in [60, 130, 260, 450] {
            try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000)
            let next = try inspect()
            let after = next.items.first(where: { CFEqual($0.ref, item.ref) })?.control
            switch change {
            case .replace(_, let text):
                if after?.state == text { return next }
            case .press where item.control.isToggle:
                if let before = item.control.state, let state = after?.state,
                    (before == "0" && state == "1") || (before == "1" && state == "0")
                {
                    return next
                }
            case .press:
                if !next.matches(original) || next.words != current.words { return next }
            }
        }
        throw InputError("Action sent once. Could not observe its effect. Inspect the window before retrying.")
    }
}
