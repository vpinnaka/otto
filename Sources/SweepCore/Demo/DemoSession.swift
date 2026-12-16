import Foundation

/// A review that is open: what it is about and what is ticked.
public struct DemoReview: Sendable, Equatable {
    public var subject: DemoSubject
    public var picks: [String]

    public init(subject: DemoSubject, picks: [String]) {
        self.subject = subject
        self.picks = picks
    }
}

/// The screens of the preview. The menu bar panel and the window show the same
/// stack of these, so whatever is open in one is open in the other.
public enum DemoScreen: Sendable, Equatable {
    case home
    case chat
    case review(DemoReview)
    case result(String)
    case detail(receipt: String, task: DemoTask)
    case history
    case schedules
    case edit
    case chooseApps
    case remove
    case clock
    case activity
    case restore(receipt: String, ids: [String])
    case reset

    /// The receipt this screen is about, if any.
    public var receiptID: String? {
        switch self {
        case .result(let id), .detail(let id, _), .restore(let id, _): id
        default: nil
        }
    }

    public var isReview: Bool {
        if case .review = self { return true }
        return false
    }
}

/// The places the window's sidebar can point at.
public enum DemoTab: String, Sendable, Hashable, CaseIterable {
    case overview, chat, cache, downloads, duplicates, apps, schedules, history
}

/// What the button under an answer does. It always opens a screen where the
/// person decides; no answer acts by itself.
public enum DemoAction: Sendable, Equatable {
    case review(DemoSubject, ids: [String]?)
    case open(DemoScreen)
    case restore(receipt: String, ids: [String])

    public var title: String {
        switch self {
        case .review(.task(.apps), _): "Review apps"
        case .review(let subject, _): DemoText.label(subject)
        case .open(.schedules): "View schedules"
        case .open(.history): "View history"
        case .open: "Open"
        case .restore: "Review restore"
        }
    }
}

/// A second opinion on a request the built-in commands didn't match: one screen
/// out of a fixed list, or "ask again". It names no targets, so it can never tick
/// anything or stand in for a confirmation.
public enum DemoSuggestion: String, Sendable, CaseIterable {
    case caches, downloads, duplicates, apps, schedules, clarify
}

public struct DemoMessage: Sendable, Equatable, Identifiable {
    public enum Status: Sendable, Equatable { case answered, pending, cancelled }
    public enum Origin: Sendable, Equatable { case builtIn, onDeviceModel }

    public let id: Int
    public let question: String
    public internal(set) var answer: String
    public internal(set) var action: DemoAction?
    public internal(set) var status: Status
    public internal(set) var origin: Origin
    /// The second opinion wasn't available or failed, so asking again may help.
    public internal(set) var canRetry: Bool
}

/// Everything the two surfaces share: the pretend world, the conversation, the
/// screens that are open and what is ticked on them.
///
/// All of it lives in memory. Every button in the interface calls one of the
/// methods here, which is what lets the tests walk the same paths as a person.
public struct DemoSession: Sendable, Equatable {

    public private(set) var state = DemoState.fresh()
    public private(set) var stack: [DemoScreen] = [.home]
    public private(set) var messages: [DemoMessage] = []
    /// The schedule being edited.
    public private(set) var draft: DemoRule?
    /// The apps ticked on the "choose apps" screen, before they are accepted.
    public private(set) var appChoices: [String] = []
    /// Goes up whenever the conversation starts over. An answer that arrives for
    /// an earlier conversation is dropped.
    public private(set) var epoch = 0
    /// A short line of feedback for the latest action.
    public private(set) var notice: String?
    public private(set) var noticeSerial = 0

    private var nextMessageID = 1
    private var nextRuleNumber = 1

    public init() {}

    // MARK: Reading

    public var top: DemoScreen { stack.last ?? .home }
    public var canGoBack: Bool { stack.count > 1 }

    /// The rules that are switched on, if automatic clean-up is.
    public var activeRules: [DemoRule] {
        state.isAutomatic ? state.rules.filter(\.isActive) : []
    }

