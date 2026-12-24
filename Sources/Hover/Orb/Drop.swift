import AppKit

/// What a drop holds. It says its size; the drop shows as much of it as there is room for.
class DropPage: NSView {
    override var isFlipped: Bool { true }

    /// The whole of it, at most `width` wide. `room`: the height a page that scrolls inside itself keeps to.
    func fit(width: CGFloat, room: CGFloat) -> NSSize { .zero }
    /// The height shown until the pointer rests on the drop. nil: all of it.
    var folded: CGFloat? { nil }
    /// Folded, it shows its end: an answer that is being written.
    var showsEnd: Bool { false }
    /// Nothing more will come: it can be read, and its time runs.
    var isDone: Bool { true }
    /// True while something inside still moves.
    func tick(_ dt: CGFloat) -> Bool { false }
    /// Its first line shown is `y` down.
    func scrolled(to y: CGFloat) {}
    /// The pointer is on it: what is still being shown can come at once.
    func hurry() {}
    /// What is under the pointer: a button, or nil for the drop itself.
    func target(_ p: NSPoint) -> NSView? { nil }
}

/// It leaves the orb by a neck that thins and breaks, holds words, and goes back the same way.
/// Several can hang at once: the latest is next to the orb, the others make room.
@MainActor final class Drop {
    /// The edge it hangs from, in the orb's world (y down).
    struct Source {
        /// The middle of the sphere, and the left edge drops line up with.
        var x: CGFloat, left: CGFloat
        var edge: CGFloat
        var up: Bool
        /// The width and the height it may take.
        var span: ClosedRange<CGFloat>, room: CGFloat
    }

    static let gap: CGFloat = 10, radius: CGFloat = 18
    /// The seconds left once it can be read; nil: it stays.
    var life: CGFloat?
    /// It waits for the user's yes or no.
    var asks = false
    /// A click on it.
    var onClick: (() -> Void)?
    /// Its time is over, or something else takes its place.
    var onEnd: (() -> Void)?
    /// It has to move, or its page changed.
    var onChange: (() -> Void)?

    let page: DropPage
    let view = Grab()
    private(set) var isLive = true
    /// Back in the orb: nothing of it is left.
    private(set) var isGone = false

    private let x, edge, width, height, content, scroll: Spring
    private let fade = Fade()
    private var up = false
    /// The pointer rests on it: it shows all of its page.
    private var open = false
    private var left: CGFloat = 0
    private var size = NSSize.zero
    /// The room its page was last laid out for, once nothing more comes.
    private var fitted: NSSize?
    /// It has been wide enough for its words.
    private var arrived = false
    /// Folded, it never gets shorter while it is written.
    private var tallest: CGFloat = 0
    /// The page of the drop it took over from, until it has faded.
    private var before: (page: DropPage, alpha: Spring)?
    private var all: [Spring] { [x, edge, width, height, content, scroll] + (before.map { [$0.alpha] } ?? []) }

    /// `taking`: a drop on its way back. This one goes on from where it is, instead of crossing it.
    init(_ page: DropPage, from source: Source, taking old: Drop? = nil) {
        self.page = page
        up = source.up
        x = old?.x ?? Spring(source.x - 14, 0.44, 0.8)
        edge = old?.edge ?? Spring(source.edge + (up ? 18 : -18), 0.46, 0.7)
        width = old?.width ?? Spring(28, 0.48, 0.78)
        height = old?.height ?? Spring(18, 0.42, 0.82)
        content = Spring(0, 0.3, 1)
        scroll = Spring(0, 0.42, 1)
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        view.layer?.mask = fade
        view.addSubview(page)
        page.alphaValue = 0
        if let old, old.content.x > 0.05 {
            old.content.tune(0.16, 1).to = 0
            view.addSubview(old.page)
            before = (old.page, old.content)
        }
        view.onClick = { [weak self] _ in self?.onClick?() }
        view.onScroll = { [weak self] in self?.scroll(by: $0) }
    }

    func close() { isLive = false; onChange?() }
    /// Its page has other words.
    func refresh() { fitted = nil; onChange?() }

    // MARK: where it is

    var frame: CGRect {
        let h = max(12, height.x)
        return CGRect(x: x.x, y: up ? edge.x - h : edge.x, width: max(16, width.x), height: h)
    }
    /// The edge the next drop hangs from.
    var far: CGFloat { up ? frame.minY : frame.maxY }
    /// Where it is going, for the window to have room.
    var reach: CGRect {
        CGRect(x: x.to, y: up ? edge.to - height.to : edge.to, width: width.to, height: height.to).union(frame)
    }
    /// The height it wants and the gap above it, for the ones after it.
    var takes: CGFloat { isLive ? height.to + Self.gap : 0 }

