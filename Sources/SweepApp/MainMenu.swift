import AppKit
import SweepCore

/// The menu bar menus shown while Otto's window is open. Built by hand because
/// the app has no storyboard or nib.
@MainActor
enum MainMenu {

    /// With `forDemo`, the menus of a `--demo` launch: the same, without the list
    /// of real tools.
    static func make(forDemo: Bool = false) -> NSMenu {
        let main = NSMenu()
        main.addItem(submenu(application()))
        main.addItem(submenu(file()))
        main.addItem(submenu(edit()))
        main.addItem(submenu(view(includingTools: !forDemo)))
        let window = window()
        main.addItem(submenu(window))
        NSApp.windowsMenu = window
        return main
    }

    private static func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private static func application() -> NSMenu {
        let menu = NSMenu(title: Brand.name)
        menu.addItem(withTitle: "About \(Brand.name)", action: #selector(AppDelegate.showAbout(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Hide \(Brand.name)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = menu.addItem(
            withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit \(Brand.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    private static func file() -> NSMenu {
        let menu = NSMenu(title: "File")
        menu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        return menu
    }

    private static func edit() -> NSMenu {
        let menu = NSMenu(title: "Edit")
        menu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        return menu
    }

    private static func view(includingTools: Bool) -> NSMenu {
        let menu = NSMenu(title: "View")
        if includingTools {
            // The tools keep ⌘1 to ⌘6; the front pages follow them.
            for (index, tool) in Tool.menuOrder.enumerated() {
                if tool == Tool.frontPages.first { menu.addItem(.separator()) }
                let item = menu.addItem(
                    withTitle: tool.title, action: #selector(AppDelegate.selectTool(_:)),
                    keyEquivalent: "\(index + 1)")
                item.tag = index
            }
            menu.addItem(.separator())
        }
        let sidebar = menu.addItem(
            withTitle: "Show or Hide Sidebar", action: #selector(NSSplitViewController.toggleSidebar(_:)),
            keyEquivalent: "s")
        sidebar.keyEquivalentModifierMask = [.command, .control]
        return menu
    }

    private static func window() -> NSMenu {
        let menu = NSMenu(title: "Window")
        menu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        menu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: Brand.name, action: #selector(AppDelegate.showSweepWindow(_:)), keyEquivalent: "0")
        return menu
    }
}
