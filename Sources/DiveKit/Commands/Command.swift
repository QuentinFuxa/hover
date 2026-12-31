import Foundation

/// One line of the Hover command language (a small line-oriented DSL)
/// (move/click/hold/release/scroll/text/press/sleep/confirm + ink), with a few
/// conveniences (click X,Y, url, open). Coordinates are X,Y on a 0–1000 grid over the
/// screenshot the model saw; relative moves (+dx,-dy) use the same units.
public enum Command: Equatable, Sendable {
    public enum Button: String, Sendable { case left, right, middle }
    public enum Direction: String, Sendable { case up, down, left, right }
    public enum Speed: Equatable, Sendable {
        case fast, balanced, deliberate
        case pointsPerSecond(Double)
    }

    case open(String)
    case url(String)
    case move(x: Double, y: Double, speed: Speed?)
    case moveBy(dx: Double, dy: Double, speed: Speed?)
    /// x/y nil = click where the pointer is. `holding`: modifiers down during the click (["shift"]).
    case click(x: Double?, y: Double?, button: Button, count: Int, holding: [String] = [])
    case drag(x1: Double, y1: Double, x2: Double, y2: Double)
    case scroll(x: Double, y: Double, direction: Direction, notches: Int)
    /// `scrollDY[,DX]`: grid units at the pointer, positive = down/right.
    case scrollBy(dy: Double, dx: Double)
    case type(String)
    /// Type in place of the focused field's whole text (any field, text area or text being edited).
    case typeReplacing(String)
    /// Type at the end of the focused field's text.
    case typeAppending(String)
    case press(keys: [String], count: Int)
    /// Holds a key/modifier, or a mouse button (`left`/`right`/`middle`).
    case hold(String)
    /// Releases every held key, modifier and mouse button.
    case release
    case wait(ms: Int)
    /// The Mac's own sound volume, set without the screen.
    case volume(VolumeChange)
    /// Moves the pointer to the center of another display; screenshots follow it.
    case display(UInt32)
    /// Shows a review at X,Y; continues after MS unless the user cancels.
    case confirm(ms: Int, x: Double, y: Double, text: String)
    case ink(Ink)
    case inkClear(id: String?)
    case say(String)
    case done(String)
    /// A line that is not a command (prose, comments). Reported back, never executed.
    case ignored(String)

    /// Canonical names only. Associated values can contain user input.
    var logVerb: String? {
        switch self {
        case .open: "open"
        case .url: "url"
        case .move, .moveBy: "move"
        case .click(_, _, .right, _, _): "rightclick"
        case .click(_, _, .middle, _, _): "middleclick"
        case .click(_, _, .left, 2, _): "doubleclick"
        case .click: "click"
        case .drag: "drag"
        case .scroll, .scrollBy: "scroll"
        case .type: "type"
        case .typeReplacing: "replacetext"
        case .typeAppending: "appendtext"
        case .press: "press"
        case .hold: "hold"
        case .release: "release"
        case .wait: "wait"
        case .volume: "volume"
        case .display: "display"
        case .confirm: "confirm"
        case .ink: "ink"
        case .inkClear: "clear"
        case .say: "say"
        case .done: "done"
        case .ignored: nil
        }
    }

    public var touchesDesktop: Bool {
        switch self {
        case .say, .done, .ignored, .wait, .volume, .ink, .inkClear, .confirm: return false
        default: return true
        }
    }

    /// Not run while the user speaks or acts. The volume is not on the desktop, but they may be changing their mind about it.
    var waitsForUser: Bool {
        if case .volume = self { return true }
        return touchesDesktop
    }
}

/// Drawings shown only to the user ("ink"); never part of the model's screenshots.
public struct Ink: Equatable, Sendable {
    public enum Shape: Equatable, Sendable {
        case rect(x1: Double, y1: Double, x2: Double, y2: Double)
        case circle(cx: Double, cy: Double, r: Double)
        case line(x1: Double, y1: Double, x2: Double, y2: Double)
        case arrow(x1: Double, y1: Double, x2: Double, y2: Double)
        case label(x: Double, y: Double, text: String)
    }
    public var shape: Shape
    public var color: String
    public var id: String?
    /// The words beside a shape.
    public var note: String?
    public init(shape: Shape, color: String = "red", id: String? = nil, note: String? = nil) {
        self.shape = shape; self.color = color; self.id = id; self.note = note
    }
}

public struct CommandError: Error, Equatable, Sendable, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

