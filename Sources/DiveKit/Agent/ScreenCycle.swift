import CoreGraphics
import Foundation

/// A task can revisit the same screens using different actions (including keys and scrolling).
/// A thumbnail match is only a cue to reconsider. Only a repeated scroll path with matching full-frame fingerprints can stop a task.
struct ScreenCycle {
    struct Revisit {
        let previousStep: Int
        let repetitions: Int
        let period: Int?
        let exploration: Command.Direction?

        var stop: Bool { period != nil }

        var note: String {
            let path = "This looks like the same screen transition as step \(previousStep) (\(repetitions) visits). "
            if let exploration {
                return path + "You are scrolling back and forth over previously seen content. "
                    + "If still searching, continue scrolling \(exploration.rawValue) for several steps, checking each new view. "
                    + "Avoid reversing until you reach new content or a boundary."
            }
            return path + "Check whether the requested work is advancing. If not, try a different approach. "
                + "Do not repeat a change that may already have succeeded."
        }
    }

    private struct Transition {
        let from: [UInt8]
        let to: [UInt8]
        let step: Int
        let scroll: Scroll?
    }

    private struct Scope: Equatable {
        let pid: Int32
        let revision: Int
        let display: CGDirectDisplayID
        let bounds: CGRect
        let size: CGSize
    }

    private struct Scroll: Equatable {
        let start: Int
        let end: Int
        let direction: Command.Direction

        // Hash every byte, including small details that disappear in the thumbnail.
        // The fingerprints live only in this task. No full-size screenshots are retained.
        static func fingerprint(_ jpeg: Data) -> Int {
            var hasher = Hasher()
            jpeg.withUnsafeBytes { hasher.combine(bytes: $0) }
            return hasher.finalize()
        }
    }

    /// Require uninterrupted scrolling over the same views in the same order, with at least one
    /// direction change. Two movements must repeat four times, longer paths three times.
    private func scrollPeriod() -> Int? {
        for period in 2...4 {
            let count = period * (period == 2 ? 4 : 3)
            let path = recent.suffix(count)
            guard path.count == count, let first = path.first, let last = path.last, last.step - first.step == count - 1 else { continue }
            let moves = path.compactMap(\.scroll)
            guard moves.count == count, moves.contains(where: { $0.direction != moves[0].direction }),
                zip(moves, moves.dropFirst()).allSatisfy({ $0.end == $1.start }),
                moves.dropFirst(period).elementsEqual(moves.dropLast(period))
            else { continue }
            return period
        }
        return nil
    }

    private var recent: [Transition] = []
    private var exploration: Command.Direction?
    private var scope: Scope?

    /// One A → B → A is a legitimate return. Warn only when the agent goes A → B again.
    /// No consecutive-action requirement: a wait, a missed click or a detour can separate the visits.
    mutating func record(
        before: Frame, after: Frame, step: Int, pid: Int32?, revision: Int, attempted: Bool, reset: Bool, scroll: Command.Direction? = nil
    ) -> Revisit? {
        guard !reset, let pid, before.displayID == after.displayID, before.bounds == after.bounds, before.pixelSize == after.pixelSize else {
            recent.removeAll()
            return nil
        }
        let current = Scope(pid: pid, revision: revision, display: before.displayID, bounds: before.bounds, size: before.pixelSize)
        if scope != current { recent.removeAll() }
        scope = current
        recent.removeAll { step - $0.step >= 12 }
        guard attempted, before.jpeg != after.jpeg else { return nil }
        let from = ViewPrint.of(before.jpeg), to = ViewPrint.of(after.jpeg)
        guard !from.isEmpty, !to.isEmpty, !ViewPrint.same(from, to) else { return nil }

        let move = scroll.map { Scroll(start: Scroll.fingerprint(before.jpeg), end: Scroll.fingerprint(after.jpeg), direction: $0) }
        if let move, let previous = recent.last, previous.step == step - 1, let prior = previous.scroll,
            prior.end == move.start, (prior.direction == .up || prior.direction == .down) == (move.direction == .up || move.direction == .down)
        {
            // Keep the search direction stable across reversals.
            exploration = exploration ?? prior.direction
        } else {
            exploration = nil
        }
        let matches = recent.filter { ViewPrint.same($0.from, from) && ViewPrint.same($0.to, to) }
        recent.append(Transition(from: from, to: to, step: step, scroll: move))
        guard let last = matches.last else { return nil }
        return Revisit(
            previousStep: last.step, repetitions: matches.count + 1, period: move == nil ? nil : scrollPeriod(),
            exploration: last.scroll == move ? exploration : nil)
    }
}
