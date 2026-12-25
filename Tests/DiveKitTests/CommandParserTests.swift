import XCTest
@testable import DiveKit

final class CommandParserTests: XCTestCase {
    func parse(_ s: String) -> Command? { if case .success(let c)? = CommandParser.parse(s) { return c }; return nil }
    func error(_ s: String) -> String? { if case .failure(let e)? = CommandParser.parse(s) { return e.message }; return nil }

    func testCoordinatesWithSpacesAndParens() {
        XCTAssertEqual(parse("click 300, 200"), .click(x: 300, y: 200, button: .left, count: 1))
        XCTAssertEqual(parse("click (500, 300) right"), .click(x: 500, y: 300, button: .right, count: 1))
        XCTAssertEqual(parse("doubleclick 10,20"), .click(x: 10, y: 20, button: .left, count: 2))
        XCTAssertEqual(parse("drag 1,2 3, 4"), .drag(x1: 1, y1: 2, x2: 3, y2: 4))
        XCTAssertEqual(parse("scroll 500 , 500 down 3"), .scroll(x: 500, y: 500, direction: .down, notches: 3))
    }
    func testTextIsNeverRewritten() {
        XCTAssertEqual(parse("type 1, 2"), .type("1, 2"))
        XCTAssertEqual(parse("type hello\\nworld"), .type("hello\nworld"))
        XCTAssertEqual(parse("url train times"), .url("train times"))
    }
    func testKeys() {
        XCTAssertEqual(parse("press cmd+l"), .press(keys: ["cmd", "l"], count: 1))
        XCTAssertEqual(parse("press up 3"), .press(keys: ["up"], count: 3))
        XCTAssertNotNil(error("press foo"))
        XCTAssertNotNil(error("press cmd"))
    }
    func testListMarkersAndProse() {
        XCTAssertEqual(parse("1. press down"), .press(keys: ["down"], count: 1))
        XCTAssertEqual(parse("- open Google Chrome"), .open("Google Chrome"))
        XCTAssertEqual(parse("Here is my plan:"), .ignored("Here is my plan:"))
        XCTAssertNil(CommandParser.parse("```"))
        XCTAssertNil(CommandParser.parse("   "))
    }
    func testRanges() {
        XCTAssertNotNil(error("click 1200,5"))
        XCTAssertNotNil(error("wait 9000"))
        XCTAssertEqual(parse("wait 300ms"), .wait(ms: 300))
    }
    func testLineBuffer() {
        var b = LineBuffer()
        XCTAssertEqual(b.feed("open Chr"), [])
        XCTAssertEqual(b.feed("ome\nclick 1,2\npress"), ["open Chrome", "click 1,2"])
        XCTAssertEqual(b.finish(), "press")
    }
    func testFrameMapping() {
        let f = Frame(jpeg: Data(), pixelSize: CGSize(width: 1440, height: 900), bounds: CGRect(x: 0, y: 0, width: 1512, height: 982), displayID: 1)
        XCTAssertEqual(f.point(500, 500), CGPoint(x: 756, y: 491))
        XCTAssertEqual(f.point(1000, 1000), CGPoint(x: 1511, y: 981))
        XCTAssertEqual(f.grid(CGPoint(x: 756, y: 491))?.x, 500)
        let second = Frame(jpeg: Data(), pixelSize: .zero, bounds: CGRect(x: 1512, y: -200, width: 1920, height: 1080), displayID: 2)
        XCTAssertEqual(second.point(0, 0), CGPoint(x: 1512, y: -200))
    }
    func testMotionDuration() {
        XCTAssertEqual(InputDriver.motionDuration(distance: 0), 0)
        XCTAssertEqual(InputDriver.motionDuration(distance: 600), 0.375, accuracy: 0.001)  // ln(5)/ln(5) · 0.375
        XCTAssertLessThanOrEqual(InputDriver.motionDuration(distance: 100_000, rate: 100), 1.2)
    }
}

