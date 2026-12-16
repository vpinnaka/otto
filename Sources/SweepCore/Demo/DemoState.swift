import Foundation

/// A recurring pretend clean-up. Times are minutes: `every` between runs, `time`
/// after midnight, and `idle` before an app counts as unused.
public struct DemoRule: Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var isActive: Bool
    public var every: Int
    /// For daily and weekly rules. `nil` while a new rule has no time chosen yet.
    public var time: Int?
    /// For weekly rules: 0 is Monday.
    public var day: Int
    public var tasks: [DemoTask]
    /// The only apps this rule may quit.
    public var apps: [String]
    public var idle: Int

    public init(
        id: String, name: String, isActive: Bool = true, every: Int, time: Int? = 1080, day: Int = 0,
        tasks: [DemoTask], apps: [String] = [], idle: Int = 60
    ) {
        self.id = id
        self.name = name
        self.isActive = isActive
        self.every = every
        self.time = time
        self.day = day
        self.tasks = tasks
        self.apps = apps
        self.idle = idle
    }

    /// The gaps between runs that can be chosen.
    public static let intervals = [15, 30, 60, 120, 240, 1440, 10080]
    /// The idle times that can be chosen.
    public static let idleLimits = [15, 30, 60, 120, 240]

    /// Daily and weekly rules run at a time of day; the others count from midnight.
    public var hasTimeOfDay: Bool { every >= 1440 }
}

/// Something a run left alone, and why.
public struct DemoSkip: Sendable, Hashable {
    public let id: String
    public let reason: String

    public init(id: String, reason: String) {
        self.id = id
        self.reason = reason
    }
}

/// The record of one pretend run: what changed, what was left, what was put back.
public struct DemoReceipt: Sendable, Hashable, Identifiable {
    public let id: String
    /// When it ran, in minutes on the pretend clock.
    public let at: Int
    public let label: String
    public internal(set) var ids: [String]
    public internal(set) var skips: [DemoSkip]
    public internal(set) var undone: [String]
}

/// The whole pretend world: a clock, the rules, what has been done and the record
/// of it. A value, so two copies can be compared to prove that nothing changed.
public struct DemoState: Sendable, Equatable {
    /// Minutes on the pretend clock. Minute 0 is Monday at midnight.
    public var now: Int
    /// The master switch for the rules.
    public var isAutomatic: Bool
    /// Item → the receipt of the run that dealt with it.
    public internal(set) var done: [String: String]
    /// App → when it was last used.
    public internal(set) var lastUsed: [String: Int]
    public var rules: [DemoRule]
    /// Newest first, at most a hundred.
    public internal(set) var history: [DemoReceipt]

    static let historyLimit = 100

    /// Monday, 9:41 in the morning, with the two sample rules.
    public static func fresh() -> DemoState {
        let now = 581
        var lastUsed: [String: Int] = [:]
        for item in DemoCatalog.items(of: .apps) { lastUsed[item.id] = now - item.idleMinutes }
        return DemoState(
            now: now, isAutomatic: true, done: [:], lastUsed: lastUsed,
            rules: [
                DemoRule(id: "idle", name: "Quit idle apps", every: 30, tasks: [.apps],
                         apps: ["chrome", "slack"], idle: 60),
                DemoRule(id: "daily", name: "Daily cleanup", every: 1440, tasks: [.cache, .downloads], idle: 60),
            ],
            history: [])
    }

    // MARK: Reading

    /// When `rule` next runs, or `nil` if its interval isn't one that exists.
    public static func nextRun(now: Int, rule: DemoRule) -> Int? {
        guard DemoRule.intervals.contains(rule.every) else { return nil }
        let time = rule.time ?? 0
        let origin = rule.every == 10080 ? rule.day * 1440 + time : rule.every == 1440 ? time : 0
        let elapsed = now - origin
        // Rounded down, also before the first run when `elapsed` is negative.
        let whole = elapsed >= 0 ? elapsed / rule.every : -((-elapsed + rule.every - 1) / rule.every)
        return origin + (whole + 1) * rule.every
    }

    public func nextRun(of rule: DemoRule) -> Int? {
        Self.nextRun(now: now, rule: rule)
    }

    /// Why `id` can't be acted on right now, or `nil` if it can.
    public func blocked(_ id: String) -> String? {
        guard let item = DemoCatalog.item(id) else { return "Unavailable" }
        if done[id] != nil {
            switch item.task {
            case .cache: return "Already cleared"
            case .downloads: return "Already sorted"
            case .duplicates: return "Already in Trash"
            case .apps: return "Already closed"
            }
        }
        if item.hasUnsavedWork { return "Unsaved work" }
        if item.isPlayingAudio { return "Playing audio" }
        return nil
    }

