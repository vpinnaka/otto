import Foundation
import Testing
@testable import SweepCore

@Suite("Installers")
struct InstallerTests {
    let box: Sandbox
    let inspector: FakeInspector
    let finder: InstallerFinder
    let remover: InstallerRemover
    var trash: URL { box.url(".Trash") }

    init() throws {
        box = try Sandbox()
        try box.app("Applications/Example.app", id: "com.example.app", version: "2.0")
        try box.app("Applications/Utilities/Tool.app", id: "com.example.tool", version: "1.4")
        try box.folder("Desktop")

        let example = FakeInspector.app("com.example.app", "2.0")
        inspector = FakeInspector([
            "Example.dmg": example,
            "Example-3.dmg": FakeInspector.app("com.example.app", "3.0"),
            "Stranger.dmg": FakeInspector.app("com.example.stranger", "1.0", name: "Stranger"),
            "Photos.dmg": .contents(InstallerContents(hasOtherFiles: true)),
            "Bundle.dmg": .contents(InstallerContents(
                apps: [BundledApp(bundleID: "com.example.app", name: "Example", version: "2.0")], hasOtherFiles: true)),
            "Locked.dmg": .unreadable("it is encrypted, so \(Brand.name) can't look inside"),
            "Tool.zip": FakeInspector.app("com.example.tool", "1.0", name: "Tool"),
            "Old.dmg": example, "Older.dmg": example, "Hidden.dmg": example, "Deep.dmg": example,
            "Mine.dmg": example, "Unfinished.dmg": example, "Desk.zip": example, "Elsewhere.dmg": example,
        ])
        finder = InstallerFinder(
            home: box.home, applicationFolders: [box.url("Applications")], inspector: inspector)
        remover = InstallerRemover(
            trasher: FolderTrasher(directory: box.url(".Trash")), searchFolders: finder.searchFolders)
    }

    private func item(_ name: String, in scan: InstallerScan) -> InstallerItem? {
        scan.items.first { $0.url.lastPathComponent == name }
    }

    // MARK: Versions

    @Test func versionsAreComparedPieceByPiece() {
        #expect(InstallerRules.standing(installed: "3.2", installer: "3.2") == .covered)
        #expect(InstallerRules.standing(installed: "3.2", installer: "3.2.0") == .covered)
        #expect(InstallerRules.standing(installed: "3.10", installer: "3.9") == .covered)
        #expect(InstallerRules.standing(installed: "3.2.1", installer: "3.2") == .covered)
        #expect(InstallerRules.standing(installed: " 12 ", installer: "12.0.0") == .covered)
        #expect(InstallerRules.standing(installed: "3.9", installer: "3.10") == .installerIsNewer)
        #expect(InstallerRules.standing(installed: "3.2", installer: "3.2.1") == .installerIsNewer)
    }

    @Test func versionsThatAreNotPlainNumbersOnlyCountWhenIdentical() {
        #expect(InstallerRules.standing(installed: "3.2b1", installer: "3.2") == .unclear)
        #expect(InstallerRules.standing(installed: "3.2", installer: "3.2b1") == .unclear)
        #expect(InstallerRules.standing(installed: "3.2b1", installer: "3.2B1") == .covered)
        #expect(InstallerRules.standing(installed: "2026a", installer: "2025z") == .unclear)
        #expect(InstallerRules.standing(installed: "3..2", installer: "3.2") == .unclear)
        #expect(InstallerRules.standing(installed: nil, installer: "1.0") == .unclear)
        #expect(InstallerRules.standing(installed: "1.0", installer: "") == .unclear)
        #expect(!InstallerRules.covers(installed: nil, installer: nil))
    }

    // MARK: Verdicts

    private func verdict(
        _ contents: InstallerContents, receipts: [String: String] = [:]
    ) -> InstallerVerdict {
        InstallerRules.verdict(
            for: .contents(contents), installed: InstalledApps.index(in: [box.url("Applications")]),
            receiptVersion: { receipts[$0] })
    }

