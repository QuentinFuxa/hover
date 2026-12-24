import AppKit

/// The microphone. A badge on the sphere at rest, a button beside it once the orb opens; its slash is drawn when Hover cannot hear.
final class MicGlyph: HotView {
    enum State { case off, listening, hearing }

    /// What the springs of the orb say. `scale`: the glyph's. `disc`: how much of the badge shows. `slash`: how much of it is
    /// drawn. `lit`: under the pointer or on. `hearing`: the user speaks. `swell`: their voice.
    struct Look: Equatable {
        var scale: CGFloat = 0.52, disc: CGFloat = 1, slash: CGFloat = 1, lit: CGFloat = 0, hearing: CGFloat = 0, swell: CGFloat = 0
        var on = false
    }
    var shown = Look() { didSet { if shown != oldValue { needsDisplay = true } } }

    static let side: CGFloat = 44

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        wantsLayer = true
        describe("Microphone")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let disc = shown.disc.clamped(0, 1), hearing = shown.hearing.clamped(0, 1), away = 1 - disc
        c.translateBy(x: bounds.midX, y: bounds.midY)

        let r = 7.25 * (1 + 0.25 * shown.swell * hearing + 0.45 * away * hearing), round = CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)
        let plate = H.hex(0x2A2A28).blended(withFraction: hearing, of: H.Pointer.spark) ?? H.graphite
        c.setAlpha(max(disc, hearing))
        c.setFillColor(plate.cgColor); c.fillEllipse(in: round)
        c.setStrokeColor(H.body.cgColor); c.setLineWidth(1.5); c.strokeEllipse(in: round)
        c.setAlpha(1)

        let quiet = NSColor(white: mix(150, 205, away) / 255, alpha: 1)
        let bright = shown.on ? H.iris200.blended(withFraction: hearing, of: H.paper) ?? H.paper : H.paper
        let ink = (quiet.usingColorSpace(.sRGB)?.blended(withFraction: shown.lit.clamped(0, 1), of: bright) ?? bright).cgColor
        c.scaleBy(x: max(0.1, shown.scale), y: max(0.1, shown.scale))
        c.translateBy(x: -8, y: -8)
        c.setLineCap(.round); c.setLineWidth(1.35)
        c.setFillColor(ink); c.setStrokeColor(ink)
        // The slash clears a line through the microphone, not through what is behind it.
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        c.addPath(CGPath(roundedRect: CGRect(x: 5.4, y: 1, width: 5.2, height: 8.8), cornerWidth: 2.6, cornerHeight: 2.6, transform: nil))
        c.fillPath()
        c.addArc(center: CGPoint(x: 8, y: 7.4), radius: 5, startAngle: 0, endAngle: .pi, clockwise: false)
        c.move(to: CGPoint(x: 8, y: 12.4)); c.addLine(to: CGPoint(x: 8, y: 15))
        c.move(to: CGPoint(x: 5.8, y: 15)); c.addLine(to: CGPoint(x: 10.2, y: 15))
        c.strokePath()
        let slash = shown.slash.clamped(0, 1)
        if slash > 0.03 {
            let from = CGPoint(x: 2.6, y: 2.2), to = CGPoint(x: mix(2.6, 13.4, slash), y: mix(2.2, 13.8, slash))
            for (width, blend) in [(3.4, CGBlendMode.clear), (1.35, .normal)] {
                c.setBlendMode(blend); c.setLineWidth(width)
                c.move(to: from); c.addLine(to: to)
                c.strokePath()
            }
        }
        c.endTransparencyLayer()
    }
}
