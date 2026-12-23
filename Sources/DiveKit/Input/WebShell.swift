import AppKit

/// An app whose window is a web page of its own, told by what its bundle contains and not by a list of names. Its fields need
/// what those of a browser's page need: the page shown to Accessibility, and time to report the focus a click moved.
enum WebShell: Equatable {
    /// Slack, Notion, Linear: `AXManualAccessibility` shows their pages.
    case electron
    /// Chromium in an app of its own, like Spotify (Chromium Embedded Framework) or Teams (WebView2). It does not know that
    /// attribute; `AXEnhancedUserInterface` shows its pages.
    case embedded

    static func kind(of bundle: URL) -> WebShell? {
        func names(_ folder: String) -> [String] {
            (try? FileManager.default.contentsOfDirectory(atPath: bundle.appendingPathComponent("Contents/" + folder).path)) ?? []
        }
        let parts = names("Frameworks")
        if parts.contains("Electron Framework.framework") { return .electron }
        let chromium = parts.contains("Chromium Embedded Framework.framework") || parts.contains { $0.hasSuffix(" Helper (Renderer).app") }
        return chromium || names("Helpers").contains { $0.hasSuffix(" WebView.app") } ? .embedded : nil
    }

    nonisolated(unsafe) private static var known: [URL: WebShell?] = [:]
    private static let lock = NSLock()
    static func of(_ app: NSRunningApplication?) -> WebShell? {
        guard let bundle = app?.bundleURL else { return nil }
        if let seen = lock.withLock({ known[bundle] }) { return seen }
        let kind = kind(of: bundle)
        lock.withLock { known[bundle] = .some(kind) }
        return kind
    }
}
