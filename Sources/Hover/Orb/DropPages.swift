import AppKit
import DiveKit

/// Words that wrap, and the height they take.
private final class Paragraph: NSTextField {
    /// The clear margin a text field keeps on each side of its words.
    static let margin: CGFloat = 2

    convenience init(_ text: String, _ font: NSFont, _ ink: NSColor) {
        self.init(wrappingLabelWithString: text)
        self.font = font; textColor = ink; isSelectable = false
    }
    /// The width of its longest line, unwrapped.
    var natural: CGFloat { ceil(cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: 10_000, height: 10_000)).width ?? 0) }
    var line: CGFloat { ceil(NSAttributedString(string: "X", attributes: [.font: font ?? H.sans(13)]).size().height) }
    func height(_ width: CGFloat) -> CGFloat {
        stringValue.isEmpty ? 0 : ceil(cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10_000)).height ?? 0)
    }
}

/// An answer as it is written, with its cross.
final class ReplyPage: DropPage {
    private static let left: CGFloat = 16, right: CGFloat = 38, top: CGFloat = 12, lines: CGFloat = 8
    let answer = AnswerPage()
    let cross = CloseCross()
    /// The last word is on screen.
    var onWritten: (() -> Void)?
    /// What a press does, for those who cannot click it.
    var action: (() -> Void)? { didSet { setAccessibilityRole(action == nil ? .group : .button) } }
    private var text = "", complete = false, width: CGFloat = 0, dirty = false, told = false

    init(onClose: @escaping () -> Void) {
        super.init(frame: .zero)
        addSubview(answer); addSubview(cross)
        answer.setFrameOrigin(NSPoint(x: Self.left, y: Self.top))
        cross.action = onClose
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError() }

    func write(_ text: String, complete: Bool) { self.text = text; self.complete = complete; dirty = true }

    override func fit(width: CGFloat, room: CGFloat) -> NSSize {
        if dirty || width != self.width {
            // The first word waits for the drop to be out of the orb.
            answer.write(text, complete: complete, width: width - Self.left - Self.right, after: 0.28)
            dirty = false; self.width = width
            setAccessibilityLabel(answer.plain)
        }
        let written = answer.written
        let size = NSSize(width: max(64, written.width + Self.left + Self.right), height: written.height + 2 * Self.top)
        cross.setFrameOrigin(NSPoint(x: size.width - 9 - cross.frame.width, y: cross.frame.minY))
        return size
    }
    override var folded: CGFloat? { Self.lines * AnswerPage.line + 2 * Self.top }
    override var showsEnd: Bool { true }
    override var isDone: Bool { !dirty && answer.isWritten }
    /// The cross stays on the first line shown, at the right edge of the drop.
    override func scrolled(to y: CGFloat) { cross.setFrameOrigin(NSPoint(x: cross.frame.minX, y: y + Self.top)) }
    override func hurry() { if complete, !dirty { answer.finish() } }
    override func tick(_ dt: CGFloat) -> Bool {
        let writes = answer.tick(dt)
        if isDone, !told {
            told = true
            // Not from inside a frame: it may open the field.
            DispatchQueue.main.async { [weak self] in self?.onWritten?() }
        }
        return writes
    }
    override func target(_ p: NSPoint) -> NSView? { cross.frame.insetBy(dx: -4, dy: -4).contains(p) ? cross : nil }
    override func accessibilityPerformPress() -> Bool { action?(); return action != nil }
}

/// Why a task stopped or failed.
final class CardPage: DropPage {
    private static let pad: CGFloat = 14, head: CGFloat = 26
    private let icon = NSImageView()
    private let title: Paragraph, body: Paragraph
    private var glance: CGFloat = 0

    init(_ kind: StatusOrb.Kind, title: String, body: String) {
        self.title = Paragraph(title, H.sans(13.5, 600), H.paper)
        self.body = Paragraph(body, H.sans(13, 450), H.limestone)
        super.init(frame: .zero)
        let (symbol, ink) = kind == .stopped ? ("hand.raised.fill", H.steel) : ("exclamationmark.triangle.fill", H.alarm)
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .semibold))
        icon.contentTintColor = ink
        for view in [icon, self.title, self.body] as [NSView] { addSubview(view) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func fit(width: CGFloat, room: CGFloat) -> NSSize {
        let pad = Self.pad, most = min(width, StatusOrb.cardWidth) - 2 * pad
        let inner = min(most, max(title.natural + 26, body.natural))
        let words = body.height(inner)
        icon.frame = NSRect(x: pad, y: pad, width: 18, height: 20)
        title.frame = NSRect(x: pad + 26, y: pad, width: inner - 26 + 4, height: 20)
        body.frame = NSRect(x: pad - Paragraph.margin, y: pad + Self.head, width: inner, height: words)
        // Three lines at a glance.
        glance = pad + Self.head + min(words, 3 * body.line) + pad
        return NSSize(width: inner + 2 * pad, height: words == 0 ? 2 * pad + 20 : pad + Self.head + words + pad)
    }
    override var folded: CGFloat? { glance }
}

