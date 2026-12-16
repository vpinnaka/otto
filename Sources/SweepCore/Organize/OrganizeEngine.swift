import Foundation

/// Sorts the loose files at the top of a folder into subfolders.
///
/// The organizer only ever *moves* files, and only within the folder it was given:
///
/// - it never deletes anything and never overwrites anything — a name clash gets a
///   number, so both files survive;
/// - it never looks inside subfolders, and leaves folders, apps, hidden files,
///   symbolic links and unfinished downloads where they are;
/// - every move is logged first-hand, so a run can be undone.
public struct OrganizeEngine: Sendable {

    public let home: URL
    public let policy: FolderPolicy
    public let classifier: FileClassifier
    public let calendar: Calendar

    public init(home: URL, classifier: FileClassifier = .standard, calendar: Calendar = .current) {
        self.home = home
        self.policy = FolderPolicy(home: home)
        self.classifier = classifier
        self.calendar = calendar
    }

    // MARK: Plan

    /// Works out what would move where. Reads only; nothing is modified.
    public func plan(for folder: URL, options: OrganizeOptions = OrganizeOptions()) throws -> OrganizePlan {
        let root = try policy.validate(folder, for: .organize)
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let siblingKeys = Set(names.map(FileNaming.key))

        var moves: [PlannedMove] = []
        var leftAlone: [LeftAlone] = []
        var taken: [String: Set<String>] = [:]      // destination folder → names spoken for

        for name in names {
            let url = root.appendingPathComponent(name)
            guard let status = PathSafety.status(of: url) else { continue }

            func skip(_ reason: LeftAlone.Reason) { leftAlone.append(LeftAlone(url: url, reason: reason)) }

            if name.hasPrefix(".") || status.isFlaggedHidden { skip(.hidden); continue }
            if status.isSymbolicLink { skip(.symbolicLink); continue }
            if status.isDirectory { skip(.folder); continue }
            guard status.isRegularFile else { skip(.special); continue }
            if classifier.isUnfinishedDownload(name, siblingKeys: siblingKeys) { skip(.unfinishedDownload); continue }
            guard let kind = classifier.kind(ofFileNamed: name) ?? (options.moveUnrecognized ? .other : nil) else {
                skip(.unrecognizedType)
                continue
            }
            if let cutoff = options.leaveChangedAfter, Self.lastTouched(url, status: status) > cutoff {
                skip(.recentlyChanged)
                continue
            }

            let folder = destinationFolder(in: root, kind: kind, file: url, status: status, layout: options.layout)
            var spokenFor = taken[folder.path] ?? existingNames(in: folder)
            let finalName = FileNaming.firstFree(name, taken: spokenFor)
            spokenFor.insert(FileNaming.key(finalName))
            taken[folder.path] = spokenFor

            moves.append(PlannedMove(
                source: url,
                destination: folder.appendingPathComponent(finalName),
                kind: kind,
                size: status.size,
                fingerprint: status))
        }

        return OrganizePlan(
            root: root, options: options, moves: moves, leftAlone: leftAlone,
            newFolders: missingFolders(for: moves, under: root))
    }

    private func destinationFolder(
        in root: URL, kind: FileKind, file: URL, status: FileStat, layout: OrganizeLayout
    ) -> URL {
        switch layout {
        case .byKind:
            return root.appendingPathComponent(kind.folderName, isDirectory: true)
        case .byKindThenMonth:
            return root
                .appendingPathComponent(kind.folderName, isDirectory: true)
                .appendingPathComponent(monthName(for: file, status: status), isDirectory: true)
        case .byMonth:
            return root.appendingPathComponent(monthName(for: file, status: status), isDirectory: true)
        }
    }