final class FrameDiffTests: XCTestCase {
    func jpeg(_ gray: CGFloat) -> Data {
        let ctx = CGContext(
            data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(gray: gray, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        return ScreenCapture.encodeJPEG(ctx.makeImage()!)!
    }
    func frame(_ d: Data) -> Frame {
        Frame(jpeg: d, pixelSize: CGSize(width: 200, height: 100), bounds: .init(x: 0, y: 0, width: 200, height: 100), displayID: 1)
    }
    func testDoesNotCompareUnrelatedScreens() {
        let a = frame(jpeg(0.2))
        let region = FrameDiff.region(around: 500, 500)
        let other = Frame(jpeg: a.jpeg, pixelSize: a.pixelSize, bounds: a.bounds, displayID: 2)
        let moved = Frame(jpeg: a.jpeg, pixelSize: a.pixelSize, bounds: a.bounds.offsetBy(dx: 100, dy: 0), displayID: 1)
        XCTAssertNil(FrameDiff.change(a, other, region: region))
        XCTAssertNil(FrameDiff.change(a, moved, region: region))
    }
    func testDetectsChangeAndNoChange() {
        let a = frame(jpeg(0.2)), b = frame(jpeg(0.2)), c = frame(jpeg(0.8))
        let r = FrameDiff.region(around: 500, 500)
        XCTAssertLessThan(FrameDiff.change(a, b, region: r)!, 1.5)
        XCTAssertGreaterThan(FrameDiff.change(a, c, region: r)!, 100)
        XCTAssertEqual(FrameDiff.region(around: 950, 50), CGRect(x: 730, y: 0, width: 270, height: 270))
    }
}

final class GrammarTests: XCTestCase {
    private func ok(_ s: String) -> Command? { if case .success(let c)? = CommandParser.parse(s) { return c } else { return nil } }
    private func bad(_ s: String) -> Bool { if case .failure? = CommandParser.parse(s) { return true } else { return false } }

    func testCompactAndRelativeForms() {
        XCTAssertEqual(ok("move500,300"), .move(x: 500, y: 300, speed: nil))
        XCTAssertEqual(ok("move 500,300 fast"), .move(x: 500, y: 300, speed: .fast))
        XCTAssertEqual(ok("move 500,300 deliberate"), .move(x: 500, y: 300, speed: .deliberate))
        XCTAssertEqual(ok("move 500,300 800"), .move(x: 500, y: 300, speed: .pointsPerSecond(800)))
        XCTAssertEqual(ok("move +20,-15"), .moveBy(dx: 20, dy: -15, speed: nil))
        XCTAssertEqual(ok("scroll120"), .scrollBy(dy: 120, dx: 0))
        XCTAssertEqual(ok("scroll -50,30"), .scrollBy(dy: -50, dx: 30))
        XCTAssertEqual(ok("sleep300"), .wait(ms: 300))
        XCTAssertTrue(bad("move 500,300 warp"))
    }

    func testClickAtPointerAndButtons() {
        XCTAssertEqual(ok("click"), .click(x: nil, y: nil, button: .left, count: 1))
        XCTAssertEqual(ok("click middle"), .click(x: nil, y: nil, button: .middle, count: 1))
        XCTAssertEqual(ok("click 10,20 right 2"), .click(x: 10, y: 20, button: .right, count: 2))
        XCTAssertEqual(ok("click 10,20 shift"), .click(x: 10, y: 20, button: .left, count: 1, holding: ["shift"]))
        XCTAssertEqual(ok("doubleclick 10,20 cmd+shift"), .click(x: 10, y: 20, button: .left, count: 2, holding: ["cmd", "shift"]))
        XCTAssertTrue(bad("click sideways"))
    }

    func testHoldRelease() {
        XCTAssertEqual(ok("hold shift"), .hold("shift"))
        XCTAssertEqual(ok("hold left"), .hold("left"))
        XCTAssertEqual(ok("release"), .release)
        XCTAssertTrue(bad("release shift"))
        XCTAssertTrue(bad("hold banana"))
        XCTAssertTrue(bad("press shift"))
    }

    func testConfirmInkDisplay() {
        XCTAssertEqual(ok("confirm 3000 500,600 Send the email?"), .confirm(ms: 3000, x: 500, y: 600, text: "Send the email?"))
        XCTAssertTrue(bad("confirm 50 500,600 too short"))
        XCTAssertEqual(ok("rect 100,100 200,200 blue id box"), .ink(Ink(shape: .rect(x1: 100, y1: 100, x2: 200, y2: 200), color: "blue", id: "box")))
        XCTAssertEqual(ok("circle 500,500,40"), .ink(Ink(shape: .circle(cx: 500, cy: 500, r: 40))))
        XCTAssertEqual(
            ok("label 300,400 green : Click here, then save"), .ink(Ink(shape: .label(x: 300, y: 400, text: "Click here, then save"), color: "green")))
        XCTAssertEqual(ok("clear"), .inkClear(id: nil))
        XCTAssertEqual(ok("clear box"), .inkClear(id: "box"))
        XCTAssertEqual(ok("display 2"), .display(2))
    }

    func testSpeedDurations() {
        XCTAssertGreaterThan(InputDriver.duration(distance: 600, speed: .fast), 0.1)
        XCTAssertGreaterThan(InputDriver.duration(distance: 600, speed: .deliberate), InputDriver.duration(distance: 600, speed: .balanced))
        XCTAssertEqual(InputDriver.duration(distance: 400, speed: .pointsPerSecond(800)), 0.5, accuracy: 0.001)
    }
}

final class SpokenCommandTests: XCTestCase {
    func testSpokenCommandsDetected() {
        XCTAssertEqual(InstantCommand.parse("Down, left,")?.lines, ["press down", "press left"])
        XCTAssertNil(InstantCommand.parse("当前文件大小为 16 MB。"))
        XCTAssertNil(InstantCommand.parse("The document has 12 pages."))
        XCTAssertNil(InstantCommand.parse(""))
    }
}

final class SpaceCoordinateTests: XCTestCase {
    func testSpaceSeparated() {
        XCTAssertEqual(try? CommandParser.parse("click 500 500")?.get(), .click(x: 500, y: 500, button: .left, count: 1))
        XCTAssertEqual(try? CommandParser.parse("click left 500 500")?.get(), .click(x: 500, y: 500, button: .left, count: 1))
        XCTAssertEqual(try? CommandParser.parse("click 500,500 left")?.get(), .click(x: 500, y: 500, button: .left, count: 1))
        XCTAssertEqual(try? CommandParser.parse("move 300 200 fast")?.get(), .move(x: 300, y: 200, speed: .fast))
        XCTAssertEqual(try? CommandParser.parse("drag 100 100 200 200")?.get(), .drag(x1: 100, y1: 100, x2: 200, y2: 200))
        XCTAssertEqual(try? CommandParser.parse("type 500 500")?.get(), .type("500 500"))
        XCTAssertEqual(try? CommandParser.parse("click 10,20 right 2")?.get(), .click(x: 10, y: 20, button: .right, count: 2))
    }
}

final class TaskLogTests: XCTestCase {
    func testMetricsExcludeDebugPayloads() throws {
        let debug: [String: Any] = [
            "spoken": "secret", "before": "secret", "what": "secret", "after": "secret", "message": "secret",
            "futureField": ["secret"], "line": "type:secret", "ms": "secret", "text": "secret",
        ]
        let command = try XCTUnwrap(CommandParser.parse("type:secret")).get()
        let data = try TaskLog.encode(
            "command", elapsed: 0, level: .metrics, metrics: .init(step: 2, ms: 12, p: 0.9, ok: false), debug: debug, command: command)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(fields.keys), ["step", "ms", "p", "ok", "text", "line", "type", "t"])
        XCTAssertEqual(fields["text"] as? String, "(6 chars)")
        XCTAssertEqual(fields["line"] as? String, "type")
        XCTAssertEqual(fields["ms"] as? Int, 12)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("secret"))
    }

