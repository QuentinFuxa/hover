import CHoverWin
import Foundation
import WinSDK

// Windows and the loop that runs them. AppKit's space, in points with `y` going up, over the pixels of X11.

@MainActor public final class NSCursor {
    private let shape: Int32
    private init(_ shape: Int32) { self.shape = shape }
    public static let arrow = NSCursor(0), iBeam = NSCursor(1), pointingHand = NSCursor(2)
    private(set) static var current = arrow
    public func set() {
        guard Self.current !== self else { return }
        Self.current = self
        // Over Hover's own windows only: the others say theirs.
        hv_own_cursor(shape)
    }
}

/// What Hover shows over the other programs is drawn in a window as large as the display, which never takes the mouse: it moves and
/// grows without its window moving, so that both reach the screen together. A second one, under the pointer, takes the clicks.
@MainActor open class NSWindow: NSResponder {
    public struct StyleMask: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let borderless: Self = [], titled = Self(rawValue: 1), closable = Self(rawValue: 2), miniaturizable = Self(rawValue: 4)
        public static let resizable = Self(rawValue: 8), nonactivatingPanel = Self(rawValue: 128)
    }
    public enum BackingStoreType: Sendable { case buffered }
    public struct Level: Hashable, Sendable {
        let value: Int
        public static let normal = Self(value: 0), floating = Self(value: 3), statusBar = Self(value: 25), screenSaver = Self(value: 1000)
    }
    public struct CollectionBehavior: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let canJoinAllSpaces = Self(rawValue: 1), stationary = Self(rawValue: 16), ignoresCycle = Self(rawValue: 64)
        public static let fullScreenAuxiliary = Self(rawValue: 256)
    }
    public enum AnimationBehavior: Sendable { case `default`, none }
    public static let didResignKeyNotification = Notification.Name("NSWindowDidResignKeyNotification")
    public static let didBecomeKeyNotification = Notification.Name("NSWindowDidBecomeKeyNotification")

    public var isOpaque = true, backgroundColor: NSColor? = .white, hasShadow = true, hidesOnDeactivate = false, isReleasedWhenClosed = true
    public var animationBehavior = AnimationBehavior.default, collectionBehavior: CollectionBehavior = []

    /// A window like those of the other programs, with a title. Its frame is what is under the title.
    let isTitled: Bool
    public var title = "" { didSet { if isTitled, face != 0 { hv_own_title(face, title) } } }
    /// The user closed it.
    public var onClose: (() -> Void)?
    /// The desktop paints the title in its own colour.
    public var titleColor: NSColor?

    public init(contentRect: CGRect, styleMask: StyleMask, backing: BackingStoreType, defer: Bool) {
        isTitled = styleMask.contains(.titled)
        frame = contentRect
        super.init()
        contentView = NSView(frame: .zero)
    }
    isolated deinit { release() }

    // MARK: what it holds

    public var contentView: NSView? {
        didSet {
            oldValue?.window = nil
            contentView?.frame = CGRect(origin: .zero, size: frame.size)
            contentView?.window = self
            changed()
        }
    }
    public private(set) var frame: CGRect
    public func setFrame(_ r: CGRect, display: Bool) {
        guard r != frame else { return }
        let scale = backingScaleFactor
        frame = r
        contentView?.frame = CGRect(origin: .zero, size: r.size)
        changed()
        if scale != backingScaleFactor { contentView.map(Self.rescaled) }
        if isVisible { settle() }
    }
    private static func rescaled(_ view: NSView) {
        view.viewDidChangeBackingProperties()
        view.subviews.forEach(rescaled)
    }
    var screen: NSScreen? { NSScreen.holding(frame) }
    public var backingScaleFactor: CGFloat { screen?.backingScaleFactor ?? 1 }
    public func convertFromScreen(_ r: CGRect) -> CGRect { r.offsetBy(dx: -frame.minX, dy: -frame.minY) }
    public func convertToScreen(_ r: CGRect) -> CGRect { r.offsetBy(dx: frame.minX, dy: frame.minY) }

    // MARK: X11's own

    private var face: UInt32 = 0, touch: UInt32 = 0, stage: OpaquePointer?
    private var facePlace = CGRect.null, touchPlace = CGRect.null, touches = false
    private static var windows: [UInt32: NSWindow] = [:], visible: [NSWindow] = []
    static func of(_ id: UInt32) -> NSWindow? { windows[id] }
    public private(set) var isVisible = false
    public var windowNumber: Int { Int(face) }
    /// Clicks go to what is under it.
    public var ignoresMouseEvents = false { didSet { if ignoresMouseEvents != oldValue, isVisible { settle() } } }
    public var level = Level.normal { didSet { if level != oldValue, isVisible { Self.stack() } } }

    private func make(_ kind: Int32) -> UInt32 {
        let made = hv_own_make(kind, isTitled ? title : "Hover")
        if made != 0 { Self.windows[made] = self }
        return made
    }
    private func release() {
        if let stage { hv_stage_free(stage) }
        for id in Set([face, touch]) where id != 0 {
            Self.windows[id] = nil
            hv_own_free(id)
        }
        (stage, face, touch, facePlace, touchPlace, touches, faceShown) = (nil, 0, 0, .null, .null, false, false)
    }
    private static func put(_ id: UInt32, _ r: CGRect) { hv_own_place(id, Int32(r.minX), Int32(r.minY), Int32(r.width), Int32(r.height)) }

    private func settleTitled(_ screen: NSScreen) {
        if face == 0 {
            face = make(2)
            touch = face
            stage = face == 0 ? nil : hv_stage_make(Int64(face))
        }
        let inside = screen.pixels(frame)
        guard face != 0, inside != facePlace else { return }
        (facePlace, touchPlace) = (inside, inside)
        Self.put(face, inside)
        changed()
    }
    /// The user moved it.
    private func moved(to at: CGPoint) {
        guard isTitled, !facePlace.isNull, at != facePlace.origin else { return }
        facePlace.origin = at
        touchPlace = facePlace
        let top = NSScreen.point(at)
        frame.origin = CGPoint(x: top.x, y: top.y - frame.height)
    }
    /// In the middle of the display the pointer is on.
    public func center() {
        let p = NSEvent.mouseLocation
        guard let room = (NSScreen.screens.first { $0.frame.contains(p) } ?? .main)?.visibleFrame else { return }
        setFrame(
            CGRect(x: (room.midX - frame.width / 2).rounded(), y: (room.midY - frame.height / 2).rounded(), width: frame.width, height: frame.height),
            display: false)
    }
    public func setContentSize(_ size: CGSize) {
        setFrame(CGRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), display: false)
    }

    /// Puts X11's windows where this one is.
    private func settle() {
        guard let screen else { return }
        if isTitled { return settleTitled(screen) }
        if face == 0 {
            face = make(0)
            stage = face == 0 ? nil : hv_stage_make(Int64(face))
        }
        guard face != 0 else { return }
        if facePlace != screen.pixels {
            facePlace = screen.pixels
            Self.put(face, facePlace)
            changed()
        }
        let wants = isVisible && (!ignoresMouseEvents || isKeyWindow || taking)
        if wants, touch == 0 { touch = make(1) }
        guard touch != 0 else { return }
        if wants {
            let place = screen.pixels(frame)
            if place != touchPlace {
                touchPlace = place
                Self.put(touch, place)
            }
            hv_own_through(touch, ignoresMouseEvents)
        }
        if wants != touches {
            touches = wants
            hv_own_show(touch, wants)
            if wants { Self.stack() }
        }
    }
    /// Over all that is not, the highest levels last.
    private static func stack() {
        for window in visible.filter({ !$0.isTitled }).sorted(by: { $0.level.value < $1.level.value }) {
            for id in [window.touch, window.face] where id != 0 { hv_own_raise(id) }
        }
    }
    /// Another program's window has come over them.
    static func stayAbove() { stack() }

    public func orderFrontRegardless() {
        if !isVisible {
            isVisible = true
            Self.visible.append(self)
        }
        settle()
        changed()
        // Shown once it is drawn: see `render`.
        Self.stack()
    }
    public func orderOut(_ sender: Any?) {
        guard isVisible else { return }
        isVisible = false
        Self.visible.removeAll { $0 === self }
        if face != 0 { hv_own_show(face, false) }
        faceShown = false
        settle()
        if isKeyWindow || taking { giveBack() }
        taking = false
        keyboard(false)
    }
    public func close() { orderOut(nil); release() }
    static var all: [NSWindow] { visible }

    // MARK: drawing

    private var dirty = true, faceShown = false
    /// An animation of its own runs. Drawn 30 times a second: here the processor draws, not the graphics card.
    public func keepsMoving() { moving = true }
    private var moving = false, drawn = 0.0
    private var minimized = false
    func changed() {
        (dirty, moving) = (true, false)
        if isVisible { Heart.shared.wake() }
    }
    var wantsDrawing: Bool { isVisible && dirty && !minimized }

    /// Now, without waiting for the next frame.
    public func displayIfNeeded() { render() }
    func render() {
        guard wantsDrawing, let stage, face != 0, let content = contentView, let screen else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // A little early rather than a whole frame late.
        if moving, now - drawn < 1.0 / 30 - 0.004 { return }
        (dirty, moving, drawn) = (false, false, now)
        let k = screen.backingScaleFactor, whole = screen.pixels(frame)
        let base = CGAffineTransform(a: k, b: 0, c: 0, d: -k, tx: 0, ty: frame.height * k)
        let size = CGRect(x: 0, y: 0, width: frame.width * k, height: frame.height * k)
        var box = content.extent(base).intersection(size)
        box = box.isNull || box.isEmpty ? CGRect(x: 0, y: 0, width: 1, height: 1) : box.integral
        guard hv_stage_begin(stage, Int32(box.width), Int32(box.height)) else { return }
        // The same corner as the pixels, or edges would blur.
        let canvas = Canvas(base.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY)))
        content.render(CGContext(canvas, width: Int(box.width), height: Int(box.height)))
        let at = CGPoint(x: whole.minX - facePlace.minX + box.minX, y: whole.minY - facePlace.minY + box.minY)
        guard hv_stage_end(stage, Float(at.x), Float(at.y)) else { return }
        if !faceShown {
            faceShown = true
            hv_own_show(face, true)
            if isTitled, wantsKey { hv_own_focus(face) }
            Self.stack()
        }
        if moving { dirty = true }
    }

    // MARK: the keyboard

    open var canBecomeKey: Bool { true }
    open var canBecomeMain: Bool { true }
    public private(set) var isKeyWindow = false
    /// Being brought to the keyboard.
    private var taking = false, attempt = 0
    private var before: UInt32 = 0
    public private(set) var firstResponder: NSResponder?
    @discardableResult public func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        guard responder !== firstResponder else { return true }
        firstResponder?.focused(false)
        firstResponder = responder
        if isKeyWindow { responder?.focused(true) }
        changed()
        return true
    }
    /// To be given the keyboard once it is on the screen.
    private var wantsKey = false
    public func makeKeyAndOrderFront(_ sender: Any?) {
        orderFrontRegardless()
        if isTitled {
            wantsKey = true
            if faceShown { hv_own_focus(face) }
            return
        }
        guard canBecomeKey, !isKeyWindow else { return }
        let now = hv_window_front()
        if now != 0, !hv_own_is(now) { before = now }
        taking = true
        settle()
        if touch != 0 { hv_own_focus(touch) }
        // The keyboard comes with an event, later: until then the window must stay, or it would lose it. It may also never come.
        attempt += 1
        let mine = attempt
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, taking, attempt == mine else { return }
            taking = false
            settle()
        }
    }
    /// The keyboard goes to the program that had it.
    private func giveBack() {
        if before != 0 { hv_window_activate(before) }
        before = 0
    }
    private func keyboard(_ on: Bool) {
        taking = false
        guard on != isKeyWindow else { return }
        isKeyWindow = on
        firstResponder?.focused(on)
        changed()
        NotificationCenter.default.post(name: on ? Self.didBecomeKeyNotification : Self.didResignKeyNotification, object: self)
        if !on, isVisible { settle() }
    }

    // For screen readers, which find nothing yet in what Hover draws here.
    public func focusMoved() {}
    public func contentChanged() {}
    public func announce(_ words: String) {}

    // MARK: what it hears

    /// The view that took the press gets what follows.
    private var pressed: NSView?
    private var clicks = 1, last = (at: 0.0, place: CGPoint.zero)
    /// The letter on the last key pressed.
    static var letter = ""
    /// Told of the pointer when nothing is pressed.
    var followsPointer: Bool { isTitled }

    private func event(_ type: CGEventType, _ e: hv_event) -> NSEvent {
        let pixel = CGPoint(x: Int(e.x), y: Int(e.y)), k = backingScaleFactor
        let made = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: pixel, mouseButton: .left)!
        return tagged(made, e, at: CGPoint(x: (pixel.x - touchPlace.minX) / k, y: frame.height - (pixel.y - touchPlace.minY) / k), clicks: clicks)
    }
    private func tagged(_ made: CGEvent, _ e: hv_event, at p: CGPoint, clicks: Int = 1) -> NSEvent {
        made.timestamp = CGEventTimestamp(ProcessInfo.processInfo.systemUptime * 1e9)
        made.setIntegerValueField(.eventSourceUserData, value: e.tag)
        return NSEvent(made, window: self, at: p, clicks: clicks)
    }
    private func give(_ event: NSEvent) { if let event = NSEvent.filtered(event) { sendEvent(event) } }

    open func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            pressed = contentView?.hitTest(event.locationInWindow)
            pressed?.mouseDown(with: event)
        case .leftMouseDragged: pressed?.mouseDragged(with: event)
        case .leftMouseUp:
            let view = pressed
            pressed = nil
            view?.mouseUp(with: event)
        case .rightMouseUp:
            guard let view = contentView?.hitTest(event.locationInWindow) else { return }
            if let menu = view.menu(for: event) { menu.popUp() } else { view.rightMouseDown(with: event) }
        case .scrollWheel: contentView?.hitTest(event.locationInWindow)?.scrollWheel(with: event)
        case .keyDown: firstResponder?.keyDown(with: event)
        default: break
        }
    }

    func heard(_ e: hv_event) {
        switch e.kind {
        case 1 where e.button == 1:
            let now = ProcessInfo.processInfo.systemUptime, place = CGPoint(x: Int(e.x), y: Int(e.y))
            let again = now - last.at < 0.4 && hypot(place.x - last.place.x, place.y - last.place.y) < 5 * backingScaleFactor
            clicks = again && clicks == 1 ? 2 : 1
            last = (now, place)
            give(event(.leftMouseDown, e))
        case 1 where e.button == 3: give(event(.rightMouseDown, e))
        case 2:
            if pressed != nil { give(event(.leftMouseDragged, e)) } else if followsPointer { contentView?.mouseMoved(with: event(.mouseMoved, e)) }
        case 3 where e.button == 1: give(event(.leftMouseUp, e))
        case 3 where e.button == 3: give(event(.rightMouseUp, e))
        case 4:
            guard
                let made = CGEvent(
                    scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: -3 * e.wheel_down, wheel2: -3 * e.wheel_right, wheel3: 0)
            else { return }
            let p = NSEvent.mouseLocation
            give(tagged(made, e, at: CGPoint(x: p.x - frame.minX, y: p.y - frame.minY)))
        case 5 where e.button == 1:
            let scan = WORD(truncatingIfNeeded: e.code), code = WindowsKey.code(vk: WindowsKey.number(at: scan), scan: scan, extended: false)
            guard let made = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true) else { return }
            Self.letter = shortcutLetter(e.code)
            give(tagged(made, e, at: .zero))
            if let field = firstResponder as? NSTextView, let hwnd = HWND(bitPattern: Int(touch)) { field.placeComposition(hwnd) }
        case 6:
            let text = withUnsafeBytes(of: e.text) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if !text.isEmpty { firstResponder?.insert(text) }
        case 7: keyboard(true)
        case 8:
            pressed = nil
            keyboard(false)
        case 9: if isTitled { close(); onClose?() }
        case 10: moved(to: CGPoint(x: Int(e.x), y: Int(e.y)))
        case 11: if pressed == nil { contentView?.mouseExited() }
        case 16:
            minimized = e.button == 1
            if !minimized { changed() }
        default: break
        }
    }
    /// Where something of the window that has the keyboard is on the screen, in pixels.
    func client(_ r: CGRect) -> CGPoint {
        CGPoint(x: touchPlace.minX + r.minX * backingScaleFactor, y: touchPlace.minY + (frame.height - r.minY) * backingScaleFactor)
    }
}