    /// The active rules, soonest first.
    public var upcoming: [(rule: DemoRule, at: Int)] {
        // Rules due at the same minute keep the order they are listed in.
        let runs = activeRules.enumerated().compactMap { index, rule in
            state.nextRun(of: rule).map { (index: index, rule: rule, at: $0) }
        }
        return runs.sorted { ($0.at, $0.index) < ($1.at, $1.index) }.map { ($0.rule, $0.at) }
    }

    public var nextCheck: Int? { upcoming.first?.at }

    /// What of this kind could be acted on now.
    public func available(_ task: DemoTask) -> [String] {
        DemoCatalog.items(of: task).filter { state.blocked($0.id) == nil }.map(\.id)
    }

    /// The apps an active rule would quit right now: approved, idle long enough,
    /// with no unsaved work and no audio playing.
    public var idleApps: [String] {
        var ids: [String] = []
        for rule in state.rules where rule.isActive && rule.tasks.contains(.apps) {
            for id in DemoCatalog.ids(state.runnable(rule).ids, of: .apps) where !ids.contains(id) {
                ids.append(id)
            }
        }
        return ids
    }

    /// What a review starts with ticked. The plan leaves duplicates out: those are
    /// only ever looked at on their own.
    public func defaultIDs(_ subject: DemoSubject) -> [String] {
        switch subject {
        case .task(.apps): idleApps
        case .task(let task): available(task)
        case .plan: available(.cache) + available(.downloads) + idleApps
        }
    }

    public var planIsReady: Bool { !defaultIDs(.plan).isEmpty }

    public var planHeadline: String { planIsReady ? "Your cleanup plan" : "You’re all caught up" }

    /// One sentence on what the plan covers. Disk space and memory are never added
    /// together: caches are sized, downloads and apps are counted.
    public var planLead: String {
        let ids = defaultIDs(.plan)
        let caches = DemoCatalog.ids(ids, of: .cache)
        let downloads = DemoCatalog.ids(ids, of: .downloads)
        let apps = DemoCatalog.ids(ids, of: .apps)
        var phrases: [String] = []
        if !caches.isEmpty { phrases.append("clear \(DemoText.size(DemoCatalog.megabytes(caches))) of cache") }
        if !downloads.isEmpty {
            phrases.append("sort \(DemoText.count(DemoCatalog.fileCount(downloads), "download"))")
        }
        if !apps.isEmpty { phrases.append("quit \(DemoText.count(apps.count, "idle app"))") }
        if !phrases.isEmpty { return "I can \(DemoText.sentenceList(phrases))." }
        return available(.duplicates).isEmpty
            ? "Open History to see what changed and undo a task."
            : "You can review duplicate files whenever you’re ready."
    }

    /// How many of the plan's kinds of work have something to do.
    public var readyTaskCount: Int {
        let ids = defaultIDs(.plan)
        return DemoTask.allCases.filter { !DemoCatalog.ids(ids, of: $0).isEmpty }.count
    }

    /// The figure shown beside a kind of work on the overview, or `nil` when
    /// nothing of that kind is ready.
    public func readyAmount(_ task: DemoTask) -> String? {
        let ids = defaultIDs(.task(task))
        return ids.isEmpty ? nil : DemoText.amount(task, ids)
    }

    /// The line under an item on a review.
    public func note(for item: DemoItem) -> String {
        if let reason = state.blocked(item.id) { return reason }
        switch item.task {
        case .apps:
            let minutes = state.idleMinutes(of: item.id)
            return minutes > 0 ? "Idle for \(DemoText.duration(minutes))" : "In use"
        case .duplicates: return "Keep \(item.note)"
        case .cache, .downloads: return item.note
        }
    }

