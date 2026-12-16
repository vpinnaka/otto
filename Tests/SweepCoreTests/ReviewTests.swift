import Foundation
import Testing
@testable import SweepCore

/// The path behind "review, then confirm": a look that changes nothing, and a
/// run that acts only on the rows left ticked.
@Suite("Review")
struct ReviewTests {
    let box: Sandbox
    let environment: SweepEnvironment
    /// An hour from now, so the fixture files no longer count as "only just arrived".
    let later = Date().addingTimeInterval(3_600)

    init() throws {
        box = try Sandbox()
        try box.file("Library/Caches/com.example.idle/data.bin", bytes: 4_000)
        try box.file("Library/Caches/com.example.busy/data.bin", bytes: 6_000)
        try box.file("Library/Logs/old.log", bytes: 1_000)

        try box.file("Downloads/photo.jpg", "a photo")
        try box.file("Downloads/report.pdf", "a report")

        try box.file("Documents/Dupes/original.bin", bytes: 5_000, fill: 0x42)
        try box.file("Documents/Dupes/Copies/copy.bin", bytes: 5_000, fill: 0x42)
        try box.file("Documents/Dupes/first.dat", bytes: 3_000, fill: 0x43)
        try box.file("Documents/Dupes/Copies/second.dat", bytes: 3_000, fill: 0x43)

        try box.app("Applications/Example.app", id: "com.example.app", version: "2.0")
        try box.file("Downloads/Example.dmg", bytes: 9_000)
        try box.file("Downloads/Stranger.dmg", bytes: 7_000)
        let inspector = FakeInspector([
            "Example.dmg": FakeInspector.app("com.example.app", "2.0"),
            "Stranger.dmg": FakeInspector.app("com.example.stranger", "1.0", name: "Stranger"),
        ])
        environment = SweepEnvironment(home: box.home, sandbox: true, inspector: inspector)
    }

    /// Every switch off, as on a new Mac.
    private var settings: SweepSettings {
        var settings = SweepSettings()
        settings.duplicateFolders = [box.url("Documents/Dupes").path]
        return settings
    }

    private func look(_ task: AutomationTask, running: Set<String> = []) -> ReviewSnapshot {
        environment.runner.look(
            at: task, settings: settings,
            context: RunContext(runningTokens: running, runningBundlePaths: [], now: later))
    }

    private func carryOut(_ picks: [AutomationTask: Set<String>]) -> ActivityEntry {
        environment.runner.carryOut(picks, settings: settings, context: nothingRunning(now: later))
    }

    // MARK: Looking

    @Test func lookingReportsEachAreaAndChangesNothing() {
        let before = box.allFiles(in: "").sorted()

        let caches = look(.caches, running: ["com.example.busy"])
        #expect(caches.rows.map(\.id) == ["caches", "logs"])
        #expect(caches.rows.first?.count == 1)
        #expect(caches.notes == ["1 item in use by open apps is left alone."])
        #expect(caches.suggested == ["caches", "logs"])

        let downloads = look(.organize)
        #expect(downloads.rows.map(\.id).sorted() == ["Documents", "Images", "Installers"])
        #expect(downloads.count(in: downloads.suggested) == 4)

        let duplicates = look(.duplicates)
        #expect(duplicates.rows.count == 2)
        #expect(duplicates.bytes(in: duplicates.suggested) == 8_000)

        let installers = look(.installers)
        #expect(installers.rows.map(\.title) == ["Example.dmg"])       // Stranger's app isn't installed

        #expect(look(.unusedApps).rows.isEmpty)                        // the app decides that one
        #expect(box.allFiles(in: "").sorted() == before)
    }

    @Test func anAreaThatCannotBeLookedAtSaysWhy() {
        var bare = settings
        bare.duplicateFolders = []
        let snapshot = environment.runner.look(at: .duplicates, settings: bare, context: nothingRunning(now: later))
        #expect(snapshot.rows.isEmpty)
        #expect(snapshot.problem == "No folders are listed under Duplicates yet.")
    }

    // MARK: Carrying out

    @Test func aReviewedRunDoesNotNeedOrChangeTheSwitches() {
        let chosen = settings
        #expect(chosen.automation.enabledTasks.isEmpty)

        // The unattended door stays shut…
        let unattended = environment.runner.run(
            [.caches], settings: chosen, trigger: "test", apply: true, context: nothingRunning(now: later))
        #expect(unattended.outcomes.isEmpty)
        #expect(box.exists("Library/Logs/old.log"))

        // …and the reviewed one works without opening it.
        let entry = carryOut([.caches: ["logs"]])
        #expect(entry.wasReviewed)
        #expect(entry.outcomes.map(\.task) == [.caches])
        #expect(!box.exists("Library/Logs/old.log"))
        #expect(chosen.automation.enabledTasks.isEmpty)
    }

