import SwiftUI
import SweepCore

/// The window of a `--demo` launch: the preview and nothing else. A sidebar in
/// the system's own style on the left, the screen on top of the stack on the right.
struct DemoWindowView: View {
    @ObservedObject var store: DemoStore

    var body: some View {
        let session = store.session
        NavigationSplitView {
            // The row that is lit follows the screen on top, wherever it was opened
            // from: a review started in chat lights its own row.
            List(selection: Binding<DemoTab?>(
                get: { session.tab },
                set: { tab in if let tab { store.act { $0.select(tab) } } })
            ) {
                Section {
                    row(.overview, "Overview", "square.grid.2x2")
                    row(.chat, "Ask \(Brand.name)", "bubble.left")
                }
                Section("Cleanup") {
                    row(.cache, "Clear caches", "sparkles")
                    row(.downloads, "Sort Downloads", "folder")
                    row(.duplicates, "Duplicates", "square.on.square")
                    row(.apps, "Quit apps", "waveform.path.ecg")
                }
                Section("On Its Own") {
                    row(.schedules, "Schedules", "calendar")
                    row(.history, "History", "clock.arrow.circlepath")
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 218, max: 260)
            .safeAreaInset(edge: .top, spacing: 0) {
                SidebarIdentity()
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                clock(session)
            }
        } detail: {
            DemoSurface(store: store, compact: false)
                .frame(minWidth: 580, minHeight: 460)
        }
        .navigationTitle("\(Brand.name) Demo")
    }

    private func row(_ tab: DemoTab, _ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .tag(tab)
    }

    /// The pretend time, where it can always be seen, and the way to change it.
    private func clock(_ session: DemoSession) -> some View {
        Button {
            store.act { $0.openTab(.clock) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "clock")
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(DemoText.weekday(session.state.now)) · \(DemoText.clock(session.state.now))")
                        .font(.callout.weight(.medium))
                        .monospacedDigit()
                    Text("Demo clock · sample data")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Everything here is sample data on a pretend clock. Open the demo clock.")
        .accessibilityLabel(
            "Demo clock, \(DemoText.weekday(session.state.now)) \(DemoText.clock(session.state.now)). Sample data only.")
    }
}

/// The ghost and the name, at the top of the sidebar.
struct SidebarIdentity: View {
    var body: some View {
        HStack(spacing: 8) {
            GhostView(size: 46)
            Text(Brand.name)
                .font(.system(size: 20, weight: .bold))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.top, 2)
        .padding(.bottom, 6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The preview at the size of the menu bar panel.
struct DemoPanelView: View {
    @ObservedObject var store: DemoStore
    var host = DemoHost()

    /// As wide as Otto's own panel, and as tall as the screen on show needs:
    /// a fixed height left short screens with an empty band in the middle.
    static let width: CGFloat = 348

    var body: some View {
        DemoSurface(store: store, compact: true, host: host)
            .frame(width: Self.width)
    }
}
