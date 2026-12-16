import Foundation

/// Where a button in the conversation leads. Showing a screen is all it can do:
/// nothing is ever carried out from the conversation, only from a review.
public enum AssistantAction: Equatable, Sendable {
    /// A review of one area. `picks` are the row ids to tick: `nil` ticks what
    /// the review itself suggests, and an empty list ticks nothing.
    case review(AutomationTask, picks: [String]?)
    case plan
    case history
    case automation
    case lastResult
}

public struct AssistantButton: Equatable, Sendable {
    public let title: String
    public let action: AssistantAction

    public init(_ title: String, _ action: AssistantAction) {
        self.title = title
        self.action = action
    }
}

public struct AssistantMessage: Identifiable, Equatable, Sendable {
    public enum Status: Sendable, Equatable { case answered, pending, cancelled }
    public enum Origin: Sendable, Equatable { case builtIn, onDeviceModel }

    public let id: Int
    public let question: String
    public internal(set) var answer: String
    public internal(set) var buttons: [AssistantButton]
    public internal(set) var status: Status
    public internal(set) var origin: Origin
    /// The second opinion wasn't available or failed, so asking again may help.
    public internal(set) var canRetry: Bool
}

/// What the conversation is told about the Mac when a request comes in: names
/// and one sentence of totals that the app worked out. No paths, no file names.
public struct AssistantFacts: Sendable {
    public struct App: Sendable, Equatable {
        public let id: String
        public let name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    /// The apps that may be asked to quit right now.
    public var apps: [App]
    /// What is ready to review, in a sentence, for "how much space can I get back?".
    public var summary: String
    public var hasOpenReview: Bool
    /// Something has been carried out, so there is a last run to show.
    public var hasRun: Bool

    public init(apps: [App] = [], summary: String = "", hasOpenReview: Bool = false, hasRun: Bool = false) {
        self.apps = apps
        self.summary = summary
        self.hasOpenReview = hasOpenReview
        self.hasRun = hasRun
    }
}

/// The conversation with the real tools behind it.
///
/// It reads a request with the same fixed rules as the sample conversation and
/// answers with words and buttons. The strongest thing an answer can do is open a
/// review with some rows ticked; the review's own button is the only thing that
/// acts. A second opinion from a language model can add a button and nothing more.
public struct AssistantChat: Equatable, Sendable {

    public enum AskResult: Equatable, Sendable {
        /// Nothing was typed.
        case ignored
        /// Answered on the spot. `opens` is a screen to show straight away.
        case answered(opens: AssistantAction?)
        /// No command matched. The answer is on hold while a second opinion is
        /// fetched; hand it to `resolve` when it arrives.
        case waiting(message: Int, epoch: Int)
    }

    public private(set) var messages: [AssistantMessage] = []
    /// Goes up each time the conversation starts over, so an answer that was
    /// asked for before can be told from one that is still wanted.
    public private(set) var epoch = 0
    private var nextID = 1

    public init() {}

    public static let noMatchAnswer = "I couldn’t match that request. Try “Clear caches”, “Sort Downloads”, "
        + "“Find duplicates” or “Quit unused apps”."

    /// The message still waiting for a second opinion, if there is one.
    public var pendingMessage: Int? { messages.last { $0.status == .pending }?.id }

    @discardableResult
    public mutating func ask(_ text: String, facts: AssistantFacts, canSuggest: Bool = false) -> AskResult {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return .ignored }
        // One request at a time: a new one takes the place of one still waiting.
        cancelPending()

        var answer = ""
        var buttons: [AssistantButton] = []
        var opens: AssistantAction?
        var waits = false
        let names = Self.exactNames(facts.apps)

