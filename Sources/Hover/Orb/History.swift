import AppKit
import DiveKit

/// What the orb's body holds once it is lowered: the last request and its answer, and the ones before, a line each. A click
/// on one opens it in place. "Quit" is at the end.
final class History: NSView {
    private static let foot: CGFloat = 42
    let quit = ChipButton("Quit", size: 12)
    /// The user chose an exchange, or their pointer rests on it: it is shown whole.
    private(set) var whole = false
    private var opened: UUID?
    private var rows: [ExchangeRow] = []
    private let quits = Spring(0, 0.4, 1)

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        addSubview(quit)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    func update(_ c: Conversation, width: CGFloat) {
        let list = c.exchanges
        // Something new was asked: back to the latest.
        if opened != nil, !list.contains(where: { $0.id == opened }) || rows.first?.id != list.first?.id { reset() }
        for row in rows where !list.contains(where: { $0.id == row.id }) { row.removeFromSuperview() }
        rows = list.map { exchange in
            if let row = rows.first(where: { $0.id == exchange.id }) { row.set(exchange, width: width); return row }
            let row = ExchangeRow(exchange, width: width)
            row.title.action = { [weak self] in
                self?.opened = exchange.id; self?.whole = true
            }
            addSubview(row)
            return row
        }
    }

    func reset() { opened = nil; whole = false }
    func showWhole() { whole = true }

    /// The height it wants. `shown`: how much of it the body uncovers. `room`: the most there is.
    func aim(listed: Bool, shown: CGFloat, room: CGFloat) -> CGFloat {
        let open = rows.first { $0.id == opened } ?? rows.first
        let titles = rows.reduce(0) { $0 + $1.titleHeight(whole: $1 === open && whole) }
        let left = max(AnswerPage.line, room - titles - Self.foot - 6)
        var y: CGFloat = 4
        for row in rows {
            row.aim(open: row === open, whole: whole, room: left, seen: listed && shown > (y - 4) * 0.8 + 14)
            row.y = y
            y += row.height
        }
        let wanted = rows.reduce(4) { $0 + $1.wanted } + Self.foot - 4
        quits.to = listed && shown > wanted - 26 ? 1 : 0
        return wanted
    }

    var springs: [Spring] { rows.flatMap(\.springs) + [quits] }

    func arrange(width: CGFloat) {
        for row in rows { row.arrange(width: width) }
        let end = rows.last.map { $0.y + $0.height } ?? 0
        quit.alphaValue = quits.x.clamped(0, 1)
        quit.setFrameOrigin(NSPoint(x: width - 10 - quit.frame.width, y: end + 7))
    }

    /// A row or "Quit" at a point of the list.
    func target(_ p: NSPoint) -> HotView? {
        if quit.frame.contains(p) { return quit }
        return rows.first { $0.frame.contains(p) && p.y < $0.frame.minY + $0.title.frame.height }?.title
    }
    func isOnOpenExchange(_ p: NSPoint) -> Bool { rows.contains { $0.isOpen && $0.frame.contains(p) } }
    func scroll(by delta: CGFloat) { rows.first { $0.isOpen }?.scroll(by: delta) }
}

/// A request and, once it is open, what came of it.
private final class ExchangeRow: NSView {
    private static let line: CGFloat = 30, glance: CGFloat = 60, inset: CGFloat = 8, pad: CGFloat = 10
    let id: UUID
    let title = ExchangeTitle()
    var y: CGFloat = 0
    private(set) var isOpen = false
    private var shown: (request: String?, words: String?, failed: Bool, over: Bool, width: CGFloat)?
    private let answer = AnswerPage()
    private let sheet = FlippedView()
    private let fade = Fade()
    private let head = Spring(30, 0.42, 0.8), body = Spring(0, 0.42, 0.8), bold = Spring(0, 0.35, 1), seen = Spring(0, 0.42, 0.8)
    private let scrolled = Spring(0, 0.42, 1)
    var springs: [Spring] { [head, body, bold, seen, scrolled] }

