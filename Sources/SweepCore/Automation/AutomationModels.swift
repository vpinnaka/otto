import Foundation

/// The jobs Otto can do on its own, once the user has switched them on.
public enum AutomationTask: String, Codable, CaseIterable, Hashable, Sendable {
    case caches, organize, duplicates, installers, unusedApps

    public var title: String {
        switch self {
        case .caches: "Clear caches and logs"
        case .organize: "Organize Downloads"
        case .duplicates: "Remove duplicate files"
        case .installers: "Remove used installers"
        case .unusedApps: "Quit unused apps"
        }
    }

    /// What the task does when nobody is watching.
    public var explanation: String {
        switch self {
        // Each is one line on the Automation page: about 95 characters at most.
        case .caches:
            "Deletes app caches, logs and Xcode build data for good. Files of open apps are left alone."
        case .organize:
            "Sorts loose files in Downloads into folders by type. Every run can be undone."
        case .duplicates:
            "Moves extra copies in the folders listed under Duplicates to the Trash, always keeping one."
        case .installers:
            "Moves disk images, zips and packages to the Trash once the app inside them is installed."
        case .unusedApps:
            "Asks apps you haven't used for a while to quit. Apps marked Keep Open stay, as do busy ones."
        }
    }

    /// Tasks a schedule can list. Unused apps are looked for on their own, shorter cycle.
    public static let schedulable: [AutomationTask] = [.caches, .organize, .duplicates, .installers]
}

/// Everything the user has chosen about unattended work. All of it starts switched off.
public struct AutomationSettings: Codable, Equatable, Sendable {

    /// Tasks allowed to run without being asked. Empty until the user switches one on.
    public var enabledTasks: [AutomationTask] = []
    public var schedules: [Schedule] = []

    /// Look for things worth cleaning up in the background. Reading only.
    public var backgroundChecks = true
    public var backgroundCheckHours = 6
    /// What the background checks look at. Caches and idle apps need no access to
    /// the user's own folders, so they are covered from the start. Downloads,
    /// Desktop and the duplicate folders join the first time the user runs that
    /// tool, so macOS never asks for access to a folder out of the blue.
    public var checkAreas: [AutomationTask] = [.caches, .unusedApps]
    /// Areas that have been added to `checkAreas` automatically once already, so
    /// one the user has since unticked stays unticked.
    public var areasOffered: [AutomationTask] = []

    /// Smaller finds than these aren't worth a suggestion.
    public var suggestCachesAbove: Int64 = 1_000_000_000
    public var suggestLooseFilesAbove = 10
    public var suggestDuplicatesAbove: Int64 = 100_000_000

    /// An unattended organize run leaves files that arrived or changed in the last
    /// few minutes for next time.
    public var organizeSettleMinutes = 5

    /// An app counts as unused once it has gone this long without coming to the front.
    public var unusedAfterMinutes = 120
    /// How often unused apps are looked for while the task is switched on.
    public var unusedCheckMinutes = 30

    public init() {}

