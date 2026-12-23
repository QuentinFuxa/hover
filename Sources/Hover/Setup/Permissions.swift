import AppKit
import AVFoundation
import SwiftUI

/// The macOS permissions Hover needs, how to read each one and how to ask for it, in the order setup asks.
/// Screen Recording comes last: it only applies once Hover reopens. A new permission is one more case.
enum PermissionKind: String, CaseIterable, Identifiable {
    case accessibility, microphone, screen

    var id: String { rawValue }

    var title: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .screen: return "Screen Recording"
        case .microphone: return "Microphone"
        }
    }
    var why: String {
        switch self {
        case .accessibility: return "Move the pointer, click and type for you."
        case .screen: return "See your screen, to know where to act."
        case .microphone: return "Hear you when you talk to it."
        }
    }
    var symbol: String {
        switch self {
        case .accessibility: return "cursorarrow.motionlines"
        case .screen: return "rectangle.dashed.badge.record"
        case .microphone: return "mic"
        }
    }
    var settingsURL: URL {
        let pane: String
        switch self {
        case .accessibility: pane = "Privacy_Accessibility"
        case .screen: pane = "Privacy_ScreenCapture"
        case .microphone: pane = "Privacy_Microphone"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
    }

    enum State: Equatable { case granted, denied, notAsked }

    var state: State {
        switch self {
        case .accessibility: return AXIsProcessTrusted() ? .granted : .notAsked
        case .screen: return CGPreflightScreenCaptureAccess() ? .granted : .notAsked
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return .granted
            case .denied, .restricted: return .denied
            default: return .notAsked
            }
        }
    }

    /// Asks macOS, then opens the right place when the answer needs the user.
    @MainActor func request() {
        forgetStaleGrant()
        switch self {
        case .accessibility:
            // Adds Hover to the list (switched off); the user turns it on, or drags it in.
            Self.registerAccessibility()
            NSWorkspace.shared.open(settingsURL)
            DragHelper.shared.show(for: self)
        case .screen:
            _ = CGRequestScreenCaptureAccess()
            NSWorkspace.shared.open(settingsURL)
            DragHelper.shared.show(for: self)
        case .microphone:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { _ in }
            } else {
                NSWorkspace.shared.open(settingsURL)
            }
        }
    }
}

// MARK: grants left by another build

extension PermissionKind {
    @MainActor private static var cleared: Set<PermissionKind> = []

    /// The service name `tccutil` uses, for the permissions granted by a switch in System Settings.
    private var tccService: String? {
        switch self {
        case .accessibility: return "Accessibility"
        case .screen: return "ScreenCapture"
        case .microphone: return nil
        }
    }

    /// macOS ties a grant to the code signature. After an update signed differently, System Settings still shows
    /// Hover switched on, yet macOS refuses it and toggling the switch changes nothing. Removing the old entry lets
    /// this build register its own. Once per launch: a new Screen Recording grant reads as missing until Hover
    /// reopens, and a second click must not remove it.
    @MainActor fileprivate func forgetStaleGrant() {
        // Without a bundle identifier, tccutil would reset the permission for every app.
        guard state != .granted, let service = tccService, let id = Bundle.main.bundleIdentifier, !id.isEmpty,
            Self.cleared.insert(self).inserted
        else { return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        task.arguments = ["reset", service, id]
        do {
            try task.run()
            task.waitUntilExit()
            if task.terminationStatus != 0 { NSLog("Hover: tccutil could not reset %@ (%d)", service, task.terminationStatus) }
        } catch {
            NSLog("Hover: could not run tccutil: %@", error.localizedDescription)
        }
    }
}

// MARK: the Accessibility list

extension PermissionKind {
    static let registerAccessibilityFlag = "--register-accessibility"

    /// macOS adds an app to the list only at a process's first check. Hover made its own at launch, so after
    /// `forgetStaleGrant` removed the entry, asking again here would leave the list without Hover. A second, brief
    /// process makes a first check, which macOS counts as Hover's.
    @MainActor fileprivate static func registerAccessibility() {
        guard !AXIsProcessTrusted(), let hover = Bundle.main.executableURL else { return }
        let task = Process()
        task.executableURL = hover
        task.arguments = [registerAccessibilityFlag]
        do {
            try task.run()
            task.waitUntilExit()
        } catch {
            NSLog("Hover: could not add itself to the Accessibility list: %@", error.localizedDescription)
        }
    }
}

// MARK: the drag helper

/// Next to System Settings, a small panel holding Hover's icon: drag it into the list to allow it,
/// the way Granola does. It closes by itself once the permission is granted.
@MainActor final class DragHelper {
    static let shared = DragHelper()
    private var panel: NSPanel?
    private var watch: Timer?
    private var kind: PermissionKind?

