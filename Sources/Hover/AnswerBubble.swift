import AppKit
import CoreText
import DiveKit
import QuartzCore
import simd

/// A glass caption for the current question. It shows the complete reply while the pointer rests on it; the orb keeps it.
/// It can be dragged anywhere on its screen, and the next answers open there. Its cross closes it.
@MainActor final class AnswerBubble {
    /// The user closed the caption.
    var onClose: (() -> Void)?

    private let panel = OverlayClickPanel()
    private let caption = AnswerCaption()
    private var playback: Task<Void, Never>?
    private var text = ""
    private var final = false
    /// A question: it stays until the user answers.
    private var stays = false
    /// The reply being written when the user closed it: the rest of it stays closed.
    private var closed: String?
    private var visible = 0
    private var viewFrame = NSRect.zero
    private var reducedMotion = false
    /// The place kept for the folded caption, `foldedLines` high.
    private var folded = NSRect.zero
    private var open = false
    /// The tallest folded caption so far: it never shrinks while it writes.
    private var tallest: CGFloat = 0
    /// Where the user dropped it (the folded place's origin), until Hover quits.
    private var dropped: NSPoint?
    /// The folded place's origin when the current drag began.
    private var dragStart: NSPoint?
    /// Where the agent last put the pointer: resting there, it is not the user's.
    private var agentPoint: NSPoint?

    /// What moves: the glass on screen, how far its text is scrolled, and its opacity.
    private struct Pose {
        var frame = NSRect.zero
        var scroll: CGFloat = 0
        var alpha: CGFloat = 0

        var vector: SIMD8<Double> { [frame.minX, frame.minY, frame.width, frame.height, scroll, alpha, 0, 0] }
        init() {}
        init(frame: NSRect, scroll: CGFloat, alpha: CGFloat) { self.frame = frame; self.scroll = scroll; self.alpha = alpha }
        init(_ v: SIMD8<Double>) { self.init(frame: NSRect(x: v[0], y: v[1], width: v[2], height: v[3]), scroll: v[4], alpha: v[5]) }
    }
    private var pose = Pose()
    private var target = Pose()
    private var velocity = SIMD8<Double>()
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    private var leaving: Task<Void, Never>?

    var isPreviewing: Bool { playback != nil && !final }
    /// What a click on the caption does. A caption that offers something gives way to any other.
    private var action: (() -> Void)?
    var isFree: Bool { playback == nil || action != nil }
    /// The last character of a final reply is on screen.
    var onWritten: (() -> Void)?
    /// The caption answers a question asked beside a running task: the task's own progress leaves it up.
    private(set) var aside = false

    init() {
        panel.level = .statusBar
        panel.isOpaque = false
        panel.hasShadow = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = caption
        caption.onDrag = { [weak self] in self?.drag(by: $0, ended: $1) }
        caption.onScroll = { [weak self] in self?.scroll(by: $0) }
        caption.onClose = { [weak self] in self?.close() }
        caption.onPress = { [weak self] in
            guard let action = self?.action else { return }
            self?.dismiss()
            action()
        }
    }

    private func close() {
        guard playback != nil else { return }
        let rest = final ? nil : text
        dismiss()
        closed = rest
        onClose?()
    }

    /// `delta`: how far the pointer is from where the drag began.
    func drag(by delta: NSSize, ended: Bool) {
        guard playback != nil else { dragStart = nil; return }
        let start = dragStart ?? folded.origin
        dragStart = ended ? nil : start
        let origin = Self.clamp(NSPoint(x: start.x + delta.width, y: start.y + delta.height), size: folded.size, in: viewFrame)
        let dx = origin.x - folded.minX, dy = origin.y - folded.minY
        folded.origin = origin
        dropped = origin
        pose.frame = pose.frame.offsetBy(dx: dx, dy: dy)
        target.frame = target.frame.offsetBy(dx: dx, dy: dy)
        panel.setFrameOrigin(NSPoint(x: panel.frame.minX + dx, y: panel.frame.minY + dy))
        if ended { retarget(); followPointer() }
    }

    private static func clamp(_ p: NSPoint, size: NSSize, in screen: NSRect) -> NSPoint {
        NSPoint(
            x: max(screen.minX, min(p.x, screen.maxX - size.width)).rounded(),
            y: max(screen.minY, min(p.y, screen.maxY - size.height)).rounded())
    }

