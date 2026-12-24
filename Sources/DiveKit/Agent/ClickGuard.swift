import CoreGraphics
import Foundation
import ImageIO
import Vision
import os

/// Two checks around a click, kept off the critical path.
///
/// 1. The target must still be what Holo saw. A dialog that is still animating (a confirmation
///    growing in, a menu sliding) looks settled in a screenshot taken 150 ms after the click that
///    opened it; by the time the pointer gets there it has grown and moved, and "Start New Game"
///    becomes "Cancel". Just before the click, the area around the target in the live picture is
///    compared with the screenshot Holo decided on; if it changed, the click does not happen and
///    Holo looks again.
/// 2. The words at the target decide whether the risk judge is needed. Read on the screenshot
///    (Vision, a small crop, ~0.1 s) before the pointer moves: "New Game", "LinkedIn" or "Search"
///    need no judge, so the click goes as soon as the pointer arrives (the judge took 0.8–0.9 s
///    against 0.3 s of travel; reading takes ~15 ms). Words that sound irreversible ("Send",
///    "Delete", "Pay"), or no words under the point (an icon), still go to the judge.
public enum ClickGuard {
    /// Whether the area around (x, y) (0–1000 grid) differs between two pictures of the same display.
    public static func moved(
        seen: Frame, now: Frame, x: Double, y: Double, radius: Double = 70,
        threshold: Double = Preferences.clickGuardThreshold
    ) -> Bool {
        guard let d = FrameDiff.change(seen, now, region: FrameDiff.region(around: x, y, radius: radius)) else { return false }
        return d > threshold
    }

    /// The text written at a point of a screenshot: the line whose box holds the point, else the
    /// nearest one close to it. nil when there is none (an icon, an image).
    public static func text(at x: Double, _ y: Double, in jpeg: Data) -> String? {
        guard let src = CGImageSourceCreateWithData(jpeg as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { return nil }
        let w = Double(image.width), h = Double(image.height)
        // 240 × 90 grid units around the point: a button and a little of what surrounds it.
        let cw = 0.24 * w, ch = 0.09 * h
        let px = x / 1000 * w, py = y / 1000 * h
        let ox = min(max(0, px - cw / 2), w - cw), oy = min(max(0, py - ch / 2), h - ch)
        guard let crop = image.cropping(to: CGRect(x: ox, y: oy, width: cw, height: ch).integral) else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.08
        do { try VNImageRequestHandler(cgImage: crop).perform([request]) } catch { return nil }
        // The point in the crop's normalised coordinates (Vision: origin at the bottom left).
        let tx = (px - ox) / Double(crop.width), ty = 1 - (py - oy) / Double(crop.height)
        var best: (text: String, d: Double)?
        for o in request.results ?? [] {
            guard let s = o.topCandidates(1).first?.string, !s.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let b = o.boundingBox.insetBy(dx: -0.02, dy: -0.08)
            let d = b.contains(CGPoint(x: tx, y: ty)) ? 0 : hypot(Double(b.midX) - tx, Double(b.midY) - ty)
            if best == nil || d < best!.d { best = (s, d) }
        }
        // Only words under the point, or touching it: a neighbour's text ("Card ending 4242" above a
        // Buy button) must not vouch for the button. Nothing read: the judge decides.
        guard let best, best.d < 0.05 else { return nil }
        return best.text
    }

    private static let readers = DispatchQueue(label: "hover.clicktext", qos: .userInitiated, attributes: .concurrent)
    private static let reading = OSAllocatedUnfairLock(initialState: 0)

    /// What `read` finds, or nil after `limit` seconds: macOS text recognition can hang for many seconds when the Mac is
    /// short of memory or its Neural Engine is busy, and a click must not wait for that. Most reads take 0.1 s; a late one is
    /// worth the wait, since the order gate knows some buttons only by their words. While two reads hang, no other one starts.
    static func words(limit: TimeInterval = 2, _ read: @escaping @Sendable () -> String?) async -> String? {
        let free = reading.withLock { n in
            if n >= 2 { return false }
            n += 1
            return true
        }
        guard free else { return nil }
        return await withCheckedContinuation { continuation in
            let waiting = OSAllocatedUnfairLock<CheckedContinuation<String?, Never>?>(initialState: continuation)
            let answer: @Sendable (String?) -> Void = { words in
                let c = waiting.withLock { w in
                    defer { w = nil }
                    return w
                }
                c?.resume(returning: words)
            }
            readers.async {
                let words = read()
                reading.withLock { $0 -= 1 }
                answer(words)
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + limit) { answer(nil) }
        }
    }

    /// Reads a picture away from Swift's own threads, as long as it takes. Vision blocks its thread and may need one of Swift's to
    /// finish: with as many reads at once as the Mac has cores, none would ever end, and nothing else in Hover would run.
    static func aside<T: Sendable>(_ read: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { c in readers.async { c.resume(returning: read()) } }
    }

    /// Whether a click still needs the judge: words at the target, or the element's name, that may do something for good
    /// (`ActionGate.mayMatter`), or nothing to read (an icon).
    public static func needsJudge(element: String, textAtTarget: String?) -> Bool {
        guard let t = textAtTarget?.trimmingCharacters(in: .whitespaces), t.count >= 2 else { return true }
        return ActionGate.mayMatter(t) || ActionGate.mayMatter(element)
    }

    /// Words that confirm whatever the dialog asked: harmless on their own, irreversible in a
    /// "Delete these files?" or "Place your order" dialog. Only the judge, which sees the dialog, can tell.
    static func confirms(_ text: String) -> Bool {
        let t =
            " "
            + text.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ") + " "
        let words = [
            "ok", "okay", "yes", "oui", "confirm", "confirmer", "confirme", "continue", "continuer", "proceed", "valider",
            "validate", "accept", "accepter", "agree", "j accepte", "i agree", "apply", "appliquer", "change", "changer",
            "update", "mettre a jour", "done", "terminer", "finish", "complete", "allow", "autoriser", "sign", "signer",
            "i understand", "got it", "save", "enregistrer", "replace", "remplacer", "overwrite", "archive", "archiver",
            "move", "deplacer", "leave", "quitter", "unsubscribe", "desabonner", "revoke", "disable", "desactiver",
            "reset", "reinitialiser", "transfer", "transferer", "request", "book", "reserver", "join", "rejoindre",
        ]
        return words.contains { t.contains(" \($0) ") }
    }

    /// Loads the text recogniser once (the first request takes seconds), in the background.
    public static func warmUp() {
        DispatchQueue.global(qos: .utility).async {
            let side = 64
            guard
                let ctx = CGContext(
                    data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
                let image = ctx.makeImage()
            else { return }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            try? VNImageRequestHandler(cgImage: image).perform([request])
        }
    }
}
