import AppKit
import ApplicationServices
@testable import DiveKit

// See run.sh. The colour of a page tells whether a picture shows it.

let what = CommandLine.arguments[1], out = URL(fileURLWithPath: CommandLine.arguments[2])
setvbuf(stdout, nil, _IONBF, 0)
var failures = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "✓ \(name)" : "✗ \(name)")
    if !ok { failures += 1 }
}

enum Color { case green, red, magenta }

/// The share of a picture that has a page's colour, away from the menu bar and the Dock's icons.
func share(_ color: Color, _ image: CGImage) -> Double {
    let w = 160, h = 120
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let context = CGContext(
        data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    var n = 0
    let rows = h / 10..<h * 8 / 10
    for i in stride(from: rows.lowerBound * w * 4, to: rows.upperBound * w * 4, by: 4) {
        let r = px[i] > 190, g = px[i + 1] > 190, b = px[i + 2] > 190
        let low = (r ? 0 : Int(px[i])) + (g ? 0 : Int(px[i + 1])) + (b ? 0 : Int(px[i + 2]))
        guard low < 170 else { continue }
        switch color {
        case .green: n += g && !r && !b ? 1 : 0
        case .red: n += r && !g && !b ? 1 : 0
        case .magenta: n += r && b && !g ? 1 : 0
        }
    }
    return Double(n) / Double(w * rows.count)
}

func image(_ jpeg: Data) -> CGImage { NSBitmapImageRep(data: jpeg)!.cgImage! }

@discardableResult func sh(_ command: String) -> String {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: "/bin/bash")
    p.arguments = ["-c", command]
    p.standardOutput = pipe
    p.standardError = pipe
    try? p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

/// What is really on the screen, whatever Hover hides.
func screen(_ name: String) -> CGImage {
    let url = out.appendingPathComponent(name + ".png")
    sh("screencapture -x '\(url.path)'")
    return NSBitmapImageRep(data: try! Data(contentsOf: url))!.cgImage!
}

func seen(_ name: String) async -> CGImage? {
    do {
        let frame = try await ScreenCapture.capture(display: CGMainDisplayID(), maxWidth: 1120)
        try? frame.jpeg.write(to: out.appendingPathComponent(name + ".jpg"))
        return image(frame.jpeg)
    } catch {
        print("  capture: \(error.localizedDescription)")
        return nil
    }
}

func until(_ seconds: Double, _ done: () async -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if await done() { return true }
        try? await Task.sleep(nanoseconds: 200_000_000)
    }
    return false
}

func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }

