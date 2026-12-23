import DiveKit
import Sparkle

/// Keeps Hover up to date with Sparkle: it asks GitHub for the latest version, downloads it, and installs it when Hover quits,
/// or at once from "Restart to Update". Sparkle refuses an app that is not signed by H like this one.
/// Only a package has a feed (scripts/build.sh): a build from the source never replaces itself.
@MainActor final class Updater: NSObject, SPUUpdaterDelegate {
    static let available = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil

    /// The version that is downloaded and waits for Hover to quit.
    private(set) var ready: String? { didSet { if ready != oldValue { onChange?() } } }
    var onChange: (() -> Void)?
    private var controller: SPUStandardUpdaterController?
    private var installNow: (() -> Void)?
    private var retry: Timer?

    /// Nothing is sent on its own before the terms are accepted, or while the switch is off.
    private var allowed: Bool { Terms.accepted && Preferences.checkForUpdates }

    /// Checks now, then about once a day.
    func start() {
        guard Self.available, controller == nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        self.controller = controller
        // The same for everyone: Sparkle would otherwise send Hover's version, and macOS the user's languages.
        controller.updater.userAgentString = "Hover-update-check"
        controller.updater.httpHeaders = ["Accept-Language": "en"]
        follow(controller.updater)
        do { try controller.updater.start() } catch { return NSLog("Hover cannot update itself: \(error.localizedDescription)") }
        checkQuietly()
    }

    /// Call it when the terms are accepted or the switch changes.
    func refresh() {
        guard let updater = controller?.updater else { return }
        follow(updater)
        checkQuietly()
    }

    /// "Check for Updates…": Sparkle's window says what it finds.
    func check() { controller?.checkForUpdates(nil) }

    /// Installs the version that is ready and opens it.
    func restart() { installNow?() }

    private func follow(_ updater: SPUUpdater) {
        updater.automaticallyChecksForUpdates = allowed
        updater.automaticallyDownloadsUpdates = allowed
    }

    private func checkQuietly() {
        retry?.invalidate()
        guard allowed, ready == nil, let updater = controller?.updater, !updater.sessionInProgress else { return }
        updater.checkForUpdatesInBackground()
    }

    // MARK: Sparkle

    func updater(
        _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock installNow: @escaping () -> Void
    ) -> Bool {
        self.installNow = installNow
        ready = item.displayVersionString
        return true
    }

    /// Without a connection, Sparkle would wait for the next day: ask again an hour later.
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        guard let code = (error as NSError?)?.code, [Int(SUError.appcastError.rawValue), Int(SUError.downloadError.rawValue)].contains(code)
        else { return }
        retry?.invalidate()
        retry = Timer.scheduledTimer(withTimeInterval: 3600, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkQuietly() }
        }
    }
}
