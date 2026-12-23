import AppKit
import ScreenCaptureKit

/// A part of the screen copied as an image (a diagram, a chart, a picture), sharp, for the user to paste.
public enum RegionCopy {
    /// The page's own image under `p` (Chrome and Electron expose it to Accessibility once asked): its exact frame.
    @MainActor public static func imageFrame(at p: CGPoint) -> CGRect? {
        FieldText.exposeWebContent()
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit) == .success,
            var element = hit
        else { return nil }
        for _ in 0..<4 {
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
            if (role as? String) == "AXImage", let f = Displays.frame(of: element), f.width > 24, f.height > 24 { return f }
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &parent) == .success, let parent else { return nil }
            element = parent as! AXUIElement
        }
        return nil
    }

    /// The rectangle (global points) at the display's full pixel resolution, without Hover's windows, what is hidden from Holo or the pointer.
    public static func capture(_ rect: CGRect, display id: CGDirectDisplayID) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == id }) else { throw ScreenError.noDisplay }
        let bounds = CGDisplayBounds(id)
        let local = rect.offsetBy(dx: -bounds.minX, dy: -bounds.minY).intersection(CGRect(origin: .zero, size: bounds.size))
        guard local.width >= 4, local.height >= 4 else { throw ScreenError.capture("empty region") }
        let scale = Double(CGDisplayCopyDisplayMode(id)?.pixelWidth ?? Int(bounds.width)) / bounds.width
        let config = SCStreamConfiguration()
        config.sourceRect = local
        config.width = Int(local.width * scale)
        config.height = Int(local.height * scale)
        config.showsCursor = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        return try await SCScreenshotManager.captureImage(
            contentFilter: ScreenCover(display, of: content, hiding: HiddenWindows.look()).filter,
            configuration: config)
    }

    /// On the clipboard as PNG (and TIFF, for apps that only read that): cmd+v pastes the picture.
    @MainActor @discardableResult public static func toClipboard(_ image: CGImage) -> Bool {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(png, forType: .png)
        if let tiff = rep.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
        return true
    }

    /// Overlap of two rectangles over their union, 0–1.
    public static func iou(_ a: CGRect, _ b: CGRect) -> Double {
        let i = a.intersection(b)
        guard !i.isNull, i.width > 0, i.height > 0 else { return 0 }
        let inter = i.width * i.height
        return inter / (a.width * a.height + b.width * b.height - inter)
    }
}