@MainActor func browser(_ id: String, open: (String) -> Void, openPrivate: (String) async -> Void) async {
    Preferences.hiddenSites = ["hidden.test"]
    let center = CGPoint(x: CGDisplayBounds(CGMainDisplayID()).midX, y: CGDisplayBounds(CGMainDisplayID()).midY)
    let executor = Agent().executor
    func place() -> SensitivePlace? { HiddenWindows.sensitivePlace(in: NSRunningApplication.runningApplications(withBundleIdentifier: id).first) }
    func activate() { NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.activate() }

    open("http://open.test/")
    check(await until(40) { await seen("open").map { share(.green, $0) > 0.2 } ?? false }, "an ordinary page is seen")
    activate()
    check(await until(15) { HiddenWindows.front == nil && executor.unseen(at: center) == nil }, "and can be used")

    // The page changes under a live capture: no picture ever shows the hidden one.
    let stream = ScreenStream(display: CGMainDisplayID(), maxWidth: 1120)
    try? await stream.start()
    var leaks = 0, pictures = 0, last = 1.0
    func watch(_ seconds: Double, for color: Color) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let f = stream.frame() {
                pictures += 1
                let picture = image(f.jpeg)
                if share(color, picture) > 0.002 {
                    leaks += 1
                    try? f.jpeg.write(to: out.appendingPathComponent("leak-\(color)-\(leaks).jpg"))
                }
                last = share(.green, picture)
            }
            await pause(0.02)
        }
    }
    /// Whether the page gets on the real screen, however slow the Mac. Watched all along, and 3 s more.
    func appears(_ color: Color, _ name: String) async -> Bool {
        let end = Date().addingTimeInterval(40)
        while Date() < end {
            let real = Task.detached { share(color, screen(name)) > 0.2 }
            await watch(1, for: color)
            if await real.value { await watch(3, for: color); return true }
        }
        return false
    }
    open("http://hidden.test/")
    check(await appears(.red, "hidden-real"), "the hidden page is on the screen")
    check(leaks == 0 && pictures > 0, "no live picture shows it (\(leaks) of \(pictures))")
    check(last < 0.01, "its whole window is gone")
    check(await seen("hidden").map { share(.red, $0) == 0 } ?? false, "nor does a single screenshot")
    activate()
    check(await until(15) { HiddenWindows.front != nil }, "Holo is told: \(HiddenWindows.front ?? "-")")
    check(executor.unseen(at: center) != nil, "and cannot click there")
    check(await until(15) { place()?.name == "hidden.test" && place()?.isSite == true }, "Hover hands it over to the user: \(place()?.name ?? "-")")
    HiddenApps.bundleIDs.append("com.apple.dock")
    check(executor.unseen(at: CGPoint(x: center.x, y: CGDisplayBounds(CGMainDisplayID()).maxY - 40)) != nil, "nor on a hidden app")
    HiddenApps.bundleIDs.removeLast()
    check(Agent.frontWindowTitle() == nil, "or read the title")

    // The address bar no longer says which page is open.
    leaks = 0
    pictures = 0
    press(37, .maskCommand)  // ⌘L
    _ = await until(15) { FieldText.focusedValue() != nil }
    await pause(0.5)
    for key: CGKeyCode in [3, 31, 31] { press(key) }  // foo
    await watch(3, for: .red)
    check(await until(15) { FieldText.focusedValue()?.hasPrefix("foo") == true }, "the user types in the address bar")
    check(leaks == 0 && pictures > 0, "no live picture shows the page behind (\(leaks) of \(pictures))")
    press(53)  // escape

    open("http://open.test/again")
    check(await until(40) { stream.frame().map { share(.green, image($0.jpeg)) > 0.2 } ?? false }, "the window comes back with the next page")
    check(await until(15) { place() == nil }, "and Hover goes on")

    // An address opened as Hover does, in a new tab. Chrome draws the page before it says which one it is.
    leaks = 0
    pictures = 0
    activate()
    press(17, .maskCommand)  // ⌘T
    _ = await until(15) { FieldText.focusedValue() == "" }
    await pause(0.12)
    press(37, .maskCommand)  // ⌘L
    await pause(0.15)
    for key: CGKeyCode in [4, 17, 17, 35] { press(key) }  // http, without which Safari searches for a name in .test
    press(41, .maskShift)  // :
    for key: CGKeyCode in [44, 44, 4, 34, 2, 2, 14, 45, 47, 17, 14, 1, 17, 44, 1, 37, 31, 13] { press(key) }  // //hidden.test/slow
    _ = await until(15) { FieldText.focusedValue()?.contains("hidden.test/slow") == true }
    await pause(0.5)  // Safari can lose a Return that comes while its suggestions open
    // On the CI Macs, Safari can leave its start page under an address typed in the same tab: ⌘⇧Return opens the address in one more.
    press(36, id == "com.apple.Safari" ? [.maskCommand, .maskShift] : [])
    let late = Task { @MainActor in
        let start = ProcessInfo.processInfo.systemUptime
        return await until(40) { place()?.name == "hidden.test" } ? ProcessInfo.processInfo.systemUptime - start : nil
    }
    check(await appears(.red, "typed-real"), "a hidden page opened in a new tab is on the screen")
    check(leaks == 0 && pictures > 0, "no live picture shows it, even while it loads (\(leaks) of \(pictures))")
    let after = await late.value
    check(after != nil, "Hover hands it over to the user (after \(after.map { String(format: "%.1f s", $0) } ?? "-"))")
    open("http://open.test/last")
    check(await until(40) { stream.frame().map { share(.green, image($0.jpeg)) > 0.2 } ?? false && place() == nil }, "and goes on with the next page")

    leaks = 0
    pictures = 0
    await openPrivate("http://open.test/private")
    check(await appears(.magenta, "private-real"), "a private window is on the screen")
    check(leaks == 0 && pictures > 0, "no live picture shows it (\(leaks) of \(pictures))")
    check(await seen("private").map { share(.magenta, $0) == 0 } ?? false, "nor does a single screenshot")
    check(HiddenWindows.look().hidden.count < HiddenWindows.look().browsers.count, "the ordinary window beside it is still seen")

    var times: [Double] = []
    for _ in 0..<40 {
        let t = ProcessInfo.processInfo.systemUptime
        _ = HiddenWindows.look()
        times.append((ProcessInfo.processInfo.systemUptime - t) * 1000)
    }
    times.sort()
    print(String(format: "  one check: median %.1f ms, slowest %.1f ms", times[20], times[39]))
    stream.stop()
}

func press(_ key: CGKeyCode, _ flags: CGEventFlags = []) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
    }
}

