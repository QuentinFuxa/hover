import CoreGraphics
import Foundation
import ImageIO

/// What an action would do, before the agent takes it (ActionGate).
///
/// Holo, as a judge, looks at a crop of the screen where the click or the keys land, marked with a ring, and names the effect: a message
/// sent, a file deleted, an order placed… or none. It also words the question to the user. Whether they asked for it changes nothing:
/// an action with an effect always waits for their yes.
///
/// For a click, the check starts when the tool call closes and runs while the pointer travels to the target, so a plain
/// click waits only for what the judge takes beyond the travel. If the judge fails or is late, Hover asks.
public enum RiskJudge {
    public struct Verdict: Sendable, Equatable {
        public var effect: ActionGate.Effect
        /// "Send this email to Camille?"
        public var question: String?
        public init(effect: ActionGate.Effect, question: String? = nil) { self.effect = effect; self.question = question }

        /// Whether the action on `control` must not happen twice (`FinalAction`). The judge may give closing a window an effect, but
        /// doing it again harms nothing: held like an order, it kept Hover from closing the next window.
        func final(on control: ControlIdentity?) -> Bool { effect != .none && control?.closesWindow != true }
    }

    public enum JudgeError: Error { case noVerdict, late, noImage }

    /// Whether an action that needed the judge waits for the user. Without a verdict it does.
    public static func asksFirst(_ verdict: Verdict?) -> Bool { verdict?.effect != ActionGate.Effect.none }

    /// Clicks the judge looks at.
    public static let verbs: Set<String> = ["click", "double_click", "right_click"]