    func show(for kind: PermissionKind) {
        self.kind = kind
        let view = Themed { DragHelperView(kind: kind, close: { [weak self] in self?.close() }) }
        let host = NSHostingView(rootView: view)
        host.safeAreaRegions = []  // no empty band for the hidden title bar
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 196)
        let panel =
            self.panel
            ?? {
                let p = NSPanel(
                    contentRect: host.frame, styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                    backing: .buffered, defer: false)
                p.titlebarAppearsTransparent = true
                p.titleVisibility = .hidden
                p.standardWindowButton(.closeButton)?.isHidden = true
                p.standardWindowButton(.miniaturizeButton)?.isHidden = true
                p.standardWindowButton(.zoomButton)?.isHidden = true
                p.isMovableByWindowBackground = true
                p.level = .floating
                p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                p.hidesOnDeactivate = false
                return p
            }()
        panel.contentView = host
        panel.setContentSize(host.frame.size)
        self.panel = panel
        place(panel)
        panel.orderFrontRegardless()
        // System Settings takes a moment to open: place the panel again next to its window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in if let p = self?.panel { self?.place(p) } }
        watch?.invalidate()
        watch = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let kind = self.kind else { return }
                if kind.state == .granted { self.close() }
            }
        }
    }

    func close() {
        watch?.invalidate(); watch = nil
        panel?.orderOut(nil)
        kind = nil
    }

    /// To the right of the System Settings window when it can be found, else bottom right of the screen.
    private func place(_ panel: NSPanel) {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let size = panel.frame.size
        if let frame = Self.systemSettingsFrame(), let s = NSScreen.screens.first(where: { $0.frame.intersects(frame) }) ?? NSScreen.main {
            var x = frame.maxX + 16
            if x + size.width > s.visibleFrame.maxX { x = frame.minX - size.width - 16 }
            let y = max(s.visibleFrame.minY + 20, frame.midY - size.height / 2)
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.maxX - size.width - 24, y: screen.visibleFrame.minY + 24))
        }
    }

    /// System Settings' main window, in AppKit coordinates (window bounds need no permission).
    static func systemSettingsFrame() -> NSRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let primary = NSScreen.screens.first?.frame.height ?? 0
        for w in list {
            // By bundle identifier: the window's owner name is localized.
            guard let pid = w[kCGWindowOwnerPID as String] as? Int32,
                NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.systempreferences",
                (w[kCGWindowLayer as String] as? Int) == 0,
                let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                let x = b["X"], let y = b["Y"], let width = b["Width"], let height = b["Height"], width > 300
            else { continue }
            return NSRect(x: x, y: primary - y - height, width: width, height: height)
        }
        return nil
    }
}

struct DragHelperView: View {
    @Environment(\.palette) private var p
    let kind: PermissionKind
    let close: () -> Void
    /// Snapshots cannot draw an AppKit view (they show a placeholder over the card): leave it out.
    var snapshot = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Allow \(kind.title)")
                .font(SetupTheme.sans(14, .semibold)).foregroundStyle(p.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .trailing) {
                    Button(action: close) {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(p.faint)
                    }.buttonStyle(.plain)
                }
            Text(
                kind == .accessibility
                    ? "Drag Hover into the list, then turn it on."
                    : "Drag Hover into the list, turn it on, then reopen Hover when asked."
            )
            .font(SetupTheme.sans(12.5)).foregroundStyle(p.soft)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                // Driven by the clock: a repeating animation started in onAppear also animated the first layout,
                // and the icon drifted out of its card.
                TimelineView(.animation) { time in
                    Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                        .resizable()
                        .frame(width: 64, height: 64)
                        .offset(x: 3 - 3 * cos(time.date.timeIntervalSinceReferenceDate * .pi / 0.9))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Hover").font(SetupTheme.sans(13, .semibold)).foregroundStyle(p.ink)
                    Text("Drag me").font(SetupTheme.sans(12)).foregroundStyle(p.faint)
                }
                Spacer()
                Image(systemName: "arrow.left").font(.system(size: 15, weight: .medium)).foregroundStyle(p.accent)
                    .opacity(0.9)
            }
            .padding(12)
            // The whole card is the drag source, grabbed on the first click.
            .overlay { if !snapshot { AppIconDragSource() } }
            .panel(10)
            .borderBeam(10)
        }
        .padding(16)
        .frame(width: 300, height: 196, alignment: .topLeading)
        .background(p.ground)
    }
}

/// The app's icon as a drag source: what you drop is Hover.app itself, which the privacy lists accept.
struct AppIconDragSource: NSViewRepresentable {
    func makeNSView(context: Context) -> DragIconView { DragIconView() }
    func updateNSView(_ nsView: DragIconView, context: Context) {}
}

final class DragIconView: NSView, NSDraggingSource {
    private let icon = NSApp.applicationIconImage ?? NSImage()
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    // The panel never becomes active (System Settings stays in front): without these, the first click
    // only selected the panel and the drag needed a second one.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func shouldDelayWindowOrdering(for event: NSEvent) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
        let at = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: at.x - 32, y: at.y - 32, width: 64, height: 64), contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link, .generic] : []
    }
}
