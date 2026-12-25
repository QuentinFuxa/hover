import CoreGraphics
import CoreVideo
import Foundation
import ImageIO

/// A part of a picture of the screen, small enough to be read many times a second.
struct Pixels: Equatable {
    let width: Int, height: Int
    /// 0xRRGGBB, row by row.
    var rgb: [UInt32]

    init(width: Int, height: Int, rgb: [UInt32]) {
        self.width = width; self.height = height; self.rgb = rgb
    }

    /// The longest side read many times a second.
    static let side = 240
    /// To find a small thing where Holo pointed, every pixel of the screenshot counts.
    static let fine = 800

    /// The size `zone` (0 to 1000 of the picture) is read at, and where it starts.
    private static func fit(_ zone: CGRect, _ width: Int, _ height: Int, _ side: Int) -> (x: Int, y: Int, w: Int, h: Int, outW: Int, outH: Int)? {
        let x = max(0, Int(zone.minX / 1000 * CGFloat(width))), y = max(0, Int(zone.minY / 1000 * CGFloat(height)))
        let w = min(width - x, Int(zone.width / 1000 * CGFloat(width))), h = min(height - y, Int(zone.height / 1000 * CGFloat(height)))
        guard w >= 8, h >= 8 else { return nil }
        let scale = min(1, Double(side) / Double(max(w, h)))
        return (x, y, w, h, max(8, Int(Double(w) * scale)), max(8, Int(Double(h) * scale)))
    }

    /// From a BGRA picture in memory.
    private init?(base: UnsafeRawPointer, bytesPerRow: Int, width: Int, height: Int, zone: CGRect, side: Int) {
        guard let f = Self.fit(zone, width, height, side) else { return nil }
        var out = [UInt32](repeating: 0, count: f.outW * f.outH)
        out.withUnsafeMutableBufferPointer { out in
            for j in 0..<f.outH {
                let row = base + (f.y + j * f.h / f.outH) * bytesPerRow
                for i in 0..<f.outW {
                    out[j &* f.outW &+ i] = row.loadUnaligned(fromByteOffset: (f.x &+ i &* f.w / f.outW) &* 4, as: UInt32.self) & 0xFFFFFF
                }
            }
        }
        self.init(width: f.outW, height: f.outH, rgb: out)
    }

    init?(_ buffer: CVPixelBuffer, zone: CGRect, side: Int = side) {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        self.init(
            base: base, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
            zone: zone, side: side)
    }

    init?(_ image: CGImage, zone: CGRect, side: Int = side) {
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard
            let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: info)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let base = context.data else { return nil }
        self.init(base: base, bytesPerRow: context.bytesPerRow, width: image.width, height: image.height, zone: zone, side: side)
    }

    /// The screenshot Holo looked at.
    init?(jpeg: Data, zone: CGRect, side: Int = side) {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        self.init(image, zone: zone, side: side)
    }
}
