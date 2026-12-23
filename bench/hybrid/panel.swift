import AppKit
import DiveKit

// Compile the actual menu and panel code in isolation. No agent can be created here.
@MainActor final class AppDelegate: NSObject {
    var agent: Agent { fatalError("Review tests cannot start the agent") }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    for action in ["Cancel", "Run once", "Cancel task", "Dismiss"] {
        let prompt = "Hover · Local test with no real actions"
        let pending = Task { @MainActor in await WindowReview().ask(prompt) }
        try? await Task.sleep(nanoseconds: 40_000_000)
        guard let panel = app.windows.compactMap({ $0 as? NSPanel }).first(where: { $0.isVisible && $0.title.contains("Review background action") }),
            let views = panel.contentView?.subviews, panel.styleMask.contains(.nonactivatingPanel),
            let scroll = views.compactMap({ $0 as? NSScrollView }).first,
            let text = scroll.documentView as? NSTextView, text.string == prompt,
            NSWorkspace.shared.frontmostApplication?.processIdentifier == front
        else { print("FAIL focus or review content"); exit(1) }
        if action == "Cancel task" {
            pending.cancel()
        } else if action == "Dismiss" {
            panel.orderOut(nil)
        } else if let button = views.compactMap({ $0 as? NSButton }).first(where: { $0.title == action }) {
            button.performClick(nil)
        } else {
            print("FAIL missing button"); exit(1)
        }
        let result = await pending.value
        guard result == (action == "Run once"), !panel.isVisible else { print("FAIL", action, result); exit(1) }
        print("ok", action, result)
    }
    exit(0)
}
app.run()
