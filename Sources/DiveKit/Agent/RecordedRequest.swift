import Foundation

/// A request of a recorded task (`TaskLog.request`), to ask Holo again: as it was, or with today's prompt and tools.
public struct RecordedRequest {
    /// The user's request
    public let asked: String
    public private(set) var body: [String: Any]
    private let prompt: Int

    public init(_ file: URL) throws {
        guard let record = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any],
            let asked = record["asked"] as? String, let prompt = record["prompt"] as? Int, let body = record["body"] as? [String: Any]
        else { throw CocoaError(.fileReadCorruptFile) }
        self.asked = asked
        self.prompt = prompt
        let folder = file.deletingLastPathComponent()
        self.body = try Self.withPictures(body, from: folder) as? [String: Any] ?? body
    }

    /// The same moment with the prompt and the tool descriptions of this build. The notes in the conversation stay as
    /// they were recorded.
    public func current(prompt new: String = Agent.systemPrompt()) -> RecordedRequest {
        var out = self
        if var messages = body["messages"] as? [[String: Any]], let system = messages.first?["content"] as? String {
            messages[0]["content"] = new + system.dropFirst(prompt)
            out.body["messages"] = messages
        }
        func name(_ tool: [String: Any]) -> String? { (tool["function"] as? [String: Any])?["name"] as? String }
        let today = TaskEvidence.tools(HoloTools.schemas(for: asked, displays: 2, spreadsheet: true))
        if let tools = body["tools"] as? [[String: Any]] {
            out.body["tools"] = tools.map { old in today.first { name($0) == name(old) } ?? old }
        }
        return out
    }

    /// Only pictures of the same folder: a recording may come from somebody else.
    private static func withPictures(_ value: Any, from folder: URL) throws -> Any {
        if let object = value as? [String: Any] {
            return try object.mapValues { try withPictures($0, from: folder) }
        }
        if let list = value as? [Any] { return try list.map { try withPictures($0, from: folder) } }
        guard let name = value as? String, name.range(of: #"^(step|picture)-\d+\.jpg$"#, options: .regularExpression) != nil else { return value }
        return try "data:image/jpeg;base64," + Data(contentsOf: folder.appendingPathComponent(name)).base64EncodedString()
    }
}
