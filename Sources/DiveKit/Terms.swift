import Foundation

/// What the user accepts in setup. Hover does not look at the screen, listen or call H before that.
public enum Terms {
    /// The two documents, shipped in the app: `Resources/Legal`, named as here.
    public enum Document: String, CaseIterable, Identifiable {
        case terms = "terms-of-use"
        case privacy = "privacy-policy"

        public var id: String { rawValue }
        private var file: String { rawValue + ".md" }

        public func text(in folder: URL? = Bundle.main.resourceURL?.appendingPathComponent("Legal")) -> String? {
            folder.flatMap { try? String(contentsOf: $0.appendingPathComponent(file), encoding: .utf8) }
        }

        /// The document a link inside the other one leads to; nil for a web or mail address.
        public init?(link: URL) {
            guard link.scheme == nil, let document = Self.allCases.first(where: { $0.file == link.lastPathComponent }) else { return nil }
            self = document
        }
    }

    /// The two documents, by their date, and the summary shown in setup. Change it with any of them: everyone is asked again.
    static let version = "terms 2026-12-24, privacy 2026-12-24, summary 3"

    public static var accepted: Bool { covers(Preferences.terms) }
    public static func accept() { Preferences.terms = consent(at: Date(), after: Preferences.terms) }

    /// `earlier` keeps every version accepted before, with its date: going back to one of them, as from one branch to
    /// another, does not ask again.
    static func consent(at date: Date, after last: [String: Any]? = nil) -> [String: Any] {
        var earlier = last?["earlier"] as? [String: Date] ?? [:]
        if let version = last?["version"] as? String, let date = last?["date"] as? Date { earlier[version] = date }
        return ["version": version, "date": date, "earlier": earlier]
    }

    static func covers(_ consent: [String: Any]?, version: String = version) -> Bool {
        guard let consent, consent["date"] is Date else { return false }
        return consent["version"] as? String == version || (consent["earlier"] as? [String: Date])?[version] != nil
    }
}
