import Darwin
import Foundation
import SweepCore

/// `otto` — the command-line front end. Everything it does goes through SweepCore,
/// the same engine the app uses.
///
/// Commands that touch files or apps only *report* by default; changing anything
/// takes `--apply`. `tasks` and `schedule` change nothing but Otto's own settings.
@main
enum SweepCLI {

    static let version = "1.0.0"

    static let usage = """
        \(Brand.command) \(version)
        Clean caches, organize folders, remove duplicates and used installers,
        quit apps by type, and run all of it on a schedule.

        USAGE
          \(Brand.command) clean       [--only caches,logs,xcode] [--include-in-use] [--all] [--apply]
          \(Brand.command) organize    <folder> [--layout type|type-month|month] [--other] [--apply]
          \(Brand.command) undo        [<run-id>] [--list]
          \(Brand.command) dupes       <folder>... [--min-size 1K] [--hidden] [--all-folders]
                            [--keep oldest|newest|shortest-path] [--apply]
          \(Brand.command) installers  [--receipts] [--apply]
          \(Brand.command) apps
          \(Brand.command) quit        <type>... [--app <bundle-id>] [--apply]

          \(Brand.command) suggest
          \(Brand.command) tasks       [--on <task,...>] [--off <task,...>]
          \(Brand.command) auto        [--apply]
          \(Brand.command) schedule    list
          \(Brand.command) schedule    add <name> (--every 30m | --at 18:00 [--days mon,thu]) [--tasks <task,...>]
          \(Brand.command) schedule    pause|resume|remove <id-or-name>
          \(Brand.command) log         [--all]

        Commands that touch files or apps show what they would do and change nothing.
        Add --apply to do it (and --yes to skip the confirmation question).

        COMMANDS
          clean       Measure caches, logs and Xcode build data; --apply deletes them
                      permanently. Never touches the Trash, Downloads or Documents.
          organize    Sort the loose files in a folder into subfolders by type.
                      Only moves files; never deletes or overwrites. Can be undone.
          undo        Put the files from the last organize run back.
          dupes       Find identical files; --apply moves the extra copies to the Trash,
                      always keeping one.
          installers  Find disk images, zips, packages and app copies in Downloads and on
                      the Desktop whose app is already installed; --apply moves them to
                      the Trash. --receipts also takes packages that macOS merely has a
                      record of installing.
          apps        List running apps by type, marking the ones kept open and the ones
                      that are busy (playing, recording or otherwise keeping the Mac awake).
          quit        Ask every app of a type to quit, as if you chose Quit in each.
                      Types: \(AppGroup.allCases.map(\.rawValue).joined(separator: ", "))

        AUTOMATION
          suggest     Look for things worth cleaning up. Reads only.
          tasks       Show which tasks may run on their own, or switch them on and off.
                      Tasks: \(taskNames.joined(separator: ", "))
                      Every task starts switched off.
          auto        Show what the switched-on tasks would do right now; --apply does it,
                      exactly as a schedule would, and records it in the log.
          schedule    List, add, pause, resume or remove repeating runs. A schedule runs
                      the tasks it lists that are also switched on, while \(Brand.name) is open
                      in the menu bar. Days: \(dayNames.joined(separator: ", "))
          log         List the runs that changed something.

          Quitting unused apps is done by the app, which is what can see which apps
          are in use; the command line only switches it on or off.

        TESTING
          --home <folder>       Treat <folder> as the home folder. Duplicates and installers
                                then go to <folder>/.Trash, "installed apps" are the ones in
                                <folder>/Applications, and only stand-in apps can be quit.
          --only-prefix <id>    Only list or quit apps whose bundle id starts with <id>.
        """

    /// Kept alive for as long as the command runs.
    nonisolated(unsafe) private static var interruptSources: [DispatchSourceSignal] = []

