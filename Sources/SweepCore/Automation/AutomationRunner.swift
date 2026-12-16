import Foundation

/// What is running right now, for the checks that depend on it.
///
/// Nothing here has a default. "No apps are running" is the one answer that would
/// let an open app's caches be deleted, so whoever starts a run has to say what is
/// running rather than leave it out. ``WorkspaceAppSource/runContext(now:)`` reads
/// it from the system.
public struct RunContext: Sendable {
    /// Names that running apps' caches are filed under.
    /// See ``CleanupEngine/usageTokens(bundleID:name:)``.
    public var runningTokens: Set<String>
    /// Bundle paths of running apps, so a copy of an app that is open isn't taken for a leftover.
    public var runningBundlePaths: Set<String>
    public var now: Date

    public init(runningTokens: Set<String>, runningBundlePaths: Set<String>, now: Date) {
        self.runningTokens = runningTokens
        self.runningBundlePaths = runningBundlePaths
        self.now = now
    }
}

/// Works out the file tasks and carries them out with nobody watching.
///
/// Each task builds its plan with the same engine the matching tool in the window
/// uses, and takes only that engine's cautious default:
///
/// - **caches** — the items a scan ticks by default, so nothing belonging to an open app;
/// - **organize** — `~/Downloads` only, through the history, so the run can be undone,
///   and leaving alone anything that arrived in the last few minutes;
/// - **duplicates** — the folders the user listed, the keep rule the user chose, and
///   the Trash, never a permanent delete;
/// - **installers** — only the ones whose app was confirmed installed, to the Trash.
///
/// Nobody reviews an unattended run file by file, which is exactly why it is limited
/// to these defaults, why every task is off until switched on, and why each run is
/// written to the activity log.
///
/// The switches are enforced here, not by the callers: with `apply: true` a task
/// that is switched off in the settings is left out, whoever asked for it. The
/// scheduler, Run Now and `otto auto --apply` all come through this one door.
///
/// With `apply: false` the same plans are worked out and reported and nothing is
/// touched. Background checks and `otto auto` use that.
public struct AutomationRunner: Sendable {

    public let environment: SweepEnvironment

    public init(environment: SweepEnvironment) {
        self.environment = environment
    }

    /// The order tasks run in, whatever order they were asked for. Organizing goes
    /// first so the checks after it see files where they will stay.
    static let order: [AutomationTask] = [.organize, .duplicates, .installers, .caches]

    public func run(
        _ tasks: [AutomationTask],
        settings: SweepSettings,
        trigger: String,
        apply: Bool,
        context: RunContext,
        isCancelled: @Sendable () -> Bool = { false }
    ) -> ActivityEntry {
        let allowed = apply ? tasks.filter(settings.automation.isEnabled) : tasks
        var outcomes: [TaskOutcome] = []
        for task in Self.order where allowed.contains(task) {
            if isCancelled() { break }
            switch task {
            case .organize:
                outcomes.append(organize(settings, apply: apply, context: context, isCancelled: isCancelled))
            case .duplicates:
                outcomes.append(duplicates(settings, apply: apply, isCancelled: isCancelled))
            case .installers:
                outcomes.append(installers(apply: apply, context: context, isCancelled: isCancelled))
            case .caches:
                outcomes.append(caches(apply: apply, context: context, isCancelled: isCancelled))
            case .unusedApps:
                break       // decided by the app, which is the part that knows what is in use
            }
        }
        return ActivityEntry(date: context.now, trigger: trigger, outcomes: outcomes)
    }

    // MARK: Caches

