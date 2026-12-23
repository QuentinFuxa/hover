import AppKit
import DiveKit
import QuartzCore

/// The agent's hand on the mouse, and nothing else: Holo Work's pointer, pressing where it clicks.
///
/// It shows only while Hover really moves the mouse, and the system arrow is hidden only then;
/// the arrow comes back as soon as the agent lets go (1.2 s without a move) or the user moves the
/// mouse. What Hover is doing overall (listening, thinking, done) is the orb's job.
@MainActor final class Companion {
    private let pointerPanel = OverlayPanel()
    private let tagPanel = OverlayPanel()
    private let pointerView = PointerView(frame: NSRect(x: 0, y: 0, width: PointerView.side, height: PointerView.side))
    private let tagView = TagView(frame: .zero)

    private var tip: CGPoint?  // AppKit global coordinates (y up)
    private var shown = false
    private var letGo: DispatchWorkItem?
    private var actionText = ""

    /// Room around the drawn tag inside its panel, for its shadow.
    static let margin: CGFloat = 14
    /// Without a move for this long, the agent has let go of the mouse.
    static let release: Double = 1.2

    init() {
        pointerPanel.contentView = pointerView
        tagPanel.contentView = tagView
    }

    // MARK: public

    /// The agent moved the mouse (Quartz coordinates).
    func point(at quartz: CGPoint) {
        guard let primary = NSScreen.screens.first else { return }
        tip = CGPoint(x: quartz.x, y: primary.frame.maxY - quartz.y)
        grab()
    }

    func press(at quartz: CGPoint) {
        point(at: quartz)
        pointerView.press()
        // What was clicked, right where it happened, for a moment ("New Game", "“Best AI”").
        if !actionText.isEmpty {
            tagView.text = actionText
            layout()
            tagPanel.alphaValue = 1
            tagPanel.orderFrontRegardless()
            tagFade?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.25; self.tagPanel.animator().alphaValue = 0
                }
            }
            tagFade = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
        }
    }
    private var tagFade: DispatchWorkItem?

    /// What the agent is about to do ("Click · Dark mode" → "Dark mode"): shown for a moment where it
    /// clicks (a tag that stayed by the pointer all the time was noise).
    func say(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        actionText = clean.isEmpty ? "" : Self.short(clean)
    }

    /// The user moved the mouse: it is theirs again.
    func userMoved() { if shown { hide() } }

    /// The task is over (any way): the agent lets go.
    func finish() { hide(); actionText = "" }

    func hide() {
        letGo?.cancel(); letGo = nil
        shown = false
        SystemCursor.hidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            pointerPanel.animator().alphaValue = 0
            tagPanel.animator().alphaValue = 0
        }
    }

    // MARK: state

    private func grab() {
        layout()
        pointerPanel.alphaValue = 1; pointerPanel.orderFrontRegardless()
        shown = true
        if !PointerView.halo { SystemCursor.hidden = true }  // with the halo, the real arrow is the one that shows
        letGo?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        letGo = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.release, execute: work)
    }

    /// The tag hangs under the arrow's tip, its square corner toward it; it flips left or up near
    /// a screen edge.
    private func layout() {
        guard let tip else { return }
        let screen = NSScreen.screens.first { NSPointInRect(tip, $0.frame) } ?? NSScreen.main
        let v = (screen?.visibleFrame ?? .zero).insetBy(dx: 8, dy: 8)
        let side = PointerView.side
        pointerPanel.setFrame(NSRect(x: tip.x - side / 2, y: tip.y - side / 2, width: side, height: side), display: false)
        guard !tagView.text.isEmpty else { return }
        let size = tagView.fittingSize(maxWidth: min(360, v.width - 40))
        let m = Self.margin
        var x = tip.x + 11, top = tip.y - 17
        var flipX = false, flipY = false
        if x + size.width > v.maxX { x = tip.x - 10 - size.width; flipX = true }
        if top - size.height < v.minY { top = tip.y + 18 + size.height; flipY = true }
        tagView.squareCorner = flipX ? (flipY ? .bottomRight : .topRight) : (flipY ? .bottomLeft : .topLeft)
        tagPanel.setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height).insetBy(dx: -m, dy: -m), display: true)
    }

    /// "Click · Dark mode thumbnail" → "Dark mode thumbnail"; "Type · bonjour" → "“bonjour”".
    nonisolated static func short(_ caption: String) -> String {
        let parts = caption.components(separatedBy: " · ")
        guard parts.count >= 2 else { return caption }
        let verb = parts[0], what = parts.dropFirst().joined(separator: " · ")
        switch verb {
        case "Click", "Double-click", "Right-click", "Hover", "Here": return what
        case "Type": return "“" + what + "”"
        case "Keys": return what
        case "Open": return "Opening " + what
        case "Go to": return what
        default: return caption
        }
    }
}

