import Foundation

/// Where the list of running apps comes from, and how one is asked to quit.
/// The real implementation is ``WorkspaceAppSource``; tests supply a fake.
public protocol RunningAppSource: Sendable {
    func runningApps() -> [RunningApp]
    /// Asks the app to quit the way its own Quit menu item would, so it can still
    /// prompt about unsaved work. Returns `false` when the request couldn't be sent.
    func requestQuit(pid: Int32) -> Bool
    func isRunning(pid: Int32) -> Bool
}

/// Which apps Otto may offer to quit.
public struct QuitPolicy: Sendable {

    public enum Standing: Sendable {
        /// Listed, and closed by "Quit All".
        case quittable
        /// Listed, but the user asked Otto to leave it open.
        case pinned
        /// Not shown at all.
        case hidden
    }

    /// Parts of macOS that present as apps. Quitting them logs the user out or
    /// takes the desktop away, so they are never listed.
    public static let systemApps: Set<String> = [
        "com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver",
        "com.apple.controlcenter", "com.apple.notificationcenterui", "com.apple.spotlight",
        "com.apple.windowmanager", "com.apple.wallpaper.agent",
    ]

    /// Otto's own process.
    public var ownPID: Int32
    /// Lower-cased bundle identifiers the user pinned as "Keep Open".
    public var keepOpen: Set<String>
    /// When set, apps whose bundle identifier doesn't start with this are hidden.
    /// Used by the tests and the sandbox mode so they can't reach real apps.
    public var onlyBundleIDPrefix: String?

    public init(ownPID: Int32, keepOpen: Set<String> = [], onlyBundleIDPrefix: String? = nil) {
        self.ownPID = ownPID
        self.keepOpen = Set(keepOpen.map { $0.lowercased() })
        self.onlyBundleIDPrefix = onlyBundleIDPrefix
    }

    public func standing(of app: RunningApp) -> Standing {
        guard app.isRegular, app.pid != ownPID, let id = app.bundleID?.lowercased(), !id.isEmpty else {
            return .hidden
        }
        if Self.systemApps.contains(id) { return .hidden }
        if let prefix = onlyBundleIDPrefix?.lowercased(), !id.hasPrefix(prefix) { return .hidden }
        return keepOpen.contains(id) ? .pinned : .quittable
    }
}

/// Lists running apps by type and asks the chosen ones to quit.
///
/// The quitter has no timer and no rules of its own: it quits exactly the apps it
/// is handed. Those come from a click, or from the "Quit unused apps" task, which
/// is off until the user switches it on (see ``UnusedAppRule``).
public struct AppQuitter: Sendable {

    public let source: any RunningAppSource
    public let classifier: AppClassifier
    public var policy: QuitPolicy

    public init(source: any RunningAppSource, policy: QuitPolicy, classifier: AppClassifier = .standard) {
        self.source = source
        self.policy = policy
        self.classifier = classifier
    }

    /// Running apps by group, in the order of ``AppGroup/allCases``. Empty groups are left out.
    public func listing() -> [AppGroupListing] {
        var byGroup: [AppGroup: [ListedApp]] = [:]
        for app in source.runningApps() {
            let standing = policy.standing(of: app)
            guard standing != .hidden else { continue }
            let group = classifier.group(for: app)
            byGroup[group, default: []].append(ListedApp(app: app, group: group, isPinned: standing == .pinned))
        }
        return AppGroup.allCases.compactMap { group in
            guard let apps = byGroup[group], !apps.isEmpty else { return nil }
            let sorted = apps.sorted {
                $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending
            }
            return AppGroupListing(group: group, apps: sorted)
        }
    }

    /// Asks each app to quit, then waits briefly to see which ones actually closed.
    ///
    /// Every app is checked again against what is running *now*: a process id that
    /// has since been reused by a different app, a pinned app, or anything the policy
    /// hides is refused rather than quit.
    public func quit(_ apps: [RunningApp], waitUpTo timeout: Duration = .seconds(4)) async -> QuitReport {
        var current: [Int32: RunningApp] = [:]
        for app in source.runningApps() { current[app.pid] = app }

        var asked: [RunningApp] = []
        var refused: [RefusedQuit] = []
        var handled = Set<Int32>()

        for app in apps where handled.insert(app.pid).inserted {
            guard let live = current[app.pid], live.bundleID == app.bundleID else {
                refused.append(RefusedQuit(app: app, reason: "it is no longer running"))
                continue
            }
            switch policy.standing(of: live) {
            case .hidden:
                refused.append(RefusedQuit(app: app, reason: "\(Brand.name) doesn't quit this app"))
            case .pinned:
                refused.append(RefusedQuit(app: app, reason: "it is marked Keep Open"))
            case .quittable:
                if source.requestQuit(pid: live.pid) {
                    asked.append(live)
                } else {
                    refused.append(RefusedQuit(app: app, reason: "macOS didn't accept the request"))
                }
            }
        }

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        var pending = asked
        while !pending.isEmpty, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(150))
            pending = pending.filter { source.isRunning(pid: $0.pid) }
        }

        let open = Set(pending.map(\.pid))
        return QuitReport(quit: asked.filter { !open.contains($0.pid) }, stillRunning: pending, refused: refused)
    }
}
