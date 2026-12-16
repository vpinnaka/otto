import Foundation
@testable import SweepCore

/// A throwaway directory tree containing a pretend home folder.
///
/// Every test builds its own and nothing in the suite touches the real home
/// folder. Set `SWEEP_TEST_TMP` to choose where the trees are created.
final class Sandbox {

    /// The temporary directory holding everything.
    let base: URL
    /// `base/home`, with an empty `Library` inside.
    let home: URL

    init() throws {
        let parent = ProcessInfo.processInfo.environment["SWEEP_TEST_TMP"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory
        let created = parent.appendingPathComponent("\(Brand.command)-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: created.appendingPathComponent("home/Library"), withIntermediateDirectories: true)
        base = PathSafety.canonical(created)
        home = base.appendingPathComponent("home", isDirectory: true)
    }

    deinit {
        // Tests that lock folders down hand them back writable; make sure anyway.
        if let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) {
            for case let url as URL in walker { chmod(url.path, 0o755) }
        }
        try? FileManager.default.removeItem(at: base)
    }

    func url(_ path: String) -> URL {
        home.appendingPathComponent(path)
    }

    @discardableResult
    func folder(_ path: String) throws -> URL {
        let url = url(path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func file(_ path: String, _ contents: String = "contents") throws -> URL {
        try file(path, data: Data(contents.utf8))
    }

    @discardableResult
    func file(_ path: String, bytes count: Int, fill: UInt8 = 0x41) throws -> URL {
        try file(path, data: Data(repeating: fill, count: count))
    }

    @discardableResult
    func file(_ path: String, data: Data) throws -> URL {
        let url = url(path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    func symlink(_ path: String, to target: URL) throws {
        let url = url(path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
    }

    func exists(_ path: String) -> Bool {
        PathSafety.status(of: url(path)) != nil
    }

    func text(_ path: String) -> String? {
        try? String(contentsOf: url(path), encoding: .utf8)
    }

    /// Names directly inside a folder, sorted.
    func names(in path: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url(path).path)) ?? []).sorted()
    }

    /// Relative paths of every regular file below a folder, sorted.
    func allFiles(in path: String) -> [String] {
        let root = url(path)
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        var found: [String] = []
        for case let url as URL in walker where PathSafety.status(of: url)?.isRegularFile == true {
            found.append(String(url.path.dropFirst(root.path.count + 1)))
        }
        return found.sorted()
    }

    func setCreated(_ path: String, _ date: Date) throws {
        try FileManager.default.setAttributes(
            [.creationDate: date, .modificationDate: date], ofItemAtPath: url(path).path)
    }
}

/// Noon UTC on the given day.
func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
}

var utcCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

/// A stand-in for the system's list of running apps.
final class FakeAppSource: RunningAppSource, @unchecked Sendable {
    private let lock = NSLock()
    private var apps: [RunningApp]
    private var stubborn: Set<Int32>
    private var asked: [Int32] = []

    /// - Parameter stubborn: process ids that accept a quit request but stay open,
    ///   like an app showing a "save changes?" sheet.
    init(_ apps: [RunningApp], stubborn: Set<Int32> = []) {
        self.apps = apps
        self.stubborn = stubborn
    }

    var askedToQuit: [Int32] { lock.withLock { asked } }

    func replace(_ apps: [RunningApp]) {
        lock.withLock { self.apps = apps }
    }

    func runningApps() -> [RunningApp] {
        lock.withLock { apps }
    }

    func requestQuit(pid: Int32) -> Bool {
        lock.withLock {
            asked.append(pid)
            if !stubborn.contains(pid) { apps.removeAll { $0.pid == pid } }
            return true
        }
    }

    func isRunning(pid: Int32) -> Bool {
        lock.withLock { apps.contains { $0.pid == pid } }
    }
}

extension Sandbox {

    /// A minimal app bundle: just enough for Otto to read who it is.
    @discardableResult
    func app(_ path: String, id: String, version: String?, bytes: Int = 3_000) throws -> URL {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        var info: [String: Any] = [
            "CFBundleIdentifier": id, "CFBundleName": name, "CFBundleExecutable": name,
            "CFBundlePackageType": "APPL",
        ]
        if let version { info["CFBundleShortVersionString"] = version }
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try file("\(path)/Contents/Info.plist", data: plist)
        try file("\(path)/Contents/MacOS/\(name)", bytes: bytes)
        return url(path)
    }

    /// Every file, folder and link below the home folder, as sorted relative paths.
    func everything() -> [String] {
        guard let walker = FileManager.default.enumerator(atPath: home.path) else { return [] }
        return walker.compactMap { $0 as? String }.sorted()
    }
}

/// Stands in for the tools that look inside installers. Answers are keyed by file name.
final class FakeInspector: InstallerInspector, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [String: Inspection]
    private var receipts: [String: String]
    private var mounted: Set<String>
    private var looked: [String] = []

    init(_ answers: [String: Inspection] = [:], receipts: [String: String] = [:], mounted: Set<String> = []) {
        self.answers = answers
        self.receipts = receipts
        self.mounted = mounted
    }

    /// File names that were opened, in order.
    var looks: [String] { lock.withLock { looked } }

    func set(_ name: String, _ answer: Inspection) { lock.withLock { answers[name] = answer } }

    static func app(_ id: String, _ version: String?, name: String = "Example") -> Inspection {
        .contents(InstallerContents(apps: [BundledApp(bundleID: id, name: name, version: version)]))
    }

    private func answer(_ url: URL) -> Inspection {
        lock.withLock {
            looked.append(url.lastPathComponent)
            return answers[url.lastPathComponent] ?? .unreadable("the test has no answer for it")
        }
    }

    func inspectDiskImage(_ url: URL) -> Inspection { answer(url) }
    func inspectArchive(_ url: URL) -> Inspection { answer(url) }
    func inspectPackage(_ url: URL) -> Inspection { answer(url) }
    func receiptVersion(forPackage id: String) -> String? { lock.withLock { receipts[id] } }
    func mountedImagePaths() -> Set<String> { lock.withLock { mounted } }
}

/// Nothing is running. Tests say so out loud, exactly as real callers have to.
func nothingRunning(now: Date = Date()) -> RunContext {
    RunContext(runningTokens: [], runningBundlePaths: [], now: now)
}
