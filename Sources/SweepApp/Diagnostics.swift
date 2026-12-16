import AppKit
import SweepCore

/// Support for `--snapshot`: pictures of Otto's own windows and a plain-text
/// account of what they show. Used to check the interface without clicking through
/// it by hand. It only ever looks; it presses nothing.
@MainActor
enum Diagnostics {

    /// A PNG of the window, title bar included, drawn from its own views.
    static func picture(of window: NSWindow) -> Data? {
        guard let view = window.contentView?.superview ?? window.contentView else { return nil }
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap.representation(using: .png, properties: [:])
    }

    /// Writes one PNG per window plus `report.txt`. Returns the files written.
    /// What scripted clicks and key presses found, for the report.
    static var notes: [String] = []

    static func save(windows: [(name: String, window: NSWindow)], report: [String], to folder: URL) -> [URL] {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var written: [URL] = []
        for (name, window) in windows {
            let file = folder.appendingPathComponent("\(name).png")
            if let data = picture(of: window), (try? data.write(to: file)) != nil {
                written.append(file)
            }
        }
        let file = folder.appendingPathComponent("report.txt")
        if (try? Data((report.joined(separator: "\n") + "\n").utf8).write(to: file)) != nil {
            written.append(file)
        }
        return written
    }

    static func describe(_ state: AppState) -> [String] {
        var lines = [
            "home: \(state.environment.home.path)",
            "sandbox: \(state.environment.isSandbox)",
            "tool: \(state.tool.rawValue)",
            "sidebar row: \(state.sidebarTool.rawValue)",
            "welcome shown: \(state.showsWelcome)",
            Artwork.report,
        ]

        let cleanup = state.cleanup
        lines.append("cleanup: \(cleanup.phase)"
            + (cleanup.scan.map { scan in
                " items=\(scan.allItems.filter(\.isCleanable).count)"
                    + " bytes=\(scan.totalBytes)"
                    + " ticked=\(cleanup.selectedItems.count)"
                    + " tickedBytes=\(cleanup.selectedBytes)"
                    + " inUse=\(scan.allItems.filter(\.inUse).count)"
            } ?? ""))

        let organize = state.organize
        lines.append("organize: \(organize.phase) folder=\(organize.folder.path)"
            + (organize.plan.map { " moves=\($0.moves.count) leftAlone=\($0.leftAlone.count) newFolders=\($0.newFolders.count)" } ?? "")
            + (organize.errorMessage.map { " error=\($0)" } ?? "")
            + " undoable=\(organize.undoable != nil)")

        let duplicates = state.duplicates
        lines.append("duplicates: \(duplicates.phase) folders=\(duplicates.folders.count)"
            + (duplicates.result.map {
                " groups=\($0.groups.count) spare=\($0.duplicateCount) reclaimable=\($0.reclaimableBytes)"
                    + " ticked=\(duplicates.selectedFiles.count)"
            } ?? "")
            + (duplicates.errorMessage.map { " error=\($0)" } ?? ""))

        let apps = state.apps
        lines.append("apps: groups=\(apps.groups.count) listed=\(apps.appCount) quittable=\(apps.quittableApps.count)"
            + " restriction=\(apps.restrictionPrefix ?? "none")")
        for group in apps.groups {
            let names = group.apps.map { $0.app.name + ($0.isPinned ? " (keep open)" : "") }
            lines.append("  \(group.group.title): \(names.joined(separator: ", "))")
        }
        let unused = apps.unused.map(\.name).sorted().joined(separator: ", ")
        lines.append("  unused (\(apps.unusedThresholdText)): \(unused.isEmpty ? "none" : unused)")
        lines.append("login item: available=\(state.loginItem.isAvailable) enabled=\(state.loginItem.isEnabled)")

        let installers = state.installers
        lines.append("installers: \(installers.phase)"
            + (installers.scan.map {
                " found=\($0.items.count) removable=\($0.removable.count) confirmed=\($0.confirmed.count)"
                    + " kept=\($0.kept.count) ticked=\(installers.selectedItems.count)"
                    + " tickedBytes=\(installers.selectedBytes)"
            } ?? ""))
        for item in installers.scan?.items ?? [] {
            lines.append("  \(item.isRemovable ? (installers.isSelected(item) ? "[x]" : "[ ]") : "kept") "
                + "\(item.url.lastPathComponent): \(item.explanation)")
        }

        let automation = state.automation
        let chosen = state.settings.value.automation
        lines.append("automation: on=[\(chosen.enabledTasks.map(\.rawValue).joined(separator: ","))]"
            + " status=\"\(automation.statusLine)\""
            + " running=\(automation.running ?? "no") checking=\(automation.isChecking)"
            + " lastChecked=\(automation.lastChecked.map { $0.formatted(date: .omitted, time: .standard) } ?? "never")"
            + " checks=\(chosen.backgroundChecks) areas=[\(chosen.checkAreas.map(\.rawValue).joined(separator: ","))]")
        if let note = automation.note { lines.append("  note: \(note)") }
        for schedule in automation.schedules {
            lines.append("  schedule “\(schedule.name)”: \(schedule.recurrence.summary())"
                + " tasks=[\(schedule.tasks.map(\.rawValue).joined(separator: ","))]"
                + " runnable=[\(automation.runnable(schedule).map(\.rawValue).joined(separator: ","))]"
                + " paused=\(schedule.isPaused)"
                + " lastRun=\(schedule.lastRun.map { $0.formatted(date: .omitted, time: .standard) } ?? "never")")
        }
        for finding in automation.findings {
            lines.append("  suggestion [\(finding.task.rawValue)]: \(finding.headline)")
        }
        for task in AutomationTask.allCases {
            if let preview = automation.previews[task] { lines.append("  preview [\(task.rawValue)]: \(preview)") }
        }
        lines.append("  log entries: \(automation.entries.count)")
        for entry in automation.entries.prefix(8) {
            lines.append("    \(entry.date.formatted(date: .omitted, time: .standard)) \(entry.trigger): "
                + entry.outcomes.map(\.summary).joined(separator: " | "))
            for problem in entry.outcomes.flatMap(\.problems) { lines.append("      ! \(problem)") }
        }

        lines.append(contentsOf: state.live.describe())
        return lines
    }

