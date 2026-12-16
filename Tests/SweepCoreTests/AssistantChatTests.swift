import Foundation
import Testing
@testable import SweepCore

/// The conversation over the real tools: what a typed request may and may not do.
@Suite("Assistant chat")
struct AssistantChatTests {

    let facts = AssistantFacts(
        apps: [
            .init(id: "101", name: "Google Chrome"),
            .init(id: "102", name: "Slack"),
            .init(id: "103", name: "Notes"),
            .init(id: "104", name: "Preview"),
            .init(id: "105", name: "Preview"),          // two windows' worth of the same name
        ],
        summary: "3.2 GB of caches and 24 downloads are ready.")

    private func ask(_ text: String, canSuggest: Bool = false, facts: AssistantFacts? = nil)
        -> (AssistantChat, AssistantChat.AskResult)
    {
        var chat = AssistantChat()
        let result = chat.ask(text, facts: facts ?? self.facts, canSuggest: canSuggest)
        return (chat, result)
    }

    // MARK: Commands

    @Test func aCommandOpensItsReview() {
        #expect(ask("Clear caches").1 == .answered(opens: .review(.caches, picks: nil)))
        #expect(ask("sort downloads please").1 == .answered(opens: .review(.organize, picks: nil)))
        #expect(ask("Find duplicates").1 == .answered(opens: .review(.duplicates, picks: nil)))
        #expect(ask("remove old installers").1 == .answered(opens: .review(.installers, picks: nil)))
        #expect(ask("quit unused apps").1 == .answered(opens: .review(.unusedApps, picks: nil)))
        #expect(ask("Hey \(Brand.name), clean up my mac").1 == .answered(opens: .plan))
    }

    @Test func appsNamedInFullAreTickedInTheReview() {
        let (chat, result) = ask("Quit Google Chrome and Slack")
        #expect(result == .answered(opens: .review(.unusedApps, picks: ["101", "102"])))
        #expect(chat.messages.last?.answer.contains("Google Chrome and Slack are ticked") == true)
        #expect(chat.messages.last?.answer.contains("Nothing quits until you confirm") == true)
    }

