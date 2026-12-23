import AppKit

/// A small pixel art, drawn by Holo as a short list of shapes in one call and painted on Piskel part by part,
/// instead of pixel by pixel with the mouse (a model call for each stroke).
///
/// - `make`: several drafts at once (one takes about a second), cleaned up here; Holo looks at them and picks one.
/// - `piskelPastes`: Piskel's own clipboard format, pasted with cmd+v.
public struct PixelArt: Sendable, Equatable {
    public struct Ink: Sendable, Equatable {
        public var key: Character, color: UInt32, part: String
    }

    /// Cells drawn by Holo on each side; the outline adds one all around.
    static let drawn = 14
    public static let side = drawn + 2
    /// A new Piskel is 32 pixels wide: each cell takes 2×2 of them.
    static let canvas = 32

    /// The shapes as Holo wrote them, to change them later.
    var source: String
    /// One per shape, in painting order, the outline first.
    public var inks: [Ink]
    /// `side` rows of `side` keys; "." is transparent.
    public var rows: [[Character]]

    public var summary: String { inks.dropFirst().map(\.part).filter { !$0.isEmpty }.joined(separator: ", ") }

    // MARK: drawing

    static let tool: [String: Any] = [
        "type": "function",
        "function": [
            "name": "pixel_art", "description": "The finished pixel art.",
            "parameters": [
                "type": "object",
                "properties": [
                    "shapes": [
                        "type": "array", "items": ["type": "string"],
                        "description": "One shape per line, in painting order: name #rrggbb rect|oval|triangle x y width height [mirror]",
                    ]
                ], "required": ["shapes"],
            ],
        ],
    ]

    static let system = """
        You are a pixel artist. You build small, clean, charming sprites on a 14x14 grid from filled shapes, painted in order: later ones cover earlier ones.
        One shape per line: name #color kind x y width height, then "mirror" to paint its twin on the other side too.
        x and y are the shape's top left cell, from 0 to 13. kind is rect, oval, or triangle (pointing up). The middle is between columns 6 and 7: \
        a centered shape has x = 7 - width/2, with an even width.
        - One subject, big: it fills the grid from row 0 to row 13, seen from the front. A clear silhouette, recognizable at a glance.
        - 8 to 16 shapes. Flat bright colors: each part contrasts with what is behind it. No background, no shadow, no outline (it is added for you).
        - A character has two dark eyes and two feet on row 13. What it wears or holds is big, visible, in its own color, painted after the body.
        - On a face: sunglasses are two black 3x2 lenses, mirrored, over the eyes, joined by a bridge. Headphones are two white 2x4 cups, mirrored, against \
        the sides of the head at eye height, and a thin white band over the top of the head. A hat covers the top of the head, wider than it.

        Example, "an orange cat":
        ears #f28c38 triangle 2 0 4 4 mirror
        head #f28c38 oval 2 2 10 7
        body #f28c38 rect 3 8 8 5
        belly #fff3e0 rect 5 9 4 4
        muzzle #fff3e0 rect 5 6 4 2
        nose #f59bb0 rect 6 6 2 1
        eyes #1c1c28 rect 4 4 1 2 mirror
        feet #fff3e0 rect 3 13 3 1 mirror

        Example, "a boy in a blue sweater":
        hair #5a3522 oval 3 0 8 6
        face #f2b98f rect 4 2 6 4
        eyes #1c1c28 rect 5 3 1 1 mirror
        mouth #c8553d rect 6 5 2 1
        sweater #3f7fe0 rect 4 6 6 4
        sleeves #3f7fe0 rect 2 6 2 3 mirror
        hands #f2b98f rect 2 9 2 1 mirror
        trousers #34344a rect 4 10 2 3 mirror
        shoes #f5f5f5 rect 3 13 3 1 mirror
        """

    /// What Hover looks like, for "draw yourself".
    static let itself =
        "You are Hover: a mouse pointer that came alive, an arrowhead pointing up, light violet #c2a0ee. Your body is a triangle 12 wide and 11 high at "
        + "x 1, y 1. Your legs are its two lower corners: a 4x2 rect at x 1, y 12, mirrored, with nothing between them. Your eyes are at rows 6 and 7, "
        + "at x 5, mirrored, with a small mouth under them."

    enum Failure: Error, LocalizedError {
        case nothing
        var errorDescription: String? { "Holo could not draw it." }
    }

