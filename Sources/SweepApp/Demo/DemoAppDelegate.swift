import AppKit
import Combine
import SwiftUI
import SweepCore

/// Runs Otto as the "Ask Otto" preview alone (`--demo`).
///
/// A delegate of its own, not a mode of the real one, so that a demo launch never
/// builds Otto's real tools at all: no settings are read or saved, no folder is
/// looked into, no running app is listed and no schedule is started. All it owns
/// is the sample data in memory, a menu bar icon, a panel and a window.
@MainActor
final class DemoAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {

    private let options: LaunchOptions
    private let store: DemoStore
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var mainWindow: NSWindow?
    private var panelWindow: NSWindow?
    private var subscriptions: Set<AnyCancellable> = []
    private var showsBadge = false

    init(options: LaunchOptions) {
        self.options = options
        self.store = DemoStore(source: SuggestionSources.system(disabled: options.noModel))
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

        NSApp.mainMenu = MainMenu.make(forDemo: true)
        store.pressKey = { [weak self] name in self?.press(name) }
        installStatusItem()
        configurePopover()
        followPlan()
        showMainWindow()
        if options.panelInWindow {
            showPanelWindow()
        }

        Task { @MainActor [weak self, options] in
            if let steps = options.demoSteps {
                await self?.store.run(steps: steps)
            }
            if options.showPopover {
                try? await Task.sleep(for: .milliseconds(400))
                self?.showPopover()
            }
            if let folder = options.snapshotFolder {
                await self?.saveSnapshots(to: folder)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showMainWindow()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Nothing of the demo is kept for next time, windows included.
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        false
    }

    // MARK: Menu bar icon

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = StatusIcon.image(badged: false)
            button.toolTip = "\(Brand.name) (demo)"
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
    }

    /// The dot on the icon says the sample plan has something ready, as the real
    /// one says Otto has suggestions.
    private func followPlan() {
        store.$session
            .map(\.readyTaskCount)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] count in self?.refreshStatusItem(ready: count) }
            .store(in: &subscriptions)
        refreshStatusItem(ready: store.session.readyTaskCount)
    }

    private func refreshStatusItem(ready: Int) {
        guard let button = statusItem?.button else { return }
        if (ready > 0) != showsBadge {
            showsBadge = ready > 0
            button.image = StatusIcon.image(badged: showsBadge)
        }
        let tip = ready == 0
            ? "\(Brand.name) (demo)"
            : "\(Brand.name) (demo): \(DemoText.count(ready, "sample task")) ready"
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

    private static let menuTabs: [(tab: DemoTab, title: String, symbol: String)] = [
        (.overview, "Overview", "square.grid.2x2"),
        (.chat, "Ask \(Brand.name)", "bubble.left"),
        (.schedules, "Schedules", "calendar"),
        (.history, "History", "clock.arrow.circlepath"),
    ]

    private func showStatusMenu() {
        guard let statusItem else { return }
        popover.performClose(nil)

        let menu = NSMenu()
        let heading = menu.addItem(withTitle: "Demo · sample data", action: nil, keyEquivalent: "")
        heading.isEnabled = false
        for (index, entry) in Self.menuTabs.enumerated() {
            let item = menu.addItem(withTitle: entry.title, action: #selector(selectTab(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.image = NSImage(systemSymbolName: entry.symbol, accessibilityDescription: nil)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Demo Clock", action: #selector(showClock(_:)), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "About \(Brand.name)", action: #selector(showAbout(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit \(Brand.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // Attaching the menu only for this click keeps the left click for the panel.
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    // MARK: Popover

    private func configurePopover() {
        let panel = DemoPanelView(store: store, host: DemoHost(
            openWindow: { [weak self] in self?.showMainWindow() },
            close: { [weak self] in self?.popover.performClose(nil) }))
        let controller = NSHostingController(rootView: panel)
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func showPopover() {
        guard let button = statusItem?.button else { return }
        if !options.staysInBackground { NSApp.activate(ignoringOtherApps: true) }
        // The panel follows the app's look, not the menu bar's (see AppDelegate).
        popover.appearance = NSApp.effectiveAppearance
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    // MARK: Windows

    /// Shows the window on whatever screen the preview has open, so a review
    /// started in the panel carries on here.
    func showMainWindow() {
        popover.performClose(nil)

        let window: NSWindow
        if let existing = mainWindow {
            window = existing
        } else {
            window = makeMainWindow()
            mainWindow = window
        }
        NSApp.setActivationPolicy(.regular)
        bringForward(window)
    }

    private func bringForward(_ window: NSWindow) {
        if options.staysInBackground {
            window.orderFrontRegardless()
        } else {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func makeMainWindow() -> NSWindow {
        let controller = NSHostingController(rootView: DemoWindowView(store: store))
        controller.sceneBridgingOptions = [.toolbars]

        let window = NSWindow(contentViewController: controller)
        window.title = "\(Brand.name) Demo"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        // No saved frame and no restoring: a demo leaves nothing behind.
        window.isRestorable = false
        window.delegate = self
        window.setContentSize(NSSize(width: 1000, height: 700))
        window.contentMinSize = NSSize(width: 800, height: 520)
        window.center()
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === mainWindow else { return }
        Task { @MainActor [weak self] in
            guard self?.panelWindow?.isVisible != true else { return }
            NSApp.setActivationPolicy(.accessory)
        }
    }

    /// The panel in an ordinary window (`--panel-window`), for looking at it
    /// without having to click the menu bar.
    private func showPanelWindow() {
        let panel = DemoPanelView(store: store, host: DemoHost(openWindow: { [weak self] in self?.showMainWindow() }))
        let controller = NSHostingController(rootView: panel)
        controller.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: controller)
        window.title = "\(Brand.name) Demo: menu bar panel"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.center()
        panelWindow = window
        NSApp.setActivationPolicy(.regular)
        bringForward(window)
    }

    // MARK: Menu actions

    @objc private func selectTab(_ sender: NSMenuItem) {
        guard Self.menuTabs.indices.contains(sender.tag) else { return }
        store.act { $0.select(Self.menuTabs[sender.tag].tab) }
        showMainWindow()
    }

    @objc private func showClock(_ sender: Any?) {
        store.act { $0.openTab(.clock) }
        showMainWindow()
    }

    @objc func showSweepWindow(_ sender: Any?) {
        showMainWindow()
    }

    @objc func showAbout(_ sender: Any?) {
        popover.performClose(nil)
        let credits = NSAttributedString(
            string: "This is \(Brand.name)’s demo. Everything it shows is sample data on a pretend clock: no file is "
                + "read, moved or deleted, no app is quit and no setting is saved.",
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor,
            ])
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: Brand.name, .credits: credits])
    }

    // MARK: Diagnostics

    /// The `key` step of `--demo-steps`: hands one key press to the demo window as
    /// if it had been typed there, so Escape and "/" can be checked. The event is
    /// made here and given to the window directly; nothing goes through the
    /// system, so the keyboard of whoever is at the Mac is left alone.
    private func press(_ name: String) {
        guard let window = mainWindow else { return }
        // "sidebar" and "window" move the keyboard instead: to the sidebar list,
        // as a click on one of its rows does, or to nothing in particular.
        if name == "sidebar" || name == "window" {
            func table(in view: NSView?) -> NSView? {
                guard let view else { return nil }
                if view is NSTableView { return view }
                for child in view.subviews { if let found = table(in: child) { return found } }
                return nil
            }
            window.makeFirstResponder(name == "sidebar" ? table(in: window.contentView) : nil)
            return
        }
        let known: [String: (characters: String, code: UInt16)] = [
            "escape": ("\u{1B}", 53), "return": ("\r", 36), "slash": ("/", 44), "/": ("/", 44),
        ]
        let key = known[name] ?? (characters: name, code: 0)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: key.characters,
                charactersIgnoringModifiers: key.characters, isARepeat: false, keyCode: key.code)
            else { continue }
            window.sendEvent(event)
        }
    }

    /// `--snapshot <folder>`: saves a picture of each demo window and a short
    /// account of where the demo stands. The account has no message text in it.
    private func saveSnapshots(to folder: URL) async {
        try? await Task.sleep(for: .milliseconds(700))
        if options.snapshotDelay > 0 {
            try? await Task.sleep(for: .seconds(options.snapshotDelay))
        }

        var windows: [(name: String, window: NSWindow)] = []
        if let window = mainWindow, window.isVisible { windows.append(("main", window)) }
        if let window = panelWindow, window.isVisible { windows.append(("panel", window)) }
        if popover.isShown, let window = popover.contentViewController?.view.window {
            windows.append(("popover", window))
        }

        var report = ["mode: demo (sample data in memory; no real tool was built)"]
        report.append(contentsOf: store.describe())
        report.append(Artwork.report)
        report.append("status item: \(Diagnostics.describe(statusItem))"
            + " dot=\(showsBadge) tooltip=\"\(statusItem?.button?.toolTip ?? "")\"")
        report.append("popover shown: \(popover.isShown)")
        report.append("main window: \(Diagnostics.describe(mainWindow))")
        report.append("activation policy: \(NSApp.activationPolicy() == .regular ? "regular" : "accessory")")
        report.append("windows saved: \(windows.map(\.name).joined(separator: ", "))")

        var saved = Diagnostics.save(windows: windows, report: report, to: folder)
        if let icon = Diagnostics.saveStatusIcons(to: folder) { saved.append(icon) }
        print(saved.map(\.path).joined(separator: "\n"))
        if options.exitAfterSnapshot {
            NSApp.terminate(nil)
        }
    }
}
