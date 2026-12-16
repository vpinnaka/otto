import Accessibility
import AppKit
import Combine
import SweepCore

/// The "Ask Otto" preview as the interface sees it: one conversation, one stack
/// of screens and one pretend clock, shared by the menu bar panel and the window.
///
/// Everything it holds is sample data in memory. It knows nothing of Otto's real
/// tools, settings, schedules or running apps, and has no way to reach them.
@MainActor
final class DemoStore: ObservableObject {

    /// Whether the on-device model can be asked. Not looked into until the
    /// conversation is first opened or used.
    enum ModelStatus: Equatable {
        case unchecked
        case available
        case unavailable(String)
    }

    @Published private(set) var session = DemoSession()
    /// What is typed into the box, in whichever surface.
    @Published var question = "" {
        didSet {
            // One line, of a sensible length, however the text got here.
            let tidy = RequestText.oneLine(question)
            if tidy != question { question = tidy }
        }
    }
    @Published private(set) var model = ModelStatus.unchecked
    /// A line of feedback that fades after a few seconds.
    @Published private(set) var toast: String?
    /// Counts up each time the box should take the keyboard.
    @Published private(set) var focusRequests = 0

    /// How long a second opinion may take before the built-in answer is used.
    static let patience: Duration = .seconds(20)

    /// For the `key` step of `--demo-steps`: set by whoever owns the window, and
    /// hands a key press to it directly. Nothing is sent through the system.
    var pressKey: ((String) -> Void)?

    private let source: any SuggestionSource
    private var thinking: Task<Void, Never>?
    private var toastTimer: Task<Void, Never>?
    private var shownNotice = 0

    init(source: any SuggestionSource) {
        self.source = source
    }

    // MARK: Changing things

    /// Every button goes through here: it applies one of the session's own
    /// methods and publishes the result.
    func act(_ change: (inout DemoSession) -> Void) {
        var next = session
        change(&next)
        commit(next)
    }

    private func commit(_ next: DemoSession) {
        if next.epoch != session.epoch {
            // The conversation started over: drop anything on its way for the old
            // one, and the model's memory of it.
            thinking?.cancel()
            thinking = nil
            let source = source
            Task { await source.startOver() }
        } else if next.pendingMessage != session.pendingMessage {
            thinking?.cancel()
            thinking = nil
        }
        guard next != session else { return }
        session = next
        showNoticeIfNew()
    }

    // MARK: Asking

    /// Sends what is in the box.
    func send() {
        let text = question
        question = ""
        ask(text)
    }

    /// Takes a request. An exact command is handled on the spot. Only a request
    /// that matches no command is passed to the on-device model, and only if the
    /// model is available right now.
    func ask(_ text: String) {
        refreshModelStatus()
        var next = session
        let result = next.ask(text, canSuggest: model == .available)
        commit(next)
        switch result {
        case .waiting(let message, let epoch):
            fetchSuggestion(for: text.trimmingCharacters(in: .whitespacesAndNewlines), message: message, epoch: epoch)
        case .ignored:
            focusRequests += 1
        case .answered:
            break
        }
    }

    /// Asks the same thing again, after checking afresh whether the model is there.
    func retry(_ message: DemoMessage) {
        ask(message.question)
    }

    /// Stops waiting for a second opinion.
    func stopThinking() {
        act { $0.cancelPending() }
    }

    /// Looks again at whether the on-device model can be asked. Called when the
    /// conversation is opened, before each request, and from "Check Again";
    /// never on a timer.
    func refreshModelStatus() {
        let next = source.unavailableReason().map(ModelStatus.unavailable) ?? .available
        if next != model { model = next }
    }

