import SwiftUI
import SweepCore

/// What a surface can ask of whatever is showing it.
struct LiveHost {
    /// The panel's "open the window" button. `nil` in the window itself.
    var openWindow: (() -> Void)?
    /// In a popover: closes it.
    var close: (() -> Void)?
    /// A word to show beside the name on the first screen, and what it means.
    var tag: (text: String, help: String)?
}

/// One surface of the app's front page: the main window's working area, or the
/// menu bar panel. Both draw whatever screen is on top of the shared stack, so
/// a review opened in one is the same review in the other.
struct LiveSurface<Home: View>: View {
    @ObservedObject var store: LiveStore
    let compact: Bool
    var host = LiveHost()
    /// The first screen. The window and the panel each have their own; every
    /// screen after it is the same in both.
    @ViewBuilder var home: () -> Home

    private var metrics: DemoMetrics { DemoMetrics(compact: compact) }

    var body: some View {
        VStack(spacing: 0) {
            header
            screen
        }
        // In the window everything keeps to one column that starts on the same
        // left line as the tool pages, so the heading, the lists and the
        // buttons share their edges from page to page.
        .frame(maxWidth: compact ? .infinity : metrics.column + metrics.gutter * 2)
        .frame(maxWidth: .infinity, maxHeight: compact ? nil : .infinity, alignment: .topLeading)
        .overlay(alignment: .bottom) { toast }
        .background { shortcuts }
        .background(compact ? Color.clear : DemoTheme.canvas)
    }

    // MARK: Header

    private var title: String {
        switch store.top {
        case .home: compact ? Brand.name : "Overview"
        case .chat: "Ask \(Brand.name)"
        case .review(.plan): "Plan"
        case .review(.task(let task)): LiveStore.reviewTitle(task)
        case .result: "Result"
        case .history: "History"
        }
    }

