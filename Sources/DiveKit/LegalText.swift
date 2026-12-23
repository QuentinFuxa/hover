import Foundation

/// Reads the markdown of `Resources/Legal`: titles, paragraphs, lists and tables, each paragraph, item and row on its own line.
/// Bold and links stay as markdown inside the words.
public enum LegalText {
    public enum Block: Equatable {
        case title(String, level: Int)
        case paragraph(String)
        /// The bullet or the number, then the words.
        case item(String, marker: String)
        /// The first row names the columns.
        case table([[String]])
    }

    public static func blocks(_ markdown: String) -> [Block] {
        var blocks: [Block] = []
        var rows: [[String]] = []
        func endTable() {
            if !rows.isEmpty { blocks.append(.table(rows)) }
            rows = []
        }
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("|") {
                let cells = line.trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                if !cells.allSatisfy({ !$0.isEmpty && $0.allSatisfy { "-:".contains($0) } }) { rows.append(cells) }
                continue
            }
            endTable()
            if line.isEmpty { continue }
            if let mark = line.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                blocks.append(.title(String(line[mark.upperBound...]), level: line.prefix { $0 == "#" }.count))
            } else if let mark = line.range(of: #"^(-|\d{1,2}\.)\s+"#, options: .regularExpression) {
                blocks.append(.item(String(line[mark.upperBound...]), marker: line.hasPrefix("-") ? "•" : String(line.prefix { $0 != " " })))
            } else {
                blocks.append(.paragraph(line))
            }
        }
        endTable()
        return blocks
    }
}
