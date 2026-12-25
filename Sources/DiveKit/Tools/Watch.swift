import CoreGraphics
import Foundation

/// Waits for something on the screen, for minutes if need be, without asking Holo anything: this Mac compares the pictures of a
/// zone and reads its text (`ScreenText`). Holo looks again once it has happened.
struct Watch: Equatable {
    enum Until: String, CaseIterable { case changes, still, text, gone }
    var zone: CGRect
    var until: Until
    /// What must appear or go away.
    var text: String
    var minutes: Double
    /// How many times in a row this zone was already watched for a change, and changed.
    var again = 0

    /// A zone that keeps changing, a percentage or a list that fills, must not call Holo each time: from the second time on, it is called
    /// once the zone has settled, or after longer and longer.
    func follows(_ last: Watch?) -> Watch {
        guard let last, until == .changes, last.until == .changes, near(last) else { return self }
        var next = self
        next.again = last.again + 1
        return next
    }
    /// About the same zone.
    func near(_ other: Watch) -> Bool {
        let both = zone.intersection(other.zone), all = zone.union(other.zone)
        return !both.isNull && both.width * both.height > all.width * all.height / 2
    }
    /// Without a zone: the text can come anywhere.
    var anywhere: Bool { zone.width >= 1000 && zone.height >= 1000 }

    static let name = "watch"