    private func kept(_ verdict: InstallerVerdict) -> String? {
        if case .keep(let why) = verdict { return why }
        return nil
    }

    @Test func anInstallerGoesOnlyWhenEverythingInItIsInstalled() {
        let example = BundledApp(bundleID: "com.example.app", name: "Example", version: "2.0")
        let tool = BundledApp(bundleID: "COM.EXAMPLE.TOOL", name: "Tool", version: "1.4")
        let stranger = BundledApp(bundleID: "com.example.stranger", name: "Stranger", version: "1.0")

        guard case .installed(let text, let apps, let receipt) = verdict(InstallerContents(apps: [example, tool])) else {
            Issue.record("both apps are installed"); return
        }
        #expect(text == "Example 2.0 is installed and Tool 1.4 is installed")
        #expect(apps.map(\.url.lastPathComponent) == ["Example.app", "Tool.app"])
        #expect(!receipt)

        #expect(kept(verdict(InstallerContents(apps: [example, stranger]))) == "Stranger isn't in your Applications folder")
        #expect(kept(verdict(InstallerContents())) == "it doesn't contain an app")
        #expect(kept(verdict(InstallerContents(apps: [example], hasOtherFiles: true)))
            == "it holds other files as well as the app")
        #expect(kept(InstallerRules.verdict(
            for: .unreadable("it couldn't be opened"), installed: [:], receiptVersion: { _ in nil }))
            == "it couldn't be opened")
    }

    @Test func aNewerOrUnreadableVersionIsKept() {
        func app(_ version: String?) -> InstallerContents {
            InstallerContents(apps: [BundledApp(bundleID: "com.example.app", name: "Example", version: version)])
        }
        #expect(kept(verdict(app("2.1"))) == "it is newer than the Example you have installed")
        #expect(kept(verdict(app("2.0-beta"))) == "its version (2.0-beta) can't be compared with the Example you have installed")
        #expect(kept(verdict(app(nil))) == "its version of Example couldn't be read")
        #expect(kept(verdict(app(""))) == "its version of Example couldn't be read")
        #expect(kept(verdict(app("1.9"))) == nil)                      // older than what is installed: finished with
    }

    @Test func aPackageNeedsARecordOfBeingInstalled() {
        let package = InstallerContents(packages: [PackageRef(id: "com.example.pkg", version: "1.2")])
        #expect(kept(verdict(package)) == "macOS has no record of it being installed")
        #expect(kept(verdict(package, receipts: ["com.example.pkg": "1.1"]))
            == "it isn't the version macOS has a record of installing")

        // A record alone is enough to offer the package, and not enough to take it unasked.
        guard case .installed(let text, let apps, let receipt) = verdict(package, receipts: ["com.example.pkg": "1.2"]) else {
            Issue.record("the receipt matches"); return
        }
        #expect(text == "macOS has a record of installing it")
        #expect(apps.isEmpty)
        #expect(receipt)

        // A package that names its app is judged by the app as well.
        let withApp = InstallerContents(
            apps: [BundledApp(bundleID: "com.example.app", name: "Example", version: "2.0")],
            packages: [PackageRef(id: "com.example.pkg", version: nil)])
        guard case .installed(_, let found, let onlyReceipt) = verdict(withApp, receipts: ["com.example.pkg": "9"]) else {
            Issue.record("app and receipt are both there"); return
        }
        #expect(found.count == 1)
        #expect(!onlyReceipt)
        #expect(kept(verdict(withApp)) == "macOS has no record of it being installed")
    }

    @Test func anAppIsNeverProofOfItsOwnInstallation() {
        let contents = InstallerContents(apps: [BundledApp(bundleID: "com.example.app", name: "Example", version: "2.0")])
        let own = PathSafety.canonicalPath(box.url("Applications/Example.app").path)
        let judged = InstallerRules.verdict(
            for: .contents(contents), installed: InstalledApps.index(in: [box.url("Applications")]),
            receiptVersion: { _ in nil }, ignoringCopyAt: own)
        #expect(kept(judged) == "Example isn't in your Applications folder")
    }

    // MARK: Finding

    @Test func installedAppsAreIndexedOneFolderDeep() throws {
        try box.app("Applications/Vendor/Suite/Deep.app", id: "com.example.deep", version: "1")
        try box.file("Applications/Broken.app/Contents/readme.txt")
        let index = InstalledApps.index(in: [box.url("Applications"), box.url("NoSuchFolder")])
        #expect(Set(index.keys) == ["com.example.app", "com.example.tool"])
        #expect(index["com.example.tool"]?.first?.app.version == "1.4")
    }

    @Test func looksInDownloadsAndDesktopAndTheOrganisersOwnFolders() throws {
        for name in ["Example.dmg", "Example-3.dmg", "Stranger.dmg", "Photos.dmg", "Bundle.dmg", "Locked.dmg", "Tool.zip"] {
            try box.file("Downloads/\(name)", bytes: 1_000 + name.count)
        }
        try box.file("Downloads/Installers/Old.dmg", bytes: 500)             // made by the organizer
        try box.file("Downloads/installers/2026-11/Older.dmg", bytes: 400)   // …by type, then month
        try box.file("Downloads/Installers/2026-11/Extra/Deep.dmg", bytes: 300)
        try box.file("Downloads/My Project/Mine.dmg", bytes: 300)            // the user's own folder
        try box.app("Downloads/My Project/Example.app", id: "com.example.app", version: "2.0")
        try box.app("Downloads/Installers/Example.app", id: "com.example.app", version: "2.0")
        try box.file("Downloads/.Hidden.dmg", bytes: 300)
        try box.file("Downloads/Unfinished.dmg", bytes: 300)
        try box.file("Downloads/Unfinished.dmg.part", bytes: 300)
        try box.file("Downloads/Partial.dmg.crdownload", bytes: 300)
        try box.symlink("Downloads/Link.dmg", to: box.url("Downloads/Example.dmg"))
        try box.file("Downloads/notes.txt")
        try box.file("Desktop/Desk.zip", bytes: 700)
        try box.file("Documents/Elsewhere.dmg", bytes: 300)                  // not a place installers are looked for
        try box.app("Downloads/Example.app", id: "com.example.app", version: "2.0", bytes: 8_000)
        try box.app("Downloads/Lonely.app", id: "com.example.lonely", version: "1.0")
        try box.file("Downloads/Empty.app/readme.txt")

        let before = box.everything()
        let scan = finder.scan()
        #expect(box.everything() == before)                                  // reading only

        #expect(scan.searched == [box.url("Downloads"), box.url("Desktop")])
        #expect(Set(scan.items.map(\.url.lastPathComponent)) == [
            "Example.dmg", "Example-3.dmg", "Stranger.dmg", "Photos.dmg", "Bundle.dmg", "Locked.dmg", "Tool.zip",
            "Old.dmg", "Older.dmg", "Desk.zip", "Example.app", "Lonely.app", "Empty.app",
        ])
        #expect(Set(scan.removable.map(\.url.lastPathComponent))
            == ["Example.dmg", "Tool.zip", "Old.dmg", "Older.dmg", "Desk.zip", "Example.app"])
        #expect(scan.confirmed.count == 6)
        #expect(scan.removableBytes == scan.removable.reduce(0) { $0 + $1.size })

        // The ones that can go come first, largest first.
        let leading = scan.items.prefix(6).filter { $0.isRemovable }
        #expect(leading.count == 6)
        #expect(scan.items.first?.url.lastPathComponent == "Example.app")
        #expect(item("Example.app", in: scan)?.kind == .appCopy)
        #expect((item("Example.app", in: scan)?.size ?? 0) > 8_000)

        #expect(item("Example.dmg", in: scan)?.explanation == "Example 2.0 is installed")
        #expect(item("Tool.zip", in: scan)?.explanation == "Tool 1.4 is installed")
        #expect(item("Example-3.dmg", in: scan)?.explanation == "it is newer than the Example you have installed")
        #expect(item("Stranger.dmg", in: scan)?.explanation == "Stranger isn't in your Applications folder")
        #expect(item("Photos.dmg", in: scan)?.explanation == "it doesn't contain an app")
        #expect(item("Bundle.dmg", in: scan)?.explanation == "it holds other files as well as the app")
        #expect(item("Locked.dmg", in: scan)?.explanation == "it is encrypted, so \(Brand.name) can't look inside")
        #expect(item("Lonely.app", in: scan)?.explanation == "Lonely isn't in your Applications folder")
        #expect(item("Empty.app", in: scan)?.explanation == "it isn't a complete app")
    }

    @Test func recognisesTheFoldersTheOrganiserMakes() {
        for name in ["Installers", "installers", "Archives", "3D Models", "2026-12", "1999-01"] {
            #expect(InstallerFinder.isOrganiserFolder(name), "\(name)")
        }
        for name in ["My Project", "2026", "2026-1", "26-12", "2026-12-14", "Installers 2", "abcd-ef"] {
            #expect(!InstallerFinder.isOrganiserFolder(name), "\(name)")
        }
    }

    @Test func anImageThatIsOpenIsLeftAloneAndNotOpenedAgain() throws {
        let image = try box.file("Downloads/Example.dmg", bytes: 900)
        let busy = FakeInspector(
            ["Example.dmg": FakeInspector.app("com.example.app", "2.0")],
            mounted: [PathSafety.canonicalPath(image.path)])
        let scan = InstallerFinder(home: box.home, applicationFolders: [box.url("Applications")], inspector: busy).scan()
        #expect(item("Example.dmg", in: scan)?.explanation == "it is open right now; eject it first")
        #expect(busy.looks.isEmpty)
    }

    @Test func anAppCopyThatIsRunningIsKept() throws {
        let copy = try box.app("Downloads/Example.app", id: "com.example.app", version: "2.0")
        #expect(item("Example.app", in: finder.scan())?.isRemovable == true)
        let scan = finder.scan(runningBundlePaths: [copy.path])
        #expect(item("Example.app", in: scan)?.explanation == "it is open right now")
    }

    @Test func whatWasFoundInsideIsRememberedUntilTheFileChanges() throws {
        let image = try box.file("Downloads/Example.dmg", bytes: 900)
        try box.file("Downloads/Locked.dmg", bytes: 900)
        _ = finder.scan()
        _ = finder.scan()
        // The image that could be read was opened once; the failure is tried again each time.
        #expect(inspector.looks.filter { $0 == "Example.dmg" }.count == 1)
        #expect(inspector.looks.filter { $0 == "Locked.dmg" }.count == 2)

        try Data(repeating: 1, count: 950).write(to: image)
        _ = finder.scan()
        #expect(inspector.looks.filter { $0 == "Example.dmg" }.count == 2)
    }

    @Test func scanningCanBeStopped() throws {
        try box.file("Downloads/Example.dmg", bytes: 900)
        let scan = finder.scan(isCancelled: { true })
        #expect(scan.wasCancelled)
        #expect(scan.items.isEmpty)
    }

    // MARK: Removing

    @Test func removalGoesToTheTrashAndOnlyForConfirmedInstallers() throws {
        try box.file("Downloads/Example.dmg", bytes: 900)
        try box.file("Downloads/Stranger.dmg", bytes: 800)
        try box.app("Downloads/Example.app", id: "com.example.app", version: "2.0")
        let scan = finder.scan()

        // Everything is handed over, including what should be kept.
        let report = remover.remove(scan.items, runningBundlePaths: [])
        #expect(Set(report.removed.map(\.item.url.lastPathComponent)) == ["Example.dmg", "Example.app"])
        #expect(report.skipped.map(\.reason) == ["\(Brand.name) couldn't confirm that its app is installed"])
        #expect(report.bytesMovedToTrash == report.removed.reduce(0) { $0 + $1.item.size })

        #expect(!box.exists("Downloads/Example.dmg"))
        #expect(!box.exists("Downloads/Example.app"))
        #expect(box.exists("Downloads/Stranger.dmg"))
        #expect(box.exists(".Trash/Example.dmg"))
        #expect(box.exists(".Trash/Example.app/Contents/Info.plist"))
        #expect(box.exists("Applications/Example.app/Contents/Info.plist"))    // the installed app is untouched
    }

    @Test func eachInstallerIsCheckedAgainJustBeforeItGoes() throws {
        try box.file("Downloads/Example.dmg", bytes: 900)
        try box.file("Downloads/Old.dmg", bytes: 900)
        try box.file("Downloads/Mine.dmg", bytes: 900)
        try box.file("Downloads/Hidden.dmg", bytes: 900)
        let copy = try box.app("Downloads/Example.app", id: "com.example.app", version: "2.0")
        let scan = finder.scan()
        #expect(scan.removable.count == 5)

        try Data(repeating: 7, count: 901).write(to: box.url("Downloads/Example.dmg"))      // rewritten
        try FileManager.default.removeItem(at: box.url("Downloads/Old.dmg"))                   // gone
        try FileManager.default.removeItem(at: box.url("Downloads/Mine.dmg"))                  // swapped for a link
        try box.symlink("Downloads/Mine.dmg", to: box.url("Documents"))

        let report = remover.remove(scan.removable, runningBundlePaths: [copy.path])
        #expect(report.removed.map(\.item.url.lastPathComponent) == ["Hidden.dmg"])
        let reasons = Dictionary(uniqueKeysWithValues: report.skipped.map { ($0.item.url.lastPathComponent, $0.reason) })
        #expect(reasons["Example.dmg"] == "it changed after it was checked")
        #expect(reasons["Old.dmg"] == "it is no longer there")
        #expect(reasons["Mine.dmg"] == "it changed after it was checked")
        #expect(reasons["Example.app"] == "it is open right now")
        #expect(box.exists("Downloads/Example.app/Contents/Info.plist"))
    }

    @Test func anInstallerIsKeptOnceItsAppHasBeenUninstalled() throws {
        try box.file("Downloads/Example.dmg", bytes: 900)
        let scan = finder.scan()
        try FileManager.default.removeItem(at: box.url("Applications/Example.app"))

        let report = remover.remove(scan.removable, runningBundlePaths: [])
        #expect(report.removed.isEmpty)
        #expect(report.skipped.first?.reason == "the installed app is no longer there")
        #expect(box.exists("Downloads/Example.dmg"))
    }

    @Test func nothingOutsideTheSearchFoldersIsEverRemoved() throws {
        try box.file("Downloads/Example.dmg", bytes: 900)
        let scan = finder.scan()
        let narrow = InstallerRemover(trasher: FolderTrasher(directory: trash), searchFolders: [box.url("Desktop")])
        let report = narrow.remove(scan.removable, runningBundlePaths: [])
        #expect(report.removed.isEmpty)
        #expect(report.skipped.first?.reason == "it is outside the folders \(Brand.name) looks in")
        #expect(box.exists("Downloads/Example.dmg"))
    }

    // MARK: Package descriptions

    @Test func readsWhatAPackageSaysAboutItself() {
        let info = """
            <?xml version="1.0" encoding="utf-8"?>
            <pkg-info identifier="com.example.pkg" version="3.2" install-location="/Applications" auth="root">
                <payload numberOfFiles="7" installKBytes="3"/>
                <bundle path="./Example App.app" id="com.example.app" CFBundleShortVersionString="3.2" CFBundleVersion="320"/>
                <bundle path="./Example App.app/Contents/Library/LoginItems/Helper.app" id="com.example.helper" CFBundleShortVersionString="1.0"/>
                <bundle path="./Example App.app/Contents/Frameworks/Kit.framework" id="com.example.kit"/>
                <bundle-version><bundle id="com.example.app"/></bundle-version>
            </pkg-info>
            """
        let read = PackageManifest.read(Data(info.utf8))
        #expect(read.packages == [PackageRef(id: "com.example.pkg", version: "3.2")])
        #expect(read.apps == [BundledApp(bundleID: "com.example.app", name: "Example App", version: "3.2")])

        let distribution = """
            <installer-gui-script minSpecVersion="1">
                <pkg-ref id="com.example.pkg">
                    <bundle-version><bundle CFBundleShortVersionString="3.2" id="com.example.app" path="Example App.app"/></bundle-version>
                </pkg-ref>
                <choice id="default"><pkg-ref id="com.example.pkg"/></choice>
                <pkg-ref id="com.example.pkg" version="3.2" onConclusion="none">#example.pkg</pkg-ref>
                <pkg-ref id="com.example.extras"/>
            </installer-gui-script>
            """
        let product = PackageManifest.read(Data(distribution.utf8))
        #expect(product.packages == [
            PackageRef(id: "com.example.pkg", version: "3.2"), PackageRef(id: "com.example.extras", version: nil),
        ])
        #expect(product.apps.map(\.bundleID) == ["com.example.app"])

        #expect(PackageManifest.read(Data("not xml at all".utf8)).packages.isEmpty)
    }

    @Test func onlyAppsInTheirOwnRightCountAsWhatAPackageInstalls() {
        #expect(PackageManifest.appName(fromBundlePath: "./Probe App.app") == "Probe App")
        #expect(PackageManifest.appName(fromBundlePath: "Applications/Foo.app") == "Foo")
        #expect(PackageManifest.appName(fromBundlePath: "./Foo.app/Contents/Library/LoginItems/Helper.app") == nil)
        #expect(PackageManifest.appName(fromBundlePath: "./Foo.app/Contents/Frameworks/Kit.framework") == nil)
        #expect(PackageManifest.appName(fromBundlePath: "./Library/Audio/Plug-Ins/Thing.component") == nil)
        #expect(PackageManifest.appName(fromBundlePath: "") == nil)
    }

    @Test func memberNamesAreNeverReadAsPatterns() {
        #expect(SystemInstallerInspector.escaped("Plain App.app/Contents/Info.plist") == "Plain App.app/Contents/Info.plist")
        #expect(SystemInstallerInspector.escaped("A[1]*?.app") == #"A\[1\]\*\?.app"#)
    }
}

