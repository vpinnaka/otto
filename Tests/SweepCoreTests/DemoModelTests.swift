import Foundation
import Testing
@testable import SweepCore

/// The pretend world behind the "Ask Otto" preview.
///
/// `theReferenceChecksHold` is the prototype's own check
/// (`Reference/model-check.cjs` in the Tidy handoff) written out again line for line.
@Suite("Demo model")
struct DemoModelTests {

    @Test func theReferenceChecksHold() throws {
        var s = DemoState.fresh()
        let idle = s.rules[0], daily = s.rules[1]
        #expect(s.nextRun(of: idle) == 600)
        #expect(DemoState.nextRun(now: 600, rule: idle) == 630)
        #expect(s.nextRun(of: daily) == 1080)
        var weekly = daily
        weekly.day = 1
        weekly.every = 10080
        weekly.time = 0
        #expect(s.nextRun(of: weekly) == 1440)
        weekly = daily
        weekly.every = 10080
        #expect(DemoState.nextRun(now: 1080, rule: weekly) == 11160)
        #expect(DemoCatalog.items.flatMap(\.files).count == 24)

        s.rules[0].apps += ["pages", "music", "safari"]
        #expect(s.runnable(s.rules[0]).ids == ["chrome", "slack"])
        let first = try #require(s.advance(to: 600).first)
        #expect(first.ids == ["chrome", "slack"])
        #expect(first.skips.map(\.id) == ["safari", "pages", "music"])
        #expect(s.undo(receipt: first.id, ids: ["chrome"]) == ["chrome"])
        #expect(s.lastUsed["chrome"] == 600)
        #expect(s.advance(to: 660).first?.ids == ["chrome", "safari"])
        #expect(s.undo(receipt: first.id, ids: first.ids) == ["slack"])
        #expect(s.execute(["pages", "music", "chrome", "surf", "surf"], label: "Manual").ids == ["surf"])

        let later = s.advance(to: 1080)
        #expect(later.map(\.at) == [1080, 720])
        #expect(later.first?.ids == ["app", "browser", "images", "documents", "installers"])
        #expect(s.advance(to: 1080 + 7 * 1440).count == 1)
        #expect(s.history.first?.at == s.now)

        var t = DemoState.fresh()
        t.isAutomatic = false
        #expect(t.advance(to: 1079).isEmpty)
        t.isAutomatic = true
        #expect(t.advance(to: 1080).map(\.label) == ["Daily cleanup", "Quit idle apps"])
        t.rules[0].isActive = false
        #expect(t.advance(to: 1200).isEmpty)
        for _ in 0..<105 { t.execute([], label: "Check") }
        #expect(Set(t.history.map(\.id)).count == 100)
    }

    @Test func theSampleDataIsWhatTheOverviewPromises() {
        let s = DemoState.fresh()
        #expect(DemoText.clock(s.now) == "9:41 AM")
        #expect(DemoText.weekday(s.now) == "Monday")
        #expect(DemoText.size(DemoCatalog.megabytes(DemoCatalog.items(of: .cache).map(\.id))) == "3.2 GB")
        #expect(DemoCatalog.fileCount(DemoCatalog.items(of: .downloads).map(\.id)) == 24)
        #expect(DemoCatalog.items(of: .duplicates).count == 3)
        #expect(s.blocked("pages") == "Unsaved work")
        #expect(s.blocked("music") == "Playing audio")
        #expect(s.blocked("zoom") == "Unavailable")
        #expect(s.blocked("chrome") == nil)
    }

    @Test func sizesAndTimesReadLikeThePrototype() {
        #expect(DemoText.size(800) == "800 MB")
        #expect(DemoText.size(1000) == "1 GB")
        #expect(DemoText.size(2400) == "2.4 GB")
        #expect(DemoText.size(1230) == "1.23 GB")
        #expect(DemoText.size(1050) == "1.05 GB")
        #expect(DemoText.duration(45) == "45 min")
        #expect(DemoText.duration(60) == "1 hr")
        #expect(DemoText.duration(100) == "1 hr 40 min")
        #expect(DemoText.clock(0) == "12:00 AM")
        #expect(DemoText.clock(600) == "10:00 AM")
        #expect(DemoText.clock(720) == "12:00 PM")
        #expect(DemoText.clock(1080) == "6:00 PM")
        #expect(DemoText.stamp(600, now: 581) == "10:00 AM")
        #expect(DemoText.stamp(1440 + 540, now: 581) == "Tomorrow, 9:00 AM")
        #expect(DemoText.stamp(2 * 1440 + 540, now: 581) == "Wed, 9:00 AM")
        #expect(DemoText.sentenceList(["a", "b", "c"]) == "a, b, and c")
        #expect(DemoText.sentenceList(["a", "b"]) == "a and b")
        let s = DemoState.fresh()
        #expect(DemoText.describe(s.rules[0]) == "Every 30 minutes · 1 hr idle")
        #expect(DemoText.describe(s.rules[1]) == "Daily at 6:00 PM")
        #expect(DemoText.summary(of: s.rules[0]) == "Quit Chrome, Slack")
        #expect(DemoText.summary(of: s.rules[1]) == "Clear caches · Sort Downloads")
    }

    /// Only the very receipt that changed something can put it back.
    @Test func undoNeverReachesPastItsOwnReceipt() throws {
        var s = DemoState.fresh()
        let one = s.execute(["chrome"], label: "One")
        let two = s.execute(["slack", "app"], label: "Two")
        #expect(s.undo(receipt: one.id, ids: ["slack", "app", "chrome"]) == ["chrome"])
        #expect(s.done["slack"] == two.id)
        #expect(s.done["app"] == two.id)
        #expect(s.undo(receipt: "r99", ids: ["slack"]).isEmpty)
        #expect(s.undo(receipt: two.id, ids: ["slack"]) == ["slack"])
        #expect(s.undo(receipt: two.id, ids: ["slack"]).isEmpty)
        #expect(try #require(s.receipt(two.id)).undone == ["slack"])
    }
}
