import Foundation

/// Finds and permanently deletes regenerable files in the allow-listed folders.
///
/// Deletion is permanent on purpose: moving caches to the Trash would free nothing,
/// and Otto never empties the Trash. That makes this the one place where a mistake
/// can't be undone, so every item is re-validated immediately before it is touched:
///
/// 1. its category folder must resolve to somewhere inside `~/Library` and outside
///    every ``ProtectedLocations`` folder;
/// 2. the item must sit directly inside that folder; and
/// 3. the item itself must not be a symbolic link.
public struct CleanupEngine: Sendable {

    public let home: URL
    public let categories: [CleanupCategory]
    public let protected: ProtectedLocations

    public init(home: URL, categories: [CleanupCategory]? = nil) {
        self.home = home
        self.categories = categories ?? CleanupCategory.standard(home: home)
        self.protected = ProtectedLocations(home: home)
    }

    // MARK: Scan

    /// Measures what could be reclaimed. Reads only; nothing is modified.
    ///
    /// - Parameter running: lower-cased bundle identifiers and names of the apps
    ///   that are open right now. Their caches are reported as in use.
    public func scan(
        running: Set<String> = [],
        progress: (@Sendable (String) -> Void)? = nil,
        isCancelled: @Sendable () -> Bool = { false }
    ) -> CleanupScan {
        var results: [CleanupCategoryScan] = []
        var cancelled = false

        for category in categories {
            if isCancelled() { cancelled = true; break }

            let root: URL
            switch resolveRoot(of: category) {
            case .missing:
                results.append(CleanupCategoryScan(category: category, items: [], isPresent: false, refusal: nil))
                continue
            case .refused(let reason):
                results.append(CleanupCategoryScan(category: category, items: [], isPresent: true, refusal: reason))
                continue
            case .usable(let resolved):
                root = resolved
            }

            guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else {
                results.append(CleanupCategoryScan(
                    category: category, items: [], isPresent: true,
                    refusal: "macOS didn't allow \(Brand.name) to read this folder"))
                continue
            }

            let ownerRunning = category.ownerBundleIDs.contains { running.contains($0.lowercased()) }
            var items: [CleanupItem] = []

            for name in names {
                if isCancelled() { cancelled = true; break }
                let url = root.appendingPathComponent(name)
                guard let status = PathSafety.status(of: url), !status.isSymbolicLink else { continue }
                guard status.isDirectory || status.isRegularFile else { continue }
                progress?(name)

                var blocked: String?
                if status.isDirectory, (try? FileManager.default.contentsOfDirectory(atPath: url.path)) == nil {
                    blocked = "macOS restricts access to this folder"
                }
                let measure = blocked == nil ? FileSizing.measure(url, isCancelled: isCancelled) : TreeMeasure()
                if blocked == nil, measure.bytes == 0 { continue }

                items.append(CleanupItem(
                    categoryID: category.id,
                    url: url,
                    isDirectory: status.isDirectory,
                    bytes: measure.bytes,
                    fileCount: measure.files,
                    lastChanged: measure.newestChange,
                    inUse: ownerRunning || Self.isInUse(name: name, running: running),
                    blockedReason: blocked
                ))
            }

            items.sort { ($0.bytes, $1.name) > ($1.bytes, $0.name) }
            results.append(CleanupCategoryScan(category: category, items: items, isPresent: true, refusal: nil))
            if cancelled { break }
        }
        return CleanupScan(categories: results, wasCancelled: cancelled)
    }

    /// A cache folder counts as in use when it is named after something running:
    /// `com.example.app`, `com.example.app.helper`, `example-updater`, or plain `Example`.
    static func isInUse(name: String, running: Set<String>) -> Bool {
        let lowered = name.lowercased()
        return running.contains { token in
            token.count >= 3
                && (lowered == token || lowered.hasPrefix(token + ".") || lowered.hasPrefix(token + "-"))
        }
    }

    /// The names a running app's caches are likely to be filed under, lower-cased.
    ///
    /// Apps don't follow one convention: Chrome (`com.google.Chrome`) keeps its cache
    /// in a folder called `Google`, others use the bundle identifier, the display
    /// name, or the identifier's last part. All of these are offered as matches, and
    /// a false match only means an item starts out unticked.
    public static func usageTokens(bundleID: String?, name: String?) -> Set<String> {
        var tokens = Set<String>()
        if let name = name?.lowercased(), !name.isEmpty { tokens.insert(name) }
        guard let id = bundleID?.lowercased(), !id.isEmpty else { return tokens }
        tokens.insert(id)

        let parts = id.split(separator: ".").map(String.init)
        if parts.count >= 3 {
            // `com.google.chrome` → `google`. Apple is left out: something of Apple's
            // is always running, which would mark every "Apple" folder forever.
            if parts[1] != "apple" { tokens.insert(parts[1]) }
            tokens.insert(parts[parts.count - 1])
        }
        return tokens
    }

