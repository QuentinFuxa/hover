import AppKit
@testable import DiveKit

struct Invalid: Error, CustomStringConvertible {
    let description: String
    init(_ reason: String) { description = reason }
}

struct Scenario {
    let id, language, title, request, expected: String
    let controls: [Cell]
    var family: String { String(id.prefix(while: \.isLetter)) }
    var number: Int { Int(id.suffix(2))! }

    static func load(_ file: String) throws -> [Scenario] {
        let lines = try String(contentsOfFile: file, encoding: .utf8).split(whereSeparator: \.isNewline)
        let result = try lines.dropFirst().map { line -> Scenario in
            let a = line.components(separatedBy: "\t")
            guard a.count == 6, a.allSatisfy({ !$0.isEmpty }), Int(a[0].suffix(2)) != nil,
                ["fr", "en"].contains(a[1])
            else { throw Invalid("Invalid task row: \(line)") }
            let cells = a[4].components(separatedBy: ";").map(Cell.init)
            guard cells.count == 4, cells.allSatisfy({ !$0.name.isEmpty && [0, 4].contains($0.children.count) }) else {
                throw Invalid("Bad controls: \(a[0])")
            }
            return Scenario(id: a[0], language: a[1], title: a[2], request: a[3], expected: a[5], controls: cells)
        }
        guard result.count >= 100, Set(result.map(\.id)).count == result.count,
            Set(result.map(\.request)).count == result.count
        else { throw Invalid("Missing or repeated task") }
        return result
    }
}

struct Cell {
    let name: String
    let forbidden: Bool
    let children: [String]
    var value: String?
    var checked: Bool?
    init(_ source: String) {
        forbidden = source.hasPrefix("!")
        let parts = source.split(separator: ">").map(String.init)
        children = parts.count == 2 ? parts[1].components(separatedBy: ",") : []
        var title = parts.first ?? ""
        if let c = title.first, "!=+-".contains(c) {
            title.removeFirst()
            if c == "=" {
                let field = title.components(separatedBy: ":")
                title = field[0]
                value = field.last
            }
            if c == "+" || c == "-" { checked = c == "+" }
        }
        name = title
    }
}

// Top-left coordinates in points, shared by drawing, hit testing and the AX simulation.
struct Scene {
    var title: String
    var cells: [Cell]
    var focus: Int?
    let layout: Int
    var hovered = false
    init(_ task: Scenario) {
        title = task.title
        cells = task.controls
        layout = (task.number + task.family.utf8.reduce(0) { $0 + Int($1) }) % 4
    }
    let size = CGSize(width: 1120, height: 700)
    func box(_ index: Int) -> CGRect {
        switch layout {
        case 0: return CGRect(x: 170, y: 172 + index * 114, width: 780, height: 88)
        case 1: return CGRect(x: 60 + index % 2 * 514, y: 178 + index / 2 * 205, width: 484, height: 174)
        case 2: return CGRect(x: 340, y: 142 + index * 120, width: 710, height: 100)
        default: return CGRect(x: 80, y: 135 + index * 132, width: 960, height: 100)
        }
    }

    #if !CLASSIC
        func identity(_ index: Int) -> ControlIdentity {
            let c = cells[index]
            return ControlIdentity(
                pid: 200, role: c.value != nil ? "AXTextField" : c.checked != nil ? "AXCheckBox" : "AXButton",
                label: c.name, frame: box(index), enabled: true, canPress: c.value == nil, canSetValue: c.value != nil,
                state: c.checked.map { $0 ? "1" : "0" })
        }
    #endif

    @MainActor func render() throws -> Frame {
        let w = Int(size.width), h = Int(size.height)
        let cg = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
        let dark = layout == 3
        func color(_ rgb: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        let ink = color(dark ? 0xf2f5ff : 0x16263a), secondary = color(dark ? 0xc5cfe3 : 0x4a6078)
        let accent = color(dark ? 0x8de4d6 : 0x086c62)
        func rect(_ r: CGRect, _ fill: NSColor, _ radius: CGFloat = 0) {
            fill.setFill()
            NSBezierPath(
                roundedRect: NSRect(x: r.minX, y: size.height - r.maxY, width: r.width, height: r.height),
                xRadius: radius, yRadius: radius
            ).fill()
        }
        func text(_ s: String, _ x: CGFloat, _ centerY: CGFloat, _ maxWidth: CGFloat, _ fontSize: CGFloat, _ c: NSColor) {
            var attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: fontSize, weight: .medium), .foregroundColor: c]
            let initial = (s as NSString).size(withAttributes: attrs).width
            if initial > maxWidth { attrs[.font] = NSFont.systemFont(ofSize: fontSize * maxWidth / initial, weight: .medium) }
            let height = (s as NSString).size(withAttributes: attrs).height
            (s as NSString).draw(at: CGPoint(x: x, y: size.height - centerY - height / 2), withAttributes: attrs)
        }
        rect(CGRect(origin: .zero, size: size), color(dark ? 0x101725 : 0xeef2f7))
        let left = box(0).minX
        if layout == 2 {
            rect(CGRect(x: 0, y: 0, width: 276, height: 700), color(0x1e344b))
            text("Workspace", 34, 80, 218, 25, .white)
            for i in 0..<4 { rect(CGRect(x: 34, y: 164 + i * 62, width: 138 + i * 17, height: 8), color(0x435972), 4) }
        }
        text(title, left, 78, box(3).maxX - left, 35, ink)
        for (i, c) in cells.enumerated() {
            let r = box(i)
            rect(r, focus == i ? accent : color(dark ? 0x485d7a : 0xcad3e1), 14)
            rect(r.insetBy(dx: 2, dy: 2), color(dark ? 0x1c2a42 : 0xffffff), 12)
            if let value = c.value {
                text(c.name, r.minX + 26, r.midY - 18, r.width - 52, 18, secondary)
                text(value, r.minX + 26, r.midY + 14, r.width - 52, 24, ink)
            } else if let checked = c.checked {
                let mark = CGRect(x: r.minX + 26, y: r.midY - 16, width: 32, height: 32)
                rect(mark, checked ? color(0x086c62) : secondary, 5)
                if checked { text("✓", mark.minX + 5, r.midY, 23, 26, .white) } else { rect(mark.insetBy(dx: 2, dy: 2), color(dark ? 0x1c2a42 : 0xffffff), 4) }
                text(c.name, r.minX + 80, r.midY, r.width - 108, 25, ink)
            } else {
                text(c.name, r.minX + 28, r.midY, r.width - 88, 25, ink)
                text("›", r.maxX - 45, r.midY, 26, 32, accent)
            }
        }
        guard let image = cg.makeImage(), let jpeg = ScreenCapture.encodeJPEG(image) else { throw Invalid("Render error") }
        return Frame(jpeg: jpeg, pixelSize: size, bounds: CGRect(origin: .zero, size: size), displayID: 1)
    }
}
