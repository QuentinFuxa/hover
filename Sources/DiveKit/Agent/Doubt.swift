import Foundation

/// Words heard hands-free that Hover did not act on, and why.
public struct LeftAlone: Equatable, Sendable {
    public enum Reason: String, Sendable {
        /// Holo is confident that they were for someone else.
        case elsewhere
        /// They may have been for Hover.
        case unsure
        /// No model said whether they were.
        case unchecked
        /// A yes that could place an order, and may have been for someone else. Only a new yes, checked again, counts.
        case order
    }

    public let words: String
    public let reason: Reason
    /// Hover asks whether they were for it. Otherwise it only says that it leaves them.
    public let asks: Bool
    /// The same words again have them done, without another check.
    public let again: Bool
}

/// The words Hover last left alone, and what the user says about them: "yes" when it asks, or the same words again.
@MainActor public struct Doubt {
    enum Answer: Equatable { case take(String), leave }

    /// Under this probability, the words were for someone else, and a question would only disturb. On the sentences of
    /// bench/addressed, no request of 124 is under it, and 9 of 110 said to others get a question (29 with 0.1).
    public nonisolated static let floor = 0.2
    /// How long a yes answers the question (s): about as long as it stays on screen. Later, it is more likely talk in the room.
    static let answerWindow: TimeInterval = 12
    static let repeatWindow: TimeInterval = 30

    private var left: LeftAlone?
    private var at: TimeInterval = 0
    private var open = false
    /// Questions in a row that got no answer. After two, the room is talking: Hover stops asking.
    private var unanswered = 0

    nonisolated static func reason(_ p: Double) -> LeftAlone.Reason { p >= floor ? .unsure : .elsewhere }

    /// `pending`: a yes is already awaited, for an order or a sensitive action. A question here would get a yes that goes there.
    mutating func leave(_ words: String, _ reason: LeftAlone.Reason, at now: TimeInterval, pending: Bool = false) -> LeftAlone {
        guard !pending else {
            left = nil
            open = false
            return LeftAlone(words: words, reason: reason, asks: false, again: false)
        }
        // Said twice in a row, words that seemed to be for someone else deserve a question.
        let reason = reason == .elsewhere && repeats(words, at: now) ? .unsure : reason
        let doubtful = reason == .unsure || reason == .unchecked
        // A word alone is often misheard: not worth a question.
        open = doubtful && unanswered < 2 && SpokenLanguage.count(words) > 1
        let left = LeftAlone(words: words, reason: reason, asks: open, again: doubtful)
        self.left = left
        at = now
        return left
    }

    /// What words begun at `time` say about the ones left alone. Nil: nothing, they are words of their own.
    mutating func answer(_ words: String, at time: TimeInterval) -> Answer? {
        guard let left else { return nil }
        if left.again, repeats(words, at: time) { return .take(left.words) }
        guard open else { return nil }
        if time >= at, time - at < Self.answerWindow, let yes = Self.reads(words, to: Phrases.leftAlone(left)) {
            settled()
            return yes ? .take(left.words) : .leave
        }
        open = false
        unanswered += 1
        return nil
    }

    /// The user answered, or gave an order that was certainly for Hover.
    mutating func settled() {
        left = nil
        open = false
        unanswered = 0
    }

    private func repeats(_ words: String, at time: TimeInterval) -> Bool {
        guard let left, time >= at, time - at < Self.repeatWindow else { return false }
        return Agent.intentKey(left.words) == Agent.intentKey(words)
    }

    /// A plain yes or no to "Are you talking to me?". "OK", "pay" or "send it" are words of their own.
    private static func reads(_ words: String, to question: String) -> Bool? {
        guard !PlainYes.marked(words).contains("?") else { return nil }
        let said = UserAsk.withoutName(words)
        let line = ActionGate.fold(said).components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
        if line.isEmpty { return UserAsk.names(words) ? true : nil }
        if yes.contains(line) || PlainYes.answers(said, to: question) { return true }
        return no.contains(line) || UserAsk.reads(said) == false ? false : nil
    }

    private static let yes: Set<String> = [
        "yes", "yeah", "yep", "yup", "yes please", "yes do it", "do it", "yes go ahead", "go ahead", "yes i am", "i am", "yes i was", "i was", "yes you",
        "yes to you", "to you", "yes it was", "yes for you", "for you", "yes i m talking to you", "i m talking to you",
        "oui", "ouais", "oui s il te plait", "oui s il vous plait", "oui vas y", "vas y", "oui fais le", "fais le", "oui allez y", "allez y", "oui toi",
        "oui a toi", "a toi", "oui a vous", "a vous", "oui c est pour toi", "c est pour toi", "oui c est pour vous", "c est pour vous",
        "oui c etait pour toi", "c etait pour toi", "oui je te parle", "je te parle", "oui je vous parle",
    ]
    private static let no: Set<String> = [
        "not you", "no not you", "no i m not", "i m not", "no i wasn t", "not for you", "no not for you", "pas toi", "non pas toi", "pas a toi",
        "non pas a toi", "pas pour toi", "non pas pour toi", "pas vous", "non pas vous", "non pas a vous", "pas pour vous", "non pas pour vous",
    ]
}
