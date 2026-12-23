import CoreGraphics
import Foundation

/// What moves on its own (a video, an ad, a clock, a caret), told from what one of our actions set off.
///
/// While Hover waits for the screen to be still, areas that move on their own are ignored. Taking everything that
/// changed in the last 0.7 s was too much: the previous dialog, a hover effect or our own pointer had just been there,
/// so a dialog fading out was ignored, the screenshot showed it half gone, and the next click fell through it.
enum MovingAreas {
    typealias Change = (t: TimeInterval, rect: CGRect)

    /// How far back changes are looked at, in seconds.
    static let memory = 2.0
    /// A dialog's animation is over well before this; a video is not.
    static let sustained = 0.4

    /// The areas that kept changing up to `now`: at least four times over 0.4 s, and not stopped since.
    static func find(in changes: [Change], at now: TimeInterval) -> [CGRect] {
        let recent = changes.filter { now - $0.t <= memory && !$0.rect.isEmpty }
        var found: [CGRect] = []
        for change in recent.reversed() where now - change.t < 1 && !found.contains(change.rect) {
            var first = change.t, last = change.t, samples = 0, seen = -Double.infinity
            for other in recent where overlap(change.rect, other.rect) >= 0.5 {
                if other.t != seen { samples += 1; seen = other.t }
                first = min(first, other.t); last = max(last, other.t)
            }
            guard samples >= 4, last - first >= sustained else { continue }
            // Still going: the last change is no older than its own rhythm allows.
            if now - last <= max(0.25, 1.5 * (last - first) / Double(samples - 1)) { found.append(change.rect) }
        }
        return found
    }

    /// Whether a change belongs to one of these areas.
    static func holds(_ areas: [CGRect], _ change: CGRect) -> Bool {
        areas.contains { area in
            area.insetBy(dx: -4, dy: -4).contains(change)
                || (size(area.intersection(change)) >= 0.6 * size(change) && size(change) < 1.5 * size(area))
        }
    }

    /// How much of the larger rectangle the other one covers, 0 to 1: a caret inside a dialog that just closed is
    /// not the same area as the dialog.
    private static func overlap(_ a: CGRect, _ b: CGRect) -> Double {
        let large = max(size(a), size(b))
        return large > 0 ? size(a.intersection(b)) / large : 0
    }

    private static func size(_ r: CGRect) -> Double { r.isNull || r.isInfinite ? 0 : Double(r.width * r.height) }
}
