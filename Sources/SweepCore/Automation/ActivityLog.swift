import Foundation

/// What one task did during an automatic run (or, for a preview, what it would do).
public struct TaskOutcome: Codable, Hashable, Sendable {
    public var task: AutomationTask
    /// One sentence for the log: "Cleared 21.5 MB of caches and logs (8 items)."
    public var summary: String
    /// Files or apps acted on.
    public var count: Int
    /// Bytes freed, or moved to the Trash.
    public var bytes: Int64
    /// Things that went differently from plan.
    public var problems: [String]
    /// The organize run to hand to undo, when files were moved.
    public var undoRecord: UUID?

    public init(
        task: AutomationTask, summary: String, count: Int = 0, bytes: Int64 = 0,
        problems: [String] = [], undoRecord: UUID? = nil
    ) {
        self.task = task
        self.summary = summary
        self.count = count
        self.bytes = bytes
        self.problems = problems
        self.undoRecord = undoRecord
    }
}

/// One automatic run: when, what set it off, and what each task did.
public struct ActivityEntry: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var date: Date
    /// What started the run: a schedule's name, or "Run Now".
    public var trigger: String
    public var outcomes: [TaskOutcome]

    public init(id: UUID = UUID(), date: Date, trigger: String, outcomes: [TaskOutcome]) {
        self.id = id
        self.date = date
        self.trigger = trigger
        self.outcomes = outcomes
    }

    /// At least one task changed something.
    public var didSomething: Bool { outcomes.contains { $0.count > 0 } }
    public var hasProblems: Bool { outcomes.contains { !$0.problems.isEmpty } }
}

/// Otto's own record of every automatic run, so nothing it does unattended goes
/// unseen. A small JSON file; the oldest entries are dropped past `limit`.
public struct ActivityLog: Sendable {

    public let file: URL
    public let limit: Int

    public init(file: URL, limit: Int = 200) {
        self.file = file
        self.limit = limit
    }

    /// Newest first.
    public func entries() -> [ActivityEntry] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let stored = (try? decoder.decode([ActivityEntry].self, from: data)) ?? []
        return stored.sorted { $0.date > $1.date }
    }

    public func append(_ entry: ActivityEntry) {
        let kept = Array(([entry] + entries()).sorted { $0.date > $1.date }.prefix(limit))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(kept) else { return }
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
