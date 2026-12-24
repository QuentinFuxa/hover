import AppKit
import DiveKit
import QuartzCore

/// The one place that says what Hover is doing: at the top of the screen under the menu bar, until the user drags it.
/// - the orb alone: idle, microphone off (graphite) or listening (Iris, with the voice);
/// - the orb and a capsule of words: "Listening", "Working" or "Waiting for you" (`CalmState`), or each word heard and
///   each step with live captions;
/// - a result card when a task stops or fails.
/// - a microphone badge on the orb: slashed grey = Hover cannot hear you; Iris = it listens;
///   filled Iris = it hears you speaking right now.
/// A click on the orb shows the request and its answer, or opens the field to type while an error shows; a click
/// on the card closes it. A right click opens Hover's menu. The orb can be dragged anywhere, its card gliding after it.
@MainActor final class StatusOrb {
    enum Kind { case stopped, failed }

    /// The field to type a request.
    var onOpen: (() -> Void)?
    /// "Microphone" or "Stop microphone" in the list under the orb: start or end listening.
    var onMic: (() -> Void)?
    /// A click on the orb, before it shows the list: true when it was handled (setup missing).
    var onOrbClick: (() -> Bool)?
    /// "Quit" in the list under the orb.
    var onQuit: (() -> Void)?
    /// The menu a right click on the orb opens.
    var onMenu: (() -> NSMenu)?

    /// A notice with a time has gone.
    var onNoticeOver: (() -> Void)?

    private let panel = OverlayClickPanel()
    private let root = FlippedView()
    private let pill = GlassView(radius: StatusOrb.height / 2)
    private let orb = ThinkingOrbView(frame: NSRect(x: 0, y: 0, width: StatusOrb.orbSize, height: StatusOrb.orbSize))
    /// Cuts the words at the capsule's edge while it widens.
    private let words = FlippedView()
    private let label = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let card = ResultCard()
    private let mic = MicBadge(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
    private let details = ActivityPanel()
    private var detailsShown = false
    private var conversation = Conversation()
    /// Since when the pointer rests on the open exchange.
    private var restingSince: CFTimeInterval?
    private var text = ""
    private var cardShown = false
    private var cardTimer: DispatchWorkItem?
    private var textTimer: DispatchWorkItem?
    private var hiddenForComposer = false

    static let height: CGFloat = 44
    static let orbSize: CGFloat = 36
    static let inset: CGFloat = 18
    static let gap: CGFloat = 10
    static let cardWidth: CGFloat = 380

    init() {
        panel.level = .statusBar
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = root
        root.wantsLayer = true
        root.addSubview(card)
        root.addSubview(pill)
        orb.state = .waiting; orb.ink = .steel
        root.addSubview(orb)  // above the glass, not inside it
        root.addSubview(mic)
        for (f, font, color) in [(label, H.sans(13, 500), H.paper), (detail, H.mono(11), H.steel)] {
            f.font = font; f.textColor = color
            f.lineBreakMode = .byTruncatingTail
            f.maximumNumberOfLines = 1
            words.addSubview(f)
        }
        words.wantsLayer = true
        words.layer?.masksToBounds = true
        pill.addSubview(words)
        card.isHidden = true
        card.onClick = { [weak self] in self?.hideCard() }
        root.addSubview(details)
        details.isHidden = true
        details.onClick = { [weak self] in self?.toggleDetails() }
        // The cards hang from the orb: dragging one moves both.
        card.onDrag = { [weak self] in self?.drag(by: $0, ended: $1) }
        details.onDrag = { [weak self] in self?.drag(by: $0, ended: $1) }
        details.onType = { [weak self] in
            self?.toggleDetails(); self?.onOpen?()
        }
        details.onOpen = { [weak self] in self?.openExchange($0) }
        details.onMic = { [weak self] in
            self?.toggleDetails(); self?.onMic?()
        }
        // A click on the orb shows the last request and its answer.
        // While an error shows, it opens the field to try again.
        pill.onClick = { [weak self] in
            guard let self else { return }
            if self.onOrbClick?() == true { return }
            if self.conversation.current.failed, self.cardShown || self.detailsShown {
                if self.detailsShown { self.toggleDetails() } else { self.hideCardNow() }
                self.onOpen?()
            } else {
                self.toggleDetails()
            }
        }
        pill.onDrag = { [weak self] in self?.drag(by: $0, ended: $1) }
        pill.onMenu = { [weak self] in self?.onMenu?() }
        details.onQuit = { [weak self] in self?.onQuit?() }
        settle()
        panel.orderFrontRegardless()
        // Another resolution, a display unplugged, the Dock moved or resized: back to its place on what is left.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settle() }
        }
    }

    // MARK: state

    /// What the orb shows (Cilo's thinking-orb states) and in which ink.
    var state: ThinkingOrbView.State {
        get { orb.state }
        set { orb.state = newValue; shimmer(newValue == .thinking || newValue == .planning) }
    }