    /// The words on the button that runs a review. They say "simulate" because
    /// that is all that happens.
    public func confirmTitle(for review: DemoReview) -> String {
        let picks = review.picks
        guard !picks.isEmpty else { return "Select items" }
        switch review.subject {
        case .plan:
            let groups = DemoTask.allCases.filter { !DemoCatalog.ids(picks, of: $0).isEmpty }.count
            return "Simulate \(DemoText.count(groups, "task"))"
        case .task(.cache): return "Simulate clearing \(DemoText.size(DemoCatalog.megabytes(picks)))"
        case .task(.downloads):
            return "Simulate sorting \(DemoText.count(DemoCatalog.fileCount(picks), "file"))"
        case .task(.duplicates): return "Simulate trashing \(DemoText.count(picks.count, "copy", "copies"))"
        case .task(.apps): return "Simulate quitting \(DemoText.count(picks.count, "app"))"
        }
    }

    /// What is ticked, in a few words.
    public func selectionCaption(for review: DemoReview) -> String {
        switch review.subject {
        case .plan: ""
        case .task(.downloads): "\(DemoText.count(DemoCatalog.fileCount(review.picks), "file")) selected"
        case .task(.apps): "\(DemoText.size(DemoCatalog.megabytes(review.picks))) of memory"
        case .task: "\(DemoText.size(DemoCatalog.megabytes(review.picks))) selected"
        }
    }

    /// The heading a receipt gets.
    public func headline(for receipt: DemoReceipt) -> String {
        let left = state.remaining(receipt).count
        if receipt.ids.isEmpty { return "Nothing to clean." }
        if left == 0 { return "Changes undone." }
        if left < receipt.ids.count { return "Partly undone." }
        return "Simulation complete."
    }

    public func title(for screen: DemoScreen) -> String {
        switch screen {
        case .home: "Overview"
        case .chat: "Ask \(Brand.name)"
        case .review(let review):
            switch review.subject {
            case .plan: "Review cleanup"
            case .task(.apps): "Quit apps"
            case .task(let task): DemoText.label(task)
            }
        case .result: "Activity"
        case .detail(_, .apps): "Quit apps"
        case .detail(_, let task): DemoText.label(task)
        case .history: "History"
        case .schedules: "Schedules"
        case .edit: draft?.id.isEmpty == false ? "Edit schedule" : "New schedule"
        case .chooseApps: "Choose apps"
        case .remove: "Delete schedule"
        case .clock: "Demo clock"
        case .activity: "App activity"
        case .restore: "Review restore"
        case .reset: "Reset demo"
        }
    }

    /// Where the sidebar should point for the screen on top, if anywhere.
    public var tab: DemoTab? {
        switch top {
        case .home: .overview
        case .chat: .chat
        case .review(let review):
            switch review.subject {
            case .plan: .overview
            case .task(.cache): .cache
            case .task(.downloads): .downloads
            case .task(.duplicates): .duplicates
            case .task(.apps): .apps
            }
        case .schedules, .edit, .chooseApps, .remove: .schedules
        case .history, .result, .detail: .history
        case .clock, .activity, .restore, .reset: nil
        }
    }

    /// Why the schedule being edited can't be saved yet, if it can't.
    public var draftProblem: String? {
        guard let draft else { return nil }
        if draft.tasks.isEmpty { return "Choose at least one cleanup task." }
        if draft.tasks.contains(.apps), draft.apps.isEmpty { return "Choose at least one app \(Brand.name) can quit." }
        if draft.hasTimeOfDay, draft.time == nil { return "Choose a time." }
        return nil
    }

    /// When the schedule being edited would next run, in words.
    public var draftTiming: String {
        guard let draft else { return "" }
        guard state.isAutomatic, draft.isActive, let next = state.nextRun(of: draft) else {
            return "Saved schedules run when enabled."
        }
        return "Next run at \(DemoText.stamp(next, now: state.now))."
    }

    // MARK: Moving between screens

    public mutating func go(_ screen: DemoScreen) {
        stack.append(screen)
        settle()
    }

    public mutating func goHome() {
        stack = [.home]
        settle()
    }

    public mutating func back() {
        if stack.count > 1 { stack.removeLast() }
        settle()
    }

    /// Shows `screen` directly above the overview, dropping whatever was open.
    public mutating func openTab(_ screen: DemoScreen) {
        if top == screen, screen != .home { return }
        stack = screen == .home ? [.home] : [.home, screen]
        settle()
    }

