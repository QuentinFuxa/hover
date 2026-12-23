import AppKit
import ScreenCaptureKit

/// Apps whose windows no model ever sees: left out of every screenshot. Password managers by default; the user edits
/// the list in the menu (Hidden from Holo) or with `defaults write io.holodive.agent hiddenApps -array BUNDLE_ID …`.
public enum HiddenApps {
    static let passwordManagers = [
        "com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "com.agilebits.onepassword7",
        "com.bitwarden.desktop", "com.lastpass.LastPass", "com.lastpass.lastpassmacdesktop", "org.keepassxc.keepassxc",
        "com.hicknhacksoftware.MacPass", "com.keepersecurity.passwordmanager", "me.proton.pass.electron",
        "in.sinew.Enpass-Desktop", "com.nordsec.nordpass",
    ]

    public static var bundleIDs: [String] {
        get { Preferences.hiddenApps ?? passwordManagers }
        set { Preferences.hiddenApps = newValue }
    }

    /// Draws the notifications, and the widgets on the desktop.
    static let notifications = "com.apple.notificationcenterui"

    private static var all: [String] { bundleIDs + (Preferences.hideNotifications ? [notifications] : []) }

    public static func hides(_ bundleID: String?) -> Bool { hides(bundleID, in: all) }

    static func hides(_ bundleID: String?, in list: [String]) -> Bool {
        guard let bundleID else { return false }
        return list.contains { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
    }

    /// Processes of the hidden apps that are running.
    static func running() -> Set<pid_t> {
        let list = all
        return Set(NSWorkspace.shared.runningApplications.filter { hides($0.bundleIdentifier, in: list) }.map(\.processIdentifier))
    }

    /// Whether one of these processes has a window on screen.
    static func onScreen(_ pids: Set<pid_t>) -> Bool {
        guard !pids.isEmpty else { return false }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { ($0[kCGWindowOwnerPID as String] as? Int32).map(pids.contains) == true }
    }

    /// The hidden apps and, unless asked otherwise, Hover itself.
    static func excluded(from content: SCShareableContent, own: Bool = true) -> [SCRunningApplication] {
        let list = all
        return content.applications.filter {
            hides($0.bundleIdentifier, in: list) || own && $0.processID == ProcessInfo.processInfo.processIdentifier
        }
    }
}
