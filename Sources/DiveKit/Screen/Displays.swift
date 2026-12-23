import AppKit
import ApplicationServices

/// Where things are across displays, in Quartz global points (top-left origin).
public enum Displays {
    public struct Info: Equatable, Sendable {
        public let id: CGDirectDisplayID
        public let frame: CGRect
        public let main: Bool
    }

    public static func all() -> [Info] {
        ScreenCapture.displays().map { Info(id: $0.id, frame: $0.frame, main: $0.id == CGMainDisplayID()) }
    }

    /// The display holding most of `rect` (nil when it touches none).
    public static func display(for rect: CGRect, among displays: [Info] = all()) -> CGDirectDisplayID? {
        let best = displays.map { ($0.id, $0.frame.intersection(rect)) }
            .filter { !$0.1.isNull }
            .max { $0.1.width * $0.1.height < $1.1.width * $1.1.height }
        return best.map(\.0)
    }

    /// The frontmost app's focused window, from Accessibility.
    public static func focusedWindowFrame() -> CGRect? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success, let window else { return nil }
        return frame(of: window as! AXUIElement)
    }

    static func frame(of window: AXUIElement) -> CGRect? {
        var pos: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &pos) == .success,
            AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size) == .success,
            let pos, let size
        else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pos as! AXValue, .cgPoint, &p)
        AXValueGetValue(size as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }

    /// The display to look at: the one with the focused window, else the one under the pointer.
    public static func working() -> CGDirectDisplayID {
        if let f = focusedWindowFrame(), let id = display(for: f) { return id }
        return ScreenCapture.displayUnderPointer()
    }

    /// Apps with visible windows on each display, front to back (for Holo's context).
    public static func appsByDisplay(among displays: [Info] = all()) -> [CGDirectDisplayID: [String]] {
        let own = ProcessInfo.processInfo.processIdentifier
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var out: [CGDirectDisplayID: [String]] = [:]
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int ?? 1) == 0,
                (info[kCGWindowOwnerPID as String] as? Int32) != own,
                let name = info[kCGWindowOwnerName as String] as? String,
                let b = info[kCGWindowBounds as String] as? [String: CGFloat]
            else { continue }
            let rect = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            guard rect.width > 80, rect.height > 60, let id = display(for: rect, among: displays) else { continue }
            if !(out[id] ?? []).contains(name) { out[id, default: []].append(name) }
        }
        return out
    }

    /// "Display 1 of 2 (main, 1710x1107, shown). Display 2 (right, 2560x1440): Slack, Notion."
    public static func describe(shown: CGDirectDisplayID, displays: [Info] = all(), apps: [CGDirectDisplayID: [String]]) -> String? {
        guard displays.count > 1, let current = displays.first(where: { $0.id == shown }) else { return nil }
        func side(_ d: Info) -> String {
            let dx = d.frame.midX - current.frame.midX, dy = d.frame.midY - current.frame.midY
            return abs(dx) >= abs(dy) ? (dx > 0 ? "right" : "left") : (dy > 0 ? "below" : "above")
        }
        var parts: [String] = []
        for (i, d) in displays.enumerated() {
            let size = "\(Int(d.frame.width))x\(Int(d.frame.height))"
            let where_ = d.id == shown ? "shown" : side(d)
            let appsText = (apps[d.id] ?? []).prefix(6).joined(separator: ", ")
            parts.append("Display \(i + 1) (\(d.main ? "main, " : "")\(size), \(where_))" + (appsText.isEmpty ? "" : ": \(appsText)"))
        }
        return "Displays: " + parts.joined(separator: "; ") + ". You see only the shown one; call look_at_display to see another."
    }
}

/// Puts the user's windows back where they were: positions and sizes are noted when a task starts,
/// and windows that moved or changed size are restored when it ends.
@MainActor public final class WindowGuard {
    private struct Saved { let window: AXUIElement; let frame: CGRect; let app: String }
    private var saved: [Saved] = []

    public init() {}

    /// Notes every window of the apps that have visible windows.
    public func snapshot() {
        saved.removeAll()
        let own = ProcessInfo.processInfo.processIdentifier
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let pids = Set(
            list.compactMap { info -> pid_t? in
                guard (info[kCGWindowLayer as String] as? Int ?? 1) == 0, let pid = info[kCGWindowOwnerPID as String] as? Int32, pid != own else { return nil }
                return pid
            })
        for pid in pids {
            let app = AXUIElementCreateApplication(pid)
            var windows: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows) == .success,
                let list = windows as? [AXUIElement]
            else { continue }
            let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "\(pid)"
            for w in list.prefix(20) {
                if let f = Displays.frame(of: w) { saved.append(Saved(window: w, frame: f, app: name)) }
            }
        }
    }

    /// Restores moved or resized windows; returns the apps whose windows were put back.
    @discardableResult public func restore() -> [String] {
        var restored: [String] = []
        for s in saved {
            guard let now = Displays.frame(of: s.window) else { continue }  // closed, or minimized off the list
            guard
                abs(now.minX - s.frame.minX) > 2 || abs(now.minY - s.frame.minY) > 2 || abs(now.width - s.frame.width) > 2
                    || abs(now.height - s.frame.height) > 2
            else { continue }
            var size = s.frame.size, origin = s.frame.origin
            if let sv = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(s.window, kAXSizeAttribute as CFString, sv) }
            if let pv = AXValueCreate(.cgPoint, &origin) { AXUIElementSetAttributeValue(s.window, kAXPositionAttribute as CFString, pv) }
            if !restored.contains(s.app) { restored.append(s.app) }
        }
        saved.removeAll()
        return restored
    }
}
