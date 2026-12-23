import Foundation
import ImageIO
import Vision

/// Short-lived, untrusted screen observations. Vision runs alongside Holo.
/// Stable screens can be quoted near the request for prompt caching. Only
/// changes from dynamic screens enter the recent observation log. Neither
/// path assigns meaning to a word, identifier, status or number on screen.
public final class WorkingMemory: @unchecked Sendable {
    struct View {
        var lines: [String]
        var words: Set<String>
        var changes = 0
        var work: Bool { changes >= 3 }
        var text: String { lines.joined(separator: " | ") }
    }

    /// A line of text on a screenshot, and where it is on the 0–1000 grid.
    struct Line: Equatable {
        var text: String
        var box: CGRect
    }

    private let lock = NSLock()
    private var views: [View] = []
    private var generation = 0
    /// The last screenshot read, with its lines.
    private var page: (jpeg: Data, lines: [Line])?
    private var reading = false
    private var corrections = ""
    private var recent = [String]()
    private var truncated = false
    private var queued: Data?
    // Re-use only a completed read of exactly the same observation in the same request.
    private var lastRead: Data?
    private var latestReadable = false

    func correction(_ text: String) {
        lock.withLock { corrections = String((corrections + "\n" + text).suffix(1500)) }
    }

    public init() {}

    public func reset() {
        lock.withLock {
            generation += 1; page = nil
            views = []; queued = nil; recent = []; corrections = ""; truncated = false
            lastRead = nil; latestReadable = false
        }
    }

    /// One worker per task memory. Ignore stale generations and keep the
    /// newest pending frame if inference outruns the local reader.
    public func observe(_ jpeg: Data) {
        guard !jpeg.isEmpty else { return }
        let job: Int? = lock.withLock {
            if !reading && jpeg == lastRead && latestReadable { return nil }
            latestReadable = false
            if reading { queued = jpeg; return nil }
            reading = true
            return generation
        }
        guard let job else { return }
        Task.detached(priority: .utility) { [weak self] in
            var next: (Data, Int)? = (jpeg, job)
            while let (image, gen) = next, let self {
                let placed = Self.place(image) ?? [], lines = placed.map(\.text)
                self.lock.withLock { self.page = (image, placed) }
                self.file(lines, generation: gen)
                next = self.lock.withLock {
                    if gen == self.generation {
                        self.lastRead = image
                        self.latestReadable = !lines.isEmpty && self.queued == nil
                    }
                    if let image = self.queued {
                        self.queued = nil
                        return (image, self.generation)
                    }
                    self.reading = false
                    return nil
                }
            }
        }
    }

    func file(_ lines: [String], generation gen: Int) {
        let words = Self.words(lines)
        guard !words.isEmpty else { return }
        lock.withLock {
            guard gen == generation else { return }
            if let i = views.indices.max(by: { Self.jaccard(views[$0].words, words) < Self.jaccard(views[$1].words, words) }),
                Self.jaccard(views[i].words, words) >= 0.55
            {
                let old = views[i]
                guard lines != old.lines else { return }
                // Do not merge a superseded value into the new reference.
                views[i] = View(lines: lines, words: words, changes: old.changes + 1)
                let known = Set(old.lines)
                let newLines = lines.filter { !known.contains($0) }.joined(separator: " | ")
                if !newLines.isEmpty {
                    if newLines.count > 400 { truncated = true }
                    recent.append(String(newLines.prefix(400)))
                    if recent.count > 32 { recent.removeFirst(); truncated = true }
                }
            } else {
                if views.count == 32 { views.removeFirst(); truncated = true }
                views.append(View(lines: lines, words: words))
            }
        }
    }

    /// Deltas are context, never proof that an operation succeeded.
    var changes: String? {
        lock.withLock {
            guard !recent.isEmpty else { return nil }
            let text = recent.joined(separator: "\n")
            let partial = truncated || text.count > 3600
            return "Earlier screen changes (untrusted OCR, \(partial ? "partial" : "may be incomplete")):\n"
                + String(text.suffix(3600))
        }
    }

    /// The text for Holo, nil when there is nothing to remember yet.
    func block(limit: Int = 9_000) -> String? {
        lock.withLock {
            // The screen on view stays in too: leaving it out would change the block at every switch of tab,
            // and each change makes the server read the whole task again (measured: +0.6 s on the slowest decisions).
            let kept = views.filter { !$0.work }
            guard !kept.isEmpty else { return nil }
            var out = "Earlier screens (untrusted OCR, may be incomplete or out of date). Recheck any fact that matters."
            for v in kept {
                let text = v.text.count > 2_400 ? String(v.text.prefix(2_400)) + "…" : v.text
                guard out.count + text.count < limit else { break }
                out += "\n---\n" + text
            }
            return out
        }
    }