        switch DemoCommands.intent(question, apps: AppNames(names), installers: true) {
        case .review(.plan, _):
            answer = "Here is everything that is ready. Nothing runs until you confirm it there."
            opens = .plan

        case .review(.task(.apps), let ids?):
            let chosen = facts.apps.filter { ids.contains($0.id) }.map(\.name)
            answer = "\(Self.list(chosen)) \(chosen.count == 1 ? "is" : "are") ticked in the review. "
                + "Nothing quits until you confirm it there."
            opens = .review(.unusedApps, picks: ids)

        case .review(.task(.apps), nil):
            answer = "Here are the apps that are open. Any you haven’t used for a while are ticked."
            opens = .review(.unusedApps, picks: nil)

        case .review(.task(let task), _):
            answer = "Here is what I found. Nothing changes until you confirm it there."
            opens = .review(Self.area(task), picks: nil)

        case .installers:
            answer = "Here are the installers whose app is already installed. Nothing is trashed until you confirm it there."
            opens = .review(.installers, picks: nil)

        case .space:
            answer = facts.summary
            buttons = [AssistantButton("Review Plan", .plan)]

        case .schedules:
            answer = "Schedules, and the tasks that may run on their own, are set up under Automation."
            buttons = [AssistantButton("Open Automation", .automation)]

        case .history:
            answer = "Every run is listed in History."
            buttons = [AssistantButton("Open History", .history)]

        case .undo:
            if facts.hasRun {
                answer = "The last run is where to undo from. Sorted files can be put back and quit apps "
                    + "reopened. Cleared caches can’t be brought back, and trashed files wait in the Trash."
                buttons = [AssistantButton("Show Last Run", .lastResult)]
            } else {
                answer = "Nothing has been run yet, so there is nothing to undo."
            }

        case .help:
            answer = "I can clear caches, sort Downloads, find duplicates, remove used installers and quit "
                + "apps you name. Each one opens as a review first."

        case .unknown(.negated):
            answer = "I won’t guess from a “don’t”, so nothing is ticked. "
                + "Tell me what you do want to review, like “Clear caches”."

        case .unknown(.unknownTarget):
            (answer, buttons) = Self.clarify(question, facts: facts, names: names)

        case .unknown(.tooLong):
            answer = "That’s more than I can take in at once. Try a short request like “Clear caches”."

        case .unknown(.empty), .unknown(.noPattern):
            if DemoCommands.isAffirmation(question) {
                answer = "I can’t confirm anything from here. "
                    + (facts.hasOpenReview
                        ? "Your review is still open: use its button."
                        : "Open a review and use its button.")
            } else if canSuggest {
                waits = true
            } else {
                answer = Self.noMatchAnswer
            }
        }

        let message = AssistantMessage(
            id: nextID, question: question, answer: answer, buttons: buttons,
            status: waits ? .pending : .answered, origin: .builtIn, canRetry: false)
        nextID += 1
        messages.append(message)
        return waits ? .waiting(message: message.id, epoch: epoch) : .answered(opens: opens)
    }

