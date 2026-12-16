import Foundation

/// Remembers how long it has been since each running app was last in front.
///
/// Time is whatever clock the caller supplies, in seconds. The app feeds it a clock
/// that only advances while somebody is using the Mac, so a lunch break or a night
/// asleep doesn't make every open app look abandoned.
public struct AppUsage: Sendable, Equatable {

    private var lastInFront: [Int32: TimeInterval] = [:]
    private var front: Int32?

    public init() {}

    /// Brings the record in line with what is running. An app seen for the first
    /// time counts as used right now: Otto can't know what happened before it looked.
    public mutating func sync(running: Set<Int32>, frontmost: Int32?, clock: TimeInterval) {
        lastInFront = lastInFront.filter { running.contains($0.key) }
        for pid in running where lastInFront[pid] == nil {
            lastInFront[pid] = clock
        }
        if let front, !running.contains(front) { self.front = nil }
        if let frontmost, running.contains(frontmost) {
            activated(frontmost, clock: clock)
        } else if let front {
            // Something that isn't in the list (Finder, or Otto itself) has come to
            // the front. The app that was there was in use until this moment.
            lastInFront[front] = clock
            self.front = nil
        }
    }

    /// `pid` has come to the front. The app that was in front was in use until now.
    public mutating func activated(_ pid: Int32, clock: TimeInterval) {
        if let front, front != pid, lastInFront[front] != nil {
            lastInFront[front] = clock
        }
        front = pid
        lastInFront[pid] = clock
    }

    /// Seconds since `pid` was last in front: 0 for the app in front now, and `nil`
    /// for an app this record has never seen.
    public func idleTime(of pid: Int32, clock: TimeInterval) -> TimeInterval? {
        if pid == front { return 0 }
        guard let last = lastInFront[pid] else { return nil }
        return max(0, clock - last)
    }
}

/// Picks out the apps nobody has used for a while.
public struct UnusedAppRule: Sendable, Equatable {

    /// How long an app must have gone unused, in seconds of the caller's clock.
    public var threshold: TimeInterval

    public init(threshold: TimeInterval) {
        self.threshold = threshold
    }

    /// The apps in `listing` that haven't been in front for `threshold`.
    ///
    /// Only apps Otto may quit are considered, so anything marked Keep Open is
    /// left out, as is the app in front and anything in `busy` (apps that are
    /// playing something or otherwise keeping the Mac awake).
    public func unused(
        in listing: [AppGroupListing], usage: AppUsage, clock: TimeInterval, busy: Set<Int32> = []
    ) -> [RunningApp] {
        listing.flatMap(\.quittable).filter { app in
            guard !busy.contains(app.pid), let idle = usage.idleTime(of: app.pid, clock: clock) else {
                return false
            }
            return idle > 0 && idle >= threshold
        }
    }
}

extension Format {
    /// `under a minute`, `45 min`, `2 h`, `2 h 15 min`.
    public static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds) / 60)
        if minutes < 1 { return "under a minute" }
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 || hours >= 10 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
}
