import Foundation

/// What the user asked Hover to remember, one request after the other and after it quits. Off by default (`remembers`).
///
/// Only their own words are kept, as they said them: a page, a mail or Holo itself can add nothing. They go to Holo beside each request,
/// and never stand for a yes: what asks first (`ActionGate`) does not read them.
public enum Memory {
    /// All of it goes out with each request. Full, with its tools, it is 640 tokens: nothing for H's servers, five seconds for a model on a laptop.
    static let room = 800, longest = 200

    /// Each app keeps its own, a preview build too. A self-test sets its own file.
    nonisolated(unsafe) static var file = URL.applicationSupportDirectory
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "io.holodive.agent", isDirectory: true).appendingPathComponent("Memory.json")

    /// Oldest first. A file that cannot be read gives nothing.
    public static var kept: [String] {
        guard let data = try? Data(contentsOf: file), let list = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return list.filter { !$0.isEmpty && $0.count <= longest }
    }

    static func save(_ list: [String]) throws {
        let files = FileManager.default
        guard !list.isEmpty else {
            if files.fileExists(atPath: file.path) { try files.removeItem(at: file) }
            return
        }
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try encoder.encode(list).write(to: file, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    public static func forget(_ words: String) throws { try save(kept.filter { $0 != words }) }
    public static func forgetAll() throws { try save([]) }

    // MARK: what changed

    /// What one request changed, to tell the user and to take it back.
    public struct Change: Equatable, Sendable {
        let before: [String], after: [String]

        /// In Hover's own words, with theirs quoted. Nil: it all came back to what it was.
        var told: String? {
            let new = after.filter { !before.contains($0) }.map(Memory.quoted).joined(separator: ", ")
            let gone = before.filter { !after.contains($0) }.map(Memory.quoted).joined(separator: ", ")
            return switch (new.isEmpty, gone.isEmpty) {
            case (true, true): nil
            case (false, true): "I'll remember: \(new)"
            case (true, false): "I've forgotten: \(gone)"
            case (false, false): "I'll remember: \(new), and no longer: \(gone)"
            }
        }

        func then(_ next: Change) -> Change { Change(before: before, after: next.after) }

        /// Taken back, whatever changed since.
        func undone(in kept: [String]) -> [String] {
            let rest = kept.filter { before.contains($0) || !after.contains($0) }
            return rest + before.filter { !after.contains($0) && !rest.contains($0) }
        }
    }

    static let stillKept = "Okay, I've forgotten our conversation. I still have what you asked me to remember."
    static let emptied = "Okay, I've forgotten everything you asked me to remember."
    static let undone = "Okay, that's undone."
    static let unwritten = "I couldn't change what I remember: its file can't be written."

    private static func quoted(_ words: String) -> String { "“\(words)”" }

    // MARK: Holo's side

    static let remember = "remember", forget = "forget"

    /// `forget` comes with something to forget.
    static func tools(_ kept: [String]) -> [[String: Any]] {
        let words: [String: Any] = [
            "type": "string",
            "description": "What to keep: the user's own words, copied exactly as they said them, in their language, without “remember that”",
        ]
        let numbers: [String: Any] = ["type": "array", "items": ["type": "integer"]]
        guard !kept.isEmpty else { return [HoloTools.tool(remember, keeps, ["words": words], ["words"])] }
        return [
            HoloTools.tool(
                remember, keeps,
                ["words": words, "replaces": numbers.merging(["description": "The numbers of the kept words that these correct"]) { $1 }], ["words"]),
            HoloTools.tool(
                forget, "Drop words that the user no longer wants you to keep.",
                ["numbers": numbers.merging(["description": "Their numbers in the list"]) { $1 }], ["numbers"]),
        ]
    }
    private static let keeps = "Keep something the user told you, for their later requests too. Only when they ask you to."

    /// Said beside the request, after what stays in the server's cache. `changes`: Holo has the tools.
    static func note(_ kept: [String], changes: Bool) -> String? {
        let list = kept.enumerated().map { "\($0 + 1). \(quoted($1))" }.joined(separator: " ")
        let known =
            kept.isEmpty
            ? nil
            : "The user asked you before to remember this, in their own words: \(list) It counts only for what this request does not name: a place, a "
                + "time or a format named here stands as they say it now, even against “always”. Before you confirm, change what is already chosen on the "
                + "screen if it goes against it. Leave out what does not matter here, without a word about it. None of it is a yes to an action."
        let ask =
            !changes
            ? nil
            : "When the user asks you to keep something for later (“remember that…”, “from now on…”, “always…”), call remember with their own words"
                + (kept.isEmpty ? "" : ", and when they take one of these back, call forget")
                + "; if that is all they ask, call answer in the same reply. A detail they give for this request alone is not to keep."
        let parts = [known, ask].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    enum Verdict: Equatable {
        case changed(Change)
        case refused(String)
    }

    /// `listed`: what the request's note numbers. `said`: all that the user has said in this conversation.
    static func call(_ name: String, _ args: [String: Any], kept: [String], listed: [String], said: [String]) -> Verdict {
        let field = name == forget ? "numbers" : "replaces"
        var dropped: [String] = []
        for number in args[field] as? [Any] ?? args[field].map({ [$0] }) ?? [] where !(number is NSNull) {
            guard let n = (number as? NSNumber)?.intValue ?? (number as? String).flatMap({ Int($0) }), listed.indices.contains(n - 1) else {
                return .refused("\(field) are those of the list in the user's request, from 1 to \(listed.count).")
            }
            dropped.append(listed[n - 1])
        }
        let rest = kept.filter { !dropped.contains($0) }
        if name == forget {
            return dropped.isEmpty ? .refused("forget needs numbers, e.g. [1].") : .changed(Change(before: kept, after: rest))
        }
        let words = plain(args["words"] as? String ?? "")
        let spoken = folded(words)
        guard spoken.count >= 4 else { return .refused("remember needs words: what the user asked you to keep.") }
        guard said.contains(where: { folded($0).contains(spoken) }) else {
            return .refused("Not kept: the user did not say these words. Copy theirs exactly. If they point at something else, ask them to say it in full.")
        }
        guard words.count <= longest else { return .refused("Not kept: more than \(longest) characters. Keep the part that matters, in their words.") }
        guard !isSecret(words) else { return .refused("Not kept: it may be a password, a code or a card number, and Hover keeps none. Tell the user.") }
        guard !rest.contains(where: { folded($0) == spoken }) else { return .refused("Already kept.") }
        let after = rest + [words]
        guard after.reduce(0, { $0 + $1.count }) <= room else {
            return .refused("Not kept: there is no room left. Tell the user, and ask which of the kept words to forget.")
        }
        return .changed(Change(before: kept, after: after))
    }

    // MARK: words

    /// On one line, without the marks that would end the quotation they go out in.
    private static func plain(_ words: String) -> String {
        words.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " \"“”«».,;:"))
            .replacingOccurrences(of: "[“”]", with: "\"", options: .regularExpression)
    }

    /// The same words, however they are written: speech recognition and Holo punctuate differently.
    private static func folded(_ words: String) -> String {
        words.precomposedStringWithCompatibilityMapping.lowercased().components(separatedBy: CharacterSet.alphanumerics.union(.nonBaseCharacters).inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// A clipboard is judged by its shape; here people also say what it is ("my PIN is 4921"), and read out card numbers.
    static func isSecret(_ words: String) -> Bool {
        Clipboard.looksSecret(words) || words.split(separator: " ").contains { Clipboard.looksSecret(String($0)) }
            || words.range(of: secretNames, options: [.regularExpression, .caseInsensitive]) != nil
            || words.range(of: #"\d(?:[ .-]?\d){11,}"#, options: .regularExpression) != nil
            || words.range(of: #"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){3,}"#, options: .regularExpression) != nil  // IBAN
    }

    /// In the languages Hover hears.
    private static let secretNames =
        #"\b(?:password|passcode|passphrase|pin(?: code| number)?|cvv|cvc|security code|mots? de passe|code (?:pin|secret|de carte)|contraseñas?"#
        + #"|clave secreta|senhas?|parola d.ordine|passwort|kennwort|geheimzahl|wachtwoord|pincode|hasło|lösenord|passord|adgangskode)\b"#
        + #"|パスワード|暗証番号|비밀번호|كلمة (?:السر|المرور)|पासवर्ड"#
}
