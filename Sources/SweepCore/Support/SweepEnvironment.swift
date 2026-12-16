import Foundation

/// Everything the front ends need, wired to one home folder.
///
/// The app and the command-line tool build exactly one of these. Pointing it at a
/// throwaway folder (`sandbox: true`) gives a fully working Otto that cannot reach
/// the real home folder, the real Trash, or real running apps — which is how the
/// project is tried out and demonstrated.
public struct SweepEnvironment: Sendable {

    /// Bundle-identifier prefix of the stand-in apps used for demonstrations.
    public static let dummyAppPrefix = Brand.identifierPrefix + ".dummy."

    public let home: URL
    public let isSandbox: Bool

    public let cleanup: CleanupEngine
    public let organizer: OrganizeEngine
    public let history: OrganizeHistory
    public let duplicates: DuplicateFinder
    public let remover: DuplicateRemover
    public let installers: InstallerFinder
    public let installerRemover: InstallerRemover
    public let settings: SettingsStore
    /// Otto's record of what it did on its own.
    public let activity: ActivityLog
    /// In sandbox mode, the only apps that may be listed or quit.
    public let onlyBundleIDPrefix: String?

    /// `~/Library/Application Support/Otto`: settings, the organizer's undo history
    /// and the activity log.
    public var supportDirectory: URL {
        home.appendingPathComponent("Library/Application Support/\(Brand.supportFolder)", isDirectory: true)
    }

    /// - Parameters:
    ///   - home: the user's home folder, or a stand-in for it.
    ///   - sandbox: when `true`, duplicates go to `home/.Trash` as plain files instead
    ///     and installers go to `home/.Trash` as plain files instead of the system
    ///     Trash, "installed apps" means `home/Applications` only, and app quitting
    ///     is limited to `onlyBundleIDPrefix` (the dummy apps unless told otherwise).
    ///   - inspector: how installers are looked into. Tests supply a fake.
    public init(
        home: URL, sandbox: Bool = false, onlyBundleIDPrefix: String? = nil,
        inspector: any InstallerInspector = SystemInstallerInspector()
    ) {
        let resolved = PathSafety.canonical(home)
        let support = resolved.appendingPathComponent("Library/Application Support/\(Brand.supportFolder)", isDirectory: true)
        let trasher: any Trasher = sandbox
            ? FolderTrasher(directory: resolved.appendingPathComponent(".Trash", isDirectory: true))
            : SystemTrasher()
        let ownApplications = resolved.appendingPathComponent("Applications", isDirectory: true)
        let finder = InstallerFinder(
            home: resolved,
            applicationFolders: sandbox
                ? [ownApplications]
                : [URL(fileURLWithPath: "/Applications", isDirectory: true), ownApplications],
            inspector: inspector)

        self.home = resolved
        self.isSandbox = sandbox
        self.cleanup = CleanupEngine(home: resolved)
        self.organizer = OrganizeEngine(home: resolved)
        self.history = OrganizeHistory(directory: support.appendingPathComponent("History", isDirectory: true))
        self.duplicates = DuplicateFinder(home: resolved)
        self.remover = DuplicateRemover(trasher: trasher)
        self.installers = finder
        self.installerRemover = InstallerRemover(trasher: trasher, searchFolders: finder.searchFolders)
        self.settings = SettingsStore(file: support.appendingPathComponent("settings.json"))
        self.activity = ActivityLog(file: support.appendingPathComponent("activity.json"))
        self.onlyBundleIDPrefix = onlyBundleIDPrefix ?? (sandbox ? Self.dummyAppPrefix : nil)
    }

    /// Works out and carries out the automatic tasks.
    public var runner: AutomationRunner { AutomationRunner(environment: self) }

    /// The app quitter for the current settings.
    public func quitter(
        ownPID: Int32,
        keepOpen: Set<String>,
        source: any RunningAppSource = WorkspaceAppSource()
    ) -> AppQuitter {
        AppQuitter(
            source: source,
            policy: QuitPolicy(ownPID: ownPID, keepOpen: keepOpen, onlyBundleIDPrefix: onlyBundleIDPrefix))
    }

    /// `~/Downloads` and friends, for default folder lists.
    public func folder(_ name: String) -> URL {
        home.appendingPathComponent(name, isDirectory: true)
    }

    /// Why `folder` can't stand in for the home folder, or `nil` if it can.
    ///
    /// A pretend home has to be a real, separate folder. Pointing it at the root of
    /// the disk, at the real home folder or at something above it would aim Otto at
    /// real data while it believes it is working on a throwaway copy.
    public static func pretendHomeProblem(_ folder: URL, realHome: URL) -> String? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return "“\(folder.path)” isn't a folder"
        }
        let resolved = PathSafety.canonical(folder)
        if resolved.path == "/" { return "the root of the disk can't be a pretend home" }
        switch PathSafety.relation(of: PathSafety.canonical(realHome), to: resolved, ignoringCase: true) {
        case .same: return "“\(folder.path)” is your real home folder"
        case .inside: return "“\(folder.path)” contains your real home folder"
        case .outside: return nil
        }
    }
}

/// What Otto remembers between launches.
public struct SweepSettings: Codable, Equatable, Sendable {
    /// Folders offered in the organizer. Paths.
    public var organizeFolders: [String] = []
    public var organizeLayout: OrganizeLayout = .byKind
    public var moveUnrecognized = false