// MARK: - Tag

/// The small label under the agent's pointer.
final class TagView: LayerView {
    enum Corner { case topLeft, topRight, bottomLeft, bottomRight }

    var text = "" {
        didSet {
            guard text != oldValue else { return }
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.15
            layer?.add(transition, forKey: "content")
            needsDisplay = true
        }
    }
    var squareCorner: Corner = .topLeft { didSet { if squareCorner != oldValue { needsDisplay = true } } }

    private static let padH: CGFloat = 10, padV: CGFloat = 5

    private var body: NSAttributedString {
        let para = NSMutableParagraphStyle(); para.lineBreakMode = .byWordWrapping; para.lineHeightMultiple = 1.1
        let main: [NSAttributedString.Key: Any] = [.font: H.sans(12.5, 500), .foregroundColor: H.paper, .paragraphStyle: para]
        return NSAttributedString(string: text, attributes: main)
    }

    /// Size of the drawn tag (without the shadow margin).
    func fittingSize(maxWidth: CGFloat) -> NSSize {
        let limit = maxWidth - 2 * Self.padH
        let r = body.boundingRect(with: NSSize(width: limit, height: 400), options: [.usesLineFragmentOrigin, .usesFontLeading])
        return NSSize(width: ceil(min(limit, r.width)) + 2 * Self.padH + 1, height: max(22, ceil(r.height) + 2 * Self.padV))
    }

    private var tagRect: NSRect { bounds.insetBy(dx: Companion.margin, dy: Companion.margin) }

    override func draw(_ dirtyRect: NSRect) {
        let r = tagRect
        guard r.width > 0, r.height > 0 else { return }
        let path = Self.shape(r, radius: min(9, r.height / 2), square: squareCorner)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: 0.35); shadow.shadowBlurRadius = 10
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        shadow.set()
        H.ink.withAlphaComponent(0.94).setFill(); path.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor(white: 1, alpha: 0.09).setStroke(); path.lineWidth = 1; path.stroke()

        let textRect = r.insetBy(dx: Self.padH, dy: Self.padV)
        body.draw(
            with: NSRect(x: textRect.minX, y: textRect.minY - 1, width: textRect.width, height: textRect.height + 2),
            options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
    }

