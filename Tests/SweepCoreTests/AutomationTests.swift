import Foundation
import Testing
@testable import SweepCore

@Suite("Automation")
struct AutomationTests {
    let box: Sandbox
    let inspector: FakeInspector
    let environment: SweepEnvironment
    /// An hour from now, so the fixture files no longer count as "only just arrived".
    let later = Date().addingTimeInterval(3_600)

    init() throws {
        box = try Sandbox()

        // Caches: one that belongs to nothing, one that belongs to a running app.
        try box.file("Library/Caches/com.example.idle/data.bin", bytes: 4_000)
        try box.file("Library/Caches/com.example.busy/data.bin", bytes: 6_000)
        try box.file("Library/Logs/old.log", bytes: 1_000)

        // Loose files to organize, and one that isn't in Downloads.
        try box.file("Downloads/photo.jpg", "a photo")
        try box.file("Downloads/report.pdf", "a report")
        try box.file("Downloads/Keep/inside.jpg", "in a folder already")
        try box.file("Documents/letter.pdf", "not in Downloads")

        // Two identical files.
        try box.file("Documents/Dupes/original.bin", bytes: 5_000, fill: 0x42)
        try box.file("Documents/Dupes/Copies/copy.bin", bytes: 5_000, fill: 0x42)

        // One installed app, and installers of three kinds.
        try box.app("Applications/Example.app", id: "com.example.app", version: "2.0")
        try box.file("Downloads/Example.dmg", bytes: 9_000)
        try box.file("Downloads/Stranger.dmg", bytes: 7_000)
        try box.file("Downloads/Tools.pkg", bytes: 2_000)

        inspector = FakeInspector(
            [
                "Example.dmg": FakeInspector.app("com.example.app", "2.0"),
                "Stranger.dmg": FakeInspector.app("com.example.stranger", "1.0", name: "Stranger"),
                "Tools.pkg": .contents(InstallerContents(packages: [PackageRef(id: "com.example.tools", version: "1.0")])),
            ],
            receipts: ["com.example.tools": "1.0"])
        environment = SweepEnvironment(home: box.home, sandbox: true, inspector: inspector)
    }

    private func settings(enabling tasks: [AutomationTask] = []) -> SweepSettings {
        var settings = SweepSettings()
        settings.duplicateFolders = [box.url("Documents/Dupes").path]
        for task in tasks { settings.automation.setEnabled(task, true) }
        return settings
    }

    private func outcome(_ task: AutomationTask, in entry: ActivityEntry) -> TaskOutcome? {
        entry.outcomes.first { $0.task == task }
    }

    // MARK: Defaults

    @Test func aFreshInstallDoesNothingOnItsOwn() {
        let fresh = SweepSettings()
        #expect(fresh.automation.enabledTasks.isEmpty)
        #expect(fresh.automation.schedules.isEmpty)
        for task in AutomationTask.allCases {
            #expect(!fresh.automation.isEnabled(task), "\(task) must start switched off")
        }
        // Background checks start with the areas that need no access to the user's folders.
        #expect(fresh.automation.checkAreas == [.caches, .unusedApps])
    }

    @Test func nothingRunsWhileEverySwitchIsOff() {
        let before = box.everything()
        let entry = environment.runner.run(
            AutomationTask.allCases, settings: settings(), trigger: "test", apply: true,
            context: nothingRunning(now: later))
        #expect(entry.outcomes.isEmpty)
        #expect(!entry.didSomething)
        #expect(box.everything() == before)
    }

    @Test func aSwitchedOffTaskIsSkippedEvenWhenAskedFor() {
        let entry = environment.runner.run(
            [.caches, .organize, .duplicates, .installers], settings: settings(enabling: [.caches]),
            trigger: "test", apply: true, context: nothingRunning(now: later))
        #expect(entry.outcomes.map(\.task) == [.caches])
        #expect(box.exists("Downloads/photo.jpg"))
        #expect(box.exists("Documents/Dupes/Copies/copy.bin"))
        #expect(box.exists("Downloads/Example.dmg"))
    }

    // MARK: Previews