    /// The agent's pointer (Quartz coordinates) moves or presses: its clicks go through to the app below.
    func agentPointer(at quartz: CGPoint) {
        guard let top = NSScreen.screens.first?.frame.maxY else { return }
        agentPoint = NSPoint(x: quartz.x, y: top - quartz.y)
        if dragStart == nil { panel.ignoresMouseEvents = true }
    }

    /// Only the user's pointer on the caption can take hold of it; everywhere else clicks pass through.
    private func followPointer() {
        guard dragStart == nil else { return }
        let p = NSEvent.mouseLocation
        let agents = agentPoint.map { hypot($0.x - p.x, $0.y - p.y) < 3 } ?? false
        let through = !hovered || agents
        let onCross = caption.point(at: through ? nil : NSPoint(x: p.x - panel.frame.minX, y: p.y - panel.frame.minY))
        guard panel.ignoresMouseEvents != through || onCross else { return }
        panel.ignoresMouseEvents = through
        (through || caption.crossHot ? NSCursor.arrow : .openHand).set()
    }

    /// The parser supplies cumulative prefixes, so a partial escape can be
    /// skipped, and finishing never starts the same sentence a second time.
    func update(_ answer: String, final: Bool, aside: Bool = false, stays: Bool = false, action: (() -> Void)? = nil) {
        let reply = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty else { dismiss(); return }
        if let closed {
            let same = reply.utf8.starts(with: closed.utf8)
            self.closed = same && !final ? closed : nil
            if same { return }
        }
        if self.final || self.aside != aside || !reply.utf8.starts(with: text.utf8) { dismiss() }
        if playback == nil {
            let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
            guard let screen else { return }
            gone()
            viewFrame = screen.visibleFrame
            reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
        if text != reply || self.final != final {
            text = reply
            caption.prepare(reply, complete: final, width: AnswerCaption.size(in: viewFrame).width)
        }
        self.final = final
        self.aside = aside
        self.stays = stays
        self.action = action
        guard playback == nil else { return }
        playback = Task { [weak self] in await self?.play() }
    }

    func dismiss() {
        closed = nil
        guard playback != nil else { return }
        playback?.cancel()
        playback = nil
        panel.ignoresMouseEvents = true
        if caption.point(at: nil) { NSCursor.arrow.set() }
        dragStart = nil
        visible = 0
        text = ""
        final = false
        aside = false
        action = nil
        guard panel.isVisible, !reducedMotion else { gone(); return }
        move(to: Self.away(target))
        leaving = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 240_000_000)
            if !Task.isCancelled { self?.gone() }
        }
    }

    /// Off screen at once, ready for the next answer.
    private func gone() {
        leaving?.cancel()
        leaving = nil
        link?.invalidate()
        link = nil
        velocity = .zero
        panel.orderOut(nil)
        open = false
        tallest = 0
        caption.reset()
    }

    /// The task moved on: its own caption goes, an answer given beside it stays for its reading time.
    func taskMoved() {
        if !aside, playback != nil { dismiss() }
    }

    /// Clicks pass through the panel until the pointer is on it, so it gets no mouse events: compare positions instead.
    private var hovered: Bool { panel.isVisible && target.frame.contains(NSEvent.mouseLocation) }

    // MARK: Motion

    /// Slightly smaller, lower and clear: where it comes from and goes to.
    private static func away(_ pose: Pose) -> Pose {
        let dx = pose.frame.width * 0.03, dy = min(8, pose.frame.height * 0.08)
        return Pose(frame: pose.frame.insetBy(dx: dx, dy: dy).offsetBy(dx: 0, dy: -dy - 4), scroll: pose.scroll, alpha: 0)
    }

    /// Folded: the last lines, on the same lower edge. Open: all of it, growing upwards from there, and moving down only
    /// when the screen is too short above. The text then stays still while the glass uncovers it.
    private func rest() -> Pose {
        tallest = max(tallest, caption.foldedHeight)
        let all = caption.shownHeight
        let height = open ? max(tallest, min(all, viewFrame.height * 0.7)) : tallest
        let y = max(viewFrame.minY + 8, min(folded.minY, viewFrame.maxY - height - 8))
        let frame = NSRect(x: (folded.midX - caption.width / 2).rounded(), y: open ? y : folded.minY, width: caption.width, height: height)
        // Too long for the screen: open at its start, and scroll.
        return Pose(frame: frame, scroll: open && height < all ? 0 : all - height, alpha: 1)
    }

    private func retarget() {
        let pose = rest()
        if pose.vector != target.vector { move(to: pose) }
    }

    private func scroll(by delta: CGFloat) {
        guard open, dragStart == nil else { return }
        let most = max(0, caption.shownHeight - target.frame.height)
        target.scroll = max(0, min(most, target.scroll - delta))
        pose.scroll = target.scroll
        velocity[4] = 0
        apply()
    }

    private func move(to next: Pose) {
        target = next
        // The panel only grows, so the glass inside it never jumps.
        let room = target.frame.union(pose.frame).insetBy(dx: -AnswerCaption.inset, dy: -AnswerCaption.inset).integral
        if !panel.frame.contains(room) { panel.setFrame(panel.isVisible ? panel.frame.union(room) : room, display: true) }
        guard !reducedMotion else { pose = target; apply(); return }
        apply()
        guard link == nil else { return }
        lastFrame = 0
        link = caption.displayLink(target: self, selector: #selector(step(_:)))
        link?.add(to: .main, forMode: .common)
    }

    /// A spring without bounce: a new target mid-way keeps the speed, so the pointer can come and go.
    @objc private func step(_ link: CADisplayLink) {
        let dt = lastFrame == 0 ? 1.0 / 60 : min(0.05, link.timestamp - lastFrame)
        lastFrame = link.timestamp
        let speed = playback == nil ? 30.0 : 19.0
        let away = pose.vector - target.vector
        let push = (velocity + speed * away) * dt
        let left = exp(-speed * dt)
        velocity = (velocity - speed * push) * left
        let now = (away + push) * left
        // Points settle under a fifth of one; the opacity has its own scale.
        let settled = simd_reduce_max(simd_abs(now)) < 0.2 && abs(now[5]) < 0.01 && simd_reduce_max(simd_abs(velocity)) < 4
        pose = settled ? target : Pose(target.vector + now)
        if settled {
            velocity = .zero
            link.invalidate()
            self.link = nil
        }
        apply()
    }

    private func apply() {
        panel.alphaValue = max(0, min(1, pose.alpha))
        caption.place(pose.frame.offsetBy(dx: -panel.frame.minX, dy: -panel.frame.minY), scroll: pose.scroll)
    }

    // MARK: Playback

    private func play() async {
        do {
            // Look up geometry away from the model stream while the first tokens arrive.
            let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            let field = Task.detached { Self.focusedControl(pid: pid, top: top) }
            try await Task.sleep(nanoseconds: 65_000_000)
            let control = await field.value
            guard !Task.isCancelled else { return }
            // Placed once, clear of the pointer. It then stays put unless the user drags it.
            let place = Preferences.orbPlace
            let orb = place.frame(size: NSSize(width: Composer.openWidth, height: StatusOrb.height), in: viewFrame)
            let list = place.card(size: NSSize(width: StatusOrb.cardWidth, height: Self.listHeight), gap: StatusOrb.gap, from: orb, in: viewFrame)
            folded = Self.placement(
                in: viewFrame, size: AnswerCaption.size(in: viewFrame), mouse: NSEvent.mouseLocation, focus: control,
                orb: orb.union(Composer.shape(place, extra: Composer.mostExtra, in: viewFrame)), list: list, dropped: dropped)
            caption.lockWidth(known: final)
            while !Task.isCancelled {
                // Leave the last cluster in the buffer until the next fragment
                // confirms it (combining accents and emoji can span chunks).
                let ready = max(0, caption.count - (final ? 0 : 1))
                let previous = visible
                // The pointer on a finished reply asks for all of it now.
                // Otherwise each frame writes a third of what is waiting: the caption keeps up with Holo, without jumps.
                visible = reducedMotion || (final && hovered) ? ready : min(ready, visible + max(1, (ready - visible) / 3))
                let done = final && visible == ready
                if visible != previous || done {
                    caption.reveal(visible, writing: !done)
                    if visible > 0, !panel.isVisible {
                        pose = Self.away(rest())
                        retarget()
                        panel.orderFrontRegardless()
                    } else if panel.isVisible {
                        retarget()
                    }
                }
                if done { break }
                followPointer()
                try await Task.sleep(nanoseconds: 16_000_000)
            }
            if !aside { onWritten?() }
            // Reading time starts after the last character, never at the first token.
            // Under the pointer it unfolds and stays; once the pointer leaves, it folds and goes a little later.
            var end = Date() + min(30, 4.5 + Double(caption.count) / 20)
            var seen = Date.distantPast
            while stays || Date() < end {
                followPointer()
                if dragStart == nil {
                    if hovered { seen = Date() }
                    // A pointer that only slips off the edge does not fold it.
                    let wanted = Date().timeIntervalSince(seen) < 0.2
                    if wanted != open { open = wanted; retarget() }
                }
                if open || dragStart != nil { end = max(end, Date() + 4) }
                try await Task.sleep(nanoseconds: 33_000_000)
            }
            if !Task.isCancelled { dismiss() }
        } catch {
            // A new turn cancelled this playback.
        }
    }

    /// The room kept for the orb's activity list, which can open once the caption is placed: a request, a few steps, an answer.
    private static let listHeight: CGFloat = 320

    /// Prefer the lower centre, above the Dock, then just above the pointer or field found there.
    /// Clear of the orb and of the field that opens over it for a reply, however long the reply, and of its activity list when another place is free.
    /// The place where the user dropped it comes first, unless the pointer is there or it is on another screen.
    /// A fixed envelope avoids jumping between positions as the answer wraps.
    static func placement(
        in screen: NSRect, size: NSSize, mouse: NSPoint, focus: NSRect?, orb: NSRect, list: NSRect, dropped: NSPoint? = nil
    ) -> NSRect {
        if let dropped {
            let place = NSRect(origin: dropped, size: size)
            if screen.contains(NSPoint(x: place.midX, y: place.midY)), !place.insetBy(dx: -24, dy: -20).contains(mouse) {
                return NSRect(origin: clamp(dropped, size: size, in: screen), size: size)
            }
        }
        let x = (screen.midX - size.width / 2).rounded()
        let bottom = screen.minY + min(76, screen.height * 0.075) + 14
        var raised = bottom + size.height + 24
        if let focus, focus.maxY < screen.midY { raised = max(raised, focus.maxY + 12) }
        let orb = orb.insetBy(dx: -12, dy: -12)
        if NSRect(x: x, y: bottom, width: size.width, height: raised + size.height - bottom).intersects(orb) { raised = max(raised, orb.maxY) }
        var choices = [bottom, raised].map {
            NSRect(origin: NSPoint(x: x, y: max(screen.minY, min($0.rounded(), screen.maxY - size.height))), size: size)
        }
        if screen.width > size.width + 48 {
            for edge in [screen.minX + 16, screen.maxX - size.width - 16] {
                choices.append(NSRect(origin: NSPoint(x: edge, y: choices[0].minY), size: size))
            }
        }
        let clear = choices.filter { !$0.insetBy(dx: -24, dy: -20).contains(mouse) }
        let free = clear.filter { !$0.intersects(orb) }
        let open = free.filter { !(focus?.intersects($0) ?? false) }
        return open.first { !$0.intersects(list) } ?? open.first ?? free.first ?? clear.first ?? choices[0]
    }

    /// Use the caret or a compact focused control, without reading its contents.
    nonisolated private static func focusedControl(pid: pid_t?, top: CGFloat) -> NSRect? {
        guard AXIsProcessTrusted(), let pid else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.04)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &value) == .success,
            let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.04)
        var range: CFTypeRef?, bounds: CFTypeRef?
        var rect = CGRect.zero
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &range) == .success,
            let range, AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString, range, &bounds) == .success,
            let bounds, CFGetTypeID(bounds) == AXValueGetTypeID(),
            AXValueGetValue(bounds as! AXValue, .cgRect, &rect), rect.height > 0
        {
            rect = rect.insetBy(dx: -36, dy: -12)
        } else {
            var position: CFTypeRef?, size: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
                AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
                let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
                AXValueGetValue(position as! AXValue, .cgPoint, &rect.origin),
                AXValueGetValue(size as! AXValue, .cgSize, &rect.size), rect.height < 220
            else { return nil }
        }
        return NSRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// The glass, the text on it and its cross. It wraps with the words already received and reveals whole grapheme
