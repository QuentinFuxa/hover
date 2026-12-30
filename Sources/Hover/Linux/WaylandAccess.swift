#if os(Linux)
    import AppKit
    import DiveKit

    /// On Wayland, no program sees the other windows or clicks on them by itself. On GNOME, Hover comes with an extension that does it for Hover
    /// alone, once the user has said yes.
    @MainActor enum WaylandAccess {
        static var now: WaylandExtension.State { WaylandExtension.state }

        /// Asks what is missing. True once Hover can work.
        static func asked() async -> Bool {
            switch now {
            case .ready: return true
            case .otherDesktop:
                await Dialog.tell(
                    "Hover needs GNOME or an X11 session",
                    "This desktop runs on Wayland, where Hover works on GNOME only for now. Log out, choose a session named “Xorg” or “X11” on the login screen, then open Hover again."
                )
                return false
            case .refused:
                await Dialog.tell(
                    "Hover's extension does not work here",
                    "It is on, but this version of GNOME did not accept it. Update Hover, then open it again."
                )
                return false
            case .off, .newer: break
            }
            let yes = await Dialog.ask(
                "Let Hover use this computer?",
                "GNOME does not let a program see the other windows or click for you. Hover comes with an extension of GNOME for that, which answers Hover only. While Hover works, it can see your screen and your windows, and use the pointer and the keyboard. You can turn it off at any time in the Extensions app.",
                choices: [.no("Quit"), .yes("Allow")])
            guard yes == 1, WaylandExtension.turnOn() else { return false }
            for _ in 0..<25 {
                if now == .ready { return true }
                if now == .newer { break }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            await Dialog.tell("Log out once", "GNOME will know Hover's extension the next time you log in. Log out, log in again, then open Hover.")
            return false
        }
    }
#endif
