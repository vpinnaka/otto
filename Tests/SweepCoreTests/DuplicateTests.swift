import Foundation
import Testing
@testable import SweepCore

@Suite("Duplicates")
struct DuplicateTests {
    let box: Sandbox
    let finder: DuplicateFinder
    let remover: DuplicateRemover
    let bin: URL
    /// Small fixture files, so the size floor is switched off unless a test is about it.
    let anySize = DuplicateOptions(minimumSize: 1)
    var documents: URL { box.url("Documents") }

    init() throws {
        box = try Sandbox()
        try box.folder("Documents")
        finder = DuplicateFinder(home: box.home)
        bin = box.base.appendingPathComponent("bin", isDirectory: true)
        remover = DuplicateRemover(trasher: FolderTrasher(directory: bin))
    }

    private func names(_ group: DuplicateGroup) -> [String] {
        group.files.map { String($0.url.path.dropFirst(box.home.path.count + 1)) }.sorted()
    }

    /// A buffer that is identical for the first `shared` bytes and then filled with `tail`.
    private func blob(_ count: Int, tail: UInt8, shared: Int) -> Data {
        var data = Data(repeating: 0x2E, count: count)
        for index in shared..<count { data[index] = tail }
        return data
    }

    // MARK: Finding

    @Test func findsIdenticalFilesWhereverTheyAre() throws {
        try box.file("Documents/A/report.pdf", "the same bytes")
        try box.file("Documents/B/deep/copy of report.pdf", "the same bytes")
        try box.file("Documents/C/other.pdf", "not the same!!")        // same length, different bytes
        try box.file("Documents/C/unique.txt", "one of a kind")

        let result = try finder.scan([documents], options: anySize)
        #expect(result.groups.count == 1)
        #expect(names(result.groups[0]) == ["Documents/A/report.pdf", "Documents/B/deep/copy of report.pdf"])
        #expect(result.groups[0].size == 14)
        #expect(result.reclaimableBytes == 14)
        #expect(result.duplicateCount == 1)
        #expect(result.stats.filesExamined == 4)
        #expect(!result.wasCancelled)
    }

    @Test func scanningChangesNothing() throws {
        try box.file("Documents/a.txt", "twin")
        try box.file("Documents/b.txt", "twin")
        let before = box.allFiles(in: "")
        _ = try finder.scan([documents], options: anySize)
        #expect(box.allFiles(in: "") == before)
    }

    @Test func largeFilesThatDifferOnlyNearTheEndAreNotDuplicates() throws {
        let size = DuplicateFinder.headLength * 3
        try box.file("Documents/one.bin", data: blob(size, tail: 0x01, shared: size - 1))
        try box.file("Documents/two.bin", data: blob(size, tail: 0x02, shared: size - 1))
        try box.file("Documents/two-again.bin", data: blob(size, tail: 0x02, shared: size - 1))
        try box.file("Documents/early.bin", data: blob(size, tail: 0x03, shared: 10))

        let result = try finder.scan([documents])
        #expect(result.groups.count == 1)
        #expect(names(result.groups[0]) == ["Documents/two-again.bin", "Documents/two.bin"])
        #expect(result.groups[0].id.count == 64)
    }

    @Test func emptyAndSmallFilesAreIgnored() throws {
        try box.file("Documents/empty1", "")
        try box.file("Documents/empty2", "")
        try box.file("Documents/small1.txt", "tiny")
        try box.file("Documents/small2.txt", "tiny")
        try box.file("Documents/big1.bin", bytes: 2_000)
        try box.file("Documents/big2.bin", bytes: 2_000)

        let byDefault = try finder.scan([documents])
        #expect(byDefault.groups.map(names) == [["Documents/big1.bin", "Documents/big2.bin"]])
        #expect(byDefault.stats.skippedTooSmall == 4)

        let everything = try finder.scan([documents], options: anySize)
        #expect(everything.groups.count == 2)
        #expect(!everything.groups.flatMap(names).contains("Documents/empty1"))
    }

    @Test func hardLinksAreOneFileNotTwo() throws {
        let original = try box.file("Documents/original.bin", bytes: 3_000)
        try FileManager.default.linkItem(at: original, to: box.url("Documents/second-name.bin"))

        let linkedOnly = try finder.scan([documents])
        #expect(linkedOnly.groups.isEmpty)
        #expect(linkedOnly.stats.hardLinksCollapsed == 1)

        try box.file("Documents/real-copy.bin", bytes: 3_000)
        let withCopy = try finder.scan([documents])
        #expect(withCopy.groups.count == 1)
        #expect(withCopy.groups[0].files.count == 2)
        #expect(names(withCopy.groups[0]).contains("Documents/real-copy.bin"))
    }

