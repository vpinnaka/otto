import Foundation

/// What one organize run did, as read back from the history folder.
public struct OrganizeRecord: Identifiable, Equatable, Sendable {
    public struct Move: Equatable, Sendable {
        public let from: URL
        public let to: URL
        /// Inode of the moved file. Undo uses it to confirm the file at `to` is still
        /// the one Otto put there.
        public let inode: UInt64?
    }

    public let id: UUID
    public let root: URL
    public let date: Date
    public let layout: String
    public var createdFolders: [URL]
    public var moves: [Move]
    public var undoneAt: Date?

    public var canUndo: Bool { undoneAt == nil && !moves.isEmpty }
}

/// Append-only log of organize runs, one JSON-lines file per run.
///
/// Each move is written to disk as it happens, so a run interrupted half-way (a
/// crash, a power cut) still has an accurate record and can still be undone.
public struct OrganizeHistory: Sendable {

    public let directory: URL
    /// Older runs beyond this many are dropped from the history folder.
    public let limit: Int

    public init(directory: URL, limit: Int = 50) {
        self.directory = directory
        self.limit = limit
    }

    /// Newest first.
    public func records() -> [OrganizeRecord] {
        files().compactMap(Self.read).sorted { $0.date > $1.date }
    }

    public func record(_ id: UUID) -> OrganizeRecord? {
        file(for: id).flatMap(Self.read)
    }

    /// The most recent run in `root` that hasn't been undone.
    public func latestUndoable(in root: URL) -> OrganizeRecord? {
        let target = PathSafety.canonical(root).path
        return records().first { $0.canUndo && PathSafety.canonical($0.root).path == target }
    }

    public func markUndone(_ id: UUID, at date: Date = Date()) {
        guard let file = file(for: id) else { return }
        Self.append(Line(type: "undone", date: date.timeIntervalSince1970), to: file)
    }

    func openJournal(root: URL, layout: OrganizeLayout, date: Date = Date()) -> Journal {
        Journal(history: self, root: root, layout: layout, date: date)
    }

    // MARK: Files

    private func files() -> [URL] {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)) ?? []
        return contents.filter { $0.pathExtension == "jsonl" }
    }

    private func file(for id: UUID) -> URL? {
        files().first { $0.lastPathComponent.contains(id.uuidString) }
    }

    fileprivate func newFile(id: UUID, date: Date) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Ten-digit timestamps sort the same alphabetically and chronologically.
        let name = "\(Int(date.timeIntervalSince1970))-\(id.uuidString).jsonl"
        let url = directory.appendingPathComponent(name)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        prune()
        return url
    }

    /// Removes Otto's own oldest log files; never anything else.
    private func prune() {
        let sorted = files().sorted { $0.lastPathComponent > $1.lastPathComponent }
        for stale in sorted.dropFirst(limit) {
            try? FileManager.default.removeItem(at: stale)
        }
    }

    // MARK: Encoding

    fileprivate struct Line: Codable {
        var type: String            // run | folder | move | undone
        var id: String?
        var root: String?
        var date: Double?
        var layout: String?
        var path: String?
        var from: String?
        var to: String?
        var inode: UInt64?
    }

    fileprivate static func append(_ line: Line, to file: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var data = try? encoder.encode(line), let handle = try? FileHandle(forWritingTo: file) else { return }
        data.append(0x0A)
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }

    private static func read(_ file: URL) -> OrganizeRecord? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let decoder = JSONDecoder()
        var record: OrganizeRecord?

        // A torn last line from an interrupted write simply fails to decode and is skipped.
        for raw in text.split(separator: "\n") {
            guard let line = try? decoder.decode(Line.self, from: Data(raw.utf8)) else { continue }
            switch line.type {
            case "run":
                guard let id = line.id.flatMap(UUID.init(uuidString:)), let root = line.root else { continue }
                record = OrganizeRecord(
                    id: id,
                    root: URL(fileURLWithPath: root, isDirectory: true),
                    date: Date(timeIntervalSince1970: line.date ?? 0),
                    layout: line.layout ?? "",
                    createdFolders: [], moves: [], undoneAt: nil)
            case "folder":
                if let path = line.path {
                    record?.createdFolders.append(URL(fileURLWithPath: path, isDirectory: true))
                }
            case "move":
                if let from = line.from, let to = line.to {
                    record?.moves.append(OrganizeRecord.Move(
                        from: URL(fileURLWithPath: from, isDirectory: false),
                        to: URL(fileURLWithPath: to, isDirectory: false),
                        inode: line.inode))
                }
            case "undone":
                record?.undoneAt = Date(timeIntervalSince1970: line.date ?? 0)
            default:
                continue
            }
        }
        return record
    }

    /// Writer for one run. The log file is created on the first entry, so a run that
    /// moves nothing leaves no trace.
    final class Journal {
        let id = UUID()
        private let history: OrganizeHistory
        private let root: URL
        private let layout: OrganizeLayout
        private let date: Date
        private var file: URL?
        private var failed = false

        fileprivate init(history: OrganizeHistory, root: URL, layout: OrganizeLayout, date: Date) {
            self.history = history
            self.root = root
            self.layout = layout
            self.date = date
        }

        var hasEntries: Bool { file != nil }

        func createdFolder(_ url: URL) {
            write(Line(type: "folder", path: url.path))
        }

        func moved(from: URL, to: URL, inode: UInt64?) {
            write(Line(type: "move", from: from.path, to: to.path, inode: inode))
        }

        private func write(_ line: Line) {
            if file == nil, !failed {
                do {
                    let created = try history.newFile(id: id, date: date)
                    OrganizeHistory.append(Line(
                        type: "run", id: id.uuidString, root: root.path,
                        date: date.timeIntervalSince1970, layout: layout.rawValue), to: created)
                    file = created
                } catch {
                    failed = true
                }
            }
            if let file { OrganizeHistory.append(line, to: file) }
        }
    }
}