    /// How long an app has gone unused.
    public func idleMinutes(of id: String) -> Int {
        guard let used = lastUsed[id] else { return 0 }
        return now - used
    }

    /// What `rule` would act on if it ran now, and the apps it would leave alone.
    public func runnable(_ rule: DemoRule) -> (ids: [String], skips: [DemoSkip]) {
        var ids: [String] = []
        var skips: [DemoSkip] = []
        for item in DemoCatalog.items {
            guard rule.tasks.contains(item.task) else { continue }
            if item.task == .apps, !rule.apps.contains(item.id) { continue }
            var reason = blocked(item.id)
            if reason == nil, item.task == .apps, idleMinutes(of: item.id) < rule.idle {
                reason = "Idle less than \(rule.idle) min"
            }
            if let reason {
                if item.task == .apps { skips.append(DemoSkip(id: item.id, reason: reason)) }
            } else {
                ids.append(item.id)
            }
        }
        return (ids, skips)
    }

    public func receipt(_ id: String) -> DemoReceipt? {
        history.first { $0.id == id }
    }

    /// What a receipt changed that hasn't been put back since.
    public func remaining(_ receipt: DemoReceipt) -> [String] {
        receipt.ids.filter { done[$0] == receipt.id }
    }

    // MARK: Changing

    /// Marks `ids` as dealt with and files a receipt. Anything protected, already
    /// done or unknown is left alone and listed as skipped.
    @discardableResult
    public mutating func execute(_ ids: [String], label: String) -> DemoReceipt {
        let last = history.first.flatMap { Int($0.id.dropFirst()) } ?? 0
        var receipt = DemoReceipt(id: "r\(last + 1)", at: now, label: label, ids: [], skips: [], undone: [])
        var seen: Set<String> = []
        for id in ids where seen.insert(id).inserted {
            if let reason = blocked(id) {
                receipt.skips.append(DemoSkip(id: id, reason: reason))
            } else {
                done[id] = receipt.id
                receipt.ids.append(id)
            }
        }
        history.insert(receipt, at: 0)
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
        return receipt
    }

    /// Puts back `ids`, but only those this very receipt changed and that are still
    /// changed. Returns what was put back.
    @discardableResult
    public mutating func undo(receipt receiptID: String, ids: [String]) -> [String] {
        guard let index = history.firstIndex(where: { $0.id == receiptID }) else { return [] }
        var restored: [String] = []
        for id in ids {
            guard done[id] == receiptID, history[index].ids.contains(id) else { continue }
            done[id] = nil
            if lastUsed[id] != nil { lastUsed[id] = now }
            history[index].undone.append(id)
            restored.append(id)
        }
        return restored
    }

    /// Marks an app as used this minute, which starts its idle time again. An app a
    /// run had closed is reopened through that run's receipt, so the record shows it.
    public mutating func use(_ id: String) {
        guard lastUsed[id] != nil else { return }
        if let receiptID = done[id], receipt(receiptID) != nil {
            undo(receipt: receiptID, ids: [id])
        } else {
            done[id] = nil
            lastUsed[id] = now
        }
    }

    /// Moves the clock to `target`, running every active rule that falls due on the
    /// way, in order. Returns the receipts, newest first. A check that found nothing
    /// is recorded only when nothing else happened on the way.
    @discardableResult
    public mutating func advance(to target: Int) -> [DemoReceipt] {
        guard target > now else { return [] }
        var due: [(rule: DemoRule, at: Int)] = []
        if isAutomatic {
            for rule in rules where rule.isActive {
                if let at = nextRun(of: rule), at <= target { due.append((rule, at)) }
            }
        }
        var receipts: [DemoReceipt] = []
        while let at = due.map(\.at).min(), at <= target {
            now = at
            for index in due.indices where due[index].at == at {
                // An interval that exists always has a next run; the fallback only
                // takes the rule out of this walk.
                due[index].at = nextRun(of: due[index].rule) ?? Int.max
                let found = runnable(due[index].rule)
                if found.ids.isEmpty, !receipts.isEmpty || due.contains(where: { $0.at <= target }) { continue }
                let receipt = execute(found.ids, label: due[index].rule.name)
                history[0].skips = found.skips
                receipts.insert(history.first ?? receipt, at: 0)
            }
        }
        now = target
        return receipts
    }
}
