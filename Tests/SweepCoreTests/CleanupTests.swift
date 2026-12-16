import Foundation
import Testing
@testable import SweepCore

@Suite("Cleanup")
struct CleanupTests {
    let box: Sandbox
    let engine: CleanupEngine

    /// Files that must survive every test in this suite, whatever the cleaner is asked to do.
    let userFiles = ["Downloads/keep.zip", "Documents/keep.txt", "Desktop/shot.png", ".Trash/old.txt"]

    init() throws {
        box = try Sandbox()
        try box.file("Library/Caches/com.example.alpha/a.bin", bytes: 40_000)
        try box.file("Library/Caches/com.example.alpha/sub/b.bin", bytes: 20_000)
        try box.file("Library/Caches/com.example.beta/c.bin", bytes: 10_000)
        try box.file("Library/Caches/loose.cache", bytes: 5_000)
        try box.folder("Library/Caches/com.example.empty")
        try box.file("Library/Logs/app.log", bytes: 3_000)
        try box.file("Library/Logs/DiagnosticReports/crash.ips", bytes: 2_000)
        try box.file("Library/Developer/Xcode/DerivedData/Proj-abc/Build/x.o", bytes: 30_000)
        for path in userFiles { try box.file(path, "precious") }
        engine = CleanupEngine(home: box.home)
    }

    private func userFilesAreIntact() -> Bool {
        userFiles.allSatisfy { box.text($0) == "precious" }
    }

    private func forged(_ path: String, category: String = "caches") -> CleanupItem {
        CleanupItem(
            categoryID: category, url: box.url(path), isDirectory: true, bytes: 1, fileCount: 1,
            lastChanged: nil, inUse: false, blockedReason: nil)
    }

    // MARK: Scan

    @Test func scanListsWhatCanBeReclaimedLargestFirst() {
        let scan = engine.scan()
        #expect(scan.categories.map(\.category.id) == ["caches", "logs", "xcode"])

        let caches = scan.categories[0]
        #expect(caches.items.map(\.name) == ["com.example.alpha", "com.example.beta", "loose.cache"])
        #expect(caches.items[0].fileCount == 2)
        #expect(caches.items[0].bytes >= 60_000)
        #expect(scan.categories[1].items.map(\.name).sorted() == ["DiagnosticReports", "app.log"])
        #expect(scan.categories[2].items.map(\.name) == ["Proj-abc"])
        #expect(scan.totalBytes == scan.allItems.reduce(0) { $0 + $1.bytes })
        #expect(scan.defaultSelection.count == 6)
    }

    @Test func scanChangesNothing() {
        let before = box.allFiles(in: "")
        _ = engine.scan()
        #expect(box.allFiles(in: "") == before)
    }

    @Test func cachesOfRunningAppsAreMarkedAndLeftUnselected() {
        let scan = engine.scan(running: ["com.example.alpha", "com.apple.dt.xcode"])
        let byName = Dictionary(uniqueKeysWithValues: scan.allItems.map { ($0.name, $0) })

        #expect(byName["com.example.alpha"]?.inUse == true)
        #expect(byName["com.example.beta"]?.inUse == false)
        // Xcode owns the whole DerivedData category.
        #expect(byName["Proj-abc"]?.inUse == true)
        #expect(!scan.defaultSelection.contains(box.url("Library/Caches/com.example.alpha").path))
        #expect(scan.defaultSelection.contains(box.url("Library/Caches/com.example.beta").path))
    }

    @Test func helperCachesCountAsInUseButLookalikesDoNot() {
        #expect(CleanupEngine.isInUse(name: "com.example.app", running: ["com.example.app"]))
        #expect(CleanupEngine.isInUse(name: "com.example.app.Helper", running: ["com.example.app"]))
        #expect(CleanupEngine.isInUse(name: "Firefox", running: ["firefox"]))
        #expect(CleanupEngine.isInUse(name: "example-updater", running: ["example"]))
        #expect(!CleanupEngine.isInUse(name: "com.example.application", running: ["com.example.app"]))
        #expect(!CleanupEngine.isInUse(name: "com.example.app", running: ["", "co"]))
    }

