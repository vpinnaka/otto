import SwiftUI
import SweepCore

/// What a surface can ask of whatever is showing it.
struct DemoHost {
    /// The panel's "open the window" button. `nil` in the window itself.
    var openWindow: (() -> Void)?
    /// In the live app's panel: the way back to Otto's own panel.
    var leave: (() -> Void)?
    /// In a popover: closes it.
    var close: (() -> Void)?

    /// Escape, on the first screen, where there is nothing to go back to.
    func escapeFromHome() {
        if let leave { leave() } else { close?() }
    }
}

/// One surface of the preview: the main window's working area, or the menu bar
/// panel. Both draw whatever screen is on top of the shared stack, so a review
/// opened in one is the same review in the other.
struct DemoSurface: View {
    @ObservedObject var store: DemoStore
    let compact: Bool
    var host = DemoHost()

    private var metrics: DemoMetrics { DemoMetrics(compact: compact) }

    var body: some View {
        let session = store.session
        VStack(spacing: 0) {
            header(session)
            screen(session.top)
            // The panel is only as tall as its screen, so a message floating
            // over it would cover a line of that screen. It gets a line of its
            // own under the buttons, which stay where they are.
            if compact { notice }
        }
        .overlay(alignment: .bottom) { if !compact { toast } }
        .background { shortcuts(session) }
        .background(compact ? Color.clear : DemoTheme.canvas)
    }

    // MARK: Header