    init(_ args: [String: Any]) throws {
        func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init) }
        guard let until = (args["until"] as? String).flatMap(Until.init) else {
            throw InputError("watch needs until: \(Until.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        self.until = until
        text = (args["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if until == .text || until == .gone {
            guard !Self.plain(text).isEmpty else { throw InputError("watch needs the text to wait for, as it is or will be on the screen.") }
        }
        let whole = CGRect(x: 0, y: 0, width: 1000, height: 1000), box = MadeTool.object(args["zone"]) ?? args
        if let x1 = number(box["x1"]), let y1 = number(box["y1"]), let x2 = number(box["x2"]), let y2 = number(box["y2"]) {
            zone = CGRect(x: min(x1, x2), y: min(y1, y2), width: abs(x2 - x1), height: abs(y2 - y1)).intersection(whole)
            guard zone.width >= 10, zone.height >= 10 else { throw InputError("The zone is too small.") }
        } else {
            guard until == .text || until == .gone else { throw InputError("watch needs the zone: elsewhere on the screen, a clock changes too.") }
            zone = whole
        }
        minutes = min(60, max(0.05, number(args["minutes"]) ?? 10))
    }

    private static let place: [String: Any] = ["type": "integer", "description": "0 to 1000"]
    static let schema = HoloTools.tool(
        name,
        "Wait for something to happen in a zone of the screen, up to an hour: a download, a build, an upload, an answer, a price. Hover watches it several times a second and calls you when it happens, even if the user works in another app meanwhile, as long as a corner of the window shows. Use it rather than wait as soon as it can last more than a few seconds.",
        [
            "until": [
                "type": "string", "enum": Until.allCases.map(\.rawValue),
                "description":
                    "still: what moves or counts in the zone has stopped, the best for the end of a download, an export or a build. text: a text that you know will come appears; do not guess one. gone: a text that is there now goes away. changes: the zone looks different",
            ],
            "text": ["type": "string", "description": "With text and gone: the exact word or words, short, e.g. Completed"],
            "zone": [
                "type": "object", "description": "The box to watch, as tight as possible",
                "properties": ["x1": place, "y1": place, "x2": place, "y2": place], "required": ["x1", "y1", "x2", "y2"],
            ],
            "minutes": ["type": "number", "description": "How long at most (default 10)"],
        ], ["until", "zone"])

    /// Words as a reader of pictures may give them: its accents, spaces and signs are not sure.
    static func plain(_ s: String) -> String {
        String(
            s.lowercased().folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil).unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }
    /// The text, on one line or going on over the next ones.
    static func holds(_ text: String, _ lines: [String]) -> Bool { plain(lines.joined()).contains(plain(text)) }

    /// How different two pictures of the zone are, from 0 to 1.
    static func difference(_ a: Pixels, _ b: Pixels) -> Double {
        guard a.width == b.width, a.height == b.height, !a.rgb.isEmpty else { return 1 }
        var count = 0
        a.rgb.withUnsafeBufferPointer { a in
            b.rgb.withUnsafeBufferPointer { b in
                for i in a.indices where a[i] != b[i] {
                    func far(_ shift: UInt32) -> Bool { abs(Int(a[i] >> shift & 255) - Int(b[i] >> shift & 255)) > 24 }
                    if far(0) || far(8) || far(16) { count += 1 }
                }
            }
        }
        return Double(count) / Double(a.rgb.count)
    }

    /// For the user.
    static let hidden = "Leave a corner of the window visible, so that I can watch it"

    static func endedOtherwise(_ after: String) -> String {
        "The zone has stopped changing (after \(after)), without what you waited for. Look at the screen: it may say it in other words."
    }

    /// Follows the zone, one picture after the other. True once it has happened.
    struct Eye {
        let watch: Watch
        private var first: Pixels?, last: Pixels?, seenAt: TimeInterval?
        private var changedAt: TimeInterval?, differs: TimeInterval?, met = 0
        init(_ watch: Watch) { self.watch = watch }

        /// The user works in another app: each small change is no reason to take them away from it.
        var aside = false
        /// Other windows cover all of the watched one. Many apps, browsers first, then stop drawing it: its picture stays the same whatever
        /// goes on in it, and says nothing of an end until it is seen to change.
        var covered = false
        private var coveredAt: TimeInterval?, draws = false
        /// Nothing can be seen now, and the user should know.
        private(set) var blind = false

        /// Still for this long: a bar that fills by jerks has not ended.
        static let quiet = 4.0

        /// What went on in the zone has ended without the text: Holo had guessed its words, or it failed. Better look than wait on.
        /// It is sure sooner when a label says something else: from "Rendering 41%" to "Export complete", not to "Rendering 42%".
        var ended: Bool { moves >= 4 && quietFor >= (otherWords ? 1.5 : 8) }
        private var words: Set<String>?, otherWords = false
        private var moves = 0, quietFor = 0.0
        /// Nothing could be seen for a while. What has changed since went on meanwhile: that is no single change.
        private var missed = false

        /// Whether the picture is worth reading again, for a text.
        var changed = true

        mutating func saw(_ pixels: Pixels, at time: TimeInterval) -> Bool {
            defer { last = pixels; seenAt = time }
            // Out of sight for a while: nothing tells that it was still.
            if let seenAt, time - seenAt > 2 { (changedAt, differs, missed) = (time, nil, true) }
            let moved = last.map { Watch.difference($0, pixels) > 0.001 } ?? true
            changed = changed || moved
            if moved || changedAt == nil {
                moves += missed ? 4 : 1
                missed = false
                changedAt = time
            }
            if covered {
                let since = coveredAt ?? time
                coveredAt = since
                // The last picture can come a little after the window is covered.
                if moved, time - since > 5 { draws = true }
                if !draws { changedAt = time }
                blind = !draws && time - since > 5
            } else {
                if blind { missed = true }
                (coveredAt, draws, blind) = (nil, false, false)
            }
            quietFor = time - (changedAt ?? time)
            switch watch.until {
            case .changes:
                guard let first else { self.first = pixels; return false }
                // For half a second: a pointer passing by, or a caret that blinks, is no news.
                guard Watch.difference(first, pixels) > 0.004 else { differs = nil; return false }
                let since = differs ?? time
                differs = since
                let again = max(watch.again, aside ? 1 : 0)
                guard again > 0 else { return time - since >= 0.5 }
                return quietFor >= Self.quiet || time - since >= min(300, 10 * pow(2, Double(min(again, 6) - 1)))
            case .still:
                return quietFor >= Self.quiet
            case .text, .gone: return false
            }
        }

        /// Twice in a row: a text can be misread once, or be hidden for a moment.
        mutating func read(_ lines: [String]) -> Bool {
            let now = Set(lines.joined(separator: " ").lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count > 2 })
            if words == nil, !now.isEmpty { words = now }
            // More than a few words are a page or a log, where new ones always come.
            if let words { otherWords = now.count <= 12 && !now.isEmpty && now.isDisjoint(with: words) }
            met = Watch.holds(watch.text, lines) == (watch.until == .text) ? met + 1 : 0
            changed = met == 1  // the second reading is of the same picture, or the next one
            return met >= (watch.until == .text ? 1 : 2)
        }
    }
}
