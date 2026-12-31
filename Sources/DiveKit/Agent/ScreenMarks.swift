import AppKit

/// Something drawn over the user's screen, for their eyes only: their apps get nothing, and Hover's screenshots leave it out.
public struct ScreenMark: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case box, circle, arrow, line, text }
    public var kind: Kind
    /// Quartz points. A box and a circle go around what is between the two; an arrow and a line go from one to the other; a text starts at `from`.
    public var from: CGPoint, to: CGPoint
    /// The words beside it, or the text itself.
    public var text = ""
    /// Hover's own when nil.
    public var color: String?
    /// What Holo calls it, to change it or erase it.
    public var name: String?
    public var large = false
    /// A check in front of the words.
    public var done = false
    /// A text about no place on the page (a list, a score): it does not go away when the page moves.
    public var stays = false
    public enum Side: CaseIterable, Sendable { case right, below, above, left }
    /// Where its words hide the least of the page, best first.
    public var sides = Side.allCases

    public init(_ kind: Kind, from: CGPoint, to: CGPoint, text: String = "", color: String? = nil, name: String? = nil) {
        self.kind = kind; self.from = from; self.to = to
        self.text = text; self.color = color; self.name = name
    }

    /// The box around its two ends.
    public var box: CGRect { CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(from.x - to.x), height: abs(from.y - to.y)) }

    /// The line drawn: clear of what is inside. An oval needs more room, or it crosses the corners.
    public var outline: CGRect {
        switch kind {
        case .box: box.insetBy(dx: -4, dy: -4)
        case .circle: box.insetBy(dx: -(8 + box.width * 0.08), dy: -(6 + box.height * 0.18))
        case .arrow, .line, .text: box
        }
    }

    /// The points between the two boxes, across and down.
    func away(from other: ScreenMark) -> CGFloat {
        let a = box, b = other.box
        return max(b.minX - a.maxX, a.minX - b.maxX, 0) + max(b.minY - a.maxY, a.minY - b.maxY, 0)
    }

    /// Its name, or its words: Holo calls it by either.
    @MainActor func isCalled(_ name: String?) -> Bool { name != nil && (self.name == name || ScreenMarks.name(text) == name) }

    /// "✓ Add a summary": checked off, and the words without it.
    static func ticked(_ text: String) -> (done: Bool, words: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = text.unicodeScalars.first, "✓✔✅☑".unicodeScalars.contains(first) else { return (false, text) }
        // The sign that asks for a colour picture comes after some of them.
        return (true, String(text.unicodeScalars.dropFirst().drop { $0 == "\u{FE0F}" || $0 == " " }))
    }

    /// Whether a click there is on what it shows.
    func holds(_ p: CGPoint) -> Bool { !stays && place.insetBy(dx: kind == .arrow ? -40 : -12, dy: kind == .arrow ? -40 : -12).contains(p) }

    /// What it is about: the end of an arrow, not all it flies over.
    var place: CGRect {
        switch kind {
        case .arrow: CGRect(origin: to, size: .zero)
        case .text: CGRect(origin: from, size: CGSize(width: 160, height: 24))
        case .box, .circle, .line: box
        }
    }
}

/// What is drawn on the screen now. A mark stays as long as what is under it looks the same: once a page has scrolled, it would point
/// at something else.
@MainActor public final class ScreenMarks {
    private struct Drawn {
        var mark: ScreenMark
        /// The screenshot it was placed on.
        let seen: Frame
    }
    private var drawn: [Drawn] = [] {
        didSet {
            guard drawn.map(\.mark) != oldValue.map(\.mark) else { return }
            onChange?(marks)
            follow()
        }
    }
    public var marks: [ScreenMark] { drawn.map(\.mark) }
    /// Shows them.
    var onChange: (([ScreenMark]) -> Void)?
    /// A picture of a display now. Without it, only the screenshots of a task are looked at.
    var see: ((CGDirectDisplayID) async -> Frame?)?
    /// A task is under way: Esc is for it, and the marks may still be of use to it.
    var busy: () -> Bool = { false }
    /// How long they are left once nothing changes them.
    var life: TimeInterval = 300

    /// Marks in one call.
    static let most = 12
    /// Those that went by themselves since Holo was last told.
    private var gone: [ScreenMark] = []

    var hasPassing: Bool { drawn.contains { !$0.mark.stays } }

    // MARK: what Holo asks for

    nonisolated static let tool = "mark_screen"