    /// The sidebar: each row opens its screen afresh.
    public mutating func select(_ tab: DemoTab) {
        switch tab {
        case .overview: openTab(.home)
        case .chat: openTab(.chat)
        case .schedules: openTab(.schedules)
        case .history: openTab(.history)
        case .cache: startReview(.task(.cache))
        case .downloads: startReview(.task(.downloads))
        case .duplicates: startReview(.task(.duplicates))
        case .apps: startReview(.task(.apps))
        }
    }

    /// Opens a review directly above the overview.
    public mutating func startReview(_ subject: DemoSubject) {
        stack = [.home]
        review(subject)
    }

    // MARK: Reviewing and running

    /// Opens a review. With `ids`, exactly those are ticked (less any that are
    /// protected or already done); without, whatever is ready.
    public mutating func review(_ subject: DemoSubject, ids: [String]? = nil) {
        let picks = ids.map { $0.filter { state.blocked($0) == nil } } ?? defaultIDs(subject)
        stack.append(.review(DemoReview(subject: subject, picks: picks)))
        settle()
    }

    /// Ticks or unticks one item on the review that is open.
    public mutating func togglePick(_ id: String) {
        guard case .review(var review) = top, case .task(let task) = review.subject,
              let item = DemoCatalog.item(id), item.task == task, state.blocked(id) == nil
        else { return }
        if let index = review.picks.firstIndex(of: id) {
            review.picks.remove(at: index)
        } else {
            review.picks.append(id)
        }
        stack[stack.count - 1] = .review(review)
        settle()
    }

    /// On the plan: ticks or unticks a whole kind of work.
    public mutating func toggleGroup(_ task: DemoTask) {
        guard case .review(var review) = top, review.subject == .plan else { return }
        if DemoCatalog.ids(review.picks, of: task).isEmpty {
            review.picks += defaultIDs(.task(task))
        } else {
            review.picks.removeAll { DemoCatalog.item($0)?.task == task }
        }
        stack[stack.count - 1] = .review(review)
        settle()
    }

    /// The review's button. Runs the simulation on what is ticked, files a receipt
    /// and shows it. This is the only way anything in the pretend world changes
    /// by hand: nothing typed, and no answer, can call it.
    @discardableResult
    public mutating func confirm() -> DemoReceipt? {
        guard case .review(let review) = top, !review.picks.isEmpty else { return nil }
        let label: String
        switch review.subject {
        case .plan: label = "Manual cleanup"
        case .task(.apps): label = "Quit apps"
        case .task(let task): label = DemoText.label(task)
        }
        let receipt = state.execute(review.picks, label: label)
        stack = [.home, .result(receipt.id)]
        settle()
        return receipt
    }

    /// Closes the review that is open. Nothing changes.
    public mutating func cancel() {
        guard top.isReview else { return }
        back()
    }

    // MARK: Putting things back

    /// Puts back `ids` from one receipt. Only what that receipt changed, and only
    /// what is still changed, is touched.
    public mutating func restore(receipt id: String, ids: [String]) {
        defer { settle() }
        guard state.receipt(id) != nil else {
            post("This activity expired.")
            return
        }
        let restored = state.undo(receipt: id, ids: ids)
        post(restored.isEmpty ? "Already undone." : "\(DemoText.count(restored.count, "change")) undone")
    }

    /// Everything a receipt changed that is still changed.
    public mutating func undoAll(receipt id: String) {
        guard let receipt = state.receipt(id) else { return restore(receipt: id, ids: []) }
        restore(receipt: id, ids: state.remaining(receipt))
    }

    /// One kind of work from a receipt.
    public mutating func undoGroup(receipt id: String, task: DemoTask) {
        guard let receipt = state.receipt(id) else { return restore(receipt: id, ids: []) }
        restore(receipt: id, ids: DemoCatalog.ids(state.remaining(receipt), of: task))
    }

