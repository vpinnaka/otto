import AppKit
import SweepCore

/// The part of Otto that works without being asked: schedules, the check for
/// unused apps, and the background look for things worth cleaning up.
///
/// It lives inside the app. There is no launch agent, helper or daemon, so
/// installing Otto changes nothing about the system, and automatic runs happen
/// only while Otto is running in the menu bar. A run that was missed (the Mac was
/// asleep, or Otto wasn't open) is caught up the next time Otto looks.
///
/// Nothing here deletes, moves or quits anything unless the user has switched the
/// matching task on. ``AutomationRunner`` enforces that for the file tasks and
/// ``RunningAppsModel/quitUnusedAutomatically()`` for apps; the checks made here
/// are for scheduling, not for safety.
@MainActor
final class AutomationModel: ObservableObject {

    // MARK: What the windows show

    /// What the latest look found in the file areas, in the order of the sidebar.
    @Published private(set) var fileFindings: [Finding] = []
    /// One line per task saying what a run would do right now, from the latest look.
    @Published private(set) var previews: [AutomationTask: String] = [:]
    /// Tasks whose line is being worked out.
    @Published private(set) var previewing: Set<AutomationTask> = []
    /// What the last look found in each area, in full: the count and size as
    /// measured, including amounts too small to be worth a suggestion.
    @Published private(set) var measured: [AutomationTask: TaskOutcome] = [:]
    /// Automatic runs that changed something, newest first.
    @Published private(set) var entries: [ActivityEntry] = []
    /// Organize runs in the log that can still be undone.
    @Published private(set) var undoable: Set<UUID> = []
    /// Organize runs in the log whose files have since been put back.
    @Published private(set) var putBack: Set<UUID> = []
    /// The name of the run that is under way, if one is.
    @Published private(set) var running: String?
    @Published private(set) var isChecking = false
    @Published private(set) var lastChecked: Date?
    /// One line about the last thing that happened here.
    @Published private(set) var note: String?
    /// Kept current by the tick, so "next run" labels don't go stale.
    @Published private(set) var now = Date()
    @Published private(set) var unusedCount = 0

    /// Whether one of the tools in the window is in the middle of a scan or a change.
    var isToolBusy: () -> Bool = { false }

    private let environment: SweepEnvironment
    private let settings: SettingsBox
    private let apps: RunningAppsModel
    private let options: LaunchOptions

    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var isWorking = false
    private var cancelRun: (() -> Void)?
    private var cancelLook: (() -> Void)?
    /// One piece of runner work at a time: a run and a look never overlap, so
    /// nothing is hashed or measured twice at once.
    private var runnerBusy = false
    private var runnerQueue: [CheckedContinuation<Void, Never>] = []
    private var isShuttingDown = false
    private var stopRequested = false
    private var lastUnusedCheck = Date()
    private var nextCheck: Date
    private var logStamp: Date?

    /// The schedule made for the user when they switch on their first task.
    static let starterSchedule = (name: "Daily clean-up", hour: 12, minute: 30)

    init(environment: SweepEnvironment, settings: SettingsBox, apps: RunningAppsModel, options: LaunchOptions) {
        self.environment = environment
        self.settings = settings
        self.apps = apps
        self.options = options
        // The first look comes a little after launch, not during it.
        self.nextCheck = Date().addingTimeInterval(min(60, max(3, options.tickInterval * 2)))

        unusedCount = apps.unused.count
        apps.onUnusedChange = { [weak self, weak apps] in
            self?.unusedCount = apps?.unused.count ?? 0
        }
        reloadLog()
    }

    // MARK: The clock