    private var header: some View {
        HStack(spacing: compact ? 6 : 10) {
            // In the window the sidebar already leads from the conversation to
            // the overview, so the conversation needs no arrow of its own there.
            if store.canGoBack, compact || store.top != .chat {
                iconButton("chevron.left", "Back") { store.back() }
            }
            if compact, store.top == .home {
                GhostView(size: 24)
            }
            Text(title)
                .font(metrics.heading)
                .foregroundStyle(DemoTheme.ink)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            if store.top == .home, let tag = host.tag {
                Badge(text: tag.text, tint: .orange)
                    .help(tag.help)
            }
            Spacer(minLength: 6)

            if store.top == .chat, !store.chat.messages.isEmpty {
                Button("Clear") { store.clearConversation() }
                    .buttonStyle(.link)
                    .font(metrics.body)
                    .help("Clear this conversation")
            }
            if store.top == .home {
                iconButton("clock.arrow.circlepath", "History") { store.show(.history) }
            }
            if let openWindow = host.openWindow {
                iconButton("macwindow", "Open \(Brand.name) window", action: openWindow)
            }
        }
        .padding(.horizontal, compact ? 12 : metrics.gutter)
        .padding(.top, compact ? 10 : 16)
        .padding(.bottom, compact ? 6 : 8)
        .frame(minHeight: compact ? 40 : 52)
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: compact ? 13 : 15, weight: .medium))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(HoverIconStyle())
        .help(label)
        .accessibilityLabel(label)
    }

    // MARK: Screens

    @ViewBuilder
    private var screen: some View {
        switch store.top {
        case .home: home()
        case .chat: LiveChat(store: store, metrics: metrics, host: host)
        case .review(let subject): LiveReview(store: store, metrics: metrics, subject: subject)
        case .result(let id): LiveResult(store: store, metrics: metrics, id: id)
        case .history: LiveHistory(store: store, metrics: metrics)
        }
    }

    // MARK: Feedback and keys

    @ViewBuilder
    private var toast: some View {
        if let text = store.toast {
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.black.opacity(0.78), in: Capsule())
                .padding(.bottom, compact ? 58 : 76)
                .allowsHitTesting(false)
                .accessibilityHidden(true)      // spoken once, when it appears
        }
    }

    /// Keys that work anywhere on the surface: Escape goes back a screen (and
    /// from the first one closes the panel), and a slash (outside a text box)
    /// starts a request.
    @ViewBuilder
    private var shortcuts: some View {
        Group {
            if case .review = store.top {
                // The review's own Cancel button answers Escape.
            } else {
                if store.canGoBack {
                    Button("Back") { store.back() }
                        .keyboardShortcut(.cancelAction)
                } else if let close = host.close {
                    // On the panel's first screen there is nothing to go back
                    // to, so Escape closes the panel.
                    Button("Close") { close() }
                        .keyboardShortcut(.cancelAction)
                }
                Button("Ask \(Brand.name)") {
                    store.show(.chat)
                    store.focusQuestion()
                }
                .keyboardShortcut("/", modifiers: [])
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

extension LiveSurface where Home == LiveHome {
    /// The window's surface, with the window's first screen.
    init(store: LiveStore) {
        self.init(store: store, compact: false) {
            LiveHome(store: store, metrics: DemoMetrics(compact: false))
        }
    }
}

/// An icon-only button that answers the pointer.
struct HoverIconStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Hovering(configuration: configuration)
    }

    private struct Hovering: View {
        let configuration: Configuration
        @ViewState private var hovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(hovering ? DemoTheme.ink : DemoTheme.sub)
                .background(
                    configuration.isPressed ? DemoTheme.line : (hovering ? DemoTheme.wash : Color.clear),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .onHover { hovering = $0 }
        }
    }
}

// MARK: - Page

/// A screen: what can scroll, and what stays put at the bottom.
///
/// In the panel the page is as tall as what is in it, up to a height that fits
/// a small screen; past that the list scrolls. In the window it fills the space
/// and keeps to one column.
struct LivePage<Content: View, Footer: View>: View {
    let metrics: DemoMetrics
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    static var panelLimit: CGFloat { 430 }

    var body: some View {
        VStack(spacing: 0) {
            if metrics.compact {
                ViewThatFits(in: .vertical) {
                    column
                    // A list too long for the panel scrolls, with a line where
                    // it passes under the buttons.
                    ScrollView { column }
                        .overlay(alignment: .bottom) { Divider() }
                }
                .frame(maxHeight: Self.panelLimit)
            } else {
                ViewThatFits(in: .vertical) {
                    column
                    ScrollView { column }
                        .overlay(alignment: .bottom) { Divider() }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
            VStack(alignment: .leading, spacing: 10) { footer() }
                .padding(.horizontal, metrics.gutter)
                .padding(.top, 8)
                .padding(.bottom, metrics.compact ? 14 : 20)
                .frame(maxWidth: metrics.compact ? .infinity : metrics.column + metrics.gutter * 2, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: metrics.spacing) { content() }
            .padding(.horizontal, metrics.gutter)
            .padding(.top, metrics.compact ? 6 : 8)
            .padding(.bottom, 8)
            .frame(maxWidth: metrics.compact ? .infinity : metrics.column + metrics.gutter * 2, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A heading and a sentence for a screen with nothing to list.
struct LiveEmpty: View {
    let metrics: DemoMetrics
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: metrics.compact ? 22 : 28))
                .foregroundStyle(DemoTheme.sub)
                .accessibilityHidden(true)
            Text(title)
                .font(metrics.section)
                .foregroundStyle(DemoTheme.ink)
            Text(text)
                .font(metrics.body)
                .foregroundStyle(DemoTheme.sub)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, metrics.compact ? 18 : 36)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Pictures

enum LiveTiles {
    static let blue = Color(red: 0.07, green: 0.45, blue: 0.97)
    static let orange = Color(red: 0.93, green: 0.6, blue: 0.05)
    static let pink = Color(red: 0.89, green: 0.25, blue: 0.4)
    static let teal = Color(red: 0.0, green: 0.55, blue: 0.62)
    static let green = Color(red: 0.1, green: 0.62, blue: 0.36)

    static func area(_ task: AutomationTask) -> DemoTile.Kind {
        switch task {
        case .caches: .tinted("sparkles", blue)
        case .organize: .tinted("folder.fill", orange)
        case .duplicates: .tinted("square.on.square", pink)
        case .installers: .tinted("shippingbox.fill", teal)
        case .unusedApps: .tinted("moon.zzz.fill", green)
        }
    }

    /// A row's own picture: the real icon of an app or a file where there is
    /// one, otherwise a symbol for the kind of thing it is.
    @MainActor
    static func row(_ row: ReviewRow, in task: AutomationTask, apps: RunningAppsModel) -> DemoTile.Kind {
        switch task {
        case .unusedApps:
            if let app = apps.groups.flatMap({ $0.apps.map(\.app) }).first(where: { String($0.pid) == row.id }) {
                return .picture(apps.icon(for: app))
            }
            return .tinted("app", green)
        case .duplicates, .installers:
            if let path = row.location?.path { return .picture(NSWorkspace.shared.icon(forFile: path)) }
            return area(task)
        case .caches:
            switch row.id {
            case "logs": return .tinted("doc.text", blue)
            case "xcode": return .tinted("hammer.fill", blue)
            default: return .tinted("internaldrive", blue)
            }
        case .organize:
            let name = row.title.lowercased()
            let symbol = [
                ("image", "photo"), ("picture", "photo"), ("document", "doc.text"), ("installer", "shippingbox"),
                ("music", "music.note"), ("audio", "music.note"), ("video", "film"), ("movie", "film"),
                ("archive", "archivebox"), ("code", "chevron.left.forwardslash.chevron.right"),
            ].first { name.contains($0.0) }?.1 ?? "folder"
            return .tinted(symbol, orange)
        }
    }
}

// MARK: - Overview

/// The five areas with what is known about each, and when that was measured.
/// Each row opens that area's review.
struct LiveAreaList: View {
    @ObservedObject var store: LiveStore
    let metrics: DemoMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DemoGroup(metrics: metrics) {
                ForEach(store.areas) { area in
                    DemoLinkRow(
                        metrics: metrics, tile: LiveTiles.area(area.task), title: LiveStore.title(area.task),
                        detail: Self.detail(area, apps: store.apps), value: Self.value(area)
                    ) {
                        store.review(.task(area.task))
                    }
                }
            }
            HStack(spacing: 6) {
                Text(store.checkedLine)
                    .font(metrics.note)
                    .foregroundStyle(DemoTheme.sub)
                Spacer(minLength: 6)
                Button("Check Now") { store.checkNow() }
                    .buttonStyle(.link)
                    .font(metrics.note)
                    .disabled(store.automation.isChecking)
                    .help("Measure the areas that have been looked at before. Nothing is changed.")
            }
        }
    }

    @MainActor
    static func detail(_ area: LiveStore.Area, apps: RunningAppsModel) -> String {
        // Each has to fit the panel beside the widest thing that can stand at
        // the end of its row ("Nothing to do"): 137 points at the panel's size.
        switch area.task {
        case .caches: return "Rebuilt when needed"
        case .organize: return "Sort loose files by kind"
        case .duplicates: return "Identical copies of files"
        case .installers: return "Installers already used"
        case .unusedApps: return "Open, unused for \(apps.unusedThresholdText)"
        }
    }

    static func value(_ area: LiveStore.Area) -> String {
        switch area.standing {
        case .unknown: return "Not checked"
        case .looking: return "Checking"
        case .clear: return area.task == .unusedApps ? "None" : "Nothing to do"
        case .blocked: return "Needs setup"
        case .ready(let count, let bytes):
            switch area.task {
            case .caches, .duplicates, .installers: return Format.bytes(bytes)
            case .organize: return Format.count(count, "file")
            case .unusedApps: return Format.count(count, "app")
            }
        }
    }
}

/// The button that opens the plan: everything that is ready, in one list.
struct ReviewPlanButton: View {
    @ObservedObject var store: LiveStore
    let metrics: DemoMetrics

    var body: some View {
        Button {
            store.review(.plan)
        } label: {
            DemoButtonLabel(metrics: metrics, text: "Review Plan")
        }
        .demoPrimary(metrics)
        .help("See everything that is ready in one list. Nothing runs until you confirm it there.")
    }
}

/// The window's first screen.
struct LiveHome: View {
    @ObservedObject var store: LiveStore
    let metrics: DemoMetrics

    var body: some View {
        let ready = store.areas.filter(\.isReady).count
        LivePage(metrics: metrics) {
            banner(ready: ready)
            LiveAreaList(store: store, metrics: metrics)
            recentRuns
        } footer: {
            AskBox(store: store, metrics: metrics)
        }
    }

    private func banner(ready: Int) -> some View {
        HStack(spacing: 16) {
            GhostView(size: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(headline(ready: ready))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(DemoTheme.bannerInk)
                    .accessibilityAddTraits(.isHeader)
                Text(bannerText(ready: ready))
                    .font(.system(size: 13))
                    .foregroundStyle(DemoTheme.bannerSub)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if ready > 0 {
                Button("Review Plan") { store.review(.plan) }
                    .buttonStyle(BannerButtonStyle(small: true))
                    .fixedSize()
                    .help("See everything that is ready in one list. Nothing runs until you confirm it there.")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { BandBackdrop() }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// Something is being measured right now.
    private var isChecking: Bool {
        store.areas.contains { $0.standing == .looking }
    }

    private func headline(ready: Int) -> String {
        if ready > 0 { return Format.count(ready, "area") + " ready to review" }
        // Not "Nothing waiting": that is only known once the check is done.
        if isChecking { return "Checking now" }
        return store.hasLooked ? "Nothing waiting" : "Nothing measured yet"
    }

    private func bannerText(ready: Int) -> String {
        if ready == 0, isChecking { return "Measuring what can be cleaned up. Looking changes nothing." }
        return store.hasLooked
            ? store.bannerLine
            : "Open an area to measure it. Nothing changes until you confirm a review."
    }

    @ViewBuilder
    private var recentRuns: some View {
        let entries = Array(store.entries.prefix(3))
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                DemoCaption(metrics: metrics, text: "Recent runs") {
                    Button("All History") { store.show(.history) }
                        .buttonStyle(.link)
                        .font(metrics.body)
                }
                DemoGroup(metrics: metrics) {
                    ForEach(entries) { entry in
                        RunRow(store: store, metrics: metrics, entry: entry)
                    }
                }
            }
        }
    }
}

/// One run, as a row that opens its result.
struct RunRow: View {
    @ObservedObject var store: LiveStore
    let metrics: DemoMetrics
    let entry: ActivityEntry

    var body: some View {
        DemoLinkRow(
            metrics: metrics,
            tile: .tinted(entry.hasProblems ? "exclamationmark.circle" : "checkmark.circle", entry.hasProblems ? LiveTiles.orange : LiveTiles.green),
            title: LiveStore.headline(for: entry), detail: store.line(for: entry, inRow: true)
        ) {
            store.show(.result(entry.id))
        }
    }
}

// MARK: - Review

struct LiveReview: View {
    @ObservedObject var store: LiveStore
    let metrics: DemoMetrics
    let subject: LiveSubject

    var body: some View {
        let isWorking = store.working == subject
        LivePage(metrics: metrics) {
            switch subject {
            case .plan: plan
            case .task(let task): area(task)
            }
        } footer: {
            DemoActions(metrics: metrics) {
                Button { store.cancelReview() } label: { DemoButtonLabel(metrics: metrics, text: "Cancel") }
                    .demoSecondary(metrics)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button { store.confirm() } label: {
                    HStack(spacing: 6) {
                        if isWorking { ProgressView().controlSize(.small) }
                        DemoButtonLabel(metrics: metrics, text: isWorking ? "Working" : confirmTitle)
                    }
                }
                .demoPrimary(metrics)
                .keyboardShortcut(.defaultAction)
                .disabled(!store.canConfirm(subject))
            }
        }
        .disabled(isWorking)
    }

    // MARK: One area

    @ViewBuilder
    private func area(_ task: AutomationTask) -> some View {
        let rows = store.rows(for: task)
        let snapshot = store.snapshots[task]
        if task != .unusedApps, store.looking.contains(task) || (snapshot == nil && rows.isEmpty) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(Self.lookingText(task))
                    .font(metrics.body)
                    .foregroundStyle(DemoTheme.sub)
            }
            .frame(maxWidth: .infinity, minHeight: 80)
        } else if let problem = snapshot?.problem {
            LiveEmpty(metrics: metrics, symbol: "questionmark.folder", title: "Not looked at", text: problem)
            toolLink(task)
        } else if rows.isEmpty {
            LiveEmpty(
                metrics: metrics, symbol: "checkmark.circle", title: "Nothing to do",
                text: Self.clearText(task))
            notes(snapshot)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(summary(task))
                    .font(metrics.body)
                    .foregroundStyle(DemoTheme.sub)
                    .fixedSize(horizontal: false, vertical: true)
                DemoGroup(metrics: metrics) {
                    ForEach(rows) { row in
                        DemoCheckRow(
                            metrics: metrics, tile: LiveTiles.row(row, in: task, apps: store.apps),
                            title: row.title, detail: row.detail,
                            value: row.bytes > 0 ? Format.bytes(row.bytes) : "", hint: row.hint,
                            isOn: store.isPicked(row.id, in: task), isLocked: row.lockedReason != nil
                        ) {
                            store.toggle(row.id, in: task)
                        }
                    }
                }
            }
            notes(snapshot)
            toolLink(task)
        }
    }

    @ViewBuilder
    private func notes(_ snapshot: ReviewSnapshot?) -> some View {
        if let notes = snapshot?.notes, !notes.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(notes, id: \.self) { DemoNote(metrics: metrics, text: $0, symbol: "info.circle") }
            }
        }
    }

    private func toolLink(_ task: AutomationTask) -> some View {
        let tool = LiveStore.tool(for: task)
        return Button("Open \(tool.title) for the full list") { store.openTool(tool) }
            .buttonStyle(.link)
            .font(metrics.note)
    }

    /// What confirming does, in a sentence. The figures are in the rows and on
    /// the button, so they aren't said a third time here.
    private func summary(_ task: AutomationTask) -> String {
        switch task {
        case .caches: "Ticked groups are deleted for good, not moved to the Trash. Apps rebuild what they need."
        case .organize: "Ticked files move into folders inside Downloads. You can put them back afterwards."
        case .duplicates: "One copy of each file stays where it is. The extra copies go to the Trash."
        case .installers: "The apps from these are installed, so the ticked files go to the Trash."
        case .unusedApps: "Ticked apps are asked to quit. One with unsaved changes stays open and asks you."
        }
    }

    // MARK: The plan

    @ViewBuilder
    private var plan: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ticked tasks run with their suggested choices. Open one from the overview to choose within it.")
                .font(metrics.body)
                .foregroundStyle(DemoTheme.sub)
                .fixedSize(horizontal: false, vertical: true)
            DemoGroup(metrics: metrics) {
                ForEach(LiveStore.areas, id: \.self) { task in
                    DemoCheckRow(
                        metrics: metrics, tile: LiveTiles.area(task), title: LiveStore.title(task),
                        detail: planDetail(task), value: planValue(task),
                        isOn: store.planPicks.contains(task), isLocked: !store.planRowIsUsable(task)
                    ) {
                        store.togglePlan(task)
                    }
                }
            }
        }
    }

    private func planDetail(_ task: AutomationTask) -> String {
        if task == .unusedApps {
            let names = store.apps.unused.map(\.name)
            return names.isEmpty ? "No app has been idle long enough" : "Quits \(names.formatted(.list(type: .and)))"
        }
        if store.looking.contains(task) { return "Measuring" }
        guard let snapshot = store.snapshots[task] else { return "Not looked at" }
        if let problem = snapshot.problem { return problem }
        let count = snapshot.count(in: snapshot.suggested)
        guard count > 0 else { return "Nothing to do" }
        switch task {
        case .caches: return "Clears \(Format.count(count, "item")) for good"
        case .organize: return "Sorts them into folders"
        case .duplicates: return "Trashes \(Format.count(count, "extra copy", "extra copies"))"
        case .installers: return "Trashes \(Format.count(count, "installer"))"
        case .unusedApps: return ""
        }
    }

    /// The same figure the overview shows for the area.
    private func planValue(_ task: AutomationTask) -> String {
        if task == .unusedApps {
            return store.apps.unused.isEmpty ? "" : Format.count(store.apps.unused.count, "app")
        }
        guard let snapshot = store.snapshots[task] else { return "" }
        let count = snapshot.count(in: snapshot.suggested)
        guard count > 0 else { return "" }
        return task == .organize ? Format.count(count, "file") : Format.bytes(snapshot.bytes(in: snapshot.suggested))
    }

    // MARK: Wording

    private var confirmTitle: String {
        switch subject {
        case .plan:
            return "Run \(Format.count(store.planPicks.filter(store.planRowIsUsable).count, "Task"))"
        case .task(let task):
            let chosen = store.live(task)
            let picked = store.rows(for: task).filter { chosen.contains($0.id) }
            let bytes = picked.reduce(Int64(0)) { $0 + $1.bytes }
            let count = picked.reduce(0) { $0 + $1.count }
            switch task {
            case .caches: return bytes > 0 ? "Clear \(Format.bytes(bytes))" : "Clear"
            case .organize: return "Sort \(Format.count(count, "File"))"
            case .duplicates: return "Trash \(Format.count(count, "Copy", "Copies"))"
            case .installers: return "Trash \(Format.count(picked.count, "Installer"))"
            case .unusedApps: return "Quit \(Format.count(picked.count, "App"))"
            }
        }
    }

    private static func lookingText(_ task: AutomationTask) -> String {
        switch task {
        case .caches: "Measuring caches and logs"
        case .organize: "Looking through Downloads"
        case .duplicates: "Comparing files"
        case .installers: "Looking for used installers"
        case .unusedApps: "Listing apps"
        }
    }

    private static func clearText(_ task: AutomationTask) -> String {
        switch task {
        case .caches: "No caches or logs to clear right now."
        case .organize: "No loose files in Downloads to sort."
        case .duplicates: "No identical files in the folders listed under Duplicates."
        case .installers: "No installers whose app is already installed."
        case .unusedApps: "No apps that can be quit are open."
        }
    }
}

