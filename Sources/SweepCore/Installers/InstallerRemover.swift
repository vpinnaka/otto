import Foundation

/// Moves used installers to the Trash.
///
/// Like every other removal in Otto this goes to the Trash, never a permanent
/// delete, and each file is checked again at the last moment: it must still be the
/// file that was inspected, still sit in one of the folders Otto looks in, and the
/// app that made it redundant must still be installed.
public struct InstallerRemover: Sendable {

    public let trasher: any Trasher
    public let searchFolders: [URL]

    public init(trasher: any Trasher = SystemTrasher(), searchFolders: [URL]) {
        self.trasher = trasher
        self.searchFolders = searchFolders
    }

    /// - Parameter runningBundlePaths: bundle paths of the apps that are open now.
    ///   There is no default on purpose: an app copy that has been opened since it
    ///   was checked must not be pulled out from under itself.
    public func remove(
        _ items: [InstallerItem],
        runningBundlePaths: Set<String>,
        progress: (@Sendable (_ done: Int, _ total: Int) -> Void)? = nil,
        isCancelled: @Sendable () -> Bool = { false }
    ) -> InstallerRemovalReport {
        let roots = searchFolders.map(PathSafety.canonical)
        let running = Set(runningBundlePaths.map(PathSafety.canonicalPath))
        var removed: [RemovedInstaller] = []
        var skipped: [SkippedInstaller] = []
        var cancelled = false

        for (index, item) in items.enumerated() {
            if isCancelled() { cancelled = true; break }
            progress?(index, items.count)

            func skip(_ reason: String) { skipped.append(SkippedInstaller(item: item, reason: reason)) }

            guard case .installed(_, let apps, _) = item.verdict else {
                skip("\(Brand.name) couldn't confirm that its app is installed")
                continue
            }
            guard let now = PathSafety.status(of: item.url) else { skip("it is no longer there"); continue }
            guard !now.isSymbolicLink, now.isUnchanged(from: item.fingerprint) else {
                skip("it changed after it was checked")
                continue
            }
            let resolved = PathSafety.canonical(item.url)
            guard roots.contains(where: { PathSafety.isInside(resolved, $0) }) else {
                skip("it is outside the folders \(Brand.name) looks in")
                continue
            }
            guard !PathSafety.isInTrash(resolved) else { skip("it is already in the Trash"); continue }
            guard !running.contains(resolved.path) else { skip("it is open right now"); continue }

            // Never remove the installer of something that has been uninstalled since,
            // and never take an app for proof of its own installation.
            let stillInstalled = apps.allSatisfy { installed in
                PathSafety.canonicalPath(installed.url.path) != resolved.path
                    && BundledApp.read(bundle: installed.url)?.bundleID.lowercased()
                        == installed.app.bundleID.lowercased()
            }
            guard stillInstalled else { skip("the installed app is no longer there"); continue }

            do {
                let destination = try trasher.trash(item.url)
                removed.append(RemovedInstaller(item: item, trashedTo: destination))
            } catch {
                skip(error.localizedDescription)
            }
        }
        progress?(items.count, items.count)
        return InstallerRemovalReport(removed: removed, skipped: skipped, wasCancelled: cancelled)
    }
}
