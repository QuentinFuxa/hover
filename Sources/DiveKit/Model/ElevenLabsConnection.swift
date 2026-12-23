import Foundation

/// The bundled ElevenLabs CLI handles browser consent, PKCE and token refresh. Only a
/// single-use Scribe token ever reaches the speech client. The CLI's own login is untouched.
public enum ElevenLabsConnection {
    static let account = "ElevenLabs OAuth"
    static var helper: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/elevenlabs") }
    public static var supported: Bool { Vault.enabled && FileManager.default.isExecutableFile(atPath: helper.path) }
    public static var connected: Bool { Vault.has(account) }
    @MainActor private static var busy = false

    public enum Failure: LocalizedError {
        case unavailable, cancelled, timeout, token, storage, busy

        public var errorDescription: String? {
            switch self {
            case .unavailable: return "Browser sign-in is unavailable in this build. Use Advanced."
            case .cancelled: return "Sign-in didn’t finish. Try again or use Advanced."
            case .timeout: return "ElevenLabs timed out. Please try again."
            case .token: return "Couldn’t start Scribe. Check your connection and speech access."
            case .storage: return "Hover couldn’t save the connection on this Mac. Check your free disk space and try again."
            case .busy: return "ElevenLabs is already connecting. Try again in a moment."
            }
        }
    }

    @MainActor public static func connect() async throws {
        guard !connected, Credentials.elevenLabsKey() == nil else { throw Failure.storage }
        _ = try await request(previous: nil)
    }

    @MainActor static func token() async throws -> String {
        guard let session = Vault.get(account) else { throw Failure.token }
        return try await request(previous: session)
    }

    @MainActor public static func check() async -> Vault.Check {
        do {
            _ = try await token()
            return .ok("Scribe is available")
        } catch { return .unreachable("Couldn’t verify Scribe access") }
    }

    @MainActor public static func disconnect() -> Bool { Vault.set(account, nil) }

    // Serialize refreshes. A late reply must never restore a disconnected account.
    @MainActor private static func request(previous: String?) async throws -> String {
        guard supported else { throw Failure.unavailable }
        guard !busy else { throw Failure.busy }
        busy = true
        defer { busy = false }
        let result = try await authorize(previous: previous, run: command)
        try Task.checkCancellation()
        guard Vault.get(account) == previous else { throw CancellationError() }
        if result.session != previous {
            guard Vault.set(account, result.session, replaceExisting: previous != nil) else { throw Failure.storage }
        }
        return result.token
    }

    enum Action {
        case login, token
        var arguments: [String] {
            switch self {
            case .login: return ["auth", "login"]
            case .token: return ["tokens", "single-use", "create", "--token-type", "realtime_scribe", "--format", "json", "--no-retry"]
            }
        }
    }

    static func decodeToken(_ data: Data) -> String? {
        struct Response: Decodable { let token: String }
        guard let token = try? JSONDecoder().decode(Response.self, from: data).token, !token.isEmpty, !token.contains(where: \.isWhitespace) else {
            return nil
        }
        return token
    }

    // Give the pinned CLI its own empty home. Its isolated file store exists only for this
    // invocation (0700 directory, 0600 file). Keep the opaque session in the Vault between runs.
    static func authorize(previous: String?, run: (Action, URL) async throws -> Data) async throws -> (token: String, session: String) {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("Hover-ElevenLabs-\(UUID().uuidString)", isDirectory: true)
        let store = home.appendingPathComponent("Library/Application Support/elevenlabs/auth-keyring.json")
        try fm.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: home) }
        try Task.checkCancellation()
        if let previous {
            try fm.createDirectory(at: store.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard fm.createFile(atPath: store.path, contents: Data(previous.utf8), attributes: [.posixPermissions: 0o600]) else { throw Failure.storage }
        } else {
            _ = try await run(.login, home)
        }
        try Task.checkCancellation()
        let data = try await run(.token, home)
        guard let token = decodeToken(data) else { throw Failure.token }
        guard let session = try? String(contentsOf: store, encoding: .utf8), !session.isEmpty else { throw Failure.storage }
        return (token, session)
    }

    static func environment(home: URL) -> [String: String] {
        [
            "HOME": home.path, "PATH": "/usr/bin:/bin", "FERN_CLI_CREDENTIAL_STORE": "file",
            "DO_NOT_TRACK": "1", "ELEVENLABS_VIA": "Hover", "ELEVENLABS_TIMEOUT_SECS": "12",
        ]
    }

    private static func command(_ action: Action, home: URL) async throws -> Data {
        let process = Process()
        process.executableURL = helper
        process.currentDirectoryURL = home
        process.environment = environment(home: home)
        process.arguments = action.arguments
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = action == .login ? FileHandle.nullDevice : output
        let deadline = ContinuousClock.now.advanced(by: .seconds(action == .login ? 180 : 15))
        do { try process.run() } catch { throw Failure.unavailable }
        defer {
            if process.isRunning { process.terminate(); process.waitUntilExit() }
        }
        while process.isRunning {
            if ContinuousClock.now >= deadline { throw Failure.timeout }
            try await Task.sleep(for: .milliseconds(40))
        }
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else { throw action == .login ? Failure.cancelled : Failure.token }
        return action == .login ? Data() : output.fileHandleForReading.readDataToEndOfFile()
    }
}
