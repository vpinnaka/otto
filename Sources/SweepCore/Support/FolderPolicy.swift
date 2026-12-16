import Foundation

/// Why Otto won't organize or scan a folder the user picked.
public enum FolderRejection: Error, Equatable, Sendable, LocalizedError {
    case notFound
    case notAFolder
    case homeFolder
    case containsHomeFolder
    case library
    case hiddenLocation
    case trash
    case outsideUserSpace
    case insidePackage(String)
    case sourceRepository

    public var errorDescription: String? {
        switch self {
        case .notFound: "That folder doesn't exist any more."
        case .notAFolder: "That isn't a folder."
        case .homeFolder: "Pick a folder inside your home folder rather than the home folder itself."
        case .containsHomeFolder: "That folder contains your whole home folder. Pick something more specific."
        case .library: "The Library folder holds app data and settings, so \(Brand.name) leaves it alone."
        case .hiddenLocation: "Hidden folders usually hold settings for other tools, so \(Brand.name) leaves them alone."
        case .trash: "\(Brand.name) never touches the Trash."
        case .outsideUserSpace: "\(Brand.name) only works in your home folder and on other drives, not in system locations."
        case .insidePackage(let name): "That folder is inside “\(name)”, which macOS treats as a single item."
        case .sourceRepository: "That folder is a source-code repository. Sorting its files by type would break the project."
        }
    }
}

/// Decides which folders the organizer and the duplicate finder may work in.
public struct FolderPolicy: Sendable {

    public enum Purpose: Sendable {
        /// Files directly in the folder will be moved into subfolders.
        case organize
        /// The folder tree will be read; removals are chosen later, one file at a time.
        case duplicateScan
    }

    public let home: URL

    public init(home: URL) {
        self.home = home
    }

    /// Extensions macOS shows as a single item even though they're folders.
    static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "plugin", "kext", "appex", "xpc", "pkg", "mpkg",
        "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "theater",
        "logicx", "band", "xcodeproj", "xcworkspace", "xcarchive", "playground",
        "sparsebundle", "rtfd", "pages", "numbers", "key", "download", "lproj",
    ]

    /// Returns the folder's resolved location, or throws the reason it's off limits.
    @discardableResult
    public func validate(_ folder: URL, for purpose: Purpose) throws -> URL {
        guard PathSafety.status(of: folder) != nil else { throw FolderRejection.notFound }
        let resolved = PathSafety.canonical(folder)
        guard let status = PathSafety.status(of: resolved), status.isDirectory else {
            throw FolderRejection.notAFolder
        }
        if PathSafety.isInTrash(resolved) { throw FolderRejection.trash }

        let resolvedHome = PathSafety.canonical(home)
        switch PathSafety.relation(of: resolved, to: resolvedHome) {
        case .same:
            if purpose == .organize { throw FolderRejection.homeFolder }
        case .inside:
            let relative = Array(resolved.pathComponents.dropFirst(resolvedHome.pathComponents.count))
            if relative.first == "Library" { throw FolderRejection.library }
            if relative.contains(where: { $0.hasPrefix(".") }) { throw FolderRejection.hiddenLocation }
        case .outside:
            if PathSafety.isInside(resolvedHome, resolved) { throw FolderRejection.containsHomeFolder }
            let parts = resolved.pathComponents            // ["/", "Volumes", "Backup", …]
            let onOtherVolume = parts.count >= 3 && parts[1] == "Volumes"
            let inShared = parts.count >= 4 && parts[1] == "Users" && parts[2] == "Shared"
            guard onOtherVolume || inShared else { throw FolderRejection.outsideUserSpace }
        }

        for component in resolved.pathComponents {
            let ext = (component as NSString).pathExtension.lowercased()
            if FolderPolicy.packageExtensions.contains(ext) {
                throw FolderRejection.insidePackage(component)
            }
        }

        if purpose == .organize, isInsideRepository(resolved, stopAt: resolvedHome) {
            throw FolderRejection.sourceRepository
        }
        return resolved
    }

    /// `true` when `folder` or one of its ancestors has a `.git`. The home folder itself
    /// isn't consulted: people who version their dot-files there still get to organize
    /// Downloads.
    private func isInsideRepository(_ folder: URL, stopAt boundary: URL) -> Bool {
        var current = folder.path
        while current != boundary.path {
            let marker = URL(fileURLWithPath: current).appendingPathComponent(".git")
            if PathSafety.status(of: marker) != nil { return true }
            let parent = (current as NSString).deletingLastPathComponent
            if parent == current || parent.isEmpty { return false }
            current = parent
        }
        return false
    }
}
