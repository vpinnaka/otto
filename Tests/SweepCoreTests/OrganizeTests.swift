import Foundation
import Testing
@testable import SweepCore

@Suite("Organize")
struct OrganizeTests {
    let box: Sandbox
    let engine: OrganizeEngine
    let history: OrganizeHistory
    var downloads: URL { box.url("Downloads") }

    init() throws {
        box = try Sandbox()
        for name in [
            "photo.jpg", "clip.mp4", "song.mp3", "report.pdf", "sheet.xlsx", "backup.tar.gz",
            "setup.dmg", "script.py", "model.stl", "mystery.qqzx", "README", ".hidden",
            "movie.mkv.crdownload", "big.iso", "big.iso.part",
        ] {
            try box.file("Downloads/\(name)", "contents of \(name)")
        }
        try box.file("Downloads/Projects/inner.jpg", "nested")
        try box.symlink("Downloads/link.jpg", to: box.url("Downloads/photo.jpg"))

        engine = OrganizeEngine(home: box.home, calendar: utcCalendar)
        history = OrganizeHistory(directory: box.base.appendingPathComponent("history"))
    }

    private func relative(_ url: URL) -> String {
        String(url.path.dropFirst(downloads.path.count + 1))
    }

    // MARK: Classification

    @Test func classifierKnowsCommonTypes() {
        let classifier = FileClassifier.standard
        let expected: [String: FileKind] = [
            "a.jpg": .images, "a.HEIC": .images, "a.mov": .videos, "a.flac": .audio, "a.docx": .documents,
            "a.csv": .spreadsheets, "a.pptx": .presentations, "a.zip": .archives, "a.tar.gz": .archives,
            "a.pkg": .installers, "a.swift": .code, "a.json": .code, "a.usdz": .models,
        ]
        for (name, kind) in expected {
            #expect(classifier.kind(ofFileNamed: name) == kind, "\(name)")
        }
        #expect(classifier.kind(ofFileNamed: "a.qqzx") == nil)
        #expect(classifier.kind(ofFileNamed: "README") == nil)
        #expect(classifier.kind(ofFileNamed: ".gitignore") == nil)
    }

    @Test func classifierFallsBackToWhatMacOSKnows() {
        // Not in Otto's own table, but a system-declared image type.
        #expect(FileClassifier.extensions.values.allSatisfy { !$0.contains("jp2") })
        #expect(FileClassifier.standard.kind(ofFileNamed: "scan.jp2") == .images)
    }

    @Test func spotsUnfinishedDownloads() {
        let classifier = FileClassifier.standard
        let siblings = Set(["big.iso", "big.iso.part", "done.zip"].map(FileNaming.key))
        #expect(classifier.isUnfinishedDownload("movie.mkv.crdownload", siblingKeys: siblings))
        #expect(classifier.isUnfinishedDownload("big.iso.part", siblingKeys: siblings))
        #expect(classifier.isUnfinishedDownload("big.iso", siblingKeys: siblings))
        #expect(!classifier.isUnfinishedDownload("done.zip", siblingKeys: siblings))
    }

    // MARK: Plan

