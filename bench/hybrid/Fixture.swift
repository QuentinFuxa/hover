import AppKit

// Isolated native window. It never requests focus or receives physical input.
@MainActor final class Fixture: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var field: NSTextField!
    var toggle: NSButton!
    var button: NSButton!
    var other: NSButton!
    var trial = 0
    var count = 0
    var tick = 0
    let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 520, height: 265),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Hover test · isolated window"
        window.isReleasedWhenClosed = false
        let box = window.contentView!
        field = NSTextField(frame: NSRect(x: 24, y: 190, width: 360, height: 30))
        field.placeholderString = "Notebook title"
        field.setAccessibilityLabel("Notebook title")
        box.addSubview(field)
        let secret = NSSecureTextField(frame: NSRect(x: 24, y: 140, width: 360, height: 30))
        secret.placeholderString = "Private entry"
        secret.stringValue = "NEVER_EXPORT_ME"
        box.addSubview(secret)
        toggle = NSButton(checkboxWithTitle: "Show labels", target: nil, action: nil)
        toggle.frame = NSRect(x: 24, y: 85, width: 160, height: 32)
        box.addSubview(toggle)
        button = NSButton(title: "Next chapter", target: self, action: #selector(clicked))
        button.frame = NSRect(x: 24, y: 25, width: 160, height: 32)
        box.addSubview(button)
        for i in 0..<2 {
            let b = NSButton(title: "Duplicate", target: self, action: #selector(clicked))
            b.frame = NSRect(x: 190 + 155 * i, y: 25, width: 145, height: 32)
            box.addSubview(b)
        }
        other = NSButton(checkboxWithTitle: "Show page numbers", target: nil, action: nil)
        other.frame = NSRect(x: 210, y: 85, width: 220, height: 32)
        box.addSubview(other)
        window.orderBack(nil)
        Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        check()
    }
    @objc func clicked() { count += 1; button.title = "Chapter \(count + 1)" }
    func check() {
        tick += 1
        let flag = root.appendingPathComponent("action")
        if let command = try? String(contentsOf: flag, encoding: .utf8) {
            defer { try? FileManager.default.removeItem(at: flag) }
            switch command {
            case "present":
                window.level = .floating
                window.orderFrontRegardless()
            case "back":
                window.level = .normal
                window.orderBack(nil)
            case "reset":
                trial += 1
                field.stringValue = "Before \(trial)"
                toggle.state = trial.isMultiple(of: 2) ? .on : .off
                button.frame = NSRect(x: 24, y: 25, width: 160, height: 32)
                button.title = "Trial \(trial)"
                button.isEnabled = true
                button.setAccessibilityIdentifier("original")
            case "steady": break
            case "rounding": button.frame.origin.x += 1
            case "resize": button.frame.size.width -= 10
            case "identifier": button.setAccessibilityIdentifier("replacement")
            case "toggle": toggle.state = toggle.state == .on ? .off : .on
            case "duplicateToggle": other.title = toggle.title; other.state = .off; toggle.state = .on
            case "restore": other.title = "Show page numbers"; toggle.state = .off
            case "move": button.frame.origin.x += 8
            case "rename": button.title = "Other action"
            case "disable": button.isEnabled = false
            case "edit": field.stringValue = "A human edit"
            case "close": window.close()
            case "exit": NSApp.terminate(nil)
            default: break
            }
        }
        if tick > 4800 { NSApp.terminate(nil) }
        let data = try! JSONSerialization.data(
            withJSONObject: [
                "presses": count, "title": field.stringValue,
                "labels": toggle.state == .on, "active": NSApp.isActive, "pid": ProcessInfo.processInfo.processIdentifier,
            ] as [String: Any])
        try? data.write(to: root.appendingPathComponent("status.json"), options: .atomic)
    }
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let fixture = MainActor.assumeIsolated { Fixture() }
app.delegate = fixture
app.run()