    /// New marks take the place of the passing ones before. Those that stay go when they are named.
    func draw(_ args: [String: Any], on frame: Frame) throws -> String {
        let known = marks
        // A text with nothing in it says nothing: the other marks are drawn all the same.
        var asked = (Self.list(args["marks"]) ?? []).filter { item in
            item["kind"] as? String != "text" || item["text"] as? String != "" || known.contains { $0.isCalled(Self.name(item["name"])) }
        }
        let erased = Self.names(args["erase"])
        var checked = Self.names(args["check"]), beside: [ScreenMark] = []
        // A check alone beside a text is not one more mark: it checks that text off.
        asked.removeAll { item in
            guard let words = item["text"] as? String, ScreenMark.ticked(words) == (true, ""), let tick = try? ScreenMark(item, over: nil, frame: frame),
                let text = known.filter({ $0.kind == .text }).min(by: { $0.away(from: tick) < $1.away(from: tick) }), text.away(from: tick) < 60
            else { return false }
            beside.append(text)
            return true
        }
        guard !asked.isEmpty || !erased.isEmpty || !checked.isEmpty || !beside.isEmpty else {
            throw InputError("mark_screen needs marks, check or erase.")
        }
        let read = try asked.prefix(Self.most).map { item in
            // Written again, a text is the one that was there.
            let name = Self.name(item["name"]), words = (item["text"] as? String).map { Self.name(ScreenMark.ticked($0).words) } ?? nil
            return try ScreenMark(item, over: known.first { $0.isCalled(name) } ?? known.first { $0.kind == .text && $0.isCalled(words) }, frame: frame)
        }
        let new = Self.joined(read).map { mark in
            var mark = mark
            mark.sides = MarkPlace.sides(of: mark, on: frame)
            return mark
        }
        var next = drawn.filter { old in
            !erased.contains("all") && !erased.contains { old.mark.isCalled($0) } && (old.mark.stays || new.isEmpty)
        }
        for mark in new {
            // One that was there keeps its place in the list.
            if let at = next.firstIndex(where: { $0.mark.isCalled(mark.name) || $0.mark.kind == .text && $0.mark.isCalled(Self.name(mark.text)) }) {
                next[at] = Drawn(mark: mark, seen: frame)
            } else {
                next.append(Drawn(mark: mark, seen: frame))
            }
        }
        for i in next.indices {
            guard beside.contains(where: { next[i].mark.isCalled(Self.name($0.text)) }) || checked.contains(where: { next[i].mark.isCalled($0) }) else {
                continue
            }
            next[i].mark.done = true
        }
        checked = checked.filter { name in !next.contains { $0.mark.isCalled(name) } }
        let missing = checked.union(erased.filter { name in name != "all" && !known.contains { $0.isCalled(name) } })
        gone = []
        drawn = next
        let left = asked.count - read.count
        return (read.isEmpty ? "Done." : "The user sees \(read.count == 1 ? "your mark" : "your \(read.count) marks") now.")
            + (left > 0 ? " Only \(Self.most) fit in one call: \(left) are not drawn." : "")
            + (missing.isEmpty ? "" : " No mark is called \(missing.sorted().joined(separator: ", ")).")
    }

    /// Holo often draws a ring without words and a text beside it: they are one mark, whose words go where they hide nothing.
    static func joined(_ marks: [ScreenMark]) -> [ScreenMark] {
        var out = marks.filter { $0.kind != .text }
        for text in marks where text.kind == .text {
            let near = out.indices.filter { [.box, .circle].contains(out[$0].kind) && out[$0].text.isEmpty }.min {
                out[$0].away(from: text) < out[$1].away(from: text)
            }
            if let near, !text.stays, !text.large, out[near].away(from: text) < 60 { out[near].text = text.text } else { out.append(text) }
        }
        return out
    }

    /// One more, in place of the one with the same name.
    func add(_ mark: ScreenMark, on frame: Frame) {
        var mark = mark
        mark.sides = MarkPlace.sides(of: mark, on: frame)
        drawn = drawn.filter { mark.name == nil || $0.mark.name != mark.name } + [Drawn(mark: mark, seen: frame)]
    }

    func erase(_ name: String?) {
        gone = []
        drawn = name == nil ? [] : drawn.filter { $0.mark.name != name }
    }

