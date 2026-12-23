import CoreGraphics
import Foundation
import ImageIO
import Vision

/// Read-only detector used by the screenshot diagnostic tool. The desktop
/// agent does not choose or click any of the detected controls automatically.
public enum Consent {
    public struct Found: Sendable, Equatable {
        /// A candidate button, on the 0–1000 grid, and its words; nil: a banner whose buttons are not visible.
        public var x: Double?, y: Double?
        public var label: String?
        public var reject = false
        /// Where the banner's text is (to scroll it), on the 0–1000 grid.
        public var textX: Double, textY: Double
    }

    // This text comes from third-party banners, independently of the speech locale.
    static let rejects = [
        "tout refuser", "refuser tout", "tout rejeter", "reject all", "decline all", "refuse all", "reject",
        "only necessary", "necessary only", "only essential", "essential only", "refuser", "continuer sans accepter",
        "alle ablehnen", "nur notwendige", "rifiuta tutto", "rechazar todo", "decline",
    ]
    // Explicit phrases only: a lone "Accept" could be an invitation, never clicked here.
    static let accepts = [
        "tout accepter", "accepter tout", "accept all", "allow all", "accept cookies", "accepter les cookies",
        "j accepte", "accepter et fermer", "alle akzeptieren", "accetta tutto", "aceptar todo",
    ]
    // Words that make it a consent banner (a footer "Privacy" link is not enough).
    static let context = ["cookie", "cookies", "consent", "consentement", "avant d acceder", "before you continue"]

    public static func fold(_ s: String) -> String {
        s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The consent banner on a screenshot, if any.
    public static func find(in jpeg: Data) -> Found? {
        guard let src = CGImageSourceCreateWithData(jpeg as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        do { try VNImageRequestHandler(cgImage: image).perform([request]) } catch { return nil }
        var lines: [(text: String, x: Double, y: Double)] = []
        for o in request.results ?? [] {
            guard let s = o.topCandidates(1).first?.string else { continue }
            lines.append((fold(s), Double(o.boundingBox.midX) * 1000, (1 - Double(o.boundingBox.midY)) * 1000))
        }
        return find(lines: lines)
    }

    /// The decision on lines already read (text folded, centre on the grid): testable without Vision.
    public static func find(lines: [(text: String, x: Double, y: Double)]) -> Found? {
        let ctx = lines.filter { l in context.contains { l.text.contains($0) } }
        guard !ctx.isEmpty else { return nil }
        let tx = ctx.map(\.x).reduce(0, +) / Double(ctx.count), ty = ctx.map(\.y).reduce(0, +) / Double(ctx.count)
        // A button is a short line that is one of the phrases (not a sentence that mentions it).
        func button(_ phrases: [String]) -> (text: String, x: Double, y: Double)? {
            for p in phrases {
                if let l = lines.first(where: { $0.text == p || ($0.text.hasPrefix(p) && $0.text.count <= p.count + 12) }) { return l }
            }
            return nil
        }
        if let b = button(rejects) { return Found(x: b.x, y: b.y, label: b.text, reject: true, textX: tx, textY: ty) }
        if let b = button(accepts) { return Found(x: b.x, y: b.y, label: b.text, reject: false, textX: tx, textY: ty) }
        // No button in sight, but the text names them ("If you select “Accept all”…"): they are below the fold.
        let named = lines.contains { l in (rejects + accepts).filter { $0.contains(" ") }.contains { l.text.contains($0) } }
        return named ? Found(x: nil, y: nil, label: nil, textX: tx, textY: ty) : nil
    }

    /// The user's request is itself about cookies or consent: leave it to Holo.
    public static func isAbout(_ request: String) -> Bool {
        let t = fold(request)
        return ["cookie", "consent", "privacy"].contains { t.contains($0) }
    }
}