open class NSPanel: NSWindow {
    public var isFloatingPanel = false
}

// MARK: the loop

/// Beats with the display while something moves or waits to be drawn.
@MainActor final class Heart {
    static let shared = Heart()
    private var links: [FrameLink] = []
    private let gate = DispatchSemaphore(value: 0)
    private let state = OSAllocatedUnfairLock(initialState: (beating: false, posted: false))
    /// Written to wake the loop, from any thread.
    nonisolated let bell = hv_bell()

    private init() {
        let state = state, gate = gate, bell = bell
        let thread = Thread {
            while true {
                if !state.withLock({ $0.beating }) { gate.wait() }
                hv_frame_wait()
                let post = state.withLock { s in
                    defer { s.posted = true }
                    return !s.posted
                }
                if post { hv_bell_ring(bell) }
            }
        }
        thread.name = "hover.frames"
        thread.start()
    }
    /// The keyboard has another layout.
    var whenLayoutChanges: (() -> Void)?
    var shortcuts: [Int32: () -> Void] = [:]

    func wake() {
        let slept = state.withLock { s in
            defer { s.beating = true }
            return !s.beating
        }
        if slept { gate.signal() }
    }
    func add(_ link: FrameLink) { links.append(link); wake() }
    func remove(_ link: FrameLink) { links.removeAll { $0 === link } }

