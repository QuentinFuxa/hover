import AppKit
import WebKit

// A test app for background mode: one window with a web view on a trap page (bench/night/traps), placed
// BEHIND the user's windows and never activated, so a run does not cover what the user is doing.
// It writes the page's own check (window.__check()) to --status every 200 ms.
//
//   Fixture --page bench/night/traps/animated-dialog.html --status /tmp/s.json [--front] [--frame x,y,w,h]

final class Delegate: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    var window: NSWindow!
    var web: WKWebView!
    var status: URL?
    var front = false

    func applicationDidFinishLaunching(_ note: Notification) {
        let args = CommandLine.arguments
        func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        front = args.contains("--front")
        status = value("--status").map { URL(fileURLWithPath: $0) }
        var rect = NSRect(x: 120, y: 120, width: 1100, height: 720)
        if let f = value("--frame")?.split(separator: ",").compactMap({ Double($0) }), f.count == 4 {
            rect = NSRect(x: f[0], y: f[1], width: f[2], height: f[3])
        }
        window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Hover Fixture"
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]  // still captured when the user changes Space
        let config = WKWebViewConfiguration()
        web = WKWebView(frame: window.contentView!.bounds, configuration: config)
        web.autoresizingMask = [.width, .height]
        web.navigationDelegate = self
        window.contentView!.addSubview(web)
        if let page = value("--page") {
            let url = URL(fileURLWithPath: (page as NSString).expandingTildeInPath)
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        if front { window.makeKeyAndOrderFront(nil); NSApp.activate() } else { window.orderBack(nil) }
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.report() }
        print("pid \(ProcessInfo.processInfo.processIdentifier) window \(window.windowNumber)")
        fflush(stdout)
    }

    func report() {
        guard let status else { return }
        web.evaluateJavaScript("JSON.stringify(window.__check ? window.__check() : {})") { result, _ in
            let text = (result as? String) ?? "{}"
            let frame = self.window.frame
            let screen = self.window.screen?.frame.height ?? NSScreen.screens[0].frame.height
            // Window frame in global top-left points, for the harness.
            let line =
                "{\"check\":\(text),\"window\":[\(frame.minX),\(screen - frame.maxY),\(frame.width),\(frame.height)],\"occlusion\":\(self.window.occlusionState.contains(.visible) ? "\"visible\"" : "\"hidden\"")}"
            try? line.write(to: status, atomically: true, encoding: .utf8)
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(CommandLine.arguments.contains("--front") ? .regular : .accessory)
let delegate = Delegate()
app.delegate = delegate
app.run()
