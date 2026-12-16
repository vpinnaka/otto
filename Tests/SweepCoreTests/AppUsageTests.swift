import Foundation
import Testing
@testable import SweepCore

@Suite("Unused apps")
struct AppUsageTests {

    private func app(_ pid: Int32, _ id: String) -> RunningApp {
        RunningApp(pid: pid, bundleID: id, name: id.components(separatedBy: ".").last ?? id)
    }

    @Test func anAppSeenForTheFirstTimeCountsAsJustUsed() {
        var usage = AppUsage()
        usage.sync(running: [10, 20], frontmost: 10, clock: 1_000)
        #expect(usage.idleTime(of: 10, clock: 1_500) == 0)             // in front right now
        #expect(usage.idleTime(of: 20, clock: 1_500) == 500)
        #expect(usage.idleTime(of: 99, clock: 1_500) == nil)           // never seen
    }

    @Test func leavingTheFrontStartsTheClock() {
        var usage = AppUsage()
        usage.sync(running: [10, 20], frontmost: 10, clock: 0)
        usage.activated(20, clock: 600)                                  // 10 was in use until now
        #expect(usage.idleTime(of: 10, clock: 900) == 300)
        #expect(usage.idleTime(of: 20, clock: 900) == 0)

        usage.activated(10, clock: 1_000)
        #expect(usage.idleTime(of: 10, clock: 5_000) == 0)
        #expect(usage.idleTime(of: 20, clock: 5_000) == 4_000)
    }

    @Test func switchingToSomethingUnlistedAlsoStartsTheClock() {
        // Finder and Otto itself aren't in the list. Hours spent in Finder must
        // not leave the last listed app looking as if it were still in front.
        var usage = AppUsage()
        usage.sync(running: [10, 20], frontmost: 10, clock: 0)
        usage.sync(running: [10, 20], frontmost: 777, clock: 500)
        #expect(usage.idleTime(of: 10, clock: 500) == 0)
        #expect(usage.idleTime(of: 10, clock: 8_000) == 7_500)
        usage.sync(running: [10, 20], frontmost: nil, clock: 9_000)
        #expect(usage.idleTime(of: 10, clock: 9_000) == 8_500)
    }

    @Test func appsThatQuitAreForgotten() {
        var usage = AppUsage()
        usage.sync(running: [10, 20], frontmost: 10, clock: 0)
        usage.sync(running: [20], frontmost: nil, clock: 100)
        #expect(usage.idleTime(of: 10, clock: 200) == nil)
        // The same process id later is a different app: it starts afresh.
        usage.sync(running: [10, 20], frontmost: 20, clock: 5_000)
        #expect(usage.idleTime(of: 10, clock: 5_100) == 100)
    }

    @Test func onlyIdleUnpinnedAppsThatAreNotBusyAreUnused() {
        let source = FakeAppSource([
            app(10, "com.example.front"), app(20, "com.example.idle"), app(30, "com.example.pinned"),
            app(40, "com.example.music"), app(50, "com.example.recent"), app(1, Brand.bundleID),
            RunningApp(pid: 60, bundleID: "com.example.helper", name: "Helper", isRegular: false),
        ])
        let quitter = AppQuitter(source: source, policy: QuitPolicy(ownPID: 1, keepOpen: ["com.example.pinned"]))

        var usage = AppUsage()
        usage.sync(running: [1, 10, 20, 30, 40, 60], frontmost: 10, clock: 0)
        usage.sync(running: [1, 10, 20, 30, 40, 50, 60], frontmost: 10, clock: 7_000)   // 50 opened later

        let rule = UnusedAppRule(threshold: 7_200)
        #expect(rule.unused(in: quitter.listing(), usage: usage, clock: 7_199, busy: [40]).isEmpty)

        let unused = rule.unused(in: quitter.listing(), usage: usage, clock: 7_200, busy: [40])
        // Not the app in front, not the pinned one, not the one playing music, not the
        // one opened ten minutes ago, and never Otto itself or a background helper.
        #expect(unused.map(\.pid) == [20])

        // Without the "busy" information the music app would be taken too, which is
        // why the app always supplies it.
        #expect(Set(rule.unused(in: quitter.listing(), usage: usage, clock: 7_200).map(\.pid)) == [20, 40])
    }

    @Test func durationsAreShort() {
        #expect(Format.duration(20) == "under a minute")
        #expect(Format.duration(45 * 60) == "45 min")
        #expect(Format.duration(2 * 3_600) == "2 h")
        #expect(Format.duration(2 * 3_600 + 15 * 60) == "2 h 15 min")
        #expect(Format.duration(26 * 3_600 + 5 * 60) == "26 h")
    }