    /// A rounded rectangle with one square corner (the one toward the pointer).
    static func shape(_ r: NSRect, radius: CGFloat, square: Corner) -> NSBezierPath {
        let p = NSBezierPath()
        let rTL = square == .topLeft ? 1.5 : radius, rTR = square == .topRight ? 1.5 : radius
        let rBL = square == .bottomLeft ? 1.5 : radius, rBR = square == .bottomRight ? 1.5 : radius
        p.move(to: NSPoint(x: r.minX + rBL, y: r.minY))
        p.line(to: NSPoint(x: r.maxX - rBR, y: r.minY))
        p.appendArc(withCenter: NSPoint(x: r.maxX - rBR, y: r.minY + rBR), radius: rBR, startAngle: 270, endAngle: 360)
        p.line(to: NSPoint(x: r.maxX, y: r.maxY - rTR))
        p.appendArc(withCenter: NSPoint(x: r.maxX - rTR, y: r.maxY - rTR), radius: rTR, startAngle: 0, endAngle: 90)
        p.line(to: NSPoint(x: r.minX + rTL, y: r.maxY))
        p.appendArc(withCenter: NSPoint(x: r.minX + rTL, y: r.maxY - rTL), radius: rTL, startAngle: 90, endAngle: 180)
        p.line(to: NSPoint(x: r.minX, y: r.minY + rBL))
        p.appendArc(withCenter: NSPoint(x: r.minX + rBL, y: r.minY + rBL), radius: rBL, startAngle: 180, endAngle: 270)
        p.close()
        return p
    }
}

// MARK: - Panels

/// Borderless, non-activating, never key, joins every Space and full-screen apps.
final class OverlayPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Pointer

/// Holo Work's agent pointer. The view is centred on the tip, with room for the sparks.
final class PointerView: LayerView {
    static let side: CGFloat = 96
    /// "halo" (default): a violet ring around the real macOS arrow, so only one pointer ever shows (an app in the
    /// background cannot reliably hide the system arrow: over a link, Chrome shows its hand again). "arrow": the
    /// violet Holo arrow drawn on its own, with the system arrow hidden when macOS allows it.
    static var halo: Bool { Preferences.agentPointer != "arrow" }

    private let floater = CALayer()
    private let arrow = CALayer()
    private let ring = CAShapeLayer()
    private let edge = CAShapeLayer()
    private let body = CAShapeLayer()

