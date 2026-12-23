import Foundation
@testable import DiveKit

// MARK: the key between the lines of a typed text (no input events)
@MainActor func lineBreakChecks() async {
    let chrome = "com.google.Chrome"
    func expect(_ kind: LineBreak, _ what: String, app: String?, window: String = "", field: String...) {
        check(LineBreak.kind(app: app, window: window, field: field) == kind, "line break in \(what)")
    }
    // Return sends there: a chat, a reply, a comment, a question to an assistant.
    expect(.soft, "Slack", app: "com.tinyspeck.slackmacgap", window: "general - Acme - Slack", field: "Message to general")
    expect(.soft, "Messages", app: "com.apple.MobileSMS", field: "iMessage")
    expect(.soft, "WhatsApp, no name", app: "net.whatsapp.WhatsApp")
    expect(.soft, "a chat in a browser", app: chrome, window: "General - Team - Mattermost", field: "", "Write to General")
    expect(.soft, "a French chat in a browser", app: chrome, field: "Écrire à lucas.perrin")
    expect(.soft, "a thread", app: chrome, field: "Répondre au fil…")
    expect(.soft, "an assistant", app: chrome, field: "Ask anything")
    expect(.soft, "a comment in a document", app: chrome, window: "Plan - Google Docs", field: "Add a comment")
    expect(.soft, "a comment in Notion", app: "notion.id", field: "Add a comment…")
    expect(.soft, "the chat of a code editor", app: "com.microsoft.VSCode", field: "Chat input")
    // Return is a new line, or a new paragraph.
    expect(.full, "a mail in a browser", app: chrome, window: "Compose - Gmail", field: "Message Body")
    expect(.full, "a French mail in a browser", app: chrome, field: "Corps du message")
    expect(.full, "Mail", app: "com.apple.mail", field: "message body")
    expect(.full, "Notes", app: "com.apple.Notes", window: "Notes")
    expect(.full, "TextEdit", app: "com.apple.TextEdit", window: "Untitled")
    expect(.full, "Pages", app: "com.apple.iWork.Pages")
    expect(.full, "Google Docs", app: chrome, window: "Plan - Google Docs", field: "Document content")
    expect(.full, "Google Docs, no field shown", app: chrome, window: "Plan - Google Docs - Google Chrome")
    expect(.full, "a commit message", app: "com.microsoft.VSCode", field: "Message (⌘⏎ to commit on “main”)")
    expect(.full, "a code editor", app: "com.jetbrains.pycharm", window: "agent.py")
    expect(.full, "a terminal", app: "com.apple.Terminal", window: "zsh")
    // Unknown: the key that cannot send.
    expect(.soft, "an unknown field of a page", app: chrome, window: "Contact us", field: "Details")
    expect(.soft, "an unknown app", app: "com.example.app")
    expect(.soft, "no app", app: nil)

    let list = "Late cards:\n- one\n\n- two"
    check(
        LineBreak.soft.strokes(list) == [
            .text("Late cards:"), .keys(["shift", "return"]), .text("- one"), .keys(["shift", "return"]), .keys(["shift", "return"]),
            .text("- two"),
        ], "a chat message stays one message, empty lines included")
    check(
        LineBreak.full.strokes("a\nb") == [.text("a"), .keys(["return"]), .text("b")], "Return between the lines of a document")
    check(LineBreak.soft.strokes("one line") == [.text("one line")] && LineBreak.soft.strokes("").isEmpty, "no key without a line break")
    check(
        LineBreak.soft.strokes("a\r\nb\rc\u{2028}d").filter { $0 == .keys(["shift", "return"]) }.count == 3
            && !LineBreak.soft.strokes("a\r\nb\rc").contains { if case .text(let t) = $0 { t.contains("\r") } else { false } },
        "pasted line endings are line breaks, never characters")

    // Sending is a step of its own: once, after the whole text, and only when asked.
    func lines(_ submit: Bool) -> [String] {
        HoloTools.translate(name: "write", args: ["text": "a\nb", "submit": submit]).lines
    }
    check(lines(true).filter { $0 == "press return" }.count == 1 && lines(true).last == "press return", "submit sends once, at the end")
    check(!lines(false).contains("press return"), "nothing is sent unless asked")
}