    /// While Holo thinks, a soft light runs across the capsule's words (Magic UI's Animated Shiny Text).
    private let shine = CAGradientLayer()
    private func shimmer(_ on: Bool) {
        label.wantsLayer = true
        guard let layer = label.layer else { return }
        if !on { layer.mask = nil; shine.removeAllAnimations(); return }
        guard layer.mask == nil else { return }
        let dim = NSColor.black.withAlphaComponent(0.55).cgColor
        shine.colors = [dim, dim, NSColor.black.cgColor, dim, dim]
        shine.locations = [0, 0.46, 0.5, 0.54, 1]
        shine.startPoint = CGPoint(x: 0, y: 0.5); shine.endPoint = CGPoint(x: 1, y: 0.5)
        // A band far wider than the words (at most ~360 pt), so it always covers them and needs no resizing
        // as they change; only its bright middle (160 pt) shows as it runs across.
        let band: CGFloat = 2000
        shine.frame = CGRect(x: -band / 2, y: -10, width: band, height: 40)
        layer.mask = shine
        let run = CABasicAnimation(keyPath: "position.x")
        run.fromValue = -120
        run.toValue = 480
        run.duration = 1.8
        run.repeatCount = .infinity
        run.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
        shine.add(run, forKey: "shine")
    }
    var ink: ThinkingOrbView.Ink {
        get { orb.ink }
        set { orb.ink = newValue }
    }
    func level(_ v: Float) { orb.level = Double(min(1, max(0, v))); mic.level = CGFloat(v) }
    /// The microphone: off (Hover cannot hear), listening, or hearing the user now.
    var micState: MicBadge.State {
        get { mic.state }
        set { mic.state = newValue; details.listening = newValue != .off }
    }

    /// The words in the capsule (nil: the orb alone). `hold` clears them after that many seconds.
    func say(_ words: String?, detail more: String? = nil, quiet: Bool = false, hold: Double? = nil) {
        textTimer?.cancel(); textTimer = nil
        let new = words.map { Phrases.shown($0) } ?? ""
        label.stringValue = new
        label.textColor = quiet ? H.steel : H.paper
        detail.stringValue = more.map { Phrases.shown($0) } ?? ""
        if new != text { text = new; animate() }
        if let hold {
            let work = DispatchWorkItem { [weak self] in
                self?.say(nil); self?.onNoticeOver?()
            }
            textTimer = work
            DispatchQueue.main.asyncAfter(deadline: .now() + hold, execute: work)
        }
    }

    /// Words that go by themselves are up: what Hover is doing waits until they are read.
    var noticing: Bool { textTimer != nil }
    func endNotice() {
        guard noticing else { return }
        say(nil)
        onNoticeOver?()
    }