// MARK: - Result

struct LiveResult: View {
    @ObservedObject var store: LiveStore
    let metrics: DemoMetrics
    let id: UUID

    var body: some View {
        if let entry = store.entry(id) {
            let problems = entry.outcomes.flatMap(\.problems)
            LivePage(metrics: metrics) {
                HStack(spacing: metrics.compact ? 10 : 14) {
                    DemoTile(
                        kind: .tinted(entry.didSomething ? "checkmark" : "minus", entry.didSomething ? LiveTiles.green : LiveTiles.blue),
                        size: metrics.compact ? 36 : 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LiveStore.headline(for: entry))
                            .font(metrics.section)
                            .foregroundStyle(DemoTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text(store.line(for: entry))
                            .font(metrics.note)
                            .foregroundStyle(DemoTheme.sub)
                    }
                    Spacer(minLength: 0)
                }
                if !entry.outcomes.isEmpty {
                    DemoGroup(metrics: metrics) {
                        ForEach(entry.outcomes, id: \.task) { outcome in
                            ReportLine(metrics: metrics, outcome: outcome, wasUndone: store.wasUndone(outcome))
                        }
                    }
                }
                if !problems.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        DemoCaption(metrics: metrics, text: "Left as it was")
                        ForEach(problems, id: \.self) {
                            DemoNote(metrics: metrics, text: $0, symbol: "exclamationmark.circle")
                        }
                    }
                }
            } footer: {
                DemoActions(metrics: metrics) {
                    if let sorted = entry.outcomes.first(where: store.canUndo) {
                        Button { store.undo(sorted) } label: { DemoButtonLabel(metrics: metrics, text: "Put Files Back") }
                            .demoSecondary(metrics)
                            .help("Move the sorted files back to where they were")
                    }
                    if store.reopenable[entry.id] != nil {
                        Button { store.reopen(entry.id) } label: { DemoButtonLabel(metrics: metrics, text: "Reopen Apps") }
                            .demoSecondary(metrics)
                    }
                    Button { store.goHome() } label: { DemoButtonLabel(metrics: metrics, text: "Done") }
                        .demoPrimary(metrics)
                        .keyboardShortcut(.defaultAction)
                }
            }
        } else {
            LivePage(metrics: metrics) {
                LiveEmpty(metrics: metrics, symbol: "clock", title: "Run not found", text: "It is no longer in the log.")
            } footer: {
                EmptyView()
            }
        }
    }
}