    func shift(_ d: CGVector) { x.shift(d.dx); edge.shift(d.dy) }

    /// `carried`: how far the orb went since the last frame. True while it moves.
    func tick(_ dt: CGFloat, from source: Source, carried: CGVector, pointed: Bool) -> Bool {
        x.x += carried.dx * 0.86; edge.x += carried.dy * 0.86
        // On the other side of the orb, it keeps its place, then passes.
        if up != source.up { edge.x += source.up ? height.x : -height.x; up = source.up }
        if isLive { aim(from: source, dt: dt, pointed: pointed) } else { leave(to: source) }
        let writes = page.tick(dt), moves = Motion.step(all, dt)
        if let alpha = before?.alpha.x, alpha < 0.02 { before?.page.removeFromSuperview(); before = nil }
        if !isLive, Motion.still || height.x < 24 && width.x < 46 { isGone = true; view.removeFromSuperview() }
        return writes || moves
    }

    private func aim(from source: Source, dt: CGFloat, pointed: Bool) {
        let most = source.span.upperBound - source.span.lowerBound
        let place = NSSize(width: min(StatusOrb.openWidth, most), height: source.room)
        if fitted != place {
            fitted = page.isDone ? place : nil
            size = page.fit(width: place.width, room: place.height)
        }
        // A pointer that only slips off the edge does not fold it.
        left = pointed ? 0 : left + dt
        if pointed { page.hurry() }
        let wanted = page.isDone && page.folded != nil && left < 0.2
        if wanted != open { open = wanted; scroll.to = 0 }
        let rest = page.folded ?? size.height
        tallest = max(tallest, min(rest, size.height))
        height.tune(0.42, 0.82).to = min(source.room, open ? size.height : tallest)
        width.tune(0.48, 0.78).to = max(width.to > 40 && !page.isDone ? width.to : 0, min(size.width, most))
        x.tune(0.44, 0.8).to = source.left.clamped(source.span.lowerBound, source.span.upperBound - width.to)
        edge.tune(0.46, 0.7).to = source.edge + (source.up ? -Self.gap : Self.gap)
        let hidden = max(0, size.height - height.to)
        scroll.to = open || !page.showsEnd ? min(scroll.to, hidden) : hidden
        // The words come once there is room for them, and hide while it passes the orb.
        arrived = arrived || width.x > width.to * 0.72
        content.tune(0.3, 1).to = arrived && abs(edge.x - edge.to) < 34 ? 1 : 0
        guard let life, page.isDone else { return }
        self.life = pointed ? max(life, 4) : life - dt
        if !pointed, life <= dt { self.life = nil; onEnd?() }
    }

    private func leave(to source: Source) {
        content.tune(0.16, 1).to = 0
        width.tune(0.34, 0.95).to = 26
        height.tune(0.3, 0.95).to = 16
        x.tune(0.34, 0.95).to = source.x - 13
        edge.tune(0.36, 0.95).to = source.edge + (source.up ? 20 : -20)
    }

    private func scroll(by delta: CGFloat) {
        guard isLive, size.height > height.to else { return }
        scroll.jump((scroll.to - delta).clamped(0, size.height - height.to))
    }

    // MARK: drawing

    /// Lays out the words and returns the outline.
    func arrange() -> CGPath {
        let frame = frame
        view.frame = frame
        view.layer?.cornerRadius = min(Self.radius, frame.height / 2)
        let hidden = max(0, scroll.x)
        page.frame = NSRect(origin: NSPoint(x: 0, y: -hidden), size: size)
        page.scrolled(to: hidden)
        page.alphaValue = content.x.clamped(0, 1)
        if let before { before.page.alphaValue = before.alpha.x.clamped(0, 1) }
        fade.cut(frame.size, above: hidden, below: isLive ? size.height - hidden - frame.height : 0)
        return Outline.body(
            frame, radius: Self.radius, rx: Motion.pace(width.v) * 0.7, ry: Motion.pace(height.v, half: 500), up: up)
    }

    /// A button of the page, or the drop itself, at a point of the world.
    func target(_ p: CGPoint) -> NSView? {
        guard isLive, frame.contains(p) else { return nil }
        return page.target(CGPoint(x: p.x - frame.minX, y: p.y - frame.minY + max(0, scroll.x))) ?? view
    }
}