    /// Show why a task stopped or failed, unless the open activity list already shows it.
    func result(_ kind: Kind, title: String, body: String, long: Bool) {
        if detailsShown { return }
        card.set(kind: kind, title: Phrases.shown(title), body: Phrases.shown(body))
        card.expanded = false
        cardShown = true
        hang(card)
        card.layoutSubtreeIfNeeded()
        card.pop()
        cardTimer?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hideCard() }
        cardTimer = work
        // A long task finished while the user looked elsewhere: the card waits for them.
        DispatchQueue.main.asyncAfter(deadline: .now() + (long ? 60 : min(16, 6 + Double(body.count) * 0.05)), execute: work)
    }

    /// Reading the card: it unfolds and stays; it folds back and leaves a little after the pointer goes.
    private func hoverCard(_ inside: Bool) {
        guard cardShown, card.expanded != inside else { return }
        card.expanded = inside
        cardTimer?.cancel(); cardTimer = nil
        if !inside {
            let work = DispatchWorkItem { [weak self] in self?.hideCard() }
            cardTimer = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
        }
        animate()
    }

    func hideCard() {
        guard cardShown else { return }
        cardTimer?.cancel(); cardTimer = nil
        cardShown = false
        animate()
    }

    /// The last request and the answers before it, kept up to date (shown when the orb is clicked).
    func update(_ c: Conversation) {
        // Something new was asked: back to the latest exchange.
        if c.current.id != conversation.current.id { details.opened = nil }
        conversation = c
        guard detailsShown else { return }
        details.show(c)
        animate()
    }

    /// Reading the list: a long request or answer unfolds once the pointer rests on it, not on its way to the exchanges
    /// below, which would move. It folds back when the pointer leaves the list.
    private func hoverDetails(at p: NSPoint?) {
        guard detailsShown else { return }
        guard let p else {
            restingSince = nil
            if details.expanded { unfoldDetails(false) }
            return
        }
        guard !details.expanded, details.isOnOpenExchange(root.convert(p, to: details)) else { restingSince = nil; return }
        let now = CACurrentMediaTime()
        if let since = restingSince, now - since > 0.25 { unfoldDetails(true) } else { restingSince = restingSince ?? now }
    }

    private func unfoldDetails(_ unfold: Bool) {
        details.expanded = unfold
        details.show(conversation, fading: true)
        animate()
    }

    /// A click on an earlier exchange opens it in place, whole; the one that was open takes one line.
    private func openExchange(_ id: UUID) {
        details.open(id)
        unfoldDetails(true)
    }

    func toggleDetails() {
        detailsShown.toggle()
        details.expanded = false; details.opened = nil
        restingSince = nil
        if detailsShown {
            hideCardNow()
            details.show(conversation)
            hang(details)
        } else {
            animate()
        }
    }

    private func hideCardNow() {
        cardTimer?.cancel(); cardTimer = nil
        cardShown = false
        animate()
    }

    /// The capsule on screen once its current move ends.
    var capsule: NSRect { place.frame(size: NSSize(width: target.pillWidth, height: Self.height), in: screen().visibleFrame) }

    /// The field is open over the same spot: the orb steps aside. They cross while the field is
    /// the orb's size: through the glass, one would show behind the other.
    func setHidden(_ hidden: Bool) {
        hiddenForComposer = hidden
        // The field may have been dragged: come back under it.
        if !hidden, place != Preferences.orbPlace {
            place = Preferences.orbPlace
            settle()
        }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        DispatchQueue.main.asyncAfter(deadline: .now() + (still || hidden ? 0 : Composer.foldTime - Composer.crossTime)) { [weak self] in
            guard let self, self.hiddenForComposer == hidden else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = hidden ? Composer.coverTime : Composer.crossTime
                for view in [self.pill, self.orb, self.mic] as [NSView] { view.animator().alphaValue = hidden ? 0 : 1 }
            }
        }
        followPointer()
    }

    /// While the agent works, its clicks pass through the orb to the app below. The user can still click and drag it.
    var passThrough = false { didSet { if passThrough != oldValue { followPointer() } } }
    /// Where the agent last put the pointer, on screen.
    private var agentPoint: NSPoint?

    /// The agent's pointer (Quartz coordinates) comes near: the orb gets out of its way (fades and
    /// lets clicks through to the app under it), and comes back once the pointer has left.
    func agentPointer(at quartz: CGPoint) {
        guard let primary = NSScreen.screens.first else { return }
        let p = NSPoint(x: quartz.x, y: primary.frame.maxY - quartz.y)
        agentPoint = p
        let zone = area.insetBy(dx: -70, dy: -70)
        guard zone.contains(p), dragStart == nil else { return }
        dodge()
    }

    private var dodging = false
    private var comeBack: DispatchWorkItem?
    private func dodge() {
        comeBack?.cancel()
        if !dodging {
            dodging = true
            followPointer()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                panel.animator().alphaValue = 0
            }
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.dodging = false
            self.followPointer()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                self.panel.animator().alphaValue = 1
            }
        }
        comeBack = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    private var pointerTimer: Timer?
    /// The window is as wide as the open card, wider while something moves, and takes every click in its frame, even where it is clear.
    /// So while a card is open or the agent works, it takes the mouse only when the pointer is on the orb or the card.
    /// It gets no mouse events the rest of the time: compare positions instead.
    private func followPointer() {
        let watching = hanging != nil || link != nil || passThrough
        if !watching {
            pointerTimer?.invalidate(); pointerTimer = nil
        } else if pointerTimer == nil {
            let timer = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.followPointer() }
            }
            RunLoop.main.add(timer, forMode: .common)
            pointerTimer = timer
        }
        if dodging || (hiddenForComposer && !cardShown && !detailsShown) { panel.ignoresMouseEvents = true; return }
        guard watching else { panel.ignoresMouseEvents = false; return }
        // A press or a drag stays with the window it began in.
        guard NSEvent.pressedMouseButtons == 0 else { return }
        let mouse = NSEvent.mouseLocation
        let p = root.convert(panel.convertPoint(fromScreen: mouse), from: nil)
        let onCard = hanging?.frame.contains(p) ?? false
        // The agent never clicks where one of Hover's windows takes the mouse, and it does not see the orb: let it through.
        let agents = passThrough && agentPoint.map { hypot($0.x - mouse.x, $0.y - mouse.y) < 3 } ?? false
        let through = agents || !(onCard || pill.frame.contains(p))
        if panel.ignoresMouseEvents != through { panel.ignoresMouseEvents = through }
        if detailsShown { hoverDetails(at: onCard ? p : nil) } else { hoverCard(onCard) }
    }

    /// Geometry, for checking the layout (hover://orbdebug).
    func debugInfo() -> [String: Any] {
        func r(_ v: NSRect) -> String { "\(Int(v.minX)),\(Int(v.minY)) \(Int(v.width))x\(Int(v.height))" }
        return [
            "panel": r(panel.frame), "pill": r(pill.frame), "orb": r(orb.frame), "orbState": orb.state.rawValue,
            "orbHidden": orb.isHidden,
            "orbWindow": orb.window != nil, "card": r(card.frame), "cardHidden": card.isHidden, "cardAlpha": card.alphaValue,
            "label": r(label.frame), "pillAlpha": pill.alphaValue,
        ]
    }

    // MARK: layout

    /// The orb stays on one display: the one under the mouse at launch, then wherever the user
    /// opens the field (it never jumps screens on its own).
    private var screenID: CGDirectDisplayID?
    func followMouseScreen() {
        let s = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
        screenID = s?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        settle()
    }
    private func screen() -> NSScreen {
        if screenID == nil {
            let s = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
            screenID = s?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        }
        return NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == screenID }
            ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private var place = Preferences.orbPlace
    /// The capsule's centre on screen when the current drag began.
    private var dragStart: NSPoint?

    /// `delta`: how far the pointer is from where the drag began.
    func drag(by delta: NSSize, ended: Bool) {
        // Onto another display when the pointer goes there.
        if let under = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) {
            screenID = under.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        }
        let start = dragStart ?? NSPoint(x: panel.frame.minX + pill.frame.midX, y: panel.frame.maxY - pill.frame.midY)
        let first = dragStart == nil
        dragStart = ended ? nil : start
        place = OrbPlace(
            center: NSPoint(x: start.x + delta.width, y: start.y + delta.height), size: pill.frame.size, in: screen().visibleFrame)
        if ended { Preferences.orbPlace = place }
        // Alone, the orb moves with its window. With a card, both move inside a still window, once a frame.
        if hanging == nil, link == nil { settle() } else if first || link == nil { animate() }
    }

    // MARK: motion

    /// Everything that moves, on springs that never overshoot: a change on the way starts from where things are.
    private struct Pose {
        var pillWidth: CGFloat = 44
        var words: CGFloat = 0
        var cardHeight: CGFloat = 0
        /// 0: folded into the orb, 1: open.
        var open: CGFloat = 0
        /// The middle of the card's edge next to the orb, on screen.
        var hook = NSPoint.zero

        var vector: SIMD8<Double> { [pillWidth, words, cardHeight, open, hook.x, hook.y, 0, 0] }
        init() {}
        init(_ v: SIMD8<Double>) {
            pillWidth = v[0]; words = v[1]; cardHeight = v[2]; open = v[3]; hook = NSPoint(x: v[4], y: v[5])
        }
    }
    private var pose = Pose(), target = Pose()
    private var velocity = SIMD8<Double>()
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    /// The card on screen, until it has folded.
    private var hanging: GlassView?
    private var cardSize = NSSize.zero
    private var cardAbove = false
    /// The orb and its card on screen, with room for their shadow.
    private var area = NSRect.zero
    /// The furthest the card trails behind the orb.
    private static let reach: CGFloat = 18

    /// Opens a card under the orb. One that replaces another takes its place.
    private func hang(_ view: GlassView) {
        if hanging !== view {
            hanging?.isHidden = true
            hanging = view
            view.isHidden = false
        }
        animate()
    }

    private func retarget() {
        target.pillWidth = Self.height
        target.words = text.isEmpty ? 0 : 1
        if !text.isEmpty {
            let pad = (Self.height - Self.orbSize) / 2
            let labelWidth = min(380, ceil(label.attributedStringValue.size().width) + 4)
            let detailWidth = detail.stringValue.isEmpty ? 0 : ceil(detail.attributedStringValue.size().width) + 4
            label.frame = NSRect(x: pad + Self.orbSize + 10, y: (Self.height - 18) / 2, width: labelWidth, height: 18)
            detail.frame = NSRect(x: label.frame.maxX + 8, y: (Self.height - 16) / 2 + 1, width: detailWidth, height: 16)
            target.pillWidth = label.frame.maxX + (detailWidth > 0 ? 8 + detailWidth : 0) + 18
        }
        target.open = detailsShown || cardShown ? 1 : 0
        // The card is under the orb, or above it in the lower half of the screen.
        let v = screen().visibleFrame, up = place.opensUpwards
        let orbPlace = place.frame(size: NSSize(width: target.pillWidth, height: Self.height), in: v)
        if let hanging, target.open == 1 {
            let room = (up ? v.maxY - orbPlace.maxY : orbPlace.minY - v.minY) - Self.gap - OrbPlace.margin
            if hanging === details { details.fit(room: room, conversation) }
            cardSize = hanging === details ? details.size : card.fit(maxWidth: Self.cardWidth, room: room)
            target.cardHeight = cardSize.height
        }
        let flipped = up != cardAbove
        cardAbove = up
        let rest = place.card(size: cardSize, gap: Self.gap, from: orbPlace, in: v)
        target.hook = NSPoint(x: rest.midX, y: up ? rest.minY : rest.maxY)
        // A closed card has no place to come from.
        if pose.open < 0.01 { pose.cardHeight = target.cardHeight }
        if pose.open < 0.01 || flipped {
            pose.hook = target.hook
            velocity[4] = 0; velocity[5] = 0
        }
    }

    /// Glide to the new layout.
    private func animate() {
        retarget()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, panel.isVisible else { settle(); return }
        if link == nil {
            lastFrame = 0
            link = root.displayLink(target: self, selector: #selector(frame))
            link?.add(to: .main, forMode: .common)
        }
        arrange()
    }

    /// The new layout at once.
    private func settle() {
        retarget()
        pose = target
        finish()
    }

    private func finish() {
        link?.invalidate(); link = nil
        velocity = .zero
        if target.open == 0 { hanging?.isHidden = true; hanging = nil }
        arrange()
    }

    @objc private func frame(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        let dt = lastFrame == 0 ? link.duration : min(0.05, now - lastFrame)
        lastFrame = now
        retarget()
        let fold = target.open == 1 ? 16.0 : 24
        let rate: SIMD8<Double> = [20, 18, 17, fold, 38, 38, 1, 1]
        // Critically damped, solved exactly: smooth at any frame rate.
        let gap = pose.vector - target.vector
        let push = velocity + rate * gap
        var decay = SIMD8<Double>()
        for i in 0..<8 { decay[i] = exp(-rate[i] * dt) }
        pose = Pose(target.vector + (gap + push * dt) * decay)
        velocity = (velocity - rate * push * dt) * decay
        let still = (0..<8).allSatisfy { i in
            // Opacities are out of 1, the rest is in points.
            let unit: Double = i == 1 || i == 3 ? 100 : 1
            return abs(pose.vector[i] - target.vector[i]) * unit < 0.25 && abs(velocity[i]) * unit < 8
        }
        if dragStart == nil, still {
            pose = target
            finish()
        } else {
            arrange()
        }
    }

    private func arrange() {
        let screen = screen(), v = screen.visibleFrame
        let h = Self.height, o = Self.orbSize, pad = (h - o) / 2, grain = screen.backingScaleFactor
        func snapped(_ x: CGFloat) -> CGFloat { (x * grain).rounded() / grain }
        // Between two whole widths, so the capsule widens evenly.
        let middle = v.minX + v.width * place.x, margin = OrbPlace.margin
        let pillX = snapped(max(v.minX + margin, min(middle - pose.pillWidth / 2, v.maxX - margin - pose.pillWidth)))
        let bottom = place.frame(size: NSSize(width: h, height: h), in: v).minY
        let pillOnScreen = NSRect(x: pillX, y: bottom, width: snapped(pose.pillWidth), height: h)
        var cardOnScreen = NSRect.zero
        if hanging != nil {
            // It trails a little behind the orb, and never comes onto it.
            var lag = CGVector(dx: pose.hook.x - target.hook.x, dy: pose.hook.y - target.hook.y)
            let soft = Self.reach / (Self.reach + hypot(lag.dx, lag.dy))
            lag.dx *= soft; lag.dy *= soft
            var away = cardAbove ? lag.dy : -lag.dy
            let room = Self.gap - 3
            if away < 0 { away = away * room / (room - away) }
            // It unrolls from the orb and rolls back into it.
            away -= (1 - pose.open) * room
            let height = snapped(max(1, pose.cardHeight * (0.6 + 0.4 * pose.open)))
            let edge = snapped(target.hook.y + (cardAbove ? away : -away))
            cardOnScreen = NSRect(
                x: snapped(target.hook.x + lag.dx - cardSize.width / 2), y: cardAbove ? edge : edge - height, width: cardSize.width, height: height)
        }
        area = (hanging == nil ? pillOnScreen : pillOnScreen.union(cardOnScreen)).insetBy(dx: -Self.inset, dy: -Self.inset)
        // The window stays still while its views move: moved together, they reach the screen on different frames.
        let window = link != nil && (hanging != nil || dragStart == nil) ? screen.frame : area.integral
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if panel.frame != window { panel.setFrame(window, display: false) }
        // Flipped root: y grows downwards.
        func local(_ f: NSRect) -> NSRect { NSRect(x: f.minX - window.minX, y: window.maxY - f.maxY, width: f.width, height: f.height) }
        pill.frame = local(pillOnScreen)
        words.frame = pill.bounds
        words.alphaValue = pose.words
        orb.frame = NSRect(x: pill.frame.minX + pad, y: pill.frame.minY + pad, width: o, height: o)
        mic.frame = NSRect(x: orb.frame.maxX - 11, y: orb.frame.maxY - 11, width: 16, height: 16)
        if let hanging {
            hanging.frame = local(cardOnScreen)
            hanging.alphaValue = min(1, max(0, pose.open))
        }
        root.layoutSubtreeIfNeeded()
        CATransaction.commit()
        followPointer()
    }
}