    func caches(
        apply: Bool, context: RunContext, picks: Set<String>? = nil, isCancelled: @Sendable () -> Bool
    ) -> TaskOutcome {
        let scan = environment.cleanup.scan(running: context.runningTokens, isCancelled: isCancelled)
        if scan.wasCancelled {
            return TaskOutcome(task: .caches, summary: "Stopped before the caches were measured.")
        }
        let items = scan.allItems.filter { $0.isSelectedByDefault && (picks?.contains($0.categoryID) ?? true) }
        let inUse = scan.allItems.filter { $0.isCleanable && $0.inUse }.count
        let left = inUse == 0 ? "" : " \(Format.count(inUse, "item")) in use by open apps left alone."
        guard !items.isEmpty else {
            return TaskOutcome(task: .caches, summary: "No caches or logs to clear." + left)
        }

        let bytes = items.reduce(0) { $0 + $1.bytes }
        guard apply else {
            return TaskOutcome(
                task: .caches,
                summary: "Would clear \(Format.bytes(bytes)) of caches and logs "
                    + "(\(Format.count(items.count, "item")))." + left,
                count: items.count, bytes: bytes)
        }

        let report = environment.cleanup.clean(items, isCancelled: isCancelled)
        var problems = report.partial.map {
            "\($0.item.name): \(Format.count($0.problems.count, "file")) couldn't be deleted"
        }
        problems += report.refused.map { "\($0.item.name): left alone because \($0.refusal ?? "it was refused")" }
        let cleared = report.outcomes.filter { $0.freedBytes > 0 }.count
        return TaskOutcome(
            task: .caches,
            summary: "Cleared \(Format.bytes(report.freedBytes)) of caches and logs "
                + "(\(Format.count(cleared, "item")))." + left,
            count: cleared, bytes: report.freedBytes, problems: problems)
    }

    // MARK: Organize

    func organize(
        _ settings: SweepSettings, apply: Bool, context: RunContext, picks: Set<String>? = nil,
        isCancelled: @Sendable () -> Bool
    ) -> TaskOutcome {
        let folder = environment.folder("Downloads")
        let shown = Format.path(folder, home: environment.home)
        guard PathSafety.status(of: folder) != nil else {
            return TaskOutcome(task: .organize, summary: "There is no Downloads folder to organize.")
        }

        var options = settings.organizeOptions
        let settle = TimeInterval(max(0, settings.automation.organizeSettleMinutes) * 60)
        options.leaveChangedAfter = settle > 0 ? context.now.addingTimeInterval(-settle) : nil

        let plan: OrganizePlan
        do {
            let whole = try environment.organizer.plan(for: folder, options: options)
            plan = picks.map { chosen in whole.keeping { chosen.contains(whole.folderID(of: $0)) } } ?? whole
        } catch {
            return TaskOutcome(
                task: .organize, summary: "Couldn't organize \(shown).", problems: [error.localizedDescription])
        }

        let waiting = plan.leftAlone.filter { $0.reason == .recentlyChanged }.count
        let later = waiting == 0
            ? ""
            : " \(Format.count(waiting, "file")) that only just arrived will wait for the next run."
        guard !plan.isEmpty else {
            return TaskOutcome(task: .organize, summary: "Nothing to organize in \(shown)." + later)
        }
        guard apply else {
            return TaskOutcome(
                task: .organize,
                summary: "Would sort \(Format.count(plan.moves.count, "file")) in \(shown) into folders." + later,
                count: plan.moves.count, bytes: plan.totalBytes)
        }

        let report = environment.organizer.apply(plan, history: environment.history, isCancelled: isCancelled)
        let sizes = Dictionary(plan.moves.map { ($0.source.path, $0.size) }, uniquingKeysWith: { first, _ in first })
        let bytes = report.moved.reduce(Int64(0)) { $0 + (sizes[$1.from.path] ?? 0) }
        return TaskOutcome(
            task: .organize,
            summary: "Sorted \(Format.count(report.moved.count, "file")) in \(shown) into folders." + later,
            count: report.moved.count, bytes: bytes,
            problems: report.failed.map { "\($0.file.lastPathComponent): \($0.reason)" },
            undoRecord: report.recordID)
    }

    // MARK: Duplicates