    /// The menu bar icon without and with its dot, enlarged, on a light and a dark
    /// strip. The real menu bar can't be photographed from inside the app.
    static func saveStatusIcons(to folder: URL) -> URL? {
        let scale: CGFloat = 6
        let cell = NSSize(width: 34 * scale, height: 24 * scale)
        let size = NSSize(width: cell.width * 2, height: cell.height * 2)
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: bitmap)
        else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        for (row, dark) in [false, true].enumerated() {
            for (column, badged) in [false, true].enumerated() {
                let origin = NSPoint(x: CGFloat(column) * cell.width, y: CGFloat(1 - row) * cell.height)
                let frame = NSRect(origin: origin, size: cell)
                (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
                frame.fill()
                guard let icon = StatusIcon.image(badged: badged) else { continue }
                let drawn = NSSize(width: icon.size.width * scale, height: icon.size.height * scale)
                let target = NSRect(
                    x: frame.midX - drawn.width / 2, y: frame.midY - drawn.height / 2,
                    width: drawn.width, height: drawn.height)
                // A template image is a mask: draw it, then tint what was drawn.
                let tinted = NSImage(size: drawn, flipped: false) { bounds in
                    icon.draw(in: bounds)
                    (dark ? NSColor.white : NSColor.black).set()
                    bounds.fill(using: .sourceIn)
                    return true
                }
                tinted.draw(in: target)
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        let file = folder.appendingPathComponent("status-item.png")
        guard let data = bitmap.representation(using: .png, properties: [:]),
              (try? data.write(to: file)) != nil else { return nil }
        return file
    }

    static func describe(_ item: NSStatusItem?) -> String {
        guard let item, let button = item.button else { return "none" }
        let frame = button.window?.frame ?? .zero
        let onScreen = NSScreen.screens.contains { $0.frame.intersects(frame) }
        return "visible=\(item.isVisible) hasImage=\(button.image != nil)"
            + " frame=\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
            + " onScreen=\(onScreen)"
    }

    static func describe(_ window: NSWindow?) -> String {
        guard let window else { return "not created" }
        return "visible=\(window.isVisible) key=\(window.isKeyWindow)"
            + " size=\(Int(window.frame.width))x\(Int(window.frame.height))"
    }
}
