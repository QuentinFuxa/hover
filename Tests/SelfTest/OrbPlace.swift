import Foundation
@testable import DiveKit

/// Where the orb goes when it is dragged.
@MainActor func orbPlaceChecks() {
    let orb = NSSize(width: 44, height: 44), field = NSSize(width: 440, height: 40)
    // The second display is left of and below the first.
    for screen in [NSRect(x: 0, y: 80, width: 1512, height: 870), NSRect(x: -1920, y: -300, width: 1920, height: 1055)] {
        let start = OrbPlace(x: 0.5, y: 0).frame(size: orb, in: screen)
        check(start.midX == screen.midX && start.maxY == screen.maxY - 8, "the orb starts at the top centre")

        let corners = [
            (screen.minX, screen.maxY, 0.0, 0.0), (screen.maxX, screen.maxY, 1, 0),
            (screen.minX, screen.minY, 0, 1), (screen.maxX, screen.minY, 1, 1),
        ]
        check(
            corners.allSatisfy { OrbPlace(center: NSPoint(x: $0.0, y: $0.1), size: orb, in: screen) == OrbPlace(x: $0.2, y: $0.3) },
            "a drag past a corner stops in it")

        let middle = OrbPlace(center: NSPoint(x: screen.midX + 9, y: screen.midY + 9), size: orb, in: screen)
        check(middle.x == 0.5 && middle.y != 0.5, "it snaps to the centre line only")

        let drop = NSPoint(x: screen.minX + 301, y: screen.minY + 222)
        let back = OrbPlace(center: drop, size: orb, in: screen).frame(size: orb, in: screen)
        check(abs(back.midX - drop.x) <= 1 && abs(back.midY - drop.y) <= 1, "it stays where it is dropped")

        let fractions = stride(from: 0.0, through: 1, by: 0.05)
        let inside = fractions.allSatisfy { x in
            fractions.allSatisfy { y in [orb, field].allSatisfy { screen.contains(OrbPlace(x: x, y: y).frame(size: $0, in: screen)) } }
        }
        check(inside, "the orb and the field stay on screen everywhere")

        let list = NSSize(width: 380, height: 320)
        let hung = [OrbPlace(x: 0, y: 0), OrbPlace(x: 0.5, y: 0.2), OrbPlace(x: 0.5, y: 0.8), OrbPlace(x: 1, y: 1)].allSatisfy { place in
            let at = place.frame(size: orb, in: screen), card = place.card(size: list, gap: 10, from: at, in: screen)
            return screen.contains(card) && !card.intersects(at) && (card.minY > at.maxY) == place.opensUpwards
        }
        check(hung, "the list hangs from the orb, on screen and clear of it")
    }
    check(!OrbPlace(x: 0.5, y: 0).opensUpwards && OrbPlace(x: 0.5, y: 1).opensUpwards, "cards open towards the larger half")
    check(OrbPlace(x: -3, y: 7) == OrbPlace(x: 0, y: 1), "a saved place out of range is brought back")
}