    /// The button on the "restore these items?" screen that chat opens.
    public mutating func confirmRestore() {
        guard case .restore(let id, let ids) = top else { return }
        guard state.receipt(id) != nil else { return back() }
        state.undo(receipt: id, ids: ids)
        stack = [.home, .result(id)]
        settle()
    }

    // MARK: Asking

    public enum AskResult: Sendable, Equatable {
        /// Nothing was typed.
        case ignored
        case answered
        /// The built-in commands didn't match. The answer is on hold while a
        /// second opinion is fetched; hand it to `resolve` when it arrives.
        case waiting(message: Int, epoch: Int)
    }

    public static let noMatchAnswer = "I couldn’t match that request. Try “Quit Slack” or pick a command below."

    /// Takes a typed request, answers it, and opens the matching review if there
    /// is something to review. With `canSuggest`, a request that matches no
    /// command waits for a second opinion instead of being turned away at once.
    @discardableResult
    public mutating func ask(_ text: String, canSuggest: Bool = false) -> AskResult {
        defer { settle() }
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else {
            if top != .chat { stack.append(.chat) }
            return .ignored
        }
        // One request at a time: a new one takes the place of one still waiting.
        cancelPending()

        var answer = ""
        var action: DemoAction?
        var opens: (subject: DemoSubject, ids: [String]?)?
        var waits = false

        switch DemoCommands.intent(question) {
        case .review(let subject, let ids):
            let chosen = ids ?? defaultIDs(subject)
            let usable = chosen.filter { state.blocked($0) == nil }
            let excluded = chosen.compactMap { id -> String? in
                guard let reason = state.blocked(id) else { return nil }
                return "\(DemoCatalog.item(id)?.name ?? id) · \(reason)"
            }
            if usable.isEmpty {
                answer = "No matching items are ready."
            } else if subject == .task(.apps) {
                let names = usable.compactMap { DemoCatalog.item($0)?.name }
                answer = "I can quit \(DemoText.sentenceList(names)) to free "
                    + "\(DemoText.size(DemoCatalog.megabytes(usable))) of memory."
            } else {
                answer = "Your cleanup is ready to review."
            }
            if !excluded.isEmpty { answer += " " + excluded.joined(separator: ". ") + "." }
            action = .review(subject, ids: ids)
            if !usable.isEmpty { opens = (subject, ids) }

        case .space:
            answer = "I found \(DemoText.size(DemoCatalog.megabytes(available(.cache)))) in caches and "
                + "\(DemoText.size(DemoCatalog.megabytes(available(.duplicates)))) in extra copies. "
                + "Idle apps are using \(DemoText.size(DemoCatalog.megabytes(idleApps))) of memory."
            action = .review(.plan, ids: nil)

        case .schedules:
            answer = "You can change the timing and tasks for each schedule."
            action = .open(.schedules)

        case .history:
            answer = "Your latest runs are in History."
            action = .open(.history)

        case .undo(let task, let ids):
            let matches: (String) -> Bool = { id in
                (task == nil || DemoCatalog.item(id)?.task == task) && (ids?.contains(id) ?? true)
            }
            if let receipt = state.history.first(where: { state.remaining($0).contains(where: matches) }) {
                let found = state.remaining(receipt).filter(matches)
                answer = "I can restore \(DemoText.sentenceList(found.compactMap { DemoCatalog.item($0)?.name }))."
                action = .restore(receipt: receipt.id, ids: found)
            } else {
                answer = "I couldn’t find a matching change to undo."
            }

        case .help:
            answer = "I can clear caches, sort downloads, review duplicates and close selected apps. "
                + "You can also ask me to undo a change."

        case .unknown(.negated):
            answer = "I won’t guess from a “don’t”, so nothing is selected. "
                + "Tell me what you do want to review, like “Quit Slack”, or pick a command below."

        case .unknown(.unknownTarget):
            let apps = DemoText.sentenceList(DemoCatalog.items(of: .apps).map(\.name))
            answer = "I couldn’t match every name in that request, so nothing is selected. "
                + "The sample apps are \(apps). Which did you mean?"

        case .unknown(.tooLong):
            answer = "That’s more than I can take in at once. Try a short request like “Quit Slack”."

        case .installers:
            answer = "There are no installers in this sample. Try “Clear caches” or pick a command below."

        case .unknown(.empty), .unknown(.noPattern):
            if DemoCommands.isAffirmation(question) {
                answer = "I can’t confirm anything from here. "
                    + (stack.contains(where: \.isReview)
                        ? "Your review is still open: use its button to run the simulation."
                        : "Open a review and use its button to run the simulation.")
            } else if canSuggest {
                waits = true
            } else {
                answer = Self.noMatchAnswer
            }
        }

        let message = DemoMessage(
            id: nextMessageID, question: question, answer: answer, action: action,
            status: waits ? .pending : .answered, origin: .builtIn, canRetry: false)
        nextMessageID += 1
        messages.append(message)

        if top != .chat { stack.append(.chat) }
        if let opens {
            let picks = opens.ids.map { $0.filter { state.blocked($0) == nil } } ?? defaultIDs(opens.subject)
            stack.append(.review(DemoReview(subject: opens.subject, picks: picks)))
        }
        return waits ? .waiting(message: message.id, epoch: epoch) : .answered
    }

