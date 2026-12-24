import Foundation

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
