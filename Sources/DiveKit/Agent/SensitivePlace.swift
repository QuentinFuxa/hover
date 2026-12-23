import Foundation

/// A bank, a password manager, a health record: Hover does nothing there. It tells the user to do the next steps, waits, and goes on by
/// itself once they have left.
struct SensitivePlace: Equatable {
    /// "mabanque.bnpparibas", "1Password". Nil: the address is not readable any more.
    let name: String?
    /// A page in a browser, which keeps it when another app comes to the front. A password manager is left with its window.
    let isSite: Bool
    let pid: pid_t

    /// One sentence, in the language of the request.
    func ask(_ request: String) -> (text: String, french: Bool) {
        let french = HumanCheck.ask(request).french
        if french {
            return (
                "\(name ?? "Cette page") : c’est à vous. Faites les étapes suivantes vous-même, je reprends dès que vous quittez \(isSite ? "ce site" : "cette app").",
                true
            )
        }
        return (
            "\(name ?? "This page") is yours alone. Please do the next steps yourself: I’ll carry on when you leave \(isSite ? "the site" : "the app").", false
        )
    }

    /// Told to Holo once they have left.
    static let left =
        "The user was on a page that is theirs alone, did what they wanted there, and left it. Do not go back there. Look at this screen and go on with "
        + "the rest of the task; if nothing is left to do, answer."
    /// Told to Holo when the user spoke while still there.
    static let stays =
        "The page in front is still one that is the user's alone: you cannot see it or act on it. Follow their latest words: open another app or page, or answer."
    static let tooMany = "This keeps coming back to a page that is yours alone. Do that part yourself, then ask me for the rest."
}
