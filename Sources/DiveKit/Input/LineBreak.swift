import AppKit
import ApplicationServices

/// The key that starts a new line inside typed text.
///
/// Where a message is written, Return sends it: typed with Return, a three-line message leaves as three, the first
/// before the last is even written. Shift+Return starts a new line there without sending, and does so in most other
/// fields too, so it is also the choice where the field is unknown. Return stays where Shift+Return means something
/// else: a document (it breaks the line but not the paragraph, and lists don't continue), notes, a mail, a code
/// editor, a terminal.
enum LineBreak: Equatable, Sendable {
    case full, soft

    enum Stroke: Equatable { case text(String), keys([String]) }

    private var keys: [String] { self == .full ? ["return"] : ["shift", "return"] }

    /// The text line by line, with this key between the lines. Pasted line endings (\r\n, \r, U+2028) count as line
    /// breaks: typed as characters, some fields take them for Return.
    func strokes(_ text: String) -> [Stroke] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
        return lines.enumerated().flatMap { index, line -> [Stroke] in
            (index > 0 ? [.keys(keys)] : []) + (line.isEmpty ? [] : [.text(line)])
        }
    }

    /// - Parameters:
    ///   - app: the bundle identifier.
    ///   - window: the window's title (in a browser, the page's).
    ///   - field: the names Accessibility gives the field: title, description, placeholder.
    static func kind(app: String?, window: String = "", field: [String] = []) -> LineBreak {
        let names = field.map(fold).joined(separator: " | ")
        if bodies.contains(where: names.contains) { return .full }
        if names.range(of: messages, options: .regularExpression) != nil { return .soft }
        if let app, writingApps.contains(where: app.hasPrefix) { return .full }
        let title = fold(window)
        return documents.contains(where: title.contains) ? .full : .soft
    }

    /// For the field that has the focus; `field` is nil when Accessibility shows none (some canvas editors).
    @MainActor static func kind(of field: AXUIElement?, app: String?) -> LineBreak {
        guard let field else { return kind(app: app, window: frontWindowTitle()) }
        let window = AXRead.node(field, kAXWindowAttribute).map { AXRead.string($0, kAXTitleAttribute) } ?? ""
        return kind(
            app: app, window: window,
            field: [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute].map { AXRead.string(field, $0) })
    }

    @MainActor private static func frontWindowTitle() -> String {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
            let window = AXRead.node(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute)
        else { return "" }
        return AXRead.string(window, kAXTitleAttribute)
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
    }

    /// Long texts whose name has a word of `messages`: Return never sends them.
    private static let bodies = ["message body", "corps du message", "commit", "document content", "contenu du document"]

    /// Where Return sends: a chat, a reply, a comment, a question to an assistant. These win over the app, because
    /// document and code editors have comment and chat fields too.
    private static let messages =
        #"\b(messages?|chat|reply|replies|comments?|ask|prompt|write to"#
        + #"|repondre|reponse|commentaires?|ecrire a|discussion|demander|posez)\b"#

    private static let writingApps = [
        // Terminals
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.", "net.kovidgoyal.kitty", "org.alacritty",
        "com.mitchellh.ghostty", "com.github.wez.wezterm", "co.zeit.hyper",
        // Code
        "com.apple.dt.Xcode", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.jetbrains.", "com.sublimetext.",
        "dev.zed.", "com.barebones.bbedit", "com.panic.Nova",
        // Notes and documents
        "com.apple.Notes", "com.apple.TextEdit", "com.apple.Stickies", "com.apple.iWork.", "com.microsoft.Word",
        "com.microsoft.Powerpoint", "com.microsoft.onenote.mac", "org.libreoffice.", "notion.id", "md.obsidian",
        "net.shinyfrog.bear", "com.lukilabs.lukiapp",
        // Mail
        "com.apple.mail", "com.microsoft.Outlook", "com.readdle.smartemail", "com.superhuman.",
    ]

    /// Editors in a browser, by the end of their page titles.
    private static let documents = [
        "- google docs", "- google slides", "- google sheets", "| notion", "- overleaf", ".docx", ".pptx", "- confluence",
    ]
}
