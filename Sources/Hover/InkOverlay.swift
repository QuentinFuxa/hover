import AppKit
import DiveKit

/// What Holo draws over the user's screen. One click-through panel per screen, only while there is something on it.
/// Hover's screenshots exclude its own windows, so the model never sees them.
@MainActor final class InkOverlay {
    private var marks: [ScreenMark] = []
    private var windows: [NSPanel] = []

    func show(_ marks: [ScreenMark]) {
        self.marks = marks
        guard !marks.isEmpty else {
            windows.forEach { $0.close() }
            windows = []
            return
        }
        if windows.count != NSScreen.screens.count {
            windows.forEach { $0.close() }
            windows = NSScreen.screens.map { screen in
                let w = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false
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
            (w.contentView as? InkView)?.show(marks, on: screen)
            w.orderFrontRegardless()
        }
    }

    /// Iris for the agent's own marks; plain colours only when the model asks for them.
    static func color(_ name: String?) -> NSColor {
        switch name {
        case nil, "purple": H.iris300
        case "blue": .systemBlue
        case "orange": .systemOrange
        case "yellow": .systemYellow
        case "green": .systemGreen
        case "pink": .systemPink
        case "white": H.paper
        case "black": H.ink
        case "gray": H.steel
        default: .systemRed
        }
    }
}

/// The marks of one screen. The strokes are its own, the words are in drops of the orb's glass.
private final class InkView: NSView {
    private var marks: [ScreenMark] = []
    private var chips: [InkChip] = []
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ all: [ScreenMark], on screen: NSScreen) {
        let size = screen.frame.size
        func local(_ p: CGPoint) -> CGPoint {
            let g = NSScreen.point(p)
            return CGPoint(x: g.x - screen.frame.minX, y: size.height - (g.y - screen.frame.minY))
        }
        let whole = CGRect(origin: .zero, size: size)
        marks = all.compactMap { mark in
            var here = mark
            (here.from, here.to) = (local(mark.from), local(mark.to))
            return whole.intersects(here.box.insetBy(dx: -1, dy: -1)) ? here : nil
        }
        chips.forEach { $0.removeFromSuperview() }
        chips = []
        var taken: [CGRect] = []
        for mark in marks where !mark.text.isEmpty || mark.done {
            let chip = InkChip(mark, room: min(mark.large ? 640 : 340, size.width / 2))
            // What the others show stays in view: all of a box, the end of an arrow.
            let others = marks.filter { $0 != mark && ![.line, .text].contains($0.kind) }.map {
                $0.kind == .arrow ? CGRect(origin: $0.to, size: .zero).insetBy(dx: -24, dy: -24) : $0.outline
            }
            let place = MarkPlace.words(chip.size, of: mark, in: whole, taken: taken + (mark.kind == .text ? [] : others))
            taken.append(place)
            chip.put(place)
            addSubview(chip)
            chips.append(chip)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        for mark in marks {
            let path = NSBezierPath()
            path.lineWidth = mark.large ? 5 : 3; path.lineCapStyle = .round; path.lineJoinStyle = .round
            switch mark.kind {
            case .text: continue
            case .box: path.appendRoundedRect(mark.outline, xRadius: 8, yRadius: 8)
            case .circle: path.appendOval(in: mark.outline)
            case .line:
                path.move(to: mark.from); path.line(to: mark.to)
            case .arrow:
                path.move(to: mark.from); path.line(to: mark.to)
                let angle = atan2(mark.to.y - mark.from.y, mark.to.x - mark.from.x), head: CGFloat = mark.large ? 26 : 18
                for side in [-1.0, 1.0] {
                    path.move(to: mark.to)
                    path.line(to: CGPoint(x: mark.to.x - head * cos(angle + side * .pi / 7), y: mark.to.y - head * sin(angle + side * .pi / 7)))
                }
            }
            // An Ink underlay keeps the stroke readable on any background (no glow).
            let under = path.copy() as! NSBezierPath
            under.lineWidth = path.lineWidth + 3
            H.ink.withAlphaComponent(0.45).setStroke(); under.stroke()
            InkOverlay.color(mark.color).setStroke(); path.stroke()
        }
    }
}

/// The words of a mark, in a drop of their own size.
private final class InkChip: NSView {
    private let skin = Skin(frame: .zero), label: NSTextField
    /// Without its shadow.
    let size: CGSize
    private let inset: CGSize
    private var words: CGSize
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(_ mark: ScreenMark, room: CGFloat) {
        let font = mark.large ? H.sans(30, 600) : H.sans(14, 500)
        label = NSTextField(wrappingLabelWithString: (mark.done ? "✓ " : "") + mark.text)
        label.font = font
        label.isSelectable = false
        // A mark of a colour of its own has words of that colour only when it is nothing but words. Black would not show on the glass.
        let own = mark.kind == .text && mark.color != nil && mark.color != "black"
        label.textColor = own ? InkOverlay.color(mark.color) : H.paper
        if mark.done { label.textColor = label.textColor?.withAlphaComponent(0.6) }
        inset = mark.large ? CGSize(width: 22, height: 12) : CGSize(width: 14, height: 8)
        let need = label.attributedStringValue.boundingRect(
            with: CGSize(width: room - 2 * inset.width - 6, height: 2000), options: [.usesLineFragmentOrigin, .usesFontLeading])
        words = CGSize(width: ceil(need.width) + 6, height: ceil(need.height))
        size = CGSize(width: words.width + 2 * inset.width - 4, height: words.height + 2 * inset.height)
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(skin)
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }

    func put(_ place: CGRect) {
        let edge = Skin.shadow
        frame = place.insetBy(dx: -edge, dy: -edge)
        skin.frame = bounds
        let body = CGRect(x: edge, y: edge, width: place.width, height: place.height)
        skin.show(Outline.body(body, radius: min(18, place.height / 2)), orb: CGMutablePath(), lit: 0)
        label.frame = CGRect(x: body.minX + inset.width - 2, y: body.minY + inset.height, width: words.width, height: words.height)
    }
}