    @Test func symbolicLinksAreNeverCandidates() throws {
        let real = try box.file("Documents/real.bin", bytes: 3_000)
        try box.symlink("Documents/alias.bin", to: real)
        try box.folder("Documents/Folder")
        try box.symlink("Documents/loop", to: documents)

        let result = try finder.scan([documents])
        #expect(result.groups.isEmpty)
        #expect(result.stats.skippedSymbolicLinks == 2)
    }

    @Test func hiddenFilesNeedOptingIn() throws {
        try box.file("Documents/visible.bin", bytes: 3_000)
        try box.file("Documents/.hidden.bin", bytes: 3_000)
        try box.file("Documents/.cache-dir/also.bin", bytes: 3_000)

        #expect(try finder.scan([documents]).groups.isEmpty)

        var options = DuplicateOptions()
        options.includeHidden = true
        options.excludedFolderNames = []
        let result = try finder.scan([documents], options: options)
        #expect(result.groups.first.map(names) == ["Documents/.cache-dir/also.bin", "Documents/.hidden.bin", "Documents/visible.bin"])
    }

    @Test func packagesAndDependencyFoldersAreNotOpened() throws {
        try box.file("Documents/a.bin", bytes: 3_000)
        try box.file("Documents/b.bin", bytes: 3_000)
        try box.file("Documents/Thing.app/Contents/Resources/c.bin", bytes: 3_000)
        try box.file("Documents/Photos Library.photoslibrary/originals/d.bin", bytes: 3_000)
        try box.file("Documents/site/node_modules/pkg/e.bin", bytes: 3_000)
        try box.file("Documents/site/venv/lib/f.bin", bytes: 3_000)

        let result = try finder.scan([documents])
        #expect(result.groups.map(names) == [["Documents/a.bin", "Documents/b.bin"]])

        // The dependency-folder list is an option; packages are skipped regardless.
        let lenient = try finder.scan([documents], options: DuplicateOptions(excludedFolderNames: []))
        #expect(lenient.groups.first?.files.count == 4)
    }

    @Test func overlappingFoldersAreWalkedOnce() throws {
        try box.file("Documents/A/x.bin", bytes: 3_000)
        try box.file("Documents/A/y.bin", bytes: 3_000)
        try box.symlink("Shortcut", to: documents)

        let result = try finder.scan([documents, box.url("Documents/A"), box.url("Shortcut"), documents])
        #expect(result.roots.map(\.path) == [documents.path])
        #expect(result.groups.count == 1)
        #expect(result.groups[0].files.count == 2)
    }

    @Test func scanningTheHomeFolderSkipsTrashLibraryAndDotFolders() throws {
        try box.file("Documents/keep.bin", bytes: 3_000)
        try box.file("Desktop/keep copy.bin", bytes: 3_000)
        try box.file(".Trash/keep.bin", bytes: 3_000)
        try box.file("Library/Application Support/App/keep.bin", bytes: 3_000)
        try box.file(".config/tool/keep.bin", bytes: 3_000)
        try box.file(".dotfile.bin", bytes: 3_000)

        for includeHidden in [false, true] {
            var options = DuplicateOptions()
            options.includeHidden = includeHidden
            let result = try finder.scan([box.home], options: options)
            #expect(result.groups.map(names) == [["Desktop/keep copy.bin", "Documents/keep.bin"]], "hidden: \(includeHidden)")
        }
    }

    @Test func refusesFoldersItShouldNotScan() throws {
        try box.folder(".Trash")
        #expect(throws: FolderRejection.library) { _ = try finder.scan([box.url("Library")]) }
        #expect(throws: FolderRejection.trash) { _ = try finder.scan([box.url(".Trash")]) }
        #expect(throws: FolderRejection.containsHomeFolder) { _ = try finder.scan([box.base]) }
        #expect(throws: FolderRejection.outsideUserSpace) { _ = try finder.scan([URL(fileURLWithPath: "/usr/lib")]) }
        #expect(throws: FolderRejection.notFound) { _ = try finder.scan([documents, box.url("Missing")]) }
    }

    @Test func cancellingReturnsNoGroups() throws {
        try box.file("Documents/a.bin", bytes: 3_000)
        try box.file("Documents/b.bin", bytes: 3_000)
        let result = try finder.scan([documents], isCancelled: { true })
        #expect(result.wasCancelled)
        #expect(result.groups.isEmpty)
    }