    /// Finishes an answer that was on hold. `suggestion` is the second opinion, or
    /// `nil` if there wasn't one (`failure` says why, in words for the person).
    ///
    /// Returns `false`, changing nothing, if the answer is no longer wanted: the
    /// request was canceled, or the conversation has started over since. Whatever
    /// arrives, the most it does is add words and one button to the message that
    /// was waiting. It opens no screen, and a suggestion to quit apps leads to a
    /// review with nothing ticked.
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
            message.answer = "I’m not sure which job you mean. "
                + "Try “Clear caches”, “Sort Downloads” or “Find duplicates”."
        case .apps:
            message.origin = .onDeviceModel
            message.answer = "It sounds like you want to quit apps. I haven’t ticked any: "
                + "choose them yourself in the review."
            message.buttons = [AssistantButton("Choose Apps", .review(.unusedApps, picks: []))]
        case .caches:
            message.origin = .onDeviceModel
            message.answer = "It sounds like you want to clear caches. The review shows what is there."
            message.buttons = [AssistantButton("Review Caches", .review(.caches, picks: nil))]
        case .downloads:
            message.origin = .onDeviceModel
            message.answer = "It sounds like you want to sort Downloads. The review shows what would move."
            message.buttons = [AssistantButton("Review Downloads", .review(.organize, picks: nil))]
        case .duplicates:
            message.origin = .onDeviceModel
            message.answer = "It sounds like you want to find duplicates. The review shows each set."
            message.buttons = [AssistantButton("Review Duplicates", .review(.duplicates, picks: nil))]
        case .schedules:
            message.origin = .onDeviceModel
            message.answer = "It sounds like you want something to happen on a schedule. That is set up under Automation."
            message.buttons = [AssistantButton("Open Automation", .automation)]
        }
        messages[index] = message
        return true
    }

    /// Stops waiting for a second opinion. The request stays in the conversation,
    /// marked as stopped.
    public mutating func cancelPending() {
        for index in messages.indices where messages[index].status == .pending {
            messages[index].status = .cancelled
            messages[index].answer = "Stopped. " + Self.noMatchAnswer
            messages[index].canRetry = true
        }
    }

    /// Starts the conversation over. Anything still on its way belongs to the old
    /// one and will be turned away.
    public mutating func clear() {
        messages = []
        epoch += 1
    }

    // MARK: Reading names

    /// Lower-cased name to id, leaving out any name two open apps share: a name
    /// that could mean either one is not a name to act on.
    static func exactNames(_ apps: [AssistantFacts.App]) -> [String: String] {
        var names: [String: String] = [:]
        var shared: Set<String> = []
        for app in apps {
            let key = app.name.lowercased()
            if names[key] != nil { shared.insert(key) }
            names[key] = app.id
        }
        for key in shared { names[key] = nil }
        return names
    }

    /// A request to quit apps where some name isn't an open app's full name.
    /// Nothing is ticked. If every name points at exactly one open app, the
    /// answer asks whether those were meant and offers a button that says so in
    /// full; otherwise it lists what is open.
    private static func clarify(
        _ question: String, facts: AssistantFacts, names: [String: String]
    ) -> (String, [AssistantButton]) {
        var meant: [AssistantFacts.App] = []
        var isClear = true
        for part in DemoCommands.quitNames(in: question) ?? [] {
            let exact = names[part].flatMap { id in facts.apps.first { $0.id == id } }
            let near = facts.apps.filter { contains(words(of: $0.name), run: words(of: part)) }
            if let app = exact ?? (near.count == 1 ? near.first : nil) {
                if !meant.contains(app) { meant.append(app) }
            } else {
                isClear = false
            }
        }
        if isClear, !meant.isEmpty {
            let named = list(meant.map(\.name))
            let title = meant.count == 1 ? "Review \(meant[0].name)" : "Review These \(meant.count) Apps"
            return (
                "I only go by an app’s full name, so nothing is ticked yet. Did you mean \(named)?",
                [AssistantButton(title, .review(.unusedApps, picks: meant.map(\.id)))])
        }
        let open = facts.apps.map(\.name)
        let listed = open.isEmpty
            ? "No apps that can be quit are open."
            : "Open now: \(list(Array(open.prefix(8))))\(open.count > 8 ? " and others" : "")."
        return (
            "I couldn’t match every name in that request, so nothing is ticked. \(listed)",
            open.isEmpty ? [] : [AssistantButton("Choose Apps", .review(.unusedApps, picks: []))])
    }

    private static func words(of text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func contains(_ words: [String], run: [String]) -> Bool {
        guard !run.isEmpty, run.count <= words.count else { return false }
        return (0...(words.count - run.count)).contains { Array(words[$0..<($0 + run.count)]) == run }
    }

    private static func area(_ task: DemoTask) -> AutomationTask {
        switch task {
        case .cache: .caches
        case .downloads: .organize
        case .duplicates: .duplicates
        case .apps: .unusedApps
        }
    }

    static func list(_ names: [String]) -> String {
        names.formatted(.list(type: .and))
    }
}

/// What the one-line request box may hold.
public enum RequestText {
    /// The longest request the box keeps.
    public static let limit = 200

    /// The text as the box should hold it: line breaks become spaces, and it is
    /// cut at the limit. A paste or a dictation tool can bring a line break into
    /// a box that shows one line; left in, whatever follows it would be in the
    /// box but out of sight.
    public static func oneLine(_ text: String) -> String {
        var result = text
        if result.contains(where: \.isNewline) {
            result = result
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }
        return result.count > limit ? String(result.prefix(limit)) : result
    }
}