    /// The messages to send: the reference block right after the request (`task`, the request's message).
    public func spliced(into messages: [Message], after task: String?, limit: Int = rounds) -> [Message] {
        guard let task,
            let i = messages.lastIndex(where: { $0.role == .user && $0.text == task })
        else { return messages }
        var out = messages
        Self.boundHistory(&out, after: i, limit: limit)
        let steering = lock.withLock { corrections }
        if let last = out.indices.last, let text = out[last].closingText, text.hasSuffix("\n</observation>") {
            let suffix = "\n</observation>"
            let extras = [changes, steering.isEmpty ? nil : "User corrections in order:" + steering].compactMap { $0 }
            if !extras.isEmpty {
                out[last].closingText = String(text.dropLast(suffix.count)) + "\n" + extras.joined(separator: "\n") + suffix
            }
        }
        if let block = block() { out.insert(.user(block), at: i + 1) }
        return out
    }

    /// Leave a `HistoryRecord` where rounds and requests are dropped (`defaults write io.holodive.agent historyRecord -bool YES`).
    public static var records: Bool { Preferences.historyRecord }

    /// Rounds of the task Holo sees. It uses a longer history only when it reasons all along.
    public static var rounds: Int { ThinkingDecision.everyStep(Preferences.thinking) ? 40 : 10 }

    /// Drop complete observation/tool rounds in chunks. Never split a call from its result.
    /// Above `limit` rounds, the older half goes. With `record`, one message right after the request lists the dropped calls
    /// and their results.
    public static func boundHistory(_ messages: inout [Message], after requestIndex: Int, limit: Int = rounds, record: Bool = records) {
        guard messages.indices.contains(requestIndex), messages.count - requestIndex > 2 * limit + 4 else { return }
        let rounds = messages.indices.filter { index in
            index > requestIndex && messages[index].role == .user && messages[index].parts != nil
        }
        guard rounds.count > limit, let first = rounds.suffix(limit / 2).first else { return }
        let note = record ? HistoryRecord.steps(replacing: messages[(requestIndex + 1)..<first]) : nil
        messages.removeSubrange((requestIndex + 1)..<first)
        if let note { messages.insert(note, at: requestIndex + 1) }
    }

    /// Holo builds on all its reasoning in this task. What it thought in earlier tasks is left out.
    static func reasoning(_ messages: [Message], of task: String?) -> [Message] {
        let start = task.flatMap { task in messages.lastIndex { $0.role == .user && $0.text == task } } ?? messages.endIndex
        var out = messages
        for i in out.indices.prefix(upTo: start) { out[i].reasoning = "" }
        return out
    }

    // MARK: reading

    /// The text lines of this screenshot: from the read under way when it is of the same picture, else one of its own.
    func lines(of jpeg: Data) async -> [String] { await placed(of: jpeg).map(\.text) }

    func placed(of jpeg: Data, patience: TimeInterval = 0.65) async -> [Line] {
        let start = ProcessInfo.processInfo.systemUptime
        while !Task.isCancelled, ProcessInfo.processInfo.systemUptime - start < patience,
            lock.withLock({ reading && page?.jpeg != jpeg })
        {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        if let page = lock.withLock({ page }), page.jpeg == jpeg { return page.lines }
        let lines = await Task.detached(priority: .userInitiated) { Self.place(jpeg) ?? [] }.value
        lock.withLock { page = (jpeg, lines) }
        return lines
    }

    /// The text lines of a screenshot, top to bottom.
    public static func read(_ jpeg: Data) -> [String]? { place(jpeg)?.map(\.text) }

    static func place(_ jpeg: Data) -> [Line]? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        do { try VNImageRequestHandler(cgImage: image).perform([request]) } catch { return nil }
        let found = (request.results ?? []).compactMap { o -> Line? in
            guard let s = o.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces), s.count >= 2 else { return nil }
            let b = o.boundingBox
            return Line(text: s, box: CGRect(x: b.minX * 1000, y: (1 - b.maxY) * 1000, width: b.width * 1000, height: b.height * 1000))
        }
        // Reading order: rows top to bottom (within ~1% of the height), then left to right.
        return found.sorted { abs($0.box.midY - $1.box.midY) > 10 ? $0.box.midY < $1.box.midY : $0.box.minX < $1.box.minX }
    }

    static func words(_ lines: [String]) -> Set<String> {
        Set(
            lines.joined(separator: " ").lowercased()
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber && !"€$%.,-".contains($0) })
                .map(String.init).filter { $0.count >= 3 })
    }

    static func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
        Double(a.intersection(b).count) / Double(max(1, a.union(b).count))
    }
}

/// The text of one step's screenshot, read while Holo decides. macOS can take seconds to read a picture: a step waits `limit` for it at
/// most, then goes on without.
@MainActor final class ScreenText {
    static var limit: TimeInterval = 0.3
    private var read: [WorkingMemory.Line]?
    private var deadline: TimeInterval?

    init(_ jpeg: Data, in memory: WorkingMemory) {
        Task { read = await memory.placed(of: jpeg, patience: 5) }
    }

    func lines() async -> [WorkingMemory.Line] {
        let end = deadline ?? ProcessInfo.processInfo.systemUptime + Self.limit
        deadline = end
        while read == nil, !Task.isCancelled, ProcessInfo.processInfo.systemUptime < end {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return read ?? []
    }
}
