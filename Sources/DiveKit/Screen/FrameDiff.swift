import CoreGraphics
import Foundation
import ImageIO

/// Measures local visual changes. A quiet region alone cannot establish the outcome of an action.
public enum FrameDiff {
    /// Mean absolute grayscale difference (0–255) of a region given in 0–1000 grid units.
    public static func change(_ a: Frame, _ b: Frame, region: CGRect) -> Double? {
        guard a.displayID == b.displayID, a.bounds == b.bounds else { return nil }
        guard let ia = image(a.jpeg), let ib = image(b.jpeg) else { return nil }
        return change(ia, ib, region: region)
    }

    private static func change(_ ia: CGImage, _ ib: CGImage, region: CGRect) -> Double? {
        guard let ta = thumbnail(ia, region: region), let tb = thumbnail(ib, region: region), ta.count == tb.count else { return nil }
        var sum = 0
        for i in 0..<ta.count { sum += abs(Int(ta[i]) - Int(tb[i])) }
        return Double(sum) / Double(ta.count)
    }

    /// A small change can explain an apparent stall. It cannot prove a result.
    enum Effect { case unchanged, localized, changed }

    static func effect(_ a: Frame, _ b: Frame, focus: (x: Double, y: Double)?, inspectLocal: Bool = true) -> Effect? {
        guard a.displayID == b.displayID, a.bounds == b.bounds, a.pixelSize == b.pixelSize,
            let ia = image(a.jpeg), let ib = image(b.jpeg), ia.width == ib.width, ia.height == ib.height
        else { return nil }
        guard let focus else {
            let screen = CGRect(x: 0, y: 0, width: 1000, height: 1000)
            guard let ta = thumbnail(ia, region: screen), let tb = thumbnail(ib, region: screen) else { return nil }
            let deltas = zip(ta, tb).map { abs(Int($0) - Int($1)) }
            if Double(deltas.reduce(0, +)) / Double(deltas.count) >= 0.4 { return .changed }
            return inspectLocal && strongestPatch(deltas) >= 5 ? .localized : .unchanged
        }
        // Decode once. Zoom in only if the wider crop already shows some activity. This keeps a lone
        // blinking caret or a few compression artifacts from looking like progress at high magnification.
        for radius in [220.0, 110, 55] {
            guard let delta = change(ia, ib, region: region(around: focus.x, focus.y, radius: radius)) else { return nil }
            if delta >= 1.5 { return radius == 220 ? .changed : .localized }
            // Even a change filling just 0.1% of the broad crop can be clear two scales down.
            if !inspectLocal || delta < 0.15 { break }
        }
        return .unchanged
    }

    /// Whether two pictures of a display differ by a blinking caret at most: one solid bar, as tall as a line of text.
    /// `ViewPrint` averages cells of 17 pixels and more: a digit that changed is lost in it. Every pixel counts here, and
    /// a caret is told from a digit by its shape.
    static func onlyCaret(_ a: Data, _ b: Data) -> Bool {
        if a == b { return true }
        guard let ia = image(a), let ib = image(b), ia.width == ib.width, ia.height == ib.height, let pa = gray(ia), let pb = gray(ib)
        else { return false }
        let w = ia.width, h = ia.height
        let delta = zip(pa, pb).map { Int($1) - Int($0) }
        let strongest = delta.reduce(0) { max($0, abs($1)) }
        // A new JPEG of the same screen changes this much.
        if strongest <= 16 { return true }
        func box(_ least: Int) -> (x: ClosedRange<Int>, y: ClosedRange<Int>) {
            var x = (min: w, max: 0), y = (min: h, max: 0)
            for i in delta.indices where abs(delta[i]) >= least {
                x = (min(x.min, i % w), max(x.max, i % w))
                y = (min(y.min, i / w), max(y.max, i / w))
            }
            return (x.min...x.max, y.min...y.max)
        }
        let bar = box(max(17, strongest * 2 / 5))
        guard bar.x.count <= 3, (10...48).contains(bar.y.count), bar.y.count >= 4 * bar.x.count else { return false }
        // One shade from top to bottom, along its strongest column.
        let columns = bar.x.map { x in bar.y.dropFirst().dropLast().map { delta[$0 * w + x] } }
        guard let line = columns.max(by: { $0.reduce(0) { $0 + abs($1) } < $1.reduce(0) { $0 + abs($1) } }), let first = line.first,
            line.allSatisfy({ $0.signum() == first.signum() }), let weakest = line.map(abs).min(), let top = line.map(abs).max(),
            weakest * 10 >= top * 7
        else { return false }
        // JPEG spreads a change over its blocks of 8 pixels, no further.
        let rest = box(17)
        return rest.x.lowerBound >= bar.x.lowerBound / 8 * 8 && rest.x.upperBound <= bar.x.upperBound / 8 * 8 + 7
            && rest.y.lowerBound >= bar.y.lowerBound / 8 * 8 && rest.y.upperBound <= bar.y.upperBound / 8 * 8 + 7
    }

    /// The whole picture in greyscale, at its own size.
    private static func gray(_ image: CGImage) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height)
        guard
            let ctx = CGContext(
                data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pixels
    }

    /// The mean difference of the 4 × 4 patch that changed most, in a 48 × 48 thumbnail. A key has no target to
    /// zoom in on, and a tile that merges in a game is lost in the mean of the whole screen. A caret stays far
    /// below a tile. The top two rows hold the menu bar and its clock.
    private static func strongestPatch(_ deltas: [Int], side: Int = 48) -> Double {
        var strongest = 0
        for y in 2...(side - 4) {
            for x in 0...(side - 4) {
                var sum = 0
                for row in y..<(y + 4) { for column in x..<(x + 4) { sum += deltas[row * side + column] } }
                strongest = max(strongest, sum)
            }
        }
        return Double(strongest) / 16
    }

    /// A square of `radius` grid units around a point, clamped to the frame.
    public static func region(around x: Double, _ y: Double, radius: Double = 220) -> CGRect {
        let minX = max(0, x - radius), minY = max(0, y - radius)
        return CGRect(x: minX, y: minY, width: min(1000, x + radius) - minX, height: min(1000, y + radius) - minY)
    }

    static func image(_ jpeg: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(jpeg as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func thumbnail(_ image: CGImage, region: CGRect, side: Int = 48) -> [UInt8]? {
        let w = Double(image.width), h = Double(image.height)
        let crop = CGRect(
            x: region.minX / 1000 * w, y: region.minY / 1000 * h,
            width: region.width / 1000 * w, height: region.height / 1000 * h
        ).integral
        guard let cropped = image.cropping(to: crop) else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side)
        guard
            let ctx = CGContext(
                data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: side, height: side))
        return pixels
    }
}
