import AppKit
import CoreText
import DiveKit

/// A formatted answer, laid out once. Written word by word, or shown whole.
final class AnswerPage: NSView {
    static let line: CGFloat = 20
    private static let gap: CGFloat = 8, indent: CGFloat = 16, size: CGFloat = 13.5
    /// A word takes this long to appear, and the next one waits this long, a little more after a stop.
    private static let fade: CGFloat = 0.22, beat: CGFloat = 0.045, pause: CGFloat = 0.09

    private struct Row {
        var text: NSAttributedString
        var x: CGFloat, y: CGFloat, width: CGFloat
        var marker: NSAttributedString?
        /// Its first word.
        var first: Int
    }
    private struct Word { var row: Int; var range: NSRange; var x: CGFloat, end: CGFloat; var stops: Bool }
    private var rows: [Row] = []
    private var words: [Word] = []
    /// How long each word has been there.
    private var ages: [CGFloat] = []
    private var due: CGFloat = 0
    private var complete = false
    private let pen = Spring(0, 0.3, 0.7)
    private(set) var plain = ""

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// The last word is on its way in.
    var isWritten: Bool { complete && ages.count >= words.count }
    var wordCount: Int { words.count }
    var fullHeight: CGFloat { rows.last.map { $0.y + Self.line } ?? 0 }
    private var lastRow: Int { words.indices.contains(ages.count - 1) ? words[ages.count - 1].row : 0 }
    /// The size of what is written so far.
    var written: NSSize {
        guard !rows.isEmpty else { return NSSize(width: 0, height: Self.line) }
        return NSSize(width: ceil(rows[...lastRow].map { $0.x + $0.width }.max() ?? 0), height: rows[lastRow].y + Self.line)
    }

    /// `text` may be the start of an answer that is still coming: its last word waits for the rest of it.
    func write(_ text: String, complete: Bool, width: CGFloat, after delay: CGFloat = 0) {
        if ages.isEmpty, words.isEmpty { due = delay }
        lay(AnswerMarkdown.lines(text, complete: complete), width: width, ink: nil)
        self.complete = complete
        ages = Array(ages.prefix(words.count))
    }

    /// All of it at once, in one colour if one is given.
    func show(_ text: String, width: CGFloat, ink: NSColor? = nil) {
        lay(AnswerMarkdown.lines(text), width: width, ink: ink)
        complete = true
        finish()
    }

    func finish() {
        guard ages.count < words.count || ages.contains(where: { $0 < Self.fade }) else { return }
        ages = Array(repeating: Self.fade, count: words.count)
        needsDisplay = true
    }

    /// True while words appear.
    func tick(_ dt: CGFloat) -> Bool {
        guard !Motion.still else {
            if ages.count < ready { ages = Array(repeating: Self.fade, count: ready); needsDisplay = true }
            return false
        }
        due -= dt
        while due <= 0, ages.count < ready {
            // Far behind the model, the words come faster.
            let hurry = max(1, CGFloat(ready - ages.count) / 30)
            due += (Self.beat + (words[ages.count].stops ? Self.pause : 0)) / hurry
            ages.append(0)
        }
        due = max(due, 0)
        pen.to = isWritten || ages.isEmpty ? 0 : 1
        let writes = Motion.step([pen], dt)
        // Only the last ones are still fading in.
        var fades = false
        for i in ages.indices.reversed() {
            if ages[i] >= Self.fade { break }
            ages[i] += dt; fades = true
        }
        if fades || writes { needsDisplay = true }
        return fades || writes || !isWritten
    }

    private var ready: Int { complete ? words.count : max(0, words.count - 1) }

    // MARK: layout

    private func lay(_ lines: [AnswerMarkdown.Line], width: CGFloat, ink: NSColor?) {
        rows = []; words = []
        plain = lines.map { ($0.marker.map { $0 + " " } ?? "") + $0.runs.map(\.text).joined() }.joined(separator: "\n")
        var y: CGFloat = 0
        for line in lines {
            if line.gap, y > 0 { y += Self.gap }
            let text = NSMutableAttributedString()
            for run in line.runs { text.append(NSAttributedString(string: run.text, attributes: Self.style(run, title: line.title, ink: ink))) }
            let marker = line.marker.map { NSAttributedString(string: $0, attributes: [.font: H.sans(Self.size, 500), .foregroundColor: H.iris200]) }
            let x = CGFloat(line.level) * Self.indent + (marker.map(Self.room) ?? 0)
            let typesetter = CTTypesetterCreateWithAttributedString(text)
            var from = 0
            while from < text.length {
                let whole = (text.string as NSString).rangeOfComposedCharacterSequences(
                    for: NSRange(location: from, length: max(1, CTTypesetterSuggestLineBreak(typesetter, from, Double(width - x)))))
                add(text.attributedSubstring(from: whole), x: x, y: y, marker: from == 0 ? marker : nil)
                from = whole.upperBound
                y += Self.line
            }
        }
        setFrameSize(NSSize(width: width + 16, height: max(Self.line, fullHeight)))
        needsDisplay = true
    }