    init(_ exchange: Activity, width: CGFloat) {
        id = exchange.id
        super.init(frame: .zero)
        wantsLayer = true
        sheet.wantsLayer = true
        sheet.layer?.masksToBounds = true
        sheet.layer?.mask = fade
        sheet.addSubview(answer)
        addSubview(sheet); addSubview(title)
        set(exchange, width: width)
        head.end()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    func set(_ exchange: Activity, width: CGFloat) {
        // Words that were not understood have an outcome and no request.
        let request = exchange.request.map { "“" + $0 + "”" } ?? (exchange.outcome == nil ? "Nothing yet. Ask Hover something." : nil)
        let words = exchange.outcome ?? exchange.now.map { Phrases.shown($0) }, over = exchange.outcome != nil
        if let shown, shown == (request, words, exchange.failed, over, width) { return }
        shown = (request, words, exchange.failed, over, width)
        title.set(request ?? "", width: width - 2 * (Self.inset + Self.pad))
        answer.show(words ?? "", width: width - 2 * (Self.inset + Self.pad), ink: !over ? H.steel : exchange.failed ? H.alarm : nil)
    }

    private var words: CGFloat { (shown?.words ?? "").isEmpty ? 0 : answer.fullHeight }
    func titleHeight(whole: Bool) -> CGFloat { title.text.isEmpty ? 0 : whole ? title.wrapped : Self.line }
    var height: CGFloat { head.x + body.x }
    var wanted: CGFloat { head.to + body.to }

    func aim(open: Bool, whole: Bool, room: CGFloat, seen visible: Bool) {
        if open != isOpen { isOpen = open; scrolled.to = 0 }
        title.wraps = open && whole
        head.to = titleHeight(whole: open && whole)
        body.to = open && words > 0 ? min(room, whole ? words : min(words, Self.glance)) + 6 : 0
        bold.to = open ? 1 : 0
        seen.to = visible ? 1 : 0
        scrolled.to = min(scrolled.to, max(0, words + 6 - body.to))
    }

    func scroll(by delta: CGFloat) { scrolled.jump((scrolled.to - delta).clamped(0, max(0, words + 6 - body.to))) }

    func arrange(width: CGFloat) {
        let k = seen.x.clamped(0, 1)
        frame = NSRect(x: Self.inset, y: y - (1 - seen.x) * 12, width: width - 2 * Self.inset, height: max(0, height))
        alphaValue = k
        title.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, head.x))
        title.weight = bold.x.clamped(0, 1)
        sheet.frame = NSRect(x: 0, y: head.x, width: bounds.width, height: max(0, body.x))
        sheet.alphaValue = (body.x / 40).clamped(0, 1)
        answer.setFrameOrigin(NSPoint(x: Self.pad, y: -scrolled.x))
        fade.cut(sheet.bounds.size, above: scrolled.x, below: words + 6 - scrolled.x - body.x, clear: 0, whole: 22)
    }
}

/// What was asked: one line, or all of it.
private final class ExchangeTitle: HotView {
    private(set) var text = ""
    /// Its height once it wraps.
    private(set) var wrapped: CGFloat = 30
    /// How open its exchange is, 0…1.
    var weight: CGFloat = 0 { didSet { if weight != oldValue { needsDisplay = true } } }
    var wraps = false { didSet { if wraps != oldValue { needsDisplay = true } } }
    private var inner: CGFloat = 0

    func set(_ text: String, width: CGFloat) {
        self.text = text; inner = width
        let all = words(1, wraps: true).boundingRect(with: NSSize(width: width, height: 10_000), options: .usesLineFragmentOrigin)
        wrapped = max(30, min(ceil(all.height), 12 * 18) + 12)
        describe(text)
        needsDisplay = true
    }

    private func words(_ weight: CGFloat, wraps: Bool) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        style.minimumLineHeight = 18; style.maximumLineHeight = 18
        let ink = H.paper.withAlphaComponent(mix(hot ? 0.9 : 0.66, 1, weight))
        return NSAttributedString(
            string: wraps ? text : text.components(separatedBy: .newlines).joined(separator: " "),
            attributes: [.font: H.sans(13.5, mix(450, 600, (weight * 8).rounded() / 8)), .foregroundColor: ink, .paragraphStyle: style])
    }

    override func draw(_ dirtyRect: NSRect) {
        if hot {
            NSColor(white: 1, alpha: pressed ? 0.16 : 0.09).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
        }
        words(weight, wraps: wraps).draw(
            with: NSRect(x: 10, y: 6, width: inner, height: wraps ? wrapped - 12 : 18), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
