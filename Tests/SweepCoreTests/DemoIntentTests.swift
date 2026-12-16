import Foundation
import Testing
@testable import SweepCore

/// The built-in commands of the "Ask Otto" preview.
///
/// The first tests are the checks that came with the prototype
/// (`Reference/intent-check.cjs` in the Tidy handoff), written out again one for
/// one. The table at the bottom was produced by running each phrase through the
/// prototype's own parser, so any drift in the Swift port shows up as a failure.
@Suite("Demo commands")
struct DemoIntentTests {

    /// The prototype's result for a request, written the way its checks print it:
    /// kind, then the task, then the names.
    static func describe(_ intent: DemoIntent) -> String {
        func names(_ ids: [String]?) -> String { ids.map { " " + $0.joined(separator: ",") } ?? "" }
        switch intent {
        case .review(.plan, let ids): return "review plan" + names(ids)
        case .review(.task(let task), let ids): return "review \(task.rawValue)" + names(ids)
        case .undo(nil, _): return "undo"
        case .undo(let task?, let ids): return "undo \(task.rawValue)" + names(ids)
        case .schedules: return "schedules"
        case .history: return "history"
        case .installers: return "installers"
        case .help: return "help"
        case .space: return "space"
        case .unknown: return "unknown"
        }
    }