/// clusters; the bubble moves the glass and scrolls the text.
final class AnswerCaption: NSView {
    /// Room for the shadow around the glass.
    static let inset: CGFloat = 18
    private static let radius: CGFloat = 16
    fileprivate static let left: CGFloat = 16, right: CGFloat = 36, top: CGFloat = 12, foldedLines = 8

    var onDrag: ((NSSize, Bool) -> Void)?
    var onScroll: ((CGFloat) -> Void)?
    var onClose: (() -> Void)?
    var onPress: (() -> Void)?

    private let glass: NSView
    /// Ink over the glass: its own tint is too light for white text over a white page.
    private let shade = NSView()
    /// Holds the text and fades it at the edges it is cut by.
    private let sheet = NSView()
    private let fade = CAGradientLayer()
    private let page = AnswerPage()
    private let cross = CloseCross(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
    private var area = NSRect.zero
    private var press: NSPoint?
    private var dragging = false
    private var onCross = false
    private(set) var width: CGFloat = 0

    init() {
        if #available(macOS 26.0, *) {
            let liquid = NSGlassEffectView()
            liquid.cornerRadius = Self.radius
            liquid.tintColor = H.ink.withAlphaComponent(0.5)
            glass = liquid
            shade.wantsLayer = true
            shade.layer?.backgroundColor = H.ink.withAlphaComponent(0.58).cgColor
            shade.layer?.cornerRadius = Self.radius
            shade.layer?.cornerCurve = .continuous
        } else {
            glass = GlassView(radius: Self.radius)
        }
        super.init(frame: .zero)
        wantsLayer = true
        appearance = NSAppearance(named: .darkAqua)
        sheet.wantsLayer = true
        fade.startPoint = CGPoint(x: 0.5, y: 1)
        fade.endPoint = CGPoint(x: 0.5, y: 0)
        sheet.layer?.mask = fade
        sheet.addSubview(page)
        [glass, shade, sheet, cross].forEach { addSubview($0) }
        cross.onPress = { [weak self] in self?.onClose?() }
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Pointer

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        guard area.contains(p) else { return nil }
        return cross.frame.insetBy(dx: -4, dy: -4).contains(p) ? cross : self
    }
    // Screen coordinates: the window moves with the drag.
    override func mouseDown(with event: NSEvent) {
        press = NSEvent.mouseLocation
        NSCursor.closedHand.set()
    }
    override func mouseDragged(with event: NSEvent) { moved(ended: false) }
    override func mouseUp(with event: NSEvent) {
        moved(ended: true)
        let clicked = press != nil && !dragging
        press = nil; dragging = false
        NSCursor.openHand.set()
        if clicked { onPress?() }
    }
    private func moved(ended: Bool) {
        guard let press else { return }
        let p = NSEvent.mouseLocation
        let delta = NSSize(width: p.x - press.x, height: p.y - press.y)
        if hypot(delta.width, delta.height) > 4 { dragging = true }
        if dragging { onDrag?(delta, ended) }
    }
    override func accessibilityPerformPress() -> Bool { onPress?(); return onPress != nil }
    override func scrollWheel(with event: NSEvent) {
        onScroll?(event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * AnswerPage.line)
    }

