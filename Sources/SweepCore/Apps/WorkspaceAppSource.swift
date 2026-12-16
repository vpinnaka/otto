import AppKit
import IOKit.pwr_mgt

/// The real list of running apps, from `NSWorkspace`.
public struct WorkspaceAppSource: RunningAppSource {

    public init() {}

    public func runningApps() -> [RunningApp] {
        NSWorkspace.shared.runningApplications.map { app in
            let facts = app.bundleURL.map(BundleFacts.cached) ?? BundleFacts()
            return RunningApp(
                pid: app.processIdentifier,
                bundleID: app.bundleIdentifier,
                name: app.localizedName
                    ?? app.bundleURL?.deletingPathExtension().lastPathComponent
                    ?? "Process \(app.processIdentifier)",
                bundleURL: app.bundleURL,
                categoryType: facts.category,
                isRegular: app.activationPolicy == .regular,
                claimsWebLinks: facts.claimsWebLinks)
        }
    }

    /// `terminate()` is the polite request: the app runs its normal quit sequence
    /// and may ask about unsaved documents. Otto never force-quits.
    public func requestQuit(pid: Int32) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.terminate() ?? false
    }

    public func isRunning(pid: Int32) -> Bool {
        // Signal 0 tests for existence without sending anything.
        kill(pid, 0) == 0 || errno == EPERM
    }

    /// The names running apps' caches are likely to be filed under, for marking
    /// caches as "in use". See ``CleanupEngine/usageTokens(bundleID:name:)``.
    public static func runningIdentifiers() -> Set<String> {
        var identifiers = Set<String>()
        for app in NSWorkspace.shared.runningApplications {
            // Display names of background helpers ("Dock", "Finder Sync") are too
            // generic to match on; their bundle identifiers still count.
            let name = app.activationPolicy == .regular ? app.localizedName : nil
            identifiers.formUnion(CleanupEngine.usageTokens(bundleID: app.bundleIdentifier, name: name))
        }
        return identifiers
    }

    /// Where the running apps live on disk, resolved.
    public static func runningBundlePaths() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path }.map(PathSafety.canonicalPath))
    }

    /// What is running at this moment, for an automatic run.
    public static func runContext(now: Date = Date()) -> RunContext {
        RunContext(
            runningTokens: runningIdentifiers(), runningBundlePaths: runningBundlePaths(), now: now)
    }

    public static func frontmostPID() -> Int32? {
        NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    // MARK: Busy apps

    /// Apps that are busy even though nobody is looking at them: playing music or
    /// video, recording, exporting, downloading, presenting.
    public static func busyPIDs(among apps: Set<Int32>) -> Set<Int32> {
        var unmanaged: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&unmanaged) == kIOReturnSuccess,
              let byProcess = unmanaged?.takeRetainedValue() as? [NSNumber: [[String: Any]]]
        else { return [] }

        var requests: [BusyApps.Request] = []
        for (owner, assertions) in byProcess {
            for assertion in assertions {
                requests.append(BusyApps.Request(
                    owner: owner.int32Value,
                    type: assertion["AssertType"] as? String ?? "",
                    level: (assertion["AssertLevel"] as? NSNumber)?.intValue,
                    onBehalfOf: (assertion["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value))
            }
        }
        // Every app that is running, listed or not, so that a request made by one
        // Otto doesn't list is seen to be that app's and nobody else's.
        let others = Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier)).subtracting(apps)
        return BusyApps.busy(
            among: apps, otherApps: others, requests: requests, parent: parentPID, coalition: coalitionID)
    }

    static func parentPID(of pid: Int32) -> Int32? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, UInt32(name.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    /// The resource coalition a process belongs to. macOS puts an app and the
    /// helper services it starts in one coalition, which is how Activity Monitor
    /// adds a helper's energy use to its app.
    static func coalitionID(of pid: Int32) -> UInt64? {
        // `struct proc_pidcoalitioninfo`: two coalition ids, then three reserved words.
        var words = [UInt64](repeating: 0, count: 5)
        let size = Int32(MemoryLayout<UInt64>.stride * words.count)
        let got = words.withUnsafeMutableBytes { proc_pidinfo(pid, Self.coalitionInfoFlavor, 0, $0.baseAddress, size) }
        guard got >= Int32(MemoryLayout<UInt64>.stride * 2), words[0] != 0 else { return nil }
        return words[0]
    }

    /// `PROC_PIDCOALITIONINFO` from `<sys/proc_info.h>`.
    private static let coalitionInfoFlavor: Int32 = 20
}

/// Works out which apps are keeping the Mac awake.
///
/// An app that has asked macOS not to sleep is at work, however long ago it was
/// last in front. The request is often made by something other than the app
/// itself: a helper process the app started, the audio system acting for it, or a
/// service macOS started on its behalf. Each request is traced back to its app.
public enum BusyApps {

    /// One "keep the Mac awake" request, as macOS reports it.
    public struct Request: Hashable, Sendable {
        public var owner: Int32
        public var type: String
        /// 0 means the owner has switched the request off.
        public var level: Int?
        /// Set when the owner is asking for another process, as the audio system does.
        public var onBehalfOf: Int32?

        public init(owner: Int32, type: String, level: Int? = nil, onBehalfOf: Int32? = nil) {
            self.owner = owner
            self.type = type
            self.level = level
            self.onBehalfOf = onBehalfOf
        }
    }

    /// Kinds of request that mean an app is doing something for the user.
    public static let types: Set<String> = [
        "PreventUserIdleSystemSleep", "PreventUserIdleDisplaySleep", "PreventSystemSleep",
        "NoIdleSleepAssertion", "NoDisplaySleepAssertion",
    ]

    /// - Parameters:
    ///   - apps: the apps being asked about.
    ///   - otherApps: apps that are running but aren't being asked about. A request
    ///     that belongs to one of them says nothing about the ones in `apps`.
    ///   - parent: a process's parent, or `nil` if it can't be read.
    ///   - coalition: the coalition a process belongs to, or `nil` if it can't be read.
    public static func busy(
        among apps: Set<Int32>, otherApps: Set<Int32> = [], requests: [Request],
        parent: (Int32) -> Int32?, coalition: (Int32) -> UInt64?
    ) -> Set<Int32> {
        var busy = Set<Int32>()
        var appsByCoalition: [UInt64: Set<Int32>]?      // worked out only if it is needed
        let everyApp = apps.union(otherApps)

        for request in requests where types.contains(request.type) && request.level != 0 {
            for holder in [request.owner, request.onBehalfOf].compactMap({ $0 }) {
                if let app = ancestor(of: holder, among: everyApp, parent: parent) {
                    if apps.contains(app) { busy.insert(app) }
                    continue
                }
                // A service macOS started for an app is a child of the system, not
                // of the app, but it shares the app's coalition. If several listed
                // apps share one (apps started from the same terminal do), all of
                // them are spared: staying open by mistake costs nothing.
                guard let id = coalition(holder) else { continue }
                if appsByCoalition == nil {
                    var index: [UInt64: Set<Int32>] = [:]
                    for app in apps {
                        if let own = coalition(app) { index[own, default: []].insert(app) }
                    }
                    appsByCoalition = index
                }
                busy.formUnion(appsByCoalition?[id] ?? [])
            }
        }
        return busy
    }

    /// `pid` itself if it is one of `apps`, otherwise the nearest ancestor that is
    /// (a browser's helper processes are children of the browser).
    static func ancestor(of pid: Int32, among apps: Set<Int32>, parent: (Int32) -> Int32?) -> Int32? {
        var current = pid
        for _ in 0..<8 {
            if apps.contains(current) { return current }
            guard let next = parent(current), next > 1, next != current else { return nil }
            current = next
        }
        return nil
    }
}

/// The two things Otto reads from an app's Info.plist.
struct BundleFacts: Sendable {
    var category: String?
    var claimsWebLinks = false

    private static let cache = Cache()

    static func cached(_ bundleURL: URL) -> BundleFacts {
        cache.value(for: bundleURL.path) { read(bundleURL) }
    }

    static func read(_ bundleURL: URL) -> BundleFacts {
        let plist = bundleURL.appendingPathComponent("Contents/Info.plist")
        guard let info = NSDictionary(contentsOf: plist) as? [String: Any] else { return BundleFacts() }

        var schemes = Set<String>()
        for entry in info["CFBundleURLTypes"] as? [[String: Any]] ?? [] {
            for scheme in entry["CFBundleURLSchemes"] as? [String] ?? [] {
                schemes.insert(scheme.lowercased())
            }
        }
        return BundleFacts(
            category: info["LSApplicationCategoryType"] as? String,
            claimsWebLinks: schemes.contains("http") && schemes.contains("https"))
    }

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: BundleFacts] = [:]

        func value(for key: String, make: () -> BundleFacts) -> BundleFacts {
            lock.lock()
            defer { lock.unlock() }
            if let hit = values[key] { return hit }
            let made = make()
            values[key] = made
            return made
        }
    }
}