public enum CommandParser {
    private static let pointerVerbs: Set<String> = [
        "click", "doubleclick", "rightclick", "middleclick", "tap", "move", "hover", "drag",
        "scroll", "rect", "circle", "line", "arrow", "label", "confirm",
    ]
    private static let coordinatePattern = #"(?:\(\s*)?([+-]?\d+(?:\.\d+)?)\s*,\s*([+-]?\d+(?:\.\d+)?)(?:\s*\))?"#
    static let colors: Set<String> = ["red", "orange", "yellow", "green", "blue", "purple", "pink", "white", "black", "gray"]

    /// nil for lines that carry nothing (blank lines, code fences).
    public static func parse(_ raw: String) -> Result<Command, CommandError>? {
        var line = raw.trimmingCharacters(in: .whitespaces)
        if line.isEmpty || line.hasPrefix("```") { return nil }
        for prefix in ["- ", "* ", "> "] where line.hasPrefix(prefix) { line = String(line.dropFirst(2)) }
        if let r = line.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) { line.removeSubrange(r) }
        if line.hasPrefix("#") || line.hasPrefix("//") { return .success(.ignored(line)) }
        // Compact forms: moveX,Y · scrollDY · sleepMS
        if let r = line.range(of: #"^(move|scroll|sleep|wait)(?=[-+\d])"#, options: [.regularExpression, .caseInsensitive]) {
            line.insert(" ", at: r.upperBound)
        }

        if let verb = line.split(separator: " ").first, pointerVerbs.contains(verb.lowercased()) {
            // "click (500, 300)" → "click 500,300". Only on the part before any ":" label text.
            let rest = line.dropFirst(verb.count)
            let cut = rest.firstIndex(of: ":") ?? rest.endIndex
            var head = rest[..<cut].replacingOccurrences(of: coordinatePattern, with: "$1,$2", options: .regularExpression)
            // Models sometimes drop the comma: "click 500 500", "click left 500 500" → 500,500.
            head = head.replacingOccurrences(
                of: #"(?<![\d.,+-])([+-]?\d+(?:\.\d+)?) +([+-]?\d+(?:\.\d+)?)(?![\d.,])"#,
                with: "$1,$2", options: .regularExpression)
            line = String(verb) + head + rest[cut...]
        }

        let name: String, rest: String
        if let cut = line.firstIndex(where: { $0 == " " || $0 == ":" }) {
            name = String(line[..<cut]).lowercased()
            rest = String(line[line.index(after: cut)...]).trimmingCharacters(in: .whitespaces)
        } else {
            name = line.lowercased(); rest = ""
        }

        func fail(_ m: String) -> Result<Command, CommandError> { .failure(CommandError(m)) }
        let words = rest.split(separator: " ").map(String.init)