    /// Holo does not see them: this goes with each screenshot.
    func note(_ frame: Frame) -> String? {
        defer { gone = [] }
        // A ring close to an edge goes past it.
        func at(_ p: CGPoint) -> String {
            let b = frame.bounds, inside = CGPoint(x: min(b.maxX - 1, max(b.minX, p.x)), y: min(b.maxY - 1, max(b.minY, p.y)))
            return frame.grid(inside).map { "\($0.x),\($0.y)" } ?? ""
        }
        func words(_ mark: ScreenMark) -> String { mark.text.isEmpty ? "" : " “\(mark.text.prefix(80))”" }
        let shown = drawn.map(\.mark).map { mark in
            let place =
                !frame.bounds.intersects(mark.box.insetBy(dx: -1, dy: -1))
                ? " on another display" : mark.kind == .text ? " at \(at(mark.from))" : " \(at(mark.from)) to \(at(mark.to))"
            // Said both ways: Holo told the user that it had checked one off, and had not.
            let state = mark.done ? "checked off" : mark.stays && mark.name != nil ? "not checked off" : nil
            let more = [mark.name.map { "name \($0)" }, state, mark.stays ? "stays" : nil].compactMap { $0 }
            return mark.kind.rawValue + words(mark) + place + (more.isEmpty ? "" : " (\(more.joined(separator: ", ")))")
        }
        var out: [String] = []
        if !shown.isEmpty { out.append("Your marks on the user's screen, not in this screenshot: \(shown.joined(separator: "; ")).") }
        if !gone.isEmpty {
            out.append("Erased, as what was under them changed: \(gone.map { $0.kind.rawValue + words($0) }.joined(separator: "; ")).")
        }
        return out.isEmpty ? nil : out.joined(separator: " ")
    }

    // MARK: when they go

    /// Around a mark, the least that is compared, in points: the pointer over a small button is not a change.
    private static let around: CGFloat = 60
    /// Mean difference of two grey pictures, 0–255, from which a place is no longer the same.
    private static let moved = 4.0

    /// Erases those whose place no longer looks as it did.
    func look(_ now: Frame) {
        guard hasPassing else { return }
        var pictures: [Data: CGImage] = [:]
        func picture(_ frame: Frame) -> CGImage? {
            if let known = pictures[frame.jpeg] { return known }
            let image = FrameDiff.image(frame.jpeg)
            pictures[frame.jpeg] = image
            return image
        }
        func changed(_ one: Drawn) -> Bool {
            guard !one.mark.stays, one.seen.displayID == now.displayID, one.seen.jpeg != now.jpeg else { return false }
            guard one.seen.bounds == now.bounds else { return true }
            let area = one.mark.place.insetBy(dx: -Self.around, dy: -Self.around).intersection(now.bounds)
            guard !area.isNull, area.width > 1, area.height > 1, let before = picture(one.seen), let after = picture(now) else { return false }
            let grid = CGRect(
                x: (area.minX - now.bounds.minX) / now.bounds.width * 1000, y: (area.minY - now.bounds.minY) / now.bounds.height * 1000,
                width: area.width / now.bounds.width * 1000, height: area.height / now.bounds.height * 1000)
            guard let a = FrameDiff.thumbnail(before, region: grid), let b = FrameDiff.thumbnail(after, region: grid) else { return false }
            return Double(zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(a.count) > Self.moved
        }
        let left = drawn.filter { !changed($0) }
        guard left.count < drawn.count else { return }
        gone += drawn.filter(changed).map(\.mark)
        drawn = left
    }

    private var monitor: Any?, switched: NSObjectProtocol?
    private var checking: Task<Void, Never>?, again = false
    private var leaving: Task<Void, Never>?

    /// While something is drawn: what a hand does, the user's or Hover's own, may move what is under it.
    private func follow() {
        leaving?.cancel()
        guard see != nil else { return }
        guard !drawn.isEmpty else {
            if let monitor { NSEvent.removeMonitor(monitor) }
            if let switched { NSWorkspace.shared.notificationCenter.removeObserver(switched) }
            (monitor, switched, leaving) = (nil, nil, nil)
            return
        }
        leaving = Task { [weak self] in
            while let self {
                try? await Task.sleep(nanoseconds: UInt64(self.life * 1e9))
                guard !Task.isCancelled else { return }
                if !self.busy() { return self.erase(nil) }
            }
        }
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown, .scrollWheel, .keyDown]) { [weak self] event in
            let escape = event.type == .keyDown && event.keyCode == 53 && event.cgEvent?.getIntegerValueField(.eventSourceUserData) != InputDriver.tag
            Task { @MainActor in
                guard let self else { return }
                if escape, !self.busy() { self.erase(nil) } else { self.disturbed() }
            }
        }
        switched = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.disturbed() } }
    }

    /// Looks soon, then once more when an animation has had time to end.
    func disturbed() {
        guard see != nil, hasPassing else { return }
        guard checking == nil else { again = true; return }
        checking = Task { [weak self] in
            repeat {
                self?.again = false
                for pause in [0.12, 0.4] {
                    try? await Task.sleep(nanoseconds: UInt64(pause * 1e9))
                    await self?.check()
                }
            } while self?.again == true && self?.hasPassing == true
            self?.checking = nil
        }
    }

    /// Looks at the screen as it is now.
    func check() async {
        for display in Set(drawn.filter { !$0.mark.stays }.map(\.seen.displayID)) {
            if let frame = await see?(display) { look(frame) }
        }
    }

    // MARK: reading the call

    /// Holo sometimes writes a list, or one of its items, as text.
    private static func list(_ value: Any?) -> [[String: Any]]? {
        if let one = value as? [String: Any] { return [one] }
        // With what it was about to write next, too: "[{…}],".
        let items =
            value as? [Any]
            ?? (value as? String).flatMap { text in
                let text = text.trimmingCharacters(in: CharacterSet(charactersIn: ", \n\t"))
                return try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [Any]
            }
        return items?.compactMap(MadeTool.object)
    }

    private static func names(_ value: Any?) -> Set<String> {
        let items = value as? [Any] ?? (value as? String).map { text in (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [Any]) ?? [text] } ?? []
        return Set(items.compactMap(name))
    }

    fileprivate static func name(_ value: Any?) -> String? {
        let text = (value as? String ?? (value as? NSNumber)?.stringValue)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return text.flatMap { $0.isEmpty ? nil : String($0.prefix(40)) }
    }
}

