import CryptoKit
import Foundation

/// Finds files with identical contents. Reads only; nothing is modified.
///
/// Files are narrowed down in three passes so that as little as possible is read:
/// same size → same first 64 KB → same SHA-256 of the whole file.
public struct DuplicateFinder: Sendable {

    public let home: URL
    public let policy: FolderPolicy

    static let headLength = 64 * 1024
    private static let chunkLength = 1024 * 1024

    public init(home: URL) {
        self.home = home
        self.policy = FolderPolicy(home: home)
    }

    public func scan(
        _ folders: [URL],
        options: DuplicateOptions = DuplicateOptions(),
        progress: (@Sendable (DuplicateProgress) -> Void)? = nil,
        isCancelled: @Sendable () -> Bool = { false }
    ) throws -> DuplicateScanResult {
        let roots = try mergedRoots(folders)
        let state = ScanState()

        func finish(_ groups: [DuplicateGroup], cancelled: Bool) -> DuplicateScanResult {
            DuplicateScanResult(groups: groups, stats: state.stats, roots: roots, wasCancelled: cancelled)
        }

        // Pass 1: list every regular file, grouped by size.
        for root in roots {
            walk(root, options: options, into: state, progress: progress, isCancelled: isCancelled)
        }
        progress?(.listing(filesSeen: state.stats.filesExamined))
        if isCancelled() { return finish([], cancelled: true) }

        let sameSize = state.bySize.values.filter { $0.count > 1 }
        let total = sameSize.reduce(0) { $0 + $1.count }
        var done = 0
        var groups: [DuplicateGroup] = []

        for bucket in sameSize {
            if isCancelled() { return finish([], cancelled: true) }

            // Pass 2: split by the first 64 KB. Smaller files go straight to the full hash.
            var suspects = [bucket]
            if bucket[0].status.size > Int64(Self.headLength) {
                suspects = split(bucket, state: state) {
                    try Self.hash($0.url, upTo: Self.headLength, isCancelled: isCancelled)
                }
            }

            // Pass 3: confirm with a hash of the whole file.
            for suspect in suspects {
                let confirmed = split(suspect, state: state, keyed: true) { candidate in
                    let digest = try Self.hash(candidate.url, upTo: nil, isCancelled: isCancelled)
                    // Reject a file that was written to while it was being read.
                    guard PathSafety.status(of: candidate.url)?.isUnchanged(from: candidate.status) == true else {
                        throw CocoaError(.fileReadUnknown)
                    }
                    state.stats.bytesHashed += candidate.status.size
                    return digest
                }
                groups.append(contentsOf: confirmed.map(Self.makeGroup))
            }

            done += bucket.count
            progress?(.comparing(done: done, total: total))
        }
        if isCancelled() { return finish([], cancelled: true) }

        groups.sort {
            $0.reclaimableBytes != $1.reclaimableBytes
                ? $0.reclaimableBytes > $1.reclaimableBytes
                : $0.files[0].url.path < $1.files[0].url.path
        }
        return finish(groups, cancelled: false)
    }

    // MARK: Listing

    struct Candidate {
        let url: URL
        let status: FileStat
        var digest = ""
    }

    /// Working state of one scan. Used from a single thread.
    private final class ScanState {
        var stats = DuplicateScanStats()
        var seen = Set<FileIdentity>()
        var bySize: [Int64: [Candidate]] = [:]
        var unreadable = 0
    }

    /// Validates the folders, resolves them, and drops any that sit inside another.
    func mergedRoots(_ folders: [URL]) throws -> [URL] {
        var resolved: [URL] = []
        for folder in folders {
            let root = try policy.validate(folder, for: .duplicateScan)
            if !resolved.contains(where: { $0.path == root.path }) { resolved.append(root) }
        }
        return resolved.filter { root in
            !resolved.contains { other in other.path != root.path && PathSafety.isInside(root, other) }
        }
    }

