import SwiftUI
import SweepCore

// The preview's schedules live in memory and run only against the pretend clock.
// They have nothing to do with the real schedules under Automation: nothing here
// reads, saves or starts one of those.

/// The pretend schedules: pause, resume, edit, add, and jump to a run.
struct DemoSchedulesScreen: View {
    @ObservedObject var store: DemoStore
    let metrics: DemoMetrics

    var body: some View {
        let session = store.session
        let state = session.state
        DemoPage(metrics: metrics) {
            DemoAutoBar(store: store, metrics: metrics)
            if state.rules.isEmpty {
                DemoSummary(metrics: metrics, title: "No schedules yet", text: "Choose when \(Brand.name) should run.")
            }
            ForEach(state.rules) { rule in
                card(rule, session)
            }
            let removesDuplicates = session.activeRules.contains { $0.tasks.contains(.duplicates) }
            DemoNote(
                metrics: metrics,
                text: removesDuplicates
                    ? "Only exact extra copies will go to Trash."
                    : "Scheduled duplicate removal is off.",
                symbol: "square.on.square")
            SimulationNote(
                metrics: metrics,
                text: "These are sample schedules on a pretend clock. \(Brand.name)’s real schedules are under Automation.")
        } footer: {
            DemoActions(metrics: metrics) {
                Button {
                    store.act { $0.edit(rule: nil) }
                } label: {
                    DemoButtonLabel(metrics: metrics, text: "Add schedule", symbol: "plus")
                }
                .demoPrimary(metrics)
            }
        }
    }

    private func card(_ rule: DemoRule, _ session: DemoSession) -> some View {
        let state = session.state
        let isRunning = state.isAutomatic && rule.isActive
        let status: String = {
            guard rule.isActive else { return "Schedule paused" }
            guard state.isAutomatic else { return "Automation paused" }
            return state.nextRun(of: rule).map { "Next run · \(DemoText.stamp($0, now: state.now))" } ?? "No next run"
        }()
        return DemoGroup(metrics: metrics) {
            VStack(alignment: .leading, spacing: metrics.compact ? 6 : 8) {
                HStack(spacing: metrics.compact ? 10 : 12) {
                    DemoTile(
                        kind: rule.tasks.count == 1 ? .task(rule.tasks[0]) : .symbol("calendar.badge.clock"),
                        size: metrics.tile)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(rule.name)
                            .font(metrics.title)
                            .foregroundStyle(DemoTheme.ink)
                        // Plain text in the plain text color: blue would
                        // read as something to click.
                        Text(DemoText.describe(rule))
                            .font(metrics.detail)
                            .foregroundStyle(DemoTheme.sub)
                    }
                    Spacer(minLength: 6)
                    Toggle(rule.name, isOn: Binding(
                        get: { rule.isActive },
                        set: { isOn in store.act { $0.setRuleActive(rule.id, isOn) } }))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(metrics.compact ? .small : .regular)
                        .tint(.green)
                        .accessibilityLabel("\(rule.name), \(rule.isActive ? "on" : "paused")")
                }
                Text(DemoText.summary(of: rule))
                    .font(metrics.detail)
                    .foregroundStyle(DemoTheme.sub)
                    .fixedSize(horizontal: false, vertical: true)
                Text(status)
                    .font(metrics.detail)
                    .foregroundStyle(DemoTheme.sub)
                HStack(spacing: 16) {
                    Button {
                        store.act { $0.edit(rule: rule.id) }
                    } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                    .accessibilityLabel("Edit \(rule.name)")
                    Button {
                        store.act { $0.jump(toRule: rule.id) }
                    } label: {
                        Label("Jump to run", systemImage: "forward.end")
                    }
                    .disabled(!isRunning)
                    .accessibilityLabel("Jump to the next run of \(rule.name)")
                }
                .buttonStyle(.link)
                .font(metrics.detail)
            }
            .padding(metrics.compact ? 11 : 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 1)
        }
    }
}

/// The editor for one pretend schedule.
struct DemoEditorScreen: View {
    @ObservedObject var store: DemoStore
    let metrics: DemoMetrics

