import SwiftUI
import SweepCore

/// Automation: which jobs Otto may do on its own, when, and what it has done.
struct AutomationView: View {
    let state: AppState
    @ObservedObject private var model: AutomationModel
    @ObservedObject private var settings: SettingsBox
    @ObservedObject private var apps: RunningAppsModel
    @ObservedObject private var login: LoginItemModel
    @ViewState private var draft: ScheduleDraft?
    @ViewState private var removing: Schedule?

    init(state: AppState) {
        self.state = state
        self.model = state.automation
        self.settings = state.settings
        self.apps = state.apps
        self.login = state.loginItem
    }

    private var automation: AutomationSettings { settings.value.automation }

    var body: some View {
        ToolPage(
            title: "Automation",
            subtitle: "Choose what \(Brand.name) may do without being asked, and when. Everything here is off until "
                + "you switch it on, and everything it does on its own is listed at the bottom of this page."
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let note = model.note {
                        Notice(kind: .info, text: note)
                    }
                    tasks
                    schedules
                    checks
                    log
                }
                .frame(maxWidth: DemoMetrics(compact: false).column, alignment: .leading)
                .padding(.horizontal, DemoMetrics(compact: false).gutter)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } bar: {
            ActionBar {
                if model.running != nil {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(model.statusLine)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } trailing: {
                if model.running != nil {
                    Button("Stop") { model.stop() }
                } else {
                    Button("Run Now") { model.runNow() }
                        .disabled(model.enabledFileTasks.isEmpty)
                        .help(model.enabledFileTasks.isEmpty
                            ? "Switch on a clean-up task first"
                            : "Run the clean-up tasks that are switched on, now")
                }
            }
        }
        .sheet(item: $draft) { editing in
            ScheduleEditor(
                draft: editing,
                isEnabled: model.isEnabled,
                cancel: { draft = nil },
                save: { schedule in
                    model.save(schedule)
                    draft = nil
                })
        }
        .confirmationDialog(
            "Remove the schedule “\(removing?.name ?? "")”?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })
        ) {
            Button("Remove", role: .destructive) {
                if let schedule = removing { model.remove(schedule) }
                removing = nil
            }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: {
            Text("Its tasks stay switched on, but this schedule will no longer run them.")
        }
        .onAppear { model.reloadLog() }
    }

    // MARK: Tasks

    private var tasks: some View {
        SectionBlock(
            title: "Tasks",
            caption: "A task that is switched off never runs by itself, whatever the schedules say."
        ) {
            Card {
                ForEach(Array(AutomationTask.allCases.enumerated()), id: \.element) { index, task in
                    if index > 0 { Divider() }
                    taskRow(task)
                }
            }
        }
    }

    private func taskRow(_ task: AutomationTask) -> some View {
        let metrics = DemoMetrics(compact: false)
        return HStack(alignment: .top, spacing: 12) {
            // The same picture the task has on the overview.
            DemoTile(kind: LiveTiles.area(task), size: metrics.tile)

            VStack(alignment: .leading, spacing: 3) {
                Text(task.title)
                    .font(metrics.title)
                    .foregroundStyle(DemoTheme.ink)
                Text(task.explanation)
                    .font(metrics.detail)
                    .foregroundStyle(DemoTheme.sub)
                    .fixedSize(horizontal: false, vertical: true)
                // The small print and the options belong to a task that is on.
                // A task that is off shows only what it would do right now.
                if model.isEnabled(task) {
                    details(for: task)
                } else if task != .unusedApps {
                    previewLine(for: task)
                }
            }

            Spacer(minLength: 8)
            Toggle(task.title, isOn: Binding(
                get: { model.isEnabled(task) },
                set: { model.setEnabled(task, $0) }))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .help(model.isEnabled(task) ? "Switched on" : "Switched off")
        }
        .padding(12)
    }

    @ViewBuilder
    private func details(for task: AutomationTask) -> some View {
        switch task {
        case .caches:
            previewLine(for: task)
        case .organize:
            Text(automation.organizeSettleMinutes > 0
                ? "Uses the layout chosen under Organize. Files that arrived in the last "
                    + "\(Format.count(automation.organizeSettleMinutes, "minute")) wait for the next run."
                : "Uses the layout chosen under Organize.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            previewLine(for: task)
        case .duplicates:
            if settings.value.duplicateFolders.isEmpty {
                HStack(spacing: 6) {
                    Label("No folders are listed under Duplicates, so there is nothing to check.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                    Button("Choose Folders") { state.open(.duplicates) }
                        .buttonStyle(.link)
                        .font(.subheadline)
                }
            } else {
                Text("Checks \(folderList). Keeps \(keepRuleText). Change either under Duplicates.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                previewLine(for: task)
            }
        case .installers:
            previewLine(for: task)
        case .unusedApps:
            unusedOptions
        }
    }

    private var folderList: String {
        settings.value.duplicateFolders
            .map { state.displayPath(URL(fileURLWithPath: $0, isDirectory: true)) }
            .formatted(.list(type: .and))
    }

    private var keepRuleText: String {
        switch settings.value.keepRule {
        case .oldest: "the oldest copy"
        case .newest: "the newest copy"
        case .shortestPath: "the copy with the shortest path"
        }
    }

    /// What the task would do if it ran this minute, from the latest look.
    @ViewBuilder
    private func previewLine(for task: AutomationTask) -> some View {
        if model.previewing.contains(task) {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text("Checking what it would do…")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        } else if let summary = model.previews[task] {
            Label(Self.rightNow(summary), systemImage: "eye")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// "Would clear 2 GB…" → "Right now it would clear 2 GB…".
    static func rightNow(_ summary: String) -> String {
        if summary.hasPrefix("Would ") {
            return "Right now it would " + summary.dropFirst("Would ".count)
        }
        return "Right now: " + summary
    }

    private static let unusedAfterChoices = [30, 60, 120, 240, 480]
    private static let unusedCheckChoices = [5, 10, 15, 30, 60]

    private var unusedOptions: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 16) {
                Picker("Quit apps not used for", selection: $settings.value.automation.unusedAfterMinutes) {
                    ForEach(Self.choices(Self.unusedAfterChoices, including: automation.unusedAfterMinutes),
                            id: \.self) { minutes in
                        Text(Self.span(minutes: minutes)).tag(minutes)
                    }
                }
                .fixedSize()
                Picker("Check every", selection: $settings.value.automation.unusedCheckMinutes) {
                    ForEach(Self.choices(Self.unusedCheckChoices, including: automation.unusedCheckMinutes),
                            id: \.self) { minutes in
                        Text(Self.span(minutes: minutes)).tag(minutes)
                    }
                }
                .fixedSize()
            }
            .font(.callout)
            .controlSize(.small)

            Text("Only your time at the Mac counts. An app that stays open isn't asked again until you use it.")
                .help("A night asleep doesn't make every app look unused. Each app is asked to quit normally "
                    + "and can still ask about unsaved work.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Label(unusedNow, systemImage: "eye")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2)
    }

    private var unusedNow: String {
        var text: String
        if apps.unused.isEmpty {
            text = "Right now: no app has gone unused that long."
        } else {
            let names = apps.unused.map(\.name).formatted(.list(type: .and))
            text = "Right now: \(names) \(apps.unused.count == 1 ? "has" : "have") gone unused that long."
        }
        if let next = model.nextUnusedCheck {
            text += " Next check \(AutomationModel.when(next, now: model.now))."
        }
        return text
    }

    static func choices(_ standard: [Int], including current: Int) -> [Int] {
        Array(Set(standard + [current])).sorted()
    }

    /// "30 minutes", "1 hour", "2 hours".
    static func span(minutes: Int) -> String {
        if minutes >= 60, minutes % 60 == 0 { return Format.count(minutes / 60, "hour") }
        return Format.count(minutes, "minute")
    }

    // MARK: Schedules

    private var schedules: some View {
        SectionBlock(
            title: "Schedules",
            caption: "A schedule runs the tasks it lists that are switched on above. Schedules run while \(Brand.name) "
                + "is open in the menu bar; a run that was missed happens when \(Brand.name) next gets the chance."
        ) {
            if model.schedules.isEmpty {
                Card {
                    Text("No schedules yet. Switching on a task adds a daily one for you, or make your own.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
            } else {
                Card {
                    ForEach(Array(model.schedules.enumerated()), id: \.element.id) { index, schedule in
                        if index > 0 { Divider() }
                        scheduleRow(schedule)
                    }
                }
            }

            ForEach(scheduleWarnings, id: \.self) { warning in
                Notice(kind: .warning, text: warning)
            }

            HStack(spacing: 12) {
                Button("Add Schedule…") { draft = ScheduleDraft() }
                Toggle("Open \(Brand.name) when I log in", isOn: Binding(
                    get: { login.isEnabled },
                    set: { login.setEnabled($0) }))
                    .toggleStyle(.checkbox)
                    .disabled(!login.isAvailable)
                    .help(login.isAvailable
                        ? "Start \(Brand.name) in the menu bar at login, so schedules can run"
                        : "Not available in sandbox mode or outside the app bundle")
            }
        }
    }

    private var scheduleWarnings: [String] {
        var warnings: [String] = []
        let unscheduled = automation.enabledButUnscheduled
        if !unscheduled.isEmpty {
            let names = unscheduled.map { "“\($0.title)”" }.formatted(.list(type: .and))
            warnings.append("\(names) \(unscheduled.count == 1 ? "is" : "are") switched on, but no active "
                + "schedule includes \(unscheduled.count == 1 ? "it" : "them"), so "
                + "\(unscheduled.count == 1 ? "it never runs" : "they never run").")
        }
        return warnings
    }

    private func scheduleRow(_ schedule: Schedule) -> some View {
        let runnable = model.runnable(schedule)
        let metrics = DemoMetrics(compact: false)
        let timing = timing(for: schedule, runnable: runnable)
        return HStack(alignment: .top, spacing: 12) {
            // The same size of picture as the task rows, so the two lists line up.
            DemoTile(
                kind: .tinted(
                    schedule.isPaused ? "pause.fill" : "clock.fill",
                    schedule.isPaused ? DemoTheme.sub : DemoTheme.primary),
                size: metrics.tile)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(schedule.name)
                        .font(metrics.title)
                        .foregroundStyle(DemoTheme.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(schedule.name)
                    if schedule.isPaused {
                        Badge(text: "Paused")
                    }
                }
                // When it runs and when it runs next, on one line.
                Text(timing.isEmpty ? schedule.recurrence.summary() : "\(schedule.recurrence.summary()) · \(timing)")
                    .font(metrics.detail)
                    .foregroundStyle(DemoTheme.sub)
                    .fixedSize(horizontal: false, vertical: true)
                Text(taskList(for: schedule))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)
            Button("Edit…") { draft = ScheduleDraft(schedule) }
                .controlSize(.small)
            Menu {
                Button("Run Now") { model.runNow(schedule) }
                    .disabled(runnable.isEmpty || model.running != nil)
                Button(schedule.isPaused ? "Resume" : "Pause") {
                    model.setPaused(schedule, !schedule.isPaused)
                }
                Divider()
                Button("Remove…") { removing = schedule }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More actions for \(schedule.name)")
        }
        .padding(12)
    }

    /// "Clear caches and logs, Organize Downloads (off)".
    private func taskList(for schedule: Schedule) -> String {
        let listed = AutomationTask.schedulable.filter(schedule.tasks.contains)
        if listed.isEmpty { return "No tasks chosen." }
        return listed
            .map { model.isEnabled($0) ? $0.title : "\($0.title) (switched off)" }
            .joined(separator: " · ")
    }

    private func timing(for schedule: Schedule, runnable: [AutomationTask]) -> String {
        var parts: [String] = []
        if schedule.isPaused {
            parts.append("won't run while paused")
        } else if runnable.isEmpty {
            parts.append("nothing to run, because every task it lists is switched off")
        } else if let due = schedule.nextDue(asOf: model.now) {
            parts.append("next run \(AutomationModel.when(due, now: model.now))")
        }
        if let last = schedule.lastRun {
            parts.append("last ran \(AutomationModel.stamp(last, inSentence: true))")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Background checks

    private static let checkHourChoices = [1, 3, 6, 12, 24]

    private var checks: some View {
        SectionBlock(
            title: "Suggestions",
            caption: "\(Brand.name) can look for things worth cleaning up and point them out in the menu bar panel, "
                + "with a dot on its icon. Looking only reads; nothing changes until you act on a suggestion."
        ) {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 16) {
                        Toggle("Look for things to clean up", isOn: $settings.value.automation.backgroundChecks)
                            .toggleStyle(.checkbox)
                        Picker("every", selection: $settings.value.automation.backgroundCheckHours) {
                            ForEach(Self.choices(Self.checkHourChoices, including: automation.backgroundCheckHours),
                                    id: \.self) { hours in
                                Text(Format.count(hours, "hour")).tag(hours)
                            }
                        }
                        .fixedSize()
                        .controlSize(.small)
                        .disabled(!automation.backgroundChecks)
                        Spacer(minLength: 0)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(AutomationTask.allCases, id: \.self) { task in
                            Toggle(Self.areaTitle(task), isOn: Binding(
                                get: { automation.checkAreas.contains(task) },
                                set: { model.setChecked(task, $0) }))
                                .toggleStyle(.checkbox)
                        }
                    }
                    .padding(.leading, 20)
                    .disabled(!automation.backgroundChecks)

                    Text("Areas in your own folders join this list the first time you use that tool, so macOS "
                        + "never asks you for access to a folder out of the blue.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        Button("Look Now") { model.checkNow() }
                            .controlSize(.small)
                            .disabled(!automation.backgroundChecks || model.isChecking)
                        if model.isChecking {
                            ProgressView()
                                .controlSize(.small)
                            Text("Looking…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else if let last = model.lastChecked {
                            Text("Last looked \(AutomationModel.stamp(last, inSentence: true))")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(12)
            }

            let findings = model.findings
            if !findings.isEmpty {
                Card {
                    ForEach(Array(findings.enumerated()), id: \.element.id) { index, finding in
                        if index > 0 { Divider() }
                        SuggestionRow(finding: finding, state: state)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                    }
                }
            }
        }
    }

    static func areaTitle(_ task: AutomationTask) -> String {
        switch task {
        case .caches: "Caches and logs"
        case .organize: "Loose files in Downloads"
        case .duplicates: "Duplicates in the folders listed under Duplicates"
        case .installers: "Used installers in Downloads and on the Desktop"
        case .unusedApps: "Apps that haven't been used for a while"
        }
    }

    // MARK: Log

    private static let logLimit = 30

    private var log: some View {
        SectionBlock(
            title: "Activity",
            caption: "What \(Brand.name) has done, on a schedule or after your review. Runs that found nothing to do aren't listed."
        ) {
            if model.entries.isEmpty {
                Card {
                    Text("Nothing yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
            } else {
                Card {
                    ForEach(Array(model.entries.prefix(Self.logLimit).enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { Divider() }
                        entryRow(entry)
                    }
                }
                if model.entries.count > Self.logLimit {
                    Text("Showing the latest \(Self.logLimit) of \(model.entries.count) runs. "
                        + "“\(Brand.command) log --all” in Terminal lists every one.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func entryRow(_ entry: ActivityEntry) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(AutomationModel.stamp(entry.date))
                    .font(.callout.weight(.medium))
                Text(entry.trigger)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            ForEach(Array(entry.outcomes.enumerated()), id: \.offset) { _, outcome in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: Tool(for: outcome.task).symbol)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                        .accessibilityHidden(true)
                    Text(outcome.summary)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if model.canUndo(outcome) {
                        Button("Undo") { model.undo(outcome) }
                            .controlSize(.small)
                            .help("Put the files this run moved back where they were")
                    } else if model.wasUndone(outcome) {
                        Text("Put back")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .help("The files this run moved have been put back since")
                    }
                }
                ForEach(Array(outcome.problems.prefix(4).enumerated()), id: \.offset) { _, problem in
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                        .padding(.leading, 24)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if outcome.problems.count > 4 {
                    Text("…and \(outcome.problems.count - 4) more")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 24)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }
}

// MARK: - Pieces

/// A titled part of the page.
private struct SectionBlock<Content: View>: View {
    let title: String
    let caption: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(DemoMetrics(compact: false).section)
                    .foregroundStyle(DemoTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(caption)
                    .font(DemoMetrics(compact: false).detail)
                    .foregroundStyle(DemoTheme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content()
        }
    }
}

/// A rounded box that holds rows.
private struct Card<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The same box the overview's lists sit in.
        .background(DemoTheme.row)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(DemoTheme.line, lineWidth: 1)
        }
    }
}

/// One thing Otto noticed, with the button that deals with it.
struct SuggestionRow: View {
    let finding: Finding
    let state: AppState
    var compact = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: Tool(for: finding.task).symbol)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(finding.headline)
                .font(compact ? .callout : .body)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if finding.task == .unusedApps {
                Button("Quit") { state.apps.quitUnused() }
                    .controlSize(.small)
                    .help("Ask these apps to quit. Each can still ask about unsaved work.")
            } else {
                Button("Review") { state.open(Tool(for: finding.task), start: true) }
                    .controlSize(.small)
                    .help("Open \(Tool(for: finding.task).title) and see the list. Nothing changes until you confirm.")
            }
        }
    }
}

// MARK: - Schedule editor

/// A schedule while it is being made or edited.
struct ScheduleDraft: Identifiable {
    enum Pattern: String, CaseIterable, Identifiable {
        case daily, weekly, interval

        var id: String { rawValue }
        var title: String {
            switch self {
            case .daily: "Every day"
            case .weekly: "On chosen days"
            case .interval: "Every so often"
            }
        }
    }

    let id: UUID
    let isNew: Bool
    var name: String
    var pattern: Pattern
    /// Only the hour and minute are used.
    var time: Date
    /// Numbered as `Calendar` numbers them: 1 is Sunday.
    var weekdays: Set<Int>
    var intervalSeconds: Int
    var tasks: Set<AutomationTask>
    private var isPaused: Bool
    private var lastRun: Date?

    static let intervalChoices = [900, 1_800, 3_600, 7_200, 14_400, 21_600, 43_200]

    /// A new schedule: every day at six in the evening, all four clean-up tasks.
    init(calendar: Calendar = .current) {
        id = UUID()
        isNew = true
        name = ""
        pattern = .daily
        time = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: Date()) ?? Date()
        weekdays = [2, 3, 4, 5, 6]
        intervalSeconds = 3_600
        tasks = Set(AutomationTask.schedulable)
        isPaused = false
        lastRun = nil
    }

    init(_ schedule: Schedule, calendar: Calendar = .current) {
        id = schedule.id
        isNew = false
        name = schedule.name
        tasks = Set(schedule.tasks)
        isPaused = schedule.isPaused
        lastRun = schedule.lastRun
        weekdays = [2, 3, 4, 5, 6]
        intervalSeconds = 3_600
        var hour = 18
        var minute = 0
        switch schedule.recurrence {
        case .every(let seconds):
            pattern = .interval
            intervalSeconds = seconds
        case .daily(let h, let m):
            pattern = .daily
            (hour, minute) = (h, m)
        case .weekly(let days, let h, let m):
            pattern = .weekly
            weekdays = Set(days)
            (hour, minute) = (h, m)
        }
        time = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
    }

    func recurrence(calendar: Calendar = .current) -> Recurrence {
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        let hour = parts.hour ?? 18
        let minute = parts.minute ?? 0
        switch pattern {
        case .daily: return .daily(hour: hour, minute: minute)
        case .weekly: return .weekly(weekdays: weekdays.sorted(), hour: hour, minute: minute)
        case .interval: return .every(seconds: intervalSeconds)
        }
    }

    /// Why it can't be saved yet, or `nil` when it can.
    var problem: String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Give the schedule a name." }
        if pattern == .weekly, weekdays.isEmpty { return "Choose at least one day." }
        if tasks.isEmpty { return "Choose at least one task." }
        return nil
    }

    var schedule: Schedule {
        Schedule(
            id: id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            recurrence: recurrence(),
            tasks: AutomationTask.schedulable.filter(tasks.contains),
            isPaused: isPaused,
            lastRun: lastRun)
    }
}

private struct ScheduleEditor: View {
    @ViewState private var draft: ScheduleDraft
    let isEnabled: (AutomationTask) -> Bool
    let cancel: () -> Void
    let save: (Schedule) -> Void

    init(
        draft: ScheduleDraft, isEnabled: @escaping (AutomationTask) -> Bool,
        cancel: @escaping () -> Void, save: @escaping (Schedule) -> Void
    ) {
        self._draft = ViewState(initialValue: draft)
        self.isEnabled = isEnabled
        self.cancel = cancel
        self.save = save
    }

    /// Days of the week starting from the calendar's first day.
    private var orderedWeekdays: [Int] {
        let first = Calendar.current.firstWeekday
        return (0..<7).map { (first - 1 + $0) % 7 + 1 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(draft.isNew ? "New Schedule" : "Edit Schedule")
                .font(.title3.weight(.semibold))

            VStack(alignment: .leading, spacing: 6) {
                Text("Name")
                    .font(.subheadline.weight(.semibold))
                TextField("Evening tidy", text: $draft.name)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("When")
                    .font(.subheadline.weight(.semibold))
                Picker("Repeat", selection: $draft.pattern) {
                    ForEach(ScheduleDraft.Pattern.allCases) { pattern in
                        Text(pattern.title).tag(pattern)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                switch draft.pattern {
                case .daily:
                    timePicker
                case .weekly:
                    HStack(spacing: 6) {
                        ForEach(orderedWeekdays, id: \.self) { day in
                            Toggle(Calendar.current.shortWeekdaySymbols[day - 1], isOn: Binding(
                                get: { draft.weekdays.contains(day) },
                                set: { isOn in
                                    if isOn { draft.weekdays.insert(day) } else { draft.weekdays.remove(day) }
                                }))
                                .toggleStyle(.button)
                                .controlSize(.small)
                                .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
                        }
                    }
                    timePicker
                case .interval:
                    Picker("Every", selection: $draft.intervalSeconds) {
                        ForEach(AutomationView.choices(ScheduleDraft.intervalChoices, including: draft.intervalSeconds),
                                id: \.self) { seconds in
                            Text(Self.span(seconds)).tag(seconds)
                        }
                    }
                    .fixedSize()
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Tasks")
                    .font(.subheadline.weight(.semibold))
                ForEach(AutomationTask.schedulable, id: \.self) { task in
                    Toggle(isOn: Binding(
                        get: { draft.tasks.contains(task) },
                        set: { isOn in
                            if isOn { draft.tasks.insert(task) } else { draft.tasks.remove(task) }
                        })
                    ) {
                        HStack(spacing: 6) {
                            Text(task.title)
                            if !isEnabled(task) {
                                Text("switched off")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .toggleStyle(.checkbox)
                }
                Text("Only tasks that are switched on under Tasks actually run.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Divider()
            HStack(spacing: 10) {
                Text(draft.problem ?? draft.recurrence().summary())
                    .font(.callout)
                    .foregroundStyle(draft.problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                    .lineLimit(2)
                Spacer(minLength: 12)
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(draft.isNew ? "Add" : "Save") { save(draft.schedule) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.problem != nil)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private var timePicker: some View {
        DatePicker("At", selection: $draft.time, displayedComponents: .hourAndMinute)
            .fixedSize()
    }

    /// "30 minutes", "hour", "6 hours": the same words the schedule list uses.
    private static func span(_ seconds: Int) -> String {
        let summary = Recurrence.every(seconds: seconds).summary()
        return summary.hasPrefix("Every ") ? String(summary.dropFirst("Every ".count)) : summary
    }
}
