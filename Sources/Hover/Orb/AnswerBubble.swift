import AppKit
import DiveKit

/// The answer to the current question, in a drop under the orb. It is written word by word and folds back once there was time
/// to read it; the orb keeps it in its list. The pointer unfolds it, its cross closes it. After a typed request the user can go
/// on from it: a small field drops from it, what they send goes up into the orb, and only the next answer comes down.
@MainActor final class AnswerBubble {
    /// The user closed it.
    var onClose: (() -> Void)?
    /// The last word of a final reply is on screen.
    var onWritten: (() -> Void)?

    private let orb: StatusOrb
    private var shown: (drop: Drop, page: ReplyPage)?
    private var text = ""
    private var final = false
    /// The reply being written when the user closed it: the rest of it stays closed.
    private var closed: String?
    /// What a click on it does. A bubble that offers something gives way to any other.
    private var action: (() -> Void)?
    /// It answers a question asked beside a running task: the task's own progress leaves it up.
    private(set) var aside = false
    /// It waits for the user, not for its time.
    private var stays = false
    /// The last request came from the keyboard, not from the voice.
    private var typed = true
    /// The field under it.
    private var reply: (drop: Drop, field: RequestField)?
    /// The last request was sent from under an answer, and Hover only had to talk since.
    private(set) var isTalk = false

    var isPreviewing: Bool { shown != nil && !final }
    var isFree: Bool { shown == nil || action != nil }

    init(under orb: StatusOrb) { self.orb = orb }

    /// The parser supplies cumulative prefixes, so a partial escape can be skipped, and finishing never starts the same
    /// sentence a second time. `stays`: a question, until the user answers. `button`: what can be done about it, such as bringing up what was
    /// done out of sight.
    func update(
        _ answer: String, final: Bool, aside: Bool = false, stays: Bool = false, action: (() -> Void)? = nil,
        button: (title: String, press: () -> Void)? = nil
    ) {
        let reply = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty else { dismiss(); return }
        if let closed {
            let same = reply.utf8.starts(with: closed.utf8)
            self.closed = same && !final ? closed : nil
            if same { return }
        }
        if self.final || self.aside != aside || !reply.utf8.starts(with: text.utf8) { leave() }
        text = reply
        self.final = final
        self.aside = aside
        self.stays = stays
        self.action = action
        // Nothing to read yet, such as the first rows of a table: no empty bubble.
        guard final || shown != nil || !AnswerMarkdown.lines(reply, complete: false).isEmpty else { return }
        let (drop, page) = shown ?? open()
        page.replies = typed && !aside && action == nil
        page.write(reply, complete: final)
        if final { orb.announce(reply) }
        page.action = action == nil ? nil : { [weak self] in self?.press() }
        page.button = button.map { button in
            ChipButton(button.title, filled: true) { [weak self] in
                self?.dismiss()
                button.press()
            }
        }
        drop.life = final && !stays && self.reply == nil ? readingTime : nil
        drop.refresh()
    }

    /// With a button, time to notice it and to reach it too.
    private var readingTime: CGFloat { min(30, (shown?.page.button == nil ? 4.5 : 10) + CGFloat(text.count) / 20) }

    private func open() -> (drop: Drop, page: ReplyPage) {
        let page = ReplyPage(
            onClose: { [weak self] in
                self?.close()
                self?.onClose?()
            }, onReply: { [weak self] in self?.openField(takingKeyboard: true) })
        page.onWritten = { [weak self, weak page] in
            guard let self, self.shown?.page === page, !self.aside else { return }
            self.onWritten?()
        }
        let drop = orb.hang(page)
        drop.onClick = { [weak self] in self?.press() }
        drop.onEnd = { [weak self] in self?.close() }
        shown = (drop, page)
        return (drop, page)
    }

    private func press() {
        guard let action else { return }
        dismiss()
        action()
    }

    private func close() {
        let rest = final ? nil : text
        dismiss()
        closed = rest
    }

    func dismiss() {
        isTalk = false
        leave()
    }

    private func leave() {
        shutField()
        closed = nil
        shown?.drop.close()
        shown = nil
        text = ""
        final = false
        aside = false
        stays = false
        action = nil
    }

    /// The task moved on: its own answer goes, one given beside it stays for its reading time. `acts`: Hover's hand is on the
    /// screen, and the user may be too when it ends. The field then waits to be asked for.
    func taskMoved(acts: Bool = false) {
        if acts { isTalk = false }
        if !aside { leave() }
    }

    // MARK: going on from it

    func wasTyped() { typed = true }
    /// What follows words said is said too.
    func wasSpoken() {
        dismiss()
        typed = false
    }

    /// Lets the field fall from the answer. False when the user cannot go on from it. `passing`: nobody asked for it, so it goes
    /// with the answer if nothing is typed.
    @discardableResult func openField(takingKeyboard: Bool, passing: Bool = false) -> Bool {
        guard let (drop, page) = shown, final, page.replies else { return false }
        page.hurry()
        page.replying = true
        drop.life = passing ? readingTime + 6 : nil
        let field = reply?.field ?? hangField(under: drop)
        orb.lend(field, takingKeyboard: takingKeyboard) { [weak self, weak field] in
            guard let self, let field, self.reply?.field === field else { return }
            // Words not sent yet stay where they are, unless the orb's own field opened.
            if field.isEmpty || self.orb.typing { self.closeField() }
        }
        return true
    }

    private func hangField(under answer: Drop) -> RequestField {
        let page = FieldPage(), field = page.field, drop = orb.hang(page, under: answer)
        field.onSubmit = { [weak self] in self?.send($0) }
        field.onCancel = { [weak self] in self?.closeField() }
        field.onChange = { [weak drop, weak answer, weak field] in
            if field?.isEmpty == false { answer?.life = nil }
            drop?.refresh()
        }
        field.onClick = { [weak self] _ in self?.openField(takingKeyboard: true) }
        field.onDrag = { [weak orb] in orb?.drag(by: $0, ended: $1) }
        field.onMenu = { [weak orb] in orb?.onMenu?() }
        reply = (drop, field)
        return field
    }

    /// The field goes back into the answer, which was read already.
    func closeField() {
        guard let shown, reply != nil else { return }
        shutField()
        shown.drop.life = stays ? nil : 4.5
        shown.drop.refresh()
    }

    private func shutField() {
        guard let reply else { return }
        self.reply = nil
        shown?.page.replying = false
        reply.drop.close()
        orb.takeBack()
    }

    /// ⌃⌘H: opens the field, or gives the keyboard back. False: no answer here to go on from.
    func toggleField() -> Bool {
        guard !orb.typing, shown != nil else { return false }
        guard reply != nil, orb.hasKeys else { return openField(takingKeyboard: true) }
        closeField()
        return true
    }

    /// The words and the answer they follow go up into the orb.
    private func send(_ words: String) {
        leave()
        isTalk = true
        orb.submit(words)
    }
}