    /// Puts the keyboard in the box.
    func focusQuestion() {
        focusRequests += 1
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
                        try await Task.sleep(for: DemoStore.patience)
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
            // Stopped, overtaken or reset while waiting: the answer isn't wanted.
            // The session checks again, so a late answer can't change anything.
            guard !Task.isCancelled, let self else { return }
            var next = self.session
            if next.resolve(message: message, epoch: epoch, suggestion: suggestion, failure: failure) {
                self.commit(next)
            }
            self.refreshModelStatus()
        }
    }

    // MARK: Feedback

    private func showNoticeIfNew() {
        guard session.noticeSerial != shownNotice else { return }
        shownNotice = session.noticeSerial
        guard let text = session.notice else { return }
        toast = text
        AccessibilityNotification.Announcement(text).post()
        toastTimer?.cancel()
        toastTimer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(3400))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    // MARK: Checks

    /// `--demo-steps`: walks the preview through a list of steps, each one the
    /// same call its button makes, so a picture can be taken of a later screen.
    ///
    ///     say:Quit Chrome and Slack; toggle:slack; confirm
    func run(steps: String) async {
        for step in steps.split(separator: ";") {
            let parts = step.split(separator: ":", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard let name = parts.first, !name.isEmpty else { continue }
            let value = parts.count > 1 ? parts[1] : ""
            switch name {
            case "say": ask(value)
            case "type": question = value
            case "key":
                // Let the screen the last step led to be drawn first: a key
                // reaches whatever is on screen, not what is about to be.
                try? await Task.sleep(for: .milliseconds(300))
                pressKey?(value)
                try? await Task.sleep(for: .milliseconds(300))
            case "focus":
                focusQuestion()
                try? await Task.sleep(for: .milliseconds(250))
            case "wait": await answerArrives()
            case "stop": stopThinking()
            case "press": if let action = session.messages.last?.action { act { $0.perform(action) } }
            case "retry": if let message = session.messages.last { retry(message) }
            case "clear": act { $0.clearConversation() }
            case "toggle": act { $0.togglePick(value) }
            case "group": if let task = DemoTask(rawValue: value) { act { $0.toggleGroup(task) } }
            case "confirm": act { $0.confirm() }
            case "cancel": act { $0.cancel() }
            case "back": act { $0.back() }
            case "home": act { $0.goHome() }
            case "undo": if let latest = session.state.history.first { act { $0.undoAll(receipt: latest.id) } }
            case "tab": if let tab = DemoTab(rawValue: value) { act { $0.select(tab) } }
            case "plan": act { $0.startReview(.plan) }
            case "clock": act { $0.openTab(.clock) }
            case "activity": act { $0.go(.activity) }
            case "use": act { $0.useApp(value) }
            case "add": if let minutes = Int(value) { act { $0.add(minutes: minutes) } }
            case "next": act { $0.jumpToNextCheck() }
            case "rule": act { $0.jump(toRule: value) }
            case "auto": act { $0.setAutomatic(value != "off") }
            case "pause": act { $0.setRuleActive(value, false) }
            case "resume": act { $0.setRuleActive(value, true) }
            case "edit": act { $0.edit(rule: value.isEmpty ? nil : value) }
            case "name": act { $0.updateDraft { $0.name = value } }
            case "every": if let minutes = Int(value) { act { $0.updateDraft { $0.every = minutes } } }
            case "idle": if let minutes = Int(value) { act { $0.updateDraft { $0.idle = minutes } } }
            case "task": if let task = DemoTask(rawValue: value) { act { $0.toggleDraftTask(task) } }
            case "apps": act { $0.chooseApps() }
            case "choose": act { $0.toggleChoice(value) }
            case "accept": act { $0.useChoices() }
            case "save": act { $0.saveDraft() }
            case "delete": act { $0.go(.remove) }; act { $0.removeDraft() }
            case "reset": act { $0.reset() }
            default: FileHandle.standardError.write(Data("\(Brand.name): unknown demo step “\(name)”.\n".utf8))
            }
        }
    }

    /// Waits for the answer that is on its way, if one is. This watches the
    /// conversation in memory; it doesn't ask the model anything.
    private func answerArrives() async {
        let deadline = ContinuousClock.now.advanced(by: Self.patience + .seconds(5))
        while session.pendingMessage != nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// A plain account of where the preview stands, for `--snapshot`. It says how
    /// many messages there are and which button each offers, never what was said.
    func describe() -> [String] {
        let state = session.state
        let modelLine: String = switch model {
        case .unchecked: "not checked yet"
        case .available: "available"
        case .unavailable(let reason): "unavailable (\(reason))"
        }
        var lines = [
            "demo clock: \(DemoText.weekday(state.now)) \(DemoText.clock(state.now)) automatic=\(state.isAutomatic)",
            "demo screens: " + session.stack.map(Self.name).joined(separator: " > "),
            "demo plan: ready=\(session.readyTaskCount) " + DemoTask.allCases.map {
                "\($0.rawValue)=\(session.readyAmount($0) ?? "-")"
            }.joined(separator: " "),
            "demo messages: \(session.messages.count) waiting=\(session.pendingMessage != nil)"
                + " draft=\(DemoText.count(question.count, "character"))",
            "demo model: \(modelLine)",
            "demo changed: " + (state.done.isEmpty ? "nothing" : state.done.keys.sorted().joined(separator: ",")),
        ]
        for message in session.messages.suffix(6) {
            let button = message.action.map { "“\($0.title)”" } ?? "none"
            lines.append("  message \(message.id): status=\(message.status) from=\(message.origin)"
                + " button=\(button) canRetry=\(message.canRetry)")
        }
        for rule in state.rules {
            lines.append("  rule \(rule.id) “\(rule.name)”: \(DemoText.describe(rule)) active=\(rule.isActive)"
                + " tasks=[\(rule.tasks.map(\.rawValue).joined(separator: ","))]"
                + " apps=[\(rule.apps.joined(separator: ","))]"
                + " next=\(state.nextRun(of: rule).map { DemoText.stamp($0, now: state.now) } ?? "never")")
        }
        for receipt in state.history.prefix(8) {
            lines.append("  receipt \(receipt.id) \(DemoText.clock(receipt.at)) “\(receipt.label)”:"
                + " changed=[\(receipt.ids.joined(separator: ","))]"
                + " skipped=[\(receipt.skips.map { "\($0.id): \($0.reason)" }.joined(separator: "; "))]"
                + " undone=[\(receipt.undone.joined(separator: ","))]")
        }
        return lines
    }

    private static func name(_ screen: DemoScreen) -> String {
        switch screen {
        case .home: "home"
        case .chat: "chat"
        case .review(let review):
            switch review.subject {
            case .plan: "review(plan: \(review.picks.joined(separator: ",")))"
            case .task(let task): "review(\(task.rawValue): \(review.picks.joined(separator: ",")))"
            }
        case .result(let id): "result(\(id))"
        case .detail(let id, let task): "detail(\(id), \(task.rawValue))"
        case .history: "history"
        case .schedules: "schedules"
        case .edit: "edit"
        case .chooseApps: "chooseApps"
        case .remove: "remove"
        case .clock: "clock"
        case .activity: "activity"
        case .restore(let id, let ids): "restore(\(id): \(ids.joined(separator: ",")))"
        case .reset: "reset"
        }
    }
}