    // MARK: Choosing what to keep

    @Test func keepRulesPickOneCopyAndOfferTheRest() throws {
        try box.file("Documents/Archive/2019/old.bin", bytes: 3_000)
        try box.file("Documents/new.bin", bytes: 3_000)
        try box.file("Documents/Sub/middle.bin", bytes: 3_000)
        try box.setCreated("Documents/Archive/2019/old.bin", day(2019, 5, 1))
        try box.setCreated("Documents/Sub/middle.bin", day(2022, 5, 1))
        try box.setCreated("Documents/new.bin", day(2025, 5, 1))

        let groups = try finder.scan([documents]).groups
        let group = try #require(groups.first)
        #expect(group.files.map(\.url.lastPathComponent) == ["old.bin", "middle.bin", "new.bin"])
        #expect(group.keeper(by: .oldest).url.lastPathComponent == "old.bin")
        #expect(group.keeper(by: .newest).url.lastPathComponent == "new.bin")
        #expect(group.keeper(by: .shortestPath).url.lastPathComponent == "new.bin")

        for rule in KeepRule.allCases {
            let removals = group.suggestedRemovals(by: rule)
            #expect(removals.count == 2)
            #expect(!removals.contains(group.keeper(by: rule)))
        }
    }

    // MARK: Removing

    @Test func removingMovesOnlyTheChosenCopiesToTheTrash() throws {
        try box.file("Documents/keep.bin", bytes: 3_000)
        try box.file("Documents/copy 1.bin", bytes: 3_000)
        try box.file("Documents/copy 2.bin", bytes: 3_000)
        try box.file("Documents/unrelated.bin", bytes: 5_000)
        let groups = try finder.scan([documents]).groups
        let chosen: Set<String> = [box.url("Documents/copy 1.bin").path, box.url("Documents/copy 2.bin").path]

        let report = remover.remove(chosen, from: groups)

        #expect(report.removed.count == 2 && report.skipped.isEmpty)
        #expect(report.bytesMovedToTrash == 6_000)
        #expect(box.names(in: "Documents") == ["keep.bin", "unrelated.bin"])
        // Moved, not destroyed.
        #expect(try FileManager.default.contentsOfDirectory(atPath: bin.path).sorted() == ["copy 1.bin", "copy 2.bin"])
        #expect(report.removed.allSatisfy { $0.trashedTo != nil })
    }

    @Test func refusesToRemoveEveryCopyInAGroup() throws {
        try box.file("Documents/a.bin", bytes: 3_000)
        try box.file("Documents/b.bin", bytes: 3_000)
        try box.file("Documents/p.bin", bytes: 4_000)
        try box.file("Documents/q.bin", bytes: 4_000)
        let groups = try finder.scan([documents]).groups
        // Everything in the first pair, one of the second.
        let chosen: Set<String> = ["a.bin", "b.bin", "q.bin"].reduce(into: []) { $0.insert(box.url("Documents/\($1)").path) }

        let report = remover.remove(chosen, from: groups)

        #expect(report.removed.map(\.file.url.lastPathComponent) == ["q.bin"])
        #expect(Set(report.skipped.map(\.file.url.lastPathComponent)) == ["a.bin", "b.bin"])
        #expect(box.names(in: "Documents") == ["a.bin", "b.bin", "p.bin"])
    }

    @Test func removesNothingWhenTheCopyToKeepHasChangedOrGone() throws {
        try box.file("Documents/keep.bin", bytes: 3_000)
        try box.file("Documents/copy.bin", bytes: 3_000)
        let groups = try finder.scan([documents]).groups
        let chosen: Set<String> = [box.url("Documents/copy.bin").path]

        // Edited since the scan: the two are no longer known to be identical.
        try box.file("Documents/keep.bin", bytes: 3_000, fill: 0x42)
        var report = remover.remove(chosen, from: groups)
        #expect(report.removed.isEmpty && report.skipped.count == 1)
        #expect(box.exists("Documents/copy.bin"))

        // Gone altogether: "copy" is now the only one.
        try FileManager.default.removeItem(at: box.url("Documents/keep.bin"))
        report = remover.remove(chosen, from: groups)
        #expect(report.removed.isEmpty && report.skipped.count == 1)
        #expect(box.exists("Documents/copy.bin"))
    }