    var crossHot: Bool { onCross }
    /// The user's pointer in the view (nil: elsewhere). True when it came on or off the cross.
    func point(at p: NSPoint?) -> Bool {
        let was = onCross
        onCross = p.map { cross.frame.insetBy(dx: -4, dy: -4).contains($0) } ?? false
        cross.look = onCross ? .hot : p == nil ? .quiet : .near
        return was != onCross
    }

    // MARK: Text

    var count: Int { page.count }
    static func size(in screen: NSRect) -> NSSize {
        NSSize(width: min(470, screen.width - 24), height: min(CGFloat(foldedLines) * AnswerPage.line + 2 * top, screen.height))
    }
    /// The glass around everything written so far, and around its last lines.
    var shownHeight: CGFloat { page.shownHeight + 2 * Self.top }
    var foldedHeight: CGFloat { page.height(last: Self.foldedLines) + 2 * Self.top }

    func reset() {
        page.reset()
        width = 0
        setAccessibilityLabel(nil)
    }

    func prepare(_ text: String, complete: Bool, width: CGFloat) {
        page.prepare(AnswerMarkdown.lines(text, complete: complete), width: width - Self.left - Self.right)
        if self.width == 0 { self.width = width }
    }

    func lockWidth(known: Bool) {
        if known { width = min(width, page.longest + Self.left + Self.right) }
    }

