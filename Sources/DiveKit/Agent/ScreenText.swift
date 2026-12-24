import Foundation
import ImageIO
import Vision

/// The text of one screenshot, read on this Mac (Vision) while Holo decides. One read serves the step's checks and the task's
/// history (`WorkingMemory.writeDown`). It is untrusted: no word, number or status on a screen is given a meaning here.
public final class ScreenText: @unchecked Sendable, Equatable {
    /// A line of text on a screenshot, and where it is on the 0–1000 grid.
    struct Line: Equatable {
        var text: String
        var box: CGRect
    }

    /// macOS can take seconds to read a picture: a step waits this long for it at most, then goes on without.
    nonisolated(unsafe) static var limit: TimeInterval = 0.3

    /// Not Swift's own threads: a read that hangs would hold one of the few the app has.
    static let readers: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "hover.screentext"
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        return queue
    }()

    private let lock = NSLock()
    private var read: [Line]?
    private var jpeg: Data?  // until it is read
    private var deadline: TimeInterval?

    public init(_ jpeg: Data) {
        self.jpeg = jpeg
        Self.readers.addOperation { self.finish(Self.place(jpeg) ?? []) }
    }

    /// Text already read, for the tests.
    init(_ lines: [Line]) { read = Self.inRows(lines).flatMap { $0 } }

    /// The same, one line below the other.
    convenience init(lines: [String]) {
        self.init(lines.enumerated().map { Line(text: $1, box: CGRect(x: 0, y: $0 * 20, width: 100, height: 10)) })
    }

    public static func == (a: ScreenText, b: ScreenText) -> Bool { a === b }

    /// The lines from top to bottom, nil while they are being read.
    var ready: [Line]? { lock.withLock { read } }

    /// The lines, however long the read takes. The checks before an action need them: a read that is late, behind others or
    /// hanging, is done again on its own.
    func whole() async -> [Line] {
        let start = ProcessInfo.processInfo.systemUptime
        while ready == nil, !Task.isCancelled, ProcessInfo.processInfo.systemUptime - start < 1 {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        guard let jpeg = lock.withLock({ jpeg }) else { return ready ?? [] }
        let lines = await ClickGuard.aside { Self.place(jpeg) ?? [] }
        finish(lines)
        return lines
    }

    /// The lines if they come within `limit` of the first call, else none.
    func lines() async -> [Line] {
        let now = ProcessInfo.processInfo.systemUptime
        let end = lock.withLock {
            let end = deadline ?? now + Self.limit
            deadline = end
            return end
        }
        while ready == nil, !Task.isCancelled, ProcessInfo.processInfo.systemUptime < end {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return ready ?? []
    }

    private func finish(_ lines: [Line]) {
        lock.withLock { if read == nil { read = lines; jpeg = nil } }
    }

    /// Reading order: the lines at the same height, left to right, then those below.
    private static func inRows(_ lines: [Line]) -> [[Line]] {
        var rows: [[Line]] = []
        for line in lines.sorted(by: { $0.box.midY < $1.box.midY }) {
            if let first = rows.last?.first, line.box.midY - first.box.midY <= max(first.box.height, line.box.height) / 2 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX } }
    }

    /// The text of these lines, a table row by row: `Name | Amount / Lumen Print | €615.00`.
    static func rows(_ lines: [Line]) -> String {
        inRows(lines).map { $0.map(\.text).joined(separator: " | ") }.joined(separator: " / ")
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
        return inRows(found).flatMap { $0 }
    }
}