    private var raised = 0.0
    func beat() {
        guard
            state.withLock({ s in
                defer { s.posted = false }; return s.posted
            })
        else { return }
        let now = ProcessInfo.processInfo.systemUptime
        for link in links { link.tick(now) }
        for window in NSWindow.all { window.render() }
        if now - raised > 0.5 {
            raised = now
            NSWindow.stayAbove()
        }
        if links.isEmpty, !NSWindow.all.contains(where: \.wantsDrawing) { state.withLock { $0.beating = false } }
    }
    func heard(_ e: hv_event) {
        switch e.kind {
        case 12: if e.button == 1 { shortcuts[e.code]?() }
        case 13:
            NSScreen.forget()
            NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        case 15: whenLayoutChanges?()
        default: NSWindow.of(e.window)?.heard(e)
        }
    }
}

/// A call at each frame of the display.
@MainActor public final class FrameLink {
    /// At most this many a second.
    public var rate = 120.0
    private var last = 0.0
    private let body: (CFTimeInterval) -> Void
    public init(_ view: NSView, _ body: @escaping (CFTimeInterval) -> Void) {
        self.body = body
        Heart.shared.add(self)
    }
    public func invalidate() { Heart.shared.remove(self) }
    fileprivate func tick(_ now: CFTimeInterval) {
        // A little early rather than a whole frame late.
        guard now - last >= 1 / rate - 0.004 else { return }
        last = now
        body(now)
    }
}