    /// Folders the duplicate finder scans. Paths.
    public var duplicateFolders: [String] = []
    public var duplicateMinimumSize: Int64 = 1024
    public var duplicatesIncludeHidden = false
    public var duplicatesSkipDeveloperFolders = true
    public var keepRule: KeepRule = .oldest

    /// Bundle identifiers of apps marked "Keep Open".
    public var keepOpen: [String] = []
    public var hasLaunchedBefore = false

    /// Everything about work Otto does on its own. All of it starts switched off.
    public var automation = AutomationSettings()

    public init() {}

    // Missing keys fall back to defaults so older settings files keep loading.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = SweepSettings()
        organizeFolders = try values.decodeIfPresent([String].self, forKey: .organizeFolders) ?? fallback.organizeFolders
        organizeLayout = try values.decodeIfPresent(OrganizeLayout.self, forKey: .organizeLayout) ?? fallback.organizeLayout
        moveUnrecognized = try values.decodeIfPresent(Bool.self, forKey: .moveUnrecognized) ?? fallback.moveUnrecognized
        duplicateFolders = try values.decodeIfPresent([String].self, forKey: .duplicateFolders) ?? fallback.duplicateFolders
        duplicateMinimumSize = try values.decodeIfPresent(Int64.self, forKey: .duplicateMinimumSize) ?? fallback.duplicateMinimumSize
        duplicatesIncludeHidden = try values.decodeIfPresent(Bool.self, forKey: .duplicatesIncludeHidden) ?? fallback.duplicatesIncludeHidden
        duplicatesSkipDeveloperFolders = try values.decodeIfPresent(Bool.self, forKey: .duplicatesSkipDeveloperFolders) ?? fallback.duplicatesSkipDeveloperFolders
        keepRule = try values.decodeIfPresent(KeepRule.self, forKey: .keepRule) ?? fallback.keepRule
        keepOpen = try values.decodeIfPresent([String].self, forKey: .keepOpen) ?? fallback.keepOpen
        hasLaunchedBefore = try values.decodeIfPresent(Bool.self, forKey: .hasLaunchedBefore) ?? fallback.hasLaunchedBefore
        automation = try values.decodeIfPresent(AutomationSettings.self, forKey: .automation) ?? fallback.automation
    }

    public var duplicateOptions: DuplicateOptions {
        DuplicateOptions(
            minimumSize: duplicateMinimumSize,
            includeHidden: duplicatesIncludeHidden,
            excludedFolderNames: duplicatesSkipDeveloperFolders ? DuplicateOptions.developerFolders : [])
    }

    public var organizeOptions: OrganizeOptions {
        OrganizeOptions(layout: organizeLayout, moveUnrecognized: moveUnrecognized)
    }

    /// Combines two sets of changes made to the same starting point.
    ///
    /// The app and the command-line tool both save this file. When the app is
    /// about to save and finds the file has changed underneath it, saving its own
    /// copy would quietly undo whatever the other one did — switching a task off,
    /// say. Instead each setting is taken from whoever changed it: `mine` where it
    /// differs from `base`, otherwise `theirs`. If both changed the same setting,
    /// `mine` is the later one and wins. A list (the schedules, the folders to
    /// check) counts as one setting and is taken whole.
    public static func merged(base: SweepSettings, mine: SweepSettings, theirs: SweepSettings) -> SweepSettings {
        guard let old = dictionary(base), let new = dictionary(mine), var result = dictionary(theirs) else {
            return mine
        }
        overlay(&result, changesFrom: old, to: new)
        guard let data = try? JSONSerialization.data(withJSONObject: result),
              let settings = try? JSONDecoder().decode(SweepSettings.self, from: data)
        else { return mine }
        return settings
    }

    private static func dictionary(_ settings: SweepSettings) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(settings) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Copies into `result` every value that differs between `old` and `new`,
    /// going one level into nested groups (`automation`) so a change to one of
    /// their settings doesn't carry the whole group with it.
    private static func overlay(_ result: inout [String: Any], changesFrom old: [String: Any], to new: [String: Any]) {
        for (key, value) in new {
            let before = old[key]
            if let was = before as? NSObject, let now = value as? NSObject, was == now { continue }
            if let was = before as? [String: Any], let now = value as? [String: Any],
               var inner = result[key] as? [String: Any] {
                overlay(&inner, changesFrom: was, to: now)
                result[key] = inner
            } else {
                result[key] = value
            }
        }
    }
}

/// Reads and writes ``SweepSettings`` as a small JSON file.
public struct SettingsStore: Sendable {
    public let file: URL

    public init(file: URL) {
        self.file = file
    }

    /// Defaults when the file is missing or unreadable.
    public func load() -> SweepSettings {
        guard let data = try? Data(contentsOf: file),
              let settings = try? JSONDecoder().decode(SweepSettings.self, from: data)
        else { return SweepSettings() }
        return settings
    }

    /// When the file was last written, so the app can notice a change made by the
    /// command-line tool while it is running.
    public func lastSaved() -> Date? {
        PathSafety.status(of: file)?.modified
    }

    /// Reads the latest settings, applies one change and writes them back. Used for
    /// small updates (a schedule's last run) that mustn't undo what somebody else
    /// has just saved.
    @discardableResult
    public func update(_ change: (inout SweepSettings) -> Void) -> SweepSettings {
        var settings = load()
        change(&settings)
        save(settings)
        return settings
    }

    public func save(_ settings: SweepSettings) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(settings) else { return }
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