/// The menu item with this shortcut, whatever the language.
func menu(_ id: String, key: String, modifiers: Int) {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first,
        let bar = AXRead.node(AXUIElementCreateApplication(app.processIdentifier), kAXMenuBarAttribute)
    else { return }
    func children(_ e: AXUIElement) -> [AXUIElement] { AXRead.attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    for item in children(bar).flatMap(children).flatMap(children)
    where AXRead.string(item, kAXMenuItemCmdCharAttribute) == key && AXRead.attr(item, kAXMenuItemCmdModifiersAttribute) as? Int == modifiers {
        AXUIElementPerformAction(item, kAXPressAction as CFString)
        return
    }
}

@MainActor func notifications() async {
    sh("launchctl enable gui/$(id -u)/com.apple.notificationcenterui.agent")
    sh("launchctl load -w /System/Library/LaunchAgents/com.apple.notificationcenterui.plist")
    let running = { NSRunningApplication.runningApplications(withBundleIdentifier: HiddenApps.notifications).first }
    check(await until(10) { running() != nil }, "Notification Center runs")
    await pause(2)
    sh("osascript -e 'display notification \"4321 is your code\" with title \"Bank\"'")
    await pause(1.5)
    _ = screen("notification-real")
    Preferences.hideNotifications = false
    let shown = try? await ScreenCapture.capture(display: CGMainDisplayID(), maxWidth: 1120)
    Preferences.hideNotifications = true
    let masked = try? await ScreenCapture.capture(display: CGMainDisplayID(), maxWidth: 1120)
    try? shown?.jpeg.write(to: out.appendingPathComponent("notification-shown.jpg"))
    try? masked?.jpeg.write(to: out.appendingPathComponent("notification-masked.jpg"))
    guard let shown, let masked else { check(false, "two pictures"); return }
    let change = FrameDiff.change(shown, masked, region: CGRect(x: 0, y: 0, width: 1000, height: 1000)) ?? 0
    check(change > 0.5, "what Notification Center draws is masked (change \(change))")
    // Its window covers the whole screen while a notification shows: the rest must stay usable.
    let bounds = CGDisplayBounds(CGMainDisplayID())
    let covers = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).contains {
        $0[kCGWindowOwnerPID as String] as? pid_t == running()?.processIdentifier && $0[kCGWindowLayer as String] as? Int ?? 0 > 0
    }
    print("  its full-screen window is up: \(covers)")
    check(Agent().executor.unseen(at: CGPoint(x: bounds.midX, y: bounds.maxY - 150)) == nil, "the rest of the screen can be clicked")
}

switch what {
case "safari":
    await browser(
        "com.apple.Safari", open: { sh("open -a Safari '\($0)'") },
        openPrivate: { url in
            menu("com.apple.Safari", key: "N", modifiers: 1)
            _ = await until(20) { !HiddenWindows.look().hidden.isEmpty }  // before it, the address would open in the ordinary window
            await pause(1)
            sh("open -a Safari '\(url)'")
        })
case "chrome":
    let app = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
    let run = "nohup '\(app)' --no-first-run --no-default-browser-check --user-data-dir=/tmp/hidden-chrome"
    await browser(
        "com.google.Chrome", open: { sh("\(run) '\($0)' >/dev/null 2>&1 &") }, openPrivate: { sh("\(run) --incognito '\($0)' >/dev/null 2>&1 &") })
case "firefox":
    // Without the welcome screen of a new profile, which covers the page, or the question about the default browser, which takes the keys.
    let settings = [
        "termsofuse.bypassNotification": true, "browser.preonboarding.enabled": false, "browser.aboutwelcome.enabled": false,
        "datareporting.policy.dataSubmissionEnabled": false, "browser.shell.checkDefaultBrowser": false,
    ].map { "user_pref(\"\($0.key)\", \($0.value));" }.joined(separator: "\n")
    let profile = URL(fileURLWithPath: "/tmp/hidden-firefox")
    try? FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
    try? settings.write(to: profile.appendingPathComponent("user.js"), atomically: true, encoding: .utf8)
    let run = "nohup /Applications/Firefox.app/Contents/MacOS/firefox -profile \(profile.path)"
    await browser(
        "org.mozilla.firefox", open: { sh("\(run) '\($0)' >/dev/null 2>&1 &") }, openPrivate: { sh("\(run) --private-window '\($0)' >/dev/null 2>&1 &") })
case "guardrails":
    await questionDrop()
    await guardrails()
default: await notifications()
}
print(failures == 0 ? "✓ all passed" : "✗ \(failures) failed")
exit(failures == 0 ? 0 : 1)
