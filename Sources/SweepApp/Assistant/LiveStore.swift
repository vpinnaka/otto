import Accessibility
import AppKit
import Combine
import SweepCore

/// What a review is about: one area, or everything that is ready.
enum LiveSubject: Hashable {
    case task(AutomationTask)
    case plan
}

enum LiveScreen: Equatable {
    case home
    case chat
    case review(LiveSubject)
    case result(UUID)
    case history
}

/// The overview, the reviews and the conversation as the interface sees them,
/// with the real tools behind them. One of these is shared by the menu bar panel
/// and the window, so a review opened in one is the same review in the other.
///
/// It keeps no engine of its own. Looking and acting go through the same
/// `AutomationModel` and `RunningAppsModel` the rest of the app uses, and every
/// run it starts has been reviewed on screen first.
@MainActor
final class LiveStore: ObservableObject {

    enum ModelStatus: Equatable {
        case unchecked
        case available
        case unavailable(String)
    }

    /// The areas, in the order they are listed everywhere.
    static let areas: [AutomationTask] = [.caches, .organize, .duplicates, .installers, .unusedApps]
    static let patience: Duration = .seconds(20)

    @Published private(set) var stack: [LiveScreen] = [.home]
    /// What the last look at each file area found. Gone again once it is acted on.
    @Published private(set) var snapshots: [AutomationTask: ReviewSnapshot] = [:]
    @Published private(set) var looking: Set<AutomationTask> = []
    /// The rows ticked in each area's review.
    @Published private(set) var picks: [AutomationTask: Set<String>] = [:]
    /// The areas ticked in the plan.
    @Published private(set) var planPicks: Set<AutomationTask> = []
    /// The review being carried out right now.
    @Published private(set) var working: LiveSubject?
    /// Runs from this session that the log didn't keep, newest first.
    @Published private(set) var unlogged: [ActivityEntry] = []
    /// Apps each run quit, so they can be opened again.
    @Published private(set) var reopenable: [UUID: [RunningApp]] = [:]
    @Published private(set) var chat = AssistantChat()
    @Published var question = "" {
        didSet {
            // One line, of a sensible length, however the text got here.
            let tidy = RequestText.oneLine(question)
            if tidy != question { question = tidy }
        }
    }
    @Published private(set) var model = ModelStatus.unchecked
    @Published private(set) var toast: String?
    @Published private(set) var focusRequests = 0

    let automation: AutomationModel
    let apps: RunningAppsModel
    private let settings: SettingsBox
    private let environment: SweepEnvironment
    private let source: any SuggestionSource
    /// Shows one of the tool pages in the main window. Set by whoever owns the windows.
    var openTool: (Tool) -> Void = { _ in }

    private var watching: Set<AnyCancellable> = []
    private var thinking: Task<Void, Never>?
    private var toastTimer: Task<Void, Never>?
    /// Row ids to tick once a look that is under way comes back.
    private var wanted: [AutomationTask: [String]] = [:]