/// One task's part of a result. A report, not a list to scan: the sentence
/// wraps onto as many lines as it needs and is never cut short.
private struct ReportLine: View {
    let metrics: DemoMetrics
    let outcome: TaskOutcome
    /// The files this line is about have been put back since.
    var wasUndone = false

    var body: some View {
        HStack(alignment: .top, spacing: metrics.compact ? 10 : 12) {
            DemoTile(kind: LiveTiles.area(outcome.task), size: metrics.tile)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(LiveStore.resultTitle(outcome.task))
                        .font(metrics.title)
                        .foregroundStyle(DemoTheme.ink)
                    Spacer(minLength: 8)
                    if outcome.bytes > 0 {
                        Text(Format.bytes(outcome.bytes))
                            .font(metrics.value)
                            .monospacedDigit()
                            .foregroundStyle(DemoTheme.sub)
                    }
                }
                Text(outcome.summary)
                    .font(metrics.detail)
                    .foregroundStyle(DemoTheme.sub)
                    .fixedSize(horizontal: false, vertical: true)
                if wasUndone {
                    // The sentence above stays true of the run; this says it no
                    // longer describes the folder.
                    Label("The files have been put back since.", systemImage: "arrow.uturn.backward")
                        .font(metrics.detail)
                        .foregroundStyle(DemoTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
        }
        .padding(.horizontal, metrics.compact ? 12 : 14)
        .padding(.vertical, metrics.compact ? 9 : 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(DemoTheme.line)
                .frame(height: 1)
                .padding(.leading, metrics.compact ? 12 : 14)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - History

struct LiveHistory: View {
    @ObservedObject var store: LiveStore
    let metrics: DemoMetrics

    var body: some View {
        let entries = store.entries
        LivePage(metrics: metrics) {
            if entries.isEmpty {
                LiveEmpty(
                    metrics: metrics, symbol: "clock", title: "No runs yet",
                    text: "Each run you confirm, and each one a schedule starts, is listed here.")
            } else {
                DemoGroup(metrics: metrics) {
                    ForEach(entries.prefix(40)) { entry in
                        RunRow(store: store, metrics: metrics, entry: entry)
                    }
                }
            }
        } footer: {
            EmptyView()
        }
    }
}

// MARK: - Conversation

struct LiveChat: View {
    @ObservedObject var store: LiveStore
    let metrics: DemoMetrics
    var host = LiveHost()

    static let samples = ["Clear caches", "Sort Downloads", "Find duplicates", "Quit unused apps", "How much space can I free?"]
    private static let bottom = "bottom"

    var body: some View {
        let messages = store.chat.messages
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: metrics.spacing) {
                        if messages.isEmpty {
                            welcome
                        } else {
                            ForEach(messages) { exchange($0) }
                        }
                        Color.clear.frame(height: 1).id(Self.bottom)
                    }
                    .padding(.horizontal, metrics.gutter)
                    .padding(.top, metrics.compact ? 6 : 8)
                    .padding(.bottom, 8)
                    .frame(maxWidth: metrics.compact ? .infinity : metrics.column + metrics.gutter * 2, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onAppear { proxy.scrollTo(Self.bottom, anchor: .bottom) }
                .onChange(of: messages) { proxy.scrollTo(Self.bottom, anchor: .bottom) }
            }
            .frame(height: metrics.compact ? 320 : nil)

            VStack(alignment: .leading, spacing: 8) {
                AskBox(store: store, metrics: metrics, focusOnAppear: true, host: host)
                modelLine
            }
            .padding(.horizontal, metrics.gutter)
            .padding(.top, 8)
            .padding(.bottom, metrics.compact ? 14 : 20)
            .frame(maxWidth: metrics.compact ? .infinity : metrics.column + metrics.gutter * 2, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { store.refreshModelStatus() }
    }

    /// The empty conversation: what can be asked, as buttons.
    private var welcome: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                GhostView(size: metrics.compact ? 44 : 60)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Requests \(Brand.name) understands")
                        .font(metrics.section)
                        .foregroundStyle(DemoTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Each one opens a review. Nothing changes until you confirm it there.")
                        .font(metrics.body)
                        .foregroundStyle(DemoTheme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            DemoGroup(metrics: metrics) {
                ForEach(Self.samples, id: \.self) { sample in
                    DemoLinkRow(metrics: metrics, title: sample) { store.ask(sample) }
                }
            }
        }
    }

    @ViewBuilder
    private func exchange(_ message: AssistantMessage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message.question)
                .font(metrics.body)
                .foregroundStyle(DemoTheme.ink)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(DemoTheme.soft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel("You asked: \(message.question)")

            if message.status == .pending {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Asking the on-device model")
                        .font(metrics.body)
                        .foregroundStyle(DemoTheme.sub)
                    Button("Stop") { store.stopThinking() }
                        .buttonStyle(.link)
                        .font(metrics.body)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(message.answer)
                        .font(metrics.body)
                        .foregroundStyle(DemoTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if message.origin == .onDeviceModel {
                        Text("Suggested by Apple’s on-device model")
                            .font(metrics.note)
                            .foregroundStyle(DemoTheme.sub)
                    }
                    if !message.buttons.isEmpty || message.canRetry {
                        HStack(spacing: 8) {
                            ForEach(message.buttons, id: \.title) { button in
                                Button(button.title) { store.perform(button.action) }
                                    .buttonStyle(.bordered)
                            }
                            if message.canRetry {
                                Button("Ask Again") { store.retry(message) }
                                    .buttonStyle(.bordered)
                            }
                        }
                        .controlSize(metrics.compact ? .small : .regular)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// One line on the on-device model, and only when it needs saying.
    @ViewBuilder
    private var modelLine: some View {
        if case .unavailable(let reason) = store.model {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(reason) Typed commands still work.")
                    .font(metrics.note)
                    .foregroundStyle(DemoTheme.sub)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Button("Check Again") { store.refreshModelStatus() }
                    .buttonStyle(.link)
                    .font(metrics.note)
                    .fixedSize()
            }
        }
    }
}

/// The box a request is typed into.
struct AskBox: View {
    @ObservedObject var store: LiveStore
    let metrics: DemoMetrics
    /// Take the keyboard as soon as the box appears.
    var focusOnAppear = false
    var host = LiveHost()
    @FocusState private var isFocused: Bool
    @Environment(\.controlActiveState) private var windowState
    /// Asked for the keyboard while its window did not have it.
    @ViewState private var isWaitingForKeyboard = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "bubble.left")
                .foregroundStyle(DemoTheme.sub)
                .accessibilityHidden(true)
            TextField("Ask \(Brand.name)", text: $store.question)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(DemoTheme.ink)
                .focused($isFocused)
                .onSubmit { store.send() }
                // A text box keeps Escape to itself, so the surface's own Escape
                // never sees it. First it clears what is typed; then it goes back.
                .onExitCommand {
                    if !store.question.isEmpty {
                        store.question = ""
                    } else if store.canGoBack {
                        store.back()
                    } else {
                        host.close?()
                    }
                }
                .accessibilityLabel("Ask \(Brand.name)")
            Button {
                store.send()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(DemoTheme.primary, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Send")
            .accessibilityLabel("Send")
        }
        .padding(.leading, 12)
        .padding(.trailing, 7)
        .frame(height: 40)
        .background(DemoTheme.field, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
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
