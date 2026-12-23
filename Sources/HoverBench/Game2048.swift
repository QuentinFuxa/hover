import AppKit
import DiveKit

/// A 2048 game for the bench: real rules (slide, merge once, spawn 2 or 4), drawn like the
/// website, so Holo can be measured playing without touching the desktop.
struct Game2048 {
    enum Dir: String { case up, down, left, right }
    var grid = [[Int]](repeating: [Int](repeating: 0, count: 4), count: 4)
    var score = 0
    private var rng: UInt64

    init(seed: UInt64) {
        rng = seed &* 6364136223846793005 &+ 1442695040888963407
        spawn(); spawn()
    }

    private mutating func random() -> UInt64 {
        rng = rng &* 6364136223846793005 &+ 1442695040888963407
        return rng >> 33
    }

    private mutating func spawn() {
        var empty: [(Int, Int)] = []
        for r in 0..<4 { for c in 0..<4 where grid[r][c] == 0 { empty.append((r, c)) } }
        guard !empty.isEmpty else { return }
        let (r, c) = empty[Int(random() % UInt64(empty.count))]
        grid[r][c] = random() % 10 == 0 ? 4 : 2
    }

    /// Returns whether anything moved.
    mutating func move(_ dir: Dir) -> Bool {
        let before = grid
        for i in 0..<4 {
            var line: [Int] = (0..<4).map { j in
                switch dir {
                case .left: return grid[i][j]
                case .right: return grid[i][3 - j]
                case .up: return grid[j][i]
                case .down: return grid[3 - j][i]
                }
            }
            var tiles = line.filter { $0 != 0 }
            var merged: [Int] = []
            var k = 0
            while k < tiles.count {
                if k + 1 < tiles.count, tiles[k] == tiles[k + 1] {
                    merged.append(tiles[k] * 2); score += tiles[k] * 2; k += 2
                } else {
                    merged.append(tiles[k]); k += 1
                }
            }
            tiles = merged + [Int](repeating: 0, count: 4 - merged.count)
            line = tiles
            for j in 0..<4 {
                switch dir {
                case .left: grid[i][j] = line[j]
                case .right: grid[i][3 - j] = line[j]
                case .up: grid[j][i] = line[j]
                case .down: grid[3 - j][i] = line[j]
                }
            }
        }
        guard grid != before else { return false }
        spawn()
        return true
    }

    var over: Bool {
        for d in [Dir.up, .down, .left, .right] { var copy = self; if copy.move(d) { return false } }
        return true
    }
    var maxTile: Int { grid.flatMap { $0 }.max() ?? 0 }

    /// The page as a browser shows it (header, score, board), JPEG.
    func render(width: Int = 900, height: Int = 760) -> Data {
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ns
        func hex(_ v: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        }
        hex(0xFAF8EF).setFill(); NSRect(x: 0, y: 0, width: width, height: height).fill()
        let dark = hex(0x776E65)
        ("2048" as NSString).draw(at: NSPoint(x: 200, y: height - 110), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 64), .foregroundColor: dark])
        let scoreBox = NSRect(x: 560, y: height - 100, width: 140, height: 60)
        hex(0xBBADA0).setFill(); NSBezierPath(roundedRect: scoreBox, xRadius: 6, yRadius: 6).fill()
        ("SCORE" as NSString).draw(
            at: NSPoint(x: scoreBox.minX + 44, y: scoreBox.maxY - 22),
            withAttributes: [.font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: hex(0xEEE4DA)])
        let s = "\(score)" as NSString
        let sa: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 24), .foregroundColor: NSColor.white]
        s.draw(at: NSPoint(x: scoreBox.midX - s.size(withAttributes: sa).width / 2, y: scoreBox.minY + 6), withAttributes: sa)
        let board = NSRect(x: 200, y: 40, width: 500, height: 500)
        hex(0xBBADA0).setFill(); NSBezierPath(roundedRect: board, xRadius: 8, yRadius: 8).fill()
        let colors: [Int: UInt32] = [
            0: 0xCDC1B4, 2: 0xEEE4DA, 4: 0xEDE0C8, 8: 0xF2B179, 16: 0xF59563, 32: 0xF67C5F, 64: 0xF65E3B,
            128: 0xEDCF72, 256: 0xEDCC61, 512: 0xEDC850, 1024: 0xEDC53F, 2048: 0xEDC22E,
        ]
        let gap: CGFloat = 15, side = (board.width - 5 * gap) / 4
        for r in 0..<4 {
            for c in 0..<4 {
                let v = grid[r][c]
                let rect = NSRect(
                    x: board.minX + gap + CGFloat(c) * (side + gap), y: board.maxY - gap - side - CGFloat(r) * (side + gap), width: side, height: side)
                hex(colors[v] ?? 0x3C3A32).setFill(); NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
                guard v > 0 else { continue }
                let t = "\(v)" as NSString
                let ta: [NSAttributedString.Key: Any] = [
                    .font: NSFont.boldSystemFont(ofSize: v < 100 ? 48 : v < 1000 ? 40 : 32),
                    .foregroundColor: v <= 4 ? dark : NSColor.white,
                ]
                let ts = t.size(withAttributes: ta)
                t.draw(at: NSPoint(x: rect.midX - ts.width / 2, y: rect.midY - ts.height / 2), withAttributes: ta)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return ScreenCapture.encodeJPEG(ctx.makeImage()!)!
    }
}