    /// Starts looking at the clock. Called once, when the app has finished launching.
    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: options.tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        // Nothing here is urgent to the second, so let macOS line the timer up
        // with other work.
        timer.tolerance = options.tickInterval / 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        // After the Mac wakes, anything that came due while it slept is owed.
        let wake = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                try? await Task.sleep(for: .seconds(min(15, self.options.tickInterval)))
                self.tick()
            }
        }
        observers.append(wake)

        // Runs missed while Otto wasn't open are caught up shortly after launch.
        Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(min(5, self.options.tickInterval)))
            self.tick()
        }
    }

    /// One look at the clock. Cheap unless something is due.
    func tick() {
        now = Date()
        // The command-line tool may have changed the settings or added to the log.
        settings.reloadIfChangedOnDisk()
        if PathSafety.status(of: environment.activity.file)?.modified != logStamp { reloadLog() }
        apps.trackUsage()

        guard !isWorking else { return }
        isWorking = true
        Task { [weak self] in
            await self?.work()
            self?.isWorking = false
        }
    }

    private func work() async {
        await quitUnusedIfDue()
        await runDueSchedules()
        await checkIfDue()
    }

    // MARK: Switches

    func isEnabled(_ task: AutomationTask) -> Bool {
        settings.value.automation.isEnabled(task)
    }

    /// Switches a task on or off. Switching one on never runs it there and then.
    func setEnabled(_ task: AutomationTask, _ enabled: Bool) {
        settings.reloadIfChangedOnDisk()
        guard settings.value.automation.isEnabled(task) != enabled else { return }
        settings.value.automation.setEnabled(task, enabled)
        note = nil
        guard enabled else { return }

        settings.value.automation.noteUsed(task)
        if AutomationTask.schedulable.contains(task) {
            // A task with no schedule would never run, so the first one switched
            // on brings a schedule with it. The user can change or remove it.
            if settings.value.automation.schedules.isEmpty {
                let starter = Self.starterSchedule
                let schedule = Schedule(
                    name: starter.name,
                    recurrence: .daily(hour: starter.hour, minute: starter.minute),
                    tasks: AutomationTask.schedulable)
                settings.value.automation.schedules.append(schedule)
                let time = schedule.nextDue(asOf: Date())?.formatted(date: .omitted, time: .shortened) ?? ""
                note = "Added a schedule, “\(schedule.name)”, for every day at \(time). "
                    + "Change it under Schedules."
            }
            // Show what the first run would do. This is also the moment macOS asks
            // for access to the folder, while the user is looking at Otto, rather
            // than out of the blue when the schedule comes round.
            Task { [weak self] in await self?.look(at: [task]) }
        } else {
            // A full interval passes before the first check, leaving time to mark
            // apps Keep Open.
            lastUnusedCheck = Date()
        }
    }

    /// Schedulable tasks that are switched on, in running order.
    var enabledFileTasks: [AutomationTask] {
        AutomationTask.schedulable.filter(settings.value.automation.isEnabled)
    }

    var enabledCount: Int { settings.value.automation.enabledTasks.count }

    // MARK: Schedules

    var schedules: [Schedule] { settings.value.automation.schedules }

    /// Adds a schedule, or replaces the one with the same id. Either way its runs
    /// are counted from now, so saving never sets off a run that looks overdue.
    func save(_ schedule: Schedule) {
        settings.reloadIfChangedOnDisk()
        settings.value.automation.put(schedule)
        now = Date()
    }

    /// Pauses or resumes a schedule. Resuming doesn't fire off the runs that were
    /// missed while it was paused.
    func setPaused(_ schedule: Schedule, _ paused: Bool) {
        settings.reloadIfChangedOnDisk()
        settings.value.automation.setPaused(schedule.id, paused)
        now = Date()
    }

    func remove(_ schedule: Schedule) {
        settings.reloadIfChangedOnDisk()
        settings.value.automation.schedules.removeAll { $0.id == schedule.id }
    }

    /// Changes one schedule, starting from what is on disk right now so that a
    /// change the command-line tool has just made isn't written over.
    private func change(_ id: Schedule.ID, _ edit: (inout Schedule) -> Void) {
        settings.reloadIfChangedOnDisk()
        guard let index = settings.value.automation.schedules.firstIndex(where: { $0.id == id }) else { return }
        edit(&settings.value.automation.schedules[index])
        now = Date()
    }

    /// The tasks a schedule would really run: the ones it lists that are switched on.
    func runnable(_ schedule: Schedule) -> [AutomationTask] {
        settings.value.automation.runnable(schedule)
    }

    /// The soonest run that would actually do something.
    var nextRun: (schedule: Schedule, date: Date)? {
        settings.value.automation.nextRun(asOf: now)
    }

    /// When `task` next runs by itself, or `nil` if it is off or no schedule runs it.
    func nextRun(of task: AutomationTask) -> Date? {
        let automation = settings.value.automation
        guard automation.isEnabled(task) else { return nil }
        if task == .unusedApps { return nextUnusedCheck }
        return Schedules.next(automation.schedules.filter { automation.runnable($0).contains(task) }, asOf: now)?.date
    }

    /// When the unused-app check next happens, while that task is on.
    var nextUnusedCheck: Date? {
        let automation = settings.value.automation
        guard automation.isEnabled(.unusedApps) else { return nil }
        return lastUnusedCheck.addingTimeInterval(unusedCheckInterval(automation))
    }

    private func unusedCheckInterval(_ automation: AutomationSettings) -> TimeInterval {
        Double(max(1, automation.unusedCheckMinutes)) * options.minuteLength
    }

    private func runDueSchedules() async {
        // Schedules with nothing to run are never due, so they cost nothing here.
        let due = settings.value.automation.dueSchedules(at: Date()).map(\.id)
        for id in due {
            // Each one is looked up afresh: the run before it may have taken a
            // while, and the schedule may have been paused, edited or removed.
            settings.reloadIfChangedOnDisk()
            let automation = settings.value.automation
            guard let schedule = automation.schedules.first(where: { $0.id == id }),
                  automation.dueSchedules(at: Date()).contains(where: { $0.id == id })
            else { continue }
            // If the user is in the middle of something in one of the tools, wait.
            // The run stays owed and is tried again at the next tick.
            guard running == nil, !isToolBusy(), !isShuttingDown else { return }

            let tasks = automation.runnable(schedule)
            change(id) { $0.lastRun = Date() }
            await perform(tasks, trigger: schedule.name)
        }
    }

    // MARK: Runs

    /// Runs every file task that is switched on, now.
    func runNow() {
        let tasks = enabledFileTasks
        guard running == nil else { return }
        guard !tasks.isEmpty else {
            note = "No clean-up tasks are switched on, so there is nothing to run."
            return
        }
        begin("Run Now")
        Task { [weak self] in
            guard let self else { return }
            let entry = await self.perform(tasks, trigger: "Run Now")
            self.note = Self.summary(of: entry)
        }
    }

    /// Runs one schedule now, as if its time had come.
    func runNow(_ schedule: Schedule) {
        guard running == nil else { return }
        let tasks = runnable(schedule)
        guard !tasks.isEmpty else {
            note = "Every task in “\(schedule.name)” is switched off, so there is nothing to run."
            return
        }
        change(schedule.id) { $0.lastRun = Date() }
        begin(schedule.name)
        Task { [weak self] in
            guard let self else { return }
            let entry = await self.perform(tasks, trigger: schedule.name)
            self.note = Self.summary(of: entry)
        }
    }

    /// Stops the run that is under way. What it has already done stays done.
    func stop() {
        stopRequested = true
        cancelRun?()
    }

    /// Marks a run as under way from the moment it is asked for, so a second click
    /// can't start another before the first has got going.
    private func begin(_ trigger: String) {
        running = trigger
        stopRequested = false
    }

    @discardableResult
    private func perform(_ tasks: [AutomationTask], trigger: String) async -> ActivityEntry {
        if running != trigger { begin(trigger) }
        await enterRunner()
        defer { leaveRunner() }
        // Stop may have been pressed while this run was waiting its turn.
        guard !isShuttingDown, !stopRequested else {
            running = nil
            return ActivityEntry(date: Date(), trigger: trigger, outcomes: [])
        }

        // The switches as they are at this moment, including anything the
        // command-line tool has just changed. The runner leaves out any task that
        // is switched off, whoever asked for it.
        settings.reloadIfChangedOnDisk()
        let runner = environment.runner
        let snapshot = settings.value
        let context = WorkspaceAppSource.runContext()
        let job = Task.detached(priority: .utility) {
            runner.run(
                tasks, settings: snapshot, trigger: trigger, apply: true, context: context,
                isCancelled: { Task.isCancelled })
        }
        cancelRun = { job.cancel() }
        let entry = await job.value
        cancelRun = nil
        running = nil

        // Runs that found nothing to do aren't worth a line in the log.
        if entry.didSomething || entry.hasProblems { record(entry) }
        // What was found before the run is out of date now. The next background
        // look brings it up to date; looking again straight away would do all the
        // measuring twice.
        let done = entry.outcomes.map(\.task)
        fileFindings.removeAll { done.contains($0.task) }
        for task in done {
            previews[task] = nil
            measured[task] = nil
        }
        return entry
    }

    // MARK: Reviewed runs

    /// Looks at one area so a person can review it. Reads only. It waits its
    /// turn behind any run or background check, so two never measure at once.
    func review(_ task: AutomationTask) async -> ReviewSnapshot {
        await enterRunner()
        defer { leaveRunner() }
        settings.reloadIfChangedOnDisk()
        let runner = environment.runner
        let snapshot = settings.value
        let context = WorkspaceAppSource.runContext()
        return await Task.detached(priority: .userInitiated) {
            runner.look(at: task, settings: snapshot, context: context)
        }.value
    }

    /// Carries out what a person has just reviewed and ticked. The switches
    /// below are neither read nor changed: they are for runs nobody watches.
    func carryOut(_ picks: [AutomationTask: Set<String>]) async -> ActivityEntry {
        await enterRunner()
        defer { leaveRunner() }
        settings.reloadIfChangedOnDisk()
        let runner = environment.runner
        let snapshot = settings.value
        let context = WorkspaceAppSource.runContext()
        let entry = await Task.detached(priority: .userInitiated) {
            runner.carryOut(picks, settings: snapshot, context: context)
        }.value
        // What was found before the run is out of date now.
        let done = entry.outcomes.map(\.task)
        fileFindings.removeAll { done.contains($0.task) }
        for task in done {
            previews[task] = nil
            measured[task] = nil
        }
        return entry
    }

    /// Adds a reviewed run to the log, unless it did nothing worth a line.
    func log(_ entry: ActivityEntry) {
        if entry.didSomething || entry.hasProblems { record(entry) }
    }

    private func enterRunner() async {
        if !runnerBusy {
            runnerBusy = true
            return
        }
        await withCheckedContinuation { runnerQueue.append($0) }
    }

    private func leaveRunner() {
        if runnerQueue.isEmpty {
            runnerBusy = false
        } else {
            runnerQueue.removeFirst().resume()
        }
    }

    /// Otto is about to quit: stop what is under way and start nothing new.
    func shutDown() {
        isShuttingDown = true
        timer?.invalidate()
        cancelRun?()
        cancelLook?()
    }

    static func summary(of entry: ActivityEntry) -> String {
        guard entry.didSomething || entry.hasProblems else { return "\(entry.trigger): nothing to do." }
        var text = entry.outcomes.filter { $0.count > 0 }.map(\.summary).joined(separator: " ")
        let problems = entry.outcomes.reduce(0) { $0 + $1.problems.count }
        if problems > 0 {
            text += (text.isEmpty ? "" : " ") + "\(Format.count(problems, "thing")) didn't go to plan; see the log."
        }
        return text
    }

    // MARK: Unused apps

    private func quitUnusedIfDue() async {
        let automation = settings.value.automation
        guard automation.isEnabled(.unusedApps) else {
            lastUnusedCheck = Date()
            return
        }
        guard Date().timeIntervalSince(lastUnusedCheck) >= unusedCheckInterval(automation) else { return }
        lastUnusedCheck = Date()
        guard let outcome = await apps.quitUnusedAutomatically() else { return }
        record(ActivityEntry(date: Date(), trigger: "Unused apps check", outcomes: [outcome]))
    }

    // MARK: Looking for things to clean up

    /// Everything worth suggesting right now.
    ///
    /// A task that is switched on and has a schedule is taken care of without a
    /// suggestion, so only the things Otto is *not* going to do by itself show up.
    var findings: [Finding] {
        let automation = settings.value.automation
        guard automation.backgroundChecks else { return [] }
        let unscheduled = Set(automation.enabledButUnscheduled)
        func isHandled(_ task: AutomationTask) -> Bool {
            automation.isEnabled(task) && !unscheduled.contains(task)
        }

        var all = fileFindings.filter { automation.mayCheck($0.task) && !isHandled($0.task) }
        if unusedCount > 0, automation.mayCheck(.unusedApps), !isHandled(.unusedApps) {
            all.append(Finding(
                task: .unusedApps, count: unusedCount, bytes: 0,
                headline: "\(Format.count(unusedCount, "app")) not used for \(apps.unusedThresholdText)"))
        }
        return all
    }

    func finding(for task: AutomationTask) -> Finding? {
        findings.first { $0.task == task }
    }

    /// Changes whether the background checks look at one area.
    func setChecked(_ task: AutomationTask, _ checked: Bool) {
        settings.reloadIfChangedOnDisk()
        settings.value.automation.setChecked(task, checked)
        if checked, AutomationTask.schedulable.contains(task), settings.value.automation.backgroundChecks {
            Task { [weak self] in await self?.look(at: [task]) }
        }
    }

    /// Looks now, without waiting for the next background check.
    func checkNow() {
        Task { [weak self] in await self?.check() }
    }

    /// One of the tools in the window has just changed something, so what was
    /// found in its area before is out of date. The next background look
    /// refreshes it.
    func toolFinished(_ task: AutomationTask) {
        fileFindings.removeAll { $0.task == task }
        previews[task] = nil
        measured[task] = nil
    }

    private func checkIfDue() async {
        guard settings.value.automation.backgroundChecks, Date() >= nextCheck else { return }
        guard running == nil, !isToolBusy(), !isShuttingDown else { return }
        await check()
    }

    private func check() async {
        guard !isChecking else { return }
        isChecking = true
        let automation = settings.value.automation
        nextCheck = Date().addingTimeInterval(
            Double(max(1, automation.backgroundCheckHours)) * 60 * options.minuteLength)
        await look(at: AutomationTask.schedulable.filter(automation.mayCheck))
        lastChecked = Date()
        isChecking = false
    }

    /// Works out what the given tasks would do right now. Reads only: this is the
    /// same preview the tools in the window make, and nothing is changed.
    private func look(at tasks: [AutomationTask]) async {
        let tasks = tasks.filter(AutomationTask.schedulable.contains)
        guard !tasks.isEmpty, !isShuttingDown else { return }
        previewing.formUnion(tasks)
        await enterRunner()
        defer { leaveRunner() }
        guard !isShuttingDown else {
            previewing.subtract(tasks)
            return
        }

        let runner = environment.runner
        let snapshot = settings.value
        let context = WorkspaceAppSource.runContext()
        let job = Task.detached(priority: .utility) {
            runner.run(
                tasks, settings: snapshot, trigger: "Check", apply: false, context: context,
                isCancelled: { Task.isCancelled })
        }
        cancelLook = { job.cancel() }
        let entry = await job.value
        cancelLook = nil
        previewing.subtract(tasks)
        guard !job.isCancelled else { return }

        for outcome in entry.outcomes {
            previews[outcome.task] = outcome.summary
            measured[outcome.task] = outcome
        }
        let found = Suggestions.findings(from: entry.outcomes, settings: settings.value.automation)
        let order = AutomationTask.allCases
        fileFindings = (fileFindings.filter { !tasks.contains($0.task) } + found).sorted {
            (order.firstIndex(of: $0.task) ?? 0) < (order.firstIndex(of: $1.task) ?? 0)
        }
    }

    // MARK: The log

    private func record(_ entry: ActivityEntry) {
        environment.activity.append(entry)
        reloadLog()
    }

    /// Reads the log again. It can also be added to by the command-line tool.
    func reloadLog() {
        entries = environment.activity.entries()
        logStamp = PathSafety.status(of: environment.activity.file)?.modified
        let wanted = Set(entries.flatMap(\.outcomes).compactMap(\.undoRecord))
        let records = wanted.isEmpty ? [] : environment.history.records().filter { wanted.contains($0.id) }
        undoable = Set(records.filter(\.canUndo).map(\.id))
        putBack = Set(records.filter { $0.undoneAt != nil }.map(\.id))
    }

    func canUndo(_ outcome: TaskOutcome) -> Bool {
        outcome.undoRecord.map(undoable.contains) ?? false
    }

    /// Whether the files this outcome sorted have been put back since. The log
    /// keeps saying what the run did; this is what lets a screen add that it
    /// no longer holds.
    func wasUndone(_ outcome: TaskOutcome) -> Bool {
        outcome.undoRecord.map(putBack.contains) ?? false
    }

    /// Puts back the files an automatic organize run moved.
    func undo(_ outcome: TaskOutcome) {
        guard let id = outcome.undoRecord, let record = environment.history.record(id), record.canUndo else {
            reloadLog()
            return
        }
        undoable.remove(id)
        let engine = environment.organizer
        let history = environment.history
        Task { [weak self] in
            let report = await Task.detached(priority: .userInitiated) {
                engine.undo(record, history: history)
            }.value
            guard let self else { return }
            var text = "Put back \(Format.count(report.restored.count, "file"))."
            if !report.skipped.isEmpty {
                text += " \(Format.count(report.skipped.count, "file")) couldn't be put back; "
                    + "they are no longer where \(Brand.name) left them."
            }
            self.note = text
            self.reloadLog()
            self.toolFinished(.organize)
        }
    }

    func clearNote() {
        note = nil
    }

    // MARK: Wording

    /// "2 tasks on · next run today at 18:00", for the menu bar panel.
    var statusLine: String {
        if let running { return "Running “\(running)”…" }
        let count = enabledCount
        guard count > 0 else { return "Automation is off" }
        var text = "\(Format.count(count, "task")) on"
        if let next = nextRun {
            text += " · next run \(Self.when(next.date, now: now))"
        } else if !enabledFileTasks.isEmpty {
            text += " · no schedule"
        }
        return text
    }

    /// "today at 18:00", "tomorrow at 07:30", "Thursday at 07:30", "12 Jan at 07:30".
    static func when(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if date <= now { return "any moment now" }
        let time = date.formatted(date: .omitted, time: .shortened)
        if date.timeIntervalSince(now) < 3_600, !calendar.isDate(date, equalTo: now, toGranularity: .minute) {
            let minutes = max(1, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
            if minutes < 60 { return "in \(minutes) min" }
        }
        if calendar.isDateInToday(date) { return "today at \(time)" }
        if calendar.isDateInTomorrow(date) { return "tomorrow at \(time)" }
        if let days = calendar.dateComponents([.day], from: now, to: date).day, days < 6 {
            return "\(date.formatted(.dateTime.weekday(.wide))) at \(time)"
        }
        return "\(date.formatted(.dateTime.day().month(.abbreviated))) at \(time)"
    }

    /// "Today at 18:00", for the log.
    /// - Parameter inSentence: for the middle of a sentence, "today at 9:52 AM".
    ///   Only the first word changes: lower-casing the whole of it would also
    ///   turn "AM" into "am" and "14 Dec" into "14 dec".
    static func stamp(_ date: Date, inSentence: Bool = false, calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(date) { return "\(inSentence ? "today" : "Today") at \(time)" }
        if calendar.isDateInYesterday(date) { return "\(inSentence ? "yesterday" : "Yesterday") at \(time)" }
        return "\(date.formatted(.dateTime.day().month(.abbreviated))) at \(time)"
    }
}
