import Foundation
@testable import DiveKit

/// Simulate the CLI in a private directory. No real credentials, network or audio.
func voiceConnectionChecks() async {
    let fm = FileManager.default
    let keyRequest = ScribeSession.request(auth: .key("manual-test"), terms: [])
    let tokenRequest = ScribeSession.request(auth: .token("one-time&only"), terms: [])
    check(
        keyRequest.value(forHTTPHeaderField: "xi-api-key") == "manual-test" && !keyRequest.url!.absoluteString.contains("manual-test"),
        "manual Scribe key is a header")
    let url = URLComponents(url: tokenRequest.url!, resolvingAgainstBaseURL: false)!
    check(url.host == "api.elevenlabs.io" && url.scheme == "wss" && url.path == "/v1/speech-to-text/realtime", "connect to Scribe realtime")
    check(tokenRequest.value(forHTTPHeaderField: "xi-api-key") == nil, "never send a key with a single-use token")
    check(url.queryItems?.filter { $0.name == "token" } == [URLQueryItem(name: "token", value: "one-time&only")], "encode one token for one WebSocket")
    check(Vault.gradium.link?.host == "studio.gradium.ai" && !Vault.gradium.required && !Vault.elevenLabs.required, "cloud speech is optional")

    typealias CLI = ElevenLabsConnection
    let tokenReply = Data(#"{"token":"temporary"}"#.utf8)
    var homes = Set<URL>()
    var calls: [CLI.Action] = []
    func store(_ home: URL) -> URL { home.appendingPathComponent("Library/Application Support/elevenlabs/auth-keyring.json") }
    func permissions(_ url: URL) -> Int? { (try? fm.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int }
    do {
        let first = try await CLI.authorize(previous: nil) { action, home in
            calls.append(action)
            homes.insert(home)
            let env = CLI.environment(home: home)
            check(env["HOME"] == home.path && env["FERN_CLI_CREDENTIAL_STORE"] == "file", "isolate the CLI from other accounts")
            check(
                env["ELEVENLABS_API_KEY"] == nil && env["ELEVENLABS_BASE_URL"] == nil && env["DO_NOT_TRACK"] == "1", "no inherited credentials or custom hosts")
            check(permissions(home) == 0o700, "private CLI home")
            switch action {
            case .login:
                check(action.arguments == ["auth", "login"], "use the official browser flow")
                try fm.createDirectory(at: store(home).deletingLastPathComponent(), withIntermediateDirectories: true)
                try "first-session".write(to: store(home), atomically: true, encoding: .utf8)
                return Data()
            case .token:
                check(action.arguments.contains("realtime_scribe"), "verify speech permissions before saving")
                return tokenReply
            }
        }
        check(first.session == "first-session" && first.token == "temporary", "separate session from short-lived token")
        check(homes.count == 1 && calls == [.login, .token], "one browser login followed by Scribe verification")
        let next = try await CLI.authorize(previous: first.session) { action, home in
            check(action == .token && homes.insert(home).inserted, "a fresh workspace without a second login")
            check(permissions(store(home)) == 0o600, "private CLI session")
            let saved = try String(contentsOf: store(home), encoding: .utf8)
            check(saved == first.session, "restore only this app’s session")
            try "updated-session".write(to: store(home), atomically: true, encoding: .utf8)
            return tokenReply
        }
        check(next.session == "updated-session", "preserve a rotated session")
    } catch { check(false, "successful CLI login and refresh") }
    do {
        _ = try await CLI.authorize(previous: nil) { _, home in
            homes.insert(home)
            throw CancellationError()
        }
        check(false, "cancel should stop login")
    } catch { check(error is CancellationError, "cancellation propagates") }
    do {
        _ = try await CLI.authorize(previous: "session") { _, home in
            homes.insert(home)
            return Data(#"{"token":""}"#.utf8)
        }
        check(false, "empty token should be rejected")
    } catch { check(error as? CLI.Failure == .token, "no connection on empty token") }
    check(homes.allSatisfy { !fm.fileExists(atPath: $0.path) }, "remove temporary state after success, cancellation and failure")
}