    @Test func onlyTickedRowsAreActedOn() throws {
        let entry = carryOut([.caches: ["logs"], .organize: ["Images"]])

        // Caches: the log went, the cache that wasn't ticked stayed.
        #expect(!box.exists("Library/Logs/old.log"))
        #expect(box.exists("Library/Caches/com.example.idle/data.bin"))

        // Downloads: the photo moved, the report and the disk images stayed.
        #expect(box.exists("Downloads/Images/photo.jpg"))
        #expect(box.exists("Downloads/report.pdf"))
        #expect(box.exists("Downloads/Example.dmg"))
        #expect(!box.exists("Downloads/Documents"))

        // The move can be undone; clearing a cache can't, and doesn't claim to.
        let sorted = try #require(entry.outcomes.first { $0.task == .organize })
        #expect(sorted.count == 1)
        #expect(sorted.undoRecord != nil)
        #expect(entry.outcomes.first { $0.task == .caches }?.undoRecord == nil)
    }

    @Test func oneSetOfDuplicatesCanBeKeptOutOfIt() throws {
        let snapshot = look(.duplicates)
        let dat = try #require(snapshot.rows.first { $0.title.hasSuffix(".dat") })
        let entry = carryOut([.duplicates: [dat.id]])

        #expect(entry.outcomes.first?.count == 1)
        #expect(entry.outcomes.first?.bytes == 3_000)
        #expect(["Documents/Dupes/first.dat", "Documents/Dupes/Copies/second.dat"].filter(box.exists).count == 1)
        // The other pair wasn't ticked: both copies are still there.
        #expect(box.exists("Documents/Dupes/original.bin"))
        #expect(box.exists("Documents/Dupes/Copies/copy.bin"))
        #expect(box.allFiles(in: ".Trash").count == 1)
    }

    @Test func onlyAConfirmedInstallerCanBeTrashed() {
        let stranger = box.url("Downloads/Stranger.dmg").path
        let example = box.url("Downloads/Example.dmg").path

        // A row that was never offered can't be slipped in by naming it.
        _ = carryOut([.installers: [stranger]])
        #expect(box.exists("Downloads/Stranger.dmg"))
        #expect(box.exists("Downloads/Example.dmg"))

        let entry = carryOut([.installers: [example]])
        #expect(entry.outcomes.first?.count == 1)
        #expect(!box.exists("Downloads/Example.dmg"))
        #expect(box.exists("Downloads/Stranger.dmg"))
    }

    @Test func whatArrivedAfterTheReviewIsNotSweptUp() throws {
        let reviewed = look(.organize).suggested
        try box.file("Downloads/song.mp3", "arrived after the review")

        _ = carryOut([.organize: reviewed])
        #expect(box.exists("Downloads/Images/photo.jpg"))
        #expect(box.exists("Downloads/song.mp3"))                      // its folder was never on the list
    }

    @Test func aPartOfANameOrAnEmptyChoiceDoesNothing() {
        let before = box.allFiles(in: "").sorted()
        let entry = carryOut([.caches: ["cache", "log"], .organize: ["Image"], .duplicates: [], .installers: ["Example"]])

        #expect(entry.outcomes.allSatisfy { $0.count == 0 })
        #expect(!entry.outcomes.contains { $0.task == .duplicates })   // nothing ticked: not even looked at
        #expect(box.allFiles(in: "").sorted() == before)
    }

    @Test func cancellingBeforeTheStartChangesNothing() {
        let before = box.allFiles(in: "").sorted()
        let entry = environment.runner.carryOut(
            [.caches: ["caches", "logs"], .organize: ["Images"]], settings: settings,
            context: nothingRunning(now: later), isCancelled: { true })

        #expect(entry.outcomes.isEmpty)
        #expect(box.allFiles(in: "").sorted() == before)
    }
}

@Suite("Launch rules")
struct LaunchRulesTests {

    @Test("Steps that can carry out a run are refused without a pretend home")
    func liveStepsNeedAPretendHome() {
        let refused = LaunchRules.scriptingProblem(
            isDemo: false, hasPretendHome: false, hasLiveSteps: true, hasDemoSteps: false)
        #expect(refused?.contains("--home") == true)

        let allowed = LaunchRules.scriptingProblem(
            isDemo: false, hasPretendHome: true, hasLiveSteps: true, hasDemoSteps: false)
        #expect(allowed == nil)
    }

    @Test("Steps for the real tools and the sample data don't cross over")
    func stepsStayInTheirOwnWorld() {
        // The sample-data launch has no real tools to drive.
        #expect(LaunchRules.scriptingProblem(
            isDemo: true, hasPretendHome: false, hasLiveSteps: true, hasDemoSteps: false) != nil)
        // Sample-data steps do nothing in a real launch, pretend home or not.
        #expect(LaunchRules.scriptingProblem(
            isDemo: false, hasPretendHome: true, hasLiveSteps: false, hasDemoSteps: true) != nil)
        #expect(LaunchRules.scriptingProblem(
            isDemo: false, hasPretendHome: false, hasLiveSteps: false, hasDemoSteps: true) != nil)
        #expect(LaunchRules.scriptingProblem(
            isDemo: true, hasPretendHome: false, hasLiveSteps: false, hasDemoSteps: true) == nil)
    }

    @Test("An ordinary launch is never held up")
    func ordinaryLaunchesStart() {
        for isDemo in [false, true] {
            for home in [false, true] {
                #expect(LaunchRules.scriptingProblem(
                    isDemo: isDemo, hasPretendHome: home, hasLiveSteps: false, hasDemoSteps: false) == nil)
            }
        }
    }
}
