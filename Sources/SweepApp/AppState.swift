import AppKit
import Combine
import SweepCore

/// The pages of the main window.
enum Tool: String, CaseIterable, Identifiable, Hashable {
    case cleanup, organize, duplicates, installers, apps, automation
    /// The front pages: what is ready across every tool, and the box to ask in.
    case overview, ask

    var id: String { rawValue }

    /// The tools, in sidebar order.
    static let liveTools: [Tool] = [.cleanup, .organize, .duplicates, .installers, .apps, .automation]
    /// The two pages above the tools in the sidebar.
    static let frontPages: [Tool] = [.overview, .ask]
    /// The order in menus. The tools come first, so the shortcuts they have
    /// always had (⌘1 to ⌘6) stay where they are.
    static let menuOrder: [Tool] = liveTools + frontPages

    var isFrontPage: Bool { self == .overview || self == .ask }

    var title: String {
        switch self {
        case .cleanup: "Clean Up"
        case .organize: "Organize"
        case .duplicates: "Duplicates"
        case .installers: "Installers"
        case .apps: "Running Apps"
        case .automation: "Automation"
        case .overview: "Overview"
        case .ask: "Ask \(Brand.name)"
        }
    }

    var symbol: String {
        switch self {
        case .cleanup: "sparkles"
        case .organize: "folder.badge.gearshape"
        case .duplicates: "doc.on.doc"
        case .installers: "shippingbox"
        case .apps: "xmark.app"
        case .automation: "clock.arrow.2.circlepath"
        case .overview: "square.grid.2x2"
        case .ask: "bubble.left"
        }
    }

    /// A plainer symbol for the sidebar, where the badged folder crowds its label.
    var sidebarSymbol: String {
        self == .organize ? "folder" : symbol
    }

    /// One line under the tile in the menu bar panel.
    var shortcutCaption: String {
        switch self {
        case .cleanup: "Caches & logs"
        case .organize: "Tidy Downloads"
        case .duplicates: "Find copies"
        case .installers: "Used installers"
        case .apps: "Quit by type"
        case .automation: "Schedules"
        case .overview: "What is ready"
        case .ask: "Type a request"
        }
    }

    /// The tool that deals with what an automatic task works on.
    init(for task: AutomationTask) {
        switch task {
        case .caches: self = .cleanup
        case .organize: self = .organize
        case .duplicates: self = .duplicates
        case .installers: self = .installers
        case .unusedApps: self = .apps
        }
    }
}

/// Options given on the command line. These exist for trying Otto out safely and
/// for automated checks; a normal launch passes none of them.
struct LaunchOptions {
    /// `--home <folder>`: run against a pretend home folder (sandbox mode).
    var home: URL?
    /// Set when the arguments can't be honoured. Otto then refuses to start, rather
    /// than quietly running against the real home folder.
    var problem: String?
    /// `--only-bundle-prefix <id>`: only list or quit apps whose bundle id starts with this.
    var onlyBundlePrefix: String?
    /// `--open <tool>`: show the main window on this tool at launch.
    var openTool: Tool?
    /// `--start`: begin that tool's scan straight away. Scans only read.
    var startImmediately = false
    /// `--panel-window`: also show the menu bar panel in an ordinary window.
    var panelInWindow = false
    /// `--show-popover`: open the menu bar popover at launch.
    var showPopover = false
    /// `--snapshot <folder>`: save a picture of each Otto window there once the
    /// opened tool has finished its scan.
    var snapshotFolder: URL?
    /// `--exit-after-snapshot`: quit once the pictures are saved.
    var exitAfterSnapshot = false
    /// `--snapshot-after <seconds>`: wait this long before taking the pictures, so
    /// schedules and idle timing have had time to do their work.
    var snapshotDelay: TimeInterval = 0
    /// `--appearance light|dark`: use that appearance instead of the system's.
    var appearance: String?
    /// `--tick <seconds>`: how often schedules and idle apps are looked at. Normally 30.
    var tickInterval: TimeInterval = 30
    /// `--minute-seconds <n>`: how long a "minute" lasts when timing idle apps and
    /// background checks. Normally 60; smaller values let the timing be tried out
    /// without waiting for hours.
    var minuteLength: TimeInterval = 60
    /// `--assume-present`: count time as time at the Mac even when nothing is being
    /// typed or clicked, so idle-app timing can be tried out unattended.
    var assumePresent = false
    /// `--background`: open windows without bringing Otto to the front, so an
    /// automated check doesn't take the keyboard from whoever is at the Mac.
    var staysInBackground = false
    /// `--pretend-front <bundle-id>`: treat that app as the one in front, so the
    /// "never the app you are using" rule can be tried out without taking the
    /// keyboard away from whoever is at the Mac.
    var pretendFront: String?
    /// `--demo`: run on sample data alone, for showing the app without touching
    /// anything. None of Otto's real tools, settings or schedules are built.
    var isDemo = false
    /// `--no-model`: don't ask Apple's on-device model, as on a Mac without it.
    var noModel = false
    /// `--demo-steps "<steps>"`: with `--demo`, walk the sample data through some
    /// steps at launch (`say:Quit Chrome and Slack; toggle:slack; confirm`).
    var demoSteps: String?
    /// `--steps "<steps>"`: walk the real front pages through some steps at
    /// launch, each the same call a button makes (`open:caches; wait; confirm`).
    /// These can carry out a run, so they are accepted only with `--home`.
    var liveSteps: String?
    /// `--panel-tab overview|apps`: which half of the menu bar panel to show first.
    var panelTab: String?
    /// `--window-size <width>x<height>`: open the main window at this size, so a
    /// long page can be photographed whole.
    var windowSize: CGSize?