    func reveal(_ visible: Int, writing: Bool) {
        page.reveal(visible, writing: writing)
        guard !writing else { return }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(page.plain)
    }

    /// `scroll`: how much of the text is above the glass.
    func place(_ frame: NSRect, scroll: CGFloat) {
        area = frame
        glass.frame = frame
        shade.frame = frame
        sheet.frame = frame
        page.frame = NSRect(
            x: Self.left, y: frame.height - Self.top + scroll - page.fullHeight, width: page.frame.width, height: page.fullHeight)
        // Centred on the first line.
        cross.setFrameOrigin(NSPoint(x: frame.maxX - 10 - cross.frame.width, y: frame.maxY - Self.top - AnswerPage.line / 2 - cross.frame.height / 2))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = CGRect(origin: .zero, size: frame.size)
        // A line cut by the edge is gone before it, and whole past the margin.
        let height = max(1, frame.height)
        let clear = min(0.5, Self.top * 0.85 / height), full = min(0.5, (Self.top + 3) / height)
        // Fades in with the first points scrolled.
        func cut(_ hidden: CGFloat) -> CGColor { CGColor(gray: 0, alpha: 1 - max(0, min(1, hidden / 12))) }
        fade.locations = [clear, full, 1 - full, 1 - clear].map { NSNumber(value: Double($0)) }
        fade.colors = [cut(scroll), CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 1), cut(shownHeight - scroll - frame.height)]
        CATransaction.commit()
    }
}

