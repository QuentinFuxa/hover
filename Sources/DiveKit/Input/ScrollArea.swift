import AppKit
import ApplicationServices

/// The scrollable thing under the pointer, from Accessibility: a list, a menu, a dropdown of times, a panel.
/// A scroll is capped to most of *its* height, so a small list is never flown past (scrolling a 10-row time
/// dropdown by 80% of the screen skipped the hour the user asked for).
public enum ScrollArea {
    static let roles: Set<String> = ["AXScrollArea", "AXList", "AXOutline", "AXTable", "AXMenu", "AXBrowser", "AXGrid"]

    /// A list that scrolls shows several rows. A shorter one is a line of badges or stars in a page: taken for what scrolls, it cut each
    /// scroll of a shop's results down to 40 points.
    static let smallest: CGFloat = 90

    /// Things side by side (a carousel, a line of filters) do not scroll up and down.
    static func isRow(_ frames: [CGRect]) -> Bool {
        guard frames.count > 1, let first = frames.first else { return false }
        return frames.allSatisfy { abs($0.midY - first.midY) < 4 }
    }
    @MainActor private static func isRow(_ list: AXUIElement) -> Bool {
        let children = AXRead.attr(list, kAXChildrenAttribute) as? [AXUIElement] ?? []
        return isRow(children.prefix(6).compactMap(Displays.frame(of:)))
    }

    /// Height (points) of the innermost scrollable container under `point` that is smaller than `screenHeight * 0.75`
    /// (the page itself is capped elsewhere); nil if there is none. ~5-15 ms.
    @MainActor public static func height(at point: CGPoint, screenHeight: Double) -> Double? {
        FieldText.exposeWebContent()
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
            var element = hit
        else { return nil }
        for _ in 0..<8 {
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
            if let r = role as? String, roles.contains(r), let f = Displays.frame(of: element), f.height >= smallest, f.height < screenHeight * 0.75,
                !isRow(element)
            {
                return f.height
            }
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &parent) == .success, let parent else { return nil }
            element = parent as! AXUIElement
        }
        return nil
    }

    /// The scroll actually made: at most 70% of the container (so the row at the bottom stays in view), at least 40 points.
    public static func capped(_ points: Double, container: Double?) -> Double {
        guard let container else { return points }
        let limit = max(40, container * 0.7)
        return max(-limit, min(limit, points))
    }
}