    @Test func leavesAloneCopiesThatChangedSinceTheScan() throws {
        try box.file("Documents/keep.bin", bytes: 3_000)
        try box.file("Documents/edited.bin", bytes: 3_000)
        try box.file("Documents/untouched.bin", bytes: 3_000)
        try box.file("Documents/vanished.bin", bytes: 3_000)
        let groups = try finder.scan([documents]).groups

        try box.file("Documents/edited.bin", bytes: 3_000, fill: 0x42)
        try FileManager.default.removeItem(at: box.url("Documents/vanished.bin"))
        let chosen: Set<String> = ["edited.bin", "untouched.bin", "vanished.bin"]
            .reduce(into: []) { $0.insert(box.url("Documents/\($1)").path) }

        let report = remover.remove(chosen, from: groups)
        #expect(report.removed.map(\.file.url.lastPathComponent) == ["untouched.bin"])
        #expect(Set(report.skipped.map(\.file.url.lastPathComponent)) == ["edited.bin", "vanished.bin"])
        #expect(box.names(in: "Documents") == ["edited.bin", "keep.bin"])
    }

    @Test func neverTrashesTheKeptFileUnderAnotherName() throws {
        // Forged input: "copy" is really a second name for the file being kept.
        let keep = try box.file("Documents/keep.bin", bytes: 3_000)
        let alias = box.url("Documents/alias.bin")
        try FileManager.default.linkItem(at: keep, to: alias)
        let keepStatus = try #require(PathSafety.status(of: keep))
        let aliasStatus = try #require(PathSafety.status(of: alias))
        #expect(keepStatus.identity == aliasStatus.identity)

        let group = DuplicateGroup(id: "forged", size: 3_000, files: [
            DuplicateFile(url: keep, size: 3_000, modified: keepStatus.modified, created: nil, fingerprint: keepStatus),
            DuplicateFile(url: alias, size: 3_000, modified: aliasStatus.modified, created: nil, fingerprint: aliasStatus),
        ])
        let report = remover.remove([alias.path], from: [group])

        #expect(report.removed.isEmpty)
        #expect(report.skipped.first?.reason.contains("same file") == true)
        #expect(box.names(in: "Documents") == ["alias.bin", "keep.bin"])
    }

    /// A trasher that dawdles, as the real Trash does on a slow or network disk.
    private struct SlowTrasher: Trasher {
        let inner: FolderTrasher
        func trash(_ url: URL) throws -> URL? {
            usleep(2_000)
            return try inner.trash(url)
        }
    }

    @Test func twoRemovalsAtOnceNeverTakeBothCopies() throws {
        // A schedule and the Duplicates page (or the command line) can remove at the
        // same moment, each with its own idea of which copy to keep. Here one wants
        // every "a" gone and the other every "b".
        let pairs = 24
        for index in 0..<pairs {
            try box.file("Documents/a\(index).bin", bytes: 3_000 + index)
            try box.file("Documents/b\(index).bin", bytes: 3_000 + index)
        }
        let groups = try finder.scan([documents], options: anySize).groups
        #expect(groups.count == pairs)

        let choices: [Set<String>] = ["a", "b"].map { letter in
            Set((0..<pairs).map { box.url("Documents/\(letter)\($0).bin").path })
        }
        let removers = ["bin-1", "bin-2"].map { name in
            DuplicateRemover(trasher: SlowTrasher(inner: FolderTrasher(
                directory: box.base.appendingPathComponent(name, isDirectory: true))))
        }
        DispatchQueue.concurrentPerform(iterations: 2) { turn in
            _ = removers[turn].remove(choices[turn], from: groups)
        }

        // Exactly one copy of every pair is still in place: never none, never both.
        let left = box.names(in: "Documents")
        #expect(left.count == pairs)
        for index in 0..<pairs {
            #expect(left.contains("a\(index).bin") != left.contains("b\(index).bin"))
        }
    }

    @Test func trashedNamesNeverCollide() throws {
        try box.file("Documents/A/same-name.bin", bytes: 3_000)
        try box.file("Documents/B/same-name.bin", bytes: 3_000)
        try box.file("Documents/C/same-name.bin", bytes: 3_000)
        let groups = try finder.scan([documents]).groups
        let chosen: Set<String> = [box.url("Documents/B/same-name.bin").path, box.url("Documents/C/same-name.bin").path]

        let report = remover.remove(chosen, from: groups)
        #expect(report.removed.count == 2)
        #expect(try FileManager.default.contentsOfDirectory(atPath: bin.path).sorted() == ["same-name (2).bin", "same-name.bin"])
        #expect(box.exists("Documents/A/same-name.bin"))
    }
}
