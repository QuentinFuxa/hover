import Foundation

/// Asks GitHub whether a newer Hover is published, so the menus can say so. It downloads and installs nothing, and every
/// failure is silent: no connection, no release yet, an answer it cannot read.
@MainActor public final class UpdateCheck {
    /// The newer version, and its page on GitHub.
    public struct Update: Equatable, Sendable {
        public let version: String
        public let page: URL
    }

    /// The three numbers `0.1.5 (3a9a668b-dirty)` or `v0.1.5-preview` starts with; nil for anything else.
    struct Version: Comparable {
        let numbers: [Int]

        init?(_ text: String) {
            guard let found = text.range(of: #"^v?\d+\.\d+\.\d+(?=$|[ +-])"#, options: .regularExpression) else { return nil }
            numbers = text[found].drop { $0 == "v" }.split(separator: ".").compactMap { Int($0) }
            guard numbers.count == 3 else { return nil }
        }

        static func < (a: Version, b: Version) -> Bool { a.numbers.lexicographicallyPrecedes(b.numbers) }
        var text: String { numbers.map(String.init).joined(separator: ".") }
    }

    typealias Transport = (URLRequest) async throws -> (Data, Int)

    /// What the menus say; nil when there is nothing newer.
    public private(set) var update: Update? { didSet { if update != oldValue { onChange?() } } }
    public var onChange: (() -> Void)?
    private let current: Version?
    private let send: Transport
    private var checkedAt: Date?
    private var timer: Timer?

    public convenience init() {
        self.init(version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String, send: UpdateCheck.ask)
    }

    init(version: String?, send: @escaping Transport) {
        current = version.flatMap(Version.init)
        self.send = send
    }

    /// Checks now, then about once a day, or an hour after a check that failed. The timer stands still while the Mac sleeps:
    /// it looks at the clock every hour.
    public func start() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer?.tolerance = 300
    }

    /// Call it when the terms are accepted or the switch changes. It returns at once.
    public func refresh() { Task { await run() } }

    /// Nothing is sent before the terms are accepted, or while the switch is off.
    private var allowed: Bool { Terms.accepted && Preferences.checkForUpdates }

    func run(at now: Date = Date()) async {
        guard allowed else {
            update = nil
            checkedAt = nil
            return
        }
        guard let current, Self.isDue(last: checkedAt, now: now) else { return }
        checkedAt = now
        guard let (answer, status) = try? await send(Self.request), status == 200 else {
            checkedAt = nil  // no answer: the next hourly look asks again, instead of the next day
            return
        }
        guard allowed else { return }
        update = Self.newer(than: current, in: answer)
    }

    /// A day on the clock. A clock set back by more than that does not stop the checks.
    static func isDue(last: Date?, now: Date) -> Bool { last.map { abs(now.timeIntervalSince($0)) >= 86_400 } ?? true }

    static let repository = "hcompai/hover"

    /// The release GitHub describes, if it is for everyone, newer, and on Hover's own pages.
    static func newer(than current: Version, in answer: Data) -> Update? {
        struct Release: Decodable { let tag_name: String; let html_url: String; let draft: Bool; let prerelease: Bool }
        guard let release = try? JSONDecoder().decode(Release.self, from: answer), !release.draft, !release.prerelease,
            let version = Version(release.tag_name), version > current,
            release.html_url.hasPrefix("https://github.com/\(repository)/"), let page = URL(string: release.html_url)
        else { return nil }
        return Update(version: version.text, page: page)
    }

    /// The same for everyone: macOS would otherwise add the version of the system and the user's languages.
    static var request: URLRequest {
        let latest = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
        var request = URLRequest(url: latest, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("Hover-update-check", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        return request
    }

    private static func ask(_ request: URLRequest) async throws -> (Data, Int) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
