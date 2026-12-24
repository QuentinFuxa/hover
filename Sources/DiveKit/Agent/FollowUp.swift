import Foundation

/// The moments after an exchange with Hover, when what the user says next goes on with it and needs no check.
struct FollowUp {
    private var endedAt: TimeInterval?
    /// The last order taken was certainly for Hover. Words taken only because they came after another order do not count, or
    /// talk in the room would keep the conversation open for itself.
    private var sure = false

    func covers(_ saidAt: TimeInterval) -> Bool { Agent.justOpened(endedAt, saidAt: saidAt) }

    mutating func took(sure: Bool) {
        self.sure = sure
        if !sure { endedAt = nil }
    }

    mutating func ended(at now: TimeInterval) { if sure { endedAt = now } }
}
