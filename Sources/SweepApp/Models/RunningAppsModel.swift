import AppKit
import SweepCore

/// The list of running apps by type, the buttons that quit them, and the record
/// of which apps haven't been used for a while.
///
/// Quitting happens when the user clicks something. The one exception is the
/// "Quit unused apps" task, which is off until the user switches it on under
/// Automation; ``quitUnusedAutomatically()`` is its only entry point.
@MainActor
final class RunningAppsModel: ObservableObject {

    @Published private(set) var groups: [AppGroupListing] = []
    /// Process ids that have been asked to quit and haven't closed yet.
    @Published private(set) var quitting: Set<Int32> = []
    /// What the last quit request did, for the status line.
    @Published private(set) var message: String?
    /// Apps that haven't been in front for the time set under Automation.
    @Published private(set) var unused: [RunningApp] = []
    /// How long each listed app has gone unused, in seconds at the Mac.
    @Published private(set) var idle: [Int32: TimeInterval] = [:]
    /// Apps that are playing something or otherwise keeping the Mac awake.
    /// These never count as unused, however long they have gone untouched.
    @Published private(set) var busy: Set<Int32> = []

    /// Called when the set of unused apps changes.
    var onUnusedChange: () -> Void = {}

    private let environment: SweepEnvironment
    private let settings: SettingsBox
    private let options: LaunchOptions
    private var observers: [NSObjectProtocol] = []
    private var icons: [String: NSImage] = [:]

    // Idle tracking. The clock only runs while somebody is at the Mac, so a night
    // asleep or a long lunch doesn't make every open app look abandoned.
    private var usage = AppUsage()
    private var activeClock: TimeInterval = 0
    private var lastSample = Date()
    private var isAsleep = false
    /// Apps that were asked to quit automatically and stayed open (usually because
    /// they asked about unsaved work). They aren't asked again until used again.
    private var declined: Set<Int32> = []

    /// Somebody counts as being at the Mac if they touched it this recently.
    private static let presenceWindow: TimeInterval = 300