    @Test func aPreviewWorksEverythingOutAndTouchesNothing() {
        let before = box.everything()
        let entry = environment.runner.run(
            AutomationTask.allCases, settings: settings(), trigger: "check", apply: false,
            context: nothingRunning(now: later))

        // Always in the same order, whatever order was asked for.
        #expect(entry.outcomes.map(\.task) == [.organize, .duplicates, .installers, .caches])
        #expect(outcome(.organize, in: entry)?.count == 5)          // 2 loose files + 3 installers
        #expect(outcome(.duplicates, in: entry)?.count == 1)
        #expect(outcome(.duplicates, in: entry)?.bytes == 5_000)
        #expect(outcome(.installers, in: entry)?.count == 1)
        #expect(outcome(.installers, in: entry)?.bytes == 9_000)
        #expect(outcome(.caches, in: entry)?.count == 3)
        // Sizes are what the files take up on disk, so they are compared with a scan's own total.
        #expect(outcome(.caches, in: entry)?.bytes == environment.cleanup.scan().totalBytes)
        #expect((outcome(.caches, in: entry)?.bytes ?? 0) >= 11_000)
        for outcome in entry.outcomes {
            #expect(outcome.summary.hasPrefix("Would "), "\(outcome.summary)")
        }
        #expect(box.everything() == before)
    }

    // MARK: Caches

    @Test func theCachesTaskSparesAppsThatAreOpen() {
        let context = RunContext(runningTokens: ["com.example.busy"], runningBundlePaths: [], now: later)
        let entry = environment.runner.run(
            [.caches], settings: settings(enabling: [.caches]), trigger: "test", apply: true, context: context)

        let result = outcome(.caches, in: entry)
        #expect(result?.count == 2)
        #expect((result?.bytes ?? 0) >= 5_000)
        #expect(result?.problems.isEmpty == true)
        #expect(result?.summary.contains("1 item in use by open apps left alone") == true)

        #expect(!box.exists("Library/Caches/com.example.idle/data.bin"))
        #expect(!box.exists("Library/Logs/old.log"))
        #expect(box.exists("Library/Caches/com.example.busy/data.bin"))
        // Folders are emptied, not removed, and nothing went to the Trash.
        #expect(box.exists("Library/Caches/com.example.idle"))
        #expect(!box.exists(".Trash"))
    }

    // MARK: Organize

    @Test func theOrganiseTaskSortsDownloadsAndCanBeUndone() throws {
        var chosen = settings(enabling: [.organize])
        chosen.organizeFolders = [box.url("Documents").path]       // listed for the tool, not for automatic runs
        let entry = environment.runner.run(
            [.organize], settings: chosen, trigger: "test", apply: true, context: nothingRunning(now: later))

        let result = try #require(outcome(.organize, in: entry))
        #expect(result.count == 5)
        #expect(result.problems.isEmpty)
        #expect(box.exists("Downloads/Images/photo.jpg"))
        #expect(box.exists("Downloads/Documents/report.pdf"))
        #expect(box.exists("Downloads/Installers/Example.dmg"))
        #expect(box.exists("Downloads/Keep/inside.jpg"))            // folders are never opened
        #expect(box.exists("Documents/letter.pdf"))                 // only Downloads is organized unattended

        // The run is in the history, so the activity log can offer Undo.
        let record = try #require(result.undoRecord.flatMap { environment.history.record($0) })
        let undone = environment.organizer.undo(record, history: environment.history)
        #expect(undone.restored.count == 5)
        #expect(box.exists("Downloads/photo.jpg"))
        #expect(!box.exists("Downloads/Images"))
    }

    @Test func theOrganiseTaskLeavesFilesThatHaveOnlyJustArrived() {
        // "Now" is really now: every fixture file is seconds old.
        let entry = environment.runner.run(
            [.organize], settings: settings(enabling: [.organize]), trigger: "test", apply: true,
            context: nothingRunning(now: Date()))
        let result = outcome(.organize, in: entry)
        #expect(result?.count == 0)
        #expect(result?.summary.contains("5 files that only just arrived will wait for the next run") == true)
        #expect(box.exists("Downloads/photo.jpg"))
        #expect(!box.exists("Downloads/Images"))
    }

    @Test func theSettlePeriodCanBeSwitchedOff() {
        var chosen = settings(enabling: [.organize])
        chosen.automation.organizeSettleMinutes = 0
        let entry = environment.runner.run(
            [.organize], settings: chosen, trigger: "test", apply: true, context: nothingRunning(now: Date()))
        #expect(outcome(.organize, in: entry)?.count == 5)
    }

    // MARK: Duplicates