    /// Finishes an answer that was on hold. `suggestion` is the second opinion, or
    /// `nil` if there wasn't one (`failure` says why, in words for the person).
    ///
    /// Returns `false`, changing nothing, if the answer is no longer wanted: the
    /// request was canceled, or the conversation has started over since.
    ///
    /// Whatever arrives, the most it can do is add words and a button to the one
    /// message that was waiting. It opens no screen and ticks nothing. A
    /// suggestion to quit apps leads to a review with nothing ticked.
    @discardableResult
    public mutating func resolve(
        message id: Int, epoch: Int, suggestion: DemoSuggestion?, failure: String? = nil
    ) -> Bool {
        guard epoch == self.epoch,
              let index = messages.firstIndex(where: { $0.id == id }),
              messages[index].status == .pending
        else { return false }

        var message = messages[index]
        message.status = .answered
        switch suggestion {
        case nil:
            message.answer = (failure.map { $0 + " " } ?? "") + Self.noMatchAnswer
            message.canRetry = failure != nil
        case .clarify:
            message.origin = .onDeviceModel
            message.answer = "I’m not sure which cleanup you mean. "
                + "Try “Quit Slack”, “Sort Downloads” or pick a command below."
        case .apps:
            message.origin = .onDeviceModel
            message.answer = "It sounds like you want to quit apps. I haven’t selected any: "
                + "choose them yourself in the review."
            message.action = .review(.task(.apps), ids: [])
        case .caches:
            message.origin = .onDeviceModel
            message.answer = "It sounds like you want to clear caches. Check the list before anything runs."
            message.action = .review(.task(.cache), ids: nil)
        case .downloads:
            message.origin = .onDeviceModel
            message.answer = "It sounds like you want to sort Downloads. Check the list before anything runs."
            message.action = .review(.task(.downloads), ids: nil)
        case .duplicates:
            message.origin = .onDeviceModel
            message.answer = "It sounds like you want to look at duplicates. Check the list before anything runs."
            message.action = .review(.task(.duplicates), ids: nil)
        case .schedules:
            message.origin = .onDeviceModel
            message.answer = "It sounds like this is about schedules. You can change the timing and tasks for each one."
            message.action = .open(.schedules)
        }
        messages[index] = message
        return true
    }

    /// Gives up on an answer that is on hold. Returns the messages this stopped.
    @discardableResult
    public mutating func cancelPending() -> [Int] {
        var stopped: [Int] = []
        for index in messages.indices where messages[index].status == .pending {
            messages[index].status = .cancelled
            messages[index].answer = "Canceled. The commands below still work."
            stopped.append(messages[index].id)
        }
        return stopped
    }

    public var pendingMessage: Int? {
        messages.first { $0.status == .pending }?.id
    }

