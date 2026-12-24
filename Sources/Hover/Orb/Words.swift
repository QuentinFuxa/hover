import AppKit

/// What the capsule says. Each new sentence is another view: the one before fades as it leaves.
final class Words: NSView {
    let text: String
    private(set) var width: CGFloat = 0
    private let label = NSTextField(labelWithString: ""), detail = NSTextField(labelWithString: "")
    private let shine = CAGradientLayer()

    init(_ text: String) {
        self.text = text
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        for (field, font) in [(label, H.sans(13, 500)), (detail, H.sans(12, 450))] {
            field.font = font
            field.lineBreakMode = .byTruncatingTail; field.maximumNumberOfLines = 1
            addSubview(field)
        }
        detail.textColor = H.steel
        label.wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// `text` may go on where it was: words that are being heard.
    func set(_ text: String, _ more: String, quiet: Bool, room: CGFloat) {
        label.stringValue = text; detail.stringValue = more
        label.textColor = quiet ? H.limestone.withAlphaComponent(0.7) : H.paper
        let aside = more.isEmpty ? 0 : ceil(detail.attributedStringValue.size().width) + 4
        let own = min(ceil(label.attributedStringValue.size().width) + 4, max(40, room - (aside > 0 ? aside + 6 : 0)))
        label.frame = NSRect(x: 0, y: 13, width: own, height: 18)
        detail.frame = NSRect(x: own + 6, y: 13.5, width: aside, height: 17)
        width = own + (aside > 0 ? 6 + aside : 0) - 2
    }

    /// `room`: how far the capsule goes. It cuts the words while it closes on them.
    func place(at origin: NSPoint, room: CGFloat) {
        frame = NSRect(origin: origin, size: NSSize(width: min(width + 4, max(0, room)), height: 44))
    }

    /// While Hover thinks, a soft light runs across the words.
    func shimmer(_ on: Bool) {
        guard let layer = label.layer, on != (layer.mask != nil) else { return }
        guard on, !Motion.still else { layer.mask = nil; shine.removeAllAnimations(); return }
        let dim = NSColor.black.withAlphaComponent(0.55).cgColor
        shine.colors = [dim, dim, NSColor.black.cgColor, dim, dim]
        shine.locations = [0, 0.46, 0.5, 0.54, 1]
        shine.startPoint = CGPoint(x: 0, y: 0.5); shine.endPoint = CGPoint(x: 1, y: 0.5)
        // Far wider than the words, so it always covers them; only its bright middle shows as it runs across.
        shine.frame = CGRect(x: -1000, y: -10, width: 2000, height: 40)
        layer.mask = shine
        let run = CABasicAnimation(keyPath: "position.x")
        run.fromValue = -120; run.toValue = 480; run.duration = 1.8; run.repeatCount = .infinity
        run.timingFunction = H.ease
        shine.add(run, forKey: "shine")
    }
}