    /// `2026-12`, from the day the file appeared on this disk (its creation date).
    private func monthName(for file: URL, status: FileStat) -> String {
        let created = (try? file.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        let parts = calendar.dateComponents([.year, .month], from: created ?? status.modified)
        let year = String(parts.year ?? 0)
        let month = String(parts.month ?? 0)
        return String(repeating: "0", count: max(0, 4 - year.count)) + year + "-"
            + String(repeating: "0", count: max(0, 2 - month.count)) + month
    }

    /// The latest sign of life from a file: when its contents were written, when it
    /// was renamed or re-tagged, and when it landed in its folder. A download often
    /// keeps the date the server gave it, so the contents' date alone isn't enough.
    static func lastTouched(_ file: URL, status: FileStat) -> Date {
        let values = try? file.resourceValues(
            forKeys: [.attributeModificationDateKey, .addedToDirectoryDateKey, .creationDateKey])
        return [status.modified, values?.attributeModificationDate, values?.addedToDirectoryDate, values?.creationDate]
            .compactMap { $0 }
            .max() ?? status.modified
    }

    private func existingNames(in folder: URL) -> Set<String> {
        Set(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).map(FileNaming.key))
    }

    /// Every folder level between `root` and a destination that doesn't exist yet, shallowest first.
    private func missingFolders(for moves: [PlannedMove], under root: URL) -> [URL] {
        var seen = Set<String>()
        var missing: [URL] = []
        for move in moves {
            for level in levels(from: root, to: move.destinationFolder)
            where !seen.contains(level.path) && PathSafety.status(of: level) == nil {
                seen.insert(level.path)
                missing.append(level)
            }
        }
        return missing.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// `root/A`, `root/A/B` for a destination folder `root/A/B`.
    private func levels(from root: URL, to folder: URL) -> [URL] {
        let extra = folder.pathComponents.dropFirst(root.pathComponents.count)
        var current = root
        return extra.map { component in
            current = current.appendingPathComponent(component, isDirectory: true)
            return current
        }
    }

    // MARK: Apply

    /// Carries out a plan.
    ///
    /// - Parameters:
    ///   - only: restricts the run to these moves; `nil` applies the whole plan.
    ///   - history: where to log the run so it can be undone.
    public func apply(
        _ plan: OrganizePlan,
        only selection: Set<PlannedMove.ID>? = nil,
        history: OrganizeHistory? = nil,
        progress: (@Sendable (_ done: Int, _ total: Int) -> Void)? = nil,
        isCancelled: @Sendable () -> Bool = { false }
    ) -> OrganizeReport {
        let chosen = plan.moves.filter { selection?.contains($0.id) ?? true }
        var moved: [CompletedMove] = []
        var failed: [FailedMove] = []
        var created: [URL] = []
        var cancelled = false

        // The folder may have been moved, replaced or turned into a link since the preview.
        guard let root = try? policy.validate(plan.root, for: .organize), root.path == plan.root.path else {
            failed = chosen.map { FailedMove(file: $0.source, reason: "the folder changed after the preview") }
            return OrganizeReport(
                root: plan.root, moved: [], failed: failed, createdFolders: [], recordID: nil, wasCancelled: false)
        }

        let journal = history?.openJournal(root: root, layout: plan.options.layout)
        let manager = FileManager.default

        for (index, move) in chosen.enumerated() {
            if isCancelled() { cancelled = true; break }
            progress?(index, chosen.count)

            func fail(_ reason: String) { failed.append(FailedMove(file: move.source, reason: reason)) }

            guard let now = PathSafety.status(of: move.source) else { fail("it is no longer there"); continue }
            guard now.isRegularFile, now.isUnchanged(from: move.fingerprint) else {
                fail("it changed after the preview")
                continue
            }
            guard PathSafety.canonical(move.source.deletingLastPathComponent()).path == root.path,
                  PathSafety.isInside(move.destination, root)
            else {
                fail("it is outside the folder being organized")
                continue
            }

            let folder = move.destinationFolder
            do {
                try ensureFolder(folder, under: root) { newFolder in
                    created.append(newFolder)
                    journal?.createdFolder(newFolder)
                }
            } catch {
                fail("the folder “\(folder.lastPathComponent)” couldn't be used: \(describe(error))")
                continue
            }

            // Never overwrite: if the planned name has been taken in the meantime, number it.
            var destination = move.destination
            var attempt = 1
            var outcome: Result<URL, Error>?
            while outcome == nil {
                if PathSafety.status(of: destination) == nil {
                    do {
                        try manager.moveItem(at: move.source, to: destination)
                        outcome = .success(destination)
                        continue
                    } catch let error as CocoaError where error.code == .fileWriteFileExists {
                        // Lost a race for the name; fall through and try the next one.
                    } catch {
                        outcome = .failure(error)
                        continue
                    }
                }
                attempt += 1
                if attempt > 1_000 {
                    outcome = .failure(CocoaError(.fileWriteFileExists))
                } else {
                    destination = folder.appendingPathComponent(
                        FileNaming.numbered(move.source.lastPathComponent, attempt))
                }
            }

            switch outcome {
            case .success(let final)?:
                moved.append(CompletedMove(from: move.source, to: final))
                journal?.moved(from: move.source, to: final, inode: now.inode)
            case .failure(let error)?:
                fail(describe(error))
            case nil:
                break
            }
        }
        progress?(chosen.count, chosen.count)

        return OrganizeReport(
            root: root, moved: moved, failed: failed, createdFolders: created,
            recordID: journal?.hasEntries == true ? journal?.id : nil,
            wasCancelled: cancelled)
    }

    /// Creates `folder` level by level and refuses to route files through anything
    /// that isn't a real directory (a symbolic link could lead to another disk).
    private func ensureFolder(_ folder: URL, under root: URL, onCreate: (URL) -> Void) throws {
        for level in levels(from: root, to: folder) {
            if let status = PathSafety.status(of: level) {
                guard status.isDirectory else { throw CocoaError(.fileWriteFileExists) }
            } else {
                try FileManager.default.createDirectory(at: level, withIntermediateDirectories: false)
                onCreate(level)
            }
        }
    }

    // MARK: Undo

    /// Puts every file from `record` back where it came from.
    ///
    /// A file is only moved back when it is still the file Otto moved and its original
    /// name is free. Folders Otto created are removed only if they are empty again.
    public func undo(_ record: OrganizeRecord, history: OrganizeHistory? = nil) -> UndoReport {
        var restored: [CompletedMove] = []
        var skipped: [FailedMove] = []
        let manager = FileManager.default

        guard let root = try? policy.validate(record.root, for: .organize) else {
            let all = record.moves.map {
                FailedMove(file: $0.to, reason: "the folder that was organized can't be used any more")
            }
            return UndoReport(restored: [], skipped: all, removedFolders: [], keptFolders: record.createdFolders)
        }

        for move in record.moves.reversed() {
            func skip(_ reason: String) { skipped.append(FailedMove(file: move.to, reason: reason)) }

            guard PathSafety.isInside(move.to, root), PathSafety.isInside(move.from, root) else {
                skip("it is outside the folder that was organized")
                continue
            }
            guard let status = PathSafety.status(of: move.to), status.isRegularFile else {
                skip("it is no longer where \(Brand.name) put it")
                continue
            }
            if let inode = move.inode, inode != status.inode {
                skip("a different file now has that name")
                continue
            }
            guard PathSafety.status(of: move.from) == nil else {
                skip("its original name is now used by another file")
                continue
            }
            do {
                try manager.moveItem(at: move.to, to: move.from)
                restored.append(CompletedMove(from: move.to, to: move.from))
            } catch {
                skip(describe(error))
            }
        }

        // Deepest first, and only with rmdir, which refuses anything that isn't empty.
        var removed: [URL] = []
        var kept: [URL] = []
        for folder in record.createdFolders.sorted(by: { $0.pathComponents.count > $1.pathComponents.count }) {
            guard PathSafety.isInside(folder, root), PathSafety.status(of: folder)?.isDirectory == true else { continue }
            if rmdir(folder.path) == 0 { removed.append(folder) } else { kept.append(folder) }
        }

        history?.markUndone(record.id)
        return UndoReport(restored: restored, skipped: skipped, removedFolders: removed, keptFolders: kept)
    }

    private func describe(_ error: Error) -> String {
        (error as NSError).localizedFailureReason ?? error.localizedDescription
    }
}
