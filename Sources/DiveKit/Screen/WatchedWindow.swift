import AppKit
import ScreenCaptureKit

/// The window that a watched zone is in, seen on its own: the user may put other windows over it, or move it, while they work.
@MainActor final class WatchedWindow {
    enum View {
        case seen(CGImage)
        /// Minimized, on another desktop, or showing what Holo may not see: it may come back.
        case away
        case closed
    }

    let id: CGWindowID, pid: pid_t
    /// The zone, in points from the window's top left corner.
    private var part: CGRect
    /// At the last look, nothing of it showed.
    private(set) var covered = false
    private var filter: SCContentFilter?
    private var size = CGSize.zero

    /// `zone` in global points. Nil when it is in no window of this app.
    init?(_ zone: CGRect, of pid: pid_t) {
        let middle = CGPoint(x: zone.midX, y: zone.midY)
        guard let window = Self.list(.optionOnScreenOnly).first(where: { $0.pid == pid && $0.layer == 0 && $0.frame.contains(middle) }) else { return nil }
        let inside = zone.intersection(window.frame)
        guard inside.width >= 8, inside.height >= 8 else { return nil }
        (id, self.pid, size) = (window.id, pid, window.frame.size)
        part = inside.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
    }

    /// The zone, from 0 to 1000 of the window's picture.
    var zone: CGRect {
        let (x, y) = (1000 / size.width, 1000 / size.height)
        return CGRect(x: part.minX * x, y: part.minY * y, width: part.width * x, height: part.height * y)
            .intersection(CGRect(x: 0, y: 0, width: 1000, height: 1000))
    }

    /// All of the window, for a text that can come anywhere.
    func widen() { part = CGRect(origin: .zero, size: size) }

    func look() async -> View {
        let windows = Self.list(.optionOnScreenOnly)
        guard let at = windows.firstIndex(where: { $0.id == id }) else {
            return Self.list(.optionAll).contains { $0.id == id } ? .away : .closed
        }
        let window = windows[at]
        // Hover's own windows are clear, as are those above the normal ones.
        let above = windows[..<at].filter { $0.layer == 0 && $0.alpha >= 1 && $0.pid != getpid() }.map(\.frame)
        covered = Self.covers(above, window.frame, screens: Displays.all().map { CGDisplayBounds($0.id) })
        guard !hidden() else { return .away }
        if filter == nil || window.frame.size != size {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
                let found = content.windows.first(where: { $0.windowID == id })
            else { return .away }
            filter = SCContentFilter(desktopIndependentWindow: found)
            size = window.frame.size
        }
        guard let filter else { return .away }
        let config = SCStreamConfiguration()
        (config.width, config.height) = (Int(size.width), Int(size.height))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.pixelFormat = kCVPixelFormatType_32BGRA
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else {
            self.filter = nil
            return .away
        }
        // It may have come to a hidden page while the picture was taken.
        return hidden() ? .away : .seen(image)
    }

    /// Whether no part of `window` shows, looked at every few points.
    nonisolated static func covers(_ above: [CGRect], _ window: CGRect, screens: [CGRect]) -> Bool {
        let inner = window.insetBy(dx: 2, dy: 2), n = 40
        for i in 0...n {
            for j in 0...n {
                let p = CGPoint(x: inner.minX + inner.width * CGFloat(i) / CGFloat(n), y: inner.minY + inner.height * CGFloat(j) / CGFloat(n))
                if screens.contains(where: { $0.contains(p) }), !above.contains(where: { $0.contains(p) }) { return false }
            }
        }
        return true
    }

    private func hidden() -> Bool {
        HiddenApps.hides(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier) || HiddenWindows.look().hidden[id] != nil
    }

    private static func list(_ option: CGWindowListOption) -> [(id: CGWindowID, pid: pid_t, layer: Int, alpha: Double, frame: CGRect)] {
        (CGWindowListCopyWindowInfo([option, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap {
            guard let id = $0[kCGWindowNumber as String] as? CGWindowID, let pid = $0[kCGWindowOwnerPID as String] as? pid_t,
                let b = $0[kCGWindowBounds as String] as? [String: CGFloat]
            else { return nil }
            let frame = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            return (id, pid, $0[kCGWindowLayer as String] as? Int ?? 1, $0[kCGWindowAlpha as String] as? Double ?? 1, frame)
        }
    }
}