    @Test func runningAppsAreMatchedUnderTheNamesTheirCachesUse() {
        let chrome = CleanupEngine.usageTokens(bundleID: "com.google.Chrome", name: "Google Chrome")
        #expect(chrome == ["com.google.chrome", "google chrome", "google", "chrome"])
        #expect(CleanupEngine.isInUse(name: "Google", running: chrome))
        #expect(CleanupEngine.isInUse(name: "com.google.Chrome.helper", running: chrome))
        #expect(!CleanupEngine.isInUse(name: "Homebrew", running: chrome))

        // Something of Apple's is always running; "apple" alone must not become a match.
        let finder = CleanupEngine.usageTokens(bundleID: "com.apple.finder", name: nil)
        #expect(finder == ["com.apple.finder", "finder"])
        #expect(CleanupEngine.usageTokens(bundleID: nil, name: nil).isEmpty)
        #expect(CleanupEngine.usageTokens(bundleID: "standalone", name: "Tool") == ["standalone", "tool"])
    }

    @Test func missingCategoriesAreReportedNotInvented() throws {
        try FileManager.default.removeItem(at: box.url("Library/Developer"))
        let xcode = try #require(engine.scan().categories.first { $0.category.id == "xcode" })
        #expect(!xcode.isPresent)
        #expect(xcode.items.isEmpty)
    }

    // MARK: Clean

    @Test func cleanEmptiesItemsKeepsTheirFoldersAndSparesUserFiles() {
        let scan = engine.scan()
        let report = engine.clean(scan.allItems)

        #expect(report.refused.isEmpty && report.partial.isEmpty)
        #expect(report.cleaned.count == scan.allItems.count)
        #expect(report.freedBytes == scan.totalBytes)

        // Folders stay (apps expect them); their contents and loose files go.
        #expect(box.names(in: "Library/Caches") == ["com.example.alpha", "com.example.beta", "com.example.empty"])
        #expect(box.allFiles(in: "Library/Caches").isEmpty)
        #expect(box.allFiles(in: "Library/Logs").isEmpty)
        #expect(box.names(in: "Library/Developer/Xcode/DerivedData") == ["Proj-abc"])
        #expect(engine.scan().totalBytes == 0)
        #expect(userFilesAreIntact())
    }

    @Test func cleanOnlyTouchesTheItemsItIsGiven() {
        let scan = engine.scan()
        let beta = scan.allItems.filter { $0.name == "com.example.beta" }
        let report = engine.clean(beta)

        #expect(report.cleaned.count == 1)
        #expect(box.allFiles(in: "Library/Caches") == ["com.example.alpha/a.bin", "com.example.alpha/sub/b.bin", "loose.cache"])
        #expect(box.exists("Library/Logs/app.log"))
    }

    @Test func refusesACategoryThatHasBeenRedirectedIntoDocuments() throws {
        try FileManager.default.removeItem(at: box.url("Library/Logs"))
        try box.symlink("Library/Logs", to: box.url("Documents"))

        let logs = try #require(engine.scan().categories.first { $0.category.id == "logs" })
        #expect(logs.refusal != nil)
        #expect(logs.items.isEmpty)

        let report = engine.clean([forged("Library/Logs/keep.txt", category: "logs")])
        #expect(report.refused.count == 1)
        #expect(report.freedBytes == 0)
        #expect(userFilesAreIntact())
    }

    @Test func refusesItemsThatAreNotDirectChildrenOfAnAllowedFolder() {
        let attempts = [
            forged("Documents/keep.txt"),                                   // outside altogether
            forged("Documents"),
            forged("Library/Caches/com.example.alpha/sub"),                  // too deep
            forged("Library/Caches/../../Documents/keep.txt"),               // climbs out
            forged("Library/Caches/com.example.alpha", category: "logs"),    // wrong category
            forged("Library/Caches/com.example.alpha", category: "nope"),    // unknown category
            forged("Library/Caches/gone"),                                   // doesn't exist
            forged("Library/Caches"),                                        // the category folder itself
            forged("Library"),
            forged(""),                                                      // the home folder
        ]
        let before = box.allFiles(in: "")
        let report = engine.clean(attempts)

        #expect(report.refused.count == attempts.count)
        #expect(report.freedBytes == 0)
        #expect(box.allFiles(in: "") == before)
    }