    // MARK: Clean

    /// Permanently deletes the contents of `items`.
    ///
    /// Folders are emptied rather than removed, so an app that expects its cache
    /// folder to exist still finds it. Items that fail validation are reported as
    /// refused and left exactly as they were.
    public func clean(
        _ items: [CleanupItem],
        progress: (@Sendable (String) -> Void)? = nil,
        isCancelled: @Sendable () -> Bool = { false }
    ) -> CleanupReport {
        var outcomes: [CleanupOutcome] = []
        var cancelled = false

        for item in items {
            if isCancelled() { cancelled = true; break }

            // Everything below works on the freshly resolved location, never on the
            // path remembered from the scan.
            let target: URL
            switch validate(item) {
            case .failure(let refusal):
                outcomes.append(CleanupOutcome(item: item, freedBytes: 0, refusal: refusal.reason, problems: []))
                continue
            case .success(let resolved):
                target = resolved
            }
            progress?(item.name)

            let before = FileSizing.measure(target).bytes
            var problems: [String] = []
            let manager = FileManager.default

            if PathSafety.status(of: target)?.isDirectory == true {
                let children = (try? manager.contentsOfDirectory(atPath: target.path)) ?? []
                for child in children {
                    if isCancelled() { cancelled = true; break }
                    do {
                        // `removeItem` unlinks symbolic links it meets; it never follows them.
                        try manager.removeItem(at: target.appendingPathComponent(child))
                    } catch {
                        problems.append("\(child): \(error.localizedDescription)")
                    }
                }
            } else {
                do {
                    try manager.removeItem(at: target)
                } catch {
                    problems.append(error.localizedDescription)
                }
            }

            let after = FileSizing.measure(target).bytes
            outcomes.append(CleanupOutcome(
                item: item, freedBytes: max(0, before - after), refusal: nil, problems: problems))
            if cancelled { break }
        }
        return CleanupReport(outcomes: outcomes, wasCancelled: cancelled)
    }

    // MARK: Validation

    enum RootState: Equatable {
        case missing
        case refused(String)
        case usable(URL)
    }

    /// Resolves a category folder and checks that it is still a safe place to delete from.
    func resolveRoot(of category: CleanupCategory) -> RootState {
        guard PathSafety.status(of: category.root) != nil else { return .missing }
        let resolved = PathSafety.canonical(category.root)
        guard PathSafety.status(of: resolved)?.isDirectory == true else {
            return .refused("it isn't a folder")
        }
        let library = PathSafety.canonical(home.appendingPathComponent("Library", isDirectory: true))
        guard PathSafety.isInside(resolved, library) else {
            return .refused("it resolves to a location outside ~/Library")
        }
        if let reason = protected.reasonToLeaveAlone(resolved) {
            return .refused(reason)
        }
        return .usable(resolved)
    }

    struct Refusal: Error, Equatable {
        let reason: String
    }

    /// Checks `item` against the disk as it is now, not as it was when scanned.
    /// Returns the resolved location to delete from, or the reason to leave it alone.
    func validate(_ item: CleanupItem) -> Result<URL, Refusal> {
        guard let category = categories.first(where: { $0.id == item.categoryID }) else {
            return .failure(Refusal(reason: "it doesn't belong to a known cleanup category"))
        }
        let root: URL
        switch resolveRoot(of: category) {
        case .missing:
            return .failure(Refusal(reason: "its category folder no longer exists"))
        case .refused(let reason):
            return .failure(Refusal(reason: "the category folder was refused: \(reason)"))
        case .usable(let resolved):
            root = resolved
        }

        let name = item.url.lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else {
            return .failure(Refusal(reason: "it has no usable name"))
        }
        let parent = PathSafety.canonical(item.url.deletingLastPathComponent())
        guard parent.path == root.path else {
            return .failure(Refusal(
                reason: "it is not directly inside \(Format.path(category.root, home: home))"))
        }

        let target = root.appendingPathComponent(name)
        guard let status = PathSafety.status(of: target) else {
            return .failure(Refusal(reason: "it no longer exists"))
        }
        if status.isSymbolicLink {
            return .failure(Refusal(reason: "it is a symbolic link"))
        }
        guard status.isDirectory || status.isRegularFile else {
            return .failure(Refusal(reason: "it is not a file or folder"))
        }
        if let reason = protected.reasonToLeaveAlone(target) {
            return .failure(Refusal(reason: reason))
        }
        return .success(target)
    }
}
