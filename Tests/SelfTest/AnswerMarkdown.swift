@testable import DiveKit

/// Answers are shown formatted, also while they are being written.
func answerMarkdownChecks() {
    typealias Line = AnswerMarkdown.Line
    typealias Run = AnswerMarkdown.Run
    func plain(_ text: String, complete: Bool = true) -> [String] {
        AnswerMarkdown.lines(text, complete: complete).map { $0.runs.map(\.text).joined() }
    }
    let answer = "Here:\n\n**Apps & web**\n- Open *Slack*\n  - a channel\n2. Run `ls -a`\n\n## Next\nDone."
    check(
        AnswerMarkdown.lines(answer) == [
            Line(runs: [Run(text: "Here:")]),
            Line(runs: [Run(text: "Apps & web", bold: true)], gap: true),
            Line(runs: [Run(text: "Open "), Run(text: "Slack", italic: true)], marker: "•"),
            Line(runs: [Run(text: "a channel")], marker: "•", level: 1),
            Line(runs: [Run(text: "Run "), Run(text: "ls -a", code: true)], marker: "2."),
            Line(runs: [Run(text: "Next")], title: true, gap: true),
            Line(runs: [Run(text: "Done.")]),
        ], "titles, lists, bold, italic and code")
    for text in ["5 * 3 * 2 = 30", "snake_case_name", "2 ** 3", "a* note", "-5 degrees", "[1] is a source", "3.5 km", "**open"] {
        check(plain(text) == [text], "no mark in: \(text)")
    }
    check(plain("```sh\nls *.txt\n```") == ["ls *.txt"], "a code block keeps its signs")
    check(plain("See [the page](https://a.co/b).") == ["See the page (https://a.co/b)."], "a link keeps its address")
    check(plain(#"1 \* 2"#) == ["1 * 2"], "an escaped sign")
    check(AnswerMarkdown.lines("**Appl", complete: false) == [Line(runs: [Run(text: "Appl", bold: true)])], "bold before its end arrives")
    check(plain("Hi\n-", complete: false) == ["Hi"] && plain("Hi\n**", complete: false) == ["Hi"], "a half-received mark waits")
    check(plain("See [the pa", complete: false) == ["See "] && plain("See [the page](htt", complete: false) == ["See "], "so does a link")
    // Whatever the cut, the marks never flash on screen.
    let flashes = (1..<answer.count).contains { cut in
        plain(String(answer.prefix(cut)), complete: false).contains { $0.contains("*") || $0.contains("`") || $0.contains("#") }
    }
    check(!flashes, "no mark shows while the answer is written")
}
