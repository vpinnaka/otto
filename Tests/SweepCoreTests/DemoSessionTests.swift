import Foundation
import Testing
@testable import SweepCore

/// The path a person takes through the "Ask Otto" preview: ask, review, then
/// cancel or confirm, and undo. Every step here calls the same method the
/// matching button calls, so this is the regression check for the review path.
///
///     Scripts/test.sh --filter DemoSession
@Suite("Demo session")
struct DemoSessionTests {

    // MARK: The path the hand-off asks for

    @Test func askingToQuitTwoAppsOpensAReviewOfExactlyThoseTwo() {
        var session = DemoSession()
        #expect(session.ask("Quit Chrome and Slack") == .answered)

        #expect(session.top == .review(DemoReview(subject: .task(.apps), picks: ["chrome", "slack"])))
        #expect(session.messages.last?.answer == "I can quit Google Chrome and Slack to free 2.4 GB of memory.")
        #expect(session.messages.last?.action?.title == "Review apps")
        // Asking changed nothing; it only opened a screen.
        #expect(session.state == DemoState.fresh())
    }

    @Test func cancellingChangesNothing() {
        var session = DemoSession()
        session.ask("Quit Chrome and Slack")
        let before = session.state
        session.cancel()

        #expect(session.state == before)
        #expect(session.state == DemoState.fresh())
        #expect(session.state.history.isEmpty)
        #expect(session.top == .chat)
    }

    @Test func confirmingActsOnlyOnWhatIsStillTicked() throws {
        var session = DemoSession()
        session.ask("Quit Chrome and Slack")
        session.togglePick("slack")
        #expect(session.top == .review(DemoReview(subject: .task(.apps), picks: ["chrome"])))

        let receiptRun = session.confirm()
        let receipt = try #require(receiptRun)
        #expect(receipt.ids == ["chrome"])
        #expect(receipt.label == "Quit apps")
        #expect(session.state.blocked("chrome") == "Already closed")
        #expect(session.state.blocked("slack") == nil)
        // Nothing else in the pretend world moved.
        var expected = DemoState.fresh()
        expected.execute(["chrome"], label: "Quit apps")
        #expect(session.state == expected)
        // Both surfaces draw the same stack, so both now show this receipt.
        #expect(session.top == .result(receipt.id))
        #expect(session.state.history.map(\.id) == [receipt.id])
        #expect(session.headline(for: receipt) == "Simulation complete.")
    }

    @Test func undoPutsBackOnlyThatChange() throws {
        var session = DemoSession()
        session.ask("Clear browser cache")
        let cachesRun = session.confirm()
        let caches = try #require(cachesRun)
        session.ask("Quit Chrome and Slack")
        session.togglePick("slack")
        let appsRun = session.confirm()
        let apps = try #require(appsRun)

        session.undoAll(receipt: apps.id)
        #expect(session.state.blocked("chrome") == nil)
        #expect(session.state.blocked("browser") == "Already cleared")
        #expect(session.state.remaining(try #require(session.state.receipt(caches.id))) == ["browser"])
        let after = try #require(session.state.receipt(apps.id))
        #expect(after.undone == ["chrome"])
        #expect(session.headline(for: after) == "Changes undone.")
        // A second undo finds nothing left to put back.
        session.undoAll(receipt: apps.id)
        #expect(session.notice == "Already undone.")
    }

    // MARK: Requests that must not be acted on

    @Test func aNameThatIsntInTheCatalogStopsTheWholeRequest() {
        for request in ["Quit Chrome and Zoom", "Quit Chrome Beta", "close Chrome and delete Downloads"] {
            var session = DemoSession()
            #expect(session.ask(request) == .answered, "\(request)")
            // No review opened, so there is nothing to confirm: not even for Chrome.
            #expect(session.top == .chat, "\(request)")
            #expect(!session.stack.contains { $0.isReview }, "\(request)")
            #expect(session.messages.last?.action == nil, "\(request)")
            #expect(session.messages.last?.answer.contains("Which did you mean?") == true, "\(request)")
            #expect(session.confirm() == nil, "\(request)")
            #expect(session.state == DemoState.fresh(), "\(request)")
        }
    }

    @Test func aRequestNotToDoSomethingAsksInstead() {
        for request in ["Don’t quit Slack", "Don't quit Slack", "quit Slack except Chrome", "do not clear caches"] {
            var session = DemoSession()
            session.ask(request)
            #expect(session.top == .chat, "\(request)")
            #expect(session.messages.last?.action == nil, "\(request)")
            #expect(session.messages.last?.answer.contains("nothing is selected") == true, "\(request)")
            #expect(session.state == DemoState.fresh(), "\(request)")
        }
    }

