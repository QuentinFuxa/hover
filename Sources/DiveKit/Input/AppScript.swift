import AppKit
import Foundation

/// An app worked through its scripting interface: one of Hover's fixed scripts, run by osascript with its data as JSON.
enum AppScript {
    struct Target: Sendable, Equatable { let bundleID: String, name: String, pid: pid_t }

    /// The app in front if it is one of these, unless its window or the app is hidden from Holo.
    static func inFront(_ apps: [String: String]) -> Target? {
        guard let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier, let name = apps[id],
            !HiddenApps.hides(id), HiddenWindows.front == nil
        else { return nil }
        return Target(bundleID: id, name: name, pid: app.processIdentifier)
    }

    /// Asks macOS whether Hover may control the app; the first time, it asks the user.
    private static func allowed(_ target: Target) -> OSStatus {
        var address = AEAddressDesc()
        var pid = target.pid
        guard AECreateDesc(DescType(typeKernelProcessID), &pid, MemoryLayout<pid_t>.size, &address) == noErr else { return OSStatus(procNotFound) }
        defer { AEDisposeDesc(&address) }
        return AEDeterminePermissionToAutomateTarget(&address, typeWildCard, typeWildCard, true)
    }

    /// `slow`: what Holo is told when the app does not answer.
    static func run(
        _ source: String, _ query: [String: Any], in target: Target, slow: String, explain: (String) -> String
    ) async throws -> [String: Any] {
        if let reached = await InputDriver.reached { reached("script"); throw InputError("a self-test") }
        let status = await Task.detached(priority: .userInitiated) { allowed(target) }.value
        try Task.checkCancellation()
        guard status == noErr else {
            throw InputError(
                "macOS does not let Hover control \(target.name). Tell the user: System Settings, Privacy & Security, Automation, Hover, turn on "
                    + "\(target.name). Until then, work with the screen.")
        }
        var q = query
        q["app"] = target.bundleID
        q["windows"] = windows(of: target.pid)
        let reply = try await osascript(source, try JSONSerialization.data(withJSONObject: q), slow: slow)
        guard let out = try? JSONSerialization.jsonObject(with: reply) as? [String: Any] else { throw InputError("\(target.name) gave no readable answer.") }
        if let error = out["error"] as? String { throw InputError(explain(error)) }
        return out
    }

    /// The numbers of the app's windows on screen, front first.
    private static func windows(of pid: pid_t) -> [Int] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }
            .compactMap { $0[kCGWindowNumber as String] as? Int }
    }

    private static func osascript(_ source: String, _ input: Data, slow: String) async throws -> Data {
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", source]
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw InputError("Could not reach the app.") }
        // Both ends are drained off this task: a long answer fills a pipe, and a full pipe stops the script.
        let reading = Task.detached { stdout.fileHandleForReading.readDataToEndOfFile() }
        Task.detached {
            try? stdin.fileHandleForWriting.write(contentsOf: input); try? stdin.fileHandleForWriting.close()
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        while process.isRunning {
            if Task.isCancelled || ContinuousClock.now >= deadline {
                process.terminate()
                try Task.checkCancellation()
                throw InputError(slow)
            }
            try? await Task.sleep(for: .milliseconds(15))
        }
        return await reading.value
    }
}