    @Test func planSortsByTypeAndLeavesEverythingElseAlone() throws {
        let plan = try engine.plan(for: downloads)
        let moves = Dictionary(uniqueKeysWithValues: plan.moves.map { ($0.source.lastPathComponent, relative($0.destination)) })

        #expect(moves == [
            "photo.jpg": "Images/photo.jpg", "clip.mp4": "Videos/clip.mp4", "song.mp3": "Audio/song.mp3",
            "report.pdf": "Documents/report.pdf", "sheet.xlsx": "Spreadsheets/sheet.xlsx",
            "backup.tar.gz": "Archives/backup.tar.gz", "setup.dmg": "Installers/setup.dmg",
            "script.py": "Code/script.py", "model.stl": "3D Models/model.stl",
        ])

        let skipped = Dictionary(uniqueKeysWithValues: plan.leftAlone.map { ($0.url.lastPathComponent, $0.reason) })
        #expect(skipped == [
            ".hidden": .hidden, "Projects": .folder, "link.jpg": .symbolicLink,
            "movie.mkv.crdownload": .unfinishedDownload, "big.iso": .unfinishedDownload,
            "big.iso.part": .unfinishedDownload, "mystery.qqzx": .unrecognizedType, "README": .unrecognizedType,
        ])
        #expect(plan.newFolders.map(relative).sorted() == [
            "3D Models", "Archives", "Audio", "Code", "Documents", "Images", "Installers", "Spreadsheets", "Videos",
        ])
    }

    @Test func planningChangesNothing() throws {
        let before = box.allFiles(in: "Downloads")
        _ = try engine.plan(for: downloads, options: OrganizeOptions(layout: .byKindThenMonth, moveUnrecognized: true))
        #expect(box.allFiles(in: "Downloads") == before)
        #expect(box.names(in: "Downloads").contains("Images") == false)
    }

    @Test func unrecognisedFilesGoToOtherOnlyWhenAsked() throws {
        let plan = try engine.plan(for: downloads, options: OrganizeOptions(moveUnrecognized: true))
        let other = plan.moves.filter { $0.kind == .other }.map { relative($0.destination) }.sorted()
        #expect(other == ["Other/README", "Other/mystery.qqzx"])
        // Hidden files and unfinished downloads still stay put.
        #expect(plan.leftAlone.contains { $0.reason == .hidden })
        #expect(plan.leftAlone.filter { $0.reason == .unfinishedDownload }.count == 3)
    }

    // MARK: Apply

    @Test func applyMovesFilesAndDeletesNothing() throws {
        let before = box.allFiles(in: "Downloads").map { ($0 as NSString).lastPathComponent }.sorted()
        let plan = try engine.plan(for: downloads)
        let report = engine.apply(plan, history: history)

        #expect(report.failed.isEmpty)
        #expect(report.moved.count == 9)
        #expect(report.createdFolders.count == 9)
        #expect(report.recordID != nil)

        // Same set of files, none lost, none invented.
        let after = box.allFiles(in: "Downloads").map { ($0 as NSString).lastPathComponent }.sorted()
        #expect(after == before)
        #expect(box.text("Downloads/Images/photo.jpg") == "contents of photo.jpg")
        #expect(!box.exists("Downloads/photo.jpg"))
        // Untouched: subfolders, hidden files, links, unknown types, unfinished downloads.
        #expect(box.text("Downloads/Projects/inner.jpg") == "nested")
        for name in [".hidden", "link.jpg", "mystery.qqzx", "README", "movie.mkv.crdownload", "big.iso", "big.iso.part"] {
            #expect(box.exists("Downloads/\(name)"), "\(name)")
        }
    }

    @Test func aSecondRunFindsNothingToDo() throws {
        _ = engine.apply(try engine.plan(for: downloads))
        let again = try engine.plan(for: downloads)
        #expect(again.isEmpty)
        #expect(again.newFolders.isEmpty)
    }

    @Test func nameClashesKeepBothFiles() throws {
        try box.file("Downloads/Images/photo.jpg", "already here")
        try box.file("Downloads/Images/photo (2).jpg", "also here")

        let plan = try engine.plan(for: downloads)
        let move = try #require(plan.moves.first { $0.source.lastPathComponent == "photo.jpg" })
        #expect(relative(move.destination) == "Images/photo (3).jpg")
        #expect(move.isRenamed)

        _ = engine.apply(plan)
        #expect(box.text("Downloads/Images/photo.jpg") == "already here")
        #expect(box.text("Downloads/Images/photo (2).jpg") == "also here")
        #expect(box.text("Downloads/Images/photo (3).jpg") == "contents of photo.jpg")
    }

    @Test func aClashThatAppearsAfterThePreviewIsStillNotOverwritten() throws {
        let plan = try engine.plan(for: downloads)
        try box.file("Downloads/Images/photo.jpg", "arrived after the preview")

        let report = engine.apply(plan)
        #expect(report.failed.isEmpty)
        #expect(box.text("Downloads/Images/photo.jpg") == "arrived after the preview")
        #expect(box.text("Downloads/Images/photo (2).jpg") == "contents of photo.jpg")
    }

    @Test func filesThatChangeAfterThePreviewStayWhereTheyAre() throws {
        let plan = try engine.plan(for: downloads)
        try box.file("Downloads/clip.mp4", "still being written, and now longer")

        let report = engine.apply(plan)
        #expect(report.failed.map(\.file.lastPathComponent) == ["clip.mp4"])
        #expect(box.exists("Downloads/clip.mp4"))
        #expect(!box.exists("Downloads/Videos/clip.mp4"))
        #expect(report.moved.count == 8)
    }

    @Test func aLinkStandingInForADestinationFolderIsNotFollowed() throws {
        let elsewhere = box.base.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try box.symlink("Downloads/Images", to: elsewhere)

        let report = engine.apply(try engine.plan(for: downloads))
        #expect(report.failed.map(\.file.lastPathComponent) == ["photo.jpg"])
        #expect(box.exists("Downloads/photo.jpg"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
    }

    @Test func applyCanBeLimitedToChosenFiles() throws {
        let plan = try engine.plan(for: downloads)
        let chosen = Set(plan.moves.filter { $0.kind == .images || $0.kind == .audio }.map(\.id))

        let report = engine.apply(plan, only: chosen)
        #expect(report.moved.count == 2)
        #expect(box.exists("Downloads/Images/photo.jpg") && box.exists("Downloads/Audio/song.mp3"))
        #expect(box.exists("Downloads/report.pdf"))
        #expect(!box.exists("Downloads/Documents"))
    }

    @Test func monthLayoutsUseTheCreationDate() throws {
        try box.setCreated("Downloads/photo.jpg", day(2024, 3, 15))
        try box.setCreated("Downloads/song.mp3", day(2025, 11, 2))

        let nested = try engine.plan(for: downloads, options: OrganizeOptions(layout: .byKindThenMonth))
        let nestedMoves = Dictionary(uniqueKeysWithValues: nested.moves.map { ($0.source.lastPathComponent, relative($0.destination)) })
        #expect(nestedMoves["photo.jpg"] == "Images/2024-03/photo.jpg")
        #expect(nestedMoves["song.mp3"] == "Audio/2025-11/song.mp3")
        #expect(nested.newFolders.map(relative).contains("Images/2024-03"))

        let flat = try engine.plan(for: downloads, options: OrganizeOptions(layout: .byMonth))
        let flatMoves = Dictionary(uniqueKeysWithValues: flat.moves.map { ($0.source.lastPathComponent, relative($0.destination)) })
        #expect(flatMoves["photo.jpg"] == "2024-03/photo.jpg")

        let report = engine.apply(nested, history: history)
        #expect(report.failed.isEmpty)
        #expect(box.exists("Downloads/Images/2024-03/photo.jpg"))
        // Month folders are folders, so the next run leaves them alone.
        #expect(try engine.plan(for: downloads, options: OrganizeOptions(layout: .byKindThenMonth)).isEmpty)
    }

    // MARK: Undo

    @Test func undoPutsEverythingBack() throws {
        let before = box.allFiles(in: "Downloads")
        let namesBefore = box.names(in: "Downloads")
        let report = engine.apply(
            try engine.plan(for: downloads, options: OrganizeOptions(layout: .byKindThenMonth)), history: history)

        let recordID = try #require(report.recordID)
        let record = try #require(history.record(recordID))
        #expect(record.moves.count == 9 && record.canUndo)
        #expect(history.latestUndoable(in: downloads)?.id == record.id)

        let undone = engine.undo(record, history: history)
        #expect(undone.restored.count == 9)
        #expect(undone.skipped.isEmpty && undone.keptFolders.isEmpty)
        #expect(box.allFiles(in: "Downloads") == before)
        #expect(box.names(in: "Downloads") == namesBefore)
        #expect(history.record(record.id)?.canUndo == false)
        #expect(history.latestUndoable(in: downloads) == nil)
    }

    @Test func undoNeverOverwritesAndKeepsFoldersThatGainedFiles() throws {
        let report = engine.apply(try engine.plan(for: downloads), history: history)
        let recordID = try #require(report.recordID)
        let record = try #require(history.record(recordID))

        try box.file("Downloads/report.pdf", "a newer download with the same name")
        try box.file("Downloads/Images/added-later.png", "the user put this here")
        try FileManager.default.removeItem(at: box.url("Downloads/Audio/song.mp3"))
        try box.file("Downloads/Audio/song.mp3", "a different file under the old name")

        let undone = engine.undo(record, history: history)

        #expect(Set(undone.skipped.map(\.file.lastPathComponent)) == ["report.pdf", "song.mp3"])
        #expect(box.text("Downloads/report.pdf") == "a newer download with the same name")
        #expect(box.text("Downloads/Documents/report.pdf") == "contents of report.pdf")
        #expect(box.text("Downloads/Audio/song.mp3") == "a different file under the old name")
        #expect(box.text("Downloads/photo.jpg") == "contents of photo.jpg")
        #expect(box.text("Downloads/Images/added-later.png") == "the user put this here")
        #expect(Set(undone.keptFolders.map(\.lastPathComponent)) == ["Audio", "Documents", "Images"])
        #expect(undone.removedFolders.count == 6)
    }

    @Test func historyListsRunsNewestFirstAndForgetsTheOldest() throws {
        let short = OrganizeHistory(directory: box.base.appendingPathComponent("short-history"), limit: 2)
        for (index, name) in ["one.jpg", "two.jpg", "three.jpg"].enumerated() {
            let journal = short.openJournal(
                root: box.url("Desktop"), layout: .byKind,
                date: Date(timeIntervalSince1970: 1_700_000_000 + Double(index)))
            #expect(!journal.hasEntries)
            journal.createdFolder(box.url("Desktop/Images"))
            journal.moved(from: box.url("Desktop/\(name)"), to: box.url("Desktop/Images/\(name)"), inode: 42)
            #expect(journal.hasEntries)
        }
        let records = short.records()
        #expect(records.count == 2)
        #expect(records.map { $0.moves[0].from.lastPathComponent } == ["three.jpg", "two.jpg"])
        #expect(records[0].moves[0].inode == 42)
        #expect(records[0].createdFolders.map(\.lastPathComponent) == ["Images"])
        #expect(records[0].layout == "byKind")
    }

    @Test func aRunThatMovesNothingLeavesNoHistory() throws {
        try box.folder("Pictures")
        let report = engine.apply(try engine.plan(for: box.url("Pictures")), history: history)
        #expect(report.recordID == nil)
        #expect(history.records().isEmpty)
    }

    // MARK: Which folders

    @Test func refusesFoldersItShouldNotReorganise() throws {
        try box.folder("Library/Caches")
        try box.folder(".Trash")
        try box.folder(".config/tool")
        try box.folder("Applications/Thing.app/Contents")
        try box.folder("Code/project/.git")
        try box.folder("Code/project/Sources")
        let outside = box.base.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)

        func rejection(_ url: URL) -> FolderRejection? {
            do { _ = try engine.plan(for: url); return nil } catch { return error as? FolderRejection }
        }

        #expect(rejection(box.home) == .homeFolder)
        #expect(rejection(box.base) == .containsHomeFolder)
        #expect(rejection(URL(fileURLWithPath: "/")) == .containsHomeFolder)
        #expect(rejection(box.url("Library")) == .library)
        #expect(rejection(box.url("Library/Caches")) == .library)
        #expect(rejection(box.url(".Trash")) == .trash)
        #expect(rejection(box.url(".config/tool")) == .hiddenLocation)
        #expect(rejection(box.url("Applications/Thing.app/Contents")) == .insidePackage("Thing.app"))
        #expect(rejection(box.url("Code/project")) == .sourceRepository)
        #expect(rejection(box.url("Code/project/Sources")) == .sourceRepository)
        #expect(rejection(outside) == .outsideUserSpace)
        #expect(rejection(URL(fileURLWithPath: "/usr/lib")) == .outsideUserSpace)
        #expect(rejection(box.url("Nowhere")) == .notFound)
        #expect(rejection(box.url("Downloads/photo.jpg")) == .notAFolder)

        #expect(rejection(downloads) == nil)
        #expect(rejection(box.url("Code")) == nil)
    }

    @Test func aFolderReplacedByALinkAfterThePreviewIsLeftAlone() throws {
        try box.folder("Documents")
        let plan = try engine.plan(for: downloads)
        try FileManager.default.moveItem(at: downloads, to: box.url("Downloads-moved"))
        try box.symlink("Downloads", to: box.url("Documents"))

        let report = engine.apply(plan, history: history)
        #expect(report.moved.isEmpty)
        #expect(report.failed.count == plan.moves.count)
        #expect(box.names(in: "Documents").isEmpty)
        #expect(box.exists("Downloads-moved/photo.jpg"))
    }
}