    @Test func namedAppsAreReadInTheOrderGiven() {
        #expect(DemoCommands.intent("Quit Slack and Chrome") == .review(.task(.apps), ids: ["slack", "chrome"]))
        #expect(DemoCommands.intent("Could you close Safari, Pages & Apple Music please?")
            == .review(.task(.apps), ids: ["safari", "pages", "music"]))
        #expect(DemoCommands.intent("close all unused applications") == .review(.task(.apps), ids: nil))
    }

    @Test func fileTasksAreRecognised() {
        #expect(DemoCommands.intent("clear browser cache") == .review(.task(.cache), ids: ["browser"]))
        #expect(DemoCommands.intent("clear my app cache") == .review(.task(.cache), ids: ["app"]))
        #expect(DemoCommands.intent("sort downloads") == .review(.task(.downloads), ids: nil))
        #expect(DemoCommands.intent("remove duplicates") == .review(.task(.duplicates), ids: nil))
        #expect(DemoCommands.intent("clean up now") == .review(.plan, ids: nil))
    }

    @Test func undoingIsRecognised() {
        #expect(DemoCommands.intent("undo") == .undo(nil, ids: nil))
        #expect(DemoCommands.intent("restore duplicates") == .undo(.duplicates, ids: nil))
        #expect(DemoCommands.intent("reopen Google Chrome") == .undo(.apps, ids: ["chrome"]))
    }

    @Test func questionsOpenTheRightPlace() {
        for request in ["show schedules", "schedule a cleanup", "quit Slack every 30 minutes", "sort downloads daily"] {
            #expect(DemoCommands.intent(request) == .schedules, "\(request)")
        }
        #expect(DemoCommands.intent("show history") == .history)
        #expect(DemoCommands.intent("how much space can I free?") == .space)
        #expect(DemoCommands.intent("help") == .help)
    }

    /// Nothing is ever matched in part: one unknown name, a leftover word or a
    /// "don't" turns the whole request down.
    @Test func anythingElseIsTurnedDownWhole() {
        let requests: [String?] = [
            nil, "", "close Zoom", "quit Chrome and Zoom", "quit Chrome Beta", "restore Zoom", "reopen",
            "undoquit Chrome", "quit Slack except Chrome", "don’t close Slack", "do not clear caches",
            "close Chrome and delete Downloads",
        ]
        for request in requests {
            guard case .unknown = DemoCommands.intent(request) else {
                Issue.record("“\(request ?? "nil")” should not have been understood")
                continue
            }
        }
    }

    /// The reason matters: only a request that simply matched nothing may be
    /// passed on for a second opinion.
    @Test func theReasonForTurningDownIsKept() {
        #expect(DemoCommands.intent("quit Chrome and Zoom") == .unknown(.unknownTarget))
        #expect(DemoCommands.intent("quit Chrome Beta") == .unknown(.unknownTarget))
        #expect(DemoCommands.intent("restore Zoom") == .unknown(.unknownTarget))
        #expect(DemoCommands.intent("Don’t quit Slack") == .unknown(.negated))
        #expect(DemoCommands.intent("quit Slack except Chrome") == .unknown(.negated))
        #expect(DemoCommands.intent("make my Mac faster") == .unknown(.noPattern))
        #expect(DemoCommands.intent("   ") == .unknown(.empty))
        #expect(DemoCommands.intent(String(repeating: "x", count: 513)) == .unknown(.tooLong))
    }

    @Test func theAppCanBeAddressedByName() {
        #expect(DemoCommands.intent("Hey \(Brand.name), quit Slack") == .review(.task(.apps), ids: ["slack"]))
        #expect(DemoCommands.intent("\(Brand.name) sort downloads please") == .review(.task(.downloads), ids: nil))
        // The earlier names still work, so an old habit isn't turned away.
        #expect(DemoCommands.intent("Hey Sweep, quit Slack") == .review(.task(.apps), ids: ["slack"]))
        #expect(DemoCommands.intent("Tidy, clear caches") == .review(.task(.cache), ids: nil))
    }

    @Test func agreeingIsNotACommand() {
        for word in ["yes", "Yes.", "OK", "go ahead", "do it", "confirm", "Sure!"] {
            #expect(DemoCommands.isAffirmation(word), "\(word)")
            guard case .unknown = DemoCommands.intent(word) else {
                Issue.record("“\(word)” must not be a command")
                continue
            }
        }
        #expect(!DemoCommands.isAffirmation("quit Slack"))
        #expect(!DemoCommands.isAffirmation("yes quit everything"))
    }

    @Test func thePortAgreesWithThePrototype() {
        for (request, expected) in Self.reference {
            #expect(Self.describe(DemoCommands.intent(request)) == expected, "\(request)")
        }
    }

    /// With `SWEEP_INTENT_CORPUS` set to a file of `"phrase"<tab>result` lines made
    /// by the prototype's parser, checks every line of it. Not set: nothing to do.
    @Test func aLargerCorpusAgreesToo() throws {
        guard let path = ProcessInfo.processInfo.environment["SWEEP_INTENT_CORPUS"] else { return }
        let text = try String(contentsOfFile: path, encoding: .utf8)
        var checked = 0
        for line in text.split(separator: "\n") {
            // A JSON string, a tab, then what the prototype made of it.
            guard let tab = line.lastIndex(of: "\t") else { continue }
            let request = try JSONDecoder().decode(String.self, from: Data(line[..<tab].utf8))
            let expected = String(line[line.index(after: tab)...])
            #expect(Self.describe(DemoCommands.intent(request)) == expected, "\(request)")
            checked += 1
        }
        #expect(checked > 100)
    }

    /// Each phrase with what the prototype's parser made of it.
    static let reference: [(String, String)] = [
        ("quit slack and chrome", "review apps slack,chrome"),
        ("Could you quit slack and chrome please?", "review apps slack,chrome"),
        ("Quit Chrome and Slack", "review apps chrome,slack"),
        ("Could you Quit Chrome and Slack please?", "review apps chrome,slack"),
        ("close safari, pages & apple music", "review apps safari,pages,music"),
        ("Could you close safari, pages & apple music please?", "review apps safari,pages,music"),
        ("quit chrome", "review apps chrome"),
        ("Could you quit chrome please?", "review apps chrome"),
        ("exit slack", "review apps slack"),
        ("Could you exit slack please?", "review apps slack"),
        ("stop music", "review apps music"),
        ("Could you stop music please?", "review apps music"),
        ("shut down safari", "review apps safari"),
        ("Could you shut down safari please?", "review apps safari"),
        ("turn off pages", "review apps pages"),
        ("Could you turn off pages please?", "review apps pages"),
        ("close google chrome", "review apps chrome"),
        ("Could you close google chrome please?", "review apps chrome"),
        ("quit chrome, slack, and safari", "review apps chrome,slack,safari"),
        ("Could you quit chrome, slack, and safari please?", "review apps chrome,slack,safari"),
        ("quit chrome plus slack", "review apps chrome,slack"),
        ("Could you quit chrome plus slack please?", "review apps chrome,slack"),
        ("quit chrome + slack", "review apps chrome,slack"),
        ("Could you quit chrome + slack please?", "review apps chrome,slack"),
        ("quit chrome&slack", "review apps chrome,slack"),
        ("Could you quit chrome&slack please?", "review apps chrome,slack"),
        ("quit chrome and chrome", "review apps chrome"),
        ("Could you quit chrome and chrome please?", "review apps chrome"),
        ("quit chrome,", "unknown"),
        ("Could you quit chrome, please?", "review apps chrome"),
        ("quit chrome and", "unknown"),
        ("Could you quit chrome and please?", "unknown"),
        ("quit", "unknown"),
        ("Could you quit please?", "unknown"),
        ("quit ", "unknown"),
        ("Could you quit  please?", "unknown"),
        ("close all unused applications", "review apps"),
        ("Could you close all unused applications please?", "review apps"),
        ("quit idle apps", "review apps"),
        ("Could you quit idle apps please?", "review apps"),
        ("close the running apps", "review apps"),
        ("Could you close the running apps please?", "review apps"),
        ("quit apps", "review apps"),
        ("Could you quit apps please?", "review apps"),
        ("close zoom", "unknown"),
        ("Could you close zoom please?", "unknown"),
        ("quit chrome and zoom", "unknown"),
        ("Could you quit chrome and zoom please?", "unknown"),
        ("quit chrome beta", "unknown"),
        ("Could you quit chrome beta please?", "unknown"),
        ("quit chromes", "unknown"),
        ("Could you quit chromes please?", "unknown"),
        ("quit my chrome", "review apps chrome"),
        ("Could you quit my chrome please?", "review apps chrome"),
        ("quit all apps", "review apps"),
        ("Could you quit all apps please?", "review apps"),
        ("close chrome and delete downloads", "unknown"),
        ("Could you close chrome and delete downloads please?", "unknown"),
        ("quit slack except chrome", "unknown"),
        ("Could you quit slack except chrome please?", "unknown"),
        ("don't close slack", "unknown"),
        ("Could you don't close slack please?", "unknown"),
        ("do not clear caches", "unknown"),
        ("Could you do not clear caches please?", "unknown"),
        ("dont quit chrome", "unknown"),
        ("Could you dont quit chrome please?", "unknown"),
        ("never quit slack", "unknown"),
        ("Could you never quit slack please?", "unknown"),
        ("quit slack but keep chrome", "unknown"),
        ("Could you quit slack but keep chrome please?", "unknown"),
        ("skip chrome", "unknown"),
        ("Could you skip chrome please?", "unknown"),
        ("clear browser cache", "review cache browser"),
        ("Could you clear browser cache please?", "review cache browser"),
        ("clear my app cache", "review cache app"),
        ("Could you clear my app cache please?", "review cache app"),
        ("clear caches", "review cache"),
        ("Could you clear caches please?", "review cache"),
        ("clear the cache", "review cache"),
        ("Could you clear the cache please?", "review cache"),
        ("empty application cache", "review cache app"),
        ("Could you empty application cache please?", "review cache app"),
        ("delete caches", "review cache"),
        ("Could you delete caches please?", "review cache"),
        ("review cache", "review cache"),
        ("Could you review cache please?", "review cache"),
        ("cache", "review cache"),
        ("Could you cache please?", "review cache"),
        ("caches", "review cache"),
        ("Could you caches please?", "review cache"),
        ("clean up browser caches", "review cache browser"),
        ("Could you clean up browser caches please?", "review cache browser"),
        ("sort downloads", "review downloads"),
        ("Could you sort downloads please?", "review downloads"),
        ("organize downloads", "review downloads"),
        ("Could you organize downloads please?", "review downloads"),
        ("organize the downloads folder", "review downloads"),
        ("Could you organize the downloads folder please?", "review downloads"),
        ("tidy downloads", "review downloads"),
        ("Could you tidy downloads please?", "review downloads"),
        ("clean up downloads", "review downloads"),
        ("Could you clean up downloads please?", "review downloads"),
        ("review my downloads", "review downloads"),
        ("Could you review my downloads please?", "review downloads"),
        ("downloads", "review downloads"),
        ("Could you downloads please?", "review downloads"),
        ("delete downloads", "unknown"),
        ("Could you delete downloads please?", "unknown"),
        ("remove duplicates", "review duplicates"),
        ("Could you remove duplicates please?", "review duplicates"),
        ("find duplicates", "review duplicates"),
        ("Could you find duplicates please?", "review duplicates"),
        ("find duplicate files", "review duplicates"),
        ("Could you find duplicate files please?", "review duplicates"),
        ("scan for extra copies", "review duplicates"),
        ("Could you scan for extra copies please?", "review duplicates"),
        ("trash the duplicates", "review duplicates"),
        ("Could you trash the duplicates please?", "review duplicates"),
        ("show duplicates", "review duplicates"),
        ("Could you show duplicates please?", "review duplicates"),
        ("duplicates", "review duplicates"),
        ("Could you duplicates please?", "review duplicates"),
        ("duplicate removal", "review duplicates"),
        ("Could you duplicate removal please?", "review duplicates"),
        ("clean up", "review plan"),
        ("Could you clean up please?", "review plan"),
        ("clean up now", "review plan"),
        ("Could you clean up now please?", "review plan"),
        ("clean mac", "review plan"),
        ("Could you clean mac please?", "review plan"),
        ("clean up computer", "review plan"),
        ("Could you clean up computer please?", "review plan"),
        ("cleanup", "review plan"),
        ("Could you cleanup please?", "review plan"),
        ("run cleanup plan", "review plan"),
        ("Could you run cleanup plan please?", "review plan"),
        ("show plan", "review plan"),
        ("Could you show plan please?", "review plan"),
        ("review cleanup", "review plan"),
        ("Could you review cleanup please?", "review plan"),
        ("free up space", "review plan"),
        ("Could you free up space please?", "review plan"),
        ("free disk space", "review plan"),
        ("Could you free disk space please?", "review plan"),
        ("free up memory", "review apps"),
        ("Could you free up memory please?", "review apps"),
        ("free ram", "review apps"),
        ("Could you free ram please?", "review apps"),
        ("review idle apps", "review apps"),
        ("Could you review idle apps please?", "review apps"),
        ("show unused apps", "review apps"),
        ("Could you show unused apps please?", "review apps"),
        ("undo", "undo"),
        ("Could you undo please?", "undo"),
        ("undo that", "undo"),
        ("Could you undo that please?", "undo"),
        ("undo the last cleanup", "undo"),
        ("Could you undo the last cleanup please?", "undo"),
        ("undo last run", "undo"),
        ("Could you undo last run please?", "undo"),
        ("undo last action", "undo"),
        ("Could you undo last action please?", "undo"),
        ("undo cleanup", "undo"),
        ("Could you undo cleanup please?", "undo"),
        ("undo chrome", "undo apps chrome"),
        ("Could you undo chrome please?", "undo apps chrome"),
        ("restore duplicates", "undo duplicates"),
        ("Could you restore duplicates please?", "undo duplicates"),
        ("restore zoom", "unknown"),
        ("Could you restore zoom please?", "unknown"),
        ("reopen google chrome", "undo apps chrome"),
        ("Could you reopen google chrome please?", "undo apps chrome"),
        ("re-open slack and chrome", "undo apps slack,chrome"),
        ("Could you re-open slack and chrome please?", "undo apps slack,chrome"),
        ("reopen", "unknown"),
        ("Could you reopen please?", "unknown"),
        ("bring back downloads", "undo downloads"),
        ("Could you bring back downloads please?", "undo downloads"),
        ("bring back the browser cache", "undo cache browser"),
        ("Could you bring back the browser cache please?", "undo cache browser"),
        ("restore caches", "undo cache"),
        ("Could you restore caches please?", "undo cache"),
        ("undoquit chrome", "unknown"),
        ("Could you undoquit chrome please?", "unknown"),
        ("restore apps", "undo apps"),
        ("Could you restore apps please?", "undo apps"),
        ("reopen closed apps", "undo apps"),
        ("Could you reopen closed apps please?", "undo apps"),
        ("undo plan", "unknown"),
        ("Could you undo plan please?", "unknown"),
        ("show schedules", "schedules"),
        ("Could you show schedules please?", "schedules"),
        ("schedule a cleanup", "schedules"),
        ("Could you schedule a cleanup please?", "schedules"),
        ("quit slack every 30 minutes", "schedules"),
        ("Could you quit slack every 30 minutes please?", "schedules"),
        ("sort downloads daily", "schedules"),
        ("Could you sort downloads daily please?", "schedules"),
        ("clean up tomorrow", "schedules"),
        ("Could you clean up tomorrow please?", "schedules"),
        ("quit chrome at 5pm", "schedules"),
        ("Could you quit chrome at 5pm please?", "schedules"),
        ("do it automatically", "schedules"),
        ("Could you do it automatically please?", "schedules"),
        ("scheduling", "schedules"),
        ("Could you scheduling please?", "schedules"),
        ("show history", "history"),
        ("Could you show history please?", "history"),
        ("recent activity", "history"),
        ("Could you recent activity please?", "history"),
        ("what did you do", "history"),
        ("Could you what did you do please?", "history"),
        ("help", "help"),
        ("Could you help please?", "help"),
        ("help me", "help"),
        ("Could you help me please?", "help"),
        ("what can you do", "help"),
        ("Could you what can you do please?", "help"),
        ("show commands", "help"),
        ("Could you show commands please?", "help"),
        ("commands", "help"),
        ("Could you commands please?", "help"),
        ("how much space can i free", "space"),
        ("Could you how much space can i free please?", "space"),
        ("show storage", "space"),
        ("Could you show storage please?", "space"),
        ("check memory", "space"),
        ("Could you check memory please?", "space"),
        ("what is using my memory", "space"),
        ("Could you what is using my memory please?", "space"),
        ("hello", "unknown"),
        ("Could you hello please?", "unknown"),
        ("yes", "unknown"),
        ("Could you yes please?", "unknown"),
        ("ok do it", "unknown"),
        ("Could you ok do it please?", "unknown"),
        ("make my mac faster", "unknown"),
        ("Could you make my mac faster please?", "unknown"),
        ("Quit  Chrome   and\tSlack", "review apps chrome,slack"),
        ("Could you Quit  Chrome   and\tSlack please?", "review apps chrome,slack"),
        ("QUIT CHROME AND SLACK", "review apps chrome,slack"),
        ("Could you QUIT CHROME AND SLACK please?", "review apps chrome,slack"),
        ("quit chrome and slack!!!", "review apps chrome,slack"),
        ("Could you quit chrome and slack!!! please?", "unknown"),
        ("Quit Chrome and Slack.", "review apps chrome,slack"),
        ("Could you Quit Chrome and Slack. please?", "unknown"),
        ("quit “chrome”", "unknown"),
        ("Could you quit “chrome” please?", "unknown"),
        ("quit chrome and slack and", "unknown"),
        ("Could you quit chrome and slack and please?", "unknown"),
        ("close safari & pages + music", "review apps safari,pages,music"),
        ("Could you close safari & pages + music please?", "review apps safari,pages,music"),
        ("the", "unknown"),
        ("Could you the please?", "unknown"),
        ("my", "unknown"),
        ("Could you my please?", "unknown"),
        ("", "unknown"),
        ("Could you  please?", "unknown"),
        ("   ", "unknown"),
        ("Could you     please?", "unknown"),
        ("?", "unknown"),
        ("Could you ? please?", "unknown"),
        ("now", "unknown"),
        ("Could you now please?", "unknown"),
        ("please", "unknown"),
        ("Could you please please?", "unknown"),
        ("xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx", "unknown"),
        ("quit chrome                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         ", "unknown"),
        ("Don’t quit Slack", "unknown"),
        ("quit Slack and “Zoom”", "unknown"),
    ]
}
