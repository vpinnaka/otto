import AppKit
import Combine
import SwiftUI
import SweepCore

/// Owns the menu bar icon, its popover and the main window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {

    private let options: LaunchOptions
    private var state: AppState?
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var mainWindow: NSWindow?
    private var panelWindow: NSWindow?
    private var subscriptions: Set<AnyCancellable> = []
    private var showsBadge = false
    /// The menu a right-click on the icon has open, while it is open.
    private var openStatusMenu: NSMenu?
    private var signalSources: [DispatchSourceSignal] = []
    private var isQuitting = false

    init(options: LaunchOptions) {
        self.options = options
        super.init()
    }

    // MARK: Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let problem = options.problem {
            options.refuseToStart(problem)
        }

        switch options.appearance {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }

        let state = AppState(options: options)
        self.state = state
        state.showMainWindow = { [weak self] in self?.showMainWindow() }

        NSApp.mainMenu = MainMenu.make()
        installStatusItem()
        configurePopover(state)
        followSuggestions(state)
        quitProperlyWhenAskedByTheSystem()
        state.automation.start()

        // The first launch opens the window once, to show where Otto lives. After
        // that, starting Otto only puts the icon in the menu bar.
        let isFirstLaunch = !state.settings.value.hasLaunchedBefore
        if isFirstLaunch {
            state.settings.value.hasLaunchedBefore = true
            state.showsWelcome = true
        }

        if let tool = options.openTool {
            state.open(tool, start: options.startImmediately)
        } else if isFirstLaunch {
            showMainWindow()
        }
        if options.panelInWindow {
            showPanelWindow(state)
        }
        if options.showPopover {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                self?.showPopover()
            }
        }
        // `--steps` walks the front pages through some steps, so that a check
        // can follow a review from end to end. Only ever with a pretend home.
        let steps = options.liveSteps.map { steps in
            Task { @MainActor in await LiveSteps.run(steps, on: state) }
        }
        if let folder = options.snapshotFolder {
            saveSnapshots(to: folder, state: state, after: steps)
        }
    }

    // MARK: Quitting

    /// Quitting stops whatever Otto is in the middle of. The one thing that can't
    /// simply be dropped is a disk image that is open for a look: it would stay
    /// mounted after Otto has gone. So Otto waits the moment it takes to close it.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Asked again while already on the way out: the first request stands.
        guard !isQuitting else { return .terminateCancel }
        guard let state else { return .terminateNow }
        state.automation.shutDown()
        state.installers.cancel()
        if SystemInstallerInspector.finishDiskImageWorkIfIdle() { return .terminateNow }

        isQuitting = true
        DispatchQueue.global(qos: .userInitiated).async {
            SystemInstallerInspector.finishDiskImageWork()
            Self.onMainRunLoop { NSApp.reply(toApplicationShouldTerminate: true) }
        }
        return .terminateLater
    }

    /// Runs `work` on the main thread straight from the run loop.
    ///
    /// While AppKit waits for the answer to "may I quit?" it runs the run loop
    /// itself. If the request to quit came from a block on the main queue, that
    /// block hasn't returned yet, so nothing else sent to the main queue (and no
    /// main-actor task) gets a turn until the wait is over. The answer has to
    /// arrive another way, and so does a quit request made from a signal.
    private nonisolated static func onMainRunLoop(_ work: @escaping @MainActor @Sendable () -> Void) {
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
            MainActor.assumeIsolated(work)
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    /// `kill`, and logging out in a hurry, send a signal rather than a polite
    /// request. Treat it as one, so the same tidying up happens.
    private func quitProperlyWhenAskedByTheSystem() {
        signalSources = [SIGTERM, SIGINT].map(Self.quitSource)
    }

    /// Not tied to the main actor: the signal arrives on a background queue, and
    /// the only thing done there is to hand the request to the main run loop.
    private nonisolated static func quitSource(for number: Int32) -> DispatchSourceSignal {
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .global(qos: .userInitiated))
        source.setEventHandler {
            onMainRunLoop { NSApp.terminate(nil) }
        }
        source.resume()
        return source
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showMainWindow()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    // MARK: Menu bar icon

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = Self.statusImage(badged: false)
            button.toolTip = Brand.name
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
    }

    /// The menu bar icon: the ghost mark as a template image, or the sparkles
    /// symbol where the mark isn't to hand. With `badged`, a dot at the bottom
    /// right says Otto has noticed something worth a look.
    static func statusImage(badged: Bool) -> NSImage? {
        StatusIcon.image(badged: badged)
    }

    /// Keeps the icon's dot and tooltip in step with what Otto has noticed.
    private func followSuggestions(_ state: AppState) {
        state.automation.objectWillChange
            .merge(with: state.settings.objectWillChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshStatusItem() }
            .store(in: &subscriptions)
        refreshStatusItem()
    }

    private func refreshStatusItem() {
        guard let state, let button = statusItem?.button else { return }
        let count = state.automation.findings.count
        if (count > 0) != showsBadge {
            showsBadge = count > 0
            button.image = Self.statusImage(badged: showsBadge)
        }
        let tip = count == 0 ? Brand.name : "\(Brand.name): \(Format.count(count, "suggestion"))"
        if button.toolTip != tip { button.toolTip = tip }
    }

    /// A click opens the panel; a right-click (or Control-click) shows a plain menu.
    @objc private func statusItemClicked(_ sender: Any?) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showStatusMenu()
        } else if popover.isShown {
            popover.performClose(sender)
        } else {
            showPopover()
        }
    }

    private func showStatusMenu() {
        guard let statusItem else { return }
        popover.performClose(nil)

        let menu = NSMenu()
        for (index, tool) in Tool.menuOrder.enumerated() {
            if tool == Tool.frontPages.first { menu.addItem(.separator()) }
            let item = menu.addItem(withTitle: tool.title, action: #selector(selectTool(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil)
        }
        menu.addItem(.separator())
        let run = menu.addItem(
            withTitle: "Run Clean-Up Tasks Now", action: #selector(runAutomationNow(_:)), keyEquivalent: "")
        run.target = self
        // Only there to press when a task is switched on and nothing is running.
        let canRun = state.map { !$0.automation.enabledFileTasks.isEmpty && $0.automation.running == nil } ?? false
        if !canRun { run.action = nil }
        menu.addItem(.separator())
        menu.addItem(withTitle: "About \(Brand.name)", action: #selector(showAbout(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit \(Brand.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // Attaching the menu only for this click keeps the left click for the panel.
        statusItem.menu = menu
        openStatusMenu = menu
        statusItem.button?.performClick(nil)
        openStatusMenu = nil
        statusItem.menu = nil
    }

    // MARK: Scripted clicks (diagnostics)

    /// `--steps "icon"`: a click on the menu bar icon, sent through the event
    /// queue as a real one is. Says whether there was an icon to click.
    func clickStatusIcon(right: Bool) -> Bool {
        guard let button = statusItem?.button else { return false }
        return SyntheticInput.click(button, right: right)
    }

    /// What the menu opened by a right-click holds, or `nil` if none is open.
    /// Closes it, since a script can't choose from it.
    func closeStatusMenu() -> [String]? {
        guard let menu = openStatusMenu else { return nil }
        let titles = menu.items.map { item in
            item.isSeparatorItem ? "-" : item.title + (item.action == nil ? " (off)" : "")
        }
        menu.cancelTracking()
        return titles
    }

    var isPopoverShown: Bool { popover.isShown }

    // MARK: Popover

    private func configurePopover(_ state: AppState) {
        // The panel is told how to close itself, so Escape on its first screen can.
        let panel = MenuBarPanel(state: state, close: { [weak self] in self?.popover.performClose(nil) })
        let controller = NSHostingController(rootView: panel)
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func showPopover() {
        guard let state, let button = statusItem?.button else { return }
        state.settings.reloadIfChangedOnDisk()
        state.apps.clearMessage()
        state.apps.refresh()
        state.loginItem.refresh()
        if !options.staysInBackground { NSApp.activate(ignoringOtherApps: true) }
        // Left alone, a popover takes on the look of what it hangs from: the
        // menu bar, which can be dark over a dark wallpaper while everything
        // else is light. The panel follows the app, like the main window does.
        popover.appearance = NSApp.effectiveAppearance
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    // MARK: Windows

    func showMainWindow() {
        guard let state else { return }
        popover.performClose(nil)

        let window: NSWindow
        if let existing = mainWindow {
            window = existing
        } else {
            window = makeMainWindow(state)
            mainWindow = window
        }
        // While the window is open Otto behaves like an ordinary app, with a Dock
        // icon and a place in the app switcher. Closing it goes back to menu bar only.
        NSApp.setActivationPolicy(.regular)
        bringForward(window)
    }

    /// Shows a window and, unless told to stay in the background, makes Otto the
    /// app in front.
    private func bringForward(_ window: NSWindow) {
        if options.staysInBackground {
            window.orderFrontRegardless()
        } else {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func makeMainWindow(_ state: AppState) -> NSWindow {
        let controller = NSHostingController(rootView: RootView(state: state))
        controller.sceneBridgingOptions = [.toolbars]

        // A size asked for on the command line is for photographing a long
        // page whole, so that window may be taller than the screen.
        let window = options.windowSize == nil
            ? NSWindow(contentViewController: controller)
            : UnboundedWindow(contentViewController: controller)
        window.title = Brand.name
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(options.windowSize ?? NSSize(width: 1000, height: 700))
        window.contentMinSize = NSSize(width: 800, height: 520)
        window.center()
        if !state.environment.isSandbox {
            window.setFrameAutosaveName("SweepMainWindow")
        }
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === mainWindow else { return }
        Task { @MainActor [weak self] in
            guard self?.panelWindow?.isVisible != true else { return }
            NSApp.setActivationPolicy(.accessory)
        }
    }

    /// The menu bar panel in an ordinary window (`--panel-window`), for looking at it
    /// without having to click the menu bar.
    private func showPanelWindow(_ state: AppState) {
        let controller = NSHostingController(rootView: MenuBarPanel(state: state))
        controller.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: controller)
        window.title = "\(Brand.name) menu bar panel"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        panelWindow = window
        NSApp.setActivationPolicy(.regular)
        bringForward(window)
    }

    // MARK: Menu actions

    @objc func selectTool(_ sender: NSMenuItem) {
        guard let state, Tool.menuOrder.indices.contains(sender.tag) else { return }
        state.open(Tool.menuOrder[sender.tag])
    }

    @objc func showSweepWindow(_ sender: Any?) {
        showMainWindow()
    }

    @objc func runAutomationNow(_ sender: Any?) {
        state?.automation.runNow()
    }

    @objc func showAbout(_ sender: Any?) {
        popover.performClose(nil)
        let credits = NSAttributedString(
            string: "Clears caches and logs, organizes folders, finds duplicate files and used installers, "
                + "and quits apps. It works on its own only for the tasks you switch on under Automation, "
                + "and it never empties the Trash.",
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor,
            ])
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: Brand.name, .credits: credits])
    }

    // MARK: Diagnostics

    /// `--snapshot <folder>`: once the opened tool has finished its (read-only) scan,
    /// saves a picture of every Otto window and a short text report of what is on screen.
    private func saveSnapshots(to folder: URL, state: AppState, after steps: Task<Void, Never>?) {
        Task { @MainActor [weak self] in
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: .seconds(180))
            await steps?.value
            try? await Task.sleep(for: .milliseconds(700))
            if let delay = self?.options.snapshotDelay, delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
            }
            while state.isBusy || state.automation.running != nil || state.automation.isChecking
                    || !state.live.looking.isEmpty || state.live.working != nil,
                  clock.now < deadline {
                try? await Task.sleep(for: .milliseconds(150))
            }
            try? await Task.sleep(for: .milliseconds(900))
            guard let self else { return }

            var windows: [(name: String, window: NSWindow)] = []
            if let window = self.mainWindow, window.isVisible { windows.append(("main", window)) }
            if let window = self.panelWindow, window.isVisible { windows.append(("panel", window)) }
            if self.popover.isShown, let window = self.popover.contentViewController?.view.window {
                windows.append(("popover", window))
            }

            var report = Diagnostics.describe(state)
            report.append("status item: \(Diagnostics.describe(self.statusItem))"
                + " dot=\(self.showsBadge) tooltip=\"\(self.statusItem?.button?.toolTip ?? "")\"")
            report.append("popover shown: \(self.popover.isShown)")
            report.append(contentsOf: Diagnostics.notes.map { "input: \($0)" })
            report.append("main window: \(Diagnostics.describe(self.mainWindow))")
            report.append("activation policy: \(NSApp.activationPolicy() == .regular ? "regular" : "accessory")")
            report.append("windows saved: \(windows.map(\.name).joined(separator: ", "))")

            var saved = Diagnostics.save(windows: windows, report: report, to: folder)
            if let icon = Diagnostics.saveStatusIcons(to: folder) { saved.append(icon) }
            print(saved.map(\.path).joined(separator: "\n"))
            if self.options.exitAfterSnapshot {
                NSApp.terminate(nil)
            }
        }
    }
}

/// A window AppKit doesn't push back onto the screen or shrink to fit it. Used
/// only with `--window-size`, to photograph a page taller than the display.
private final class UnboundedWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
