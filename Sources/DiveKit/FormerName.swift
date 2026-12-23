import Foundation

/// The app was called HoloPrime. Its bundle identifier has not changed, so settings, Vault keys and macOS permissions
/// carry over by themselves; the files kept under the old name are moved once.
public enum FormerName {
    public static func moveFiles() { moveFiles(in: URL.libraryDirectory) }

    static func moveFiles(in library: URL) {
        let files = FileManager.default
        for folder in ["Application Support", "Logs"] {
            let old = library.appendingPathComponent("\(folder)/HoloPrime")
            let new = library.appendingPathComponent("\(folder)/Hover")
            guard files.fileExists(atPath: old.path), !files.fileExists(atPath: new.path) else { continue }
            try? files.moveItem(at: old, to: new)
        }
    }
}