/// The desktop's events and the main queue, on the main thread.
@MainActor enum MainLoop {
    private static let queue = _dispatch_get_main_queue_handle_4CF()
    private static var draining = false, over: Int32?

    static func drain() {
        guard !draining else { return }
        draining = true
        _dispatch_main_queue_callback_4CF(nil)
        draining = false
    }
    static func stop(_ code: Int32) {
        over = code
        hv_bell_ring(Heart.shared.bell)
    }
    /// One wait, `most` seconds at the longest, and what it brings.
    private static func turn(_ most: Double) {
        drain()
        // Timers of the run loop.
        let next = draining ? most : RunLoop.main.limitDate(forMode: .default)?.timeIntervalSinceNow ?? most
        guard over == nil else { return }
        // What X11 has already read from its connection does not show on the file.
        if !hear() {
            var files = [queue, hv_events_file(), Heart.shared.bell].map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            poll(&files, nfds_t(files.count), Int32(min(most, max(0, next)) * 1000))
            for f in [files[0], files[2]] where f.revents & Int16(POLLIN) != 0 { hv_bell_quiet(f.fd) }
            _ = hear()
        }
        Heart.shared.beat()
    }
    private static func hear() -> Bool {
        var e = hv_event(), any = false
        while over == nil, hv_event_next(&e) {
            any = true
            Heart.shared.heard(e)
        }
        return any
    }
    static func run() -> Int32 {
        precondition(queue >= 0, "no main queue")
        while over == nil { turn(1) }
        return over ?? 0
    }
    /// For a menu: what called it waits.
    static func run(while open: () -> Bool) { while over == nil, open() { turn(0.05) } }
}

