import Foundation

/// What the orb says Hover is doing. Listening and working replace each other only after a second, however fast the
/// task goes: thinking and acting are both working, and a short sentence does not make the orb blink. Turning
/// Hover off, a question, a pause and a failure show at once.
public struct CalmState {
    public enum Shown: Equatable, Sendable {
        case off, listening, working
        /// Working, but the server is slow or busy: the words say so.
        case delayed(String)
        case paused, asking, failed

        var calm: Bool {
            switch self {
            case .listening, .working, .delayed: return true
            case .off, .paused, .asking, .failed: return false
            }
        }
    }

    public private(set) var shown = Shown.off
    private var since = -Double.infinity
    private var next: (state: Shown, at: TimeInterval)?
    /// How long listening and working stay at least.
    public static let least = 1.0

    public init() {}

    /// Hover is now doing `state`. `lasting`: it counts only once it has lasted that long (a cough during a task).
    public mutating func now(_ state: Shown, lasting: TimeInterval = 0, at time: TimeInterval) {
        guard state != shown else { next = nil; return }
        if next?.state == state { return }
        let calm = state.calm && shown.calm
        next = (state, calm ? max(time + lasting, since + Self.least) : time)
        _ = change(at: time)
    }

    /// True when the state shown has changed.
    public mutating func change(at time: TimeInterval) -> Bool {
        guard let due = next, due.at <= time else { return false }
        (shown, since, next) = (due.state, time, nil)
        return true
    }

    /// When to call `change` again.
    public var due: TimeInterval? { next?.at }
}