    @Test func theDuplicatesTaskKeepsOneCopyAndUsesTheTrash() {
        let entry = environment.runner.run(
            [.duplicates], settings: settings(enabling: [.duplicates]), trigger: "test", apply: true,
            context: nothingRunning(now: later))

        let result = outcome(.duplicates, in: entry)
        #expect(result?.count == 1)
        #expect(result?.bytes == 5_000)
        let survivors = ["Documents/Dupes/original.bin", "Documents/Dupes/Copies/copy.bin"].filter(box.exists)
        #expect(survivors.count == 1)
        // The other copy is in the pretend Trash, intact: nothing was deleted for good.
        #expect(box.allFiles(in: ".Trash").count == 1)
    }

    @Test func theDuplicatesTaskSaysWhichFoldersItCouldNotUse() {
        var chosen = settings(enabling: [.duplicates])
        chosen.duplicateFolders += [box.url("Library").path, box.url("Gone").path]
        let entry = environment.runner.run(
            [.duplicates], settings: chosen, trigger: "test", apply: false, context: nothingRunning(now: later))
        let result = outcome(.duplicates, in: entry)
        #expect(result?.count == 1)                                  // the good folder was still checked
        #expect(result?.problems.count == 2)
        #expect(result?.problems.contains { $0.hasPrefix("~/Library:") } == true)
    }

    @Test func theDuplicatesTaskNeedsFoldersToBeListed() {
        var chosen = settings(enabling: [.duplicates])
        chosen.duplicateFolders = []
        let entry = environment.runner.run(
            [.duplicates], settings: chosen, trigger: "test", apply: true, context: nothingRunning(now: later))
        #expect(outcome(.duplicates, in: entry)?.count == 0)
        #expect(box.exists("Documents/Dupes/Copies/copy.bin"))
    }

    // MARK: Installers

    @Test func theInstallersTaskTakesOnlyWhatItHasSeenInstalled() {
        let entry = environment.runner.run(
            [.installers], settings: settings(enabling: [.installers]), trigger: "test", apply: true,
            context: nothingRunning(now: later))

        let result = outcome(.installers, in: entry)
        #expect(result?.count == 1)
        #expect(result?.bytes == 9_000)
        #expect(!box.exists("Downloads/Example.dmg"))
        #expect(box.exists(".Trash/Example.dmg"))
        #expect(box.exists("Downloads/Stranger.dmg"))                // its app isn't installed
        // macOS remembers installing the package, but a record isn't the app itself.
        #expect(box.exists("Downloads/Tools.pkg"))
        #expect(result?.summary.contains("1 package that may be finished with is listed under Installers") == true)
        #expect(box.exists("Applications/Example.app/Contents/Info.plist"))
    }

    // MARK: Suggestions

    @Test func suggestionsLeaveOutSmallFinds() {
        var thresholds = AutomationSettings()
        thresholds.suggestCachesAbove = 1_000
        thresholds.suggestLooseFilesAbove = 10
        thresholds.suggestDuplicatesAbove = 1_000

        let outcomes = [
            TaskOutcome(task: .caches, summary: "", count: 3, bytes: 999),
            TaskOutcome(task: .organize, summary: "", count: 12, bytes: 5),
            TaskOutcome(task: .duplicates, summary: "", count: 1, bytes: 2_000),
            TaskOutcome(task: .installers, summary: "", count: 0, bytes: 0),
        ]
        let findings = Suggestions.findings(from: outcomes, settings: thresholds)
        #expect(findings.map(\.task) == [.organize, .duplicates])
        #expect(findings[0].headline == "12 loose files in Downloads can be sorted into folders")
        #expect(findings[1].headline.hasPrefix("1 duplicate file takes up "))

        let installers = Suggestions.findings(
            from: [TaskOutcome(task: .installers, summary: "", count: 2, bytes: 4_000)], settings: thresholds)
        #expect(installers.first?.headline.hasPrefix("2 installers for apps you already have") == true)
    }

    // MARK: Settings

    @Test func tasksAreSwitchedIndependently() {
        var automation = AutomationSettings()
        automation.setEnabled(.unusedApps, true)
        automation.setEnabled(.caches, true)
        #expect(automation.enabledTasks == [.caches, .unusedApps])   // stored in a fixed order
        automation.setEnabled(.caches, false)
        #expect(automation.enabledTasks == [.unusedApps])
        #expect(!automation.isEnabled(.organize))
    }

