import SwiftUI
import SweepCore

/// Sizes shared by the list in the main window and the one in the menu bar panel,
/// so the panel can work out its height without measuring.
enum AppListMetrics {
    static let rowHeight: CGFloat = 30
    static let headerHeight: CGFloat = 26
    static let groupSpacing: CGFloat = 8

    static func height(for groups: [AppGroupListing]) -> CGFloat {
        let rows = groups.reduce(0) { $0 + $1.apps.count }
        return CGFloat(rows) * rowHeight
            + CGFloat(groups.count) * headerHeight
            + CGFloat(max(0, groups.count - 1)) * groupSpacing
    }
}

/// Running apps grouped by type. Each app has a Quit button; each type has one
/// that quits every app of that type. One click each.
struct RunningAppsList: View {
    @ObservedObject var model: RunningAppsModel

    var body: some View {
        VStack(alignment: .leading, spacing: AppListMetrics.groupSpacing) {
            ForEach(model.groups) { group in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Text(group.group.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("\(group.apps.count)")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button("Quit All") { model.quit(group) }
                            .buttonStyle(.link)
                            .font(.subheadline)
                            .disabled(group.quittable.allSatisfy { model.quitting.contains($0.pid) })
                            .help(group.quittable.isEmpty
                                ? "Every app here is marked Keep Open"
                                : "Quit \(Format.count(group.quittable.count, "app")) in \(group.group.title)")
                            .accessibilityLabel("Quit all \(group.group.title)")
                    }
                    .frame(height: AppListMetrics.headerHeight)

                    ForEach(group.apps) { listed in
                        AppRow(listed: listed, model: model)
                            .frame(height: AppListMetrics.rowHeight)
                    }
                }
            }
        }
    }
}

private struct AppRow: View {
    let listed: ListedApp
    @ObservedObject var model: RunningAppsModel

    private var isQuitting: Bool { model.quitting.contains(listed.app.pid) }
    private var isUnused: Bool { model.unused.contains { $0.pid == listed.app.pid } }
    private var isBusy: Bool { model.busy.contains(listed.app.pid) }

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: model.icon(for: listed.app))
                .resizable()
                .interpolation(.high)
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            // A long name gives way in the middle and keeps both ends. The
            // note after it is short and always shown whole.
            Text(listed.app.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(listed.app.name)
            if isBusy {
                Text("busy")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .layoutPriority(1)
                    .help("Playing, recording or keeping the Mac awake, so it never counts as unused")
            } else if let idle = model.idleText(for: listed.app) {
                Text(idle)
                    .font(.subheadline)
                    .foregroundStyle(isUnused ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .fixedSize()
                    .layoutPriority(1)
                    .help(isUnused
                        ? "Not in front for \(model.unusedThresholdText) or more of your time at the Mac"
                        : "Time at the Mac since this app was last in front")
            }
            // The gap takes what is left after the name has all it needs.
            Spacer(minLength: 8)
                .layoutPriority(-1)

            Button {
                model.setPinned(listed.app, !listed.isPinned)
            } label: {
                Image(systemName: listed.isPinned ? "pin.fill" : "pin")
                    .foregroundStyle(listed.isPinned ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            }
            .buttonStyle(.borderless)
            .help(listed.isPinned
                ? "Marked Keep Open: \(Brand.name) won't quit this app. Click to allow it again."
                : "Keep Open: leave this app running when quitting by type or all at once")
            .accessibilityLabel(listed.isPinned ? "Stop keeping \(listed.app.name) open" : "Keep \(listed.app.name) open")

            if isQuitting {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 52)
            } else {
                Button("Quit") { model.quit(listed.app) }
                    .controlSize(.small)
                    .frame(width: 52)
                    .disabled(listed.isPinned)
                    .accessibilityLabel("Quit \(listed.app.name)")
            }
        }
    }
}

/// The "Quit All Apps" control. The first click asks; the second does it.
struct QuitAllControl: View {
    @ObservedObject var model: RunningAppsModel
    @ViewState private var asking = false

    var body: some View {
        let count = model.quittableApps.count
        HStack(spacing: 8) {
            if asking {
                Text("Quit \(Format.count(count, "app"))?")
                    .foregroundStyle(.secondary)
                Button("Cancel") { asking = false }
                    .keyboardShortcut(.cancelAction)
                Button("Quit All", role: .destructive) {
                    asking = false
                    model.quitAll()
                }
            } else {
                Button("Quit All Apps…") { asking = true }
                    .disabled(count == 0)
                    .help(count == 0
                        ? "There is nothing to quit"
                        : "Quit every app listed here except the ones marked Keep Open")
            }
        }
        .onChange(of: count) { asking = false }
    }
}

/// "Quit 3 Unused": one click asks every app that hasn't been used for a while
/// to quit. Hidden when there are none.
struct QuitUnusedControl: View {
    @ObservedObject var model: RunningAppsModel

    var body: some View {
        if !model.unused.isEmpty {
            Button("Quit \(model.unused.count) Unused") { model.quitUnused() }
                .help("Quit \(model.unused.map(\.name).formatted(.list(type: .and))): not used for "
                    + "\(model.unusedThresholdText) or more. Each can still ask about unsaved work.")
        }
    }
}

/// What to show when the list has no apps in it.
struct NoAppsNote: View {
    @ObservedObject var model: RunningAppsModel

    var body: some View {
        if let prefix = model.restrictionPrefix {
            Text("No apps to show. \(Brand.name) is in sandbox mode, where only apps whose bundle ID starts with "
                + "“\(prefix)” are listed.")
        } else {
            Text("No apps are open.")
        }
    }
}

/// The Running Apps page in the main window.
struct RunningAppsView: View {
    let state: AppState
    @ObservedObject private var model: RunningAppsModel
    @ObservedObject private var settings: SettingsBox

    init(state: AppState) {
        self.state = state
        self.model = state.apps
        self.settings = state.settings
    }

    private var closesUnused: Bool { settings.value.automation.isEnabled(.unusedApps) }

    var body: some View {
        ToolPage(
            title: "Running Apps",
            subtitle: "Quit apps one at a time, a whole type at once, or all together. Each app is asked to quit "
                + "normally, so it can still offer to save your work. "
                + (closesUnused
                    ? "Apps not used for \(model.unusedThresholdText) are also asked to quit automatically; "
                        + "change that under Automation."
                    : "Nothing closes unless you click.")
        ) {
            if model.isEmpty {
                Hero(
                    symbol: "xmark.app", title: "No apps to quit",
                    message: model.restrictionPrefix.map {
                        "\(Brand.name) is in sandbox mode, where only apps whose bundle ID starts with “\($0)” are listed."
                    } ?? "No apps are open."
                ) {
                    EmptyView()
                }
            } else {
                ScrollView {
                    RunningAppsList(model: model)
                        .frame(maxWidth: DemoMetrics(compact: false).column)
                        .padding(.horizontal, DemoMetrics(compact: false).gutter)
                        .padding(.vertical, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } bar: {
            ActionBar {
                Text(model.message ?? "\(Format.count(model.appCount, "app")) open. "
                    + "Use the pin to mark an app Keep Open.")
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            } trailing: {
                QuitUnusedControl(model: model)
                QuitAllControl(model: model)
            }
        }
        .onAppear { model.refresh() }
    }
}