    /// The button under an answer.
    public mutating func perform(_ action: DemoAction) {
        switch action {
        case .review(let subject, let ids):
            review(subject, ids: ids)
        case .open(let screen):
            openTab(screen)
        case .restore(let receiptID, let ids):
            let left = ids.filter { state.done[$0] == receiptID }
            if left.isEmpty {
                post("No changes left to restore.")
            } else {
                go(.restore(receipt: receiptID, ids: left))
            }
        }
    }

    /// Empties the conversation. Anything still on its way for it is dropped.
    public mutating func clearConversation() {
        cancelPending()
        messages = []
        epoch += 1
        settle()
    }

    // MARK: Schedules

    public mutating func setAutomatic(_ isOn: Bool) {
        state.isAutomatic = isOn
        post(isOn ? "Automatic cleanup on" : "All schedules paused")
        settle()
    }

    /// Pauses or resumes one schedule.
    public mutating func setRuleActive(_ id: String, _ isActive: Bool) {
        guard let index = state.rules.firstIndex(where: { $0.id == id }) else { return }
        state.rules[index].isActive = isActive
        settle()
    }

    /// Opens the editor on a schedule, or on a new one.
    public mutating func edit(rule id: String?) {
        if let id {
            guard let rule = state.rules.first(where: { $0.id == id }) else { return }
            draft = rule
        } else {
            draft = DemoRule(id: "", name: "", every: 1440, time: 1080, tasks: [.cache])
        }
        appChoices = []
        stack.append(.edit)
        settle()
    }

    /// Changes the schedule being edited. Values that can't be chosen in the
    /// editor are put back.
    public mutating func updateDraft(_ change: (inout DemoRule) -> Void) {
        guard var edited = draft else { return }
        let before = edited
        change(&edited)
        edited.id = before.id
        edited.name = String(edited.name.prefix(32))
        if !DemoRule.intervals.contains(edited.every) { edited.every = before.every }
        if !DemoRule.idleLimits.contains(edited.idle) { edited.idle = before.idle }
        if !(0..<7).contains(edited.day) { edited.day = before.day }
        if let time = edited.time, !(0..<1440).contains(time) { edited.time = before.time }
        edited.tasks = DemoTask.allCases.filter(edited.tasks.contains)
        edited.apps = DemoCatalog.appIDs.filter(edited.apps.contains)
        draft = edited
    }

    public mutating func toggleDraftTask(_ task: DemoTask) {
        updateDraft { draft in
            if let index = draft.tasks.firstIndex(of: task) {
                draft.tasks.remove(at: index)
            } else {
                draft.tasks.append(task)
            }
        }
    }

    public mutating func chooseApps() {
        guard let draft else { return }
        appChoices = draft.apps
        stack.append(.chooseApps)
        settle()
    }

    public mutating func toggleChoice(_ id: String) {
        guard top == .chooseApps, DemoCatalog.appIDs.contains(id) else { return }
        if let index = appChoices.firstIndex(of: id) {
            appChoices.remove(at: index)
        } else {
            appChoices.append(id)
        }
    }

    /// Accepts the ticked apps as the only ones the schedule may quit.
    public mutating func useChoices() {
        guard top == .chooseApps, !appChoices.isEmpty else { return }
        let chosen = appChoices
        updateDraft { $0.apps = chosen }
        back()
    }

