import AppKit
import DiveKit

extension AppDelegate {
    func addWindowControls(to menu: NSMenu) {
        menu.addItem(withTitle: "Background Task…", action: #selector(backgroundDialog), keyEquivalent: "").target = self
        menu.addItem(withTitle: "App Preferences…", action: #selector(preferenceDialog), keyEquivalent: "").target = self
    }

    /// What no screenshot shows: a click makes it visible again. Of the apps, those on this Mac.
    func hiddenMenu() -> NSMenu {
        let menu = NSMenu()
        for (title, action, on) in [
            ("Private Browser Windows", #selector(togglePrivateWindows), Preferences.hidePrivateWindows),
            ("Notifications and Widgets", #selector(toggleNotifications), Preferences.hideNotifications),
        ] {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.state = on ? .on : .off
            item.target = self
        }
        let sites = NSMenu()
        for site in HiddenSites.list.sorted() {
            let item = sites.addItem(withTitle: site, action: #selector(showHiddenSite(_:)), keyEquivalent: "")
            item.state = .on
            item.target = self
        }
        sites.addItem(.separator())
        sites.addItem(withTitle: "Hide Another Website…", action: #selector(hideSite), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Websites", action: nil, keyEquivalent: "").submenu = sites
        menu.addItem(.separator())
        for id in HiddenApps.bundleIDs {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { continue }
            let item = menu.addItem(withTitle: FileManager.default.displayName(atPath: url.path), action: #selector(showHiddenApp(_:)), keyEquivalent: "")
            item.representedObject = id
            item.state = .on
            item.target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Hide Another App…", action: #selector(hideApp), keyEquivalent: "").target = self
        return menu
    }

    @objc func togglePrivateWindows() {
        Preferences.hidePrivateWindows.toggle()
        buildMenu()
    }

    @objc func toggleNotifications() {
        Preferences.hideNotifications.toggle()
        buildMenu()
    }

    @objc func showHiddenSite(_ sender: NSMenuItem) {
        HiddenSites.list.removeAll { $0 == sender.title }
        buildMenu()
        orb.say("Holo can see \(sender.title)", quiet: true, hold: 3)
    }

    @objc func hideSite() {
        let dialog = NSAlert()
        dialog.messageText = "Hide a website from Holo"
        dialog.informativeText = "While one of its pages is open, Holo cannot see or use that browser window."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "mybank.com"
        dialog.accessoryView = field
        dialog.addButton(withTitle: "Hide")
        dialog.addButton(withTitle: "Cancel")
        dialog.window.initialFirstResponder = field
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        guard var site = HiddenSites.host(of: field.stringValue) else { notice("This is not a website address."); return }
        if site.hasPrefix("www.") { site.removeFirst(4) }
        if !HiddenSites.list.contains(site) { HiddenSites.list.append(site) }
        buildMenu()
        orb.say("Hidden from Holo: \(site)", quiet: true, hold: 3)
    }

    @objc func showHiddenApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        HiddenApps.bundleIDs.removeAll { $0 == id }
        buildMenu()
        orb.say("Holo can see \(sender.title)", quiet: true, hold: 3)
    }

    @objc func hideApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.message = "Choose an app Holo must never see. Its windows are left out of every screenshot."
        panel.prompt = "Hide from Holo"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let id = Bundle(url: url)?.bundleIdentifier else { notice("This app has no identifier, so it cannot be hidden."); return }
        if !HiddenApps.hides(id) { HiddenApps.bundleIDs.append(id) }
        buildMenu()
        orb.say("Hidden from Holo: \(FileManager.default.displayName(atPath: url.path))", quiet: true, hold: 3)
    }

    private func appPicker(_ title: String, message: String) -> NSRunningApplication? {
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0 != .current && !$0.isTerminated && $0.bundleIdentifier != nil && !HiddenApps.hides($0.bundleIdentifier)
        }.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
        guard !apps.isEmpty else { return nil }
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = message
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 390, height: 28))
        for app in apps {
            popup.menu?.addItem(withTitle: "\(app.localizedName ?? "App") · \(app.processIdentifier)", action: nil, keyEquivalent: "")
        }
        dialog.accessoryView = popup
        dialog.addButton(withTitle: "Continue")
        dialog.addButton(withTitle: "Cancel")
        guard dialog.runModal() == .alertFirstButtonReturn, apps.indices.contains(popup.indexOfSelectedItem) else { return nil }
        return apps[popup.indexOfSelectedItem]
    }

    private func notice(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Hover"
        alert.informativeText = message
        alert.runModal()
    }

    @objc func preferenceDialog() {
        guard let app = appPicker("App preferences", message: "Choose a running app to edit its optional writing preferences."),
            let bundle = app.bundleIdentifier
        else { return }
        let storage = AppPreferences()
        let dialog = NSAlert()
        dialog.messageText = app.localizedName ?? bundle
        dialog.informativeText =
            "Saved on this Mac and sent with model requests for this app. Use up to 500 characters. Leave out secrets and private information. Clear the field to forget this preference."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 400, height: 80))
        field.stringValue = storage.note(for: bundle) ?? ""
        field.placeholderString = "For example, use short bullet points."
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        dialog.accessoryView = field
        dialog.window.initialFirstResponder = field
        dialog.addButton(withTitle: "Save")
        dialog.addButton(withTitle: "Cancel")
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        do { try storage.set(field.stringValue, for: bundle) } catch { notice(String(describing: error)) }
    }

    @objc func backgroundDialog() {
        guard termsAccepted() else { return }
        guard !agent.running else { notice("Finish the current task before starting a background task."); return }
        guard AXIsProcessTrusted() else { notice("Enable Accessibility for Hover to read window controls."); return }
        guard let app = appPicker("Background task", message: "Choose an app with an open, unminimized window. Hover will list its windows locally.") else {
            return
        }
        Task { @MainActor in
            let windows = await BackgroundWindow.choices(for: app)
            guard !windows.isEmpty else { notice("No accessible window found. Check the app and its windows."); return }
            let dialog = NSAlert()
            dialog.messageText = "Work in \(app.localizedName ?? "one window")"
            dialog.informativeText =
                "Only the selected window’s control labels and toggle states go to the model with your request and preferences. No screenshots. Review each action before it runs. The task stops if you switch to this app."
            let box = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 144))
            let selector = NSPopUpButton(frame: NSRect(x: 0, y: 114, width: 420, height: 28))
            for (i, w) in windows.enumerated() {
                selector.addItem(withTitle: "\(i+1) · \(w.name.isEmpty ? "Untitled window" : w.name)")
            }
            let text = NSTextField(frame: NSRect(x: 0, y: 40, width: 420, height: 62))
            text.placeholderString = "What should Hover do in this window?"
            text.cell?.wraps = true
            text.cell?.isScrollable = false
            let auto = NSButton(checkboxWithTitle: "Allow clearly named checkboxes without review", target: nil, action: nil)
            auto.frame = NSRect(x: 0, y: 2, width: 420, height: 26)
            auto.state = .off
            [selector, text, auto].forEach { box.addSubview($0) }
            dialog.addButton(withTitle: "Start")
            dialog.addButton(withTitle: "Cancel")
            dialog.accessoryView = box
            dialog.window.initialFirstResponder = text
            guard dialog.runModal() == .alertFirstButtonReturn, windows.indices.contains(selector.indexOfSelectedItem),
                !self.agent.running
            else { return }
            self.agent.runInWindow(windows[selector.indexOfSelectedItem], request: text.stringValue, autoToggle: auto.state == .on)
        }
    }
}