    private func add(_ text: NSAttributedString, x: CGFloat, y: CGFloat, marker: NSAttributedString?) {
        let line = CTLineCreateWithAttributedString(text), all = text.string as NSString
        func place(_ i: Int) -> CGFloat { CGFloat(CTLineGetOffsetForStringIndex(line, i, nil)) }
        let first = words.count
        var end = 0
        while end < all.length {
            var next = all.rangeOfCharacter(from: .whitespaces, range: NSRange(location: end, length: all.length - end)).location
            next = next == NSNotFound ? all.length : next
            let range = NSRange(location: end, length: next - end)
            if range.length > 0 {
                let stops = all.substring(with: range).last.map { ".,:!?…".contains($0) } ?? false
                words.append(Word(row: rows.count, range: range, x: x + place(range.location), end: x + place(next), stops: stops))
            }
            end = next + 1
        }
        let width = words.count > first ? words[words.count - 1].end - x : 0
        rows.append(Row(text: text, x: x, y: y, width: width, marker: marker, first: first))
    }

    /// The bullets of a list, or its numbers up to 9, share one margin.
    private static func room(for marker: NSAttributedString) -> CGFloat {
        marker.string == "•" ? indent : max(20, ceil(marker.size().width) + 6)
    }

    private static func style(_ run: AnswerMarkdown.Run, title: Bool, ink: NSColor?) -> [NSAttributedString.Key: Any] {
        let strong = run.bold || title
        var style: [NSAttributedString.Key: Any] = [
            .font: run.code ? H.mono(size - 1) : H.sans(size, strong ? 600 : 450),
            .foregroundColor: ink ?? (strong ? H.paper : H.paper.withAlphaComponent(0.9)),
        ]
        // Plus Jakarta Sans ships no italic.
        if run.italic { style[.obliqueness] = 0.16 }
        return style
    }

    // MARK: drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let base = H.sans(Self.size, 450)
        // One baseline per line, whatever its fonts.
        let baseline = ((Self.line + base.ascender + base.descender) / 2).rounded()
        func put(_ text: NSAttributedString, x: CGFloat, y: CGFloat) {
            text.draw(with: NSRect(x: x, y: y + baseline, width: 0, height: 0), options: [])
        }
        for (i, row) in rows.enumerated() where row.first < ages.count && dirtyRect.intersects(NSRect(x: 0, y: row.y, width: bounds.width, height: Self.line)) {
            let end = i + 1 < rows.count ? rows[i + 1].first : words.count
            let shown = min(end, ages.count)
            let settled = (row.first..<shown).first { ages[$0] < Self.fade } ?? shown
            func appear(_ word: Int) -> CGFloat { ramp(ages[word], 0, Self.fade) }
            if let marker = row.marker {
                context.setAlpha(row.first < words.count ? appear(row.first) : 1)
                put(marker, x: row.x - Self.room(for: marker), y: row.y)
                context.setAlpha(1)
            }
            if settled > row.first {
                put(row.text.attributedSubstring(from: NSRange(location: 0, length: words[settled - 1].range.upperBound)), x: row.x, y: row.y)
            }
            for word in settled..<shown {
                let k = appear(word)
                context.setAlpha(k)
                put(row.text.attributedSubstring(from: words[word].range), x: words[word].x, y: row.y + (1 - k) * 3)
                context.setAlpha(1)
            }
        }
        if pen.x > 0.02, let last = words.indices.contains(ages.count - 1) ? words[ages.count - 1] : nil {
            let r = 3 * pen.x
            context.setFillColor(H.iris200.cgColor)
            context.fillEllipse(in: CGRect(x: last.end + 8 - r, y: rows[last.row].y + Self.line / 2 - r, width: 2 * r, height: 2 * r))
        }
    }
}