// MARK: the program

public final class NSApplication: Sendable {
    public static let shared = NSApplication()
    public static let didChangeScreenParametersNotification = Notification.Name("NSApplicationDidChangeScreenParametersNotification")
    public var windows: [OwnWindow] { DesktopWindow.onScreen().filter { hv_own_is($0.id) }.map(OwnWindow.init) }

    /// The session ends, and not only Hover.
    @MainActor public internal(set) static var isWindowsClosing = false
    /// Called before the program ends.
    @MainActor public static var willTerminate: (() -> Void)?
    /// The window that waits for an answer.
    @MainActor public var modalWindow: NSWindow? {
        get { Self.modal }
        set { Self.modal = newValue }
    }
    @MainActor private static weak var modal: NSWindow?
    @MainActor public func activate(ignoringOtherApps: Bool) { NSWindow.all.last { $0.isTitled }?.makeKeyAndOrderFront(nil) }
    public static var isDark: Bool { hv_dark() }
    /// Runs until `terminate`.
    @MainActor public func run() -> Int32 {
        // The end of the session, or of the service that runs it.
        signal(SIGTERM, SIG_IGN)
        let end = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        end.setEventHandler { MainActor.assumeIsolated { NSApplication.shared.terminate(nil) } }
        end.resume()
        defer { end.cancel() }
        return MainLoop.run()
    }
    @MainActor public func terminate(_ sender: Any?) {
        Self.willTerminate?()
        Self.willTerminate = nil
        MainLoop.stop(0)
    }
    /// First thing, on the main thread.
    public static func begin() {
        _ = hv_desktop()
        hv_gnome_clean(CommandLine.unsafeArgv)
        guard hv_session() == HV_SESSION_NONE else { return }
        FileHandle.standardError.write(Data("Hover needs a desktop: it found no display.\n".utf8))
        exit(1)
    }
    /// Hover can neither see the screen nor click on it by itself here: `WaylandAccess`.
    public static var isWayland: Bool { hv_session() == HV_SESSION_WAYLAND }
    public static func name(_ id: String) {}
}
public var NSApp: NSApplication? { .shared }

