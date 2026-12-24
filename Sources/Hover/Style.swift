import AppKit
import CoreText
import QuartzCore

/// H brand (September 2026 charter): five neutrals, Iris as the only accent, Plus Jakarta Sans
/// for words and Fira Code for measures. The agent's pointer is Holo Work's.
enum H {
    static func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
            blue: CGFloat(v & 0xFF) / 255, alpha: a)
    }
    static let ink = hex(0x0A0A0A)
    static let graphite = hex(0x1F1F1E)
    /// The orb and everything that comes out of it.
    static let body = hex(0x131312)
    static let steel = hex(0x8A8A8A)
    static let limestone = hex(0xE6E5E2)
    static let paper = NSColor.white
    /// Accent strokes, dots and progress on Ink.
    static let iris300 = hex(0x9A5BEC)
    static let iris200 = hex(0xC2A0EE)

    /// Holo Work's agent pointer: a black rounded arrow with a purple edge.
    enum Pointer {
        static let edge = hex(0xB48CF5)
        static let body = hex(0x111114)
        static let spark = hex(0x7C3AED)
        /// "M6 5 L19.5 10.8 L13.4 13 L11 19 Z" in a 26-unit box (y down), drawn at 32 pt.
        static let scale: CGFloat = 32.0 / 26.0
        static let tip = CGPoint(x: 6, y: 5)
        /// The arrow in points with its tip at (0, 0), y up (AppKit).
        static func path() -> CGPath {
            let pts = [(6.0, 5.0), (19.5, 10.8), (13.4, 13.0), (11.0, 19.0)]
            let p = CGMutablePath()
            for (i, (x, y)) in pts.enumerated() {
                let q = CGPoint(x: (x - tip.x) * scale, y: -(y - tip.y) * scale)
                if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
            }
            p.closeSubpath()
            return p
        }
        static let edgeWidth: CGFloat = 5.2 * scale
        static let bodyWidth: CGFloat = 2.6 * scale
    }

    /// cubic-bezier(.23, 1, .32, 1): the house ease for every transition.
    static let ease = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)

    static func registerFonts() {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
            let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return }
        for url in files where url.pathExtension == "ttf" {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    /// Plus Jakarta Sans at a weight (variable font, ≤ 600 per the house rules).
    static func sans(_ size: CGFloat, _ weight: CGFloat = 500) -> NSFont {
        variable("Plus Jakarta Sans", size, weight) ?? .systemFont(ofSize: size, weight: weight >= 600 ? .semibold : .medium)
    }
    /// Fira Code, for measures and counters only.
    static func mono(_ size: CGFloat, _ weight: CGFloat = 450) -> NSFont {
        variable("Fira Code", size, weight) ?? .monospacedDigitSystemFont(ofSize: size, weight: .regular)
    }
    private static func variable(_ family: String, _ size: CGFloat, _ weight: CGFloat) -> NSFont? {
        let wght = 0x77676874  // 'wght'
        let desc = NSFontDescriptor(fontAttributes: [
            .family: family,
            NSFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [wght: weight],
        ])
        guard let font = NSFont(descriptor: desc, size: size), font.familyName == family else { return nil }
        return font
    }
}

/// A layer-backed view whose layers follow the screen's scale.
class LayerView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { false }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let s = window?.backingScaleFactor ?? 2
        func walk(_ l: CALayer) { l.contentsScale = s; l.sublayers?.forEach(walk) }
        if let layer { walk(layer) }
    }
}

/// A symbol centred on what it draws. An image view centres its box, which leaves room for the text baseline: the
/// microphone sat off the middle of its disc.
final class SymbolView: NSView {
    /// The symbol without the clear margins around it.
    private var symbol: NSImage?

    func show(_ name: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, label: String) {
        let style = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: [color]))
        symbol = NSImage(systemSymbolName: name, accessibilityDescription: label)?.withSymbolConfiguration(style).flatMap(Self.trimmed)
        setAccessibilityLabel(label)
        needsDisplay = true
    }

    private static func trimmed(_ image: NSImage) -> NSImage? {
        let grain: CGFloat = 8
        let w = Int(ceil(image.size.width * grain)), h = Int(ceil(image.size.height * grain))
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        context.scaleBy(x: grain, y: grain)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return image }
        var left = w, right = -1, top = h, bottom = -1
        for y in 0..<h {
            for x in 0..<w where pixels[(y * w + x) * 4 + 3] > 64 {
                left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
            }
        }
        let ink = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        guard right >= left, let cut = context.makeImage()?.cropping(to: ink) else { return image }
        return NSImage(cgImage: cut, size: NSSize(width: ink.width / grain, height: ink.height / grain))
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        guard let symbol else { return }
        NSGraphicsContext.current?.imageInterpolation = .high
        symbol.draw(
            in: NSRect(x: bounds.midX - symbol.size.width / 2, y: bounds.midY - symbol.size.height / 2, width: symbol.size.width, height: symbol.size.height))
    }
}
