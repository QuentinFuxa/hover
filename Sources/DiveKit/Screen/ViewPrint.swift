import CoreGraphics
import Foundation
import ImageIO

/// A screenshot reduced to a 64×36 grey grid (a few ms): enough to tell whether the screen is the same as
/// before or has moved on, e.g. to tell a loop that gets nowhere from going back and forth between tabs
/// while getting work done.
public enum ViewPrint {
    public static func of(_ jpeg: Data) -> [UInt8] {
        guard !jpeg.isEmpty, let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
            let thumb = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 256,
                ] as CFDictionary)
        else { return [] }
        let w = 64, h = 36
        var px = [UInt8](repeating: 0, count: w * h)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard
                let ctx = CGContext(
                    data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(thumb, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? px : []
    }

    /// The same screen: at most 3 of the 2,304 cells changed noticeably. Unknown (empty) counts as the same.
    public static func same(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count, !a.isEmpty else { return true }
        var changed = 0
        for i in a.indices where abs(Int(a[i]) - Int(b[i])) > 14 { changed += 1; if changed > 3 { return false } }
        return true
    }
}
