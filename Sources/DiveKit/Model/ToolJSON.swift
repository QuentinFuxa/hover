import Foundation

/// The bytes of a request whose tool arguments come in a fixed order.
///
/// `JSONSerialization` writes a Swift dictionary in an order that changes at every launch. With `tool_choice: required`
/// a server that constrains the output (vLLM) makes the model write a call's arguments in the order it received them:
/// an optional one listed before one already written can no longer be given. A `write` then cannot say "replace"
/// whenever `mode` happens to come before `text`.
enum ToolJSON {
    /// The order the model writes them in. Others follow: required ones as declared, then by name.
    static let order = [
        "goal", "evidence", "verdict", "blocked", "irreversible", "asked_by_user", "text", "source", "hint", "element",
        "x", "y", "hold", "x1", "y1", "x2", "y2", "direction", "amount", "steps", "note", "mode", "submit",
    ]

    static func body(_ body: [String: Any], ordered: Bool = Preferences.orderedArguments) throws -> Data {
        guard ordered, let tools = body["tools"] as? [[String: Any]], body.count > 1 else {
            return try JSONSerialization.data(withJSONObject: body)
        }
        var data = try JSONSerialization.data(withJSONObject: body.filter { $0.key != "tools" })
        data.removeLast()
        data.append(contentsOf: #","tools":"#.utf8)
        data.append(try encode(tools))
        data.append(contentsOf: "}".utf8)
        return data
    }

    /// Keys by name, except a schema's `properties`, in argument order.
    static func encode(_ value: Any, required: [String]? = nil) throws -> Data {
        var data = Data()
        if let list = value as? [Any] {
            data.append(contentsOf: "[".utf8)
            for (i, item) in list.enumerated() {
                if i > 0 { data.append(contentsOf: ",".utf8) }
                data.append(try encode(item))
            }
            data.append(contentsOf: "]".utf8)
        } else if let object = value as? [String: Any] {
            data.append(contentsOf: "{".utf8)
            for (i, key) in keys(of: object, required: required).enumerated() {
                if i > 0 { data.append(contentsOf: ",".utf8) }
                data.append(try JSONSerialization.data(withJSONObject: key, options: .fragmentsAllowed))
                data.append(contentsOf: ":".utf8)
                let isSchema = key == "properties" && required == nil
                data.append(try encode(object[key]!, required: isSchema ? object["required"] as? [String] ?? [] : nil))
            }
            data.append(contentsOf: "}".utf8)
        } else {
            data = try JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)
        }
        return data
    }

    private static func keys(of object: [String: Any], required: [String]?) -> [String] {
        guard let required else { return object.keys.sorted() }
        func rank(_ key: String) -> Int { order.firstIndex(of: key) ?? required.firstIndex(of: key).map { 100 + $0 } ?? 1000 }
        return object.keys.sorted { (rank($0), $0) < (rank($1), $1) }
    }
}
