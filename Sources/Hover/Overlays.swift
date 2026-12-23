import AppKit
import DiveKit
import QuartzCore

/// The request field opens over the orb.
/// Return submits the request, Esc closes the field, and ↑/↓ walk the history.
@MainActor final class Composer: NSObject, NSTextFieldDelegate {
    private final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        /// A press that starts a drag: true keeps it from the views.
        var grabs: ((NSPoint) -> Bool)?
        /// Distance from the press, and whether the button was released.
        var onDrag: ((NSSize, Bool) -> Void)?
        private var press: NSPoint?
        private var dragging = false

        // Before the views: the field would keep the mouse until the button is released.
        // Screen coordinates: the window moves with the drag.
        override func sendEvent(_ event: NSEvent) {
            switch event.type {
            case .leftMouseDown where grabs?(event.locationInWindow) == true:
                press = NSEvent.mouseLocation
                makeKey()
            case .leftMouseDragged where press != nil: moved(ended: false)
            case .leftMouseUp where press != nil:
                moved(ended: true)
                press = nil; dragging = false
            default: super.sendEvent(event)
            }
        }

        private func moved(ended: Bool) {
            guard let press else { return }
            let p = NSEvent.mouseLocation
            let delta = NSSize(width: p.x - press.x, height: p.y - press.y)
            if hypot(delta.width, delta.height) > 4 { dragging = true }
            if dragging { onDrag?(delta, ended) }
        }
    }

    var onSubmit: ((String) -> Void)?
    /// The field opened (true) or closed: the orb steps aside while it is open.
    var onOpenChange: ((Bool) -> Void)?
    /// The orb's capsule on screen: the field unfolds from it and folds back into it.
    var orbFrame: (() -> NSRect)?
    /// Mic button: start or end listening.
    var onVoice: (() -> Void)?
    var voice = false {
        didSet {
            guard voice != oldValue else { return }
            mic.active = voice
            updatePlaceholder()
            updateRing()
        }
    }
    /// Hover asked something: the field is for the answer.
    var asking = false {
        didSet {
            guard asking != oldValue else { return }
            updatePlaceholder()
            updateRing()
        }
    }
    /// Sees whether the user went on to something else after a request, until the field opens again.
    private var elsewhere: Any?
    private var wentElsewhere = false
    /// Microphone level 0…1 while listening: the edge breathes with it.
    func level(_ value: Float) {
        mic.level = CGFloat(value)
        guard voice else { return }
        let target = 1 + min(1, CGFloat(value)) * 0.12
        smoothed = smoothed * 0.6 + target * 0.4
        ringView.breathe(expanded ? 1 : smoothed)
    }
    private var smoothed: CGFloat = 1
    var running = false { didSet { if running != oldValue { updateRing() } } }
    private let panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    /// Everything in the panel. It fades, not the panel, whose frame moves at the same time.
    private let body = ComposerRoot(frame: NSRect(x: 0, y: 0, width: openWidth + 2 * inset, height: height + 2 * inset))
    private let field = RequestField()
    private let mic = MicButton()
    private let glyph = PointerGlyph(frame: NSRect(x: (height - 24) / 2, y: (height - 24) / 2, width: 24, height: 24))
    private let ringView = RingView(frame: .zero)
    private var expanded = false
    /// Unfolding: the text sizes the field once it is open.
    private var unfolding = false
    /// Counts the openings and closings: one that was overtaken must not finish.
    private var motion = 0
    private var history: [String] = Preferences.launcherHistory
    private var historyIndex: Int?
    /// Shared with the orb: the field opens over it.
    private var place = Preferences.orbPlace
    /// The centre of the first line on screen when the current drag began.
    private var dragStart: NSPoint?

    static let height: CGFloat = 40
    static let openWidth: CGFloat = 440
    /// A long request wraps and the shape grows to this many lines, then the text scrolls.
    static let maxLines: CGFloat = 6
    /// The most it grows by, with lines of at most 20 pt.
    static let mostExtra = (maxLines - 1) * 20
    private static let fieldHeight: CGFloat = 22
    /// Room around the shape for its shadow.
    static let inset: CGFloat = 16

    static let unfoldTime = 0.36, foldTime = 0.3
    /// The field takes the orb's place, then gives it back.
    static let coverTime = 0.06, crossTime = 0.12

    var isVisible: Bool { expanded }

    override init() {
        super.init()
        build()
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeIfEmpty() }
        }
    }

    // MARK: open, close

    /// ⌃⌘H: open to type, or give the keyboard back.
    func toggle() {
        if isVisible, expanded, panel.isKeyWindow { release() } else { show() }
    }

    /// Opens the field for the answer to Hover's question. It takes the keyboard only after a request typed here, when the
    /// user has not typed or clicked in another app since: what they write there must not land here.
    func showForReply() { show(takingKeyboard: elsewhere != nil && !wentElsewhere) }

    private func watchElsewhere() {
        stopWatching()
        elsewhere = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != InputDriver.tag else { return }
            MainActor.assumeIsolated { self?.wentElsewhere = true }
        }
    }

    private func stopWatching() {
        if let elsewhere { NSEvent.removeMonitor(elsewhere) }
        elsewhere = nil
        wentElsewhere = false
    }

    /// Opens the field and takes the keyboard.
    func show() { show(takingKeyboard: true) }

    private func show(takingKeyboard: Bool) {
        stopWatching()
        if !expanded { place = Preferences.orbPlace }
        setOpen(true)
        guard takingKeyboard else { return }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        (field.currentEditor() as? NSTextView)?.insertionPointColor = H.iris300
    }

    /// Give the keyboard back to the user's app when a task starts.
    func handOff() { release() }

    /// Fold the field into the orb. The keyboard goes back at once.
    func release() {
        panel.makeFirstResponder(nil)
        guard panel.isVisible else { onOpenChange?(false); return }
        setOpen(false)
    }

    private func closeIfEmpty() {
        guard expanded, field.stringValue.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        release()
    }

    private func setOpen(_ open: Bool) {
        guard open != expanded else { return }
        expanded = open
        unfolding = open
        motion += 1
        let turn = motion
        onOpenChange?(open)  // first: the orb may move to this screen, or to where the field was dragged
        panel.ignoresMouseEvents = !open
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if open {
            if !panel.isVisible {
                body.alphaValue = 0
                panel.setFrame(frame(open: still), display: true)
                body.layoutSubtreeIfNeeded()
                panel.orderFrontRegardless()
            }
            // It takes the orb's place at the orb's size, then unfolds.
            fade(body, to: 1, in: Self.coverTime)
            for view in [glyph, field, mic] { fade(view, to: 1, in: 0.2, after: still ? 0 : Self.coverTime * 2, turn: turn) }
        } else {
            // Only a window that leaves the screen gives the keyboard back; it folds without it.
            if panel.isKeyWindow {
                panel.orderOut(nil); panel.orderFrontRegardless()
                panel.makeFirstResponder(nil)  // coming back, the window selects a draft left in the field
            }
            fade(field, to: 0, in: 0.1)
            // The microphone rides the edge into the orb, which comes back as the field goes.
            for view in [glyph, mic] { fade(view, to: 0, in: 0.16, after: still ? 0 : 0.08, turn: turn) }
            fade(body, to: 0, in: Self.crossTime, after: still ? 0 : Self.foldTime - Self.crossTime, turn: turn)
        }
        let start = open && !still ? Self.coverTime : 0, duration = open ? Self.unfoldTime : Self.foldTime
        let move = { [weak self] in
            guard let self, self.motion == turn, !still else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = duration
                ctx.timingFunction = H.ease
                self.panel.animator().setFrame(self.frame(open: open), display: true)
            }
        }
        if start > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + start, execute: move) } else { move() }
        DispatchQueue.main.asyncAfter(deadline: .now() + start + duration + 0.02) { [weak self] in
            guard let self, self.motion == turn else { return }
            self.unfolding = false
            if open { self.fitText() } else { self.panel.orderOut(nil) }
        }
        updateRing()
    }

    /// `turn`: the opening or closing it belongs to, when it starts later.
    private func fade(_ view: NSView, to alpha: CGFloat, in duration: Double, after delay: Double = 0, turn: Int? = nil) {
        let run = { [weak self] in
            if let turn, self?.motion != turn { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = duration
                view.animator().alphaValue = alpha
            }
        }
        if delay > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: run) } else { run() }
    }

    private func screen() -> NSScreen {
        NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// Its first line is where the orb is (it steps aside while the field is open). A long request grows down from there,
    /// and moves up when it reaches the bottom of the screen.
    private func frame(open: Bool, on screen: NSScreen? = nil) -> NSRect {
        // Two points inside the orb's capsule, which is that much taller than the field on each side.
        if !open, let orb = orbFrame?() { return orb.insetBy(dx: 2 - Self.inset, dy: 2 - Self.inset) }
        let v = (screen ?? self.screen()).visibleFrame
        let shape =
            open ? Self.shape(place, extra: extraHeight(), in: v) : place.frame(size: NSSize(width: Self.height, height: Self.height), in: v)
        return shape.insetBy(dx: -Self.inset, dy: -Self.inset)
    }

    /// The open field with this much height beyond its first line.
    static func shape(_ place: OrbPlace, extra: CGFloat, in screen: NSRect) -> NSRect {
        var shape = place.frame(size: NSSize(width: openWidth, height: height), in: screen)
        shape.origin.y = max(shape.minY - extra, screen.minY + OrbPlace.margin)
        shape.size.height += extra
        return shape
    }

    /// The bar moves from anywhere but the microphone and the text already typed (a drag selects it).
    func grabs(_ point: NSPoint) -> Bool {
        guard expanded, let bar = field.superview else { return false }
        let p = bar.convert(point, from: nil)
        guard bar.bounds.contains(p), !mic.frame.contains(p) else { return false }
        return !field.frame.contains(p) || (field.currentEditor()?.string ?? field.stringValue).isEmpty
    }

    /// `delta`: how far the pointer is from where the drag began.
    func drag(by delta: NSSize, ended: Bool) {
        guard expanded, let screen = panel.screen else { dragStart = nil; return }
        let start = dragStart ?? NSPoint(x: panel.frame.midX, y: panel.frame.maxY - Self.inset - Self.height / 2)
        dragStart = ended ? nil : start
        let v = screen.visibleFrame, center = NSPoint(x: start.x + delta.width, y: start.y + delta.height)
        place = OrbPlace(center: center, size: NSSize(width: Self.openWidth, height: Self.height), in: v)
        // A long request against the lower edge: the orb goes back to that edge, not to the height of the first line.
        if center.y - Self.height / 2 - extraHeight() <= v.minY + OrbPlace.margin { place = OrbPlace(x: place.x, y: 1) }
        if ended { Preferences.orbPlace = place }
        panel.setFrame(frame(open: true, on: screen), display: true)
    }

    /// Height the text needs beyond its first line.
    private func extraHeight() -> CGFloat {
        guard let cell = field.cell else { return 0 }
        func height(_ text: String) -> CGFloat {
            let probe = cell.copy() as! NSTextFieldCell
            probe.stringValue = text
            return probe.cellSize(forBounds: NSRect(x: 0, y: 0, width: field.frame.width, height: .greatestFiniteMagnitude)).height
        }
        let one = height("X"), line = height("X\nX") - one
        let text = field.currentEditor()?.string ?? field.stringValue
        return min(max(0, height(text.isEmpty ? "X" : text) - one), line * (Self.maxLines - 1)).rounded(.up)
    }

    /// Follows the text while it is edited.
    private func fitText() {
        guard expanded, !unfolding else { return }
        let target = frame(open: true, on: panel.screen)
        if panel.frame != target { panel.setFrame(target, display: true) }
        guard let editor = field.currentEditor() else { return }
        editor.scrollRangeToVisible(editor.selectedRange)
    }

    private func setText(_ text: String) {
        field.stringValue = text
        field.currentEditor()?.moveToEndOfDocument(nil)
        fitText()
    }

    // MARK: build

    private func build() {
        panel.level = .statusBar
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let i = Self.inset, h = Self.height, w = Self.openWidth
        body.onClickClosed = { [weak self] in self?.show() }
        body.isOpen = { [weak self] in self?.expanded ?? false }
        panel.grabs = { [weak self] in self?.grabs($0) ?? false }
        panel.onDrag = { [weak self] in self?.drag(by: $0, ended: $1) }
        body.autoresizesSubviews = true
        let shape = NSRect(x: i, y: i, width: w, height: h)

        let shadow = ShadowView(frame: shape)
        shadow.autoresizingMask = [.width, .height]
        // Liquid Glass casts its own, and would show this one through.
        if #available(macOS 26.0, *) { shadow.isHidden = true }
        body.addSubview(shadow)

        let glass = NSView(frame: shape)
        glass.autoresizingMask = [.width, .height]
        let backdrop = GlassBackdrop()
        backdrop.frame = glass.bounds
        backdrop.radius = h / 2
        backdrop.autoresizingMask = [.width, .height]
        glass.addSubview(backdrop)
        body.addSubview(glass)

        ringView.frame = shape
        ringView.autoresizingMask = [.width, .height]
        body.addSubview(ringView)

        // The mark sits where the orb's centre is when folded.
        glyph.alphaValue = 0
        glyph.autoresizingMask = [.minYMargin]
        glass.addSubview(glyph)

        field.frame = NSRect(x: 40, y: (h - Self.fieldHeight) / 2, width: w - 40 - 42, height: Self.fieldHeight)
        setPlaceholder("Ask Hover")
        field.font = H.sans(15, 500)
        field.textColor = H.paper
        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.cell?.wraps = true; field.cell?.isScrollable = false
        field.lineBreakMode = .byWordWrapping
        field.delegate = self
        // Fixed width: the closed button is narrower than the margins, and autoresizing would not
        // restore the room kept for the mic.
        field.autoresizingMask = [.height]
        field.alphaValue = 0
        glass.addSubview(field)

        mic.frame = NSRect(x: w - 6 - 30, y: (h - 30) / 2, width: 30, height: 30)
        mic.action = { [weak self] in self?.onVoice?() }
        mic.toolTip = "Listen (⌃H)"
        mic.autoresizingMask = [.minXMargin]
        mic.alphaValue = 0
        glass.addSubview(mic)

        panel.setContentSize(body.frame.size)
        panel.contentView = body
        panel.setFrame(frame(open: false), display: false)
        updateRing()
    }

    private func updateRing() {
        ringView.mode = voice ? .listening : running || asking ? .active : .rest
        if !voice { ringView.breathe(1); smoothed = 1 }
    }

    private func updatePlaceholder() {
        setPlaceholder(voice ? "Listening… or type" : asking ? Phrases.shown("Reply to Hover") : "Ask Hover")
    }

    private func setPlaceholder(_ text: String) {
        field.placeholderAttributedString = NSAttributedString(
            string: text,
            attributes: [
                .foregroundColor: H.steel, .font: H.sans(15, 500),
            ])
    }

    // MARK: keys

    func controlTextDidBeginEditing(_ obj: Notification) {
        (field.currentEditor() as? NSTextView)?.insertionPointColor = H.iris300
    }

    func controlTextDidChange(_ obj: Notification) { fitText() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return true }
            history.removeAll { $0 == text }
            history.append(text)
            if history.count > 50 { history.removeFirst(history.count - 50) }
            Preferences.launcherHistory = history
            historyIndex = nil
            field.stringValue = ""
            release()
            watchElsewhere()
            onSubmit?(text)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            field.stringValue = ""
            release(); return true
        // The history starts where the text ends: inside a long request, ↑/↓ move between its lines.
        case #selector(NSResponder.moveUp(_:)):
            guard !history.isEmpty, caretIsOnEdgeLine(textView, top: true) else { return false }
            let i = max(0, (historyIndex ?? history.count) - 1)
            historyIndex = i; setText(history[i])
            return true
        case #selector(NSResponder.moveDown(_:)):
            guard let i = historyIndex, caretIsOnEdgeLine(textView, top: false) else { return false }
            if i + 1 < history.count { historyIndex = i + 1; setText(history[i + 1]) } else { historyIndex = nil; setText("") }
            return true
        default:
            return false
        }
    }

    private func caretIsOnEdgeLine(_ view: NSTextView, top: Bool) -> Bool {
        let caret = view.firstRect(forCharacterRange: view.selectedRange(), actualRange: nil)
        let edge = NSRange(location: top ? 0 : (view.string as NSString).length, length: 0)
        return abs(caret.midY - view.firstRect(forCharacterRange: edge, actualRange: nil).midY) < 2
    }
}