    static func namesItself(_ subject: String) -> Bool {
        subject.range(of: #"\b(yourself|itself|hover)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Draws `subject`, or changes `current` as asked.
    public static func make(
        _ subject: String, changing current: PixelArt? = nil, client: HoloClient, model: String, drafts count: Int = 5
    ) async throws -> PixelArt {
        let drafts = await Self.drafts(subject, changing: current, client: client, model: model, count: count)
        guard let first = drafts.first else { throw Failure.nothing }
        guard drafts.count > 1, let sheet = sheet(drafts) else { return first }
        return drafts[await pick(sheet, of: drafts.count, subject: subject, client: client, model: model) ?? 0]
    }

    public static func drafts(_ subject: String, changing current: PixelArt?, client: HoloClient, model: String, count: Int) async -> [PixelArt] {
        await withTaskGroup(of: (Int, PixelArt?).self) { group in
            for k in 0..<count {
                group.addTask { (k, try? await draft(subject, changing: current, client: client, model: model, variant: k)) }
            }
            var all: [(Int, PixelArt)] = []
            for await (k, art) in group { if let art, !all.contains(where: { $0.1 == art }) { all.append((k, art)) } }
            return all.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    static func draft(_ subject: String, changing current: PixelArt?, client: HoloClient, model: String, variant: Int) async throws -> PixelArt {
        var options = HoloClient.Options()
        options.model = model
        options.thinking = false
        options.maxTokens = 1200
        options.temperature = variant == 0 ? 0 : 0.7
        options.tag = "pixels"
        var text = "Draw: \(subject)" + (namesItself(subject) ? "\n" + itself : "")
        if let current {
            text = "This is your drawing:\n\(current.source)\n\nChange it: \(subject)\nKeep everything else exactly as it is, and return the whole drawing."
        }
        let messages: [Message] = [.system(system), .user([.text(text + "\nAnswer with the pixel_art tool.")])]
        for try await event in client.stream(messages: messages, tools: [tool], options: options) {
            if case .toolCall(let call) = event, call.name == "pixel_art", let art = parse(call.args) { return art }
        }
        throw Failure.nothing
    }

    // MARK: cleaning up

    static let outline: Character = "#"

    public static func parse(_ args: [String: Any]) -> PixelArt? {
        let n = drawn, lines = args["shapes"] as? [String] ?? []
        var grid = Array(repeating: Array(repeating: Character("."), count: n), count: n), inks: [Ink] = []
        for (i, line) in lines.prefix(40).enumerated() {
            guard let m = line.firstMatch(of: #/^\s*(.*?)\s*(#[0-9a-fA-F]{6})\s+(rect|oval|triangle)\s+(-?\d+)\s+(-?\d+)\s+(\d+)\s+(\d+)\s*(mirror)?/#),
                let color = rgb(String(m.2)), let x = Int(m.4), let y = Int(m.5), let w = Int(m.6), let h = Int(m.7), w > 0, h > 0, w <= n, h <= n,
                let key = UnicodeScalar(UInt32(0x100 + i)).map(Character.init)
            else { continue }
            inks.append(Ink(key: key, color: color, part: String(m.1)))
            for dy in 0..<h {
                for dx in 0..<w {
                    let inside: Bool
                    switch m.3 {
                    case "oval":
                        let u = (Double(dx) + 0.5) / Double(w) * 2 - 1, v = (Double(dy) + 0.5) / Double(h) * 2 - 1
                        inside = u * u + v * v <= 1.05
                    case "triangle":
                        let half = max(w % 2 == 0 ? 1 : 0.5, Double(w) / 2 * Double(dy + 1) / Double(h))
                        inside = abs(Double(dx) + 0.5 - Double(w) / 2) < half
                    default: inside = true
                    }
                    guard inside, (0..<n).contains(y + dy) else { continue }
                    for cx in m.8 == nil ? [x + dx] : [x + dx, n - 1 - x - dx] where (0..<n).contains(cx) { grid[y + dy][cx] = key }
                }
            }
        }
        dropSpecks(&grid)
        guard grid.joined().filter({ $0 != "." }).count >= n * n / 5 else { return nil }
        let empty: [Character] = Array(repeating: ".", count: n + 2)
        var rows = [empty] + grid.map { ["."] + $0 + ["."] } + [empty]
        let used = Set(rows.joined())
        inks.removeAll { !used.contains($0.key) }
        guard let body = inks.max(by: { a, b in count(a.key, rows) < count(b.key, rows) }) else { return nil }
        let inside = rows
        for y in 0..<side {
            for x in 0..<side where inside[y][x] == "." {
                if [(0, 1), (0, -1), (1, 0), (-1, 0)].contains(where: { at(inside, x + $0.0, y + $0.1) != "." }) { rows[y][x] = outline }
            }
        }
        return PixelArt(source: lines.joined(separator: "\n"), inks: [Ink(key: outline, color: shade(body.color), part: "outline")] + inks, rows: rows)
    }

    private static func count(_ key: Character, _ rows: [[Character]]) -> Int { rows.joined().filter { $0 == key }.count }

    private static func at(_ rows: [[Character]], _ x: Int, _ y: Int) -> Character {
        rows.indices.contains(y) && rows[y].indices.contains(x) ? rows[y][x] : "."
    }

    /// Pixels that touch nothing, not even by a corner, are mistakes.
    private static func dropSpecks(_ grid: inout [[Character]]) {
        let before = grid
        for y in before.indices {
            for x in before[y].indices where before[y][x] != "." {
                let alone = (-1...1).allSatisfy { dy in (-1...1).allSatisfy { dx in (dx, dy) == (0, 0) || at(before, x + dx, y + dy) == "." } }
                if alone { grid[y][x] = "." }
            }
        }
    }

    static func rgb(_ hex: String) -> UInt32? {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        return digits.count == 6 ? UInt32(digits, radix: 16) : nil
    }

    static func hex(_ color: UInt32) -> String { String(format: "#%06x", color) }

    /// The outline: the body's color, darker.
    static func shade(_ color: UInt32) -> UInt32 {
        [16, 8, 0].reduce(0) { $0 | UInt32(Double((color >> UInt32($1)) & 0xFF) * 0.5) << UInt32($1) }
    }

    // MARK: choosing

    /// The drafts side by side on Piskel's gray, numbered from 1.
    public static func sheet(_ arts: [PixelArt], cell: Int = 14) -> Data? {
        let w = side * cell + 24, h = side * cell + 60
        guard
            let ctx = CGContext(
                data: nil, width: w * arts.count, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        ctx.setFillColor(gray: 0.3, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w * arts.count, height: h))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        for (i, art) in arts.enumerated() {
            NSString(string: "\(i + 1)").draw(
                at: NSPoint(x: i * w + w / 2 - 8, y: h - 38), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 28), .foregroundColor: NSColor.white])
            for (x, y, color) in art.cells() {
                ctx.setFillColor(red: CGFloat(color >> 16 & 0xFF) / 255, green: CGFloat(color >> 8 & 0xFF) / 255, blue: CGFloat(color & 0xFF) / 255, alpha: 1)
                ctx.fill(CGRect(x: i * w + 12 + x * cell, y: h - 48 - (y + 1) * cell, width: cell, height: cell))
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage().flatMap { ScreenCapture.encodeJPEG($0) }
    }

    static let pickTool: [String: Any] = [
        "type": "function",
        "function": [
            "name": "pick", "description": "The best drawing.",
            "parameters": ["type": "object", "properties": ["number": ["type": "integer"]], "required": ["number"]],
        ],
    ]

    public static func pick(_ sheet: Data, of count: Int, subject: String, client: HoloClient, model: String) async -> Int? {
        var options = HoloClient.Options()
        options.model = model
        options.thinking = false
        options.maxTokens = 60
        options.temperature = 0
        options.tag = "pick"
        let text =
            "\(count) pixel art drafts of: \(subject)\nWhich one is best? First, everything asked for is there and easy to recognize. Then, a "
            + "character has a face, with two clear eyes unless something it wears covers them. Then, the shape is clean and charming. "
            + "Answer with the pick tool."
        do {
            for try await event in client.stream(messages: [.user([.jpeg(sheet), .text(text)])], tools: [pickTool], options: options) {
                if case .toolCall(let call) = event, call.name == "pick", let n = call.args["number"] as? Int, (1...count).contains(n) { return n - 1 }
            }
        } catch {}
        return nil
    }

    // MARK: painting (Piskel)

    /// What to paste, one part more each time: each paste holds everything before it, so one that arrives late or never
    /// leaves no hole. Cells of `old` that are gone are cleared (color 0). A change shows only the parts that differ.
    public func piskelPastes(replacing old: PixelArt? = nil, at time: Date = Date()) -> [(part: String, json: String)] {
        let before = Dictionary(uniqueKeysWithValues: (old?.cells() ?? []).map { ([$0.x, $0.y], $0.color) })
        let now = Set(cells().map { [$0.x, $0.y] })
        var pixels = before.keys.filter { !now.contains($0) }.sorted { $0.lexicographicallyPrecedes($1) }.flatMap { Self.pixels($0[0], $0[1], "0") }
        var pastes: [(String, String)] = []
        for ink in inks {
            let mine = rows.indices.flatMap { y in rows[y].indices.filter { rows[y][$0] == ink.key }.map { [$0, y] } }
            pixels += mine.flatMap { Self.pixels($0[0], $0[1], "\"\(Self.hex(ink.color))\"") }
            if mine.contains(where: { before[$0] != ink.color }) || ink == inks.last {
                pastes.append((ink.part, "{\"time\":\(Int(time.timeIntervalSince1970 * 1000)),\"pixels\":[\(pixels.joined(separator: ","))]}"))
            }
        }
        return pastes
    }

    private static func pixels(_ x: Int, _ y: Int, _ color: String) -> [String] {
        let k = canvas / side
        return (0..<k * k).map { "{\"col\":\(x * k + $0 % k),\"row\":\(y * k + $0 / k),\"color\":\(color)}" }
    }

    func cells() -> [(x: Int, y: Int, color: UInt32)] {
        let colors = Dictionary(uniqueKeysWithValues: inks.map { ($0.key, $0.color) })
        return rows.enumerated().flatMap { y, row in row.enumerated().compactMap { x, key in colors[key].map { (x, y, $0) } } }
    }
}
