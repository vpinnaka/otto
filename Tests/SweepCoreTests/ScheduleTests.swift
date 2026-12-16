import Foundation
import Testing
@testable import SweepCore

/// 14 December 2026 is a Monday. `day(…)` is noon UTC.
@Suite("Schedules")
struct ScheduleTests {
    let calendar = utcCalendar
    let monday = day(2026, 12, 14)
    let british = Locale(identifier: "en_GB")

    private func at(_ dayOfMonth: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(
            year: 2026, month: 12, day: dayOfMonth, hour: hour, minute: minute, second: second))!
    }

    // MARK: Recurrence

    @Test func intervalsCountFromThePreviousRun() {
        #expect(Recurrence.every(seconds: 1_800).next(after: monday, calendar: calendar)
            == monday.addingTimeInterval(1_800))
    }

    @Test func aMistypedIntervalCannotSpin() {
        #expect(Recurrence.every(seconds: 0).next(after: monday, calendar: calendar)
            == monday.addingTimeInterval(5))
        #expect(Recurrence.every(seconds: -10).next(after: monday, calendar: calendar)
            == monday.addingTimeInterval(5))
    }

    @Test func dailyRunsAtTheNextTimeThatClockTimeComesRound() {
        let evening = Recurrence.daily(hour: 18, minute: 0)
        #expect(evening.next(after: monday, calendar: calendar) == at(14, 18))
        #expect(evening.next(after: at(14, 18), calendar: calendar) == at(15, 18))     // strictly after
        #expect(evening.next(after: at(14, 19), calendar: calendar) == at(15, 18))
    }

    @Test func weeklyPicksTheNearestChosenDay() {
        let mondaysAndThursdays = Recurrence.weekly(weekdays: [5, 2], hour: 7, minute: 30)
        #expect(mondaysAndThursdays.next(after: at(14, 6), calendar: calendar) == at(14, 7, 30))
        #expect(mondaysAndThursdays.next(after: monday, calendar: calendar) == at(17, 7, 30))
        #expect(mondaysAndThursdays.next(after: at(17, 8), calendar: calendar) == at(21, 7, 30))
    }

    @Test func weeklyWithNoUsableDaysNeverRuns() {
        #expect(Recurrence.weekly(weekdays: [], hour: 9, minute: 0).next(after: monday, calendar: calendar) == nil)
        #expect(Recurrence.weekly(weekdays: [0, 8, -1], hour: 9, minute: 0).next(after: monday, calendar: calendar) == nil)
    }

    // MARK: When a schedule is due

    @Test func aNewScheduleWaitsForItsFirstTime() {
        // Made at noon on Monday for 09:00: this morning's 09:00 has gone, so it first runs tomorrow.
        let schedule = Schedule(
            name: "Morning", recurrence: .daily(hour: 9, minute: 0), tasks: [.caches], since: monday)
        #expect(schedule.nextDue(asOf: monday, calendar: calendar) == at(15, 9))
        #expect(!schedule.isDue(at: at(14, 23), calendar: calendar))
        #expect(!schedule.isDue(at: at(15, 8, 59, 59), calendar: calendar))
        #expect(schedule.isDue(at: at(15, 9), calendar: calendar))
    }

    @Test func runsMissedWhileAsleepAreSettledByOneRun() {
        var schedule = Schedule(
            name: "Morning", recurrence: .daily(hour: 9, minute: 0), tasks: [.caches], since: monday)
        let friday = at(18, 12)

        // Tuesday to Friday were all missed. The schedule is simply due…
        #expect(schedule.isDue(at: friday, calendar: calendar))
        #expect(schedule.nextDue(asOf: friday, calendar: calendar) == at(15, 9))

        // …and once it has run it waits for Saturday; it doesn't run four times.
        schedule.lastRun = friday
        #expect(!schedule.isDue(at: friday.addingTimeInterval(60), calendar: calendar))
        #expect(schedule.nextDue(asOf: friday.addingTimeInterval(60), calendar: calendar) == at(19, 9))
    }

    @Test func aPausedOrEmptyScheduleIsNeverDue() {
        var schedule = Schedule(
            name: "Often", recurrence: .every(seconds: 60), tasks: [.caches], since: monday)
        let later = monday.addingTimeInterval(3_600)
        #expect(schedule.isDue(at: later, calendar: calendar))

        schedule.isPaused = true
        #expect(schedule.nextDue(asOf: later, calendar: calendar) == nil)
        #expect(!schedule.isDue(at: later, calendar: calendar))

        schedule.isPaused = false
        schedule.tasks = []
        #expect(schedule.nextDue(asOf: later, calendar: calendar) == nil)
    }

    @Test func resumingOrEditingCountsFromThatMoment() {
        // Last ran on Monday; edited on Thursday. The days in between aren't owed.
        let thursday = at(17, 12)
        let schedule = Schedule(
            name: "Morning", recurrence: .daily(hour: 9, minute: 0), tasks: [.caches],
            since: thursday, lastRun: monday)
        #expect(!schedule.isDue(at: thursday.addingTimeInterval(60), calendar: calendar))
        #expect(schedule.nextDue(asOf: thursday, calendar: calendar) == at(18, 9))
    }

    @Test func aClockSetBackDoesNotPostponeTheNextRun() {
        // The last run is "in the future" because the clock was changed.
        let schedule = Schedule(
            name: "Morning", recurrence: .daily(hour: 9, minute: 0), tasks: [.caches],
            since: at(10, 12), lastRun: at(18, 12))
        #expect(schedule.nextDue(asOf: at(16, 12), calendar: calendar) == at(17, 9))
    }

    @Test func dueSchedulesComeLongestOverdueFirst() {
        let hourly = Schedule(name: "Hourly", recurrence: .every(seconds: 3_600), tasks: [.caches], since: monday)
        let daily = Schedule(name: "Daily", recurrence: .daily(hour: 9, minute: 0), tasks: [.organize], since: monday)
        let paused = Schedule(
            name: "Paused", recurrence: .every(seconds: 60), tasks: [.caches], isPaused: true, since: monday)
        let all = [daily, paused, hourly]

        #expect(Schedules.due(all, at: monday.addingTimeInterval(1_800), calendar: calendar).isEmpty)
        #expect(Schedules.due(all, at: at(14, 14), calendar: calendar).map(\.name) == ["Hourly"])
        #expect(Schedules.due(all, at: at(15, 10), calendar: calendar).map(\.name) == ["Hourly", "Daily"])

        let next = Schedules.next(all, asOf: monday, calendar: calendar)
        #expect(next?.schedule.name == "Hourly")
        #expect(next?.date == monday.addingTimeInterval(3_600))
        #expect(Schedules.next([paused], asOf: monday, calendar: calendar) == nil)
    }

    // MARK: Wording

    @Test func summariesReadNaturally() {
        func text(_ recurrence: Recurrence) -> String { recurrence.summary(calendar: calendar, locale: british) }
        #expect(text(.every(seconds: 45)) == "Every 45 seconds")
        #expect(text(.every(seconds: 60)) == "Every minute")
        #expect(text(.every(seconds: 1_800)) == "Every 30 minutes")
        #expect(text(.every(seconds: 3_600)) == "Every hour")
        #expect(text(.every(seconds: 21_600)) == "Every 6 hours")
        #expect(text(.every(seconds: 172_800)) == "Every 2 days")
        #expect(text(.daily(hour: 18, minute: 0)) == "Every day at 18:00")
        #expect(text(.weekly(weekdays: [2, 3, 4, 5, 6], hour: 7, minute: 30)) == "Weekdays at 7:30")
        #expect(text(.weekly(weekdays: [7, 1], hour: 9, minute: 0)) == "Weekends at 9:00")
        #expect(text(.weekly(weekdays: [5, 2], hour: 7, minute: 30)) == "Mondays and Thursdays at 7:30")
        #expect(text(.weekly(weekdays: [1, 2, 3, 4, 5, 6, 7], hour: 6, minute: 5)) == "Every day at 6:05")
        #expect(text(.weekly(weekdays: [], hour: 6, minute: 5)) == "Never (no days chosen)")
    }

    // MARK: Storage

    @Test func schedulesSurviveBeingSaved() throws {
        let schedules = [
            Schedule(name: "A", recurrence: .every(seconds: 900), tasks: [.caches, .installers], since: monday),
            Schedule(
                name: "B", recurrence: .daily(hour: 18, minute: 30), tasks: [.organize], isPaused: true,
                since: monday, lastRun: monday.addingTimeInterval(0.123456)),
            Schedule(name: "C", recurrence: .weekly(weekdays: [2, 5], hour: 7, minute: 0), tasks: [.duplicates], since: monday),
        ]
        let data = try JSONEncoder().encode(schedules)
        #expect(try JSONDecoder().decode([Schedule].self, from: data) == schedules)
    }
}
