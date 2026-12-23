import Foundation

/// Speech hints are limited to product names and explicitly configured terms.
/// Screen observations and previous requests belong to the agent only.
public enum Vocabulary {
    static var manual: [String] {
        Preferences.vocabulary
            .split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static let house = ["H Company", "Holo", "Hover"]

    /// What speech recognition writes for them → the right spelling (whole words, any case).
    static let spoken: [(String, String)] = [
        ("age company", "H Company"), ("ache company", "H Company"), ("hache company", "H Company"), ("aitch company", "H Company"),
        ("h. company", "H Company"), ("h company", "H Company"), ("hash company", "H Company"), ("each company", "H Company"),
    ]

    /// The spoken forms above, put right.
    public static func fixSpoken(_ text: String) -> String {
        var out = text
        for (heard, right) in spoken {
            let pattern = "(?i)\\b" + NSRegularExpression.escapedPattern(for: heard) + "\\b"
            out = out.replacingOccurrences(of: pattern, with: right, options: .regularExpression)
        }
        return out
    }

    /// Bounded hints for Scribe and GPU Whisper. Manual entries never rewrite a transcript.
    public static func terms(limit: Int = 30, maxChars: Int = 900) -> [String] {
        guard limit > 0 else { return [] }
        var out: [String] = [], seen = Set<String>(), chars = 0
        for t in house + manual {
            let k = t.lowercased()
            guard t.count <= 40, !seen.contains(k), chars + t.count <= maxChars else { continue }
            seen.insert(k); out.append(t); chars += t.count
            if out.count >= limit { break }
        }
        return out
    }
}