/// What Hover may do on Wayland, by GNOME's extension.
public enum WaylandExtension {
    /// `newer`: installed since the user logged in, GNOME has not read it yet. `refused`: it does not work with this version of GNOME.
    public enum State { case ready, off, newer, refused, otherDesktop }
    public static var state: State {
        switch Int(hv_gnome()) {
        case HV_GNOME_OTHER: .otherDesktop
        case HV_GNOME_OFF: .off
        case HV_GNOME_LOGIN: .newer
        case HV_GNOME_REFUSED: .refused
        default: .ready
        }
    }
    /// For this user. At once, or from the next login if it is new.
    @discardableResult public static func turnOn() -> Bool { hv_gnome_enable() }
}

extension NSWorkspace {
    /// Animations off in the settings of the desktop. Asked once a second at most: this is read at each frame.
    public var accessibilityDisplayShouldReduceMotion: Bool {
        let now = ProcessInfo.processInfo.systemUptime
        return Self.motion.withLock { kept in
            if now - kept.at > 1 { kept = (now, hv_still()) }
            return kept.still
        }
    }
    private static let motion = OSAllocatedUnfairLock(initialState: (at: -10.0, still: false))
}

/// Hides the arrow of the whole desktop, until this program shows it again or ends.
@MainActor public enum DesktopCursor {
    public static var isHidden = false { didSet { if isHidden != oldValue { hv_cursor_hide(isHidden) } } }
}

/// Keys that reach Hover whichever program has the keyboard.
@MainActor public enum GlobalKeys {
    public struct Held: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let alt = Self(rawValue: 4), control = Self(rawValue: 2), shift = Self(rawValue: 1), windows = Self(rawValue: 8)
    }
    /// False when another program has them. `key`: its place on the keyboard, as `number` gives it.
    @discardableResult public static func set(_ id: Int32, _ held: Held, key: UInt32, _ action: @escaping () -> Void) -> Bool {
        guard hv_shortcut_set(id, Int32(held.rawValue), Int32(key)) else { return false }
        Heart.shared.shortcuts[id] = action
        return true
    }
    public static func remove(_ id: Int32) {
        hv_shortcut_remove(id)
        Heart.shared.shortcuts[id] = nil
    }
    /// Called when the user changes the layout of the keyboard.
    public static var whenLayoutChanges: (() -> Void)? {
        get { Heart.shared.whenLayoutChanges }
        set { Heart.shared.whenLayoutChanges = newValue }
    }
    /// The key at a place of the shared code's.
    public static func number(_ code: UInt32) -> UInt32? { WindowsKey(CGKeyCode(code)).map { UInt32($0.scan) } }
}