/// A panel that never takes the keyboard but can take a click.
final class OverlayClickPanel: NSPanel {
    init() { super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false) }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

/// What the H surfaces are made of: Liquid Glass, or the desktop's blur before macOS 26, under a coat of Ink
/// that keeps white text readable over a white page.
final class GlassBackdrop: NSView {
    private let glass: NSView
    private let shade = NSView()
    var radius: CGFloat = 0 { didSet { if radius != oldValue { round() } } }

    init() {
        let ink: CGFloat
        if #available(macOS 26.0, *) {
            let liquid = NSGlassEffectView()
            liquid.tintColor = H.ink.withAlphaComponent(0.65)
            glass = liquid
            ink = 0.74
        } else {
            let blur = NSVisualEffectView()
            blur.material = .hudWindow; blur.blendingMode = .behindWindow; blur.state = .active
            blur.wantsLayer = true
            blur.layer?.cornerCurve = .continuous; blur.layer?.masksToBounds = true
            glass = blur
            ink = 0.78
        }
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        shade.wantsLayer = true
        shade.layer?.backgroundColor = H.ink.withAlphaComponent(ink).cgColor
        shade.layer?.cornerCurve = .continuous
        for view in [glass, shade] {
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func round() {
        if #available(macOS 26.0, *), let liquid = glass as? NSGlassEffectView { liquid.cornerRadius = radius }
        if glass is NSVisualEffectView { glass.layer?.cornerRadius = radius }
        shade.layer?.cornerRadius = radius
    }
}

/// Dark glass with a hairline edge: the H surfaces.
class GlassView: NSView {
    var onClick: (() -> Void)?
    /// Distance from where the press began, and whether the button was released.
    var onDrag: ((NSSize, Bool) -> Void)?
    /// The menu of a right click or a ⌃ click.
    var onMenu: (() -> NSMenu?)?
    private var press: NSPoint?
    private var dragging = false
    private let backdrop = GlassBackdrop()
    private let edge = CAShapeLayer()
    private let radius: CGFloat