    @Test func aScheduleOnlyRunsTheTasksThatAreSwitchedOn() {
        var automation = AutomationSettings()
        let schedule = Schedule(
            name: "Tidy", recurrence: .every(seconds: 3_600), tasks: [.caches, .organize, .unusedApps])
        #expect(automation.runnable(schedule).isEmpty)
        automation.setEnabled(.organize, true)
        automation.setEnabled(.unusedApps, true)
        #expect(automation.runnable(schedule) == [.organize])          // unused apps have their own cycle
    }

    @Test func aScheduleWithNothingToRunIsNeverOwedARun() {
        let made = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var automation = AutomationSettings()
        automation.schedules = [
            Schedule(name: "Tidy", recurrence: .every(seconds: 3_600), tasks: [.caches], since: made),
        ]
        // A week later it is long overdue on paper, but its only task is off.
        let later = made.addingTimeInterval(7 * 86_400)
        #expect(Schedules.due(automation.schedules, at: later).count == 1)
        #expect(automation.dueSchedules(at: later).isEmpty)
        #expect(automation.nextRun(asOf: later) == nil)
    }

    @Test func switchingATaskOnNeverSetsOffAnOverdueRun() {
        let made = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let later = made.addingTimeInterval(7 * 86_400)
        var automation = AutomationSettings()
        automation.schedules = [
            Schedule(name: "Tidy", recurrence: .every(seconds: 3_600), tasks: [.caches, .organize], since: made),
        ]

        automation.setEnabled(.caches, true, now: later)
        // Its time is counted from the moment it had something to do.
        #expect(automation.dueSchedules(at: later).isEmpty)
        #expect(automation.dueSchedules(at: later.addingTimeInterval(3_599)).isEmpty)
        #expect(automation.dueSchedules(at: later.addingTimeInterval(3_600)).map(\.name) == ["Tidy"])
        #expect(automation.nextRun(asOf: later)?.date == later.addingTimeInterval(3_600))

        // A schedule that was already running keeps its rhythm when a second task joins.
        automation.schedules[0].lastRun = later.addingTimeInterval(3_600)
        automation.setEnabled(.organize, true, now: later.addingTimeInterval(5_000))
        #expect(automation.schedules[0].since == later)
        #expect(automation.dueSchedules(at: later.addingTimeInterval(7_200)).map(\.name) == ["Tidy"])

        // Switching off and on again starts the count afresh too.
        automation.setEnabled(.caches, false, now: later)
        automation.setEnabled(.organize, false, now: later)
        let muchLater = later.addingTimeInterval(30 * 86_400)
        #expect(automation.dueSchedules(at: muchLater).isEmpty)
        automation.setEnabled(.organize, true, now: muchLater)
        #expect(automation.dueSchedules(at: muchLater).isEmpty)
        #expect(automation.schedules[0].since == muchLater)
    }

    @Test func savingOrResumingAScheduleNeverSetsOffARun() {
        let made = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var automation = AutomationSettings()
        automation.setEnabled(.caches, true, now: made)
        let tidy = Schedule(name: "Tidy", recurrence: .every(seconds: 3_600), tasks: [.caches], since: made)
        automation.put(tidy, now: made)
        #expect(automation.dueSchedules(at: made).isEmpty)                      // new: not at once

        // It ran once, then a week went by with Otto closed: a run is owed.
        automation.schedules[0].lastRun = made.addingTimeInterval(3_600)
        let later = made.addingTimeInterval(7 * 86_400)
        #expect(automation.dueSchedules(at: later).count == 1)

        // Editing it doesn't run it there and then, and keeps the record of its last run.
        var edited = automation.schedules[0]
        edited.name = "Hourly tidy"
        edited.lastRun = nil
        automation.put(edited, now: later)
        #expect(automation.schedules.map(\.name) == ["Hourly tidy"])
        #expect(automation.schedules[0].lastRun == made.addingTimeInterval(3_600))
        #expect(automation.dueSchedules(at: later).isEmpty)
        #expect(automation.dueSchedules(at: later.addingTimeInterval(3_600)).count == 1)

        // Paused for a month, then resumed: the runs it missed aren't owed.
        automation.setPaused(edited.id, true, now: later)
        let muchLater = later.addingTimeInterval(30 * 86_400)
        #expect(automation.dueSchedules(at: muchLater).isEmpty)
        automation.setPaused(edited.id, false, now: muchLater)
        #expect(automation.dueSchedules(at: muchLater).isEmpty)
        #expect(automation.dueSchedules(at: muchLater.addingTimeInterval(3_600)).count == 1)
    }