    private func walk(
        _ root: URL,
        options: DuplicateOptions,
        into state: ScanState,
        progress: (@Sendable (DuplicateProgress) -> Void)?,
        isCancelled: @Sendable () -> Bool
    ) {
        var walkOptions: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !options.includeHidden { walkOptions.insert(.skipsHiddenFiles) }

        guard let walker = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: nil,
            options: walkOptions,
            errorHandler: { _, _ in state.unreadable += 1; return true }
        ) else { return }

        let resolvedHome = PathSafety.canonical(home).path
        let homeLibrary = resolvedHome + "/Library"

        for case let url as URL in walker {
            guard let status = PathSafety.status(of: url) else { continue }
            let name = url.lastPathComponent
            // Dot-files at the top of the home folder configure other tools; never candidates.
            let isHomeDotItem = name.hasPrefix(".") && url.deletingLastPathComponent().path == resolvedHome

            if status.isDirectory {
                let isTrash = name == ".Trash" || name == ".Trashes"
                if isTrash || isHomeDotItem || url.path == homeLibrary || options.excludedFolderNames.contains(name) {
                    walker.skipDescendants()
                }
                continue
            }
            if isHomeDotItem { continue }
            if status.isSymbolicLink { state.stats.skippedSymbolicLinks += 1; continue }
            guard status.isRegularFile else { continue }

            state.stats.filesExamined += 1
            if state.stats.filesExamined % 256 == 0 {
                if isCancelled() { break }
                progress?(.listing(filesSeen: state.stats.filesExamined))
            }

            if status.size == 0 || status.size < options.minimumSize { state.stats.skippedTooSmall += 1; continue }
            if status.isCloudPlaceholder { state.stats.skippedCloudOnly += 1; continue }

            // The same file under a second name (a hard link), or reached through an
            // overlapping folder, is not a duplicate of itself.
            guard state.seen.insert(status.identity).inserted else {
                state.stats.hardLinksCollapsed += 1
                continue
            }
            state.bySize[status.size, default: []].append(Candidate(url: url, status: status))
        }
        state.stats.skippedUnreadable += state.unreadable
        state.unreadable = 0
    }

    // MARK: Hashing

    /// Splits `candidates` into sets that share a key and drops the singletons.
    /// With `keyed`, each survivor remembers its key as its digest.
    private func split(
        _ candidates: [Candidate],
        state: ScanState,
        keyed: Bool = false,
        key: (Candidate) throws -> String
    ) -> [[Candidate]] {
        var buckets: [String: [Candidate]] = [:]
        for var candidate in candidates {
            do {
                let value = try key(candidate)
                if keyed { candidate.digest = value }
                buckets[value, default: []].append(candidate)
            } catch is CancellationError {
                return []
            } catch {
                state.stats.skippedUnreadable += 1
            }
        }
        return buckets.values.filter { $0.count > 1 }
    }

    /// SHA-256 of the first `limit` bytes of a file, or of all of it when `limit` is `nil`.
    static func hash(_ url: URL, upTo limit: Int?, isCancelled: () -> Bool = { false }) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var hasher = SHA256()
        var remaining = limit ?? Int.max
        while remaining > 0 {
            if isCancelled() { throw CancellationError() }
            let chunk = try autoreleasepool {
                try handle.read(upToCount: min(chunkLength, remaining)) ?? Data()
            }
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
            remaining -= chunk.count
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func makeGroup(_ matches: [Candidate]) -> DuplicateGroup {
        let files = matches.map { candidate in
            DuplicateFile(
                url: candidate.url,
                size: candidate.status.size,
                modified: candidate.status.modified,
                created: (try? candidate.url.resourceValues(forKeys: [.creationDateKey]))?.creationDate,
                fingerprint: candidate.status)
        }
        .sorted { $0.age != $1.age ? $0.age < $1.age : $0.url.path < $1.url.path }
        return DuplicateGroup(id: matches[0].digest, size: files[0].size, files: files)
    }
}