    /// Saves the schedule being edited. Returns `false` if something is missing.
    @discardableResult
    public mutating func saveDraft() -> Bool {
        defer { settle() }
        guard var saved = draft, stack.contains(.edit) else { return false }
        if saved.tasks.isEmpty {
            post("Choose at least one task.")
            return false
        }
        if saved.tasks.contains(.apps), saved.apps.isEmpty {
            appChoices = []
            if top != .chooseApps { stack.append(.chooseApps) }
            post("Choose the apps \(Brand.name) can quit.")
            return false
        }
        if saved.hasTimeOfDay, saved.time == nil {
            post("Choose a time.")
            return false
        }
        saved.name = saved.name.trimmingCharacters(in: .whitespaces)
        if saved.name.isEmpty { saved.name = DemoText.defaultName(for: saved) }

        if saved.id.isEmpty {
            saved.id = "s\(nextRuleNumber)"
            nextRuleNumber += 1
            state.rules.append(saved)
        } else if let index = state.rules.firstIndex(where: { $0.id == saved.id }) {
            state.rules[index] = saved
        } else {
            post("This schedule was deleted.")
            return false
        }
        while let last = stack.last, last == .edit || last == .chooseApps || last == .remove { stack.removeLast() }
        if !saved.isActive || !state.isAutomatic {
            post("Schedule saved · Paused")
        } else if let next = state.nextRun(of: saved) {
            post("Schedule saved · \(DemoText.stamp(next, now: state.now))")
        } else {
            post("Schedule saved")
        }
        return true
    }

    /// Deletes the schedule being edited. Runs it already made stay in History.
    public mutating func removeDraft() {
        guard let draft, !draft.id.isEmpty else { return }
        state.rules.removeAll { $0.id == draft.id }
        stack = [.home, .schedules]
        post("Schedule deleted")
        settle()
    }

    // MARK: The pretend clock

    /// Moves the clock forward, running whatever falls due, and shows the latest
    /// result if there is one.
    public mutating func jump(to target: Int) {
        defer { settle() }
        guard target > state.now else { return }
        let runs = state.advance(to: target)
        if let latest = runs.first {
            stack = [.home, .result(latest.id)]
        } else if top != .clock {
            stack = [.home, .clock]
        }
        if runs.count > 1 {
            post("\(runs.count) runs in History · Showing the latest")
        } else if runs.isEmpty {
            post("Demo clock advanced to \(DemoText.clock(state.now))")
        }
    }

    public mutating func add(minutes: Int) {
        guard minutes > 0 else { return }
        jump(to: state.now + minutes)
    }

    /// To the next scheduled check, or half an hour on if none is due.
    public mutating func jumpToNextCheck() {
        jump(to: nextCheck ?? state.now + 30)
    }

    public mutating func jump(toRule id: String) {
        guard let rule = activeRules.first(where: { $0.id == id }), let next = state.nextRun(of: rule) else { return }
        jump(to: next)
    }

    /// Marks an app as used now, or reopens one a run had closed.
    public mutating func useApp(_ id: String) {
        guard let item = DemoCatalog.item(id), item.task == .apps else { return }
        let wasClosed = state.done[id] != nil
        state.use(id)
        post(wasClosed ? "\(item.name) reopened" : "\(item.name) marked active")
        settle()
    }

    /// Back to Monday, 9:41 AM: sample data, schedules, history and conversation.
    public mutating func reset() {
        let ids = (nextMessageID, nextRuleNumber, epoch, noticeSerial)
        self = DemoSession()
        (nextMessageID, nextRuleNumber, epoch, noticeSerial) = ids
        epoch += 1
        post("Demo reset · Monday, 9:41 AM")
    }

    public mutating func clearNotice() {
        notice = nil
    }

    // MARK: Housekeeping

    private mutating func post(_ text: String) {
        notice = text
        noticeSerial += 1
    }

    /// Keeps the open screens true to the state after any change: drops ticks for
    /// things that can no longer be acted on, and screens about a receipt that
    /// has gone from the record.
    private mutating func settle() {
        if stack.isEmpty || stack.first != .home { stack.insert(.home, at: 0) }
        if stack.contains(where: { screen in screen.receiptID.map { state.receipt($0) == nil } ?? false }) {
            stack = [.home]
        }
        let idle = idleApps
        for index in stack.indices {
            guard case .review(var review) = stack[index] else { continue }
            review.picks = review.picks.filter { id in
                guard state.blocked(id) == nil else { return false }
                if review.subject == .plan, DemoCatalog.item(id)?.task == .apps { return idle.contains(id) }
                return true
            }
            stack[index] = .review(review)
        }
        if !stack.contains(.edit) {
            draft = nil
            appChoices = []
        }
    }
}