/// One Hover at a time: another copy gives it what it was opened with, and leaves.
@MainActor public enum OneAtATime {
    /// The user's own folder, that no other user can open.
    private nonisolated static let folder: String = {
        if let set = ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"], set.hasPrefix("/") { return set }
        let made = URL.applicationSupportDirectory.appendingPathComponent("Hover").path
        try? FileManager.default.createDirectory(atPath: made, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return made
    }()
    private static var held: Int32 = -1

    private nonisolated static func at(_ use: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        let path = Array((folder + "/hover.socket").utf8)
        guard path.count < MemoryLayout.size(ofValue: a.sun_path) else { return -1 }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: path) }
        return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { use($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }
    private static func lock() -> Bool {
        if held >= 0 { return true }
        let file = open(folder + "/hover.lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard file >= 0 else { return false }
        // Let go by the system when the program ends, however it does.
        guard flock(file, LOCK_EX | LOCK_NB) == 0 else { close(file); return false }
        held = file
        return true
    }
    /// False when there is one already, now told.
    public static func begin(with words: String, heard: @escaping (String) -> Void) -> Bool {
        guard lock() else {
            // The first one may still be opening.
            for _ in 0..<50 { if tell("w" + words) { break }; Sleep(100) }
            return false
        }
        unlink(folder + "/hover.socket")
        let listening = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue | SOCK_CLOEXEC.rawValue), 0)
        guard listening >= 0, at({ bind(listening, $0, $1) }) == 0, listen(listening, 8) == 0 else { return true }
        let thread = Thread {
            while true {
                let from = accept(listening, nil, nil)
                guard from >= 0 else { if errno == EINTR || errno == ECONNABORTED { continue }; return }
                var wait = timeval(tv_sec: 2, tv_usec: 0)
                setsockopt(from, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
                var all = [UInt8](), room = [UInt8](repeating: 0, count: 65536)
                while all.count < 200_000 {
                    let n = read(from, &room, room.count)
                    if n <= 0 { break }
                    all += room.prefix(n)
                }
                close(from)
                let words = String(decoding: all.dropFirst(), as: UTF8.self), kind = all.first
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if kind == UInt8(ascii: "w") { heard(words) } else if kind == UInt8(ascii: "q") { NSApplication.shared.terminate(nil) }
                    }
                }
            }
        }
        thread.name = "hover.socket"
        thread.start()
        return true
    }
    /// Asks the one that runs to end, and waits for it.
    public static func end() {
        for i in 0..<100 {
            if lock() { return }
            if i == 0 { _ = tell("q") }
            Sleep(100)
        }
    }
    private static func tell(_ words: String) -> Bool {
        let to = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue | SOCK_CLOEXEC.rawValue), 0)
        guard to >= 0 else { return false }
        defer { close(to) }
        guard at({ connect(to, $0, $1) }) == 0 else { return false }
        var left = Array(words.utf8)[...]
        while !left.isEmpty {
            let n = left.withUnsafeBytes { send(to, $0.baseAddress, $0.count, Int32(MSG_NOSIGNAL)) }
            if n <= 0 { return false }
            left = left.dropFirst(n)
        }
        return true
    }
}

/// An icon in the desktop's bar.
@MainActor public final class TrayIcon {
    private static weak var shown: TrayIcon?
    public var tip: String { didSet { redraw() } }
    private let draw: (CGContext, CGFloat, Bool) -> Void, pressed: () -> Void
    /// `draw`: in a square of this side, over a dark bar or a light one.
    public init(tip: String, draw: @escaping (CGContext, CGFloat, Bool) -> Void, pressed: @escaping () -> Void) {
        (self.tip, self.draw, self.pressed) = (tip, draw, pressed)
        Self.shown = self
        redraw()
    }
    /// `draw` gives something else now.
    public func redraw() {
        // GNOME's bar is dark whatever the theme.
        let gnome = ProcessInfo.processInfo.environment["XDG_CURRENT_DESKTOP"]?.contains("GNOME") == true
        let side = 64, dark = gnome || hv_dark()
        guard let picture = drawnPicture(width: side, height: side, { draw($0, CGFloat(side), dark) })?.copied() else { return }
        hv_tray_show(tip, picture.base, Int32(side)) { DispatchQueue.main.async { MainActor.assumeIsolated { TrayIcon.shown?.pressed() } } }
    }
    public func remove() { hv_tray_remove() }
}
