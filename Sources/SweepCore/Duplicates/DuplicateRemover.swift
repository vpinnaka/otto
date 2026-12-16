import Foundation

/// Moves chosen duplicates to the Trash.
///
/// The rule that matters — **every group keeps at least one intact copy** — is
/// enforced here, not in the interface. Whatever selection arrives, a group is
/// touched only if a copy outside the selection still exists unchanged on disk.
public struct DuplicateRemover: Sendable {

    public let trasher: any Trasher

    public init(trasher: any Trasher = SystemTrasher()) {
        self.trasher = trasher
    }

    /// - Parameter selection: ids of the files the user wants gone.
    public func remove(
        _ selection: Set<DuplicateFile.ID>,
        from groups: [DuplicateGroup],
        progress: (@Sendable (_ done: Int, _ total: Int) -> Void)? = nil,
        isCancelled: @Sendable () -> Bool = { false }
    ) -> DuplicateRemovalReport {
        var removed: [RemovedDuplicate] = []
        var skipped: [SkippedDuplicate] = []
        var cancelled = false
        let total = groups.reduce(0) { $0 + $1.files.filter { selection.contains($0.id) }.count }
        var done = 0

        groupLoop: for group in groups {
            let marked = group.files.filter { selection.contains($0.id) }
            guard !marked.isEmpty else { continue }

            // From checking that a copy is staying to moving the others, nobody else
            // may be doing the same to this group. See ``RemovalLock``.
            let lock = RemovalLock()
            defer { lock.release() }

            func skipAll(_ reason: String) {
                skipped.append(contentsOf: marked.map { SkippedDuplicate(file: $0, reason: reason) })
                done += marked.count
            }

            let kept = group.files.filter { !selection.contains($0.id) }
            guard !kept.isEmpty else {
                skipAll("removing it would leave no copy at all")
                continue
            }

            // A kept copy only counts if it is still there and untouched since the scan.
            let survivors = kept.compactMap { file -> FileIdentity? in
                guard let now = PathSafety.status(of: file.url), now.isRegularFile,
                      now.isUnchanged(from: file.fingerprint)
                else { return nil }
                return now.identity
            }
            guard !survivors.isEmpty else {
                skipAll("the copy that was going to be kept has changed or gone")
                continue
            }

            for file in marked {
                if isCancelled() { cancelled = true; break groupLoop }
                done += 1
                progress?(done, total)

                func skip(_ reason: String) { skipped.append(SkippedDuplicate(file: file, reason: reason)) }

                guard let now = PathSafety.status(of: file.url) else { skip("it is no longer there"); continue }
                guard now.isRegularFile, now.isUnchanged(from: file.fingerprint) else {
                    skip("it changed after the scan")
                    continue
                }
                guard !survivors.contains(now.identity) else {
                    skip("it is the same file as the copy being kept")
                    continue
                }
                guard !PathSafety.isInTrash(file.url) else { skip("it is already in the Trash"); continue }

                do {
                    let destination = try trasher.trash(file.url)
                    removed.append(RemovedDuplicate(file: file, trashedTo: destination))
                } catch {
                    skip(error.localizedDescription)
                }
            }
        }
        return DuplicateRemovalReport(removed: removed, skipped: skipped, wasCancelled: cancelled)
    }
}

/// Lets only one removal at a time check a group of copies and act on it.
///
/// Otto can remove duplicates from three places: the Duplicates page, a schedule
/// and the command line. Each checks that a copy is staying before it moves the
/// others. Two of them doing that at the same instant, with different ideas of
/// which copy to keep, could each see the other's copy still in place and then
/// each move it. Taking turns closes that gap: whoever comes second finds that
/// its copy to keep has gone and leaves the group alone.
///
/// The lock is a file lock, so it also holds between the app and the command-line
/// tool. If the lock file can't be opened the removal carries on without it, with
/// the same checks as before.
struct RemovalLock {
    private let descriptor: Int32

    init() {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(Brand.identifierPrefix).duplicates.lock").path
        descriptor = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        if descriptor >= 0 { flock(descriptor, LOCK_EX) }
    }

    func release() {
        guard descriptor >= 0 else { return }
        flock(descriptor, LOCK_UN)
        close(descriptor)
    }
}