    init(radius: CGFloat) {
        self.radius = radius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        // Must fade out within StatusOrb.inset: past it, the window's edge cuts the shadow.
        layer?.shadowOpacity = 0.3; layer?.shadowRadius = 7; layer?.shadowOffset = .zero
        // Liquid Glass casts its own, and would show this one through.
        if #available(macOS 26.0, *) { layer?.shadowOpacity = 0 }
        addSubview(backdrop)
        edge.fillColor = nil; edge.strokeColor = NSColor(white: 1, alpha: 0.1).cgColor; edge.lineWidth = 1
        layer?.addSublayer(edge)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        backdrop.frame = bounds
        let r = min(radius, bounds.height / 2)
        backdrop.radius = r
        CATransaction.begin(); CATransaction.setDisableActions(true)
        edge.frame = bounds
        edge.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: r - 0.5, cornerHeight: r - 0.5, transform: nil)
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: r, cornerHeight: r, transform: nil)
        CATransaction.commit()
    }
    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        needsLayout = true
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard onClick != nil, frame.contains(point) else { return nil }
        return self
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func menu(for event: NSEvent) -> NSMenu? { onMenu?() }
    // Screen coordinates: the window moves with the drag.
    override func mouseDown(with event: NSEvent) { press = NSEvent.mouseLocation }
    override func mouseDragged(with event: NSEvent) { moved(ended: false) }
    override func mouseUp(with event: NSEvent) {
        if dragging { moved(ended: true) } else { onClick?() }
        press = nil; dragging = false
    }
    private func moved(ended: Bool) {
        guard let onDrag, let press else { return }
        let p = NSEvent.mouseLocation
        let delta = NSSize(width: p.x - press.x, height: p.y - press.y)
        if hypot(delta.width, delta.height) > 4 { dragging = true }
        if dragging { onDrag(delta, ended) }
    }
}

