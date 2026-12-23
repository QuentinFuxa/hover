import AppKit
import DiveKit

/// Quartz global (top-left origin) → AppKit global (bottom-left origin).
@MainActor private func appKit(_ p: CGPoint) -> CGPoint {
    let h = NSScreen.screens.first?.frame.height ?? 0
    return CGPoint(x: p.x, y: h - p.y)
}

/// Ink: drawings for the user only. One click-through panel per screen.
/// Hover's screenshots exclude its own windows, so the model never sees them.
@MainActor final class InkOverlay {
    private struct Item { let shape: InkEvent.Shape; let color: NSColor; let id: String? }
    private var items: [Item] = []
    private var windows: [NSPanel] = []

    func handle(_ event: InkEvent) {
        switch event {
        case .add(let shape, let color, let id):
            if let id { items.removeAll { $0.id == id } }
            items.append(Item(shape: shape, color: Self.color(color), id: id))
        case .clear(let id):
            if let id { items.removeAll { $0.id == id } } else { items.removeAll() }
        }
        redraw()
    }

    private func redraw() {
        if items.isEmpty { windows.forEach { $0.orderOut(nil) }; return }
        if windows.count != NSScreen.screens.count {
            windows.forEach { $0.close() }
            windows = NSScreen.screens.map { screen in
                let w = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
                w.ignoresMouseEvents = true
                w.level = .screenSaver
                w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                w.contentView = InkView()
                return w
            }
        }
        for (w, screen) in zip(windows, NSScreen.screens) {
            w.setFrame(screen.frame, display: false)
            let view = w.contentView as! InkView
            view.origin = screen.frame.origin
            view.items = items.map { ($0.shape, $0.color) }
            view.needsDisplay = true
            w.orderFrontRegardless()
        }
    }

    /// Iris for the agent's own marks; plain colours only when the model asks for them.
    static func color(_ name: String) -> NSColor {
        switch name {
        case "purple", "blue": H.iris300
        case "orange": .systemOrange;
        case "yellow": .systemYellow;
        case "green": .systemGreen
        case "pink": .systemPink;
        case "white": H.paper;
        case "black": H.ink;
        case "gray": H.steel
        default: .systemRed
        }
    }
}

private final class InkView: NSView {
    var origin: CGPoint = .zero
    var items: [(InkEvent.Shape, NSColor)] = []

    private func local(_ p: CGPoint) -> CGPoint {
        let g = MainActor.assumeIsolated { appKit(p) }
        return CGPoint(x: g.x - origin.x, y: g.y - origin.y)
    }

    override func draw(_ dirtyRect: NSRect) {
        for (shape, color) in items {
            let path = NSBezierPath()
            path.lineWidth = 3; path.lineCapStyle = .round; path.lineJoinStyle = .round
            switch shape {
            case .rect(let r):
                let a = local(CGPoint(x: r.minX, y: r.maxY))
                path.appendRoundedRect(CGRect(x: a.x, y: a.y, width: r.width, height: r.height), xRadius: 8, yRadius: 8)
            case .circle(let c, let radius):
                let p = local(c)
                path.appendOval(in: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2))
            case .line(let a, let b):
                path.move(to: local(a)); path.line(to: local(b))
            case .arrow(let a, let b):
                let p = local(a), q = local(b)
                path.move(to: p); path.line(to: q)
                let angle = atan2(q.y - p.y, q.x - p.x)
                for side in [-1.0, 1.0] {
                    path.move(to: q)
                    path.line(to: CGPoint(x: q.x - 18 * cos(angle + side * .pi / 7), y: q.y - 18 * sin(angle + side * .pi / 7)))
                }
            case .label(let at, let text):
                // A Graphite chip with a dot of the mark's colour.
                let p = local(at)
                let attrs: [NSAttributedString.Key: Any] = [.font: H.sans(14, 500), .foregroundColor: H.paper]
                let size = (text as NSString).boundingRect(with: CGSize(width: 320, height: 400), options: [.usesLineFragmentOrigin], attributes: attrs).size
                let box = CGRect(x: p.x, y: p.y - size.height - 14, width: size.width + 38, height: size.height + 14)
                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow(); shadow.shadowColor = NSColor(white: 0, alpha: 0.4); shadow.shadowBlurRadius = 10
                shadow.shadowOffset = NSSize(width: 0, height: -3); shadow.set()
                H.graphite.setFill()
                NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2).fill()
                NSGraphicsContext.restoreGraphicsState()
                color.setFill()
                NSBezierPath(ovalIn: CGRect(x: box.minX + 13, y: box.midY - 3, width: 6, height: 6)).fill()
                (text as NSString).draw(
                    with: CGRect(x: box.minX + 27, y: box.minY + 7, width: size.width + 2, height: size.height),
                    options: [.usesLineFragmentOrigin], attributes: attrs)
                continue
            }
            // An Ink underlay keeps the stroke readable on any background (no glow).
            let under = path.copy() as! NSBezierPath
            under.lineWidth = path.lineWidth + 3
            H.ink.withAlphaComponent(0.45).setStroke(); under.stroke()
            color.setStroke(); path.stroke()
        }
    }
}

