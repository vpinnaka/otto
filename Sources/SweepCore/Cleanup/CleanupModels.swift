import Foundation

/// One allow-listed place the cleaner may empty. This list *is* the cleaner's scope:
/// nothing outside these folders is ever examined, let alone deleted.
public struct CleanupCategory: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let summary: String
    public let root: URL
    /// Apps that own everything in the category. While one of them is running, every
    /// item counts as in use.
    public let ownerBundleIDs: [String]

    public init(id: String, title: String, summary: String, root: URL, ownerBundleIDs: [String] = []) {
        self.id = id
        self.title = title
        self.summary = summary
        self.root = root
        self.ownerBundleIDs = ownerBundleIDs
    }

    /// Everything Otto's cleaner covers. All of it is data that apps rebuild on
    /// their own; none of it is the Trash, Downloads or Documents.
    public static func standard(home: URL) -> [CleanupCategory] {
        let library = home.appendingPathComponent("Library", isDirectory: true)
        return [
            CleanupCategory(
                id: "caches",
                title: "App caches",
                summary: "Temporary data apps keep to load faster. They rebuild it as needed.",
                root: library.appendingPathComponent("Caches", isDirectory: true)
            ),
            CleanupCategory(
                id: "logs",
                title: "Logs and crash reports",
                summary: "Diagnostic records. Only useful while troubleshooting a problem.",
                root: library.appendingPathComponent("Logs", isDirectory: true)
            ),
            CleanupCategory(
                id: "xcode",
                title: "Xcode build data",
                summary: "Build products and indexes. Xcode recreates them on the next build.",
                root: library.appendingPathComponent("Developer/Xcode/DerivedData", isDirectory: true),
                ownerBundleIDs: ["com.apple.dt.Xcode"]
            ),
        ]
    }
}

/// One entry directly inside a category folder, e.g. `~/Library/Caches/com.example.app`.
public struct CleanupItem: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let categoryID: String
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let bytes: Int64
    public let fileCount: Int
    public let lastChanged: Date?
    /// Belongs to an app that is running right now. Left unselected by default.
    public let inUse: Bool
    /// Set when macOS won't let Otto read the item; such items can't be cleaned.
    public let blockedReason: String?

    public var isCleanable: Bool { blockedReason == nil && bytes > 0 }
    public var isSelectedByDefault: Bool { isCleanable && !inUse }

    public init(
        categoryID: String, url: URL, isDirectory: Bool, bytes: Int64, fileCount: Int,
        lastChanged: Date?, inUse: Bool, blockedReason: String?
    ) {
        self.categoryID = categoryID
        self.url = url
        self.name = url.lastPathComponent
        self.isDirectory = isDirectory
        self.bytes = bytes
        self.fileCount = fileCount
        self.lastChanged = lastChanged
        self.inUse = inUse
        self.blockedReason = blockedReason
    }
}

public struct CleanupCategoryScan: Identifiable, Sendable {
    public var id: String { category.id }
    public let category: CleanupCategory
    /// Largest first. Empty items are left out.
    public let items: [CleanupItem]
    /// `false` when the folder doesn't exist on this Mac.
    public let isPresent: Bool
    /// Set when the whole category was refused, e.g. because it resolves into Documents.
    public let refusal: String?

    public var cleanableItems: [CleanupItem] { items.filter(\.isCleanable) }
    public var blockedItems: [CleanupItem] { items.filter { $0.blockedReason != nil } }
    public var totalBytes: Int64 { cleanableItems.reduce(0) { $0 + $1.bytes } }
}

public struct CleanupScan: Sendable {
    public let categories: [CleanupCategoryScan]
    public let wasCancelled: Bool

    public var totalBytes: Int64 { categories.reduce(0) { $0 + $1.totalBytes } }
    public var allItems: [CleanupItem] { categories.flatMap(\.items) }
    public var defaultSelection: Set<CleanupItem.ID> {
        Set(allItems.filter(\.isSelectedByDefault).map(\.id))
    }
}

public struct CleanupOutcome: Identifiable, Sendable {
    public var id: String { item.id }
    public let item: CleanupItem
    public let freedBytes: Int64
    /// Non-nil when Otto declined to touch the item at all.
    public let refusal: String?
    /// Things inside the item that couldn't be deleted (typically files an app holds open).
    public let problems: [String]

    public var wasFullyCleaned: Bool { refusal == nil && problems.isEmpty }
}

public struct CleanupReport: Sendable {
    public let outcomes: [CleanupOutcome]
    public let wasCancelled: Bool

    public var freedBytes: Int64 { outcomes.reduce(0) { $0 + $1.freedBytes } }
    public var cleaned: [CleanupOutcome] { outcomes.filter(\.wasFullyCleaned) }
    public var partial: [CleanupOutcome] { outcomes.filter { $0.refusal == nil && !$0.problems.isEmpty } }
    public var refused: [CleanupOutcome] { outcomes.filter { $0.refusal != nil } }
}
