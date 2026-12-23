import AppKit
import DiveKit

extension AppDelegate {
    @objc func uninstallHover() {
        let app = Bundle.main.bundleURL
        // Without a bundle identifier, tccutil would reset the permissions of every app.
        guard app.pathExtension == "app", let bundle = Bundle.main.bundleIdentifier, !bundle.isEmpty else { return }
        let dialog = NSAlert()
        dialog.alertStyle = .warning
        dialog.messageText = "Uninstall Hover?"
        dialog.informativeText =
            "This deletes your keys, settings, app preferences, logs and the voice model from this Mac, removes Hover’s permissions and moves the app to the Trash. The deleted data can’t be recovered.\n\nYour H account stays. To revoke the key Hover used, go to platform.hcompany.ai."
        let uninstall = dialog.addButton(withTitle: "Uninstall")
        uninstall.hasDestructiveAction = true
        uninstall.keyEquivalent = ""  // Return must not delete everything
        dialog.addButton(withTitle: "Cancel")
        guard dialog.runModal() == .alertFirstButtonReturn else { return }

        stopTask()
        var left = Uninstall.erase(bundle: bundle)
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "All", bundle]
        if (try? reset.run()) != nil { reset.waitUntilExit() }
        do { try FileManager.default.trashItem(at: app, resultingItemURL: nil) } catch { left.append(app) }
        if !left.isEmpty {
            let rest = NSAlert()
            rest.messageText = "Some of Hover is still on this Mac"
            rest.informativeText = "Move these to the Trash yourself:\n\n" + left.map(\.path).joined(separator: "\n")
            rest.runModal()
        }
        // Not `terminate`: AppKit saves settings as the app quits.
        SystemCursor.hidden = false
        exit(0)
    }
}
