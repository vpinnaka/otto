import Foundation

/// The "types of application" offered in the menu bar.
public enum AppGroup: String, CaseIterable, Codable, Sendable {
    case browsers, communication, media, developer, productivity, creative, games, utilities, other

    public var title: String {
        switch self {
        case .browsers: "Browsers"
        case .communication: "Chat & Mail"
        case .media: "Music & Video"
        case .developer: "Developer Tools"
        case .productivity: "Productivity"
        case .creative: "Design & Photo"
        case .games: "Games"
        case .utilities: "Utilities"
        case .other: "Other Apps"
        }
    }
}

/// A snapshot of one running app. Plain data, so the grouping and quitting rules can
/// be tested without real processes.
public struct RunningApp: Identifiable, Hashable, Sendable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let bundleID: String?
    public let name: String
    public let bundleURL: URL?
    /// `LSApplicationCategoryType` from the app's Info.plist, e.g. `public.app-category.music`.
    public let categoryType: String?
    /// Shows in the Dock and can own windows. Background helpers and menu bar
    /// agents are not regular apps and are never offered for quitting.
    public let isRegular: Bool
    /// Registers itself as a handler for both `http` and `https` links.
    public let claimsWebLinks: Bool

    public init(
        pid: Int32, bundleID: String?, name: String, bundleURL: URL? = nil, categoryType: String? = nil,
        isRegular: Bool = true, claimsWebLinks: Bool = false
    ) {
        self.pid = pid
        self.bundleID = bundleID
        self.name = name
        self.bundleURL = bundleURL
        self.categoryType = categoryType
        self.isRegular = isRegular
        self.claimsWebLinks = claimsWebLinks
    }
}

/// An app as shown in the list: which group it falls in, and whether the user has
/// asked Otto to leave it running.
public struct ListedApp: Identifiable, Hashable, Sendable {
    public var id: Int32 { app.pid }
    public let app: RunningApp
    public let group: AppGroup
    public let isPinned: Bool
}

public struct AppGroupListing: Identifiable, Sendable {
    public var id: AppGroup { group }
    public let group: AppGroup
    /// Alphabetical.
    public let apps: [ListedApp]

    /// What "Quit All" in this group would close: everything that isn't pinned.
    public var quittable: [RunningApp] { apps.filter { !$0.isPinned }.map(\.app) }
}

public struct RefusedQuit: Hashable, Sendable {
    public let app: RunningApp
    public let reason: String
}

public struct QuitReport: Sendable {
    /// Asked to quit, and gone.
    public let quit: [RunningApp]
    /// Asked to quit but still open — usually because the app is showing a
    /// "save changes?" prompt and waiting for an answer.
    public let stillRunning: [RunningApp]
    /// Never asked, with the reason.
    public let refused: [RefusedQuit]

    public init(quit: [RunningApp], stillRunning: [RunningApp], refused: [RefusedQuit]) {
        self.quit = quit
        self.stillRunning = stillRunning
        self.refused = refused
    }
}
