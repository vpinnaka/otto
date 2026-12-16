import Foundation

/// One line of a review: something that is acted on only while it stays ticked.
public struct ReviewRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    /// A few words that fit beside the title in a narrow list: "4 files".
    public let detail: String
    /// The same fact in full, for a tooltip or a screen reader:
    /// "4 files into ~/Downloads/Archives". Empty when `detail` says it all.
    public let hint: String
    /// Bytes that would be freed or moved to the Trash. Zero when size isn't the point.
    public let bytes: Int64
    /// Files or apps the row stands for.
    public let count: Int
    /// A file or folder that stands for the row, for its icon.
    public let location: URL?
    /// Ticked when the review opens.
    public let isSuggested: Bool
    /// Why the row can't be ticked at all, when it can't.
    public let lockedReason: String?

    public init(
        id: String, title: String, detail: String, hint: String = "", bytes: Int64 = 0, count: Int = 1,
        location: URL? = nil, isSuggested: Bool = true, lockedReason: String? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.hint = hint
        self.bytes = bytes
        self.count = count
        self.location = location
        self.isSuggested = isSuggested && lockedReason == nil
        self.lockedReason = lockedReason
    }
}

/// What a look at one area found, in the form a person reviews.
public struct ReviewSnapshot: Equatable, Sendable {
    public let task: AutomationTask
    public let rows: [ReviewRow]
    /// What was left out, and why: "2 items in use by open apps are left alone."
    public let notes: [String]
    /// Why the area couldn't be looked at, when it couldn't.
    public let problem: String?
    public let taken: Date

    public init(task: AutomationTask, rows: [ReviewRow] = [], notes: [String] = [], problem: String? = nil, taken: Date) {
        self.task = task
        self.rows = rows
        self.notes = notes
        self.problem = problem
        self.taken = taken
    }

    /// The rows ticked when the review opens.
    public var suggested: Set<String> { Set(rows.filter(\.isSuggested).map(\.id)) }

    public func bytes(in picks: Set<String>) -> Int64 {
        rows.filter { picks.contains($0.id) }.reduce(0) { $0 + $1.bytes }
    }

    public func count(in picks: Set<String>) -> Int {
        rows.filter { picks.contains($0.id) }.reduce(0) { $0 + $1.count }
    }
}

extension ActivityEntry {
    /// How a run that a person reviewed and confirmed is labeled in the log, as
    /// opposed to one a schedule or a switch started.
    public static let reviewedTrigger = "Reviewed by you"

    public var wasReviewed: Bool { trigger == Self.reviewedTrigger }
}

extension AutomationRunner {

    /// Looks at one area and says what could be done there. Changes nothing.
    ///
    /// The rows are coarser than files on purpose: a kind of cache, a folder that
    /// downloads would be sorted into, a set of identical files, an installer.
    /// Each row's `id` means the same thing to ``carryOut(_:settings:trigger:context:isCanceled:)``.
    public func look(
        at task: AutomationTask, settings: SweepSettings, context: RunContext,
        isCancelled: @Sendable () -> Bool = { false }
    ) -> ReviewSnapshot {
        switch task {
        case .caches: lookAtCaches(context, isCancelled)
        case .organize: lookAtDownloads(settings, context)
        case .duplicates: lookAtDuplicates(settings, context, isCancelled)
        case .installers: lookAtInstallers(context, isCancelled)
        case .unusedApps:
            // Decided by the app, which is the part that knows what is in use.
            ReviewSnapshot(task: task, taken: context.now)
        }
    }