    /// Neither of these may reach a language model, with or without one to hand.
    @Test func turnedDownRequestsAreNeverPassedOn() {
        for request in ["Quit Chrome and Zoom", "Don’t quit Slack", "yes", String(repeating: "x", count: 600)] {
            var session = DemoSession()
            #expect(session.ask(request, canSuggest: true) == .answered, "\(request)")
            #expect(session.pendingMessage == nil, "\(request)")
        }
    }

    @Test func typingYesDoesNotConfirmAnOpenReview() {
        var session = DemoSession()
        session.ask("Quit Chrome and Slack")
        session.back()                       // to the chat, with the review's button still offered
        let before = session.state
        for word in ["yes", "OK", "go ahead", "confirm"] {
            #expect(session.ask(word, canSuggest: true) == .answered)
            #expect(session.messages.last?.answer.hasPrefix("I can’t confirm anything from here.") == true)
        }
        #expect(session.state == before)
        #expect(session.state.history.isEmpty)
    }

    @Test func protectedAppsStayOpenEvenWhenNamed() throws {
        var session = DemoSession()
        session.ask("Quit Pages and Music")
        #expect(session.top == .chat)
        #expect(session.messages.last?.answer
            == "No matching items are ready. Pages · Unsaved work. Music · Playing audio.")