/// The formatted answer, laid out once and drawn up to the last revealed character. Core Text offsets are UTF-16 offsets.
private final class AnswerPage: NSView {
    static let line: CGFloat = 20
    private static let gap: CGFloat = 8, indent: CGFloat = 16, size: CGFloat = 13.5

    private struct Row {
        var text: NSAttributedString
        /// Where each grapheme cluster ends in `text`.
        var ends: [Int]
        /// Clusters before this row.
        var start: Int
        var x: CGFloat
        var y: CGFloat
        var marker: NSAttributedString?
    }
    private var rows: [Row] = []
    private var shown = 0
    private var writing = false
    private(set) var count = 0
    private(set) var plain = ""

    override var isFlipped: Bool { true }

    var fullHeight: CGFloat { rows.last.map { $0.y + Self.line } ?? 0 }
    private var shownRows: ArraySlice<Row> { rows.prefix { $0.start < shown } }
    var shownHeight: CGFloat { shownRows.last.map { $0.y + Self.line } ?? Self.line }
    func height(last lines: Int) -> CGFloat { shownRows.suffix(lines).first.map { shownHeight - $0.y } ?? Self.line }
    var longest: CGFloat { ceil(rows.map { $0.x + $0.text.size().width }.max() ?? 0) }

    func reset() {
        rows = []
        shown = 0
        count = 0
        plain = ""
        writing = false
        needsDisplay = true
    }

    func prepare(_ lines: [AnswerMarkdown.Line], width: CGFloat) {
        rows = []
        count = 0
        plain = lines.map { ($0.marker.map { $0 + " " } ?? "") + $0.runs.map(\.text).joined() }.joined(separator: "\n")
        var y: CGFloat = 0
        for line in lines {
            if line.gap { y += Self.gap }
            let text = NSMutableAttributedString()
            for run in line.runs { text.append(NSAttributedString(string: run.text, attributes: Self.style(run, title: line.title))) }
            let marker = line.marker.map { NSAttributedString(string: $0, attributes: [.font: H.sans(Self.size, 500), .foregroundColor: H.iris200]) }
            var x = CGFloat(line.level) * Self.indent
            if let marker { x += Self.room(for: marker) }
            let typesetter = CTTypesetterCreateWithAttributedString(text)
            let letters = Array(text.string)
            var offset = 0, index = 0
            while index < letters.count {
                let from = offset, first = index
                let end = offset + max(1, CTTypesetterSuggestLineBreak(typesetter, offset, Double(width - x)))
                var ends: [Int] = []
                repeat {
                    offset += letters[index].utf16.count
                    index += 1
                    ends.append(offset - from)
                } while offset < end && index < letters.count
                rows.append(
                    Row(
                        text: text.attributedSubstring(from: NSRange(location: from, length: offset - from)), ends: ends, start: count, x: x, y: y,
                        marker: first == 0 ? marker : nil))
                count += ends.count
                y += Self.line
            }
        }
        setFrameSize(NSSize(width: width + 16, height: fullHeight))
        needsDisplay = true
    }

