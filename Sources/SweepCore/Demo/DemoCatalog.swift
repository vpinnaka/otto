import Foundation

// The "Ask Otto" preview works on made-up sample data: a handful of pretend caches,
// downloads, duplicate files and apps. Nothing in this folder opens a file, lists a
// folder, looks at a running app or reads a setting. It is plain values and
// arithmetic, so no part of it can touch the Mac it runs on.

/// The four kinds of work the preview can pretend to do.
public enum DemoTask: String, CaseIterable, Sendable, Hashable, Codable {
    case cache, downloads, duplicates, apps
}

/// What a review is about: one kind of work, or the whole suggested plan.
public enum DemoSubject: Sendable, Hashable {
    case plan
    case task(DemoTask)
}

/// One pretend thing the preview can act on.
public struct DemoItem: Sendable, Hashable, Identifiable {
    public let id: String
    public let task: DemoTask
    public let name: String
    /// A line of description. For a duplicate, where the original lives.
    public let note: String
    /// Disk space for files, memory for apps.
    public let megabytes: Int
    /// Downloads: the files that would be moved into this group's folder.
    public var files: [String] = []
    /// Duplicates: where the spare copy is.
    public var extraPath: String?
    /// Apps: how long the app has been idle when the preview starts.
    public var idleMinutes = 0
    public var hasUnsavedWork = false
    public var isPlayingAudio = false
}

public enum DemoCatalog {

    public static let items: [DemoItem] = [
        DemoItem(id: "app", task: .cache, name: "App cache", note: "Unused temporary files", megabytes: 2400),
        DemoItem(id: "browser", task: .cache, name: "Browser cache", note: "Saved web images", megabytes: 800),
        DemoItem(
            id: "images", task: .downloads, name: "Images", note: "JPG, PNG, HEIC", megabytes: 57,
            files: [
                "Coast.jpg", "Lake.heic", "Studio.png", "Forest.jpg", "Sunset.heic", "Logo.png",
                "Route.png", "Team.jpg", "Garden.heic", "City.jpg", "Coffee.jpg", "Print.png",
            ]),
        DemoItem(
            id: "documents", task: .downloads, name: "Documents", note: "PDF, DOCX", megabytes: 18,
            files: [
                "Agenda.docx", "Receipt.pdf", "Menu.pdf", "Meeting notes.docx", "Budget.pdf",
                "Tickets.pdf", "Plan.docx", "Invoice.pdf",
            ]),
        DemoItem(
            id: "installers", task: .downloads, name: "Installers", note: "DMG, PKG", megabytes: 432,
            files: ["Sketch.dmg", "Signal.dmg", "Zoom.pkg", "Firefox.dmg"]),
        DemoItem(
            id: "surf", task: .duplicates, name: "Surf.mov", note: "Movies/Surf.mov", megabytes: 820,
            extraPath: "Downloads/Surf.mov"),
        DemoItem(
            id: "hike", task: .duplicates, name: "Hike.jpg", note: "Pictures/Hike.jpg", megabytes: 12,
            extraPath: "Downloads/Hike.jpg"),
        DemoItem(
            id: "itinerary", task: .duplicates, name: "Itinerary.pdf", note: "Documents/Itinerary.pdf",
            megabytes: 4, extraPath: "Downloads/Itinerary.pdf"),
        DemoItem(id: "chrome", task: .apps, name: "Google Chrome", note: "Web browser", megabytes: 1600,
                 idleMinutes: 120),
        DemoItem(id: "slack", task: .apps, name: "Slack", note: "Messages", megabytes: 800, idleMinutes: 60),
        DemoItem(id: "safari", task: .apps, name: "Safari", note: "Web browser", megabytes: 600, idleMinutes: 0),
        DemoItem(id: "pages", task: .apps, name: "Pages", note: "Unsaved work", megabytes: 400,
                 idleMinutes: 100, hasUnsavedWork: true),
        DemoItem(id: "music", task: .apps, name: "Music", note: "Playing audio", megabytes: 300,
                 idleMinutes: 90, isPlayingAudio: true),
    ]

    private static let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })

    public static func item(_ id: String) -> DemoItem? { byID[id] }

    public static func items(of task: DemoTask) -> [DemoItem] { items.filter { $0.task == task } }

    /// The only names a request to quit or reopen may use. A request that names
    /// anything else is turned down whole; nothing is ever matched in part.
    public static let appIDs: [String] = items(of: .apps).map(\.id)

    /// `ids`, keeping only those of one kind and in the order given.
    public static func ids(_ ids: [String], of task: DemoTask) -> [String] {
        ids.filter { byID[$0]?.task == task }
    }

    /// Megabytes in all: disk space for files, memory for apps.
    public static func megabytes(_ ids: [String]) -> Int {
        ids.reduce(0) { $0 + (byID[$1]?.megabytes ?? 0) }
    }

    /// How many downloaded files the given groups hold.
    public static func fileCount(_ ids: [String]) -> Int {
        ids.reduce(0) { $0 + (byID[$1]?.task == .downloads ? byID[$1]?.files.count ?? 0 : 0) }
    }

    /// `Google Chrome, Slack`.
    public static func names(_ ids: [String]) -> String {
        ids.compactMap { byID[$0]?.name }.joined(separator: ", ")
    }
}
