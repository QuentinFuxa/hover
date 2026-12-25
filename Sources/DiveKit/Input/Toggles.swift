import AppKit
import ApplicationServices

/// The boxes and switches around a click, read before and after it. Many pages draw their own square over a real box that they
/// hide in a corner: nothing under the pointer says whether it is ticked, but the hidden box does. The one the click turned is
/// the one whose state changed.
struct Toggles: @unchecked Sendable {
    struct Box {
        let ref: AXUIElement
        let name: String
        let on: Bool
    }
    var boxes: [Box] = []

    static let roles: Set<String> = ["AXCheckBox", "AXRadioButton", "AXSwitch", "AXToggle"]

    /// Holo's words for its target are those of a box.
    static func isNamed(_ element: String) -> Bool {
        element.range(of: #"\b(check ?box|tick ?box|toggle|switch|radio|option|filter)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Surely a box: worth two seconds to know its state. An option or a filter can be a line of a menu.
    static func isBox(_ element: String) -> Bool {
        element.range(of: #"\b(check ?box|tick ?box|toggle|radio)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The boxes beside `point`: those of the nearest container that holds any, up to the whole page. A page wraps its content in many
    /// layers, so what ends the search is the page's edge and the time it takes, not a number of layers.
    ///
    /// `opens`: a browser that hides the state of its boxes may be asked for it, which takes two seconds the first time.
    static func around(_ point: CGPoint, pid: pid_t?, opens: Bool = false, budget: TimeInterval = 0.25) -> Toggles {
        let end = ProcessInfo.processInfo.systemUptime + budget
        let root = pid.map { AXUIElementCreateApplication($0) } ?? AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(root, AXTarget.hitTimeout)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &hit) == .success, var node = hit else { return Toggles() }
        var searched: AXUIElement?
        for _ in 0..<30 {
            // Past the page are the browser's own tabs, which are radio buttons too.
            let role = AXRead.string(node, kAXRoleAttribute)
            guard !["AXWindow", "AXApplication"].contains(role) else { break }
            let found = boxes(in: node, except: searched, end: end)
            if !found.isEmpty { return Toggles(boxes: read(found, pid: opens ? pid : nil)) }
            guard role != "AXWebArea", ProcessInfo.processInfo.systemUptime < end, let parent = AXRead.node(node, kAXParentAttribute) else { break }
            searched = node
            node = parent
        }
        return Toggles()
    }

    private static func read(_ found: [AXUIElement], pid: pid_t?) -> [Box] {
        func known() -> [Box] { found.compactMap { box in state(box).map { Box(ref: box, name: AXTarget.read(box)?.name ?? "", on: $0) } } }
        let boxes = known()
        guard boxes.isEmpty, let pid, FullPages.open(pid) else { return boxes }
        let end = ProcessInfo.processInfo.systemUptime + FullPages.delay
        while ProcessInfo.processInfo.systemUptime < end {
            if found.contains(where: { state($0) != nil }) { return known() }
            usleep(50_000)
        }
        return []
    }

    /// The boxes under `top`, nearest layers first. `except` was searched already.
    private static func boxes(in top: AXUIElement, except: AXUIElement?, end: TimeInterval) -> [AXUIElement] {
        var level = [top], found: [AXUIElement] = [], seen = 0
        for _ in 0..<30 where !level.isEmpty {
            var next: [AXUIElement] = []
            for e in level {
                if let except, CFEqual(e, except) { continue }
                seen += 1
                guard seen < 1_500, found.count < 60, ProcessInfo.processInfo.systemUptime < end else { return found }
                AXUIElementSetMessagingTimeout(e, 0.045)
                let role = AXRead.string(e, kAXRoleAttribute)
                if roles.contains(role) {
                    found.append(e)
                } else if role != "AXTabGroup" {
                    next += AXRead.attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? []
                }
            }
            level = next
        }
        return found
    }

    /// Nil for a box that is neither on nor off, or gone.
    static func state(_ ref: AXUIElement) -> Bool? {
        switch (AXRead.attr(ref, kAXValueAttribute) as? NSNumber)?.intValue {
        case 0: false
        case 1: true
        default: nil
        }
    }

    /// The same boxes with their state now.
    static func now(_ boxes: [Box]) -> [Box] {
        boxes.compactMap { box in state(box.ref).map { Box(ref: box.ref, name: box.name, on: $0) } }
    }

    /// The boxes whose state is no longer what it was.
    func turned() -> [Box] {
        boxes.flatMap { box in Self.now([box]).filter { $0.on != box.on } }
    }

    /// For Holo, which reads a small square badly on a screenshot. Nil when nothing turned, or so much that no one box was clicked.
    static func note(_ turned: [Box]) -> String? {
        guard (1...3).contains(turned.count) else { return nil }
        let said = turned.map {
            "“\($0.name.isEmpty ? "the box you clicked" : String($0.name.prefix(80)))” is now \($0.on ? "ON (checked)" : "OFF (not checked)")"
        }
        return "Read from the page itself: " + said.joined(separator: ", ") + ". One more click would turn it back."
    }
}

/// Chrome's full description of its pages, for the time of a task. In the basic one that Hover asks for, a box has no state: neither on
/// nor off, on any site. The full one costs the browser work on each change of a page, so it is asked for only when a box is about to be
/// clicked, and given back when the task ends.
enum FullPages {
    /// Chrome waits two seconds before it changes mode.
    static let delay: TimeInterval = 2.6

    private nonisolated(unsafe) static var opened: Set<pid_t> = []
    private static let lock = NSLock()
    private static let attribute = "AXEnhancedUserInterface" as CFString

    /// False when it is on already (VoiceOver, an earlier box of this task) or when the app is no browser: there is nothing to wait for.
    static func open(_ pid: pid_t) -> Bool {
        guard NSRunningApplication(processIdentifier: pid)?.localizedName.map(Browser.isBrowser) == true else { return false }
        let app = AXUIElementCreateApplication(pid)
        guard (AXRead.attr(app, attribute as String) as? NSNumber)?.boolValue == false else { return false }
        AXUIElementSetAttributeValue(app, attribute, kCFBooleanTrue)
        lock.withLock { _ = opened.insert(pid) }
        return true
    }

    /// Only what Hover turned on.
    static func close() {
        let pids = lock.withLock { () -> Set<pid_t> in
            defer { opened = [] }
            return opened
        }
        for pid in pids { AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), attribute, kCFBooleanFalse) }
    }
}