    @Test func twoSetsOfChangesToTheSettingsAreCombined() {
        var base = SweepSettings()
        base.duplicateFolders = ["/Users/someone/Documents"]
        base.automation.setEnabled(.caches, true)
        base.automation.setEnabled(.installers, true)
        base.automation.schedules = [Schedule(name: "Tidy", recurrence: .daily(hour: 12, minute: 30), tasks: [.caches])]

        // The command-line tool switches a task off and adds a schedule…
        var theirs = base
        theirs.automation.setEnabled(.caches, false)
        theirs.automation.schedules.append(
            Schedule(name: "Weekly", recurrence: .weekly(weekdays: [2], hour: 9, minute: 0), tasks: [.installers]))
        // …while the app, which hasn't seen that yet, changes other things.
        var mine = base
        mine.keepRule = .newest
        mine.keepOpen = ["com.example.music"]
        mine.automation.unusedAfterMinutes = 60
        mine.automation.setChecked(.organize, true)

        let merged = SweepSettings.merged(base: base, mine: mine, theirs: theirs)
        #expect(merged.automation.enabledTasks == [.installers])           // their off-switch survives
        #expect(merged.automation.schedules.map(\.name) == ["Tidy", "Weekly"])
        #expect(merged.keepRule == .newest)                                 // and so does everything of mine
        #expect(merged.keepOpen == ["com.example.music"])
        #expect(merged.automation.unusedAfterMinutes == 60)
        #expect(merged.automation.checkAreas.contains(.organize))
        #expect(merged.duplicateFolders == base.duplicateFolders)
    }

    @Test func whenBothChangeTheSameSettingTheLaterOneWins() {
        let base = SweepSettings()
        var theirs = base
        theirs.automation.unusedAfterMinutes = 30
        var mine = base
        mine.automation.unusedAfterMinutes = 240
        #expect(SweepSettings.merged(base: base, mine: mine, theirs: theirs).automation.unusedAfterMinutes == 240)

        // Nothing of mine changed: theirs comes through whole.
        #expect(SweepSettings.merged(base: base, mine: base, theirs: theirs) == theirs)
        // Nothing of theirs changed: mine does.
        #expect(SweepSettings.merged(base: base, mine: mine, theirs: base) == mine)
    }

    @Test func switchedOnTasksWithNoScheduleAreFlagged() {
        var automation = AutomationSettings()
        automation.setEnabled(.caches, true)
        automation.setEnabled(.installers, true)
        automation.setEnabled(.unusedApps, true)
        #expect(automation.enabledButUnscheduled == [.caches, .installers])

        automation.schedules = [
            Schedule(name: "A", recurrence: .every(seconds: 60), tasks: [.caches]),
            Schedule(name: "B", recurrence: .every(seconds: 60), tasks: [.installers], isPaused: true),
        ]
        #expect(automation.enabledButUnscheduled == [.installers])
    }

    @Test func anAreaJoinsTheBackgroundChecksTheFirstTimeItsToolIsUsed() {
        var automation = AutomationSettings()
        #expect(automation.mayCheck(.caches))
        #expect(!automation.mayCheck(.organize))

        automation.noteUsed(.organize)
        #expect(automation.mayCheck(.organize))

        // Unticked by the user: using the tool again doesn't tick it back.
        automation.setChecked(.organize, false)
        automation.noteUsed(.organize)
        #expect(!automation.mayCheck(.organize))

        automation.backgroundChecks = false
        #expect(!automation.mayCheck(.caches))
    }