    /// Control-C stops the command, but not before a disk image that is open for a
    /// look has been closed again. Otherwise it would stay mounted.
    private static func stopCleanlyWhenInterrupted() {
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global(qos: .userInitiated))
            source.setEventHandler {
                SystemInstallerInspector.finishDiskImageWork()
                say("\nStopped.")
                exit(130)
            }
            source.resume()
            interruptSources.append(source)
        }
    }

    static func main() async {
        stopCleanlyWhenInterrupted()
        do {
            let arguments = try Arguments(Array(CommandLine.arguments.dropFirst()))
            exit(try await run(arguments))
        } catch let error as UsageError {
            say("\(Brand.command): \(error.message)\nRun “\(Brand.command) help” for usage.")
            exit(2)
        } catch {
            say("\(Brand.command): \(error.localizedDescription)")
            exit(1)
        }
    }

    static func run(_ arguments: Arguments) async throws -> Int32 {
        if arguments.flag("--version") {
            print("\(Brand.command) \(version)")
            return 0
        }
        guard let command = arguments.positional.first, command != "help", !arguments.flag("--help") else {
            print(usage)
            return 0
        }
        let environment = try makeEnvironment(arguments)
        let rest = Array(arguments.positional.dropFirst())

        switch command {
        case "clean": return try clean(arguments, environment)
        case "organize", "organise": return try organize(rest, arguments, environment)
        case "undo": return undo(rest, arguments, environment)
        case "dupes", "duplicates": return try dupes(rest, arguments, environment)
        case "apps": return apps(environment)
        case "quit": return try await quit(rest, arguments, environment)
        case "installers": return installers(arguments, environment)
        case "suggest": return suggest(environment)
        case "tasks": return try tasks(arguments, environment)
        case "auto": return auto(arguments, environment)
        case "schedule", "schedules": return try schedule(rest, arguments, environment)
        case "log": return log(arguments, environment)
        default: throw UsageError(message: "unknown command “\(command)”")
        }
    }

    // MARK: clean

    static func clean(_ arguments: Arguments, _ environment: SweepEnvironment) throws -> Int32 {
        let known = environment.cleanup.categories.map(\.id)
        let only = arguments.value("--only").map { Set($0.split(separator: ",").map(String.init)) }
        if let unknown = only?.subtracting(known), !unknown.isEmpty {
            throw UsageError(message: "--only: unknown category “\(unknown.sorted().joined(separator: ","))”. "
                + "Choose from \(known.joined(separator: ", ")).")
        }

        let scan = environment.cleanup.scan(running: WorkspaceAppSource.runningIdentifiers())
        let includeInUse = arguments.flag("--include-in-use")
        let limit = arguments.flag("--all") ? Int.max : 12
        var chosen: [CleanupItem] = []
        var leftInUse = 0

        for category in scan.categories where only?.contains(category.category.id) ?? true {
            print("\(category.category.title)  (\(Format.path(category.category.root, home: environment.home)))")
            if !category.isPresent {
                print("    not present on this Mac\n")
                continue
            }
            if let refusal = category.refusal {
                print("    skipped: \(refusal)\n")
                continue
            }
            let items = category.cleanableItems
            if items.isEmpty { print("    nothing to clean") }
            for (index, item) in items.enumerated() {
                let selected = includeInUse || !item.inUse
                if selected { chosen.append(item) } else { leftInUse += 1 }
                if index < limit {
                    let mark = selected ? "•" : " "
                    print("  \(mark) \(leftPad(Format.bytes(item.bytes), 10))  \(item.name)\(item.inUse ? "  (in use)" : "")")
                }
            }
            if items.count > limit {
                let rest = items.dropFirst(limit).reduce(0) { $0 + $1.bytes }
                print("    \(leftPad(Format.bytes(rest), 10))  … in \(Format.count(items.count - limit, "smaller item")) (--all lists them)")
            }
            if !category.blockedItems.isEmpty {
                print("    left out: \(Format.count(category.blockedItems.count, "folder")) macOS doesn't let apps read")
            }
            print("")
        }

        let total = chosen.reduce(0) { $0 + $1.bytes }
        if leftInUse > 0 {
            print("\(Format.count(leftInUse, "item")) in use by running apps left out (--include-in-use adds them).")
        }
        guard !chosen.isEmpty else {
            print("Nothing to clean.")
            return 0
        }
        guard arguments.flag("--apply") else {
            print("Would free \(Format.bytes(total)) by emptying \(Format.count(chosen.count, "item")) marked •.")
            print("Nothing was deleted. Add --apply to delete permanently.")
            return 0
        }
        guard confirm("Permanently delete \(Format.bytes(total)) of caches and logs? This can't be undone.", arguments) else {
            print("Canceled. Nothing was deleted.")
            return 1
        }

        let report = environment.cleanup.clean(chosen)
        print("Freed \(Format.bytes(report.freedBytes)).")
        for outcome in report.partial {
            print("  partly cleaned: \(outcome.item.name): \(Format.count(outcome.problems.count, "item")) couldn't be deleted")
        }
        for outcome in report.refused {
            print("  left alone: \(outcome.item.name): \(outcome.refusal ?? "refused")")
        }
        return 0
    }

    // MARK: organize / undo

    static func organize(_ rest: [String], _ arguments: Arguments, _ environment: SweepEnvironment) throws -> Int32 {
        guard rest.count == 1 else { throw UsageError(message: "organize takes exactly one folder") }
        let layout: OrganizeLayout
        switch arguments.value("--layout") ?? "type" {
        case "type": layout = .byKind
        case "type-month": layout = .byKindThenMonth
        case "month": layout = .byMonth
        case let other: throw UsageError(message: "--layout: “\(other)” isn't one of type, type-month, month")
        }

        let plan = try environment.organizer.plan(
            for: folder(rest[0], environment),
            options: OrganizeOptions(layout: layout, moveUnrecognized: arguments.flag("--other")))
        let where_ = Format.path(plan.root, home: environment.home)

        for group in plan.movesByFolder {
            let relative = String(group.folder.path.dropFirst(plan.root.path.count + 1))
            let bytes = group.moves.reduce(0) { $0 + $1.size }
            print("\(relative)/  (\(Format.count(group.moves.count, "file")), \(Format.bytes(bytes)))")
            for move in group.moves {
                let renamed = move.isRenamed ? "  →  \(move.destination.lastPathComponent)" : ""
                print("    \(move.source.lastPathComponent)\(renamed)")
            }
        }

        let reasons = Dictionary(grouping: plan.leftAlone, by: \.reason)
        if !reasons.isEmpty {
            print(plan.isEmpty ? "Left where they are:" : "\nLeft where they are:")
            for reason in LeftAlone.Reason.allCases {
                if let count = reasons[reason]?.count { print("    \(count) × \(reason.explanation.lowercased())") }
            }
        }
        guard !plan.isEmpty else {
            print("Nothing to organize in \(where_).")
            return 0
        }

        guard arguments.flag("--apply") else {
            print("\n\(Format.count(plan.moves.count, "file")) would move within \(where_) "
                + "(\(Format.count(plan.newFolders.count, "new folder"))). Nothing is deleted or overwritten.")
            print("Nothing was moved. Add --apply to move them.")
            return 0
        }

        let report = environment.organizer.apply(plan, history: environment.history)
        print("\nMoved \(Format.count(report.moved.count, "file")) in \(where_).")
        for failure in report.failed {
            print("  left in place: \(failure.file.lastPathComponent): \(failure.reason)")
        }
        if report.recordID != nil { print("Undo with: \(Brand.command) undo") }
        return report.failed.isEmpty ? 0 : 1
    }

    static func undo(_ rest: [String], _ arguments: Arguments, _ environment: SweepEnvironment) -> Int32 {
        let records = environment.history.records()
        if arguments.flag("--list") {
            if records.isEmpty { print("No organize runs recorded.") }
            for record in records {
                let when = record.date.formatted(date: .abbreviated, time: .shortened)
                let state = record.undoneAt == nil ? "" : "  (undone)"
                print("\(record.id.uuidString.prefix(8))  \(when)  \(leftPad(Format.count(record.moves.count, "file"), 9))  "
                    + "\(Format.path(record.root, home: environment.home))\(state)")
            }
            return 0
        }

        let record: OrganizeRecord?
        if let wanted = rest.first?.lowercased() {
            record = records.first { $0.id.uuidString.lowercased().hasPrefix(wanted) }
        } else {
            record = records.first(where: \.canUndo)
        }
        guard let record else {
            print("Nothing to undo.")
            return 1
        }
        guard record.canUndo else {
            print("That run has already been undone.")
            return 1
        }

        let report = environment.organizer.undo(record, history: environment.history)
        print("Put back \(Format.count(report.restored.count, "file")) in \(Format.path(record.root, home: environment.home)).")
        for skip in report.skipped {
            print("  left in place: \(skip.file.lastPathComponent): \(skip.reason)")
        }
        if !report.keptFolders.isEmpty {
            print("  kept \(Format.count(report.keptFolders.count, "folder")) that now hold other things")
        }
        return report.skipped.isEmpty ? 0 : 1
    }

    // MARK: dupes

    static func dupes(_ rest: [String], _ arguments: Arguments, _ environment: SweepEnvironment) throws -> Int32 {
        guard !rest.isEmpty else { throw UsageError(message: "dupes needs at least one folder") }
        var options = DuplicateOptions()
        if let size = arguments.value("--min-size") { options.minimumSize = try parseSize(size) }
        options.includeHidden = arguments.flag("--hidden")
        if arguments.flag("--all-folders") { options.excludedFolderNames = [] }

        let rule: KeepRule
        switch arguments.value("--keep") ?? "oldest" {
        case "oldest": rule = .oldest
        case "newest": rule = .newest
        case "shortest-path": rule = .shortestPath
        case let other: throw UsageError(message: "--keep: “\(other)” isn't one of oldest, newest, shortest-path")
        }

        let result = try environment.duplicates.scan(rest.map { folder($0, environment) }, options: options)
        var chosen = Set<String>()
        for group in result.groups {
            let keeper = group.keeper(by: rule)
            print("\(group.files.count) copies · \(Format.bytes(group.size)) each · \(Format.bytes(group.reclaimableBytes)) reclaimable")
            for file in group.files {
                let keep = file.id == keeper.id
                if !keep { chosen.insert(file.id) }
                print("    \(keep ? "keep  " : "remove")  \(Format.path(file.url, home: environment.home))")
            }
        }

        let stats = result.stats
        var notes: [String] = []
        if stats.skippedCloudOnly > 0 { notes.append("\(stats.skippedCloudOnly) cloud-only") }
        if stats.skippedUnreadable > 0 { notes.append("\(stats.skippedUnreadable) unreadable") }
        if stats.hardLinksCollapsed > 0 { notes.append("\(stats.hardLinksCollapsed) hard links") }
        let skipped = notes.isEmpty ? "" : " Skipped: \(notes.joined(separator: ", "))."

        guard !result.groups.isEmpty else {
            print("No duplicates among \(Format.count(stats.filesExamined, "file")).\(skipped)")
            return 0
        }
        print("\n\(Format.count(result.duplicateCount, "duplicate")) in \(Format.count(result.groups.count, "group")) "
            + "among \(Format.count(stats.filesExamined, "file")); \(Format.bytes(result.reclaimableBytes)) reclaimable.\(skipped)")

        guard arguments.flag("--apply") else {
            print("Nothing was removed. Add --apply to move the copies marked “remove” to the Trash.")
            return 0
        }
        guard confirm("Move \(Format.count(chosen.count, "file")) to the Trash?", arguments) else {
            print("Canceled. Nothing was removed.")
            return 1
        }

        let report = environment.remover.remove(chosen, from: result.groups)
        let destination = environment.isSandbox ? "the sandbox's .Trash folder" : "the Trash"
        print("Moved \(Format.count(report.removed.count, "file")) (\(Format.bytes(report.bytesMovedToTrash))) to \(destination).")
        if !environment.isSandbox { print("The space comes back when you empty the Trash yourself.") }
        for skip in report.skipped {
            print("  left in place: \(Format.path(skip.file.url, home: environment.home)): \(skip.reason)")
        }
        return 0
    }

    // MARK: apps / quit

    static let groupAliases: [String: AppGroup] = [
        "browser": .browsers, "chat": .communication, "mail": .communication, "music": .media,
        "video": .media, "dev": .developer, "design": .creative, "photo": .creative,
        "game": .games, "utility": .utilities,
    ]

    static func quitter(_ environment: SweepEnvironment) -> AppQuitter {
        environment.quitter(
            ownPID: ProcessInfo.processInfo.processIdentifier,
            keepOpen: Set(environment.settings.load().keepOpen))
    }

    static func apps(_ environment: SweepEnvironment) -> Int32 {
        let listing = quitter(environment).listing()
        if listing.isEmpty { print("No apps to show.") }
        // Apps that are keeping the Mac awake are never quit for being unused.
        let busy = WorkspaceAppSource.busyPIDs(among: Set(listing.flatMap { $0.apps.map(\.app.pid) }))
        for group in listing {
            print("\(group.group.title)  [\(group.group.rawValue)]")
            for entry in group.apps {
                var marks = ""
                if entry.isPinned { marks += "  (keep open)" }
                if busy.contains(entry.app.pid) { marks += "  (busy: keeping the Mac awake)" }
                print("    \(pad(entry.app.name, 26))  \(entry.app.bundleID ?? "")\(marks)")
            }
        }
        return 0
    }

    static func quit(_ rest: [String], _ arguments: Arguments, _ environment: SweepEnvironment) async throws -> Int32 {
        var groups = Set<AppGroup>()
        for name in rest.map({ $0.lowercased() }) {
            guard let group = AppGroup(rawValue: name) ?? groupAliases[name] else {
                throw UsageError(message: "unknown app type “\(name)”. "
                    + "Types: \(AppGroup.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            groups.insert(group)
        }
        let bundleID = arguments.value("--app")?.lowercased()
        guard !groups.isEmpty || bundleID != nil else {
            throw UsageError(message: "quit needs an app type (see “\(Brand.command) apps”) or --app <bundle-id>")
        }

        let quitter = quitter(environment)
        let listing = quitter.listing()
        var targets = listing.filter { groups.contains($0.group) }.flatMap(\.quittable)
        if let bundleID {
            targets += listing.flatMap(\.quittable).filter { $0.bundleID?.lowercased() == bundleID }
        }
        guard !targets.isEmpty else {
            print("No matching apps are running.")
            return 0
        }

        let names = targets.map(\.name).joined(separator: ", ")
        guard arguments.flag("--apply") else {
            print("Would quit \(Format.count(targets.count, "app")): \(names)")
            print("Nothing was closed. Add --apply to quit them.")
            return 0
        }

        let report = await quitter.quit(targets)
        if !report.quit.isEmpty {
            print("Quit: \(report.quit.map(\.name).joined(separator: ", "))")
        }
        if !report.stillRunning.isEmpty {
            print("Still open (probably asking about unsaved changes): "
                + report.stillRunning.map(\.name).joined(separator: ", "))
        }
        for refusal in report.refused {
            print("Not quit: \(refusal.app.name): \(refusal.reason)")
        }
        return report.stillRunning.isEmpty ? 0 : 1
    }

    // MARK: installers

    static func installers(_ arguments: Arguments, _ environment: SweepEnvironment) -> Int32 {
        let context = WorkspaceAppSource.runContext()
        let scan = environment.installers.scan(runningBundlePaths: context.runningBundlePaths)
        let home = environment.home
        let withReceipts = arguments.flag("--receipts")

        guard !scan.searched.isEmpty else {
            print("There is no Downloads or Desktop folder to look in.")
            return 0
        }
        guard !scan.items.isEmpty else {
            print("No installers in \(scan.searched.map { Format.path($0, home: home) }.joined(separator: " or ")).")
            return 0
        }

        func line(_ item: InstallerItem, marked: Bool) -> String {
            "  \(marked ? "•" : " ") \(leftPad(Format.bytes(item.size), 10))  "
                + "\(pad(Format.path(item.url, home: home), 44))  \(item.explanation)"
        }

        let chosen = scan.removable.filter { withReceipts || $0.isConfirmedByApp }
        let offered = scan.removable.filter { !chosen.contains($0) }
        if !scan.removable.isEmpty {
            print("No longer needed:")
            for item in chosen { print(line(item, marked: true)) }
            for item in offered { print(line(item, marked: false)) }
        }
        if !scan.kept.isEmpty {
            print(scan.removable.isEmpty ? "Kept because…" : "\nKept because…")
            for item in scan.kept { print(line(item, marked: false)) }
        }
        if !offered.isEmpty {
            print("\n\(Format.count(offered.count, "package")) left unmarked: macOS has a record of installing "
                + "\(offered.count == 1 ? "it" : "them"), but that record stays even after an app is removed. "
                + "Add --receipts to include \(offered.count == 1 ? "it" : "them").")
        }

        let destination = environment.isSandbox ? "the sandbox's .Trash folder" : "the Trash"
        guard !chosen.isEmpty else {
            print("\nNothing to remove.")
            return 0
        }
        let total = chosen.reduce(0) { $0 + $1.size }
        guard arguments.flag("--apply") else {
            print("\nWould move \(Format.count(chosen.count, "item")) marked • (\(Format.bytes(total))) to \(destination).")
            print("Nothing was removed. Add --apply to move them.")
            return 0
        }
        guard confirm("Move \(Format.count(chosen.count, "installer")) (\(Format.bytes(total))) to the Trash?", arguments) else {
            print("Canceled. Nothing was removed.")
            return 1
        }

        let report = environment.installerRemover.remove(chosen, runningBundlePaths: context.runningBundlePaths)
        print("\nMoved \(Format.count(report.removed.count, "installer")) "
            + "(\(Format.bytes(report.bytesMovedToTrash))) to \(destination).")
        if !environment.isSandbox { print("The space comes back when you empty the Trash yourself.") }
        for skip in report.skipped {
            print("  left in place: \(Format.path(skip.item.url, home: home)): \(skip.reason)")
        }
        return 0
    }

    // MARK: suggest / tasks / auto / log

    static let taskNames = ["caches", "organize", "duplicates", "installers", "unused-apps"]

    static func task(named name: String) throws -> AutomationTask {
        switch name.lowercased() {
        case "caches", "cache", "clean": return .caches
        case "organize", "organise", "downloads": return .organize
        case "duplicates", "dupes": return .duplicates
        case "installers", "installer": return .installers
        case "unused-apps", "unusedapps", "unused", "apps": return .unusedApps
        default:
            throw UsageError(message: "unknown task “\(name)”. Tasks: \(taskNames.joined(separator: ", "))")
        }
    }

    static func name(of task: AutomationTask) -> String {
        switch task {
        case .caches: "caches"
        case .organize: "organize"
        case .duplicates: "duplicates"
        case .installers: "installers"
        case .unusedApps: "unused-apps"
        }
    }

    static func taskList(_ text: String) throws -> [AutomationTask] {
        try text.split(separator: ",").map { try task(named: $0.trimmingCharacters(in: .whitespaces)) }
    }

    static func suggest(_ environment: SweepEnvironment) -> Int32 {
        let settings = environment.settings.load()
        // Asked for by name, so every area is looked at, not only the ones the
        // background checks cover.
        let entry = environment.runner.run(
            AutomationTask.schedulable, settings: settings, trigger: "\(Brand.command) suggest", apply: false,
            context: WorkspaceAppSource.runContext())
        let findings = Suggestions.findings(from: entry.outcomes, settings: settings.automation)

        let commands: [AutomationTask: String] = [
            .caches: "\(Brand.command) clean", .organize: "\(Brand.command) organize ~/Downloads", .duplicates: "\(Brand.command) dupes <folder>",
            .installers: "\(Brand.command) installers",
        ]
        if findings.isEmpty {
            print("Nothing worth cleaning up right now.")
        } else {
            for finding in findings {
                print("  • \(pad(finding.headline, 62))  \(commands[finding.task] ?? "")")
            }
        }
        for outcome in entry.outcomes {
            for problem in outcome.problems { print("  note: \(problem)") }
        }
        if settings.duplicateFolders.isEmpty {
            print("  (No folders are listed under Duplicates, so duplicates weren't checked.)")
        }
        print("Nothing was changed.")
        return 0
    }

    static func tasks(_ arguments: Arguments, _ environment: SweepEnvironment) throws -> Int32 {
        let on = try arguments.value("--on").map(taskList) ?? []
        let off = try arguments.value("--off").map(taskList) ?? []
        var settings = environment.settings.load()
        if !on.isEmpty || !off.isEmpty {
            settings = environment.settings.update { settings in
                for task in on { settings.automation.setEnabled(task, true) }
                for task in off { settings.automation.setEnabled(task, false) }
            }
        }

        for task in AutomationTask.allCases {
            let state = settings.automation.isEnabled(task) ? "on " : "off"
            print("  \(state)  \(pad(name(of: task), 12))  \(task.title)")
        }
        let automation = settings.automation
        if automation.isEnabled(.unusedApps) {
            print("\nApps count as unused after \(Format.duration(Double(automation.unusedAfterMinutes) * 60)); "
                + "the app looks every \(Format.duration(Double(automation.unusedCheckMinutes) * 60)).")
        }
        let loose = automation.enabledButUnscheduled
        if !loose.isEmpty {
            print("\nSwitched on, but no schedule runs \(loose.count == 1 ? "it" : "them") yet: "
                + "\(loose.map(name(of:)).joined(separator: ", ")). Add one with “\(Brand.command) schedule add”.")
        }
        if automation.enabledTasks.isEmpty {
            print("\nNothing runs on its own. Switch a task on with: \(Brand.command) tasks --on caches")
        }
        return 0
    }

    static func auto(_ arguments: Arguments, _ environment: SweepEnvironment) -> Int32 {
        let settings = environment.settings.load()
        let enabled = AutomationTask.schedulable.filter(settings.automation.isEnabled)
        guard !enabled.isEmpty else {
            print("No tasks are switched on, so there is nothing to run.")
            print("Switch one on in the app under Automation, or with: \(Brand.command) tasks --on caches")
            return 0
        }

        let context = WorkspaceAppSource.runContext()
        let preview = environment.runner.run(
            enabled, settings: settings, trigger: "\(Brand.command) auto", apply: false, context: context)
        show(preview)
        guard preview.didSomething else {
            print("Nothing to do.")
            return 0
        }
        guard arguments.flag("--apply") else {
            print("Nothing was changed. Add --apply to do it.")
            return 0
        }
        let permanent = preview.outcomes.contains { $0.task == .caches && $0.count > 0 }
        let question = permanent
            ? "Go ahead? Caches and logs are deleted permanently; everything else can be put back."
            : "Go ahead?"
        guard confirm(question, arguments) else {
            print("Canceled. Nothing was changed.")
            return 1
        }

        let entry = environment.runner.run(
            enabled, settings: settings, trigger: "\(Brand.command) auto", apply: true, context: context)
        environment.activity.append(entry)
        print("")
        show(entry)
        if entry.outcomes.contains(where: { $0.undoRecord != nil }) { print("Undo the organizing with: \(Brand.command) undo") }
        return entry.hasProblems ? 1 : 0
    }

    /// - Parameter putBack: sorting runs whose files have since been put back.
    static func show(_ entry: ActivityEntry, putBack: Set<UUID> = []) {
        for outcome in entry.outcomes {
            print("  \(pad(name(of: outcome.task), 12))  \(outcome.summary)")
            if outcome.undoRecord.map(putBack.contains) ?? false {
                print("  \(pad("", 12))    The files have been put back since.")
            }
            for problem in outcome.problems { print("  \(pad("", 12))    – \(problem)") }
        }
    }

    static func log(_ arguments: Arguments, _ environment: SweepEnvironment) -> Int32 {
        let entries = environment.activity.entries()
        guard !entries.isEmpty else {
            print("No run has changed anything yet.")
            return 0
        }
        // A sorting run stays in the log after its files go back. Say so, as
        // the app's own lists do.
        let putBack = Set(environment.history.records().filter { $0.undoneAt != nil }.map(\.id))
        for entry in entries.prefix(arguments.flag("--all") ? Int.max : 10) {
            print("\(entry.date.formatted(date: .abbreviated, time: .standard))  \(entry.trigger)")
            show(entry, putBack: putBack)
        }
        if entries.count > 10, !arguments.flag("--all") {
            print("… and \(Format.count(entries.count - 10, "earlier run")) (--all lists them)")
        }
        return 0
    }

    // MARK: schedule

    static let dayNames = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    static func schedule(_ rest: [String], _ arguments: Arguments, _ environment: SweepEnvironment) throws -> Int32 {
        switch rest.first ?? "list" {
        case "list":
            return listSchedules(environment.settings.load())
        case "add":
            guard rest.count == 2, !rest[1].trimmingCharacters(in: .whitespaces).isEmpty else {
                throw UsageError(message: "schedule add takes one name, in quotes if it has spaces")
            }
            let tasks = try arguments.value("--tasks").map(taskList) ?? AutomationTask.schedulable
            guard !tasks.isEmpty, !tasks.contains(.unusedApps) else {
                throw UsageError(message: "--tasks: choose from caches, organize, duplicates, installers. "
                    + "Unused apps are looked for on their own, every few minutes, once switched on.")
            }
            let new = Schedule(
                name: rest[1], recurrence: try recurrence(arguments),
                tasks: AutomationTask.schedulable.filter(tasks.contains))
            let settings = environment.settings.update { $0.automation.put(new) }
            print("Added “\(new.name)” (\(new.recurrence.summary())).")
            let off = new.tasks.filter { !settings.automation.isEnabled($0) }
            if !off.isEmpty {
                print("Switched off, so skipped until you switch \(off.count == 1 ? "it" : "them") on: "
                    + "\(off.map(name(of:)).joined(separator: ", ")).  (\(Brand.command) tasks --on …)")
            }
            print("Schedules run while \(Brand.name) is open in the menu bar.")
            return 0
        case "remove", "pause", "resume":
            guard rest.count == 2 else { throw UsageError(message: "schedule \(rest[0]) takes an id or a name") }
            let wanted = rest[1].lowercased()
            let schedules = environment.settings.load().automation.schedules
            let matches = schedules.filter {
                $0.id.uuidString.lowercased().hasPrefix(wanted) || $0.name.lowercased() == wanted
            }
            guard let match = matches.first, matches.count == 1 else {
                print(matches.isEmpty ? "No schedule matches “\(rest[1])”." : "More than one schedule matches “\(rest[1])”; use its id.")
                return 1
            }
            environment.settings.update { settings in
                switch rest[0] {
                case "remove": settings.automation.schedules.removeAll { $0.id == match.id }
                case "pause": settings.automation.setPaused(match.id, true)
                // Counted from now, so the runs missed while paused aren't owed.
                default: settings.automation.setPaused(match.id, false)
                }
            }
            print(["remove": "Removed", "pause": "Paused", "resume": "Resumed"][rest[0]]! + " “\(match.name)”.")
            return 0
        case let other:
            throw UsageError(message: "schedule: “\(other)” isn't one of list, add, pause, resume, remove")
        }
    }

    static func listSchedules(_ settings: SweepSettings) -> Int32 {
        let schedules = settings.automation.schedules
        guard !schedules.isEmpty else {
            print("No schedules. Add one with, for example:")
            print("  \(Brand.command) schedule add \"Evening tidy\" --at 18:00 --tasks caches,organize")
            return 0
        }
        let now = Date()
        for schedule in schedules {
            let next: String
            if schedule.isPaused {
                next = "paused"
            } else if settings.automation.runnable(schedule).isEmpty {
                next = "waiting (its tasks are off)"
            } else if let due = schedule.nextDue(asOf: now) {
                next = due <= now ? "due now" : "next \(due.formatted(date: .abbreviated, time: .shortened))"
            } else {
                next = "never"
            }
            let listed = schedule.tasks.map { task in
                settings.automation.isEnabled(task) ? name(of: task) : "\(name(of: task)) (off)"
            }
            print("\(schedule.id.uuidString.prefix(8).lowercased())  \(pad(schedule.name, 20))  "
                + "\(pad(schedule.recurrence.summary(), 30))  \(pad(next, 26))  \(listed.joined(separator: ", "))")
        }
        print("\nSchedules run while \(Brand.name) is open in the menu bar. A run missed while the Mac "
            + "was asleep or \(Brand.name) was closed happens once, as soon as \(Brand.name) is running again.")
        return 0
    }

    static func recurrence(_ arguments: Arguments) throws -> Recurrence {
        switch (arguments.value("--every"), arguments.value("--at")) {
        case (let every?, nil):
            guard arguments.value("--days") == nil else { throw UsageError(message: "--days goes with --at, not --every") }
            let units: [Character: Int] = ["s": 1, "m": 60, "h": 3_600, "d": 86_400]
            var digits = every.lowercased()
            guard let unit = digits.popLast().flatMap({ units[$0] }), let amount = Int(digits), amount > 0 else {
                throw UsageError(message: "--every: “\(every)” isn't a span like 30m, 6h or 1d")
            }
            guard amount * unit >= Recurrence.minimumSeconds else {
                throw UsageError(message: "--every: the shortest gap is \(Recurrence.minimumSeconds) seconds")
            }
            return .every(seconds: amount * unit)
        case (nil, let at?):
            let parts = at.split(separator: ":").map { Int($0) }
            guard parts.count == 2, let hour = parts[0], let minute = parts[1],
                  (0...23).contains(hour), (0...59).contains(minute)
            else { throw UsageError(message: "--at: “\(at)” isn't a time like 18:00") }
            guard let days = arguments.value("--days") else { return .daily(hour: hour, minute: minute) }
            let weekdays = try days.split(separator: ",").map { day -> Int in
                guard let index = dayNames.firstIndex(of: String(day.lowercased().prefix(3))) else {
                    throw UsageError(message: "--days: “\(day)” isn't one of \(dayNames.joined(separator: ", "))")
                }
                return index + 1
            }
            guard !weekdays.isEmpty else { throw UsageError(message: "--days needs at least one day") }
            return .weekly(weekdays: Array(Set(weekdays)).sorted(), hour: hour, minute: minute)
        default:
            throw UsageError(message: "a schedule needs either --every (30m, 6h, 1d) or --at (18:00)")
        }
    }

    // MARK: Helpers

    static func makeEnvironment(_ arguments: Arguments) throws -> SweepEnvironment {
        let prefix = arguments.value("--only-prefix")
        guard let sandbox = arguments.value("--home") else {
            return SweepEnvironment(
                home: FileManager.default.homeDirectoryForCurrentUser, onlyBundleIDPrefix: prefix)
        }
        let url = URL(fileURLWithPath: sandbox, isDirectory: true)
        if let problem = SweepEnvironment.pretendHomeProblem(
            url, realHome: FileManager.default.homeDirectoryForCurrentUser) {
            throw UsageError(message: "--home: \(problem)")
        }
        return SweepEnvironment(home: url, sandbox: true, onlyBundleIDPrefix: prefix)
    }

    /// Turns a folder argument into a URL. A quoted `~/…` is taken relative to the
    /// environment's home folder, which matters in sandbox mode.
    static func folder(_ argument: String, _ environment: SweepEnvironment) -> URL {
        if argument == "~" { return environment.home }
        if argument.hasPrefix("~/") {
            return environment.home.appendingPathComponent(String(argument.dropFirst(2)), isDirectory: true)
        }
        return URL(fileURLWithPath: argument, isDirectory: true)
    }

    static func confirm(_ question: String, _ arguments: Arguments) -> Bool {
        if arguments.flag("--yes") { return true }
        guard isatty(STDIN_FILENO) != 0 else {
            say("Not running interactively, so there's nobody to confirm with. Add --yes to go ahead.")
            return false
        }
        print("\(question) Type “yes” to continue: ", terminator: "")
        return readLine()?.trimmingCharacters(in: .whitespaces).lowercased() == "yes"
    }

    /// `1500`, `64K`, `10M`, `2G`.
    static func parseSize(_ text: String) throws -> Int64 {
        let units: [Character: Int64] = ["k": 1_000, "m": 1_000_000, "g": 1_000_000_000]
        var digits = text.lowercased()
        var multiplier: Int64 = 1
        if let last = digits.last, let unit = units[last] {
            multiplier = unit
            digits.removeLast()
        }
        guard let number = Int64(digits), number >= 0 else {
            throw UsageError(message: "--min-size: “\(text)” isn't a size like 500, 64K, 10M or 2G")
        }
        return number * multiplier
    }

    static func pad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
    }

    static func leftPad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text : String(repeating: " ", count: width - text.count) + text
    }

    static func say(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}

