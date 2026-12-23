import AppKit
import DiveKit

/// The tools Holo wrote: offered after a task that worked, then listed in the menu, where their code can be read.
extension AppDelegate {
    func offerToKeep(_ tool: MadeTool) {
        guard !ToolBox.tools.contains(tool) else { return }
        keepOffer?.cancel()  // one window at a time: the last tool made
        keepOffer = Task { @MainActor in
            let question = "\(tool.name): \(tool.description)\n\n\(tool.code)"
            guard await WindowReview().ask(question, title: "Keep this tool?", accept: "Keep") else { return }
            change { try ToolBox.keep(tool) }
        }
    }

    func madeToolsMenu() -> NSMenu {
        let menu = NSMenu()
        let on = menu.addItem(withTitle: "Let Hover Make Tools", action: #selector(toggleMadeTools), keyEquivalent: "")
        on.state = Preferences.makesTools ? .on : .off
        on.target = self
        let tools = ToolBox.tools
        if !tools.isEmpty { menu.addItem(.separator()) }
        for tool in tools {
            let one = NSMenu()
            for (title, action) in [("Show Code…", #selector(showMadeTool(_:))), ("Delete", #selector(deleteMadeTool(_:)))] {
                let item = one.addItem(withTitle: title, action: action, keyEquivalent: "")
                item.representedObject = tool.name
                item.target = self
            }
            menu.addItem(withTitle: tool.name, action: nil, keyEquivalent: "").submenu = one
        }
        return menu
    }

    @objc func toggleMadeTools() {
        Preferences.makesTools.toggle()
        agent.settings.makesTools = Preferences.makesTools
        buildMenu()
    }

    @objc func showMadeTool(_ sender: NSMenuItem) {
        guard let tool = ToolBox.tools.first(where: { $0.name == sender.representedObject as? String }) else { return }
        let alert = NSAlert()
        alert.messageText = tool.name
        alert.informativeText = tool.description
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 520, height: 300)
        if let text = scroll.documentView as? NSTextView {
            text.isEditable = false
            text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            text.string = tool.code
        }
        alert.accessoryView = scroll
        alert.runModal()
    }

    @objc func deleteMadeTool(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        change { try ToolBox.remove(name) }
    }

    private func change(_ body: () throws -> Void) {
        do { try body() } catch { NSAlert(error: error).runModal() }
        buildMenu()
    }
}