    var floating = true {
        didSet { if floating != oldValue { updateFloat() } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        guard let root = layer else { return }
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        var t = CGAffineTransform(translationX: c.x, y: c.y)
        let path = H.Pointer.path().copy(using: &t)
        for (shape, color, width) in [(edge, H.Pointer.edge, H.Pointer.edgeWidth), (body, H.Pointer.body, H.Pointer.bodyWidth)] {
            shape.frame = bounds
            shape.path = path
            shape.fillColor = color.cgColor; shape.strokeColor = color.cgColor
            shape.lineWidth = width; shape.lineJoin = .round
            arrow.addSublayer(shape)
        }
        // The press scales around the tip.
        arrow.frame = bounds
        arrow.shadowColor = NSColor.black.cgColor
        arrow.shadowOpacity = 0.35; arrow.shadowRadius = 3; arrow.shadowOffset = CGSize(width: 0, height: -4)
        floater.frame = bounds
        floater.addSublayer(arrow)
        root.addSublayer(floater)
        // The halo: centred on the tip of the real arrow, soft fill, a thin violet edge.
        let r: CGFloat = 17
        ring.frame = bounds
        ring.path = CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil)
        ring.fillColor = H.Pointer.edge.withAlphaComponent(0.16).cgColor
        ring.strokeColor = H.Pointer.edge.withAlphaComponent(0.85).cgColor
        ring.lineWidth = 2
        root.addSublayer(ring)
        arrow.isHidden = Self.halo
        ring.isHidden = !Self.halo
        if Self.halo { floating = false }
        updateFloat()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func updateFloat() {
        floater.removeAnimation(forKey: "float")
        guard floating else { return }
        // float: 2.6 s, up 2.5 pt and back.
        let a = CABasicAnimation(keyPath: "transform.translation.y")
        a.fromValue = 0; a.toValue = 2.5
        a.duration = 1.3; a.autoreverses = true; a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        floater.add(a, forKey: "float")
    }

    /// press: 320 ms, down to 66 % at 40 %, then sparks leave the tip.
    func press() {
        let a = CAKeyframeAnimation(keyPath: "transform.scale")
        a.values = [1, 0.66, 1]; a.keyTimes = [0, 0.4, 1]
        a.duration = H.Pointer.pressMs / 1000
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        if Self.halo { ripple() } else { arrow.add(a, forKey: "press") }
        spark()
    }

    /// The halo's click: a ring that leaves the tip and fades.
    private func ripple() {
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        let wave = CAShapeLayer()
        wave.frame = bounds
        wave.path = CGPath(ellipseIn: CGRect(x: c.x - 17, y: c.y - 17, width: 34, height: 34), transform: nil)
        wave.fillColor = NSColor.clear.cgColor
        wave.strokeColor = H.Pointer.edge.cgColor
        wave.lineWidth = 2
        layer?.addSublayer(wave)
        let scale = CABasicAnimation(keyPath: "transform.scale"); scale.fromValue = 0.6; scale.toValue = 1.9
        let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0.9; fade.toValue = 0
        let g = CAAnimationGroup(); g.animations = [scale, fade]; g.duration = 0.42
        g.timingFunction = CAMediaTimingFunction(name: .easeOut)
        g.isRemovedOnCompletion = false; g.fillMode = .forwards
        // Scale around the tip, not the layer's corner.
        wave.anchorPoint = CGPoint(x: 0.5, y: 0.5); wave.position = c; wave.bounds = bounds
        wave.add(g, forKey: "ripple")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { wave.removeFromSuperlayer() }
    }

    /// Nine short strokes fly out of the tip in the edge's purple, a deeper violet and the body's black.
    private func spark() {
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        let colors = [H.Pointer.edge, H.Pointer.spark, H.Pointer.body]
        let offset = Double.random(in: 0..<(2 * .pi / 9))
        let scale = window?.backingScaleFactor ?? 2
        for i in 0..<9 {
            let angle = offset + Double(i) * 2 * .pi / 9
            let dir = CGPoint(x: cos(angle), y: sin(angle))
            let line = CAShapeLayer()
            line.contentsScale = scale
            line.frame = bounds
            let path = CGMutablePath()
            path.move(to: CGPoint(x: c.x + dir.x * 6, y: c.y + dir.y * 6))
            path.addLine(to: CGPoint(x: c.x + dir.x * 30, y: c.y + dir.y * 30))
            line.path = path
            line.strokeColor = colors[i % 3].cgColor
            line.lineWidth = 2; line.lineCap = .round
            line.strokeStart = 0; line.strokeEnd = 0
            layer?.addSublayer(line)
            let duration = 0.52
            let start = CABasicAnimation(keyPath: "strokeStart"); start.fromValue = 0; start.toValue = 1
            let end = CABasicAnimation(keyPath: "strokeEnd"); end.fromValue = 0.38; end.toValue = 1
            let group = CAAnimationGroup()
            group.animations = [start, end]
            group.duration = duration
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            group.isRemovedOnCompletion = false; group.fillMode = .forwards
            line.add(group, forKey: "spark")
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) { line.removeFromSuperlayer() }
        }
    }
}

/// Hides the system arrow while the agent drives, so only the agent's pointer shows.
/// Needs the "SetsCursorInBackground" connection property.
enum SystemCursor {
    @_silgen_name("_CGSDefaultConnection") private static func defaultConnection() -> Int32
    @_silgen_name("CGSSetConnectionProperty")
    private static func setProperty(_ cid: Int32, _ target: Int32, _ key: CFString, _ value: CFTypeRef) -> Int32
    private static var enabled = false
    private static var isHidden = false
    static var hidden: Bool {
        get { isHidden }
        set {
            guard newValue != isHidden else { return }
            if !enabled {
                let cid = defaultConnection()
                _ = setProperty(cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
                enabled = true
            }
            isHidden = newValue
            if newValue { CGDisplayHideCursor(CGMainDisplayID()) } else { CGDisplayShowCursor(CGMainDisplayID()) }
        }
    }
}