/// The reason a task stopped or failed.
final class ResultCard: GlassView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let body = NSTextField(wrappingLabelWithString: "")

    init() {
        super.init(radius: 14)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.wantsLayer = true
        title.font = H.sans(13.5, 600); title.textColor = H.paper
        body.font = H.sans(13, 450); body.textColor = H.limestone
        body.maximumNumberOfLines = Self.glanceLines
        body.lineBreakMode = .byWordWrapping  // a truncating mode would keep it to one line; the last line gets the ellipsis below
        body.cell?.truncatesLastVisibleLine = true
        for v in [icon, title, body] as [NSView] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Show more of the message while the pointer rests on the card.
    private static let glanceLines = 2, fullLines = 16
    var expanded = false

    func set(kind: StatusOrb.Kind, title t: String, body b: String) {
        let (symbol, color): (String, NSColor) = {
            switch kind {
            case .stopped: return ("hand.raised.fill", H.steel)
            case .failed: return ("exclamationmark.triangle.fill", NSColor(red: 0.98, green: 0.55, blue: 0.55, alpha: 1))
            }
        }()
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        icon.contentTintColor = color
        title.stringValue = t
        body.stringValue = b
        body.isHidden = b.isEmpty
        needsLayout = true
    }

    /// Size for the content, at most `maxWidth` wide (the text field's own measure, insets included). The message gives up
    /// its last lines to keep to `room`, the height between the orb and the edge of the screen.
    func fit(maxWidth: CGFloat, room: CGFloat) -> NSSize {
        let pad: CGFloat = 14
        let titleW = ceil(title.attributedStringValue.size().width) + 26 + 8
        var w = min(maxWidth, max(240, titleW + 2 * pad))
        var bodyH: CGFloat = 0
        if !body.isHidden {
            let text = NSAttributedString(string: body.stringValue, attributes: [.font: body.font ?? H.sans(13, 450)])
            w = min(maxWidth, max(w, ceil(text.size().width) + 2 * pad + 4))
            // The field's own cell measures it, at the width it gets, so the height matches what it draws.
            var lines = expanded ? Self.fullLines : Self.glanceLines
            repeat {
                body.maximumNumberOfLines = lines
                bodyH = ceil(body.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: w - 2 * pad, height: 10_000)).height ?? 0)
                lines -= 1
            } while lines > 0 && pad + 26 + bodyH + pad > room
        }
        return NSSize(width: ceil(w), height: ceil(pad + 20 + (bodyH > 0 ? 6 + bodyH : 0) + pad))
    }

    override func layout() {
        super.layout()
        let pad: CGFloat = 14
        icon.frame = NSRect(x: pad, y: pad + 1, width: 18, height: 18)
        title.frame = NSRect(x: pad + 26, y: pad, width: max(0, bounds.width - pad * 2 - 26 - 8), height: 20)
        body.frame = NSRect(x: pad, y: pad + 26, width: bounds.width - 2 * pad, height: max(0, bounds.height - pad * 2 - 26))
    }

    /// Animate the icon when the card appears.
    func pop() {
        guard let l = icon.layer else { return }
        let b = l.bounds
        l.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        l.position = CGPoint(x: icon.frame.midX, y: icon.frame.midY)
        l.bounds = b
        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = [0.2, 1.3, 0.92, 1.0]; scale.keyTimes = [0, 0.45, 0.75, 1]; scale.duration = 0.55
        scale.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let turn = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        turn.values = [-0.35, 0.12, -0.05, 0]; turn.keyTimes = [0, 0.45, 0.75, 1]; turn.duration = 0.55
        l.add(scale, forKey: "pop"); l.add(turn, forKey: "turn")
    }
}

/// The microphone at the orb's lower right: whether Hover can hear you, at a glance.
final class MicBadge: NSView {
    enum State { case off, listening, hearing }
    var state: State = .off { didSet { if state != oldValue { apply() } } }
    var level: CGFloat = 0 {
        didSet {
            guard state == .hearing else { return }
            let s = 1 + min(1, level) * 0.25
            swell(s)
        }
    }
    private let disc = CAShapeLayer()
    private let icon = SymbolView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(disc)
        disc.lineWidth = 1.5
        addSubview(icon)
        apply()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        disc.frame = bounds
        disc.path = CGPath(ellipseIn: bounds.insetBy(dx: 0.75, dy: 0.75), transform: nil)
        CATransaction.commit()
        icon.frame = bounds
    }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); needsLayout = true }

    /// Around the middle, wherever AppKit anchors the layer.
    private func swell(_ scale: CGFloat) {
        guard let layer else { return }
        let x = (0.5 - layer.anchorPoint.x) * bounds.width, y = (0.5 - layer.anchorPoint.y) * bounds.height
        layer.sublayerTransform = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), scale, scale, 1), -x, -y, 0)
    }

    private func apply() {
        func show(_ name: String, _ color: NSColor, _ label: String) { icon.show(name, size: 8, weight: .bold, color: color, label: label) }
        switch state {
        case .off:
            disc.fillColor = H.graphite.cgColor; disc.strokeColor = H.ink.cgColor
            show("mic.slash.fill", H.steel, "Microphone off")
            swell(1)
        case .listening:
            disc.fillColor = H.graphite.cgColor; disc.strokeColor = H.ink.cgColor
            show("mic.fill", H.iris200, "Listening")
            swell(1)
        case .hearing:
            disc.fillColor = H.hex(0x7C3AED).cgColor; disc.strokeColor = H.ink.cgColor
            show("mic.fill", H.paper, "Hearing you")
        }
    }
}