    init(arguments: [String], realHome: URL = FileManager.default.homeDirectoryForCurrentUser) {
        var remaining = arguments.dropFirst().makeIterator()

        /// The value after an option, or `nil` if the next thing is another option.
        func value(for option: String) -> String? {
            guard let next = remaining.next(), !next.hasPrefix("--") else {
                problem = problem ?? "\(option) needs a value."
                return nil
            }
            return next
        }

        while let argument = remaining.next() {
            switch argument {
            case "--home":
                guard let path = value(for: argument) else { break }
                let folder = URL(fileURLWithPath: path, isDirectory: true)
                if let reason = SweepEnvironment.pretendHomeProblem(folder, realHome: realHome) {
                    problem = problem ?? "--home: \(reason)."
                } else {
                    home = folder
                }
            case "--only-bundle-prefix":
                onlyBundlePrefix = value(for: argument)
            case "--open":
                guard let name = value(for: argument) else { break }
                openTool = Tool(rawValue: name)
                if openTool == nil { problem = problem ?? "--open: there is no tool called “\(name)”." }
            case "--snapshot":
                snapshotFolder = value(for: argument).map { URL(fileURLWithPath: $0, isDirectory: true) }
            case "--snapshot-after":
                snapshotDelay = value(for: argument).flatMap(Double.init) ?? 0
            case "--appearance":
                appearance = value(for: argument)
            case "--tick":
                if let seconds = value(for: argument).flatMap(Double.init), seconds >= 0.5 {
                    tickInterval = seconds
                } else {
                    problem = problem ?? "--tick needs a number of seconds, 0.5 or more."
                }
            case "--minute-seconds":
                if let seconds = value(for: argument).flatMap(Double.init), seconds >= 0.05 {
                    minuteLength = seconds
                } else {
                    problem = problem ?? "--minute-seconds needs a number of seconds, 0.05 or more."
                }
            case "--assume-present": assumePresent = true
            case "--background": staysInBackground = true
            case "--pretend-front": pretendFront = value(for: argument)?.lowercased()
            case "--demo": isDemo = true
            case "--no-model": noModel = true
            case "--demo-steps": demoSteps = value(for: argument)
            case "--steps": liveSteps = value(for: argument)
            case "--window-size":
                let parts = (value(for: argument) ?? "").split(separator: "x").compactMap { Double($0) }
                if parts.count == 2, parts[0] >= 600, parts[1] >= 400, parts[0] <= 4000, parts[1] <= 4000 {
                    windowSize = CGSize(width: parts[0], height: parts[1])
                } else {
                    problem = problem ?? "--window-size needs a size like 1000x1400."
                }
            case "--panel-tab":
                panelTab = value(for: argument)
                if let panelTab, PanelTab(rawValue: panelTab) == nil {
                    problem = problem ?? "--panel-tab: there is no tab called “\(panelTab)”."
                }
            case "--start": startImmediately = true
            case "--panel-window": panelInWindow = true
            case "--show-popover": showPopover = true
            case "--exit-after-snapshot": exitAfterSnapshot = true
            default:
                // macOS adds arguments of its own (`-AppleLanguages`, `-psn_…`), all
                // with a single dash, and those are ignored. A double-dash option
                // Otto doesn't know is refused: a mistyped `--home`, or one glued to
                // its value by a script, must stop Otto rather than let it start
                // against the real home folder.
                if argument.hasPrefix("--") {
                    problem = problem ?? "“\(argument)” isn't an option \(Brand.name) knows."
                }
            }
        }

        // The demo has no home folder, no tools and a clock of its own. An option
        // that is about the real ones is a mistake, and is refused, not ignored.
        let usesRealOptions = home != nil || onlyBundlePrefix != nil || openTool != nil || startImmediately
            || tickInterval != 30 || minuteLength != 60 || assumePresent || pretendFront != nil
        if isDemo, usesRealOptions {
            problem = problem
                ?? "--demo runs on sample data alone, so it can't be combined with --home, --only-bundle-prefix, "
                + "--open, --start, --tick, --minute-seconds, --assume-present or --pretend-front."
        }

        // Driving the app from the command line is something a check does, and a
        // check must never be what carries out a run in the real home folder.
        problem = problem ?? LaunchRules.scriptingProblem(
            isDemo: isDemo, hasPretendHome: home != nil,
            hasLiveSteps: liveSteps != nil, hasDemoSteps: demoSteps != nil)

        // Shortening the clock would let the real "quit unused apps" task act within
        // seconds, so those options exist only for a pretend home folder.
        if home == nil, tickInterval != 30 || minuteLength != 60 || assumePresent || pretendFront != nil {
            problem = problem
                ?? "--tick, --minute-seconds, --assume-present and --pretend-front are for trying \(Brand.name) out "
                + "and need --home."
        }
    }