        session.ask("Quit Chrome, Pages and Music")
        #expect(session.top == .review(DemoReview(subject: .task(.apps), picks: ["chrome"])))
        session.togglePick("pages")          // a locked row: ticking it does nothing
        session.togglePick("music")
        #expect(session.top == .review(DemoReview(subject: .task(.apps), picks: ["chrome"])))
        let confirmed = session.confirm()
        #expect(confirmed?.ids == ["chrome"])
        #expect(session.state.done["pages"] == nil)
        #expect(session.state.done["music"] == nil)
    }

    // MARK: A second opinion

    @Test func aSuggestionOnlyAddsAnAnswerAndAButton() throws {
        var session = DemoSession()
        guard case .waiting(let message, let epoch) = session.ask("shut the browsers please", canSuggest: true) else {
            Issue.record("should wait for a second opinion")
            return
        }
        let stack = session.stack
        let accepted = session.resolve(message: message, epoch: epoch, suggestion: .apps)
        #expect(accepted)

        // Nothing opened and nothing changed.
        #expect(session.stack == stack)
        #expect(session.state == DemoState.fresh())
        let answer = try #require(session.messages.last)
        #expect(answer.origin == .onDeviceModel)
        #expect(answer.action == .review(.task(.apps), ids: []))

        // Its button opens the review with nothing ticked: never "quit them all".
        session.perform(try #require(answer.action))
        #expect(session.top == .review(DemoReview(subject: .task(.apps), picks: [])))
        #expect(session.confirm() == nil)
        #expect(session.state == DemoState.fresh())
    }

    @Test func withoutASecondOpinionTheBuiltInAnswerStands() throws {
        var session = DemoSession()
        #expect(session.ask("make my Mac faster") == .answered)
        #expect(session.messages.last?.answer == DemoSession.noMatchAnswer)

        guard case .waiting(let message, let epoch) = session.ask("make my Mac faster", canSuggest: true) else {
            Issue.record("should wait")
            return
        }
        let accepted = session.resolve(
            message: message, epoch: epoch, suggestion: nil, failure: "Apple’s model isn’t ready.")
        #expect(accepted)
        let answer = try #require(session.messages.last)
        #expect(answer.answer == "Apple’s model isn’t ready. " + DemoSession.noMatchAnswer)
        #expect(answer.canRetry)
        #expect(answer.origin == .builtIn)
        // The exact commands still work afterwards.
        session.ask("Sort Downloads")
        #expect(session.top == .review(DemoReview(
            subject: .task(.downloads), picks: ["images", "documents", "installers"])))
    }

    @Test func aLateAnswerIsDropped() {
        // Canceled by the person.
        var session = DemoSession()
        guard case .waiting(let message, let epoch) = session.ask("tidy things up a bit", canSuggest: true) else {
            Issue.record("should wait")
            return
        }
        #expect(session.cancelPending() == [message])
        var before = session
        var accepted = session.resolve(message: message, epoch: epoch, suggestion: .caches)
        #expect(!accepted)
        #expect(session == before)

        // Overtaken by a newer request.
        guard case .waiting(let second, let secondEpoch) = session.ask("free up my laptop", canSuggest: true) else {
            Issue.record("should wait")
            return
        }
        session.ask("Clear caches")
        before = session
        accepted = session.resolve(message: second, epoch: secondEpoch, suggestion: .apps)
        #expect(!accepted)
        #expect(session == before)

        // The demo was reset while the answer was on its way.
        var third = DemoSession()
        guard case .waiting(let waiting, let old) = third.ask("what should I do", canSuggest: true) else {
            Issue.record("should wait")
            return
        }
        third.reset()
        before = third
        accepted = third.resolve(message: waiting, epoch: old, suggestion: .apps)
        #expect(!accepted)
        #expect(third == before)
        #expect(third.state == DemoState.fresh())
        #expect(third.messages.isEmpty)
    }

    // MARK: The other commands

    @Test func theOverviewOffersAPlanWithoutBeingAsked() {
        let session = DemoSession()
        #expect(session.planHeadline == "Your cleanup plan")
        #expect(session.planLead == "I can clear 3.2 GB of cache, sort 24 downloads, and quit 2 idle apps.")
        #expect(session.readyAmount(.cache) == "3.2 GB")
        #expect(session.readyAmount(.downloads) == "24 files")
        #expect(session.readyAmount(.duplicates) == "3 copies")
        #expect(session.readyAmount(.apps) == "2 apps")
        // The three duplicate copies are not part of the plan.
        #expect(session.defaultIDs(.plan) == ["app", "browser", "images", "documents", "installers", "chrome", "slack"])
        #expect(session.readyTaskCount == 3)
    }

    @Test func eachCommandOpensItsOwnReview() throws {
        var session = DemoSession()
        session.ask("Sort Downloads")
        #expect(session.top == .review(DemoReview(
            subject: .task(.downloads), picks: ["images", "documents", "installers"])))
        session.cancel()
        session.ask("Clear caches")
        #expect(session.top == .review(DemoReview(subject: .task(.cache), picks: ["app", "browser"])))
        session.cancel()
        session.ask("Find duplicates")
        let review = DemoReview(subject: .task(.duplicates), picks: ["surf", "hike", "itinerary"])
        #expect(session.top == .review(review))
        #expect(session.confirmTitle(for: review) == "Simulate trashing 3 copies")
        // What goes is the spare copy; each original stays where it is.
        for item in DemoCatalog.items(of: .duplicates) {
            #expect(session.note(for: item) == "Keep \(item.note)")
            #expect(try #require(item.extraPath) != item.note)
        }
        #expect(session.state == DemoState.fresh())
    }

    @Test func undoFromChatAsksFirst() throws {
        var session = DemoSession()
        session.ask("undo")
        #expect(session.messages.last?.answer == "I couldn’t find a matching change to undo.")

        session.ask("Quit Chrome and Slack")
        let receiptRun = session.confirm()
        let receipt = try #require(receiptRun)
        session.ask("Reopen Chrome")
        let action = try #require(session.messages.last?.action)
        #expect(action == .restore(receipt: receipt.id, ids: ["chrome"]))
        #expect(session.state.done["chrome"] == receipt.id)        // still closed: only offered

        session.perform(action)
        #expect(session.top == .restore(receipt: receipt.id, ids: ["chrome"]))
        session.confirmRestore()
        #expect(session.state.done["chrome"] == nil)
        #expect(session.state.done["slack"] == receipt.id)
        #expect(session.top == .result(receipt.id))
    }

    // MARK: Schedules and the pretend clock

    @Test func theIdleRuleRunsAtTenAndLeavesTheRestAlone() throws {
        var session = DemoSession()
        let rule = try #require(session.state.rules.first { $0.id == "idle" })
        #expect(rule.every == 30)
        #expect(rule.idle == 60)
        #expect(rule.apps == ["chrome", "slack"])
        #expect(session.nextCheck == 600)

        // Let the rule look at every app, to see what it leaves alone.
        session.edit(rule: "idle")
        session.chooseApps()
        for id in ["safari", "pages", "music"] { session.toggleChoice(id) }
        session.useChoices()
        let saved = session.saveDraft()
        #expect(saved)
        #expect(session.notice == "Schedule saved · 10:00 AM")

        session.jumpToNextCheck()
        #expect(DemoText.clock(session.state.now) == "10:00 AM")
        let receipt = try #require(session.state.history.first)
        #expect(session.top == .result(receipt.id))
        #expect(receipt.label == "Quit idle apps")
        #expect(receipt.ids == ["chrome", "slack"])
        #expect(receipt.skips == [
            DemoSkip(id: "safari", reason: "Idle less than 60 min"),
            DemoSkip(id: "pages", reason: "Unsaved work"),
            DemoSkip(id: "music", reason: "Playing audio"),
        ])
    }

    @Test func onlyTheChosenAppsAreEverQuit() throws {
        var session = DemoSession()
        session.edit(rule: "idle")
        session.chooseApps()
        session.toggleChoice("slack")                     // Chrome only
        session.useChoices()
        session.updateDraft { $0.idle = 30 }
        let saved = session.saveDraft()
        #expect(saved)

        session.jumpToNextCheck()
        let receipt = try #require(session.state.history.first)
        #expect(receipt.ids == ["chrome"])
        #expect(receipt.skips.isEmpty)
        #expect(session.state.done["slack"] == nil)
    }

    @Test func aPausedScheduleDoesNotRunAndAResumedOneDoes() throws {
        var session = DemoSession()
        session.setRuleActive("idle", false)
        session.add(minutes: 60)                          // past 10:00 and 10:30
        #expect(session.state.history.isEmpty)
        #expect(session.state.done.isEmpty)

        session.setRuleActive("idle", true)
        session.jumpToNextCheck()
        #expect(session.state.history.first?.ids == ["chrome", "slack"])

        // The master switch pauses everything.
        var paused = DemoSession()
        paused.setAutomatic(false)
        paused.add(minutes: 1440)
        #expect(paused.state.history.isEmpty)
        #expect(paused.nextCheck == nil)
    }

    @Test func schedulesCanBeAddedEditedAndDeleted() throws {
        var session = DemoSession()
        session.openTab(.schedules)
        session.edit(rule: nil)
        #expect(session.top == .edit)
        session.toggleDraftTask(.cache)                   // now no task at all
        #expect(session.draftProblem == "Choose at least one cleanup task.")
        var saved = session.saveDraft()
        #expect(!saved)
        session.toggleDraftTask(.apps)
        #expect(session.draftProblem == "Choose at least one app \(Brand.name) can quit.")
        saved = session.saveDraft()                       // sends you to choose the apps
        #expect(!saved)
        #expect(session.top == .chooseApps)
        session.toggleChoice("zoom")                      // not an app in the catalog: ignored
        session.toggleChoice("safari")
        session.useChoices()
        session.updateDraft {
            $0.every = 15
            $0.idle = 15
            $0.name = "  "
        }
        saved = session.saveDraft()
        #expect(saved)
        let added = try #require(session.state.rules.last)
        #expect(added.name == "Quit idle apps")
        #expect(added.apps == ["safari"])
        #expect(session.top == .schedules)
        #expect(session.state.rules.count == 3)

        session.edit(rule: added.id)
        session.updateDraft {
            $0.name = "Afternoon"
            $0.every = 7                                  // not an interval that exists
        }
        saved = session.saveDraft()
        #expect(saved)
        #expect(session.state.rules.last?.name == "Afternoon")
        #expect(session.state.rules.last?.every == 15)

        session.edit(rule: added.id)
        session.go(.remove)
        session.removeDraft()
        #expect(session.state.rules.map(\.id) == ["idle", "daily"])
        #expect(session.top == .schedules)
        #expect(session.draft == nil)
        // Nothing ran through any of that.
        #expect(session.state.history.isEmpty)
    }

    @Test func theDailyRunAtSixCoversCachesAndDownloadsOnly() throws {
        var session = DemoSession()
        session.jump(toRule: "daily")
        #expect(DemoText.clock(session.state.now) == "6:00 PM")
        let daily = try #require(session.state.history.first { $0.label == "Daily cleanup" })
        #expect(daily.ids == ["app", "browser", "images", "documents", "installers"])
        #expect(session.top == .result(daily.id))
        // No schedule removes duplicates, so all three copies are still there.
        #expect(!session.state.rules.contains { $0.tasks.contains(.duplicates) })
        #expect(session.available(.duplicates) == ["surf", "hike", "itinerary"])
        #expect(session.notice == "2 runs in History · Showing the latest")
    }

    @Test func resettingStartsOver() {
        var session = DemoSession()
        session.ask("Quit Chrome and Slack")
        session.confirm()
        session.add(minutes: 600)
        let epoch = session.epoch
        session.reset()
        #expect(session.state == DemoState.fresh())
        #expect(session.messages.isEmpty)
        #expect(session.stack == [.home])
        #expect(session.epoch == epoch + 1)
        #expect(session.notice == "Demo reset · Monday, 9:41 AM")
    }

    @Test func ticksFollowTheState() throws {
        // A plan is open with Chrome and Slack ticked; then the clock closes them.
        var session = DemoSession()
        session.startReview(.plan)
        guard case .review(let before) = session.top else {
            Issue.record("a review should be open")
            return
        }
        #expect(before.picks.contains("chrome"))
        session.toggleGroup(.apps)
        session.toggleGroup(.duplicates)
        guard case .review(let edited) = session.top else { return }
        #expect(!edited.picks.contains("chrome"))
        #expect(edited.picks.contains("surf"))
        #expect(session.confirmTitle(for: edited) == "Simulate 3 tasks")
    }
}