        switch name {
        case "open":
            return rest.isEmpty ? fail("Use open APP with the application name.") : .success(.open(rest))
        case "url", "goto", "navigate":
            return rest.isEmpty ? fail("Use url ADDRESS.") : .success(.url(rest))

        case "move", "hover":
            guard let first = words.first, words.count <= 2 else { return fail("Use move X,Y [SPEED].") }
            var speed: Command.Speed?
            if words.count == 2 {
                guard let s = parseSpeed(words[1]) else {
                    return fail("Use move X,Y [SPEED]. SPEED is fast, balanced, deliberate or a number of points per second.")
                }
                speed = s
            }
            if first.hasPrefix("+") || first.hasPrefix("-") || first.contains(",+") || first.contains(",-") {
                guard let d = pair(first), abs(d.0) <= 1000, abs(d.1) <= 1000 else { return fail("Use move +DX,-DY for relative moves.") }
                return .success(.moveBy(dx: d.0, dy: d.1, speed: speed))
            }
            guard let p = point(first) else { return fail("Use move X,Y with X and Y from 0 to 1000.") }
            return .success(.move(x: p.0, y: p.1, speed: speed))

        case "click", "doubleclick", "rightclick", "middleclick", "tap":
            var button: Command.Button = name == "rightclick" ? .right : name == "middleclick" ? .middle : .left
            var count = name == "doubleclick" ? 2 : 1
            var target: (Double, Double)?
            var holding: [String] = []
            for word in words {
                if target == nil, let p = point(word) { target = p; continue }
                let keys = word.lowercased().split(separator: "+").map(String.init)
                if !keys.isEmpty, keys.allSatisfy({ KeyMap.modifier($0) != nil }) { holding += keys; continue }
                switch word.lowercased() {
                case "right": button = .right
                case "middle": button = .middle
                case "left": button = .left
                case "double": count = 2
                default:
                    guard let n = Int(word.lowercased().replacingOccurrences(of: "x", with: "")), (1...3).contains(n) else {
                        return fail(
                            words.first.map { pair($0) != nil } == true
                                ? "Use \(name) X,Y with X and Y from 0 to 1000."
                                : "Choose left, right, or middle for a mouse button.")
                    }
                    count = n
                }
            }
            return .success(.click(x: target?.0, y: target?.1, button: button, count: count, holding: holding))

        case "drag":
            guard words.count == 2, let a = point(words[0]), let b = point(words[1]) else { return fail("Use drag X1,Y1 X2,Y2.") }
            return .success(.drag(x1: a.0, y1: a.1, x2: b.0, y2: b.1))

        case "scroll":
            if words.count >= 2, let p = point(words[0]), let dir = Command.Direction(rawValue: words[1].lowercased()) {
                let n = words.count > 2 ? Int(words[2]) : 5
                guard let n, (1...30).contains(n) else { return fail("Scroll notches must be 1-30.") }
                return .success(.scroll(x: p.0, y: p.1, direction: dir, notches: n))
            }
            if words.count == 1 {
                let parts = words[0].split(separator: ",").map(String.init)
                if let dy = Double(parts[0]), parts.count <= 2, abs(dy) <= 1000 {
                    let dx = parts.count == 2 ? Double(parts[1]) : 0
                    if let dx, abs(dx) <= 1000 { return .success(.scrollBy(dy: dy, dx: dx)) }
                }
            }
            return fail("Use scroll X,Y up|down|left|right [N], or scroll DY[,DX].")

        case "type", "text":
            guard !rest.isEmpty else { return fail("Use type TEXT.") }
            return .success(.type(unescape(rest)))
        case "replacetext":
            return .success(.typeReplacing(unescape(rest)))
        case "appendtext":
            guard !rest.isEmpty else { return fail("Use appendtext TEXT.") }
            return .success(.typeAppending(unescape(rest)))

        case "press", "key", "hotkey":
            guard let combo = words.first, words.count <= 2 else { return fail("Use press KEYS [N], e.g. press cmd+l.") }
            let keys = combo.lowercased().split(separator: "+").map(String.init)
            guard !keys.isEmpty else { return fail("Use press KEYS [N].") }
            for key in keys where KeyMap.modifier(key) == nil && KeyMap.code(key) == nil {
                return fail("Unknown key \(key). Use names like return, tab, escape, up, left, a, 1, cmd+l.")
            }
            guard keys.contains(where: { KeyMap.modifier($0) == nil }) else {
                return fail("press needs a non-modifier key, e.g. cmd+l. To hold a modifier use hold.")
            }
            let n = words.count == 2 ? Int(words[1].lowercased().replacingOccurrences(of: "x", with: "")) : 1
            guard let n, (1...30).contains(n) else { return fail("Press count must be 1-30.") }
            return .success(.press(keys: keys, count: n))

        case "hold":
            guard words.count == 1 else { return fail("Use hold KEY or hold left|right|middle.") }
            let what = words[0].lowercased()
            guard Command.Button(rawValue: what) != nil || KeyMap.modifier(what) != nil || KeyMap.code(what) != nil else {
                return fail("Unknown key \(what). Hold a key, a modifier, or left, right or middle.")
            }
            return .success(.hold(what))
        case "release":
            return words.isEmpty ? .success(.release) : fail("Start each command on its own line. release takes no arguments and clears all holds.")

        case "wait", "sleep":
            guard let ms = Int(rest.replacingOccurrences(of: "ms", with: "").trimmingCharacters(in: .whitespaces)),
                (0...5000).contains(ms)
            else { return fail("Use wait MS (0-5000).") }
            return .success(.wait(ms: ms))

        case "volume":
            guard let change = VolumeChange(rest) else { return fail("Use volume with \(VolumeChange.usage).") }
            return .success(.volume(change))

        case "display", "screen":
            guard words.count == 1, let id = UInt32(words[0]) else { return fail("Use display ID with an ID from the display list.") }
            return .success(.display(id))

        case "confirm":
            guard words.count >= 2, let ms = Int(words[0]), (1000...30000).contains(ms), let p = point(words[1]) else {
                return fail("Use confirm MS X,Y TEXT with MS from 1000 to 30000.")
            }
            let text = words.dropFirst(2).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ": "))
            return .success(.confirm(ms: ms, x: p.0, y: p.1, text: text.isEmpty ? "Continue?" : text))

        case "rect", "line", "arrow", "circle", "label":
            return parseInk(name, rest: rest, words: words)
        case "clear":
            return .success(.inkClear(id: words.first))

        case "say":
            return .success(.say(rest))
        case "done", "finish":
            return .success(.done(rest))
        default:
            // Models sometimes add a line of prose. Report it, but do not fail the batch.
            return .success(.ignored(line))
        }
    }

    private static func parseInk(_ name: String, rest: String, words: [String]) -> Result<Command, CommandError> {
        func fail(_ m: String) -> Result<Command, CommandError> { .failure(CommandError(m)) }
        // label X,Y [COLOR] : TEXT, and the words beside another shape
        var head = words, labelText = ""
        if let colon = rest.firstIndex(of: ":") {
            labelText = rest[rest.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            head = rest[..<colon].split(separator: " ").map(String.init)
        } else if name == "label" {
            return fail("Use label X,Y [COLOR] : TEXT.")
        }
        var color = "red", id: String?, args: [String] = []
        var i = 0
        while i < head.count {
            let w = head[i].lowercased()
            if colors.contains(w) { color = w } else if w == "id", i + 1 < head.count { id = head[i + 1]; i += 1 } else { args.append(head[i]) }
            i += 1
        }
        let shape: Ink.Shape
        switch name {
        case "rect", "line", "arrow":
            guard args.count == 2, let a = point(args[0]), let b = point(args[1]) else { return fail("Use \(name) X1,Y1 X2,Y2 [COLOR] [id NAME].") }
            shape =
                name == "rect"
                ? .rect(x1: a.0, y1: a.1, x2: b.0, y2: b.1)
                : name == "line" ? .line(x1: a.0, y1: a.1, x2: b.0, y2: b.1) : .arrow(x1: a.0, y1: a.1, x2: b.0, y2: b.1)
        case "circle":
            let nums = args.joined(separator: ",").split(separator: ",").compactMap { Double($0) }
            guard nums.count == 3, (0...1000).contains(nums[0]), (0...1000).contains(nums[1]), (1...500).contains(nums[2]) else {
                return fail("Use circle CX,CY,R [COLOR] [id NAME].")
            }
            shape = .circle(cx: nums[0], cy: nums[1], r: nums[2])
        default:
            guard args.count == 1, let p = point(args[0]), !labelText.isEmpty else { return fail("Use label X,Y [COLOR] : TEXT.") }
            shape = .label(x: p.0, y: p.1, text: labelText)
        }
        return .success(.ink(Ink(shape: shape, color: color, id: id, note: name == "label" || labelText.isEmpty ? nil : labelText)))
    }

    static func parseSpeed(_ s: String) -> Command.Speed? {
        switch s.lowercased() {
        case "fast": return .fast
        case "balanced": return .balanced
        case "deliberate", "slow": return .deliberate
        default:
            guard let v = Double(s), v >= 1 else { return nil }
            return .pointsPerSecond(v)
        }
    }

    static func pair(_ s: String) -> (Double, Double)? {
        let xy = s.split(separator: ",", omittingEmptySubsequences: false)
        guard xy.count == 2, let x = Double(xy[0]), let y = Double(xy[1]) else { return nil }
        return (x, y)
    }

    public static func point(_ s: String) -> (Double, Double)? {
        guard let p = pair(s), (0...1000).contains(p.0), (0...1000).contains(p.1) else { return nil }
        return p
    }

    public static func unescape(_ s: String) -> String {
        var out = "", rest = s.unicodeScalars[...]
        while let c = rest.popFirst() {
            guard c == "\\", let next = rest.popFirst() else { out.unicodeScalars.append(c); continue }
            switch next {
            case "n": out += "\n"
            case "t": out += "\t"
            case "s": out += " "
            case "u":
                // \u{202F}, a character by its number.
                if rest.first == "{", let end = rest.firstIndex(of: "}"), let n = UInt32(String(rest[..<end].dropFirst()), radix: 16),
                    let named = UnicodeScalar(n)
                {
                    out.unicodeScalars.append(named)
                    rest = rest[rest.index(after: end)...]
                } else {
                    out += "u"
                }
            default: out.unicodeScalars.append(next)
            }
        }
        return out
    }
}

/// Splits streamed text into complete lines.
public struct LineBuffer: Sendable {
    private var buffer = ""
    public init() {}
    public mutating func feed(_ chunk: String) -> [String] {
        buffer += chunk
        var lines: [String] = []
        while let r = buffer.firstIndex(of: "\n") {
            lines.append(String(buffer[..<r]).trimmingCharacters(in: CharacterSet(charactersIn: "\r")))
            buffer.removeSubrange(...r)
        }
        return lines
    }
    public mutating func finish() -> String? {
        defer { buffer = "" }
        return buffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : buffer
    }
}