    // MARK: Busy apps

    /// A small process table: 100 is a browser with a helper (110) and the
    /// helper's own child (111); 200 is a mail app; 300 is a service macOS started
    /// for the mail app, so its parent is the system (1) but it shares coalition 9.
    private static let parents: [Int32: Int32] = [100: 1, 110: 100, 111: 110, 200: 1, 300: 1, 400: 1, 500: 1]
    private static let coalitions: [Int32: UInt64] = [100: 7, 110: 7, 111: 7, 200: 9, 300: 9, 400: 11, 500: 12]

    private func busy(_ requests: [BusyApps.Request], among apps: Set<Int32> = [100, 200, 400]) -> Set<Int32> {
        BusyApps.busy(
            among: apps, requests: requests,
            parent: { Self.parents[$0] }, coalition: { Self.coalitions[$0] })
    }

    @Test func anAppKeepingTheMacAwakeIsBusy() {
        #expect(busy([.init(owner: 100, type: "PreventUserIdleDisplaySleep", level: 255)]) == [100])
        #expect(busy([.init(owner: 200, type: "NoIdleSleepAssertion")]) == [200])
    }

    @Test func aHelperIsTracedBackToItsApp() {
        #expect(busy([.init(owner: 110, type: "PreventUserIdleSystemSleep", level: 255)]) == [100])
        #expect(busy([.init(owner: 111, type: "PreventUserIdleSystemSleep", level: 255)]) == [100])
    }

    @Test func theAudioSystemActingForAnAppCountsForThatApp() {
        // The audio system (500) owns the request; it says who it is for.
        let playing = BusyApps.Request(owner: 500, type: "PreventUserIdleSystemSleep", level: 255, onBehalfOf: 110)
        #expect(busy([playing]) == [100])
    }

    @Test func aServiceStartedForAnAppIsTracedByItsCoalition() {
        // 300's parent is the system, so the family tree says nothing; the coalition does.
        #expect(busy([.init(owner: 300, type: "PreventUserIdleDisplaySleep", level: 255)]) == [200])
    }

    @Test func appsThatShareACoalitionAreAllSpared() {
        // Two apps started from one terminal share its coalition. Sparing both is
        // the safe mistake.
        let shared = BusyApps.busy(
            among: [200, 400], requests: [.init(owner: 300, type: "PreventSystemSleep", level: 255)],
            parent: { Self.parents[$0] }, coalition: { $0 == 400 ? 9 : Self.coalitions[$0] })
        #expect(shared == [200, 400])
    }

    @Test func aRequestFromAnAppThatIsntListedIsNobodyElses() {
        // 400 isn't being asked about (in sandbox mode, a real app). It was started
        // from the same place as 200, so they share a coalition; its own request,
        // or its helper's, must not make 200 look busy.
        let table: [Int32: UInt64] = [200: 9, 400: 9, 410: 9]
        let parents: [Int32: Int32] = [200: 1, 400: 1, 410: 400]
        for owner in [Int32(400), 410] {
            let found = BusyApps.busy(
                among: [200], otherApps: [400],
                requests: [.init(owner: owner, type: "NoIdleSleepAssertion", level: 255)],
                parent: { parents[$0] }, coalition: { table[$0] })
            #expect(found.isEmpty)
        }
    }

    @Test func requestsThatAreOffOrAboutSomethingElseDontCount() {
        #expect(busy([.init(owner: 100, type: "PreventUserIdleSystemSleep", level: 0)]).isEmpty)
        #expect(busy([.init(owner: 100, type: "UserIsActive", level: 255)]).isEmpty)
        #expect(busy([.init(owner: 100, type: "BackgroundTask", level: 255)]).isEmpty)
    }

    @Test func aRequestFromTheSystemItselfBelongsToNoApp() {
        #expect(busy([.init(owner: 500, type: "PreventUserIdleSystemSleep", level: 255)]).isEmpty)
        // A process nothing is known about.
        #expect(busy([.init(owner: 999, type: "PreventUserIdleSystemSleep", level: 255)]).isEmpty)
    }

    @Test func theSystemsOwnListCanBeRead() {
        let me = getpid()
        #expect(WorkspaceAppSource.parentPID(of: me) != nil)
        #expect(WorkspaceAppSource.coalitionID(of: me) != nil)
        // A child shares its parent's coalition unless macOS started it as an app of its own.
        #expect(BusyApps.ancestor(of: me, among: [me], parent: WorkspaceAppSource.parentPID) == me)
        // Whatever the list holds, the answer is a subset of what was asked about.
        #expect(WorkspaceAppSource.busyPIDs(among: [me]).isSubset(of: [me]))
    }
}