    @Test func settingsFromBeforeAutomationStillLoad() throws {
        let store = SettingsStore(file: box.base.appendingPathComponent("old-settings.json"))
        try Data(#"{"keepOpen":["com.example.pinned"],"moveUnrecognized":true}"#.utf8).write(to: store.file)
        let loaded = store.load()
        #expect(loaded.keepOpen == ["com.example.pinned"])
        #expect(loaded.moveUnrecognized)
        #expect(loaded.automation == AutomationSettings())
    }

    @Test func everyAutomationSettingSurvivesBeingSaved() {
        var changed = SweepSettings()
        changed.automation.enabledTasks = [.organize, .installers]
        changed.automation.schedules = [
            Schedule(
                name: "Evening tidy", recurrence: .weekly(weekdays: [2, 6], hour: 18, minute: 15),
                tasks: [.organize, .caches], isPaused: true,
                since: Date(timeIntervalSinceReferenceDate: 800_000_000.123456),
                lastRun: Date(timeIntervalSinceReferenceDate: 800_000_100.654321)),
            Schedule(name: "Often", recurrence: .every(seconds: 900), tasks: [.installers]),
        ]
        changed.automation.backgroundChecks = false
        changed.automation.backgroundCheckHours = 2
        changed.automation.checkAreas = [.caches, .organize]
        changed.automation.areasOffered = [.organize]
        changed.automation.suggestCachesAbove = 5
        changed.automation.suggestLooseFilesAbove = 3
        changed.automation.suggestDuplicatesAbove = 7
        changed.automation.organizeSettleMinutes = 1
        changed.automation.unusedAfterMinutes = 45
        changed.automation.unusedCheckMinutes = 10

        // If a setting is added later and not covered here, this says so.
        let defaults = Mirror(reflecting: AutomationSettings()).children
        for (now, original) in zip(Mirror(reflecting: changed.automation).children, defaults) {
            #expect("\(now.value)" != "\(original.value)", "\(now.label ?? "?") isn't exercised by this test")
        }

        let store = SettingsStore(file: box.base.appendingPathComponent("support/settings.json"))
        store.save(changed)
        #expect(store.load() == changed)
        #expect(store.lastSaved() != nil)

        // A small update keeps everything else that was saved.
        let id = changed.automation.schedules[1].id
        let stamp = Date(timeIntervalSinceReferenceDate: 800_000_200)
        store.update { settings in
            if let index = settings.automation.schedules.firstIndex(where: { $0.id == id }) {
                settings.automation.schedules[index].lastRun = stamp
            }
        }
        var expected = changed
        expected.automation.schedules[1].lastRun = stamp
        #expect(store.load() == expected)
    }

    // MARK: Activity log

    @Test func theActivityLogKeepsTheNewestRunsFirst() {
        let log = ActivityLog(file: box.base.appendingPathComponent("support/activity.json"), limit: 3)
        #expect(log.entries().isEmpty)

        for hour in 0..<5 {
            log.append(ActivityEntry(
                date: day(2026, 12, 14).addingTimeInterval(Double(hour) * 3_600), trigger: "run \(hour)",
                outcomes: [TaskOutcome(task: .caches, summary: "Cleared.", count: hour, bytes: 10, problems: ["p"])]))
        }
        let entries = log.entries()
        #expect(entries.map(\.trigger) == ["run 4", "run 3", "run 2"])
        #expect(entries[0].outcomes.first?.count == 4)
        #expect(entries[0].didSomething && entries[0].hasProblems)
        #expect(!ActivityEntry(date: Date(), trigger: "x", outcomes: [TaskOutcome(task: .caches, summary: "")]).didSomething)
    }

    // MARK: Environment

    @Test func aPretendHomeKeepsEverythingInsideItself() {
        #expect(environment.installers.applicationFolders.map(\.path) == [box.url("Applications").path])
        #expect(environment.installers.searchFolders.map(\.path) == [box.url("Downloads").path, box.url("Desktop").path])
        #expect(environment.installerRemover.searchFolders == environment.installers.searchFolders)
        #expect(PathSafety.isInside(environment.activity.file, environment.supportDirectory))
        #expect(environment.onlyBundleIDPrefix == SweepEnvironment.dummyAppPrefix)
    }

    @Test func aPretendHomeMustBeASeparateRealFolder() throws {
        let real = box.home
        #expect(SweepEnvironment.pretendHomeProblem(box.url("Missing"), realHome: real) != nil)
        #expect(SweepEnvironment.pretendHomeProblem(try box.file("plain.txt"), realHome: real) != nil)
        #expect(SweepEnvironment.pretendHomeProblem(real, realHome: real)?.contains("is your real home folder") == true)
        #expect(SweepEnvironment.pretendHomeProblem(box.base, realHome: real)?.contains("contains your real home folder") == true)
        #expect(SweepEnvironment.pretendHomeProblem(URL(fileURLWithPath: "/"), realHome: real) != nil)

        let separate = box.base.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: separate, withIntermediateDirectories: true)
        #expect(SweepEnvironment.pretendHomeProblem(separate, realHome: real) == nil)
        // A folder inside the real home is fine; it is the other way round that isn't.
        #expect(SweepEnvironment.pretendHomeProblem(try box.folder("Scratch"), realHome: real) == nil)
    }
}