/// The list that hangs from the orb: the last request and its answer, whole while the pointer rests on it, but not what
/// Hover did to get there. The answers before take one line each; a click on one opens it instead. A click elsewhere closes
/// the list; "Type a request" opens the field and "Microphone" ("Stop microphone" while listening) starts or ends listening.
final class ActivityPanel: GlassView {
    var onType: (() -> Void)?
    var onMic: (() -> Void)?
    var onOpen: ((UUID) -> Void)?
    /// The exchange shown whole. nil: the latest.
    var opened: UUID?
    var onQuit: (() -> Void)?
    /// Show the whole request and answer. Takes effect at the next `show`.
    var expanded = false
    var listening = false {
        didSet {
            guard listening != oldValue else { return }
            hints[1].words = listening ? "Stop microphone" : "Microphone"
            layoutHints(y: hints[1].frame.minY)
        }
    }
    /// Holds the list and cuts it at the glass's edge while it unrolls.
    private let sheet = FlippedView()
    private var content: [NSView] = []
    private var height: CGFloat = 60
    /// The height it may take, and whether something was left out to keep to it.
    private var room = CGFloat.infinity
    private var trimmed = false
    /// The folded list's height and open exchange: unfolding never makes it shorter, or the pointer could fall off its edge.
    private var folded: (height: CGFloat, id: UUID?) = (0, nil)
    /// Kept across updates, like the hints.
    private var rows: [ExchangeRow] = []
    /// Where the open exchange is, from top to bottom.
    private var openSpan: ClosedRange<CGFloat> = 0...0
    private var requestHeight: CGFloat = 0, answerHeight: CGFloat = 0
    private static let width = StatusOrb.cardWidth, pad: CGFloat = 14, line: CGFloat = 18

    /// Kept across updates, so the one under the pointer stays lit while the list changes.
    private let hints = [HintButton(keys: "⌃⌘H", action: "Type a request"), HintButton(keys: "⌃H", action: "Microphone")]
    /// Apart from the others, at the right edge.
    private let quit = HintButton(action: "Quit")
    private var buttons: [HintButton] { hints + [quit] }

    init() {
        super.init(radius: 14)
        sheet.wantsLayer = true
        sheet.layer?.cornerRadius = 14; sheet.layer?.cornerCurve = .continuous; sheet.layer?.masksToBounds = true
        sheet.autoresizingMask = [.width, .height]
        addSubview(sheet)
        for (button, action) in zip(buttons, [#selector(typeRequest), #selector(toggleMic), #selector(quitHover)]) {
            button.target = self; button.action = action
            sheet.addSubview(button)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    var size: NSSize { NSSize(width: Self.width, height: height) }

    /// Keeps the list within the room between the orb and the edge of the screen.
    func fit(room: CGFloat, _ c: Conversation) {
        guard room != self.room else { return }
        self.room = room
        if trimmed || height > room { show(c) }
    }

    func isOnOpenExchange(_ p: NSPoint) -> Bool { openSpan.contains(p.y) }

    /// The list keeps its height, so the pointer is still on it.
    func open(_ id: UUID) {
        opened = id
        folded = (height, id)
    }

    /// Without room for all of it, the oldest exchanges go first, then the end of the answer and of the request.
    /// `fading`: the old list melts into the new one.
    func show(_ c: Conversation, fading: Bool = false) {
        if fading, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let melt = CATransition()
            melt.type = .fade; melt.duration = 0.22; melt.timingFunction = H.ease
            sheet.layer?.add(melt, forKey: kCATransition)
        }
        let list = c.exchanges
        let place = list.firstIndex { $0.id == opened } ?? 0
        let a = list[place]
        var count = list.count
        var answer = expanded ? 24 : 3, request = expanded ? 12 : 2
        func lay() { build(list.prefix(count), open: place, answer: answer, request: request) }
        lay()
        trimmed = height > room
        if height > room, count > place + 1 {
            count = max(place + 1, count - Int(ceil((height - room) / ExchangeRow.height)))
            lay()
        }
        if height > room, answerHeight > 0 {
            answer = max(1, Int((answerHeight - (height - room)) / Self.line))
            lay()
        }
        if height > room {
            request = max(1, Int((requestHeight - (height - room)) / Self.line))
            lay()
        }
        if !expanded {
            folded = (height, a.id)
        } else if folded.id == a.id {
            height = max(height, min(folded.height, room))
        }
        layoutHints(y: height - Self.pad - 20)
    }

    private func build(_ list: ArraySlice<Activity>, open: Int, answer: Int, request: Int) {
        content.forEach { $0.removeFromSuperview() }
        content.removeAll()
        let others = list.enumerated().filter { $0.offset != open }.map(\.element)
        for row in rows where !others.contains(where: { $0.id == row.id }) { row.removeFromSuperview() }
        rows = others.map { a in
            if let row = rows.first(where: { $0.id == a.id }) { return row }
            let row = ExchangeRow(a)
            row.target = self; row.action = #selector(openRow)
            return row
        }
        for row in rows where row.superview == nil { sheet.addSubview(row) }
        var y = Self.pad
        func place(_ rows: ArraySlice<ExchangeRow>) {
            for row in rows {
                // The words line up with the text of the open exchange; the hover background reaches past them.
                let x = Self.pad + 2 - ExchangeRow.inset
                row.frame = NSRect(x: x, y: y, width: Self.width - 2 * x, height: ExchangeRow.height)
                y += ExchangeRow.height
            }
        }
        func rule() {
            let line = NSView(frame: NSRect(x: Self.pad + 2, y: y, width: Self.width - 2 * Self.pad - 4, height: 1))
            line.wantsLayer = true; line.layer?.backgroundColor = NSColor(white: 1, alpha: 0.1).cgColor
            sheet.addSubview(line); content.append(line)
        }
        if open > 0 {
            y -= 6
            place(rows.prefix(open))
            y += 6; rule(); y += 13
        }
        let top = y
        y = build(list[open], from: y, answer: answer, request: request)
        openSpan = (open > 0 ? top : 0)...y
        if open < rows.count {
            y += 10; rule(); y += 7
            place(rows.dropFirst(open))
            y -= 2
        }
        height = ceil(y + 8 + 16 + Self.pad)
        needsLayout = true
    }

    /// Lays out the open exchange. Returns where it ends.
    private func build(_ a: Activity, from top: CGFloat, answer answerLines: Int, request requestLines: Int) -> CGFloat {
        func label(_ text: NSAttributedString, lines: Int, y: CGFloat) -> CGFloat {
            let f = NSTextField(wrappingLabelWithString: "")
            f.attributedStringValue = text
            f.maximumNumberOfLines = lines
            f.cell?.truncatesLastVisibleLine = true
            let width = Self.width - 2 * Self.pad
            let whole = ceil(f.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10_000)).height ?? Self.line)
            f.frame = NSRect(x: Self.pad, y: y, width: width, height: min(CGFloat(lines) * Self.line, whole))
            sheet.addSubview(f); content.append(f)
            return f.frame.height
        }
        var y = top
        requestHeight = 0; answerHeight = 0
        // Words that were not understood have an outcome and no request.
        if a.request != nil || a.outcome == nil {
            let request = a.request.map { "“" + $0 + "”" } ?? "Nothing yet. Ask Hover something."
            requestHeight = label(
                NSAttributedString(string: request, attributes: [.font: H.sans(13.5, 600), .foregroundColor: H.paper]), lines: requestLines, y: y)
            y += requestHeight
        }
        if let words = a.outcome ?? a.now.map({ Phrases.shown($0) }) {
            if requestHeight > 0 { y += 8 }
            let ink = a.outcome == nil ? H.steel : a.failed ? NSColor(red: 0.98, green: 0.62, blue: 0.62, alpha: 1) : H.paper
            answerHeight = label(Self.styled(words, ink), lines: answerLines, y: y)
            y += answerHeight
        }
        return y
    }

