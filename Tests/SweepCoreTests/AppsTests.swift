import Foundation
import Testing
@testable import SweepCore

@Suite("Running apps")
struct AppsTests {

    static let ownPID: Int32 = 1

    let sweep = RunningApp(pid: AppsTests.ownPID, bundleID: Brand.bundleID, name: Brand.name)
    let finder = RunningApp(pid: 2, bundleID: "com.apple.finder", name: "Finder")
    let safari = RunningApp(pid: 10, bundleID: "com.apple.Safari", name: "Safari", categoryType: "public.app-category.productivity")
    let chrome = RunningApp(pid: 11, bundleID: "com.google.Chrome", name: "Google Chrome")
    let slack = RunningApp(pid: 12, bundleID: "com.tinyspeck.slackmacgap", name: "Slack", categoryType: "public.app-category.business")
    let music = RunningApp(pid: 13, bundleID: "com.apple.Music", name: "Music", categoryType: "public.app-category.music")
    let notes = RunningApp(pid: 14, bundleID: "com.apple.Notes", name: "Notes", categoryType: "public.app-category.productivity")
    let agent = RunningApp(pid: 15, bundleID: "com.example.menubar-agent", name: "Agent", isRegular: false)
    let nameless = RunningApp(pid: 16, bundleID: nil, name: "python3")

    var everything: [RunningApp] { [sweep, finder, safari, chrome, slack, music, notes, agent, nameless] }

    private func quitter(
        _ source: FakeAppSource, keepOpen: Set<String> = [], onlyPrefix: String? = nil
    ) -> AppQuitter {
        AppQuitter(
            source: source,
            policy: QuitPolicy(ownPID: AppsTests.ownPID, keepOpen: keepOpen, onlyBundleIDPrefix: onlyPrefix))
    }

    // MARK: Grouping

    @Test func classifiesAppsByTableThenLinksThenDeclaredCategory() {
        let classifier = AppClassifier.standard
        func group(_ id: String?, _ category: String? = nil, web: Bool = false) -> AppGroup {
            classifier.group(bundleID: id, categoryType: category, claimsWebLinks: web)
        }

        // Well-known apps, whatever they declare.
        #expect(group("com.apple.Safari", "public.app-category.productivity") == .browsers)
        #expect(group("com.apple.Terminal", "public.app-category.utilities") == .developer)
        #expect(group("com.apple.mail", "public.app-category.productivity") == .communication)
        #expect(group("COM.SPOTIFY.CLIENT") == .media)
        #expect(group("com.jetbrains.intellij") == .developer)
        // The table outranks the web-link test: Slack opens links but isn't a browser.
        #expect(group("com.tinyspeck.slackmacgap", web: true) == .communication)

        // Unknown apps that register for http and https are browsers.
        #expect(group("com.example.newbrowser", "public.app-category.productivity", web: true) == .browsers)

        // Otherwise, the category the app declares.
        #expect(group("com.example.a", "public.app-category.developer-tools") == .developer)
        #expect(group("com.example.b", "public.app-category.social-networking") == .communication)
        #expect(group("com.example.c", "public.app-category.video") == .media)
        #expect(group("com.example.d", "public.app-category.photography") == .creative)
        #expect(group("com.example.e", "public.app-category.finance") == .productivity)
        #expect(group("com.example.f", "public.app-category.utilities") == .utilities)
        #expect(group("com.example.g", "public.app-category.games") == .games)
        #expect(group("com.example.h", "public.app-category.puzzle-games") == .games)

        #expect(group("com.example.i", "public.app-category.weather") == .other)
        #expect(group("com.example.j") == .other)
        #expect(group(nil) == .other)
    }

    @Test func everyGroupHasATitle() {
        #expect(Set(AppGroup.allCases.map(\.title)).count == AppGroup.allCases.count)
    }

    // MARK: Listing

    @Test func listingHidesSweepFinderAndBackgroundProcesses() {
        let listing = quitter(FakeAppSource(everything)).listing()
        let shown = listing.flatMap(\.apps).map(\.app.name).sorted()
        #expect(shown == ["Google Chrome", "Music", "Notes", "Safari", "Slack"])
    }

    @Test func listingGroupsInAFixedOrderAndSortsByName() {
        let listing = quitter(FakeAppSource(everything)).listing()
        #expect(listing.map(\.group) == [.browsers, .communication, .media, .productivity])
        #expect(listing[0].apps.map(\.app.name) == ["Google Chrome", "Safari"])
        #expect(listing[0].quittable.count == 2)
    }

