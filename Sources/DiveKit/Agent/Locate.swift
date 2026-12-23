import Foundation

/// "Is the thing the user described on this screenshot, and where?": one short Holo call, no history.
public enum Locate {
    public struct Box: Sendable { public let x1: Double, y1: Double, x2: Double, y2: Double }

    static let tools: [[String: Any]] = [
        [
            "type": "function",
            "function": [
                "name": "found",
                "description": "It is on the screenshot (even partly): its corners on a 0-1000 grid.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "x1": ["type": "integer"], "y1": ["type": "integer"],
                        "x2": ["type": "integer"], "y2": ["type": "integer"],
                    ],
                    "required": ["x1", "y1", "x2", "y2"],
                ],
            ],
        ],
        [
            "type": "function",
            "function": [
                "name": "not_found", "description": "It is not on the screenshot.",
                "parameters": ["type": "object", "properties": [String: Any]()],
            ],
        ],
    ]

    /// A request that asks for a part of the screen as a picture, split: what to do first (reach the page),
    /// what to copy, what to do with it after. Nil for anything else (copying text included).
    public struct Split: Sendable, Equatable { public let before: String, what: String, after: String }

    static let splitTool: [[String: Any]] = [
        [
            "type": "function",
            "function": [
                "name": "split",
                "description": "The request, split around the part of the screen to copy as a picture.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "picture": [
                            "type": "boolean",
                            "description":
                                "true if the user wants a part of the screen copied or screenshotted as a picture (a diagram, chart, table, image, a section); false for copying text or anything else",
                        ],
                        "what": ["type": "string", "description": "the part to copy, in the user's words, e.g. 'the architecture diagram'"],
                        "before": [
                            "type": "string",
                            "description":
                                "only opening what it is in (a site, an app, a document), as an instruction; empty if it is already open. Never scrolling or looking for it.",
                        ],
                        "after": [
                            "type": "string",
                            "description":
                                "what to do with the picture afterwards, e.g. 'Paste it into a new Google Doc'; empty if nothing. Never the copying itself.",
                        ],
                    ],
                    "required": ["picture", "what", "before", "after"],
                ],
            ],
        ]
    ]

    /// Asked only when the words could mean it (copy, screenshot, capture…): other requests pay nothing.
    public static func mayAskForPicture(_ request: String) -> Bool {
        let t = request.lowercased()
        return ["copy", "screenshot", "screen shot", "capture", "snapshot", "paste", "put it in"].contains { t.contains($0) }
    }

    public static func split(_ request: String, client: HoloClient, model: String) async -> Split? {
        guard mayAskForPicture(request) else { return nil }
        var options = HoloClient.Options()
        options.model = model
        options.thinking = false
        options.maxTokens = 200
        options.temperature = 0
        let messages: [Message] = [
            .system("You split a user's request to a computer agent. Answer only with the split tool."),
            .user("Request: " + request),
        ]
        do {
            for try await event in client.stream(messages: messages, tools: splitTool, options: options) {
                guard case .toolCall(let call) = event, call.name == "split" else { continue }
                guard (call.args["picture"] as? Bool) == true || (call.args["picture"] as? String) == "true",
                    let what = (call.args["what"] as? String)?.trimmingCharacters(in: .whitespaces), !what.isEmpty
                else { return nil }
                return Split(before: tidyBefore(call.args["before"] as? String ?? ""), what: what, after: tidyAfter(call.args["after"] as? String ?? ""))
            }
        } catch {}
        return nil
    }

    /// "Open the blog and scroll down to the diagram" → "Open the blog": finding it is Hover's.
    static func tidyBefore(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        for cut in [", scroll", " and scroll", " then scroll", ", find", " and find", " and look for", ", look for"] {
            if let r = t.range(of: cut, options: .caseInsensitive) { t = String(t[..<r.lowerBound]) }
        }
        let low = t.lowercased()
        if low.hasPrefix("scroll") || low.hasPrefix("find") || low.hasPrefix("look for") { return "" }
        return t.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    /// "Copy it as a picture" is the copying itself, not what comes after.
    static func tidyAfter(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let low = t.lowercased()
        if low.isEmpty
            || ((low.hasPrefix("copy") || low.hasPrefix("screenshot") || low.hasPrefix("take a screenshot") || low.hasPrefix("capture"))
                && !low.contains("paste") && !low.contains(" in ") && !low.contains(" into "))
        {
            return ""
        }
        return t
    }

    /// strict: only that exact thing (read titles, captions, labels), not another diagram; the box without its caption.
    public static func find(_ what: String, in jpeg: Data, client: HoloClient, model: String, strict: Bool = true) async -> Box? {
        var options = HoloClient.Options()
        options.model = model
        options.thinking = false
        options.maxTokens = 120
        options.temperature = 0
        let messages: [Message] = [
            .system("You find things on screenshots. Answer only with the found or not_found tool."),
            .user([
                .jpeg(jpeg),
                .text(
                    strict
                        ? "Find: \(what). Read the titles, captions and labels on the screenshot. Only if something on it is exactly that, even if it is "
                            + "partly cut by the edge of the screen, call found "
                            + "with the corners of the picture itself (without the caption or the text around it). Another diagram, chart or picture "
                            + "about something else is not it: call not_found."
                        : "Find: \(what). If it is on this screenshot, even partly, call found with the corners of the whole of it "
                            + "(not its caption or a link to it, the thing itself). If it is not there, call not_found."),
            ]),
        ]
        do {
            for try await event in client.stream(messages: messages, tools: tools, options: options) {
                guard case .toolCall(let call) = event else { continue }
                if call.name == "not_found" { return nil }
                func n(_ k: String) -> Double? {
                    (call.args[k] as? Double) ?? (call.args[k] as? Int).map(Double.init) ?? (call.args[k] as? String).flatMap(Double.init)
                }
                guard call.name == "found", let x1 = n("x1"), let y1 = n("y1"), let x2 = n("x2"), let y2 = n("y2"),
                    abs(x2 - x1) >= 15, abs(y2 - y1) >= 15
                else { return nil }
                return Box(x1: max(0, min(x1, x2)), y1: max(0, min(y1, y2)), x2: min(1000, max(x1, x2)), y2: min(1000, max(y1, y2)))
            }
        } catch {}
        return nil
    }
}