/// The request's text. When it scrolls, the edge that hides lines fades instead of showing a slice of one.
final class RequestField: NSTextField {
    private let fade = CAGradientLayer()
    private var scrolling: NSObjectProtocol?
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.mask = fade
        // The field editor and its clip view come and go with the focus.
        scrolling = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: nil, queue: nil) { [weak self] note in
            guard Thread.isMainThread, let clip = note.object as? NSClipView else { return }
            MainActor.assumeIsolated {
                if let self, clip.isDescendant(of: self) { self.updateFade() }
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let scrolling { NotificationCenter.default.removeObserver(scrolling) } }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); needsLayout = true }
    override func layout() { super.layout(); updateFade() }

    private func updateFade() {
        // The editor's clip view is a little larger than the field.
        let margin: CGFloat = 6
        let area = bounds.insetBy(dx: -margin, dy: -margin)
        var above = false, below = false
        if let editor = currentEditor(), let clip = editor.superview as? NSClipView {
            above = clip.bounds.minY > 4
            below = editor.frame.maxY - clip.bounds.maxY > 4
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        fade.frame = area
        fade.colors = [above ? NSColor.clear : .black, .black, .black, below ? .clear : .black].map(\.cgColor)
        fade.locations = [margin + 3, margin + 5, area.height - margin - 4, area.height - margin - 2].map { NSNumber(value: Double($0 / area.height)) }
        CATransaction.commit()
    }
}