    /// Does the tasks a person has just reviewed, on the rows they left ticked.
    ///
    /// The switches under Automation are not consulted and not changed: they say
    /// what may happen with nobody watching, and this is the opposite case. Each
    /// task takes a fresh look first and acts only on ticked rows that are still
    /// there, so nothing that appeared after the review is swept up with them, and
    /// every rule that protects a file in an unattended run protects it here too.
    public func carryOut(
        _ picks: [AutomationTask: Set<String>], settings: SweepSettings,
        trigger: String = ActivityEntry.reviewedTrigger, context: RunContext,
        isCancelled: @Sendable () -> Bool = { false }
    ) -> ActivityEntry {
        var outcomes: [TaskOutcome] = []
        for task in Self.order {
            guard let chosen = picks[task], !chosen.isEmpty else { continue }
            if isCancelled() { break }
            switch task {
            case .organize:
                outcomes.append(organize(settings, apply: true, context: context, picks: chosen, isCancelled: isCancelled))
            case .duplicates:
                outcomes.append(duplicates(settings, apply: true, picks: chosen, isCancelled: isCancelled))
            case .installers:
                outcomes.append(installers(apply: true, context: context, picks: chosen, isCancelled: isCancelled))
            case .caches:
                outcomes.append(caches(apply: true, context: context, picks: chosen, isCancelled: isCancelled))
            case .unusedApps:
                break
            }
        }
        return ActivityEntry(date: context.now, trigger: trigger, outcomes: outcomes)
    }

    // MARK: Looking

    private func lookAtCaches(_ context: RunContext, _ isCancelled: @Sendable () -> Bool) -> ReviewSnapshot {
        let scan = environment.cleanup.scan(running: context.runningTokens, isCancelled: isCancelled)
        if scan.wasCancelled {
            return ReviewSnapshot(task: .caches, problem: "Stopped before the caches were measured.", taken: context.now)
        }
        var inUse = 0
        let rows = scan.categories.compactMap { category -> ReviewRow? in
            let busy = category.items.filter { $0.isCleanable && $0.inUse }.count
            inUse += busy
            let items = category.items.filter(\.isSelectedByDefault)
            guard !items.isEmpty else { return nil }
            return ReviewRow(
                id: category.id, title: category.category.title,
                detail: Format.count(items.count, "item") + (busy == 0 ? "" : ", \(busy) more in use"),
                hint: "In \(Format.path(category.category.root, home: environment.home))",
                bytes: items.reduce(0) { $0 + $1.bytes }, count: items.count, location: category.category.root)
        }
        let notes = inUse == 0
            ? []
            : ["\(Format.count(inUse, "item")) in use by open apps \(inUse == 1 ? "is" : "are") left alone."]
        return ReviewSnapshot(task: .caches, rows: rows, notes: notes, taken: context.now)
    }

    private func lookAtDownloads(_ settings: SweepSettings, _ context: RunContext) -> ReviewSnapshot {
        let folder = environment.folder("Downloads")
        guard PathSafety.status(of: folder) != nil else {
            return ReviewSnapshot(task: .organize, problem: "There is no Downloads folder to organize.", taken: context.now)
        }
        var options = settings.organizeOptions
        let settle = TimeInterval(max(0, settings.automation.organizeSettleMinutes) * 60)
        options.leaveChangedAfter = settle > 0 ? context.now.addingTimeInterval(-settle) : nil

        let plan: OrganizePlan
        do {
            plan = try environment.organizer.plan(for: folder, options: options)
        } catch {
            return ReviewSnapshot(task: .organize, problem: error.localizedDescription, taken: context.now)
        }
        let shown = Format.path(folder, home: environment.home)
        let rows = plan.movesByFolder.map { group -> ReviewRow in
            let id = plan.folderID(of: group.moves[0])
            return ReviewRow(
                id: id, title: id,
                detail: Format.count(group.moves.count, "file"),
                hint: "\(Format.count(group.moves.count, "file")) into \(shown)/\(id)",
                bytes: group.moves.reduce(0) { $0 + $1.size }, count: group.moves.count, location: group.folder)
        }
        let waiting = plan.leftAlone.filter { $0.reason == .recentlyChanged }.count
        let notes = waiting == 0
            ? []
            : ["\(Format.count(waiting, "file")) that only just arrived \(waiting == 1 ? "is" : "are") left for now."]
        return ReviewSnapshot(task: .organize, rows: rows, notes: notes, taken: context.now)
    }