    init(environment: SweepEnvironment, settings: SettingsBox, options: LaunchOptions) {
        self.environment = environment
        self.settings = settings
        self.options = options

        let center = NSWorkspace.shared.notificationCenter
        let names = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
        ]
        for name in names {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.refresh() }
            }
            observers.append(observer)
        }
        let activation = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let pid = app?.processIdentifier
            Task { @MainActor [weak self] in self?.noteActivated(pid) }
        }
        observers.append(activation)

        // Time the Mac spends asleep is nobody's idle time.
        let sleep = center.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.trackUsage()
                self?.isAsleep = true
            }
        }
        let wake = center.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isAsleep = false
                self?.lastSample = Date()
            }
        }
        observers += [sleep, wake]
        refresh()
    }

    // MARK: Listing

    var quittableApps: [RunningApp] { groups.flatMap(\.quittable) }
    var appCount: Int { groups.reduce(0) { $0 + $1.apps.count } }
    var isEmpty: Bool { groups.isEmpty }

    /// Only apps with this bundle-identifier prefix are listed (sandbox mode and tests).
    var restrictionPrefix: String? { environment.onlyBundleIDPrefix }

    private var quitter: AppQuitter {
        environment.quitter(ownPID: ProcessInfo.processInfo.processIdentifier, keepOpen: Set(settings.value.keepOpen))
    }

    func refresh() {
        groups = quitter.listing()
        let running = Set(groups.flatMap { $0.apps.map(\.app.pid) })
        quitting.formIntersection(running)
        trackUsage()
    }

    // MARK: Unused apps

    /// How long an app must go unused before it counts, in seconds at the Mac.
    var unusedThreshold: TimeInterval {
        Double(max(1, settings.value.automation.unusedAfterMinutes)) * options.minuteLength
    }

    /// "2 h", for labels.
    var unusedThresholdText: String {
        Format.duration(Double(max(1, settings.value.automation.unusedAfterMinutes)) * 60)
    }

    /// Brings the idle record up to date. Called every few seconds by the
    /// scheduler, and whenever the list is refreshed.
    func trackUsage() {
        guard !isAsleep else { return }
        let now = Date()
        // Capped, so a gap nobody told Otto about (a sleep it missed, or macOS
        // holding its timer back for a long while) can't count as hours of use.
        let elapsed = min(max(0, now.timeIntervalSince(lastSample)), max(options.tickInterval * 4, 300))
        lastSample = now
        if isSomeonePresent { activeClock += elapsed }

        let listed = Set(groups.flatMap { $0.apps.map(\.app.pid) })
        usage.sync(running: listed, frontmost: frontmostPID, clock: activeClock)
        declined.formIntersection(listed)

        var times: [Int32: TimeInterval] = [:]
        for pid in listed { times[pid] = usage.idleTime(of: pid, clock: activeClock) }
        if times != idle { idle = times }

        let busyNow = WorkspaceAppSource.busyPIDs(among: listed)
        if busyNow != busy { busy = busyNow }
        let found = UnusedAppRule(threshold: unusedThreshold).unused(
            in: groups, usage: usage, clock: activeClock, busy: busyNow)
        if found != unused {
            unused = found
            onUnusedChange()
        }
    }

    /// The app in front. A test can name a stand-in app instead (`--pretend-front`).
    private var frontmostPID: Int32? {
        guard let pretend = options.pretendFront else { return WorkspaceAppSource.frontmostPID() }
        return groups.flatMap(\.apps).first { $0.app.bundleID?.lowercased() == pretend }?.app.pid
    }

    private func noteActivated(_ pid: Int32?) {
        // Using an app again clears its "stayed open when asked" mark.
        if let pid { declined.remove(pid) }
        trackUsage()
    }

    private var isSomeonePresent: Bool {
        if options.assumePresent { return true }
        guard let anyInput = CGEventType(rawValue: ~0) else { return true }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
            < Self.presenceWindow
    }

    /// "idle 2 h 15 min" once an app has gone unused for a noticeable while.
    func idleText(for app: RunningApp) -> String? {
        guard let seconds = idle[app.pid], seconds >= min(600, unusedThreshold / 2), seconds > 0 else { return nil }
        // Shown in real minutes even when a test has shortened the minute.
        return "idle \(Format.duration(seconds / options.minuteLength * 60))"
    }

    /// Asks the unused apps to quit. One click, from the panel or the window.
    func quitUnused() {
        request(unused)
    }

    /// The "Quit unused apps" task. Only the scheduler calls this, and only while
    /// the task is switched on. Returns what happened, or `nil` if there was
    /// nothing to do.
    func quitUnusedAutomatically() async -> TaskOutcome? {
        guard settings.value.automation.isEnabled(.unusedApps) else { return nil }
        refresh()
        let targets = unused.filter { !declined.contains($0.pid) && !quitting.contains($0.pid) }
        guard !targets.isEmpty else { return nil }

        quitting.formUnion(targets.map(\.pid))
        let report = await quitter.quit(targets)
        quitting.subtract(targets.map(\.pid))
        declined.formUnion(report.stillRunning.map(\.pid))
        message = Self.describe(report)
        refresh()

        let names = report.quit.map(\.name).formatted(.list(type: .and))
        let summary = report.quit.isEmpty
            ? "No unused apps were quit."
            : "Quit \(Format.count(report.quit.count, "app")) not used for \(unusedThresholdText): \(names)."
        var problems = report.stillRunning.map {
            "\($0.name) stayed open; it may be asking about unsaved changes. \(Brand.name) won't ask it again until you've used it."
        }
        problems += report.refused.map { "\($0.app.name) was left alone: \($0.reason)" }
        guard !report.quit.isEmpty || !problems.isEmpty else { return nil }
        return TaskOutcome(task: .unusedApps, summary: summary, count: report.quit.count, problems: problems)
    }

    /// Asks the apps a person has just reviewed to quit, and says what happened.
    /// Anything that has closed, been marked Keep Open or stopped being listed
    /// since the review is left out.
    func quitReviewed(_ targets: [RunningApp]) async -> TaskOutcome {
        refresh()
        let listed = Set(quittableApps.map(\.pid))
        let asked = targets.filter { listed.contains($0.pid) && !quitting.contains($0.pid) }
        guard !asked.isEmpty else {
            return TaskOutcome(task: .unusedApps, summary: "None of those apps is open any more.")
        }

        quitting.formUnion(asked.map(\.pid))
        let report = await quitter.quit(asked)
        quitting.subtract(asked.map(\.pid))
        refresh()

        let names = report.quit.map(\.name).formatted(.list(type: .and))
        var problems = report.stillRunning.map {
            "\($0.name) stayed open. It may be asking about unsaved changes."
        }
        problems += report.refused.map { "\($0.app.name) was left alone: \($0.reason)" }
        return TaskOutcome(
            task: .unusedApps, summary: report.quit.isEmpty ? "No apps were quit." : "Quit \(names).",
            count: report.quit.count, problems: problems)
    }

    func clearMessage() {
        message = nil
    }

    func icon(for app: RunningApp) -> NSImage {
        guard let path = app.bundleURL?.path else {
            return NSWorkspace.shared.icon(for: .applicationBundle)
        }
        if let cached = icons[path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        icons[path] = image
        return image
    }

    // MARK: Keep Open

    func setPinned(_ app: RunningApp, _ pinned: Bool) {
        guard let id = app.bundleID?.lowercased(), !id.isEmpty else { return }
        var list = settings.value.keepOpen.filter { $0 != id }
        if pinned { list.append(id) }
        settings.value.keepOpen = list
        refresh()
    }

    // MARK: Quitting

    /// Asks one app to quit, as its own Quit menu item would.
    func quit(_ app: RunningApp) {
        request([app])
    }

    /// Asks every app of one type to quit, except the ones marked Keep Open.
    func quit(_ group: AppGroupListing) {
        request(group.quittable)
    }

    /// Asks every listed app to quit, except the ones marked Keep Open.
    func quitAll() {
        request(quittableApps)
    }

    private func request(_ apps: [RunningApp]) {
        let targets = apps.filter { !quitting.contains($0.pid) }
        guard !targets.isEmpty else { return }
        quitting.formUnion(targets.map(\.pid))
        message = nil

        let quitter = quitter
        Task { [weak self] in
            let report = await quitter.quit(targets)
            guard let self else { return }
            self.quitting.subtract(targets.map(\.pid))
            self.message = Self.describe(report)
            self.refresh()
        }
    }

    static func describe(_ report: QuitReport) -> String? {
        var parts: [String] = []
        if !report.quit.isEmpty {
            parts.append(report.quit.count == 1
                ? "Quit \(report.quit[0].name)."
                : "Quit \(report.quit.count) apps.")
        }
        if !report.stillRunning.isEmpty {
            let names = report.stillRunning.map(\.name).formatted(.list(type: .and))
            let verb = report.stillRunning.count == 1 ? "is" : "are"
            parts.append("\(names) \(verb) still open. Check for a question about unsaved changes.")
        }
        for refusal in report.refused {
            parts.append("Left \(refusal.app.name) alone: \(refusal.reason).")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}