/// The composer's background: a click on the closed button opens it. When open, the hand over the mark
/// says that the bar moves.
final class ComposerRoot: NSView {
    var onClickClosed: (() -> Void)?
    var isOpen: (() -> Bool)?
    override func resetCursorRects() {
        let i = Composer.inset
        addCursorRect(NSRect(x: i, y: i, width: Composer.height, height: bounds.height - 2 * i), cursor: .openHand)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseUp(with event: NSEvent) {
        if isOpen?() == false { onClickClosed?() } else { super.mouseUp(with: event) }
    }
}

/// A soft drop shadow under the capsule, following its size.
final class ShadowView: NSView {
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); needsLayout = true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.4; layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: -4)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        let radius = min(bounds.height, Composer.height) / 2
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
}

/// The capsule's edge: a hairline at rest, Iris while listening, a softer Iris while a task runs.
final class RingView: LayerView {
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); needsLayout = true }
    enum Mode { case rest, listening, active }
    var mode: Mode = .rest { didSet { if mode != oldValue { apply() } } }
    private let edge = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        edge.fillColor = nil
        layer?.addSublayer(edge)
        apply()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let radius = min(r.height, Composer.height - 1) / 2
        let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
        edge.frame = bounds; edge.path = path
        CATransaction.commit()
    }

    /// Listening: the edge swells a little with the voice (around its centre).
    func breathe(_ scale: CGFloat) {
        CATransaction.begin(); CATransaction.setAnimationDuration(0.08)
        edge.transform = CATransform3DMakeScale(scale, scale, 1)
        CATransaction.commit()
    }

    private func apply() {
        switch mode {
        case .rest: edge.strokeColor = NSColor(white: 1, alpha: 0.1).cgColor; edge.lineWidth = 1
        case .listening: edge.strokeColor = H.iris300.cgColor; edge.lineWidth = 1.5
        case .active: edge.strokeColor = H.iris300.withAlphaComponent(0.6).cgColor; edge.lineWidth = 1
        }
    }
}