/// The question before an action that needs the user's yes, next to where it will happen. It stays until they answer: nothing goes by itself.
@MainActor final class ConfirmPill {
    private var panel: NSPanel?
    private var answered: ((Bool) -> Void)?
    private var keyMonitor: Any?

    func ask(_ question: UserAsk.Question, answered: @escaping (Bool) -> Void) {
        close()
        self.answered = answered
        let label = NSTextField(wrappingLabelWithString: question.text)
        label.font = H.sans(13, 500)
        label.textColor = H.paper
        label.maximumNumberOfLines = 3
        label.isSelectable = false
        let detail = NSTextField(labelWithString: question.detail)
        detail.font = H.sans(12)
        detail.textColor = H.steel
        detail.lineBreakMode = .byTruncatingMiddle
        detail.isHidden = question.detail.isEmpty
        let cancel = ChipButton(title: question.french ? "Annuler" : "Cancel", filled: false) { [weak self] in self?.finish(false) }
        let yes = ChipButton(title: question.french ? "Oui" : "Yes", filled: true) { [weak self] in self?.finish(true) }

        let buttons = cancel.intrinsicContentSize.width + yes.intrinsicContentSize.width + 48
        // A little more than the text: at its exact width, one line is measured as two.
        let room = min(320, max(150, ceil(max(label.intrinsicContentSize.width, detail.isHidden ? 0 : detail.intrinsicContentSize.width)) + 6))
        label.preferredMaxLayoutWidth = room
        let words = NSStackView(views: [label, detail])
        words.orientation = .vertical; words.alignment = .leading; words.spacing = 2
        detail.widthAnchor.constraint(lessThanOrEqualToConstant: room).isActive = true
        let stack = NSStackView(views: [words, cancel, yes])
        stack.spacing = 10; stack.edgeInsets = NSEdgeInsets(top: 9, left: 16, bottom: 9, right: 10)
        stack.alignment = .centerY

        let bg = NSView()
        bg.wantsLayer = true
        bg.layer?.backgroundColor = H.graphite.cgColor
        bg.layer?.cornerRadius = 22; bg.layer?.cornerCurve = .continuous
        bg.layer?.borderWidth = 1; bg.layer?.borderColor = NSColor(white: 1, alpha: 0.08).cgColor
        bg.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: bg.leadingAnchor), stack.trailingAnchor.constraint(equalTo: bg.trailingAnchor),
            stack.topAnchor.constraint(equalTo: bg.topAnchor), stack.bottomAnchor.constraint(equalTo: bg.bottomAnchor),
        ])
        let lines = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: room, height: 200)).height ?? 0
        let size = NSSize(width: ceil(room + buttons), height: max(44, ceil(lines + (detail.isHidden ? 0 : detail.intrinsicContentSize.height + 2) + 20)))

        // Below the target, clamped to its screen; above it when there is no room. Without a target, at the bottom of the screen in use.
        let target = question.point.map(appKit)
        let screen = target.flatMap { t in NSScreen.screens.first { $0.frame.contains(t) } } ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        var frame = CGRect(origin: CGPoint(x: visible.midX - size.width / 2, y: visible.minY + 96), size: size)
        if let target {
            frame.origin = CGPoint(x: target.x - size.width / 2, y: target.y - 36 - size.height)
            if frame.minY < visible.minY { frame.origin.y = target.y + 36 }
            frame.origin.x = min(max(frame.minX, visible.minX + 8), visible.maxX - size.width - 8)
        }

        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.level = .screenSaver
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = bg
        p.orderFrontRegardless()
        panel = p
        // Esc cancels even though the target app keeps keyboard focus.
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if e.keyCode == 53 { Task { @MainActor in self?.finish(false) } }
        }
    }

    /// The answer given here.
    func finish(_ yes: Bool) {
        let answered = answered
        close()
        answered?(yes)
    }

    /// Answered elsewhere: by voice, in the text field, or the task is over.
    func close() {
        answered = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        panel?.orderOut(nil); panel = nil
    }
}

/// A text button for the confirm pill: "Yes" is the one Paper chip, "Cancel" plain Limestone text.
final class ChipButton: NSView {
    private let title: String, filled: Bool, action: () -> Void
    init(title: String, filled: Bool, action: @escaping () -> Void) {
        self.title = Phrases.shown(title); self.filled = filled; self.action = action
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }
    private var attrs: [NSAttributedString.Key: Any] { [.font: H.sans(13, 500), .foregroundColor: filled ? H.ink : H.limestone] }
    override var intrinsicContentSize: NSSize {
        let s = (title as NSString).size(withAttributes: attrs)
        return NSSize(width: ceil(s.width) + 24, height: 26)
    }
    override func draw(_ dirtyRect: NSRect) {
        if filled { H.paper.setFill(); NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill() }
        let s = (title as NSString).size(withAttributes: attrs)
        (title as NSString).draw(at: NSPoint(x: (bounds.width - s.width) / 2, y: (bounds.height - s.height) / 2), withAttributes: attrs)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
    }
}