    /// Bad launch options stop Otto before it has built anything, so a mistyped
    /// `--home` can never end up running against the real home folder.
    @MainActor
    func refuseToStart(_ problem: String) -> Never {
        FileHandle.standardError.write(Data("\(Brand.name): \(problem)\n".utf8))
        // An automated check has nobody to press the button.
        if staysInBackground { exit(2) }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "\(Brand.name) can't start with those options"
        alert.informativeText = problem
        alert.addButton(withTitle: "Quit")
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        exit(2)
    }
}

/// Settings as an observable object, saved on every change.
@MainActor
final class SettingsBox: ObservableObject {
    @Published var value: SweepSettings {
        didSet {
            guard value != oldValue, !isReloading else { return }
            if store.lastSaved() != lastSeen {
                // The command-line tool has saved since this copy was read. Writing
                // this copy as it is would quietly undo what it did (switching a
                // task off, say), so its changes are kept and this one is laid on top.
                let merged = SweepSettings.merged(base: oldValue, mine: value, theirs: store.load())
                if merged != value {
                    isReloading = true
                    value = merged
                    isReloading = false
                }
            }
            store.save(value)
            lastSeen = store.lastSaved()
        }
    }
    private let store: SettingsStore
    private var lastSeen: Date?
    private var isReloading = false

    init(store: SettingsStore) {
        self.store = store
        self.value = store.load()
        self.lastSeen = store.lastSaved()
    }

    /// Picks up a change made to the settings file by the command-line tool while
    /// the app is running. Returns `true` if anything changed.
    @discardableResult
    func reloadIfChangedOnDisk() -> Bool {
        let stamp = store.lastSaved()
        guard stamp != lastSeen else { return false }
        lastSeen = stamp
        let loaded = store.load()
        guard loaded != value else { return false }
        isReloading = true
        value = loaded
        isReloading = false
        return true
    }
}

/// Everything the windows share: the engine, the settings and one model per tool.
@MainActor
final class AppState: ObservableObject {

    let environment: SweepEnvironment
    let options: LaunchOptions
    let settings: SettingsBox
    let cleanup: CleanupModel
    let organize: OrganizeModel
    let duplicates: DuplicatesModel
    let installers: InstallersModel
    let apps: RunningAppsModel
    let automation: AutomationModel
    let loginItem: LoginItemModel
    /// The overview, the reviews and the conversation, shared by the menu bar
    /// panel and the window.
    let live: LiveStore

    @Published var tool: Tool = .overview
    /// The one-time note that points out the menu bar icon.
    @Published var showsWelcome = false
    /// The half of the menu bar panel that is showing. Kept for as long as the
    /// app runs, so the panel opens where it was left.
    @Published var panelTab = PanelTab.overview

    /// Supplied by the app delegate, which owns the windows.
    var showMainWindow: () -> Void = {}

    /// A scan or a change is under way in one of the tools.
    var isBusy: Bool { cleanup.isBusy || organize.isBusy || duplicates.isBusy || installers.isBusy }