    /// The bullets of a list, or its numbers up to 9, share one margin.
    private static func room(for marker: NSAttributedString) -> CGFloat {
        marker.string == "•" ? indent : max(20, ceil(marker.size().width) + 6)
    }

    private static func style(_ run: AnswerMarkdown.Run, title: Bool) -> [NSAttributedString.Key: Any] {
        let strong = run.bold || title
        var style: [NSAttributedString.Key: Any] = [
            .font: run.code ? H.mono(size - 1) : H.sans(size, strong ? 600 : 450),
            .foregroundColor: strong ? H.paper : H.paper.withAlphaComponent(0.88),
        ]
        // Plus Jakarta Sans ships no italic.
        if run.italic { style[.obliqueness] = 0.16 }
        return style
    }

    func reveal(_ visible: Int, writing: Bool) {
        shown = visible
        self.writing = writing
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let visible = shownRows
        let base = H.sans(Self.size, 450)
        // One baseline per line, whatever its fonts.
        let baseline = ((Self.line + base.ascender + base.descender) / 2).rounded()
        func put(_ text: NSAttributedString, x: CGFloat, y: CGFloat) {
            text.draw(with: NSRect(x: x, y: y + baseline, width: 0, height: 0), options: [])
        }
        for (i, row) in visible.enumerated() where dirtyRect.intersects(NSRect(x: 0, y: row.y, width: bounds.width, height: Self.line)) {
            let clusters = min(row.ends.count, shown - row.start)
            let text = row.text.attributedSubstring(from: NSRange(location: 0, length: row.ends[clusters - 1]))
            if let marker = row.marker { put(marker, x: row.x - Self.room(for: marker), y: row.y) }
            put(text, x: row.x, y: row.y)
            if writing, i == visible.count - 1 {
                H.iris200.setFill()
                NSBezierPath(ovalIn: NSRect(x: row.x + text.size().width + 5, y: row.y + Self.line / 2 - 3, width: 6, height: 6)).fill()
            }
        }
    }
}

/// The small cross: quiet, clearer once the pointer is on the caption, on a disc once it is on the cross.
private final class CloseCross: LayerView {
    enum Look { case quiet, near, hot }
    var look = Look.quiet { didSet { if look != oldValue { paint() } } }
    var onPress: (() -> Void)?
    private let disc = CALayer()
    private let lines = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        disc.frame = bounds
        disc.cornerRadius = bounds.width / 2
        let arms = bounds.insetBy(dx: 6.5, dy: 6.5)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: arms.minX, y: arms.minY)); path.addLine(to: CGPoint(x: arms.maxX, y: arms.maxY))
        path.move(to: CGPoint(x: arms.minX, y: arms.maxY)); path.addLine(to: CGPoint(x: arms.maxX, y: arms.minY))
        lines.frame = bounds
        lines.path = path
        lines.lineWidth = 1.4
        lines.lineCap = .round
        lines.fillColor = nil
        layer?.addSublayer(disc)
        layer?.addSublayer(lines)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Close")
        paint()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func paint() {
        disc.backgroundColor = H.paper.withAlphaComponent(look == .hot ? 0.18 : 0).cgColor
        lines.strokeColor = H.paper.withAlphaComponent(look == .hot ? 1 : look == .near ? 0.75 : 0.4).cgColor
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.insetBy(dx: -4, dy: -4).contains(convert(event.locationInWindow, from: nil)) { onPress?() }
    }
    override func accessibilityPerformPress() -> Bool { onPress?(); return true }
}