/// The question before an action that needs the user's yes.
final class QuestionPage: DropPage {
    let cancel: ChipButton, accept: ChipButton
    private let text: Paragraph, detail: Paragraph

    init(_ question: UserAsk.Question, answered: @escaping (Bool) -> Void) {
        text = Paragraph(question.text, H.sans(13, 500), H.paper)
        detail = Paragraph(question.detail, H.sans(12, 450), H.steel)
        cancel = ChipButton(question.french ? "Annuler" : "Cancel") { answered(false) }
        accept = ChipButton(question.french ? "Oui" : "Yes", filled: true) { answered(true) }
        super.init(frame: .zero)
        for view in [text, detail, cancel, accept] as [NSView] { addSubview(view) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func fit(width: CGFloat, room: CGFloat) -> NSSize {
        let buttons = cancel.frame.width + 4 + accept.frame.width, left: CGFloat = 16, right: CGFloat = 10
        let words = min(width - left - 14 - buttons - right, max(text.natural, detail.natural))
        let first = text.height(words), second = detail.height(words)
        let all = first + (second > 0 ? 2 + second : 0), height = max(ChipButton.height, all) + 20
        text.frame = NSRect(x: left, y: ((height - all) / 2).rounded(), width: words, height: first)
        detail.frame = NSRect(x: left, y: text.frame.maxY + 2, width: words, height: second)
        let y = ((height - ChipButton.height) / 2).rounded()
        cancel.setFrameOrigin(NSPoint(x: left + words + 14, y: y))
        accept.setFrameOrigin(NSPoint(x: cancel.frame.maxX + 4, y: y))
        return NSSize(width: accept.frame.maxX + right, height: height)
    }
    override func target(_ p: NSPoint) -> NSView? { [cancel, accept].first { $0.frame.contains(p) } }
}

/// Something to read before it is allowed: a change in a window, an address, a secret, a tool. The message scrolls; the
/// buttons stay in sight.
final class ReviewPage: DropPage {
    let cancel: ChipButton, accept: ChipButton
    private static let pad: CGFloat = 16
    private let title: Paragraph
    private let scroll = NSScrollView()
    private let message = NSTextView(usingTextLayoutManager: false)

    var text: String { message.string }

    init(_ title: String, message words: String, code: String?, accept yes: String, answered: @escaping (Bool) -> Void) {
        self.title = Paragraph(title, H.sans(13.5, 600), H.paper)
        cancel = ChipButton("Cancel") { answered(false) }
        accept = ChipButton(yes, filled: true) { answered(true) }
        super.init(frame: .zero)
        let text = NSMutableAttributedString(string: words, attributes: [.font: H.sans(13, 450), .foregroundColor: H.limestone])
        if let code { text.append(NSAttributedString(string: "\n\n" + code, attributes: [.font: H.mono(12), .foregroundColor: H.limestone])) }
        message.textStorage?.setAttributedString(text)
        message.isEditable = false; message.isSelectable = false; message.drawsBackground = false
        message.textContainerInset = .zero; message.textContainer?.lineFragmentPadding = 0
        message.isVerticallyResizable = true
        message.textContainer?.widthTracksTextView = true
        scroll.drawsBackground = false; scroll.documentView = message
        scroll.hasVerticalScroller = true; scroll.scrollerStyle = .overlay; scroll.verticalScrollElasticity = .none
        scroll.appearance = NSAppearance(named: .darkAqua)
        for view in [self.title, scroll, cancel, accept] as [NSView] { addSubview(view) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func fit(width: CGFloat, room: CGFloat) -> NSSize {
        let pad = Self.pad, inner = min(width, StatusOrb.cardWidth) - 2 * pad, top = pad - 4 + title.height(inner) + 8
        if message.frame.width != inner { message.setFrameSize(NSSize(width: inner, height: message.frame.height)) }
        if let layout = message.layoutManager, let box = message.textContainer {
            layout.ensureLayout(for: box)
            let whole = ceil(layout.usedRect(for: box).height), rest = top + 10 + ChipButton.height + 10
            title.frame = NSRect(x: pad - Paragraph.margin, y: pad - 4, width: inner, height: title.height(inner))
            scroll.frame = NSRect(x: pad, y: top, width: inner, height: min(whole, max(36, min(room, 420) - rest)))
        }
        let y = scroll.frame.maxY + 10
        accept.setFrameOrigin(NSPoint(x: pad + inner + 6 - accept.frame.width, y: y))
        cancel.setFrameOrigin(NSPoint(x: accept.frame.minX - 4 - cancel.frame.width, y: y))
        return NSSize(width: inner + 2 * pad, height: y + ChipButton.height + 10)
    }
    override func target(_ p: NSPoint) -> NSView? {
        [cancel, accept].first { $0.frame.contains(p) } ?? (scroll.frame.contains(p) && message.frame.height > scroll.frame.height + 1 ? scroll : nil)
    }
}