    @Test func aPartOfANameTicksNothingAndAsks() {
        let (chat, result) = ask("Quit Chrome and Slack")
        #expect(result == .answered(opens: nil))                         // no screen opens
        let message = chat.messages.last
        #expect(message?.answer.contains("Did you mean Google Chrome and Slack?") == true)
        #expect(message?.buttons == [
            AssistantButton("Review These 2 Apps", .review(.unusedApps, picks: ["101", "102"])),
        ])
    }

    @Test func aNameThatIsNotOpenIsTurnedDownWhole() {
        let (chat, result) = ask("Quit Slack and Zoom")
        #expect(result == .answered(opens: nil))
        let message = chat.messages.last
        #expect(message?.answer.contains("nothing is ticked") == true)
        #expect(message?.buttons == [AssistantButton("Choose Apps", .review(.unusedApps, picks: []))])
    }

    @Test func aNameTwoOpenAppsShareIsNotActedOn() {
        let (chat, result) = ask("Quit Preview")
        #expect(result == .answered(opens: nil))
        #expect(chat.messages.last?.buttons == [AssistantButton("Choose Apps", .review(.unusedApps, picks: []))])
    }

    @Test func aRequestAboutWhatNotToDoTicksNothing() {
        for text in ["Don't quit Slack", "Quit everything except Slack", "clear caches but keep logs"] {
            let (chat, result) = ask(text)
            #expect(result == .answered(opens: nil))
            #expect(chat.messages.last?.buttons.isEmpty == true)
        }
    }

    @Test func agreeingInWordsConfirmsNothing() {
        var open = facts
        open.hasOpenReview = true
        for word in ["yes", "OK", "go ahead", "do it"] {
            let (chat, result) = ask(word, canSuggest: true, facts: open)
            #expect(result == .answered(opens: nil))                     // not even passed to the model
            #expect(chat.messages.last?.answer.contains("use its button") == true)
            #expect(chat.messages.last?.buttons.isEmpty == true)
        }
    }

    @Test func questionsAreAnsweredFromWhatTheAppMeasured() {
        let (chat, result) = ask("How much space can I free?")
        #expect(result == .answered(opens: nil))
        #expect(chat.messages.last?.answer == facts.summary)
        #expect(chat.messages.last?.buttons == [AssistantButton("Review Plan", .plan)])

        #expect(ask("undo").0.messages.last?.buttons.isEmpty == true)    // nothing has run yet
        var ran = facts
        ran.hasRun = true
        #expect(ask("undo", facts: ran).0.messages.last?.buttons == [AssistantButton("Show Last Run", .lastResult)])
        #expect(ask("every day at 6pm clear caches").0.messages.last?.buttons
            == [AssistantButton("Open Automation", .automation)])
    }

    // MARK: A second opinion

    @Test func anUnmatchedRequestWaitsOnlyWhenAModelCanBeAsked() {
        #expect(ask("my mac feels sluggish").0.messages.last?.answer == AssistantChat.noMatchAnswer)
        let (chat, result) = ask("my mac feels sluggish", canSuggest: true)
        #expect(result == .waiting(message: 1, epoch: 0))
        #expect(chat.pendingMessage == 1)
    }

    @Test func aSecondOpinionAddsAButtonAndOpensNothing() {
        var (chat, _) = ask("my mac feels sluggish", canSuggest: true)
        let took1 = chat.resolve(message: 1, epoch: 0, suggestion: .apps)
        #expect(took1)
        let message = chat.messages.last
        #expect(message?.origin == .onDeviceModel)
        // Apps suggested by a model arrive with nothing ticked.
        #expect(message?.buttons == [AssistantButton("Choose Apps", .review(.unusedApps, picks: []))])
        #expect(chat.pendingMessage == nil)
    }

    @Test func aLateOrUnwantedAnswerChangesNothing() {
        var (chat, _) = ask("my mac feels sluggish", canSuggest: true)
        chat.cancelPending()
        let stopped = chat
        let took2 = chat.resolve(message: 1, epoch: 0, suggestion: .caches)
        #expect(!took2)
        #expect(chat == stopped)
        #expect(chat.messages.last?.canRetry == true)

        var (other, _) = ask("my mac feels sluggish", canSuggest: true)
        other.clear()
        let took3 = other.resolve(message: 1, epoch: 0, suggestion: .caches)
        #expect(!took3)
        #expect(other.messages.isEmpty)

        // A new request takes the place of one still waiting.
        var (third, _) = ask("my mac feels sluggish", canSuggest: true)
        third.ask("clear caches", facts: facts)
        #expect(third.messages.first?.status == .cancelled)
        let took4 = third.resolve(message: 1, epoch: 0, suggestion: .duplicates)
        #expect(!took4)
    }

    @Test func aFailedSecondOpinionFallsBackAndOffersToAskAgain() {
        var (chat, _) = ask("my mac feels sluggish", canSuggest: true)
        let took5 = chat.resolve(message: 1, epoch: 0, suggestion: nil, failure: "The model is busy.")
        #expect(took5)
        #expect(chat.messages.last?.answer == "The model is busy. " + AssistantChat.noMatchAnswer)
        #expect(chat.messages.last?.canRetry == true)
        #expect(chat.messages.last?.buttons.isEmpty == true)
    }

    @Test func theRequestBoxHoldsOneLine() {
        #expect(RequestText.oneLine("Clear caches") == "Clear caches")
        // A pasted or dictated line break would hide what follows it.
        #expect(RequestText.oneLine("\nQuit Dummy Player and Zoom") == "Quit Dummy Player and Zoom")
        #expect(RequestText.oneLine("Quit Chrome\r\n  and Slack \n") == "Quit Chrome and Slack")
        #expect(RequestText.oneLine("\n\n") == "")
        #expect(RequestText.oneLine(String(repeating: "a", count: 500)).count == RequestText.limit)
        // Spaces someone is still typing are left alone.
        #expect(RequestText.oneLine("Sort ") == "Sort ")
    }
}
