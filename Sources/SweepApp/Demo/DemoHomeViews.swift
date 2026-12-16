import SwiftUI
import SweepCore

/// The window's first screen: the plan Otto suggests without being asked, the
/// four kinds of work, and what the schedules will do next.
struct DemoOverview: View {
    @ObservedObject var store: DemoStore
    let metrics: DemoMetrics

    var body: some View {
        let session = store.session
        DemoPage(metrics: metrics) {
            banner(session)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 24) {
                    tasks(session).frame(minWidth: 300)
                    agenda(session).frame(minWidth: 260)
                }
                VStack(alignment: .leading, spacing: metrics.spacing) {
                    tasks(session)
                    agenda(session)
                }
            }
        } footer: {
            DemoComposer(store: store, metrics: metrics)
        }
    }

    // MARK: The plan

    private func banner(_ session: DemoSession) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                BandBackdrop()
                    .frame(width: width, height: proxy.size.height, alignment: .trailing)
                    .clipped()
                // The ghost stands about two thirds of the way across, on the scenery.
                GhostView(size: max(72, width * 0.18))
                    .position(x: width * 0.66, y: proxy.size.height * 0.54)
                VStack(alignment: .leading, spacing: 8) {
                    Text(session.planHeadline)
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(DemoTheme.bannerInk)
                        .accessibilityAddTraits(.isHeader)
                    Text(session.planLead)
                        .font(.system(size: 15))
                        .foregroundStyle(DemoTheme.bannerSub)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        store.act { session.planIsReady ? $0.review(.plan) : $0.openTab(.history) }
                    } label: {
                        HStack(spacing: 8) {
                            Text(session.planIsReady ? "Review cleanup" : "View history")
                            Image(systemName: "arrow.right")
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 4)
                    }
                    .buttonStyle(BannerButtonStyle())
                    .padding(.top, 6)
                }
                .padding(.leading, 30)
                .frame(width: max(220, width * 0.5), alignment: .leading)
            }
        }
        // The picture is pale in light and dark alike, so what sits on it keeps
        // its light colors.
        .environment(\.colorScheme, .light)
        .frame(height: 216)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(DemoTheme.line, lineWidth: 1)
        }
    }

    // MARK: Kinds of work

    private func tasks(_ session: DemoSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            DemoCaption(metrics: metrics, text: "Cleanup tasks")
                .frame(minHeight: 26)
            DemoGroup(metrics: metrics) {
                ForEach(DemoTask.allCases, id: \.self) { task in
                    DemoLinkRow(
                        metrics: metrics, tile: .task(task),
                        title: task == .duplicates ? "Review duplicates" : DemoText.label(task),
                        value: session.readyAmount(task) ?? (task == .apps ? "View apps" : "Done")
                    ) {
                        store.act { $0.review(.task(task)) }
                    }
                }
            }
        }
    }

    // MARK: What runs next

    private func agenda(_ session: DemoSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            DemoCaption(metrics: metrics, text: "Automatic cleanup") {
                Toggle("Automatic cleanup", isOn: Binding(
                    get: { session.state.isAutomatic },
                    set: { isOn in store.act { $0.setAutomatic(isOn) } }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .tint(.green)
            }
            .frame(minHeight: 26)
            DemoGroup(metrics: metrics) {
                let upcoming = Array(session.upcoming.prefix(2))
                if upcoming.isEmpty {
                    DemoRowLabel(
                        metrics: metrics,
                        tile: .symbol(session.state.isAutomatic ? "calendar" : "pause"),
                        title: session.state.isAutomatic ? "No active schedules" : "Schedules paused")
                }
                ForEach(upcoming, id: \.rule.id) { entry in
                    Button {
                        store.act { $0.edit(rule: entry.rule.id) }
                    } label: {
                        DemoRowLabel(
                            metrics: metrics, title: entry.rule.name,
                            detail: entry.rule.every == 1440
                                ? entry.rule.tasks.map(DemoText.area).joined(separator: " · ")
                                : DemoText.describe(entry.rule),
                            value: DemoText.stamp(entry.at, now: session.state.now))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Edit this schedule")
                }
                Button {
                    store.act { $0.openTab(.schedules) }
                } label: {
                    HStack {
                        Text("Manage schedules")
                            .font(metrics.title)
                        Spacer()
                        Image(systemName: "arrow.right")
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(DemoTheme.accent)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// The menu bar panel's first screen: the same plan and tasks, one under the other.
struct DemoDashboard: View {
    @ObservedObject var store: DemoStore
    let metrics: DemoMetrics
    var host = DemoHost()

    var body: some View {
        let session = store.session
        let ready = session.readyTaskCount
        let hasDuplicates = !session.available(.duplicates).isEmpty
        DemoPage(metrics: metrics) {
            DemoSummary(
                metrics: metrics,
                title: ready > 0 ? "Your cleanup plan" : "You’re up to date.",
                text: ready > 0
                    ? DemoText.count(ready, "task") + " ready" + (hasDuplicates ? ", plus duplicates to review" : "")
                    : (hasDuplicates ? "Only duplicate review remains." : "I’ll keep an eye on your Mac."))
            DemoGroup(metrics: metrics) {
                ForEach(DemoTask.allCases, id: \.self) { task in
                    DemoLinkRow(
                        metrics: metrics, tile: .task(task), title: DemoText.label(task),
                        value: session.readyAmount(task) ?? (task == .apps ? "View apps" : "Done")
                    ) {
                        store.act { $0.review(.task(task)) }
                    }
                }
            }
            DemoAutoBar(store: store, metrics: metrics, opensSchedules: true)
        } footer: {
            DemoActions(metrics: metrics) {
                Button {
                    store.act { ready > 0 ? $0.review(.plan) : $0.openTab(.history) }
                } label: {
                    DemoButtonLabel(metrics: metrics, text: ready > 0 ? "Review cleanup" : "View history")
                }
                .demoPrimary(metrics)
            }
            DemoComposer(store: store, metrics: metrics, focusOnAppear: true, host: host)
        }
    }
}

/// The master switch for the schedules, with when the next check is.
struct DemoAutoBar: View {
    @ObservedObject var store: DemoStore
    let metrics: DemoMetrics
    /// Clicking the words opens the schedules (everywhere but on that screen).
    var opensSchedules = false

    var body: some View {
        let session = store.session
        let isOn = session.state.isAutomatic
        let detail: String = {
            guard isOn else { return "Paused" }
            guard let next = session.nextCheck else { return "Set up a schedule" }
            return "Next check at \(DemoText.stamp(next, now: session.state.now))"
        }()
        DemoGroup(metrics: metrics) {
            HStack(spacing: 0) {
                let label = DemoRowLabel(
                    metrics: metrics, tile: .symbol(isOn ? "bolt.fill" : "pause.fill"),
                    title: "Automatic cleanup", detail: detail)
                if opensSchedules {
                    Button {
                        store.act { $0.openTab(.schedules) }
                    } label: {
                        label.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Open schedules")
                } else {
                    label
                }
                Toggle("Automatic cleanup", isOn: Binding(
                    get: { isOn }, set: { value in store.act { $0.setAutomatic(value) } }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(metrics.compact ? .small : .regular)
                    .tint(.green)
                    .padding(.trailing, metrics.compact ? 11 : 14)
            }
        }
    }
}