    func testMetricsUseParsedCommandsOnly() throws {
        XCTAssertEqual(try CommandParser.parse("scroll450")?.get().logVerb, "scroll")
        XCTAssertEqual(try CommandParser.parse("text secret")?.get().logVerb, "type")
        XCTAssertEqual(try CommandParser.parse("click right")?.get().logVerb, "rightclick")
        XCTAssertEqual(try CommandParser.parse("doubleclick")?.get().logVerb, "doubleclick")
        XCTAssertNil(try CommandParser.parse("secret argument")?.get().logVerb)
    }

    func testDebugKeepsRawCommand() throws {
        let data = try TaskLog.encode("command", elapsed: 0, level: .debug, metrics: .init(step: 1), debug: ["line": "type secret"], command: .type("secret"))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(fields["line"] as? String, "type secret")
        XCTAssertEqual(fields["step"] as? Int, 1)
    }

    func testTaskFoldersAreUnique() {
        XCTAssertNotEqual(TaskLog(task: "a", level: .off).folder, TaskLog(task: "b", level: .off).folder)
    }
}

final class CommandLinesTests: XCTestCase {
    func testCommandBoundaries() {
        var lines = LineBuffer()
        XCTAssertEqual(lines.feed("url wikipedia.org\npress return\n"), ["url wikipedia.org", "press return"])
        XCTAssertEqual(lines.feed("press left\npress up\n"), ["press left", "press up"])
        // Only actual line breaks delimit commands. Decode an escaped newline
        // inside a type command after the line has been isolated.
        let batch = lines.feed("type a\\nb\npress return\n")
        XCTAssertEqual(batch, ["type a\\nb", "press return"])
        XCTAssertEqual(try? CommandParser.parse(batch.first ?? "")?.get(), .type("a\nb"))
        XCTAssertEqual(lines.feed("url wikipedia.org\\npress return\n"), ["url wikipedia.org\\npress return"])
        XCTAssertNil(lines.finish())
    }
}
