import SwiftUI
import SweepCore

/// The main window: the tools down the side, the chosen one on the right.
struct RootView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var automation: AutomationModel
    @ObservedObject private var settings: SettingsBox
    /// Watched so the sidebar can follow the front pages from one to the other.
    @ObservedObject private var live: LiveStore

    init(state: AppState) {
        self.state = state
        self.automation = state.automation
        self.settings = state.settings
        self.live = state.live
    }

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<Tool?>(
                get: { state.sidebarTool },
                set: { if let tool = $0 { state.select(tool) } })
            ) {
                // What is ready across every tool, and the box to ask in. Reviews
                // and results open from inside these two.
                Section {
                    ForEach(Tool.frontPages) { tool in
                        Label(tool.title, systemImage: tool.sidebarSymbol)
                            .tag(tool)
                    }
                }
                Section("Tools") {
                    ForEach(Tool.liveTools.filter { $0 != .automation }) { tool in
                        Label(tool.title, systemImage: tool.sidebarSymbol)
                            .badge(badge(for: tool))
                            .tag(tool)
                    }
                }
                Section("On Its Own") {
                    Label(Tool.automation.title, systemImage: Tool.automation.sidebarSymbol)
                        .badge(automation.enabledCount == 0 ? nil : Text("\(automation.enabledCount) on"))
                        .tag(Tool.automation)
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 218, max: 260)
            .safeAreaInset(edge: .top, spacing: 0) {
                SidebarIdentity()
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                sidebarFooter
            }
        } detail: {
            VStack(spacing: 0) {
                if state.showsWelcome {
                    WelcomeBanner { state.showsWelcome = false }
                }
                switch state.tool {
                case .cleanup: CleanupView(state: state)
                case .organize: OrganizeView(state: state)
                case .duplicates: DuplicatesView(state: state)
                case .installers: InstallersView(state: state)
                case .apps: RunningAppsView(state: state)
                case .automation: AutomationView(state: state)
                case .overview, .ask: LiveSurface(store: state.live)
                }
            }
            .frame(minWidth: 560, minHeight: 440)
        }
        .navigationTitle(Brand.name)
    }

    /// What a background check found for this tool, in a few characters.
    private func badge(for tool: Tool) -> Text? {
        guard let finding = automation.findings.first(where: { Tool(for: $0.task) == tool }) else { return nil }
        switch finding.task {
        case .caches, .duplicates, .installers: return Text(Format.bytes(finding.bytes))
        case .organize, .unusedApps: return Text("\(finding.count)")
        }
    }

    @ViewBuilder
    private var sidebarFooter: some View {
        if state.environment.isSandbox {
            VStack(alignment: .leading, spacing: 2) {
                Badge(text: "Sandbox", tint: .orange)
                Text(state.environment.home.path)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.head)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .help("\(Brand.name) is working on a pretend home folder. Your real files, Trash and apps are out of reach.")
        }
    }
}

/// Shown once, the first time Otto runs, to point out where it lives.
private struct WelcomeBanner: View {
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "menubar.arrow.up.rectangle")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Brand.name) lives in your menu bar")
                        .font(.headline)
                    Text("Click the \(Artwork.menuMark == nil ? "sparkles" : "little ghost") icon at the top of the screen for shortcuts and to quit apps. "
                        + "You can close this window; \(Brand.name) keeps running up there. Nothing happens on its "
                        + "own unless you switch it on under Automation.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("Got It", action: dismiss)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .background(Color.accentColor.opacity(0.08))
            Divider()
        }
    }
}