/// Runs the real macOS tools on small installers built for the occasion. These are
/// the only tests that open a disk image, so they run one at a time.
@Suite("Installers, with the system's own tools", .serialized)
struct SystemInstallerTests {
    let box: Sandbox
    let inspector = SystemInstallerInspector()
    var work: URL { box.base.appendingPathComponent("build", isDirectory: true) }

    init() throws {
        box = try Sandbox()
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    @discardableResult
    private func run(_ tool: String, _ arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// A folder holding one small app, to be turned into an installer.
    private func source(_ name: String, app: String = "Probe App", version: String = "3.2") throws -> URL {
        let folder = work.appendingPathComponent(name, isDirectory: true)
        let bundle = folder.appendingPathComponent("\(app).app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": "\(Brand.identifierPrefix).fixture.probe", "CFBundleName": app,
            "CFBundleShortVersionString": version, "CFBundlePackageType": "APPL",
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: bundle.appendingPathComponent("Info.plist"))
        try Data(repeating: 0x55, count: 4_000).write(to: bundle.appendingPathComponent("MacOS/\(app)"))
        return folder
    }

    private func image(of folder: URL, at destination: URL) throws {
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        #expect(try run("/usr/bin/hdiutil", [
            "create", "-quiet", "-srcfolder", folder.path, "-volname", "Probe", "-format", "UDZO", destination.path,
        ]) == 0)
    }

    private func leftovers() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? [])
            .filter { $0.hasPrefix("\(Brand.command)-image-") || $0.hasPrefix("\(Brand.command)-package-") }
    }

    @Test func looksInsideADiskImageAndClosesItAgain() throws {
        // Laid out like a real installer: the app and a shortcut to /Applications.
        let folder = try source("plain")
        try FileManager.default.createSymbolicLink(
            atPath: folder.appendingPathComponent("Applications").path, withDestinationPath: "/Applications")
        let plain = work.appendingPathComponent("plain.dmg")
        try image(of: folder, at: plain)

        let before = leftovers()
        #expect(inspector.inspectDiskImage(plain) == .contents(InstallerContents(
            apps: [BundledApp(bundleID: "\(Brand.identifierPrefix).fixture.probe", name: "Probe App", version: "3.2")])))
        // Closed again, and nothing left behind.
        #expect(!inspector.mountedImagePaths().contains(PathSafety.canonicalPath(plain.path)))
        #expect(leftovers() == before)
        // The image itself is untouched.
        #expect(PathSafety.status(of: plain)?.isRegularFile == true)
    }

    @Test func noticesWhatElseADiskImageHolds() throws {
        let folder = try source("extras")
        try Data("read me".utf8).write(to: folder.appendingPathComponent("Read Me.txt"))
        let extras = work.appendingPathComponent("extras.dmg")
        try image(of: folder, at: extras)
        guard case .contents(let contents) = inspector.inspectDiskImage(extras) else {
            Issue.record("the image should be readable"); return
        }
        #expect(contents.apps.count == 1)
        #expect(contents.hasOtherFiles)

        let papers = work.appendingPathComponent("papers", isDirectory: true)
        try FileManager.default.createDirectory(at: papers, withIntermediateDirectories: true)
        try Data("private".utf8).write(to: papers.appendingPathComponent("Notes.txt"))
        let documents = work.appendingPathComponent("Notes.dmg")
        try image(of: papers, at: documents)
        guard case .contents(let other) = inspector.inspectDiskImage(documents) else {
            Issue.record("the image should be readable"); return
        }
        #expect(other.apps.isEmpty)
        #expect(leftovers().isEmpty || !leftovers().contains { $0.hasPrefix("\(Brand.command)-image-") })
    }

    @Test func aFileThatOnlyLooksLikeAnInstallerIsUnreadable() throws {
        let fake = work.appendingPathComponent("fake.dmg")
        try Data("this is not a disk image".utf8).write(to: fake)
        #expect(inspector.inspectDiskImage(fake) == .unreadable("it couldn't be read as a disk image"))

        let zip = work.appendingPathComponent("fake.zip")
        try Data("this is not a zip archive".utf8).write(to: zip)
        #expect(inspector.inspectArchive(zip) == .unreadable("it couldn't be read as a zip archive"))

        let package = work.appendingPathComponent("fake.pkg")
        try Data("this is not a package".utf8).write(to: package)
        #expect(inspector.inspectPackage(package) == .unreadable("\(Brand.name) couldn't tell what it installs"))
        #expect(!leftovers().contains { $0.hasPrefix("\(Brand.command)-package-") })
    }

    @Test func looksInsideAZipWithoutUnpackingIt() throws {
        // A name full of characters that mean something to `unzip`.
        let folder = try source("zipped", app: "Probe [x] App")
        let archive = work.appendingPathComponent("probe.zip")
        #expect(try run("/usr/bin/ditto", [
            "-c", "-k", "--sequesterRsrc", "--keepParent", folder.appendingPathComponent("Probe [x] App.app").path,
            archive.path,
        ]) == 0)
        #expect(inspector.inspectArchive(archive) == .contents(InstallerContents(
            apps: [BundledApp(bundleID: "\(Brand.identifierPrefix).fixture.probe", name: "Probe [x] App", version: "3.2")])))

        // The same app with a document next to it is more than an installer.
        try Data("read me".utf8).write(to: folder.appendingPathComponent("Read Me.txt"))
        let mixed = work.appendingPathComponent("mixed.zip")
        #expect(try run("/usr/bin/ditto", ["-c", "-k", folder.path, mixed.path]) == 0)
        guard case .contents(let contents) = inspector.inspectArchive(mixed) else {
            Issue.record("the archive should be readable"); return
        }
        #expect(contents.apps.count == 1)
        #expect(contents.hasOtherFiles)
        #expect(work.appendingPathComponent("Probe [x] App.app").path.isEmpty == false)
        #expect(PathSafety.status(of: work.appendingPathComponent("Info.plist")) == nil)   // nothing was unpacked
    }

    @Test func readsAPackageWithoutInstallingIt() throws {
        let folder = try source("packaged")
        let package = work.appendingPathComponent("probe.pkg")
        #expect(try run("/usr/bin/pkgbuild", [
            "--quiet", "--root", folder.path, "--identifier", "\(Brand.identifierPrefix).fixture.probe.pkg", "--version", "3.2",
            "--install-location", "/Applications", package.path,
        ]) == 0)

        #expect(inspector.inspectPackage(package) == .contents(InstallerContents(
            apps: [BundledApp(bundleID: "\(Brand.identifierPrefix).fixture.probe", name: "Probe App", version: "3.2")],
            packages: [PackageRef(id: "\(Brand.identifierPrefix).fixture.probe.pkg", version: "3.2")])))
        // It was only read: macOS has no record of this package.
        #expect(inspector.receiptVersion(forPackage: "\(Brand.identifierPrefix).fixture.probe.pkg") == nil)
        #expect(!leftovers().contains { $0.hasPrefix("\(Brand.command)-package-") })
    }

    @Test func theWholeJourneyWithRealInstallers() throws {
        try box.app("Applications/Probe App.app", id: "\(Brand.identifierPrefix).fixture.probe", version: "3.2")
        let folder = try source("journey")
        try image(of: folder, at: box.url("Downloads/Probe.dmg"))
        #expect(try run("/usr/bin/ditto", [
            "-c", "-k", "--keepParent", folder.appendingPathComponent("Probe App.app").path, box.url("Downloads/Probe.zip").path,
        ]) == 0)
        #expect(try run("/usr/bin/pkgbuild", [
            "--quiet", "--root", folder.path, "--identifier", "\(Brand.identifierPrefix).fixture.probe.pkg", "--version", "3.2",
            "--install-location", "/Applications", box.url("Downloads/Probe.pkg").path,
        ]) == 0)
        let newer = try source("newer", version: "4.0")
        try image(of: newer, at: box.url("Downloads/Probe 4.dmg"))

        let environment = SweepEnvironment(home: box.home, sandbox: true)
        let scan = environment.installers.scan()
        #expect(Set(scan.confirmed.map(\.url.lastPathComponent)) == ["Probe.dmg", "Probe.zip"])
        let kept = Dictionary(uniqueKeysWithValues: scan.kept.map { ($0.url.lastPathComponent, $0.explanation) })
        #expect(kept["Probe 4.dmg"] == "it is newer than the Probe App you have installed")
        #expect(kept["Probe.pkg"] == "macOS has no record of it being installed")

        var settings = SweepSettings()
        settings.automation.setEnabled(.installers, true)
        let entry = environment.runner.run(
            [.installers], settings: settings, trigger: "test", apply: true, context: nothingRunning())
        #expect(entry.outcomes.first?.count == 2)
        #expect(box.names(in: "Downloads") == ["Probe 4.dmg", "Probe.pkg"])
        #expect(box.names(in: ".Trash") == ["Probe.dmg", "Probe.zip"])
        #expect(inspector.mountedImagePaths().allSatisfy { !$0.hasPrefix(box.base.path) })
    }
}
