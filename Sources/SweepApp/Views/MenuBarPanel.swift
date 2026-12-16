import SwiftUI
import SweepCore

/// The two halves of the panel's first screen.
enum PanelTab: String, CaseIterable {
    /// What is ready to review, area by area.
    case overview
    /// The running apps, each with its Quit button.
    case apps

    var title: String {
        switch self {
        case .overview: "Overview"
        case .apps: "Apps"
        }
    }
}

/// What opens from the menu bar icon: what is ready to review, the running apps,
/// the box to ask in, and what automation is up to.
///
/// A plain view, so it can sit in the popover or in an ordinary window.
struct MenuBarPanel: View {
    @ObservedObject var state: AppState
    @ObservedObject private var live: LiveStore
    @ObservedObject private var apps: RunningAppsModel
    @ObservedObject private var login: LoginItemModel
    @ObservedObject private var automation: AutomationModel
    /// Closes the popover the panel is in, if it is in one.
    var close: (() -> Void)?

    static let width: CGFloat = 348
    private let metrics = DemoMetrics(compact: true)

    init(state: AppState, close: (() -> Void)? = nil) {
        self.state = state
        self.live = state.live
        self.apps = state.apps
        self.login = state.loginItem
        self.automation = state.automation
        self.close = close
    }

    private var host: LiveHost {
        LiveHost(
            openWindow: { state.showFrontWindow() },
            close: close,
            tag: state.environment.isSandbox
                ? ("Sandbox", "Working on the pretend home folder \(state.environment.home.path)") : nil)
    }

    var body: some View {
        LiveSurface(store: live, compact: true, host: host) { home }
            .frame(width: Self.width)
    }

    // MARK: First screen

    private var home: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Show", selection: $state.panelTab) {
                ForEach(PanelTab.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch state.panelTab {
            case .overview:
                LiveAreaList(store: live, metrics: metrics)
                if live.areas.contains(where: \.isReady) {
                    ReviewPlanButton(store: live, metrics: metrics)
                        .controlSize(.large)
                }
            case .apps:
                runningApps
            }

            // The panel is for a quick request, so its box has the cursor
            // whenever this screen is showing: when the panel opens, and again
            // on every way back here. The window's first screen leaves the
            // cursor alone, or it would be pulled out of the sidebar.
            AskBox(store: live, metrics: metrics, focusOnAppear: true, host: host)
            Divider()
            footer
        }
        .padding(.horizontal, metrics.gutter)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    // MARK: Running apps

    private var runningApps: some View {
        let limit: CGFloat = 286
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(apps.isEmpty ? "Running apps" : "\(apps.appCount) running")
                    .font(metrics.section)
                Spacer()
                QuitAllControl(model: apps)
                    .controlSize(.small)
            }
            .frame(minHeight: 22)

            if apps.isEmpty {
                NoAppsNote(model: apps)
                    .font(metrics.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
            } else {
                let needed = AppListMetrics.height(for: apps.groups)
                ScrollView {
                    RunningAppsList(model: apps)
                        .padding(.trailing, needed > limit ? 10 : 0)
                }
                .frame(height: min(needed, limit))
            }

            if let message = apps.message {
                Text(message)
                    .font(metrics.note)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Footer

    /// One row: what automation is doing, the one thing to do about it, and a
    /// menu for the rest.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button {
                    state.open(.automation)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: Tool.automation.symbol)
                            .foregroundStyle(automation.enabledCount == 0
                                ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                            .accessibilityHidden(true)
                        Text(automation.statusLine)
                            .font(metrics.body)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(automation.statusLine). Open Automation to choose what \(Brand.name) does on its own, and when.")

                Spacer(minLength: 4)
                Group {
                    if automation.running != nil {
                        Button("Stop") { automation.stop() }
                    } else if automation.enabledFileTasks.isEmpty {
                        Button("Set Up") { state.open(.automation) }
                    } else {
                        Button("Run Now") { automation.runNow() }
                            .help("Run the clean-up tasks that are switched on, now")
                    }
                }
                .buttonStyle(.link)
                .font(metrics.body)
                .fixedSize()

                Menu {
                    Toggle("Launch at Login", isOn: Binding(
                        get: { login.isEnabled },
                        set: { login.setEnabled($0) }))
                        .disabled(!login.isAvailable)
                    Button("Open \(Brand.name) Window") { state.showFrontWindow() }
                    Divider()
                    Button("Quit \(Brand.name)") { NSApp.terminate(nil) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 14))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More: launch at login, open the window, quit")
                .accessibilityLabel("More")
            }
            .frame(minHeight: 24)

            ForEach([automation.note, login.note].compactMap { $0 }, id: \.self) { note in
                Text(note)
                    .font(metrics.note)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
