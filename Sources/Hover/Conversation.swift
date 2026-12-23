import AppKit
import DiveKit

/// A request and what came of it, for the list under the orb.
struct Activity {
    let id = UUID()
    var request: String?
    /// What Hover is doing or asking, until the outcome.
    var now: String?
    /// The answer, or why the task stopped or failed.
    var outcome: String?
    var failed = false
    /// The outcome is an answer: worth reading again once something else is asked.
    var answered = false
}

/// The request in progress or the last one, and the answers before it. Never written to disk.
struct Conversation {
    static let kept = 2
    private(set) var past: [Activity] = []
    var current = Activity()

    mutating func begin(_ request: String?) {
        if current.answered { keep(current) }
        current = Activity(request: request)
    }

    /// An answer given beside the task, which goes on.
    mutating func answered(_ question: String, _ answer: String) {
        keep(Activity(request: question, outcome: answer, answered: true))
    }

    private mutating func keep(_ a: Activity) { past = Array(([a] + past).prefix(Self.kept)) }

    /// The latest first. Until something new is asked, that is the last answer.
    var exchanges: [Activity] {
        current.request == nil && current.outcome == nil && !past.isEmpty ? past : [current] + past
    }
}

/// An earlier exchange on one line: what was asked. A click opens it.
final class ExchangeRow: NSButton {
    static let height: CGFloat = 26, inset: CGFloat = 8
    let id: UUID
    private let request: String
    private var hover = false {
        didSet {
            guard hover != oldValue else { return }
            (hover ? NSCursor.pointingHand : .arrow).set()
            needsDisplay = true
        }
    }

    init(_ a: Activity) {
        id = a.id
        request = "“" + (a.request ?? "").components(separatedBy: .newlines).joined(separator: " ") + "”"
        super.init(frame: .zero)
        title = request
        isBordered = false
        setAccessibilityLabel(request)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        if hover {
            NSColor(white: 1, alpha: isHighlighted ? 0.2 : 0.1).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        }
        let cut = NSMutableParagraphStyle()
        cut.lineBreakMode = .byTruncatingTail
        let words = NSAttributedString(
            string: request,
            attributes: [
                .font: H.sans(12.5, 450), .foregroundColor: hover ? H.paper : H.limestone.withAlphaComponent(0.75), .paragraphStyle: cut,
            ])
        let height = ceil(words.size().height)
        words.draw(in: NSRect(x: Self.inset, y: ((bounds.height - height) / 2).rounded(), width: bounds.width - 2 * Self.inset, height: height))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    // Closing the list sends no exit event.
    override func viewDidHide() { super.viewDidHide(); hover = false }
}
