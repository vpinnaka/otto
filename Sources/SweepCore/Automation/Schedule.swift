import Foundation

/// How often a schedule repeats.
public enum Recurrence: Codable, Hashable, Sendable {
    /// Every so many seconds, counted from the previous run. The app offers minutes
    /// and hours; seconds exist so the scheduler can be tried out without waiting.
    case every(seconds: Int)
    /// Once a day at a time on the clock.
    case daily(hour: Int, minute: Int)
    /// On chosen days of the week at a time on the clock. Days are numbered the way
    /// `Calendar` numbers them: 1 is Sunday, 7 is Saturday.
    case weekly(weekdays: [Int], hour: Int, minute: Int)

    /// The shortest gap the scheduler honours, so a mistyped interval can't spin.
    public static let minimumSeconds = 5

    /// The first moment after `date` at which a run is due, or `nil` if there is none.
    public func next(after date: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .every(let seconds):
            return date.addingTimeInterval(TimeInterval(max(seconds, Self.minimumSeconds)))
        case .daily(let hour, let minute):
            return calendar.nextDate(
                after: date,
                matching: DateComponents(hour: hour, minute: minute, second: 0),
                matchingPolicy: .nextTime)
        case .weekly(let weekdays, let hour, let minute):
            return Self.valid(weekdays).compactMap { weekday in
                calendar.nextDate(
                    after: date,
                    matching: DateComponents(hour: hour, minute: minute, second: 0, weekday: weekday),
                    matchingPolicy: .nextTime)
            }.min()
        }
    }

    private static func valid(_ weekdays: [Int]) -> Set<Int> {
        Set(weekdays.filter { (1...7).contains($0) })
    }

    // MARK: Wording

    /// "Every 30 minutes", "Every day at 18:00", "Mondays and Thursdays at 07:30".
    public func summary(calendar: Calendar = .current, locale: Locale = .current) -> String {
        switch self {
        case .every(let seconds):
            return "Every \(Self.span(seconds))"
        case .daily(let hour, let minute):
            return "Every day at \(Self.clock(hour, minute, calendar: calendar, locale: locale))"
        case .weekly(let weekdays, let hour, let minute):
            let time = Self.clock(hour, minute, calendar: calendar, locale: locale)
            let days = Self.valid(weekdays)
            if days.isEmpty { return "Never (no days chosen)" }
            if days.count == 7 { return "Every day at \(time)" }
            if days == [2, 3, 4, 5, 6] { return "Weekdays at \(time)" }
            if days == [1, 7] { return "Weekends at \(time)" }

            var named = calendar
            named.locale = locale
            // Listed from the calendar's first day of the week.
            let ordered = days.sorted {
                ($0 - named.firstWeekday + 7) % 7 < ($1 - named.firstWeekday + 7) % 7
            }
            let names = ordered.map { named.weekdaySymbols[$0 - 1] + "s" }
            return "\(names.formatted(.list(type: .and).locale(locale))) at \(time)"
        }
    }

    /// "30 seconds", "minute", "45 minutes", "hour", "6 hours", "2 days".
    static func span(_ seconds: Int) -> String {
        let seconds = max(seconds, minimumSeconds)
        let (amount, unit): (Int, String)
        if seconds % 86_400 == 0 {
            (amount, unit) = (seconds / 86_400, "day")
        } else if seconds % 3_600 == 0 {
            (amount, unit) = (seconds / 3_600, "hour")
        } else if seconds % 60 == 0 {
            (amount, unit) = (seconds / 60, "minute")
        } else {
            (amount, unit) = (seconds, "second")
        }
        return amount == 1 ? unit : "\(amount) \(unit)s"
    }

    static func clock(_ hour: Int, _ minute: Int, calendar: Calendar, locale: Locale) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.locale = locale
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        let date = calendar.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: hour, minute: minute))
        return (date ?? Date(timeIntervalSinceReferenceDate: 0)).formatted(style)
    }
}

/// A repeating automatic run, made by the user.
///
/// A schedule only says *when* and *what*. Whether a task may run at all is decided
/// by the switches in ``AutomationSettings``: a task that is switched off there is
/// skipped even if a schedule lists it.
public struct Schedule: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var recurrence: Recurrence
    public var tasks: [AutomationTask]
    public var isPaused: Bool
    /// When the schedule was made, last edited or last resumed. Runs are counted
    /// from here, so a new "every day at 09:00" schedule made at 10:00 first runs
    /// tomorrow, and resuming a paused schedule doesn't fire off the runs it missed.
    public var since: Date
    public var lastRun: Date?

    public init(
        id: UUID = UUID(), name: String, recurrence: Recurrence, tasks: [AutomationTask],
        isPaused: Bool = false, since: Date = Date(), lastRun: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.recurrence = recurrence
        self.tasks = tasks
        self.isPaused = isPaused
        self.since = since
        self.lastRun = lastRun
    }

    /// When the next run is due, as of `now`. `nil` while paused, or when the
    /// schedule has no tasks or no days.
    ///
    /// A time in the past means a run was missed — the Mac was asleep, or Otto
    /// wasn't running — and is owed now. However many were missed, one run settles it.
    public func nextDue(asOf now: Date, calendar: Calendar = .current) -> Date? {
        guard !isPaused, !tasks.isEmpty else { return nil }
        let counted = max(lastRun ?? since, since)
        // A clock that has been set back must not push the next run far into the future.
        return recurrence.next(after: min(counted, now), calendar: calendar)
    }

    public func isDue(at now: Date, calendar: Calendar = .current) -> Bool {
        guard let due = nextDue(asOf: now, calendar: calendar) else { return false }
        return due <= now
    }
}

public enum Schedules {

    /// The schedules owed a run at `now`, longest overdue first.
    public static func due(_ schedules: [Schedule], at now: Date, calendar: Calendar = .current) -> [Schedule] {
        schedules
            .compactMap { schedule -> (Schedule, Date)? in
                guard let due = schedule.nextDue(asOf: now, calendar: calendar), due <= now else { return nil }
                return (schedule, due)
            }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
    }

    /// The soonest run among `schedules`, for "Next run: today at 18:00".
    public static func next(
        _ schedules: [Schedule], asOf now: Date, calendar: Calendar = .current
    ) -> (schedule: Schedule, date: Date)? {
        schedules
            .compactMap { schedule in
                schedule.nextDue(asOf: now, calendar: calendar).map { (schedule: schedule, date: $0) }
            }
            .min { $0.date < $1.date }
    }
}