    // Missing keys fall back to defaults so older settings files keep loading.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = AutomationSettings()
        enabledTasks = try values.decodeIfPresent([AutomationTask].self, forKey: .enabledTasks) ?? fallback.enabledTasks
        schedules = try values.decodeIfPresent([Schedule].self, forKey: .schedules) ?? fallback.schedules
        backgroundChecks = try values.decodeIfPresent(Bool.self, forKey: .backgroundChecks) ?? fallback.backgroundChecks
        backgroundCheckHours = try values.decodeIfPresent(Int.self, forKey: .backgroundCheckHours) ?? fallback.backgroundCheckHours
        checkAreas = try values.decodeIfPresent([AutomationTask].self, forKey: .checkAreas) ?? fallback.checkAreas
        areasOffered = try values.decodeIfPresent([AutomationTask].self, forKey: .areasOffered) ?? fallback.areasOffered
        suggestCachesAbove = try values.decodeIfPresent(Int64.self, forKey: .suggestCachesAbove) ?? fallback.suggestCachesAbove
        suggestLooseFilesAbove = try values.decodeIfPresent(Int.self, forKey: .suggestLooseFilesAbove) ?? fallback.suggestLooseFilesAbove
        suggestDuplicatesAbove = try values.decodeIfPresent(Int64.self, forKey: .suggestDuplicatesAbove) ?? fallback.suggestDuplicatesAbove
        organizeSettleMinutes = try values.decodeIfPresent(Int.self, forKey: .organizeSettleMinutes) ?? fallback.organizeSettleMinutes
        unusedAfterMinutes = try values.decodeIfPresent(Int.self, forKey: .unusedAfterMinutes) ?? fallback.unusedAfterMinutes
        unusedCheckMinutes = try values.decodeIfPresent(Int.self, forKey: .unusedCheckMinutes) ?? fallback.unusedCheckMinutes
    }

    public func isEnabled(_ task: AutomationTask) -> Bool {
        enabledTasks.contains(task)
    }

    /// Switches a task on or off.
    ///
    /// A schedule with nothing to run doesn't run, however long it has been owed
    /// (see ``dueSchedules(at:calendar:)``). When switching a task on gives such a
    /// schedule something to do, its time is counted from `now`: switching a task
    /// on never sets off a run there and then.
    public mutating func setEnabled(_ task: AutomationTask, _ enabled: Bool, now: Date = Date()) {
        let dormant = schedules.filter { runnable($0).isEmpty }.map(\.id)
        var chosen = Set(enabledTasks)
        if enabled { chosen.insert(task) } else { chosen.remove(task) }
        enabledTasks = AutomationTask.allCases.filter(chosen.contains)

        for index in schedules.indices
        where dormant.contains(schedules[index].id) && !runnable(schedules[index]).isEmpty {
            schedules[index].since = now
        }
    }

    /// Adds a schedule, or replaces the one with the same id. Either way its runs
    /// are counted from `now`, so saving a schedule never sets off a run that looks
    /// overdue. An edited schedule keeps the record of when it last ran.
    public mutating func put(_ schedule: Schedule, now: Date = Date()) {
        var saved = schedule
        saved.since = now
        if let index = schedules.firstIndex(where: { $0.id == schedule.id }) {
            saved.lastRun = schedules[index].lastRun
            schedules[index] = saved
        } else {
            schedules.append(saved)
        }
    }

    /// Pauses or resumes a schedule. A resumed schedule is counted from `now`: the
    /// runs it missed while it was paused aren't owed.
    public mutating func setPaused(_ id: Schedule.ID, _ paused: Bool, now: Date = Date()) {
        guard let index = schedules.firstIndex(where: { $0.id == id }) else { return }
        schedules[index].isPaused = paused
        if !paused { schedules[index].since = now }
    }

    /// The tasks a schedule would actually run: the ones it lists that are also switched on.
    public func runnable(_ schedule: Schedule) -> [AutomationTask] {
        AutomationTask.schedulable.filter { schedule.tasks.contains($0) && isEnabled($0) }
    }

    /// The schedules owed a run at `now`, longest overdue first. A schedule whose
    /// tasks are all switched off is never owed one.
    public func dueSchedules(at now: Date, calendar: Calendar = .current) -> [Schedule] {
        Schedules.due(schedules.filter { !runnable($0).isEmpty }, at: now, calendar: calendar)
    }

    /// The soonest run that would actually do something.
    public func nextRun(asOf now: Date, calendar: Calendar = .current) -> (schedule: Schedule, date: Date)? {
        Schedules.next(schedules.filter { !runnable($0).isEmpty }, asOf: now, calendar: calendar)
    }

    /// Whether background checks look at this task's area.
    public func mayCheck(_ task: AutomationTask) -> Bool {
        backgroundChecks && checkAreas.contains(task)
    }

    public mutating func setChecked(_ task: AutomationTask, _ checked: Bool) {
        var chosen = Set(checkAreas)
        if checked { chosen.insert(task) } else { chosen.remove(task) }
        checkAreas = AutomationTask.allCases.filter(chosen.contains)
        noteOffered(task)
    }

    /// Records that the user has run this tool themselves. The first time, its
    /// area joins the background checks.
    public mutating func noteUsed(_ task: AutomationTask) {
        guard !areasOffered.contains(task) else { return }
        noteOffered(task)
        let chosen = Set(checkAreas).union([task])
        checkAreas = AutomationTask.allCases.filter(chosen.contains)
    }

    private mutating func noteOffered(_ task: AutomationTask) {
        let offered = Set(areasOffered).union([task])
        areasOffered = AutomationTask.allCases.filter(offered.contains)
    }

    /// Tasks that are switched on but that no active schedule would ever run.
    public var enabledButUnscheduled: [AutomationTask] {
        let covered = Set(schedules.filter { !$0.isPaused }.flatMap(\.tasks))
        return AutomationTask.schedulable.filter { isEnabled($0) && !covered.contains($0) }
    }
}

/// Something a background check found that may be worth acting on.
public struct Finding: Identifiable, Hashable, Sendable {
    public var id: AutomationTask { task }
    public let task: AutomationTask
    public let count: Int
    public let bytes: Int64
    /// "1.4 GB of caches and logs can be cleared"
    public let headline: String

    public init(task: AutomationTask, count: Int, bytes: Int64, headline: String) {
        self.task = task
        self.count = count
        self.bytes = bytes
        self.headline = headline
    }
}

public enum Suggestions {

    /// Turns a preview run into the findings worth mentioning.
    ///
    /// A suggestion that is always there teaches people to ignore it, so small
    /// amounts are left out: every Mac has *some* caches.
    public static func findings(from outcomes: [TaskOutcome], settings: AutomationSettings) -> [Finding] {
        outcomes.compactMap { outcome in
            guard outcome.count > 0 else { return nil }
            let headline: String
            switch outcome.task {
            case .caches:
                guard outcome.bytes >= settings.suggestCachesAbove else { return nil }
                headline = "\(Format.bytes(outcome.bytes)) of caches and logs can be cleared"
            case .organize:
                guard outcome.count >= settings.suggestLooseFilesAbove else { return nil }
                headline = "\(Format.count(outcome.count, "loose file")) in Downloads can be sorted into folders"
            case .duplicates:
                guard outcome.bytes >= settings.suggestDuplicatesAbove else { return nil }
                headline = outcome.count == 1
                    ? "1 duplicate file takes up \(Format.bytes(outcome.bytes))"
                    : "\(outcome.count.formatted()) duplicate files take up \(Format.bytes(outcome.bytes))"
            case .installers:
                headline = "\(Format.count(outcome.count, "installer")) for apps you already have "
                    + "(\(Format.bytes(outcome.bytes)))"
            case .unusedApps:
                headline = "\(Format.count(outcome.count, "app")) not used for a while"
            }
            return Finding(task: outcome.task, count: outcome.count, bytes: outcome.bytes, headline: headline)
        }
    }
}
