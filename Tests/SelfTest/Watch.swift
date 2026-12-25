import AppKit
import Foundation
@testable import DiveKit

// MARK: drawn pictures

/// A scene drawn as a page would, then read back from a JPEG, as Holo's screenshot is.
struct Scene {
    let width: Int, height: Int
    private let context: CGContext

    init(_ width: Int, _ height: Int, ground: Int) {
        self.width = width; self.height = height
        context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        box(0, 0, Double(width), Double(height), ground)
    }
    private static func colour(_ c: Int) -> CGColor {
        CGColor(srgbRed: CGFloat(c >> 16) / 255, green: CGFloat(c >> 8 & 255) / 255, blue: CGFloat(c & 255) / 255, alpha: 1)
    }
    func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ c: Int, round: Double = 0) {
        context.setFillColor(Self.colour(c))
        context.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: round, cornerHeight: round, transform: nil))
        context.fillPath()
    }
    func disc(_ x: Double, _ y: Double, _ r: Double, _ c: Int) { box(x - r, y - r, 2 * r, 2 * r, c, round: r) }

    /// `sharp`: as the stream gives it, without the losses of a JPEG.
    func pixels(sharp: Bool = false, side: Int = Pixels.side) -> Pixels {
        zone(CGRect(x: 0, y: 0, width: 1000, height: 1000), sharp: sharp, side: side)
    }
    func zone(_ all: CGRect, sharp: Bool, side: Int = Pixels.side) -> Pixels {
        let image = context.makeImage()!
        if sharp { return Pixels(image, zone: all, side: side)! }
        let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.7])!
        return Pixels(jpeg: jpeg, zone: all, side: side)!
    }
}

