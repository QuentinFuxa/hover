import Foundation

/// Where the orb and the request field sit on a screen, as fractions of its visible part: 0, 0 is the upper left corner,
/// 1, 1 the lower right one.
public struct OrbPlace: Equatable {
    public static let margin: CGFloat = 8
    private static let snap: CGFloat = 14

    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = min(1, max(0, x)); self.y = min(1, max(0, y))
    }

    /// Where a shape of this size was dropped. Snaps to the centre line. Against an edge it is 0 or 1, so the orb stays there
    /// when its words go.
    public init(center: NSPoint, size: NSSize, in screen: NSRect) {
        func along(_ distance: CGFloat, _ length: CGFloat, _ whole: CGFloat) -> Double {
            if distance - length / 2 <= Self.margin { return 0 }
            if distance + length / 2 >= whole - Self.margin { return 1 }
            return Double(distance / whole)
        }
        self.init(
            x: abs(center.x - screen.midX) < Self.snap ? 0.5 : along(center.x - screen.minX, size.width, screen.width),
            y: along(screen.maxY - center.y, size.height, screen.height))
    }

    /// A shape of this size, centred on the place and kept on screen.
    public func frame(size: NSSize, in screen: NSRect) -> NSRect {
        let left = screen.minX + screen.width * x - size.width / 2
        let bottom = screen.maxY - screen.height * y - size.height / 2
        return NSRect(
            x: max(screen.minX + Self.margin, min(left, screen.maxX - Self.margin - size.width)).rounded(),
            y: min(screen.maxY - Self.margin - size.height, max(bottom, screen.minY + Self.margin)).rounded(),
            width: size.width, height: size.height)
    }

    /// Cards open towards the larger half of the screen: above the orb when it is in the lower one.
    public var opensUpwards: Bool { y > 0.5 }

    /// A card of this size, hung from the orb.
    public func card(size: NSSize, gap: CGFloat, from orb: NSRect, in screen: NSRect) -> NSRect {
        NSRect(
            x: frame(size: size, in: screen).minX, y: opensUpwards ? orb.maxY + gap : orb.minY - gap - size.height,
            width: size.width, height: size.height)
    }
}
