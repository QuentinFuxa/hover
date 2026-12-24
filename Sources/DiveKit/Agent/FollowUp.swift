import Foundation

/// The moments after an exchange with Hover, when what the user says next goes on with it and needs no check.
struct FollowUp {
    private var endedAt: TimeInterval?
    /// The last order taken was certainly for Hover. Words taken only because they came after another order do not count, or
    /// talk in the room would keep the conversation open for itself.
    private var sure = false

    /// Not while the question about the total of an order is open: a "yes" in the room must not place it.
    func covers(_ saidAt: TimeInterval, _ wait: OrderWait) -> Bool { Agent.justOpened(endedAt, saidAt: saidAt) && wait.order(at: saidAt) == nil }

    mutating func took(sure: Bool) {
        self.sure = sure
        if !sure { endedAt = nil }
    }

    mutating func ended(at now: TimeInterval) { if sure { endedAt = now } }
}
