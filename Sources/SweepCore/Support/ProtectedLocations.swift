import Foundation

/// The parts of a home folder that hold the user's own files and settings.
///
/// The cleaner works from an allow-list (see ``CleanupCategory``); this is the
/// second, independent check. If an allow-listed folder ever resolves into one of
/// these locations — through a symbolic link, say — the cleaner refuses it.
public struct ProtectedLocations: Sendable {

    public let home: URL
    public let folders: [URL]

    /// Relative to the home folder.
    public static let standardNames: [String] = [
        ".Trash",
        "Downloads", "Documents", "Desktop", "Pictures", "Movies", "Music", "Public",
        "Library/Mobile Documents",   // iCloud Drive
        "Library/CloudStorage",       // Dropbox, OneDrive, Google Drive…
        "Library/Application Support",
        "Library/Preferences",
        "Library/Containers",
        "Library/Group Containers",
        "Library/Mail",
        "Library/Messages",
        "Library/Keychains",
        "Library/Safari",
        "Library/Calendars",
        "Library/Photos",
    ]

    public init(home: URL, names: [String] = ProtectedLocations.standardNames) {
        self.home = home
        self.folders = names.map { home.appendingPathComponent($0, isDirectory: true) }
    }

    /// Why a permanent delete must not touch `url`, or `nil` when nothing here objects.
    ///
    /// A path is refused when it is a protected folder, sits inside one, or contains
    /// one. Comparison ignores letter case so the check can only err towards refusing.
    public func reasonToLeaveAlone(_ url: URL) -> String? {
        if PathSafety.isInTrash(url) {
            return "it is in the Trash"
        }
        if PathSafety.isSameOrInside(home, url, ignoringCase: true) {
            return "it contains the home folder"
        }
        for folder in folders {
            if PathSafety.isSameOrInside(url, folder, ignoringCase: true) {
                return "it is inside \(displayName(folder))"
            }
            if PathSafety.isInside(folder, url, ignoringCase: true) {
                return "it contains \(displayName(folder))"
            }
        }
        return nil
    }

    private func displayName(_ folder: URL) -> String {
        let homePath = home.path.hasSuffix("/") ? home.path : home.path + "/"
        return folder.path.hasPrefix(homePath) ? "~/" + folder.path.dropFirst(homePath.count) : folder.path
    }
}
