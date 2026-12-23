import Foundation

/// A task written by a `hover://run` link. Any web page or app can open one, so the user reviews all of it first.
public struct LinkTask: Equatable, Sendable {
    /// Short enough for the whole text to be on screen at once.
    public static let limit = 500
    /// One paragraph, without characters that do not show.
    public let text: String
    public var tooLong: Bool { text.count > Self.limit }

    /// nil when nothing readable is left.
    public init?(_ raw: String) {
        let visible = String(
            String.UnicodeScalarView(
                raw.unicodeScalars.compactMap { s in
                    if s.properties.isWhitespace { return " " }
                    let hidden: [Unicode.GeneralCategory] = [.control, .format, .privateUse, .unassigned]
                    return s.properties.isDefaultIgnorableCodePoint || hidden.contains(s.properties.generalCategory) ? nil : s
                }))
        text = visible.split(separator: " ").joined(separator: " ")
        if text.isEmpty { return nil }
    }
}