    @ViewBuilder
    private func header(_ session: DemoSession) -> some View {
        let isHome = session.top == .home
        HStack(spacing: compact ? 6 : 10) {
            if session.canGoBack {
                iconButton("chevron.left", "Back") { store.act { $0.back() } }
            } else if let leave = host.leave {
                iconButton("chevron.left", "Back to \(Brand.name)", action: leave)
            }
            if compact, isHome {
                GhostView(size: 26)
            }
            Text(compact && isHome ? Brand.name : session.title(for: session.top))
                .font(.system(size: compact ? 15 : 24, weight: .bold))
                .foregroundStyle(DemoTheme.ink)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)

            Button {
                store.act { $0.openTab(.clock) }
            } label: {
                DemoTag(text: compact ? "Demo" : "Demo · sample data")
            }
            .buttonStyle(.plain)
            .help("Everything here is sample data. Open the demo clock.")
            .accessibilityLabel("Demo mode, sample data only. Open the demo clock.")

            if compact {
                if isHome {
                    iconButton("calendar", "Schedules") { store.act { $0.openTab(.schedules) } }
                    iconButton("clock.arrow.circlepath", "History") { store.act { $0.openTab(.history) } }
                } else {
                    iconButton("house", "Overview") { store.act { $0.goHome() } }
                }
                if let openWindow = host.openWindow {
                    iconButton("macwindow", "Open \(Brand.name) window", action: openWindow)
                }
            }
        }
        .padding(.horizontal, compact ? 12 : metrics.gutter)
        .padding(.top, compact ? 10 : 14)
        .padding(.bottom, compact ? 8 : 10)
        .frame(minHeight: compact ? 40 : 54)
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: compact ? 13 : 15, weight: .medium))
                .frame(width: compact ? 24 : 28, height: compact ? 24 : 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(DemoTheme.sub)
        .help(label)
        .accessibilityLabel(label)
    }

    // MARK: Screens

    @ViewBuilder
    private func screen(_ top: DemoScreen) -> some View {
        switch top {
        case .home:
            if compact {
                DemoDashboard(store: store, metrics: metrics, host: host)
            } else {
                DemoOverview(store: store, metrics: metrics)
            }
        case .chat: DemoChat(store: store, metrics: metrics)
        case .review(let review): DemoReviewScreen(store: store, metrics: metrics, review: review)
        case .result(let id): DemoResultScreen(store: store, metrics: metrics, receiptID: id)
        case .detail(let id, let task): DemoDetailScreen(store: store, metrics: metrics, receiptID: id, task: task)
        case .history: DemoHistoryScreen(store: store, metrics: metrics)
        case .schedules: DemoSchedulesScreen(store: store, metrics: metrics)
        case .edit: DemoEditorScreen(store: store, metrics: metrics)
        case .chooseApps: DemoChooseAppsScreen(store: store, metrics: metrics)
        case .remove: DemoRemoveScreen(store: store, metrics: metrics)
        case .clock: DemoClockScreen(store: store, metrics: metrics)
        case .activity: DemoActivityScreen(store: store, metrics: metrics)
        case .restore(let id, let ids): DemoRestoreScreen(store: store, metrics: metrics, receiptID: id, ids: ids)
        case .reset: DemoResetScreen(store: store, metrics: metrics)
        }
    }

    // MARK: Feedback and keys

    /// The passing message, in the panel: one line under the buttons.
    @ViewBuilder
    private var notice: some View {
        if let text = store.toast {
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DemoTheme.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(DemoTheme.row)
                .overlay(alignment: .top) { Divider() }
                .accessibilityHidden(true)      // spoken once, when it appears
        }
    }

    /// The passing message, in the window, where there is room for it to float.
    @ViewBuilder
    private var toast: some View {
        if let text = store.toast {
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.black.opacity(0.78), in: Capsule())
                .padding(.bottom, 84)
                .allowsHitTesting(false)
                .accessibilityHidden(true)      // spoken once, when it appears
        }
    }

    /// Keys that work anywhere on the surface: Escape goes back a screen, and a
    /// slash (outside a text box) starts a request.
    @ViewBuilder
    private func shortcuts(_ session: DemoSession) -> some View {
        Group {
            // A screen with a Cancel button answers Escape itself, and is in the
            // middle of something: a stray slash must not throw that away.
            if !Self.hasCancelButton(session.top) {
                if session.canGoBack {
                    Button("Back") { store.act { $0.back() } }
                        .keyboardShortcut(.cancelAction)
                }
                Button("Ask \(Brand.name)") {
                    store.act { $0.openTab(.chat) }
                    store.focusQuestion()
                }
                .keyboardShortcut("/", modifiers: [])
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    private static func hasCancelButton(_ screen: DemoScreen) -> Bool {
        switch screen {
        case .review, .edit, .chooseApps, .remove, .restore, .reset: true
        case .home, .chat, .result, .detail, .history, .schedules, .clock, .activity: false
        }
    }
}

/// The box a request is typed into.
struct DemoComposer: View {
    @ObservedObject var store: DemoStore
    let metrics: DemoMetrics
    /// Take the keyboard as soon as the box appears.
    var focusOnAppear = false
    var host = DemoHost()
    @FocusState private var isFocused: Bool
    @Environment(\.controlActiveState) private var windowState
    /// Asked for the keyboard while its window did not have it.
    @ViewState private var isWaitingForKeyboard = false

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "bubble.left")
                .foregroundStyle(DemoTheme.sub)
                .accessibilityHidden(true)
            TextField("Ask \(Brand.name) anything…", text: $store.question)
                .textFieldStyle(.plain)
                .font(.system(size: metrics.compact ? 13 : 15))
                .foregroundStyle(DemoTheme.ink)
                .focused($isFocused)
                .onSubmit { store.send() }
                // A text box keeps Escape to itself, so the surface's own Escape
                // never sees it. First it clears what is typed; then it goes back.
                .onExitCommand {
                    if !store.question.isEmpty {
                        store.question = ""
                    } else if store.session.canGoBack {
                        store.act { $0.back() }
                    } else {
                        host.escapeFromHome()
                    }
                }
                .accessibilityLabel("Ask \(Brand.name)")
            Button {
                store.send()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: metrics.compact ? 12 : 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: metrics.compact ? 26 : 32, height: metrics.compact ? 26 : 32)
                    .background(DemoTheme.primary, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Send message")
            .accessibilityLabel("Send message")
        }
        .padding(.leading, 13)
        .padding(.trailing, 7)
        .frame(height: metrics.compact ? 40 : 48)
        .background(DemoTheme.field, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isFocused ? DemoTheme.primary : DemoTheme.line, lineWidth: isFocused ? 2 : 1)
        }
        .onAppear { if focusOnAppear { takeKeyboard() } }
        .onChange(of: store.focusRequests) { takeKeyboard() }
        .onChange(of: windowState) {
            if isWaitingForKeyboard, windowState == .key { takeKeyboard() }
        }
    }

    /// The panel and the window behind it can show the same screen, each with
    /// its own box, and only one box at a time can be typed in. So a box takes
    /// the keyboard only while its window has it. Asked at any other time, it
    /// waits for its window: that covers the window still on its way to the
    /// front. When both boxes took it at once, the one behind won and typing
    /// in the panel went nowhere.
    private func takeKeyboard() {
        isWaitingForKeyboard = windowState != .key
        if windowState == .key { isFocused = true }
    }
}