    init(
        environment: SweepEnvironment, settings: SettingsBox, automation: AutomationModel,
        apps: RunningAppsModel, source: any SuggestionSource
    ) {
        self.environment = environment
        self.settings = settings
        self.automation = automation
        self.apps = apps
        self.source = source
        // The numbers on the overview come from these three, so their changes are this store's too.
        for publisher in [automation.objectWillChange, apps.objectWillChange, settings.objectWillChange] {
            publisher.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &watching)
        }
    }

    // MARK: Moving about

    var top: LiveScreen { stack.last ?? .home }
    var canGoBack: Bool { stack.count > 1 }

    func back() {
        guard canGoBack, working == nil else { return }
        stack.removeLast()
    }

    func goHome() {
        guard working == nil else { return }
        stack = [.home]
    }

    /// Shows the conversation, or the overview, as the first screen of the window.
    func show(_ screen: LiveScreen) {
        guard working == nil, top != screen else { return }
        if screen == .home {
            stack = [.home]
        } else if let index = stack.firstIndex(of: screen) {
            stack.removeSubrange((index + 1)...)
        } else {
            stack.append(screen)
        }
    }

    // MARK: The overview

    /// One line of the overview: an area, and what is known about it right now.
    struct Area: Identifiable, Equatable {
        enum Standing: Equatable {
            /// Nobody has looked yet. Looking is the person's call: it can make
            /// macOS ask for access to a folder.
            case unknown
            case looking
            case ready(count: Int, bytes: Int64)
            case clear
            case blocked(String)
        }

        let task: AutomationTask
        let standing: Standing
        var id: AutomationTask { task }

        var isReady: Bool {
            if case .ready = standing { return true }
            return false
        }
    }

    var areas: [Area] { Self.areas.map { Area(task: $0, standing: standing(of: $0)) } }

    /// Whether any of the file areas has been measured, by a review or a check.
    var hasLooked: Bool {
        areas.contains { $0.task != .unusedApps && $0.standing != .unknown }
    }

    private func standing(of task: AutomationTask) -> Area.Standing {
        if task == .unusedApps {
            return apps.unused.isEmpty ? .clear : .ready(count: apps.unused.count, bytes: 0)
        }
        if looking.contains(task) || automation.previewing.contains(task) { return .looking }
        if let snapshot = snapshots[task] {
            if let problem = snapshot.problem { return .blocked(problem) }
            let all = Set(snapshot.rows.map(\.id))
            return all.isEmpty ? .clear : .ready(count: snapshot.count(in: all), bytes: snapshot.bytes(in: all))
        }
        if let found = automation.measured[task] {
            return found.count == 0 ? .clear : .ready(count: found.count, bytes: found.bytes)
        }
        return .unknown
    }

    /// "Checked 5 minutes ago", for the foot of the overview.
    var checkedLine: String {
        if automation.isChecking { return "Checking now" }
        guard let date = automation.lastChecked else { return "Not checked yet" }
        let minutes = Int(Date().timeIntervalSince(date) / 60)
        if minutes < 1 { return "Checked just now" }
        if minutes < 60 { return "Checked \(Format.count(minutes, "minute")) ago" }
        return "Checked \(AutomationModel.stamp(date, inSentence: true))"
    }

    /// Looks again at the areas the background checks may look at.
    func checkNow() {
        snapshots = [:]
        automation.checkNow()
    }

    // MARK: Reviews

    func review(_ subject: LiveSubject, ticking ids: [String]? = nil) {
        guard working == nil else { return }
        switch subject {
        case .task(.unusedApps):
            apps.refresh()
            let rows = appRows()
            let wantedIDs = ids.map(Set.init) ?? Set(rows.filter(\.isSuggested).map(\.id))
            picks[.unusedApps] = wantedIDs.intersection(rows.filter { $0.lockedReason == nil }.map(\.id))
        case .task(let task):
            wanted[task] = ids
            look(at: task)
        case .plan:
            apps.refresh()
            planPicks = []
            for task in Self.areas where task != .unusedApps && snapshots[task] == nil { look(at: task) }
            if !apps.unused.isEmpty { planPicks.insert(.unusedApps) }
            for task in Self.areas where task != .unusedApps && task != .duplicates {
                if let snapshot = snapshots[task], !snapshot.suggested.isEmpty { planPicks.insert(task) }
            }
        }
        let screen = LiveScreen.review(subject)
        if top != screen { stack.append(screen) }
    }

    /// Measures one area. This is the person asking, so from now on the
    /// background checks may look there too.
    private func look(at task: AutomationTask) {
        guard task != .unusedApps, !looking.contains(task) else { return }
        looking.insert(task)
        settings.value.automation.noteUsed(task)
        Task { [weak self] in
            guard let self else { return }
            let snapshot = await self.automation.review(task)
            self.looking.remove(task)
            self.snapshots[task] = snapshot
            let rows = Set(snapshot.rows.map(\.id))
            self.picks[task] = self.wanted[task].map { Set($0).intersection(rows) } ?? snapshot.suggested
            self.wanted[task] = nil
            // A plan that is open ticks each area as its numbers arrive, except
            // duplicates, which are for looking at one set at a time.
            if self.top == .review(.plan), task != .duplicates, !snapshot.suggested.isEmpty {
                self.planPicks.insert(task)
            }
        }
    }

    /// The rows of an area's review.
    func rows(for task: AutomationTask) -> [ReviewRow] {
        task == .unusedApps ? appRows() : (snapshots[task]?.rows ?? [])
    }

    private func appRows() -> [ReviewRow] {
        let unused = Set(apps.unused.map(\.pid))
        return apps.groups.flatMap { $0.apps }
            .sorted { $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending }
            .map { listed in
                // One reason per row, the one that decides whether it is ticked.
                let detail: String
                if listed.isPinned {
                    detail = "Marked Keep Open"
                } else if apps.busy.contains(listed.app.pid) {
                    detail = "Keeping the Mac awake"
                } else if unused.contains(listed.app.pid), let idle = apps.idleText(for: listed.app) {
                    detail = idle.prefix(1).uppercased() + idle.dropFirst()
                } else {
                    detail = listed.group.title
                }
                return ReviewRow(
                    id: String(listed.app.pid), title: listed.app.name, detail: detail,
                    location: listed.app.bundleURL, isSuggested: unused.contains(listed.app.pid),
                    lockedReason: listed.isPinned ? "Marked Keep Open" : nil)
            }
    }

    func isPicked(_ id: String, in task: AutomationTask) -> Bool {
        picks[task]?.contains(id) ?? false
    }

    func toggle(_ id: String, in task: AutomationTask) {
        guard working == nil, rows(for: task).contains(where: { $0.id == id && $0.lockedReason == nil }) else { return }
        var chosen = picks[task] ?? []
        if chosen.contains(id) { chosen.remove(id) } else { chosen.insert(id) }
        picks[task] = chosen
    }

    func togglePlan(_ task: AutomationTask) {
        guard working == nil, planRowIsUsable(task) else { return }
        if planPicks.contains(task) { planPicks.remove(task) } else { planPicks.insert(task) }
    }

    func planRowIsUsable(_ task: AutomationTask) -> Bool {
        task == .unusedApps ? !apps.unused.isEmpty : !(snapshots[task]?.suggested.isEmpty ?? true)
    }

    /// The ticked rows that still exist, for one area.
    func live(_ task: AutomationTask) -> Set<String> {
        (picks[task] ?? []).intersection(rows(for: task).filter { $0.lockedReason == nil }.map(\.id))
    }

    /// What confirming the review on screen would act on.
    private func selection(for subject: LiveSubject) -> (files: [AutomationTask: Set<String>], apps: [RunningApp]) {
        let listed = apps.quittableApps
        switch subject {
        case .task(.unusedApps):
            let chosen = live(.unusedApps)
            return ([:], listed.filter { chosen.contains(String($0.pid)) })
        case .task(let task):
            let chosen = live(task)
            return (chosen.isEmpty ? [:] : [task: chosen], [])
        case .plan:
            var files: [AutomationTask: Set<String>] = [:]
            for task in planPicks where task != .unusedApps {
                if let suggested = snapshots[task]?.suggested, !suggested.isEmpty { files[task] = suggested }
            }
            let unused = Set(apps.unused.map(\.pid))
            return (files, planPicks.contains(.unusedApps) ? listed.filter { unused.contains($0.pid) } : [])
        }
    }

    func canConfirm(_ subject: LiveSubject) -> Bool {
        guard working == nil else { return false }
        if case .plan = subject, !looking.isEmpty { return false }
        let chosen = selection(for: subject)
        return !chosen.files.isEmpty || !chosen.apps.isEmpty
    }

    /// The review's own button: the only thing in the app that starts a reviewed run.
    func confirm() {
        guard case .review(let subject) = top, canConfirm(subject) else { return }
        let chosen = selection(for: subject)
        working = subject
        Task { [weak self] in
            guard let self else { return }
            var outcomes: [TaskOutcome] = []
            if !chosen.files.isEmpty {
                outcomes += await self.automation.carryOut(chosen.files).outcomes
            }
            var quit: [RunningApp] = []
            if !chosen.apps.isEmpty {
                outcomes.append(await self.apps.quitReviewed(chosen.apps))
                let stillOpen = Set(self.apps.groups.flatMap { $0.apps.map(\.app.pid) })
                quit = chosen.apps.filter { !stillOpen.contains($0.pid) && $0.bundleURL != nil }
            }
            let entry = ActivityEntry(date: Date(), trigger: ActivityEntry.reviewedTrigger, outcomes: outcomes)
            self.automation.log(entry)
            if !(entry.didSomething || entry.hasProblems) { self.unlogged.insert(entry, at: 0) }
            if !quit.isEmpty { self.reopenable[entry.id] = quit }
            for task in outcomes.map(\.task) {
                self.snapshots[task] = nil
                self.picks[task] = nil
            }
            self.planPicks = []
            self.working = nil
            if self.stack.last == .review(subject) { self.stack.removeLast() }
            self.stack.append(.result(entry.id))
            // The result screen says what happened; VoiceOver is told as well.
            AccessibilityNotification.Announcement(Self.headline(for: entry)).post()
            // Measure again what was just worked on, so the overview shows
            // what is left there and not what was.
            for task in outcomes.map(\.task) where task != .unusedApps { self.look(at: task) }
        }
    }

    /// Cancel on a review: back out, having changed nothing.
    func cancelReview() {
        guard working == nil, case .review = top else { return }
        stack.removeLast()
    }

    // MARK: Results and history

    /// Every run there is to show, newest first.
    var entries: [ActivityEntry] {
        (unlogged + automation.entries).sorted { $0.date > $1.date }
    }

    func entry(_ id: UUID) -> ActivityEntry? {
        entries.first { $0.id == id }
    }

    var hasRun: Bool { !entries.isEmpty }

    func canUndo(_ outcome: TaskOutcome) -> Bool {
        automation.canUndo(outcome)
    }

    func wasUndone(_ outcome: TaskOutcome) -> Bool {
        automation.wasUndone(outcome)
    }

    /// When a run happened and what started it, with a word on the end once
    /// the files it sorted have been put back.
    ///
    /// - Parameter inRow: for one line of a list. There the news that the files
    ///   are back takes the place of what started the run, because both do not
    ///   fit across the panel (267 points wanted, 225 to be had).
    func line(for entry: ActivityEntry, inRow: Bool = false) -> String {
        guard entry.outcomes.contains(where: wasUndone) else { return Self.byline(for: entry) }
        return inRow
            ? "\(AutomationModel.stamp(entry.date)), files put back"
            : Self.byline(for: entry) + ", files put back"
    }

    /// Puts sorted files back where they were.
    func undo(_ outcome: TaskOutcome) {
        guard automation.canUndo(outcome) else { return }
        automation.undo(outcome)
        snapshots[.organize] = nil
        announce("Putting the files back")
    }

    /// Opens the apps a run quit.
    func reopen(_ id: UUID) {
        guard let quit = reopenable.removeValue(forKey: id) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        for app in quit {
            if let url = app.bundleURL { NSWorkspace.shared.openApplication(at: url, configuration: configuration) }
        }
        announce(quit.count == 1 ? "Reopening \(quit[0].name)" : "Reopening \(quit.count) apps")
    }

    /// "Today at 2:22 PM, reviewed by you": when a run happened and what started it.
    static func byline(for entry: ActivityEntry) -> String {
        let starter = entry.wasReviewed ? "reviewed by you" : entry.trigger
        return "\(AutomationModel.stamp(entry.date)), \(starter)"
    }

    /// "Cleared 3.2 GB and sorted 24 files", from the amounts in a run.
    static func headline(for entry: ActivityEntry) -> String {
        let parts = entry.outcomes.filter { $0.count > 0 }.map { outcome -> String in
            switch outcome.task {
            case .caches: "cleared \(Format.bytes(outcome.bytes))"
            case .organize: "sorted \(Format.count(outcome.count, "file"))"
            case .duplicates: "trashed \(Format.count(outcome.count, "duplicate"))"
            case .installers: "trashed \(Format.count(outcome.count, "installer"))"
            case .unusedApps: "quit \(Format.count(outcome.count, "app"))"
            }
        }
        guard !parts.isEmpty else { return entry.hasProblems ? "Nothing changed" : "Nothing to do" }
        let text = parts.formatted(.list(type: .and))
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    // MARK: The conversation

    /// Sends what is in the box.
    func send() {
        let text = question
        question = ""
        ask(text)
    }

    /// Takes a request. A command is answered on the spot; only a request that
    /// matches no command goes to the on-device model, and only if it is there.
    func ask(_ text: String) {
        refreshModelStatus()
        apps.refresh()
        var next = chat
        let result = next.ask(text, facts: facts, canSuggest: model == .available)
        thinking?.cancel()
        thinking = nil
        chat = next
        switch result {
        case .ignored:
            show(.chat)
            focusRequests += 1
        case .answered(let opens):
            show(.chat)
            if let opens { perform(opens) }
        case .waiting(let message, let epoch):
            show(.chat)
            fetchSuggestion(for: text.trimmingCharacters(in: .whitespacesAndNewlines), message: message, epoch: epoch)
        }
    }

    /// A button under an answer. It shows a screen and does nothing else.
    func perform(_ action: AssistantAction) {
        switch action {
        case .review(let task, let ids): review(.task(task), ticking: ids)
        case .plan: review(.plan)
        case .history: show(.history)
        case .automation: openTool(.automation)
        case .lastResult: if let latest = entries.first { stack.append(.result(latest.id)) }
        }
    }

    func retry(_ message: AssistantMessage) {
        ask(message.question)
    }

    func stopThinking() {
        thinking?.cancel()
        thinking = nil
        chat.cancelPending()
    }

    func clearConversation() {
        thinking?.cancel()
        thinking = nil
        chat.clear()
        let source = source
        Task { await source.startOver() }
    }

    /// Looks again at whether the on-device model can be asked. Called when the
    /// conversation is opened, before each request and from "Check Again"; never
    /// on a timer.
    func refreshModelStatus() {
        let next = source.unavailableReason().map(ModelStatus.unavailable) ?? .available
        if next != model { model = next }
    }

    func focusQuestion() {
        focusRequests += 1
    }

    /// Names and totals only: what the conversation is allowed to know.
    private var facts: AssistantFacts {
        AssistantFacts(
            apps: apps.quittableApps.map { .init(id: String($0.pid), name: $0.name) },
            summary: summary,
            hasOpenReview: stack.contains { if case .review = $0 { true } else { false } },
            hasRun: hasRun)
    }

    /// What is ready, in a sentence, from the numbers on the overview.
    var summary: String { standingText(prefix: "Ready to review: ") }

    /// The same facts under the overview's "N areas ready to review" heading,
    /// which has already said what they are ready for.
    var bannerLine: String { standingText(prefix: "") }

    private func standingText(prefix: String) -> String {
        var ready: [String] = []
        var unknown: [String] = []
        for area in areas {
            switch area.standing {
            case .ready(let count, let bytes):
                switch area.task {
                case .caches: ready.append("\(Format.bytes(bytes)) of caches and logs")
                case .organize: ready.append("\(Format.count(count, "download")) to sort")
                case .duplicates: ready.append("\(Format.bytes(bytes)) in duplicate files")
                case .installers: ready.append("\(Format.bytes(bytes)) in used installers")
                case .unusedApps: ready.append("\(Format.count(count, "unused app"))")
                }
            case .unknown: unknown.append(Self.title(area.task).lowercased())
            case .looking, .clear, .blocked: break
            }
        }
        var text = ready.isEmpty
            ? "Nothing measured so far needs attention."
            : "\(prefix)\(ready.formatted(.list(type: .and)))."
        if !unknown.isEmpty { text += " Not measured yet: \(unknown.formatted(.list(type: .and)))." }
        return text
    }

    private struct TookTooLong: Error {}

    private func fetchSuggestion(for request: String, message: Int, epoch: Int) {
        let source = source
        thinking = Task { [weak self] in
            var suggestion: DemoSuggestion?
            var failure: String?
            do {
                suggestion = try await withThrowingTaskGroup(of: DemoSuggestion.self) { group in
                    group.addTask { try await source.suggest(for: request) }
                    group.addTask {
                        try await Task.sleep(for: LiveStore.patience)
                        throw TookTooLong()
                    }
                    defer { group.cancelAll() }
                    guard let first = try await group.next() else { throw CancellationError() }
                    return first
                }
            } catch is CancellationError {
                return
            } catch is TookTooLong {
                failure = "Apple’s on-device model took too long."
            } catch {
                failure = source.explain(error)
            }
            // Stopped, overtaken or cleared while waiting: the answer isn't
            // wanted. The conversation checks again, so a late one changes nothing.
            guard !Task.isCancelled, let self else { return }
            var next = self.chat
            if next.resolve(message: message, epoch: epoch, suggestion: suggestion, failure: failure) {
                self.chat = next
            }
            self.refreshModelStatus()
        }
    }

    // MARK: Feedback

    private func announce(_ text: String) {
        toast = text
        AccessibilityNotification.Announcement(text).post()
        toastTimer?.cancel()
        toastTimer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(3400))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    // MARK: Wording

    static func title(_ task: AutomationTask) -> String {
        switch task {
        case .caches: "Caches and logs"
        case .organize: "Downloads"
        case .duplicates: "Duplicates"
        case .installers: "Installers"
        case .unusedApps: "Unused apps"
        }
    }

    /// The heading of an area's review. The apps review lists every open app,
    /// not only the unused ones, so it has a name of its own.
    static func reviewTitle(_ task: AutomationTask) -> String {
        task == .unusedApps ? "Apps to quit" : title(task)
    }

    /// The name of an area in a result, where "unused" would be wrong for apps
    /// that were chosen by name.
    static func resultTitle(_ task: AutomationTask) -> String {
        task == .unusedApps ? "Apps" : title(task)
    }

    static func tool(for task: AutomationTask) -> Tool {
        switch task {
        case .caches: .cleanup
        case .organize: .organize
        case .duplicates: .duplicates
        case .installers: .installers
        case .unusedApps: .apps
        }
    }

    // MARK: Checks

    /// The screens that are open, first to last, by name.
    var screenNames: String { stack.map(Self.name).joined(separator: " > ") }

    /// A plain account of where things stand, for `--snapshot`. Counts and
    /// screen names only: never a path, a file name or what was typed.
    func describe() -> [String] {
        let modelLine: String = switch model {
        case .unchecked: "not checked yet"
        case .available: "available"
        case .unavailable(let reason): "unavailable (\(reason))"
        }
        var lines = [
            "live screens: " + screenNames,
            "live areas: " + areas.map { "\($0.task.rawValue)=\(Self.name($0.standing))" }.joined(separator: " "),
            "live picks: " + Self.areas.map { "\($0.rawValue)=\(live($0).count)" }.joined(separator: " ")
                + " plan=[\(Self.areas.filter(planPicks.contains).map(\.rawValue).joined(separator: ","))]",
            "live messages: \(chat.messages.count) waiting=\(chat.pendingMessage != nil)",
            "live model: \(modelLine)",
            "live working: \(working != nil) looking=\(looking.count)",
        ]
        for message in chat.messages.suffix(6) {
            lines.append("  message \(message.id): status=\(message.status) from=\(message.origin)"
                + " buttons=[\(message.buttons.map(\.title).joined(separator: "; "))]")
        }
        for entry in entries.prefix(6) {
            lines.append("  run \(AutomationModel.stamp(entry.date)) “\(entry.trigger)”: "
                + entry.outcomes.map { "\($0.task.rawValue) count=\($0.count) problems=\($0.problems.count)" }
                    .joined(separator: ", "))
        }
        return lines
    }

    private static func name(_ screen: LiveScreen) -> String {
        switch screen {
        case .home: "home"
        case .chat: "chat"
        case .review(.plan): "review(plan)"
        case .review(.task(let task)): "review(\(task.rawValue))"
        case .result: "result"
        case .history: "history"
        }
    }

    private static func name(_ standing: Area.Standing) -> String {
        switch standing {
        case .unknown: "unknown"
        case .looking: "looking"
        case .ready(let count, _): "ready(\(count))"
        case .clear: "clear"
        case .blocked: "blocked"
        }
    }
}
