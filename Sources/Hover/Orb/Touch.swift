import AppKit
import DiveKit

extension NSEvent {
    /// Hover's own hand sent it: it must never press something of Hover's.
    @MainActor var isAgents: Bool { cgEvent?.getIntegerValueField(.eventSourceUserData) == InputDriver.tag }
}

/// Something to press. The panel gets no mouse events until the pointer is on it, so the orb says what is under the pointer.
class HotView: NSView {
    var action: (() -> Void)?
    var hot = false { didSet { if hot != oldValue { look() } } }
    private(set) var pressed = false { didSet { if pressed != oldValue { look() } } }

    override var isFlipped: Bool { true }
    /// The pointer came, went or pressed.
    func look() { needsDisplay = true }

    func describe(_ label: String) {
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
    }
    override func accessibilityPerformPress() -> Bool { action?(); return action != nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        pressed = false
        if bounds.insetBy(dx: -4, dy: -4).contains(convert(event.locationInWindow, from: nil)) { action?() }
    }
}

/// What can be taken hold of: a press that moves drags the orb and its drops.
class Grab: NSView {
    var onClick: ((NSPoint) -> Void)?
    /// Distance from where the press began, y up, and whether the button was released.
    var onDrag: ((NSSize, Bool) -> Void)?
    /// The menu of a right click or a ⌃ click.
    var onMenu: (() -> NSMenu?)?
    var onScroll: ((CGFloat) -> Void)?
    private var press: NSPoint?
    private var dragging = false

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func menu(for event: NSEvent) -> NSMenu? { onMenu?() }
    // Screen coordinates: what is under the pointer moves with the drag.
    override func mouseDown(with event: NSEvent) { press = NSEvent.mouseLocation }
    override func mouseDragged(with event: NSEvent) { moved(ended: false) }
    override func mouseUp(with event: NSEvent) {
        if dragging { moved(ended: true) } else if press != nil { onClick?(convert(event.locationInWindow, from: nil)) }
        press = nil; dragging = false
    }
    private func moved(ended: Bool) {
        guard let press else { return }
        let p = NSEvent.mouseLocation, delta = NSSize(width: p.x - press.x, height: p.y - press.y)
        if hypot(delta.width, delta.height) > 4 { dragging = true }
        if dragging { onDrag?(delta, ended) }
    }
    override func scrollWheel(with event: NSEvent) {
        onScroll?(event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * AnswerPage.line)
    }
}

/// Cuts what is taller than its place: a line fades before the edge instead of showing a slice of itself.
final class Fade: CAGradientLayer {
    /// `above`, `below`: how much is hidden past each edge. `clear`, `whole`: where the text is gone, and where it is whole.
    func cut(_ size: CGSize, above: CGFloat, below: CGFloat, clear: CGFloat = 8, whole: CGFloat = 30) {
        let height = max(1, size.height), a = min(0.5, clear / height), b = min(0.5, whole / height)
        func ink(_ hidden: CGFloat) -> CGColor { CGColor(gray: 0, alpha: 1 - (hidden / 12).clamped(0, 1)) }
        frame = CGRect(origin: .zero, size: size)
        startPoint = CGPoint(x: 0.5, y: 0); endPoint = CGPoint(x: 0.5, y: 1)
        locations = [a, b, 1 - b, 1 - a].map { NSNumber(value: Double($0)) }
        colors = [ink(above), CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 1), ink(below)]
    }
}

/// A text button: "Yes" is the one Paper chip, the others plain Limestone text.
final class ChipButton: HotView {
    static let height: CGFloat = 28
    let title: String
    private let filled: Bool, size: CGFloat

    init(_ title: String, filled: Bool = false, size: CGFloat = 13, action: (() -> Void)? = nil) {
        self.title = Phrases.shown(title); self.filled = filled; self.size = size
        super.init(frame: .zero)
        wantsLayer = true
        self.action = action
        describe(self.title)
        setFrameSize(NSSize(width: ceil(words.size().width) + 2 * size, height: size < 13 ? 24 : Self.height))
        layer?.cornerRadius = bounds.height / 2
        look()
    }
    required init?(coder: NSCoder) { fatalError() }

    private var words: NSAttributedString {
        let ink = filled ? H.ink : hot || size >= 13 ? H.limestone : H.steel
        return NSAttributedString(string: title, attributes: [.font: H.sans(size, 500), .foregroundColor: ink])
    }

    override func look() {
        needsDisplay = true
        let tint = filled ? NSColor(white: pressed ? 0.8 : hot ? 0.9 : 1, alpha: 1) : NSColor(white: 1, alpha: pressed ? 0.2 : hot ? 0.12 : 0)
        let fade = CABasicAnimation(keyPath: "backgroundColor")
        fade.fromValue = layer?.presentation()?.backgroundColor ?? layer?.backgroundColor
        fade.duration = Motion.still ? 0 : 0.2
        layer?.backgroundColor = tint.cgColor
        layer?.add(fade, forKey: "tint")
    }

    override func draw(_ dirtyRect: NSRect) {
        let words = words, size = words.size()
        words.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: ((bounds.height - size.height) / 2).rounded()))
    }
}

/// The small cross: quiet, on a disc under the pointer.
final class CloseCross: HotView {
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        describe("Close")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        if hot {
            H.paper.withAlphaComponent(0.18).setFill()
            NSBezierPath(ovalIn: bounds).fill()
        }
        let arms = bounds.insetBy(dx: 6.5, dy: 6.5), path = NSBezierPath()
        path.move(to: NSPoint(x: arms.minX, y: arms.minY)); path.line(to: NSPoint(x: arms.maxX, y: arms.maxY))
        path.move(to: NSPoint(x: arms.minX, y: arms.maxY)); path.line(to: NSPoint(x: arms.maxX, y: arms.minY))
        path.lineWidth = 1.4; path.lineCapStyle = .round
        H.paper.withAlphaComponent(hot ? 1 : 0.5).setStroke()
        path.stroke()
    }
}