    /// The answer without its markdown marks.
    private static func styled(_ answer: String, _ ink: NSColor) -> NSAttributedString {
        let text = NSMutableAttributedString()
        for line in AnswerMarkdown.lines(answer) {
            if text.length > 0 { text.append(NSAttributedString(string: "\n")) }
            let start = text.length
            let style = NSMutableParagraphStyle()
            style.firstLineHeadIndent = CGFloat(line.level) * 14
            style.headIndent = style.firstLineHeadIndent
            if let marker = line.marker {
                // A space, not a tab: the line that ends with "…" ignores tab stops.
                let sign = NSAttributedString(string: marker + "\u{2002}", attributes: [.font: H.sans(13, 500), .foregroundColor: H.iris200])
                style.headIndent += sign.size().width
                text.append(sign)
            }
            for run in line.runs {
                let font = run.code ? H.mono(12) : H.sans(13, run.bold || line.title ? 600 : 450)
                text.append(NSAttributedString(string: run.text, attributes: [.font: font, .foregroundColor: ink]))
            }
            text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: start, length: text.length - start))
        }
        return text
    }

    private func layoutHints(y: CGFloat) {
        // The first words line up with the text above; the hover background reaches past them.
        var x = Self.pad + 2 - HintButton.inset
        for button in hints {
            let width = button.fittingWidth
            button.frame = NSRect(x: x, y: y, width: width, height: 24)
            x += width + 4
        }
        let width = quit.fittingWidth
        quit.frame = NSRect(x: Self.width - Self.pad - 2 + HintButton.inset - width, y: y, width: width, height: 24)
    }

    @objc private func typeRequest() { onType?() }
    @objc private func toggleMic() { onMic?() }
    @objc private func openRow(_ row: ExchangeRow) { onOpen?(row.id) }
    @objc private func quitHover() { onQuit?() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        let local = convert(point, from: superview)
        if let button = (buttons + rows).first(where: { $0.frame.contains(local) }) { return button }
        return self
    }
}

/// What a click does, after its shortcut if it has one: under the pointer it brightens on a light background.
final class HintButton: NSButton {
    static let inset: CGFloat = 8
    private let keys: String?
    var words: String {
        didSet { title = words; setAccessibilityLabel(words); needsDisplay = true }
    }
    private var hover = false {
        didSet {
            guard hover != oldValue else { return }
            (hover ? NSCursor.pointingHand : .arrow).set()
            needsDisplay = true
        }
    }

    init(keys: String? = nil, action words: String) {
        self.keys = keys; self.words = words
        super.init(frame: .zero)
        title = words
        isBordered = false
        setAccessibilityLabel(words)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    var fittingWidth: CGFloat { ceil(text.size().width) + 2 * Self.inset }

    private var text: NSAttributedString {
        // The system font for the keys: Fira Code has no ⌥ or ⌘, and the fallback glyphs overlap.
        let text = NSMutableAttributedString(
            string: keys.map { $0 + "  " } ?? "",
            attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: hover ? H.paper : H.limestone])
        text.append(
            NSAttributedString(string: words, attributes: [.font: H.sans(11, 450), .foregroundColor: hover ? H.paper : H.steel]))
        return text
    }

    override func draw(_ dirtyRect: NSRect) {
        if hover {
            NSColor(white: 1, alpha: isHighlighted ? 0.2 : 0.12).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        }
        let text = text
        text.draw(at: NSPoint(x: Self.inset, y: (bounds.height - text.size().height) / 2))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    // Closing the list sends no exit event.
    override func viewDidHide() { super.viewDidHide(); hover = false }
}
