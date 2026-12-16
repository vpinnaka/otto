import Foundation
import Testing
@testable import SweepCore

@Suite("Path safety")
struct PathSafetyTests {
    let box: Sandbox

    init() throws {
        box = try Sandbox()
    }

    @Test func canonicalResolvesLinksAndKeepsPartsThatDoNotExistYet() throws {
        let real = try box.folder("Real/Sub")
        try box.symlink("link", to: box.url("Real"))

        #expect(PathSafety.canonical(box.url("link/Sub")).path == real.path)
        #expect(PathSafety.canonical(box.url("link/Sub/new/file.txt")).path == real.path + "/new/file.txt")
    }

    @Test func canonicalUsesTheSpellingStoredOnDisk() throws {
        let real = try box.file("Mixed Case/File.TXT")
        let volumeIsCaseSensitive = try box.home
            .resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
            .volumeSupportsCaseSensitiveNames ?? false
        guard !volumeIsCaseSensitive else { return }

        #expect(PathSafety.canonical(box.url("mixed case/file.txt")).path == real.path)
    }

    @Test func relationTellsInsideFromOutside() throws {
        let docs = try box.folder("Documents")
        try box.folder("Documents/Work")
        try box.folder("Documents-backup")

        #expect(PathSafety.relation(of: docs, to: docs) == .same)
        #expect(PathSafety.relation(of: box.url("Documents/Work"), to: docs) == .inside)
        #expect(PathSafety.relation(of: box.url("Documents/not-there-yet.txt"), to: docs) == .inside)
        // A shared name prefix is not containment.
        #expect(PathSafety.relation(of: box.url("Documents-backup"), to: docs) == .outside)
        #expect(PathSafety.relation(of: box.home, to: docs) == .outside)
    }

    @Test func aLinkPointingOutIsOutside() throws {
        let docs = try box.folder("Documents")
        try box.folder("Library/Caches")
        try box.symlink("Library/Caches/escape", to: docs)

        #expect(!PathSafety.isInside(box.url("Library/Caches/escape/file.txt"), box.url("Library/Caches")))
        #expect(PathSafety.isInside(box.url("Library/Caches/escape/file.txt"), docs))
    }

    @Test func unresolvedParentReferencesNeverCountAsInside() {
        let sneaky = URL(fileURLWithPath: box.home.path + "/missing/../../../etc/passwd")
        #expect(PathSafety.relation(of: sneaky, to: box.home) == .outside)
    }

    @Test func recognisesTrashFolders() throws {
        try box.folder(".Trash")
        #expect(PathSafety.isInTrash(box.url(".Trash/old.txt")))
        #expect(PathSafety.isInTrash(URL(fileURLWithPath: "/Volumes/Backup/.Trashes/501/old.txt")))
        #expect(!PathSafety.isInTrash(box.url("Documents/Trash notes.txt")))
    }

    @Test func statusDescribesLinksWithoutFollowingThem() throws {
        let file = try box.file("Documents/a.txt", "hello")
        try box.symlink("Documents/link.txt", to: file)

        let direct = try #require(PathSafety.status(of: file))
        let link = try #require(PathSafety.status(of: box.url("Documents/link.txt")))
        #expect(direct.isRegularFile && direct.size == 5)
        #expect(link.isSymbolicLink && !link.isRegularFile)
        #expect(PathSafety.status(of: box.url("Documents/nothing")) == nil)
    }

    @Test func splitsNamesIntoStemAndExtension() {
        #expect(FileNaming.split("report.pdf") == ("report", ".pdf"))
        #expect(FileNaming.split("backup.tar.gz") == ("backup", ".tar.gz"))
        #expect(FileNaming.split("a.b.c") == ("a.b", ".c"))
        #expect(FileNaming.split("README") == ("README", ""))
        #expect(FileNaming.split(".zshrc") == (".zshrc", ""))
        #expect(FileNaming.split("trailing.") == ("trailing.", ""))
    }

    @Test func numbersNamesBeforeTheExtension() {
        #expect(FileNaming.numbered("report.pdf", 2) == "report (2).pdf")
        #expect(FileNaming.numbered("backup.tar.gz", 3) == "backup (3).tar.gz")
        #expect(FileNaming.numbered("README", 2) == "README (2)")
    }

    @Test func picksTheFirstNameNobodyHas() {
        let taken: Set<String> = [FileNaming.key("Photo.JPG"), FileNaming.key("photo (2).jpg")]
        #expect(FileNaming.firstFree("photo.jpg", taken: taken) == "photo (3).jpg")
        #expect(FileNaming.firstFree("other.jpg", taken: taken) == "other.jpg")
    }

    @Test func protectedLocationsCoverUserDataBothWays() throws {
        try box.folder("Documents/Work")
        try box.folder("Library/Caches/com.example")
        let protected = ProtectedLocations(home: box.home)

        #expect(protected.reasonToLeaveAlone(box.url("Documents")) != nil)
        #expect(protected.reasonToLeaveAlone(box.url("Documents/Work")) != nil)
        #expect(protected.reasonToLeaveAlone(box.url("documents/work")) != nil)
        #expect(protected.reasonToLeaveAlone(box.url(".Trash/thing")) != nil)
        // A folder that *contains* user data is just as off limits.
        #expect(protected.reasonToLeaveAlone(box.home) != nil)
        #expect(protected.reasonToLeaveAlone(box.base) != nil)
        #expect(protected.reasonToLeaveAlone(box.url("Library")) != nil)

        #expect(protected.reasonToLeaveAlone(box.url("Library/Caches")) == nil)
        #expect(protected.reasonToLeaveAlone(box.url("Library/Caches/com.example")) == nil)
    }
}