/// The agent's pointer as a small static mark (the composer's identity).
final class PointerGlyph: LayerView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        let s: CGFloat = 0.62
        var t = CGAffineTransform(translationX: bounds.midX - 4, y: bounds.midY + 5).scaledBy(x: s, y: s)
        let path = H.Pointer.path().copy(using: &t)
        for (color, width) in [(H.Pointer.edge, H.Pointer.edgeWidth * s), (H.Pointer.body, H.Pointer.bodyWidth * s)] {
            let l = CAShapeLayer()
            l.frame = bounds; l.path = path
            l.fillColor = color.cgColor; l.strokeColor = color.cgColor
            l.lineWidth = width; l.lineJoin = .round
            layer?.addSublayer(l)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The composer's microphone: a Graphite disc; during a voice session an Iris ring that breathes
/// with the voice.
final class MicButton: LayerView {
    var action: (() -> Void)?
    var active = false { didSet { if active != oldValue { refresh() } } }
    var level: CGFloat = 0 {
        didSet {
            guard active else { return }
            let target = 1 + min(1, level) * 0.22
            smoothed = smoothed * 0.6 + target * 0.4
            CATransaction.begin(); CATransaction.setAnimationDuration(0.08)
            ring.transform = CATransform3DMakeScale(smoothed, smoothed, 1)
            CATransaction.commit()
        }
    }
    private var smoothed: CGFloat = 1
    private var hover = false { didSet { refresh() } }
    private let disc = CAShapeLayer()
    private let ring = CAShapeLayer()
    private let icon = SymbolView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.addSublayer(ring)
        layer?.addSublayer(disc)
        addSubview(icon)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        refresh()
    }
    convenience init() { self.init(frame: NSRect(x: 0, y: 0, width: 36, height: 36)) }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        disc.frame = bounds; ring.frame = bounds
        disc.path = CGPath(ellipseIn: bounds.insetBy(dx: 3, dy: 3), transform: nil)
        ring.path = CGPath(ellipseIn: bounds.insetBy(dx: 1, dy: 1), transform: nil)
        icon.frame = bounds
        CATransaction.commit()
    }

    private func refresh() {
        disc.fillColor = (active ? H.graphite : (hover ? H.graphite.blended(withFraction: 0.12, of: .white)! : H.graphite)).cgColor
        disc.strokeColor = NSColor(white: 1, alpha: 0.08).cgColor; disc.lineWidth = 1
        ring.fillColor = NSColor.clear.cgColor
        ring.strokeColor = H.iris300.cgColor; ring.lineWidth = 2
        ring.isHidden = !active
        if !active { ring.transform = CATransform3DIdentity; smoothed = 1 }
        icon.show(
            active ? "mic.fill" : "mic", size: 15, weight: .medium, color: active ? H.paper : H.limestone, label: "Microphone")
        needsLayout = true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { action?() }
    }

}