struct UsageError: Error {
    let message: String
}

/// Minimal option parser: `--flag`, `--name value`, `--name=value`, and positionals.
struct Arguments {
    static let valueOptions: Set<String> = [
        "--home", "--only-prefix", "--only", "--layout", "--min-size", "--keep", "--app",
        "--on", "--off", "--every", "--at", "--days", "--tasks",
    ]
    static let flagOptions: Set<String> = [
        "--apply", "--yes", "--all", "--include-in-use", "--other", "--list", "--hidden",
        "--all-folders", "--receipts", "--help", "--version",
    ]

    private(set) var positional: [String] = []
    private var flags = Set<String>()
    private var values: [String: String] = [:]

    init(_ raw: [String]) throws {
        var index = 0
        while index < raw.count {
            let argument = raw[index]
            index += 1

            if argument == "-h" {
                flags.insert("--help")
            } else if argument.hasPrefix("--"), let equals = argument.firstIndex(of: "=") {
                let name = String(argument[..<equals])
                guard Self.valueOptions.contains(name) else { throw UsageError(message: "unknown option \(name)") }
                values[name] = String(argument[argument.index(after: equals)...])
            } else if Self.valueOptions.contains(argument) {
                guard index < raw.count else { throw UsageError(message: "\(argument) needs a value") }
                values[argument] = raw[index]
                index += 1
            } else if Self.flagOptions.contains(argument) {
                flags.insert(argument)
            } else if argument.hasPrefix("-"), argument.count > 1 {
                throw UsageError(message: "unknown option \(argument)")
            } else {
                positional.append(argument)
            }
        }
    }

    func flag(_ name: String) -> Bool { flags.contains(name) }
    func value(_ name: String) -> String? { values[name] }
}
