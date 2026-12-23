import Foundation

/// The markdown models write in short answers: titles, lists, bold, italic, code and links.
/// It also reads an answer still being written: an open `**` already counts as bold, and a half-received mark waits.
public enum AnswerMarkdown {
    public struct Run: Equatable {
        public var text: String
        public var bold = false
        public var italic = false
        public var code = false
    }

    public struct Line: Equatable {
        public var runs: [Run]
        /// The bullet or the number, drawn before the text.
        public var marker: String?
        public var level = 0
        public var title = false
        /// Some space above it: a blank line, a rule or a title.
        public var gap = false
    }

    public static func lines(_ text: String, complete: Bool = true) -> [Line] {
        var lines: [Line] = []
        var gap = false, fenced = false
        let raw = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        for (i, row) in raw.enumerated() {
            let trimmed = row.trimmingCharacters(in: .whitespaces)
            // "-", "1." or "``" may be the start of a mark: wait for what follows.
            if !complete, i == raw.count - 1, trimmed.range(of: #"^([#*+>`_~-]+|\d{1,3}[.)]?)$"#, options: .regularExpression) != nil { break }
            if trimmed.hasPrefix("```") { fenced.toggle(); gap = true; continue }
            if trimmed.isEmpty { gap = true; continue }
            var line = Line(runs: [])
            if fenced {
                line.runs = [Run(text: row, code: true)]
            } else if trimmed.range(of: #"^([-*_])( ?\1){2,}$"#, options: .regularExpression) != nil {
                gap = true
                continue
            } else {
                var words = trimmed
                if let mark = words.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                    words.removeSubrange(mark)
                    line.title = true
                    gap = true
                } else if let mark = words.range(of: #"^([-*+•]|\d{1,3}[.)])\s+"#, options: .regularExpression) {
                    let sign = words[mark].trimmingCharacters(in: .whitespaces)
                    line.marker = sign.first?.isNumber == true ? sign : "•"
                    line.level = min(3, row.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2)
                    words.removeSubrange(mark)
                } else if let mark = words.range(of: #"^>\s*"#, options: .regularExpression) {
                    words.removeSubrange(mark)
                    line.level = 1
                }
                line.runs = runs(Array(words), complete: complete || i < raw.count - 1)
            }
            guard line.runs.contains(where: { !$0.text.isEmpty }) else { continue }
            line.gap = gap && !lines.isEmpty
            gap = false
            lines.append(line)
        }
        return lines
    }

    private static func runs(_ source: [Character], complete: Bool) -> [Run] {
        var s = source
        if !complete { while let last = s.last, "*_`\\".contains(last) { s.removeLast() } }
        var runs: [Run] = []
        var style = Run(text: "")
        func add(_ text: String, code: Bool = false) {
            var run = style
            run.text = text
            run.code = code
            if let last = runs.last, last.bold == run.bold, last.italic == run.italic, last.code == run.code {
                runs[runs.count - 1].text += text
            } else {
                runs.append(run)
            }
        }
        func blank(_ i: Int) -> Bool { !s.indices.contains(i) || s[i].isWhitespace }
        func word(_ i: Int) -> Bool { s.indices.contains(i) && (s[i].isLetter || s[i].isNumber) }
        func mark(_ i: Int, _ sign: Character, _ size: Int) -> Bool { i + size <= s.count && s[i..<i + size].allSatisfy { $0 == sign } }
        func closes(_ i: Int, _ sign: Character, _ size: Int) -> Bool {
            mark(i, sign, size) && !blank(i - 1) && (size == 2 && sign == "*" || !word(i + size))
        }
        func opens(_ i: Int, _ sign: Character, _ size: Int) -> Bool {
            guard mark(i, sign, size), !blank(i + size), size == 2 && sign == "*" || !word(i - 1) else { return false }
            return !complete || (i + size + 1..<max(i + size + 1, s.count)).contains { closes($0, sign, size) }
        }
        var i = 0
        while i < s.count {
            let c = s[i]
            if c == "\\", i + 1 < s.count, s[i + 1].isPunctuation || s[i + 1].isSymbol {
                add(String(s[i + 1]))
                i += 2
            } else if c == "`", let end = s[(i + 1)...].firstIndex(of: "`") ?? (complete ? nil : s.count), end > i + 1 {
                add(String(s[(i + 1)..<end]), code: true)
                i = end + 1
            } else if c == "[" {
                guard let label = s[i...].firstIndex(of: "]") else {
                    if !complete { break }
                    add("[")
                    i += 1
                    continue
                }
                if !complete, label + 1 == s.count { break }
                guard label + 1 < s.count, s[label + 1] == "(" else {
                    add("[")
                    i += 1
                    continue
                }
                guard let end = s[label...].firstIndex(of: ")") else {
                    if !complete { break }
                    add("[")
                    i += 1
                    continue
                }
                // The caption opens no link, so the address stays readable.
                let name = String(s[(i + 1)..<label]), address = String(s[(label + 2)..<end])
                add(name.isEmpty || name == address ? address : "\(name) (\(address))")
                i = end + 1
            } else if c == "*" || c == "_" {
                if style.bold ? closes(i, c, 2) : opens(i, c, 2) {
                    style.bold.toggle()
                    i += 2
                } else if style.italic ? closes(i, c, 1) : opens(i, c, 1) {
                    style.italic.toggle()
                    i += 1
                } else {
                    // Both signs at once: the second one of a literal "**" must not open italics.
                    let size = mark(i, c, 2) ? 2 : 1
                    add(String(repeating: c, count: size))
                    i += size
                }
            } else {
                add(String(c))
                i += 1
            }
        }
        return runs
    }
}