    private func lookAtDuplicates(
        _ settings: SweepSettings, _ context: RunContext, _ isCancelled: @Sendable () -> Bool
    ) -> ReviewSnapshot {
        guard !settings.duplicateFolders.isEmpty else {
            return ReviewSnapshot(
                task: .duplicates, problem: "No folders are listed under Duplicates yet.", taken: context.now)
        }
        var folders: [URL] = []
        var notes: [String] = []
        for path in settings.duplicateFolders {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            do {
                folders.append(try environment.duplicates.policy.validate(url, for: .duplicateScan))
            } catch {
                notes.append("\(Format.path(url, home: environment.home)) couldn't be checked: \(error.localizedDescription)")
            }
        }
        guard !folders.isEmpty else {
            return ReviewSnapshot(
                task: .duplicates, notes: notes,
                problem: "None of the folders listed under Duplicates could be checked.", taken: context.now)
        }
        let result: DuplicateScanResult
        do {
            result = try environment.duplicates.scan(folders, options: settings.duplicateOptions, isCancelled: isCancelled)
        } catch {
            return ReviewSnapshot(task: .duplicates, notes: notes, problem: error.localizedDescription, taken: context.now)
        }
        if result.wasCancelled {
            return ReviewSnapshot(
                task: .duplicates, notes: notes, problem: "Stopped before the duplicate check finished.",
                taken: context.now)
        }
        let rows = result.groups.compactMap { group -> ReviewRow? in
            let extras = group.suggestedRemovals(by: settings.keepRule)
            guard !extras.isEmpty else { return nil }
            let keeper = group.keeper(by: settings.keepRule)
            return ReviewRow(
                id: group.id, title: keeper.url.lastPathComponent,
                detail: "Keeps 1 of \(extras.count + 1) copies",
                hint: "Keeps \(Format.path(keeper.url, home: environment.home)) and moves "
                    + "\(Format.count(extras.count, "other copy", "other copies")) to the Trash",
                bytes: extras.reduce(0) { $0 + $1.size }, count: extras.count, location: keeper.url)
        }
        return ReviewSnapshot(task: .duplicates, rows: rows, notes: notes, taken: context.now)
    }

    /// "Version 3.2 is installed": why an installer can go, in a few words. The
    /// app's name is left out, because the file's own name is right above it.
    static func shortEvidence(for item: InstallerItem) -> String {
        guard case .installed(_, let apps, _) = item.verdict, !apps.isEmpty else { return "Already installed" }
        if apps.count > 1 { return "\(apps.count) apps are installed" }
        guard let version = apps[0].app.version, !version.isEmpty, version.count <= 12 else { return "Already installed" }
        return "Version \(version) is installed"
    }

    private func lookAtInstallers(_ context: RunContext, _ isCancelled: @Sendable () -> Bool) -> ReviewSnapshot {
        let scan = environment.installers.scan(runningBundlePaths: context.runningBundlePaths, isCancelled: isCancelled)
        if scan.wasCancelled {
            return ReviewSnapshot(
                task: .installers, problem: "Stopped before the installer check finished.", taken: context.now)
        }
        let rows = scan.confirmed.map {
            ReviewRow(
                id: $0.id, title: $0.url.lastPathComponent, detail: Self.shortEvidence(for: $0),
                hint: $0.explanation.prefix(1).uppercased() + $0.explanation.dropFirst(),
                bytes: $0.size, count: 1, location: $0.url)
        }
        let offered = scan.removable.count - scan.confirmed.count
        let notes = offered == 0
            ? []
            : ["\(Format.count(offered, "package")) that may be finished with "
                + "\(offered == 1 ? "is" : "are") listed under Installers for you to decide."]
        return ReviewSnapshot(task: .installers, rows: rows, notes: notes, taken: context.now)
    }
}