extension ScreenMark {
    /// What Holo sent, on the 0–1000 grid of `frame`. `known` has the same name: what is left out stays as it was.
    @MainActor init(_ args: [String: Any], over known: ScreenMark?, frame: Frame) throws {
        func number(_ key: String) -> Double? {
            let value = (args[key] as? NSNumber)?.doubleValue ?? (args[key] as? String).flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            return value.flatMap { $0.isFinite ? min(1000, max(0, $0)) : nil }
        }
        func point(_ x: String, _ y: String) -> CGPoint? { number(x).flatMap { a in number(y).map { frame.point(a, $0) } } }
        func flag(_ key: String) -> Bool? { args[key] as? Bool ?? (args[key] as? String).map { $0.lowercased() == "true" } }
        let given = (args["text"] as? String ?? (args["text"] as? NSNumber)?.stringValue)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let tick = given.map(Self.ticked), words = tick.map { $0.words.isEmpty ? given ?? "" : $0.words }
        let first = point("x1", "y1"), second = point("x2", "y2")
        let said = (args["kind"] as? String)?.lowercased()
        guard let kind = said.map(Kind.init) ?? known?.kind ?? (second == nil ? .text : .box) else {
            throw InputError("kind is \(Kind.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        guard var a = first ?? known?.from else { throw InputError("A mark needs x1 and y1.") }
        var b = second ?? (first == nil ? known?.to : nil) ?? a
        let small: CGFloat = 20
        switch kind {
        case .text:
            guard !(words ?? known?.text ?? "").isEmpty else { throw InputError("A text needs its text.") }
        case .box, .circle:
            // Around a point, or a line of text: never too thin to be seen.
            let (w, h) = (max(0, small - abs(a.x - b.x)) / 2, max(0, small - abs(a.y - b.y)) / 2)
            (a, b) = (CGPoint(x: min(a.x, b.x) - w, y: min(a.y, b.y) - h), CGPoint(x: max(a.x, b.x) + w, y: max(a.y, b.y) + h))
        case .arrow, .line:
            // One end: the arrow points at it, from the side where there is room.
            guard hypot(a.x - b.x, a.y - b.y) < small else { break }
            let left = a.x > frame.bounds.midX ? -1.0 : 1.0, up = a.y > frame.bounds.midY ? -1.0 : 1.0
            (a, b) = (CGPoint(x: a.x + left * 80, y: a.y + up * 60), a)
        }
        self.init(kind, from: a, to: b, text: String((words ?? known?.text ?? "").prefix(300)))
        let ink = (args["color"] as? String)?.lowercased()
        color = ink.flatMap { CommandParser.colors.contains($0) ? $0 : nil } ?? known?.color
        name = ScreenMarks.name(args["name"]) ?? known?.name
        large = flag("large") ?? known?.large ?? false
        done = tick.map { $0.done && !$0.words.isEmpty } == true || (flag("done") ?? known?.done ?? false)
        // Anything else points at something.
        stays = kind == .text && (flag("stays") ?? known?.stays ?? false)
    }
}

/// Where the words of a mark go: close to it, whole, and over neither what it shows nor other words.
public enum MarkPlace {
    private static let gap: CGFloat = 8

    /// Beside a box or a circle.
    private static func beside(_ box: CGRect, _ side: ScreenMark.Side, _ size: CGSize) -> CGRect {
        let at =
            switch side {
            case .right: CGPoint(x: box.maxX + gap, y: box.midY - size.height / 2)
            case .below: CGPoint(x: box.minX, y: box.maxY + gap)
            case .above: CGPoint(x: box.minX, y: box.minY - gap - size.height)
            case .left: CGPoint(x: box.minX - gap - size.width, y: box.midY - size.height / 2)
            }
        return CGRect(origin: at, size: size)
    }

    /// The sides of a mark, from the emptiest on the page to the busiest: words under an item of a menu would hide the next one.
    static func sides(of mark: ScreenMark, on frame: Frame) -> [ScreenMark.Side] {
        let all = ScreenMark.Side.allCases, bounds = frame.bounds
        guard ![.text, .arrow].contains(mark.kind), !mark.text.isEmpty, bounds.width > 0, let picture = FrameDiff.image(frame.jpeg) else { return all }
        // About what the words take.
        let long = CGFloat(mark.text.count) * (mark.large ? 16 : 7.5), most: CGFloat = mark.large ? 600 : 310
        let size = CGSize(width: min(long, most) + 30, height: ceil(long / most) * (mark.large ? 38 : 18) + 16)
        func busy(_ side: ScreenMark.Side) -> Double {
            let r = beside(mark.outline, side, size)
            guard bounds.contains(r) else { return 2 }
            let grid = CGRect(
                x: (r.minX - bounds.minX) / bounds.width * 1000, y: (r.minY - bounds.minY) / bounds.height * 1000,
                width: r.width / bounds.width * 1000, height: r.height / bounds.height * 1000)
            guard let cells = FrameDiff.thumbnail(picture, region: grid) else { return 2 }
            let middle = Int(cells.sorted()[cells.count / 2])
            return Double(cells.filter { abs(Int($0) - middle) > 14 }.count) / Double(cells.count)
        }
        // A trace of something is not worth another side.
        return all.enumerated().map { ($0.offset, (busy($0.element) * 20).rounded(), $0.element) }.sorted { ($0.1, $0.0) < ($1.1, $1.0) }.map(\.2)
    }

    /// `screen` and the rest with y downwards.
    public static func words(_ size: CGSize, of mark: ScreenMark, in screen: CGRect, taken: [CGRect]) -> CGRect {
        let box = mark.outline, room = screen.insetBy(dx: gap, dy: gap)
        func at(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(origin: CGPoint(x: x, y: y), size: size) }
        func inside(_ r: CGRect) -> CGRect {
            at(max(room.minX, min(r.minX, room.maxX - size.width)), max(room.minY, min(r.minY, room.maxY - size.height)))
        }
        let tries: [CGRect]
        switch mark.kind {
        case .text: tries = [at(mark.from.x, mark.from.y)]
        case .box, .circle, .line: tries = mark.sides.map { beside(box, $0, size) }
        case .arrow:
            // At its tail, on the side it comes from.
            let tail = mark.from, across = abs(mark.to.x - tail.x) > abs(mark.to.y - tail.y)
            let side = at(mark.to.x > tail.x ? tail.x - gap - size.width : tail.x + gap, tail.y - size.height / 2)
            let end = at(tail.x - size.width / 2, mark.to.y > tail.y ? tail.y - gap - size.height : tail.y + gap)
            tries = across ? [side, end] : [end, side]
        }
        // Along the edge of the screen before another side.
        let free = (tries.filter(room.contains) + tries.map(inside)).filter { r in
            !taken.contains { $0.intersects(r) } && (mark.kind == .text || !r.intersects(mark.kind == .arrow ? CGRect(origin: mark.to, size: .zero) : box))
        }
        if let best = free.first { return best }
        // Down, line by line, until nothing is under it.
        var r = inside(tries[0])
        while let over = taken.first(where: { $0.intersects(r) }), over.maxY + gap + size.height <= room.maxY { r.origin.y = over.maxY + gap }
        return r
    }
}
