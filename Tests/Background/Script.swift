import Foundation
import Network

/// Stands in for Holo's server: every request gets one tool call, chosen by the test.
final class Script: @unchecked Sendable {
    typealias Call = (name: String, args: [String: Any])
    private let listener: NWListener
    private let queue = DispatchQueue(label: "script")
    /// The tools of the request, what Hover said of the last action, the user's message → the call to answer with.
    var answer: (@MainActor (_ tools: [String], _ result: String, _ asked: String) async -> Call)!

    init(port: UInt16) throws {
        listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)
        listener.newConnectionHandler = { [weak self] c in
            guard let self else { return }
            c.start(queue: self.queue)
            self.read(c, Data())
        }
        listener.start(queue: queue)
    }

    private func read(_ c: NWConnection, _ data: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [self] part, _, over, error in
            let data = data + (part ?? Data())
            if let head = data.range(of: Data("\r\n\r\n".utf8)) {
                let lines = String(decoding: data[..<head.lowerBound], as: UTF8.self).lowercased().components(separatedBy: "\r\n")
                let length = lines.first { $0.hasPrefix("content-length:") }.flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
                if data.count - head.upperBound >= length {
                    return respond(c, lines[0].contains("chat/completions") ? data[head.upperBound...] : nil)
                }
            }
            if over || error != nil { return c.cancel() }
            read(c, data)
        }
    }

    private func respond(_ c: NWConnection, _ body: Data?) {
        Task {
            var events = "data: [DONE]\n\n"
            if let body, let request = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] {
                let tools = (request["tools"] as? [[String: Any]] ?? []).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
                let messages = request["messages"] as? [[String: Any]] ?? []
                func last(_ role: String) -> String { "\(messages.last { $0["role"] as? String == role }?["content"] ?? "")" }
                let call = await answer(tools, last("tool"), last("user"))
                let args = String(decoding: try! JSONSerialization.data(withJSONObject: call.args), as: UTF8.self)
                let delta: [String: Any] = [
                    "tool_calls": [["index": 0, "id": UUID().uuidString, "type": "function", "function": ["name": call.name, "arguments": args]]]
                ]
                for choice in [["index": 0, "delta": delta] as [String: Any], ["index": 0, "delta": [String: Any](), "finish_reason": "tool_calls"]].reversed()
                {
                    events = "data: " + String(decoding: try! JSONSerialization.data(withJSONObject: ["choices": [choice]]), as: UTF8.self) + "\n\n" + events
                }
            }
            let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nContent-Length: \(events.utf8.count)\r\nConnection: close\r\n\r\n"
            c.send(content: Data((head + events).utf8), completion: .contentProcessed { _ in c.cancel() })
        }
    }
}