    func duplicates(
        _ settings: SweepSettings, apply: Bool, picks: Set<String>? = nil, isCancelled: @Sendable () -> Bool
    ) -> TaskOutcome {
        guard !settings.duplicateFolders.isEmpty else {
            return TaskOutcome(
                task: .duplicates, summary: "No folders are listed under Duplicates, so nothing was checked.")
        }

        // A folder that has gone missing shouldn't stop the others from being checked.
        var folders: [URL] = []
        var problems: [String] = []
        for path in settings.duplicateFolders {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            do {
                folders.append(try environment.duplicates.policy.validate(url, for: .duplicateScan))
            } catch {
                problems.append("\(Format.path(url, home: environment.home)): \(error.localizedDescription)")
            }
        }
        guard !folders.isEmpty else {
            return TaskOutcome(
                task: .duplicates, summary: "None of the folders listed under Duplicates could be checked.",
                problems: problems)
        }

        let result: DuplicateScanResult
        do {
            result = try environment.duplicates.scan(
                folders, options: settings.duplicateOptions, isCancelled: isCancelled)
        } catch {
            return TaskOutcome(
                task: .duplicates, summary: "The duplicate check couldn't run.",
                problems: problems + [error.localizedDescription])
        }
        if result.wasCancelled {
            return TaskOutcome(
                task: .duplicates, summary: "Stopped before the duplicate check finished.", problems: problems)
        }

        let groups = result.groups.filter { picks?.contains($0.id) ?? true }
        let chosen = Set(groups.flatMap { $0.suggestedRemovals(by: settings.keepRule).map(\.id) })
        let reclaimable = groups.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
        guard !chosen.isEmpty else {
            return TaskOutcome(task: .duplicates, summary: "No duplicate files found.", problems: problems)
        }
        guard apply else {
            return TaskOutcome(
                task: .duplicates,
                summary: "Would move \(Format.count(chosen.count, "duplicate file")) "
                    + "(\(Format.bytes(reclaimable))) to the Trash, keeping one copy of each.",
                count: chosen.count, bytes: reclaimable, problems: problems)
        }

        let report = environment.remover.remove(chosen, from: result.groups, isCancelled: isCancelled)
        problems += report.skipped.map { "\(Format.path($0.file.url, home: environment.home)): \($0.reason)" }
        return TaskOutcome(
            task: .duplicates,
            summary: "Moved \(Format.count(report.removed.count, "duplicate file")) "
                + "(\(Format.bytes(report.bytesMovedToTrash))) to the Trash, keeping one copy of each.",
            count: report.removed.count, bytes: report.bytesMovedToTrash, problems: problems)
    }

    // MARK: Installers

    func installers(
        apply: Bool, context: RunContext, picks: Set<String>? = nil, isCancelled: @Sendable () -> Bool
    ) -> TaskOutcome {
        let scan = environment.installers.scan(
            runningBundlePaths: context.runningBundlePaths, isCancelled: isCancelled)
        if scan.wasCancelled {
            return TaskOutcome(task: .installers, summary: "Stopped before the installer check finished.")
        }
        // Only installers whose installed app Otto has seen. A package that macOS
        // merely remembers installing is offered in the window and never taken here.
        let items = scan.confirmed.filter { picks?.contains($0.id) ?? true }
        let offered = scan.removable.count - scan.confirmed.count
        let aside = offered == 0
            ? ""
            : " \(Format.count(offered, "package")) that may be finished with "
                + "\(offered == 1 ? "is" : "are") listed under Installers for you to decide."
        guard !items.isEmpty else {
            return TaskOutcome(task: .installers, summary: "No used installers found." + aside)
        }
        guard apply else {
            return TaskOutcome(
                task: .installers,
                summary: "Would move \(Format.count(items.count, "installer")) "
                    + "(\(Format.bytes(items.reduce(0) { $0 + $1.size }))) to the Trash." + aside,
                count: items.count, bytes: items.reduce(0) { $0 + $1.size })
        }

        let report = environment.installerRemover.remove(
            items, runningBundlePaths: context.runningBundlePaths, isCancelled: isCancelled)
        return TaskOutcome(
            task: .installers,
            summary: "Moved \(Format.count(report.removed.count, "installer")) "
                + "(\(Format.bytes(report.bytesMovedToTrash))) to the Trash." + aside,
            count: report.removed.count, bytes: report.bytesMovedToTrash,
            problems: report.skipped.map { "\($0.item.url.lastPathComponent): \($0.reason)" })
    }
}