// MARK: watching a zone
@MainActor func watchChecks() {
    func watch(_ args: [String: Any]) -> Watch? { try? Watch(args) }
    let zone: [String: Any] = ["x1": 100, "y1": 100, "x2": 400, "y2": 200]
    check(watch(["until": "text", "zone": zone]) == nil, "a text to wait for is needed")
    check(watch(["until": "changes"]) == nil, "a change is watched for in a zone")
    check(watch(["until": "text", "text": "Done"])?.zone.width == 1000, "a text can be anywhere")
    check(watch(["until": "still", "zone": zone, "minutes": 500])?.minutes == 60, "an hour at most")
    check(
        Watch.holds("Téléchargement terminé", ["Telechargement", "terminé (3 Mo)"]) && !Watch.holds("Completed", ["Complete"]),
        "a text is found over two lines, without its accents, and only whole")

    func picture(_ fill: Double, caret: Bool = false) -> Pixels {
        let scene = Scene(300, 60, ground: 0xFFFFFF)
        scene.box(10, 20, 280 * fill, 20, 0x3B82F6)
        if caret { scene.box(295, 5, 1, 8, 0) }
        return scene.pixels(sharp: true)
    }
    guard let changes = watch(["until": "changes", "zone": zone]), let still = watch(["until": "still", "zone": zone]),
        let text = watch(["until": "text", "text": "Done"]), let gone = watch(["until": "gone", "text": "Loading"])
    else { return check(false, "watches are made") }
    var eye = Watch.Eye(changes), t = 0.0
    func pass(_ p: Pixels, _ seconds: Double) -> Bool {
        var met = false
        for _ in 0..<Int(seconds / 0.2) { met = eye.saw(p, at: t) || met; t += 0.2 }
        return met
    }
    check(!pass(picture(0.2), 5) && !pass(picture(0.2, caret: true), 5), "a caret is no change")
    check(!pass(picture(0.5), 0.4) && !pass(picture(0.2), 2), "nor what passes by")
    check(pass(picture(0.5), 1), "what stays is one")
    // A percentage: Holo is called the first time, then once it has settled.
    let second = changes.follows(changes)
    check(second.again == 1 && second.follows(second).again == 2 && still.follows(changes).again == 0, "the same zone watched again is known")
    check(changes.follows(watch(["until": "changes", "zone": ["x1": 600, "y1": 600, "x2": 900, "y2": 700]])).again == 0, "another zone is not")
    eye = Watch.Eye(second)
    var called = false
    for i in 0..<5 { called = pass(picture(0.1 * Double(i)), 1.6) || called }
    check(!called, "a zone that goes on changing does not call each time")
    check(pass(picture(0.9), 5), "it calls once settled")
    eye = Watch.Eye(changes)
    eye.aside = true
    called = false
    for i in 0..<5 { called = pass(picture(0.1 * Double(i)), 1.6) || called }
    check(!called && pass(picture(0.9), 5), "nor while the user works in another app")
    eye = Watch.Eye(second)
    called = false
    for i in 0..<14 { called = pass(picture(0.2 + 0.05 * Double(i)), 1) || called }
    check(called, "one that never settles calls after a while")
    eye = Watch.Eye(still)
    _ = pass(picture(0.4), 1)
    t += 60
    check(!pass(picture(0.4), 2) && pass(picture(0.4), 3), "a zone out of sight for a minute is not known to be still")
    // Entirely covered, a browser stops drawing: a frozen bar is not a full one.
    eye = Watch.Eye(still)
    for i in 0..<4 { _ = pass(picture(0.1 * Double(i)), 1) }
    eye.covered = true
    check(!pass(picture(0.4), 30) && eye.blind, "a covered window that no longer changes is not at its end")
    eye.covered = false
    check(!pass(picture(0.8), 2) && !eye.blind && pass(picture(1), 5), "it is followed again once a corner shows")
    eye = Watch.Eye(still)
    eye.covered = true
    for i in 0..<10 { _ = pass(picture(0.1 * Double(i)), 1) }
    check(!eye.blind && pass(picture(1), 5), "an app that still draws is followed while covered")
    eye = Watch.Eye(text)
    _ = eye.read(["Film", "Rendering 10%"])
    _ = pass(picture(0.1), 1)
    eye.covered = true
    _ = pass(picture(0.1), 30)
    check(!eye.ended, "nor does a text that was waited for end while nothing can be seen")
    eye.covered = false
    _ = pass(picture(0.1), 0.4)
    _ = eye.read(["Film", "Export complete"])
    _ = pass(picture(1), 9)
    check(eye.ended, "what ended while nothing could be seen is looked at once it shows")
    let screen = [CGRect(x: 0, y: 0, width: 1000, height: 800)], own = CGRect(x: 100, y: 100, width: 600, height: 400)
    func covers(_ above: [CGRect]) -> Bool { WatchedWindow.covers(above, own, screens: screen) }
    check(covers(screen) && covers([CGRect(x: 0, y: 0, width: 400, height: 800), CGRect(x: 400, y: 0, width: 600, height: 800)]), "a window all covered")
    check(!covers([]) && !covers([CGRect(x: 0, y: 0, width: 660, height: 800)]), "a side that shows")
    eye = Watch.Eye(still)
    var early = false
    for i in 0..<10 { early = pass(picture(0.1 * Double(i)), 2) || early }
    check(!early, "a bar that fills by jerks is not still")
    check(pass(picture(1), 5), "it is once it is full")
    eye = Watch.Eye(text)
    check(!eye.read(["Loading"]) && eye.read(["All done"]), "a text that appears")
    for i in 0..<6 { _ = pass(picture(0.15 * Double(i)), 1) }
    check(!eye.ended, "a bar that still fills goes on")
    _ = pass(picture(1), 10)
    check(eye.ended, "when it has stopped, Holo looks even if the text it guessed never came")
    eye = Watch.Eye(text)
    for i in 0..<6 {
        _ = eye.read(["Rendering \(i * 15)%"])
        _ = pass(picture(0.15 * Double(i)), 2)
    }
    check(!eye.ended, "a number that goes up is the same label")
    _ = pass(picture(1), 0.4)
    _ = eye.read(["Export complete"])
    _ = pass(picture(1), 1.8)
    check(eye.ended, "another label once all is still is the end, whatever words were expected")
    eye = Watch.Eye(gone)
    check(!eye.read(["Loading 3 of 5"]) && !eye.read([]) && eye.read(["Ready"]), "a text that is gone is looked for twice")
}
