import Foundation

public struct DuplicateOptions: Equatable, Sendable {
    /// Files smaller than this are ignored. Empty files are always ignored.
    public var minimumSize: Int64
    public var includeHidden: Bool
    /// Folder names that are never descended into: dependency and build folders are
    /// full of intentional copies, and removing one breaks the project around it.
    public var excludedFolderNames: Set<String>

    public static let developerFolders: Set<String> = [
        "node_modules", ".git", ".svn", ".hg", "Pods", "Carthage", ".build", "DerivedData",
        "__pycache__", ".venv", "venv", ".tox", "target", ".gradle", ".next", ".cache",
    ]

    public init(
        minimumSize: Int64 = 1024,
        includeHidden: Bool = false,
        excludedFolderNames: Set<String> = DuplicateOptions.developerFolders
    ) {
        self.minimumSize = minimumSize
        self.includeHidden = includeHidden
        self.excludedFolderNames = excludedFolderNames
    }
}

public struct DuplicateFile: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let size: Int64
    public let modified: Date
    public let created: Date?
    /// The file as it was when hashed. Removal re-checks against this.
    let fingerprint: FileStat

    /// When the file first appeared, as best the file system knows.
    public var age: Date { created ?? modified }
}

/// Two or more files with byte-for-byte identical contents.
public struct DuplicateGroup: Identifiable, Hashable, Sendable {
    /// SHA-256 of the contents.
    public let id: String
    public let size: Int64
    /// Oldest first.
    public let files: [DuplicateFile]

    /// Space that comes back if all but one copy goes.
    public var reclaimableBytes: Int64 { size * Int64(max(0, files.count - 1)) }
}

public enum KeepRule: String, CaseIterable, Codable, Sendable {
    case oldest, newest, shortestPath

    public var title: String {
        switch self {
        case .oldest: "Keep the oldest copy"
        case .newest: "Keep the newest copy"
        case .shortestPath: "Keep the copy with the shortest path"
        }
    }
}

extension DuplicateGroup {
    /// The copy `rule` would keep. Ties fall back to the shorter, then alphabetically first, path.
    public func keeper(by rule: KeepRule) -> DuplicateFile {
        func byPath(_ a: DuplicateFile, _ b: DuplicateFile) -> Bool {
            (a.url.path.count, a.url.path) < (b.url.path.count, b.url.path)
        }
        let best: DuplicateFile?
        switch rule {
        case .oldest:
            best = files.min { $0.age != $1.age ? $0.age < $1.age : byPath($0, $1) }
        case .newest:
            best = files.min { $0.age != $1.age ? $0.age > $1.age : byPath($0, $1) }
        case .shortestPath:
            best = files.min(by: byPath)
        }
        return best ?? files[0]
    }

    /// Every copy except the one `rule` keeps.
    public func suggestedRemovals(by rule: KeepRule) -> [DuplicateFile] {
        let kept = keeper(by: rule)
        return files.filter { $0.id != kept.id }
    }
}

public struct DuplicateScanStats: Equatable, Sendable {
    public var filesExamined = 0
    public var bytesHashed: Int64 = 0
    public var skippedTooSmall = 0
    public var skippedSymbolicLinks = 0
    /// iCloud/Dropbox files whose contents aren't on this Mac. Hashing would download them.
    public var skippedCloudOnly = 0
    public var skippedUnreadable = 0
    /// Extra names for a file already counted (hard links). Removing one frees nothing.
    public var hardLinksCollapsed = 0

    public init() {}
}

public struct DuplicateScanResult: Sendable {
    /// Most reclaimable space first.
    public let groups: [DuplicateGroup]
    public let stats: DuplicateScanStats
    /// The folders that were actually walked, resolved and with nested ones merged.
    public let roots: [URL]
    public let wasCancelled: Bool

    public var reclaimableBytes: Int64 { groups.reduce(0) { $0 + $1.reclaimableBytes } }
    public var duplicateCount: Int { groups.reduce(0) { $0 + $1.files.count - 1 } }
}

public enum DuplicateProgress: Sendable {
    case listing(filesSeen: Int)
    case comparing(done: Int, total: Int)
}

public struct RemovedDuplicate: Hashable, Sendable {
    public let file: DuplicateFile
    public let trashedTo: URL?
}

public struct SkippedDuplicate: Hashable, Sendable {
    public let file: DuplicateFile
    public let reason: String
}

public struct DuplicateRemovalReport: Sendable {
    public let removed: [RemovedDuplicate]
    public let skipped: [SkippedDuplicate]
    public let wasCancelled: Bool

    public var bytesMovedToTrash: Int64 { removed.reduce(0) { $0 + $1.file.size } }
}