    /// Minutes after midnight as a time the system's picker can show, and back.
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }()

    var body: some View {
        let session = store.session
        if let draft = session.draft {
            DemoPage(metrics: metrics) {
                if metrics.compact {
                    timing(draft, session)
                    tasks(draft)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 24) {
                            timing(draft, session).frame(minWidth: 280)
                            tasks(draft).frame(minWidth: 280)
                        }
                        VStack(alignment: .leading, spacing: metrics.spacing) {
                            timing(draft, session)
                            tasks(draft)
                        }
                    }
                }
            } footer: {
                DemoActions(metrics: metrics) {
                    if !draft.id.isEmpty {
                        Button(role: .destructive) {
                            store.act { $0.go(.remove) }
                        } label: {
                            Text("Delete schedule")
                        }
                        .buttonStyle(.link)
                        .foregroundStyle(DemoTheme.danger)
                        // Its own width, on one line, beside Cancel and Save.
                        .fixedSize()
                        if !metrics.compact { Spacer(minLength: 12) }
                    }
                    Button {
                        store.act { $0.back() }
                    } label: {
                        DemoButtonLabel(metrics: metrics, text: "Cancel")
                    }
                    .demoSecondary(metrics)
                    .keyboardShortcut(.cancelAction)
                    Button {
                        store.act { $0.saveDraft() }
                    } label: {
                        DemoButtonLabel(metrics: metrics, text: "Save schedule")
                    }
                    .demoPrimary(metrics)
                }
            }
        } else {
            DemoPage(metrics: metrics) {
                DemoSummary(metrics: metrics, tile: .symbol("calendar"), title: "No schedule is open", text: "")
            } footer: {
                EmptyView()
            }
        }
    }

    // MARK: When

    private func timing(_ draft: DemoRule, _ session: DemoSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            DemoCaption(metrics: metrics, text: "Timing")
            DemoGroup(metrics: metrics) {
                field("Name") {
                    TextField("My cleanup", text: Binding(
                        get: { draft.name },
                        set: { name in store.act { $0.updateDraft { $0.name = name } } }))
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 200)
                        // Escape in the box does what Cancel does.
                        .onExitCommand { store.act { $0.back() } }
                        .accessibilityLabel("Schedule name")
                }
                field("Repeat") {
                    Picker("Repeat", selection: Binding(
                        get: { draft.every },
                        set: { every in store.act { $0.updateDraft { $0.every = every } } })
                    ) {
                        ForEach(DemoRule.intervals, id: \.self) { Text(DemoText.frequency($0)).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                if draft.every == 10080 {
                    field("Day") {
                        Picker("Day", selection: Binding(
                            get: { draft.day },
                            set: { day in store.act { $0.updateDraft { $0.day = day } } })
                        ) {
                            ForEach(0..<7, id: \.self) { Text(DemoText.weekdays[$0]).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                if draft.hasTimeOfDay {
                    field("Time") {
                        DatePicker("Time", selection: Binding(
                            get: { Self.date(for: draft.time ?? 0) },
                            set: { date in store.act { $0.updateDraft { $0.time = Self.minutes(of: date) } } }),
                            displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .environment(\.timeZone, Self.calendar.timeZone)
                            .environment(\.calendar, Self.calendar)
                            .fixedSize()
                    }
                }
                if draft.tasks.contains(.apps) {
                    field("Idle for at least") {
                        Picker("Idle for at least", selection: Binding(
                            get: { draft.idle },
                            set: { idle in store.act { $0.updateDraft { $0.idle = idle } } })
                        ) {
                            ForEach(DemoRule.idleLimits, id: \.self) { Text(DemoText.idleLimit($0)).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
            }
            if let problem = session.draftProblem {
                DemoNote(metrics: metrics, text: problem, symbol: "exclamationmark.circle", tint: DemoTheme.danger)
            } else {
                DemoNote(metrics: metrics, text: session.draftTiming, symbol: "clock")
            }
        }
    }

    private func field<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(metrics.title)
                .foregroundStyle(DemoTheme.ink)
            Spacer(minLength: 8)
            control()
        }
        .padding(.horizontal, metrics.compact ? 11 : 14)
        .frame(maxWidth: .infinity, minHeight: metrics.compact ? 42 : 50)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(DemoTheme.line)
                .frame(height: 1)
                .padding(.leading, metrics.compact ? 11 : 14)
        }
    }

    private static func date(for minutes: Int) -> Date {
        Date(timeIntervalSinceReferenceDate: TimeInterval(minutes * 60))
    }

    private static func minutes(of date: Date) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    // MARK: What

    private func tasks(_ draft: DemoRule) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            DemoCaption(metrics: metrics, text: "Cleanup tasks")
            DemoGroup(metrics: metrics) {
                ForEach(DemoTask.allCases, id: \.self) { task in
                    DemoSwitchRow(
                        metrics: metrics, tile: .task(task), title: DemoText.label(task),
                        isOn: draft.tasks.contains(task)
                    ) { _ in
                        store.act { $0.toggleDraftTask(task) }
                    }
                }
                if draft.tasks.contains(.apps) {
                    DemoLinkRow(
                        metrics: metrics, tile: .symbol("macwindow"), title: "Choose apps",
                        value: DemoText.count(draft.apps.count, "app")
                    ) {
                        store.act { $0.chooseApps() }
                    }
                }
            }
            DemoNote(
                metrics: metrics,
                text: draft.tasks.contains(.apps)
                    ? "Only selected apps can quit. Unsaved work and playing audio are protected."
                    : "Changes affect only simulated files.")
        }
    }
}

/// Which apps a schedule may quit. Anything not switched on here is never touched.
struct DemoChooseAppsScreen: View {
    @ObservedObject var store: DemoStore
    let metrics: DemoMetrics

    var body: some View {
        let session = store.session
        DemoPage(metrics: metrics) {
            DemoSummary(
                metrics: metrics, tile: .task(.apps), title: "Apps \(Brand.name) can quit",
                text: session.draft.map(DemoText.describe) ?? "")
            DemoGroup(metrics: metrics) {
                ForEach(DemoCatalog.items(of: .apps)) { item in
                    DemoSwitchRow(
                        metrics: metrics, tile: .item(item.id), title: item.name,
                        detail: item.hasUnsavedWork || item.isPlayingAudio ? "\(item.note) · Protected" : "",
                        isOn: session.appChoices.contains(item.id)
                    ) { _ in
                        store.act { $0.toggleChoice(item.id) }
                    }
                }
            }
            DemoNote(metrics: metrics, text: "I always skip apps with unsaved work or playing audio.")
        } footer: {
            DemoActions(metrics: metrics) {
                Button {
                    store.act { $0.back() }
                } label: {
                    DemoButtonLabel(metrics: metrics, text: "Cancel")
                }
                .demoSecondary(metrics)
                .keyboardShortcut(.cancelAction)
                Button {
                    store.act { $0.useChoices() }
                } label: {
                    DemoButtonLabel(metrics: metrics, text: "Done")
                }
                .demoPrimary(metrics)
                .disabled(session.appChoices.isEmpty)
            }
        }
    }
}

/// "Delete this schedule?"
struct DemoRemoveScreen: View {
    @ObservedObject var store: DemoStore
    let metrics: DemoMetrics

    var body: some View {
        let name = store.session.draft?.name ?? "This schedule"
        DemoPage(metrics: metrics) {
            DemoSummary(
                metrics: metrics, tile: .symbol("trash"), title: "Delete this schedule?",
                text: "\(name.isEmpty ? "This schedule" : name) will no longer run. Completed tasks stay in History.")
        } footer: {
            DemoActions(metrics: metrics) {
                Button {
                    store.act { $0.back() }
                } label: {
                    DemoButtonLabel(metrics: metrics, text: "Cancel")
                }
                .demoSecondary(metrics)
                .keyboardShortcut(.cancelAction)
                Button(role: .destructive) {
                    store.act { $0.removeDraft() }
                } label: {
                    DemoButtonLabel(metrics: metrics, text: "Delete schedule")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .frame(maxWidth: metrics.compact ? .infinity : nil)
            }
        }
    }
}

// MARK: The pretend clock

/// Moves the preview's clock, which is the only thing that makes a schedule run.
/// Time never passes by itself: every run is one somebody asked for here.
struct DemoClockScreen: View {
    @ObservedObject var store: DemoStore
    let metrics: DemoMetrics

    var body: some View {
        let session = store.session
        let now = session.state.now
        DemoPage(metrics: metrics) {
            DemoSummary(
                metrics: metrics, tile: .symbol("clock"),
                title: "\(DemoText.weekday(now)) · \(DemoText.clock(now))",
                text: "Jump ahead to see \(Brand.name) work. Only sample data changes.")
            DemoCaption(metrics: metrics, text: "Advance the demo clock")
            HStack(spacing: 8) {
                ForEach([(30, "+30 min"), (60, "+1 hour"), (1440, "+1 day")], id: \.0) { minutes, label in
                    Button(label) { store.act { $0.add(minutes: minutes) } }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .frame(maxWidth: metrics.compact ? .infinity : nil)
                }
            }
            if session.upcoming.isEmpty {
                DemoNote(metrics: metrics, text: "No active schedules.", symbol: "pause")
            } else {
                DemoCaption(metrics: metrics, text: "Jump to a scheduled run")
                DemoGroup(metrics: metrics) {
                    ForEach(session.upcoming, id: \.rule.id) { entry in
                        DemoLinkRow(
                            metrics: metrics, tile: .symbol("forward.end"), title: entry.rule.name,
                            value: DemoText.stamp(entry.at, now: now)
                        ) {
                            store.act { $0.jump(toRule: entry.rule.id) }
                        }
                    }
                }
            }
            DemoGroup(metrics: metrics) {
                DemoLinkRow(
                    metrics: metrics, tile: .task(.apps), title: "App activity",
                    detail: "Mark an app as recently used"
                ) {
                    store.act { $0.go(.activity) }
                }
                DemoLinkRow(metrics: metrics, tile: .symbol("calendar"), title: "Schedules") {
                    store.act { $0.openTab(.schedules) }
                }
            }
            DemoNote(
                metrics: metrics,
                text: "All scheduled tasks between now and the time you select will run.", symbol: "info.circle")
        } footer: {
            DemoActions(metrics: metrics) {
                Button {
                    store.act { $0.go(.reset) }
                } label: {
                    DemoButtonLabel(metrics: metrics, text: "Reset demo")
                }
                .demoSecondary(metrics)
                Button {
                    store.act { $0.goHome() }
                } label: {
                    DemoButtonLabel(metrics: metrics, text: "Done")
                }
                .demoPrimary(metrics)
            }
        }
    }
}

/// Pretend to use a sample app, which starts its idle time again.
struct DemoActivityScreen: View {
    @ObservedObject var store: DemoStore
    let metrics: DemoMetrics

    var body: some View {
        let session = store.session
        DemoPage(metrics: metrics) {
            DemoSummary(
                metrics: metrics, tile: .task(.apps), title: "Simulate using an app",
                text: "Using an app restarts its idle timer.")
            DemoGroup(metrics: metrics) {
                ForEach(DemoCatalog.items(of: .apps)) { item in
                    let isClosed = session.state.done[item.id] != nil
                    DemoRowLabel(
                        metrics: metrics, tile: .item(item.id), title: item.name, detail: session.note(for: item)
                    ) {
                        Button(isClosed ? "Reopen" : "Use now") {
                            store.act { $0.useApp(item.id) }
                        }
                        .buttonStyle(.link)
                        .accessibilityLabel("\(isClosed ? "Reopen" : "Use") \(item.name)")
                    }
                }
            }
            DemoNote(metrics: metrics, text: "The clock and apps are simulated. Nothing on your device changes.")
        } footer: {
            DemoActions(metrics: metrics) {
                Button {
                    store.act { $0.back() }
                } label: {
                    DemoButtonLabel(metrics: metrics, text: "Done")
                }
                .demoPrimary(metrics)
            }
        }
    }
}

/// "Reset this demo?"
struct DemoResetScreen: View {
    @ObservedObject var store: DemoStore
    let metrics: DemoMetrics

    var body: some View {
        DemoPage(metrics: metrics) {
            DemoSummary(
                metrics: metrics, tile: .symbol("arrow.counterclockwise"), title: "Reset this demo?",
                text: "Restore the sample files, apps and schedules. This clears demo history and chat.")
        } footer: {
            DemoActions(metrics: metrics) {
                Button {
                    store.act { $0.back() }
                } label: {
                    DemoButtonLabel(metrics: metrics, text: "Cancel")
                }
                .demoSecondary(metrics)
                .keyboardShortcut(.cancelAction)
                Button {
                    store.act { $0.reset() }
                } label: {
                    DemoButtonLabel(metrics: metrics, text: "Reset demo")
                }
                .demoPrimary(metrics)
            }
        }
    }
}