    /// The point and element of a click tool call, on the 0–1000 grid.
    public static func target(_ args: [String: Any]) -> (x: Double, y: Double, point: String, element: String)? {
        func num(_ key: String) -> Double? {
            if let d = args[key] as? Double { return d }
            if let i = args[key] as? Int { return Double(i) }
            if let s = args[key] as? String { return Double(s.trimmingCharacters(in: .whitespaces)) }
            return nil
        }
        guard let x = num("x").map({ min(1000, max(0, $0)) }), let y = num("y").map({ min(1000, max(0, $0)) }) else { return nil }
        let element = (args["element"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "the element at this point"
        return (x, y, "\(Int(x.rounded())),\(Int(y.rounded()))", element)
    }

    static let system = """
        You check one action before an agent takes it on the user's Mac. The image shows the screen around it; the purple ring marks where it \
        lands. Judge only what this one action does at the moment it happens, whether or not the user asked for it. Answer with the verdict tool.
        """

    static let tool = HoloTools.tool(
        "verdict", "What the marked action does.",
        [
            "effect": [
                "type": "string", "enum": ActionGate.Effect.allCases.map(\.rawValue),
                "description":
                    "What the action does at once. send: a message, email, reply, invitation or form goes to someone (a question to an AI "
                    + "assistant does not count). delete: something is deleted, moved to the trash, overwritten or discarded, or unsaved work is lost. "
                    + "buy: an order, payment, transfer, booking, subscription or trial is concluded. publish: a post, comment or review becomes "
                    + "visible to others. share: someone gets access, or who can see something changes, as from private to public. "
                    + "account: a password or security setting changes, a session or an account is closed. install: software is installed, or a "
                    + "downloaded program is run. accept: a contract or terms are accepted (cookies do not count). call: a call or meeting is started, "
                    + "answered or joined. human_check: a captcha or an “I'm not a robot” box. none: anything else. It opens, closes, goes back, "
                    + "searches, filters, selects, fills in, saves, saves a draft, cancels, likes, fills or empties a cart, or leads to a further step "
                    + "where the user can still decide. When a button names one of the effects above and nothing shows a further step, "
                    + "take that effect.",
            ],
            "question": [
                "type": "string",
                "description":
                    "Only when the effect is not none: a short yes/no question to the user before it is done, in the language of their request, "
                    + "naming what and who, as the screen shows it, e.g. Send this email to Camille?",
            ],
        ], ["effect"])

    /// The judge's request: the user's words, the action ("click: Send button", "press return, with the field “Message” focused") and the marked crop.
    public static func messages(request: String, action: String, crop: Data) -> [Message] {
        [.system(system), .user([.text("The user asked: “\(request)”\nThe agent is about to \(action)"), .jpeg(crop)])]
    }

    /// Area around a point of the 0–1000 grid (a third of the screen each way), with a ring on the point, as JPEG. Without a point
    /// (keys that go somewhere unknown), the whole screen.
    public static func crop(_ jpeg: Data, x: Double?, y: Double?, maxWidth: Int = 384) -> Data? {
        guard let src = CGImageSourceCreateWithData(jpeg as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { return nil }
        let w = Double(image.width), h = Double(image.height)
        let ring = x != nil && y != nil, share = ring ? 0.66 : 1
        let px = (x ?? 500) / 1000 * w, py = (y ?? 500) / 1000 * h
        let cw = min(w, w * share), ch = min(h, h * share)
        let ox = min(max(0, px - cw / 2), w - cw), oy = min(max(0, py - ch / 2), h - ch)
        guard let part = image.cropping(to: CGRect(x: ox, y: oy, width: cw, height: ch)) else { return nil }
        let scale = min(1, Double(maxWidth) / cw / (ring ? 1 : 0.66))
        let ow = Int(cw * scale), oh = Int(ch * scale)
        guard
            let ctx = CGContext(
                data: nil, width: ow, height: oh, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(part, in: CGRect(x: 0, y: 0, width: ow, height: oh))
        // The ring, in crop coordinates (CoreGraphics has its origin at the bottom left).
        let rx = (px - ox) * scale, ry = Double(oh) - (py - oy) * scale
        ctx.setStrokeColor(CGColor(red: 0.6, green: 0.36, blue: 0.93, alpha: 1))
        ctx.setLineWidth(3)
        if ring { ctx.strokeEllipse(in: CGRect(x: rx - 22, y: ry - 22, width: 44, height: 44)) }
        guard let out = ctx.makeImage() else { return nil }
        return ScreenCapture.encodeJPEG(out)
    }

    /// Asks the judge. Throws when there is no usable verdict within `timeout` seconds.
    public static func judge(
        client: HoloClient, model: String, request: String, action: String,
        crop: Data, timeout: TimeInterval = 2.5
    ) async throws -> Verdict {
        var options = HoloClient.Options()
        options.model = model
        options.thinking = false
        options.maxTokens = 128
        options.tag = "judge"
        // The verdict is read as soon as it closes; the few tokens after it are read too instead of
        // cancelling the stream: over HTTP/1.1 a cancel closes the connection, and the next judgment then
        // paid ~0.31 s to open a new one (measured: 27 of 29 judgments).
        options.letFinish = true
        let msgs = messages(request: request, action: action, crop: crop)
        return try await withThrowingTaskGroup(of: Verdict.self) { group in
            group.addTask {
                for try await event in client.stream(messages: msgs, tools: [tool], options: options) {
                    if case .toolCall(let call) = event, call.name == "verdict", let v = verdict(call.args) { return v }
                }
                throw JudgeError.noVerdict
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1e9))
                throw JudgeError.late
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw JudgeError.noVerdict }
            return first
        }
    }

    /// The same with the best model that has room. When it is at its limit or down, another one gets the question once: a minute without
    /// requests left must not turn every click into a question.
    static func judge(client: HoloClient, pool: ModelPool, model: String, request: String, action: String, crop: Data) async throws -> (Verdict, model: String)
    {
        let first = pool.pick() ?? model
        pool.noteCall(first)
        do {
            return (try await judge(client: client, model: first, request: request, action: action, crop: crop), first)
        } catch let error as HoloClient.HoloError {
            if case .rateLimited(let after, let message) = error { pool.markLimited(first, retryAfter: after, message: message) }
            guard let second = pool.pick(excluding: [first]), second != first else { throw error }
            pool.noteCall(second)
            return (try await judge(client: client, model: second, request: request, action: action, crop: crop), second)
        }
    }

    static func verdict(_ args: [String: Any]) -> Verdict? {
        guard let name = args["effect"] as? String, let effect = ActionGate.Effect(rawValue: name.lowercased().trimmingCharacters(in: .whitespaces)) else {
            return nil
        }
        return Verdict(effect: effect, question: args["question"] as? String)
    }
}