    @Test func linksInsideACacheAreRemovedButNeverFollowed() throws {
        try box.symlink("Library/Caches/com.example.alpha/to-documents", to: box.url("Documents"))
        try box.symlink("Library/Caches/com.example.alpha/to-file", to: box.url("Downloads/keep.zip"))

        let report = engine.clean(engine.scan().allItems)

        #expect(report.partial.isEmpty)
        #expect(!box.exists("Library/Caches/com.example.alpha/to-documents"))
        #expect(!box.exists("Library/Caches/com.example.alpha/to-file"))
        #expect(userFilesAreIntact())
    }

    @Test func topLevelLinksAreNeitherListedNorCleaned() throws {
        try box.symlink("Library/Caches/redirect", to: box.url("Documents"))

        #expect(!engine.scan().allItems.contains { $0.name == "redirect" })

        let report = engine.clean([forged("Library/Caches/redirect")])
        #expect(report.refused.first?.refusal?.contains("symbolic link") == true)
        #expect(box.exists("Library/Caches/redirect"))
        #expect(userFilesAreIntact())
    }

    @Test func aCategoryOutsideLibraryOrInProtectedDataIsRefused() throws {
        try box.file("Library/Application Support/App/data.db", "precious")
        let rogue = CleanupEngine(home: box.home, categories: [
            CleanupCategory(id: "docs", title: "Docs", summary: "", root: box.url("Documents")),
            CleanupCategory(id: "downloads", title: "Downloads", summary: "", root: box.url("Downloads")),
            CleanupCategory(id: "trash", title: "Trash", summary: "", root: box.url(".Trash")),
            CleanupCategory(id: "home", title: "Home", summary: "", root: box.home),
            CleanupCategory(id: "library", title: "Library", summary: "", root: box.url("Library")),
            CleanupCategory(id: "support", title: "Support", summary: "", root: box.url("Library/Application Support")),
        ])

        let scan = rogue.scan()
        #expect(scan.categories.allSatisfy { $0.refusal != nil && $0.items.isEmpty })

        let report = rogue.clean([
            forged("Documents/keep.txt", category: "docs"),
            forged("Downloads/keep.zip", category: "downloads"),
            forged(".Trash/old.txt", category: "trash"),
            forged("Documents", category: "home"),
            forged("Library/Caches", category: "library"),
            forged("Library/Application Support/App", category: "support"),
        ])
        #expect(report.refused.count == 6)
        #expect(userFilesAreIntact())
        #expect(box.text("Library/Application Support/App/data.db") == "precious")
        #expect(box.exists("Library/Caches/com.example.alpha/a.bin"))
    }

    @Test func reportsWhatCouldNotBeDeletedAndCountsOnlyWhatWasFreed() throws {
        try box.file("Library/Caches/com.example.locked/held/open.db", bytes: 8_000)
        try box.file("Library/Caches/com.example.locked/free.tmp", bytes: 8_000)
        let held = box.url("Library/Caches/com.example.locked/held")
        chmod(held.path, 0o555)
        defer { chmod(held.path, 0o755) }

        let item = engine.scan().allItems.filter { $0.name == "com.example.locked" }
        let report = engine.clean(item)

        #expect(report.partial.count == 1)
        #expect(report.partial.first?.problems.isEmpty == false)
        #expect(box.exists("Library/Caches/com.example.locked/held/open.db"))
        #expect(!box.exists("Library/Caches/com.example.locked/free.tmp"))
        #expect(report.freedBytes > 0 && report.freedBytes < item[0].bytes)
    }

    @Test func cancellingStopsBeforeAnythingIsDeleted() {
        let before = box.allFiles(in: "")
        let report = engine.clean(engine.scan().allItems, isCancelled: { true })

        #expect(report.wasCancelled)
        #expect(report.outcomes.isEmpty)
        #expect(box.allFiles(in: "") == before)
    }
}