    init(options: LaunchOptions) {
        let environment = SweepEnvironment(
            home: options.home ?? FileManager.default.homeDirectoryForCurrentUser,
            sandbox: options.home != nil,
            onlyBundleIDPrefix: options.onlyBundlePrefix)
        let settings = SettingsBox(store: environment.settings)

        self.environment = environment
        self.options = options
        self.settings = settings
        self.cleanup = CleanupModel(environment: environment)
        self.organize = OrganizeModel(environment: environment, settings: settings)
        self.duplicates = DuplicatesModel(environment: environment, settings: settings)
        self.installers = InstallersModel(environment: environment)
        self.apps = RunningAppsModel(environment: environment, settings: settings, options: options)
        self.automation = AutomationModel(environment: environment, settings: settings, apps: apps, options: options)
        self.loginItem = LoginItemModel(isAvailable: !environment.isSandbox)
        self.live = LiveStore(
            environment: environment, settings: settings, automation: automation, apps: apps,
            source: SuggestionSources.system(disabled: options.noModel))

        // The first time a tool is used by hand, its area joins the background
        // checks. Until then they stay out of Downloads, Desktop and Documents, so
        // macOS never asks for access to a folder nobody was looking at.
        cleanup.onUse = { [settings] in settings.value.automation.noteUsed(.caches) }
        organize.onUse = { [settings] in settings.value.automation.noteUsed(.organize) }
        duplicates.onUse = { [settings] in settings.value.automation.noteUsed(.duplicates) }
        installers.onUse = { [settings] in settings.value.automation.noteUsed(.installers) }

        // A tool that has just changed something makes the last findings for its
        // area out of date.
        cleanup.onDone = { [automation] in automation.toolFinished(.caches) }
        organize.onDone = { [automation] in automation.toolFinished(.organize) }
        duplicates.onDone = { [automation] in automation.toolFinished(.duplicates) }
        installers.onDone = { [automation] in automation.toolFinished(.installers) }
        automation.isToolBusy = { [weak self] in self?.isBusy ?? false }
        live.openTool = { [weak self] in self?.open($0) }
        if let tab = options.panelTab.flatMap(PanelTab.init(rawValue:)) { panelTab = tab }
    }

    /// The sidebar row to light. For the front pages that is whichever of the
    /// two the screen on show belongs to.
    var sidebarTool: Tool {
        guard tool.isFrontPage else { return tool }
        return live.stack.contains(.chat) ? .ask : .overview
    }

    /// Shows `tool` in the main window, without opening the window.
    func select(_ tool: Tool) {
        self.tool = tool
        switch tool {
        case .overview: live.show(.home)
        case .ask: live.show(.chat)
        default: break
        }
    }

    /// Brings up the main window on the front pages, at whatever screen is open,
    /// so a review started in the menu bar panel carries on in the window.
    func showFrontWindow() {
        if !tool.isFrontPage { tool = .overview }
        showMainWindow()
    }

    /// Brings up the main window on `tool`; with `start`, kicks off its scan too.
    /// Starting a scan never changes anything on disk — every tool previews first.
    func open(_ tool: Tool, start: Bool = false) {
        select(tool)
        showMainWindow()
        guard start else { return }
        switch tool {
        case .cleanup: cleanup.startScan()
        case .organize:
            // The shortcut and the suggestion are both about Downloads, whichever
            // folder was looked at last.
            organize.select(environment.folder("Downloads"))
            organize.preview()
        case .duplicates: duplicates.startScan()
        case .installers: installers.startScan()
        case .apps: apps.refresh()
        case .automation, .overview, .ask: break
        }
    }

    /// `~/Downloads` rather than `/Users/name/Downloads`.
    func displayPath(_ url: URL) -> String {
        Format.path(url, home: environment.home)
    }
}

/// Passes progress from a background task to the main actor, at most a dozen times
/// a second so a fast scan doesn't flood the interface.
final class ProgressRelay<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var lastSent = ContinuousClock.now - .seconds(1)
    private let deliver: @MainActor @Sendable (Value) -> Void

    init(_ deliver: @escaping @MainActor @Sendable (Value) -> Void) {
        self.deliver = deliver
    }

    func send(_ value: Value) {
        let now = ContinuousClock.now
        let due: Bool = lock.withLock {
            guard now - lastSent >= .milliseconds(80) else { return false }
            lastSent = now
            return true
        }
        guard due else { return }
        let deliver = deliver
        Task { @MainActor in deliver(value) }
    }
}
