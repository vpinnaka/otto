import Foundation

public enum OrganizeLayout: String, CaseIterable, Codable, Sendable {
    /// `Images/photo.jpg`
    case byKind
    /// `Images/2026-12/photo.jpg`
    case byKindThenMonth
    /// `2026-12/photo.jpg`
    case byMonth

    public var title: String {
        switch self {
        case .byKind: "By type"
        case .byKindThenMonth: "By type, then month"
        case .byMonth: "By month"
        }
    }
}

public struct OrganizeOptions: Equatable, Sendable {
    public var layout: OrganizeLayout
    /// Put files with an unknown extension in `Other` instead of leaving them where they are.
    public var moveUnrecognized: Bool
    /// Leave files that arrived or changed after this moment where they are. Runs
    /// nobody is watching set it a few minutes back, so a file that has only just
    /// landed isn't whisked away while its owner is reaching for it.
    public var leaveChangedAfter: Date?

    public init(layout: OrganizeLayout = .byKind, moveUnrecognized: Bool = false, leaveChangedAfter: Date? = nil) {
        self.layout = layout
        self.moveUnrecognized = moveUnrecognized
        self.leaveChangedAfter = leaveChangedAfter
    }
}

/// One file the organizer intends to move. Nothing happens until the plan is applied.
public struct PlannedMove: Identifiable, Hashable, Sendable {
    public var id: String { source.path }
    public let source: URL
    public let destination: URL
    public let kind: FileKind
    public let size: Int64
    /// The file as it was when previewed. A file that has changed by the time the plan
    /// is applied (a download still being written, say) is left where it is.
    let fingerprint: FileStat

    public var destinationFolder: URL { destination.deletingLastPathComponent() }
    /// The destination already had a file of that name, so this one gets a number.
    public var isRenamed: Bool { source.lastPathComponent != destination.lastPathComponent }
}

/// Something in the folder the organizer decided not to touch.
public struct LeftAlone: Identifiable, Hashable, Sendable {
    public enum Reason: String, CaseIterable, Sendable {
        case hidden, folder, symbolicLink, special, unfinishedDownload, unrecognizedType, recentlyChanged

        public var explanation: String {
            switch self {
            case .hidden: "Hidden files"
            case .folder: "Folders and apps"
            case .symbolicLink: "Symbolic links"
            case .special: "Special files"
            case .unfinishedDownload: "Downloads still in progress"
            case .unrecognizedType: "Unrecognized file types"
            case .recentlyChanged: "Files that only just arrived"
            }
        }
    }

    public var id: String { url.path }
    public let url: URL
    public let reason: Reason
}

public struct OrganizePlan: Sendable {
    /// The folder being organized, fully resolved.
    public let root: URL
    public let options: OrganizeOptions
    public let moves: [PlannedMove]
    public let leftAlone: [LeftAlone]
    /// Subfolders that don't exist yet and will be created.
    public let newFolders: [URL]

    public var isEmpty: Bool { moves.isEmpty }
    public var totalBytes: Int64 { moves.reduce(0) { $0 + $1.size } }

    /// Moves grouped by destination folder, in display order.
    public var movesByFolder: [(folder: URL, moves: [PlannedMove])] {
        Dictionary(grouping: moves, by: \.destinationFolder)
            .map { (folder: $0.key, moves: $0.value) }
            .sorted { $0.folder.path.localizedStandardCompare($1.folder.path) == .orderedAscending }
    }
}

extension OrganizePlan {

    /// Where a move is headed, as a path under the folder being organized
    /// ("Images", or "Images/2026-03"). Stable from one plan to the next, so a
    /// choice made while looking at one plan can be applied to a later one.
    public func folderID(of move: PlannedMove) -> String {
        let folder = move.destinationFolder.path
        let base = root.path
        return folder.hasPrefix(base + "/") ? String(folder.dropFirst(base.count + 1)) : folder
    }

    /// The same plan with only some of its moves. Folders that none of the
    /// remaining moves needs are no longer created.
    public func keeping(_ isIncluded: (PlannedMove) -> Bool) -> OrganizePlan {
        let kept = moves.filter(isIncluded)
        let needed = newFolders.filter { folder in
            kept.contains {
                let target = $0.destinationFolder.path
                return target == folder.path || target.hasPrefix(folder.path + "/")
            }
        }
        return OrganizePlan(root: root, options: options, moves: kept, leftAlone: leftAlone, newFolders: needed)
    }
}

public struct CompletedMove: Hashable, Sendable {
    public let from: URL
    public let to: URL
}

public struct FailedMove: Hashable, Sendable {
    public let file: URL
    public let reason: String
}

public struct OrganizeReport: Sendable {
    public let root: URL
    public let moved: [CompletedMove]
    public let failed: [FailedMove]
    public let createdFolders: [URL]
    /// History entry to pass to ``OrganizeEngine/undo(_:history:)``. `nil` when nothing moved.
    public let recordID: UUID?
    public let wasCancelled: Bool
}

public struct UndoReport: Sendable {
    public let restored: [CompletedMove]
    public let skipped: [FailedMove]
    /// Folders Otto had created that were empty again and were removed.
    public let removedFolders: [URL]
    /// Folders Otto had created that now hold other things and were kept.
    public let keptFolders: [URL]
}