/// Never takes the keyboard: the keys Hover presses for a task would go to it instead of the user's app.
private final class QuietPanel: NSPanel {
    override var canBecomeKey: Bool { false }
}

/// Show the exact proposed edit without activating Hover or stealing
/// keyboard focus. A timeout, cancellation or dismissal never accepts.
@MainActor final class WindowReview: NSObject {
    private var decision: Bool?
    @objc private func accept() { decision = true }
    @objc private func decline() { decision = false }

    func ask(_ message: String, title: String = "Review background action", accept yes: String = "Run once") async -> Bool {
        guard !Task.isCancelled, let screen = NSScreen.main else { return false }
        let panel = QuietPanel(
            contentRect: NSRect(x: 0, y: 0, width: 406, height: 216),
            styleMask: [.nonactivatingPanel, .titled], backing: .buffered, defer: false)
        panel.title = "Hover · " + Phrases.shown(title)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let space = screen.visibleFrame
        panel.setFrameTopLeftPoint(NSPoint(x: space.maxX - panel.frame.width - 18, y: space.maxY - 18))
        let scroll = NSScrollView(frame: NSRect(x: 16, y: 60, width: 374, height: 140))
        scroll.hasVerticalScroller = true
        let content = NSTextView(frame: NSRect(x: 0, y: 0, width: 350, height: 140))
        content.isEditable = false
        content.isVerticallyResizable = true
        content.font = .systemFont(ofSize: 14)
        content.string = message
        content.textContainer?.widthTracksTextView = true
        scroll.documentView = content
        panel.contentView?.addSubview(scroll)
        for (i, title) in ["Cancel", yes].enumerated() {
            let button = NSButton(title: Phrases.shown(title), target: self, action: i == 0 ? #selector(decline) : #selector(accept))
            button.frame = NSRect(x: 150 + i * 120, y: 14, width: 116, height: 32)
            panel.contentView?.addSubview(button)
        }
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        for _ in 0..<1200 {
            if Task.isCancelled || !panel.isVisible { return false }
            if let decision { return decision }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }
}