    @Test func pinnedAppsAreListedButLeftOutOfQuitAll() {
        let listing = quitter(FakeAppSource(everything), keepOpen: ["com.apple.safari"]).listing()
        let browsers = listing[0]
        #expect(browsers.apps.map(\.isPinned) == [false, true])
        #expect(browsers.quittable.map(\.name) == ["Google Chrome"])
    }

    @Test func aBundlePrefixRestrictionHidesEverythingElse() {
        let dummy = RunningApp(pid: 50, bundleID: "\(Brand.identifierPrefix).dummy.browser", name: "Dummy", claimsWebLinks: true)
        let listing = quitter(FakeAppSource(everything + [dummy]), onlyPrefix: "\(Brand.identifierPrefix).dummy.").listing()
        #expect(listing.flatMap(\.apps).map(\.app.name) == ["Dummy"])
        #expect(listing.map(\.group) == [.browsers])
    }

    // MARK: Quitting

    @Test func quitAsksOnlyTheGivenAppsAndReportsThemGone() async {
        let source = FakeAppSource(everything)
        let report = await quitter(source).quit([safari, chrome], waitUpTo: .seconds(1))

        #expect(report.quit.map(\.name).sorted() == ["Google Chrome", "Safari"])
        #expect(report.stillRunning.isEmpty && report.refused.isEmpty)
        #expect(source.askedToQuit.sorted() == [10, 11])
        #expect(source.runningApps().map(\.name).contains("Slack"))
    }

    @Test func quitAllInAGroupUsesTheListing() async throws {
        let source = FakeAppSource(everything)
        let quitter = quitter(source, keepOpen: ["com.google.chrome"])
        let browsers = try #require(quitter.listing().first { $0.group == .browsers })

        let report = await quitter.quit(browsers.quittable, waitUpTo: .seconds(1))
        #expect(report.quit.map(\.name) == ["Safari"])
        #expect(source.askedToQuit == [10])
        #expect(source.isRunning(pid: 11))
    }

    @Test func refusesAppsItMustNotQuitEvenWhenAskedDirectly() async {
        let source = FakeAppSource(everything)
        let report = await quitter(source, keepOpen: ["com.apple.music"])
            .quit([sweep, finder, agent, nameless, music], waitUpTo: .seconds(1))

        #expect(report.quit.isEmpty)
        #expect(report.refused.count == 5)
        #expect(source.askedToQuit.isEmpty)
    }

    @Test func refusesAProcessIDThatNowBelongsToAnotherApp() async {
        let source = FakeAppSource(everything)
        let quitter = quitter(source)
        // Safari quit on its own and something else was given its process id.
        source.replace([RunningApp(pid: 10, bundleID: "com.example.editor", name: "Editor"), notes])

        let report = await quitter.quit([safari, music], waitUpTo: .seconds(1))
        #expect(report.quit.isEmpty)
        #expect(report.refused.map(\.app.name).sorted() == ["Music", "Safari"])
        #expect(source.askedToQuit.isEmpty)
        #expect(source.isRunning(pid: 10))
    }

    @Test func reportsAppsThatAreStillOpenAfterTheWait() async {
        // Notes is showing a "save changes?" sheet and doesn't close.
        let source = FakeAppSource(everything, stubborn: [14])
        let report = await quitter(source).quit([notes, music], waitUpTo: .milliseconds(400))

        #expect(report.quit.map(\.name) == ["Music"])
        #expect(report.stillRunning.map(\.name) == ["Notes"])
        #expect(source.askedToQuit.sorted() == [13, 14])
    }

    @Test func theRestrictionAlsoAppliesWhenQuitting() async {
        let dummy = RunningApp(pid: 50, bundleID: "\(Brand.identifierPrefix).dummy.game", name: "Dummy", categoryType: "public.app-category.games")
        let source = FakeAppSource(everything + [dummy])
        let report = await quitter(source, onlyPrefix: "\(Brand.identifierPrefix).dummy.").quit([safari, dummy, dummy], waitUpTo: .seconds(1))

        #expect(report.quit.map(\.name) == ["Dummy"])
        #expect(report.refused.map(\.app.name) == ["Safari"])
        #expect(source.askedToQuit == [50])
    }
}
