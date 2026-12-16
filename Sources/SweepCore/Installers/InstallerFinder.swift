import Foundation

/// Looks inside installers. The real one is ``SystemInstallerInspector``; tests supply a fake.
public protocol InstallerInspector: Sendable {
    func inspectDiskImage(_ url: URL) -> Inspection
    func inspectArchive(_ url: URL) -> Inspection
    func inspectPackage(_ url: URL) -> Inspection
    /// The version macOS recorded when the package with this identifier was installed.
    func receiptVersion(forPackage id: String) -> String?
    /// Disk images that are open (mounted) right now, as resolved paths.
    func mountedImagePaths() -> Set<String>
}

/// The apps installed on this Mac, by lower-cased bundle identifier.
public enum InstalledApps {

    /// Reads every app directly inside `folders` and one level down
    /// (`/Applications/Utilities`, a vendor's own folder).
    public static func index(in folders: [URL]) -> [String: [InstalledApp]] {
        var index: [String: [InstalledApp]] = [:]

        func add(_ bundle: URL) {
            guard let app = BundledApp.read(bundle: bundle) else { return }
            index[app.bundleID.lowercased(), default: []].append(InstalledApp(app: app, url: bundle))
        }
        func names(in folder: URL) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        }
        func isApp(_ name: String) -> Bool {
            (name as NSString).pathExtension.lowercased() == "app"
        }

        for folder in folders {
            for name in names(in: folder) where !name.hasPrefix(".") {
                let url = folder.appendingPathComponent(name)
                if isApp(name) {
                    add(url)
                } else if PathSafety.status(of: url)?.isDirectory == true {
                    for inner in names(in: url) where isApp(inner) {
                        add(url.appendingPathComponent(inner))
                    }
                }
            }
        }
        return index
    }
}

/// Finds installers that have done their job: disk images, zips, packages and stray
/// app copies in Downloads and on the Desktop whose app is already installed.
/// Reads only; nothing is modified.
///
/// Only two places are looked in: the top of each search folder, and the folders
/// the organizer itself makes there (`Installers`, `Archives`, `2026-12`). A
/// folder the user made is theirs, so an app or a disk image kept inside a project
/// folder is never considered.
public struct InstallerFinder: Sendable {

    public let home: URL
    public let searchFolders: [URL]
    public let applicationFolders: [URL]
    public let inspector: any InstallerInspector

    private let policy: FolderPolicy
    private let cache = InspectionCache()

    /// How deep the organizer's own folders are followed: `Installers`, then `Installers/2026-12`.
    static let organiserDepth = 2
    static let kinds: [String: InstallerKind] = ["dmg": .diskImage, "zip": .archive, "pkg": .package]

    /// A folder the organizer makes: one named after a kind of file (`Installers`,
    /// `Archives`) or after a month (`2026-12`).
    static func isOrganiserFolder(_ name: String) -> Bool {
        let key = FileNaming.key(name)
        if FileKind.allCases.contains(where: { FileNaming.key($0.folderName) == key }) { return true }
        let parts = name.split(separator: "-", omittingEmptySubsequences: false)
        return parts.count == 2 && parts[0].count == 4 && parts[1].count == 2
            && parts.allSatisfy { $0.allSatisfy { $0.isASCII && $0.isNumber } }
    }

    /// - Parameters:
    ///   - searchFolders: where to look; `~/Downloads` and `~/Desktop` when `nil`.
    ///   - applicationFolders: where installed apps live.
    public init(
        home: URL,
        searchFolders: [URL]? = nil,
        applicationFolders: [URL],
        inspector: any InstallerInspector = SystemInstallerInspector()
    ) {
        self.home = home
        self.searchFolders = searchFolders
            ?? ["Downloads", "Desktop"].map { home.appendingPathComponent($0, isDirectory: true) }
        self.applicationFolders = applicationFolders
        self.inspector = inspector
        self.policy = FolderPolicy(home: home)
    }

    /// - Parameter runningBundlePaths: bundle paths of the apps that are open. An app
    ///   copy that is itself running is never offered for removal.
    public func scan(
        runningBundlePaths: Set<String> = [],
        progress: (@Sendable (String) -> Void)? = nil,
        isCancelled: @Sendable () -> Bool = { false }
    ) -> InstallerScan {
        let installed = InstalledApps.index(in: applicationFolders)
        let running = Set(runningBundlePaths.map(PathSafety.canonicalPath))
        var mounted: Set<String>?       // asked for once, and only if a disk image turns up
        var items: [InstallerItem] = []
        var searched: [URL] = []
        var cancelled = false

        search: for folder in searchFolders {
            if isCancelled() { cancelled = true; break }
            guard let root = try? policy.validate(folder, for: .duplicateScan) else { continue }
            searched.append(root)

            var found: [Candidate] = []
            collect(in: root, level: 0, into: &found, isCancelled: isCancelled)

            for candidate in found {
                if isCancelled() { cancelled = true; break search }
                progress?(candidate.url.lastPathComponent)

                let verdict: InstallerVerdict
                var size = candidate.status.size
                switch candidate.kind {
                case .appCopy:
                    size = FileSizing.measure(candidate.url, isCancelled: isCancelled).bytes
                    let own = PathSafety.canonicalPath(candidate.url.path)
                    if running.contains(own) {
                        verdict = .keep("it is open right now")
                    } else if let app = BundledApp.read(bundle: candidate.url) {
                        verdict = decide(.contents(InstallerContents(apps: [app])), installed, ignoring: own)
                    } else {
                        verdict = .keep("it isn't a complete app")
                    }
                case .diskImage:
                    let open = mounted ?? inspector.mountedImagePaths()
                    mounted = open
                    if open.contains(PathSafety.canonicalPath(candidate.url.path)) {
                        verdict = .keep("it is open right now; eject it first")
                    } else {
                        verdict = decide(inspect(candidate) { inspector.inspectDiskImage($0) }, installed)
                    }
                case .archive:
                    verdict = decide(inspect(candidate) { inspector.inspectArchive($0) }, installed)
                case .package:
                    verdict = decide(inspect(candidate) { inspector.inspectPackage($0) }, installed)
                }

                items.append(InstallerItem(
                    url: candidate.url, kind: candidate.kind, size: size,
                    modified: candidate.status.modified, verdict: verdict, fingerprint: candidate.status))
            }
        }

        items.sort {
            if $0.isRemovable != $1.isRemovable { return $0.isRemovable }
            return ($0.size, $1.url.path) > ($1.size, $0.url.path)
        }
        return InstallerScan(items: items, searched: searched, wasCancelled: cancelled)
    }

    private func decide(
        _ inspection: Inspection, _ installed: [String: [InstalledApp]], ignoring own: String? = nil
    ) -> InstallerVerdict {
        InstallerRules.verdict(
            for: inspection, installed: installed,
            receiptVersion: { inspector.receiptVersion(forPackage: $0) },
            ignoringCopyAt: own)
    }

    /// Opening a disk image takes a moment, so what was found inside is remembered
    /// for as long as the file stays exactly as it is.
    private func inspect(_ candidate: Candidate, _ look: (URL) -> Inspection) -> Inspection {
        cache.value(for: candidate.url, status: candidate.status) { look(candidate.url) }
    }

    // MARK: Looking for candidates

    private struct Candidate {
        let url: URL
        let kind: InstallerKind
        let status: FileStat
    }

    private func collect(in folder: URL, level: Int, into found: inout [Candidate], isCancelled: () -> Bool) {
        guard !isCancelled(), let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
            return
        }
        let siblingKeys = Set(names.map(FileNaming.key))

        for name in names.sorted() where !name.hasPrefix(".") {
            let url = folder.appendingPathComponent(name)
            guard let status = PathSafety.status(of: url), !status.isSymbolicLink, !status.isFlaggedHidden else {
                continue
            }
            let ext = (name as NSString).pathExtension.lowercased()

            if status.isDirectory {
                if ext == "app" {
                    // The organizer never moves folders, so an app further down was put there on purpose.
                    if level == 0 { found.append(Candidate(url: url, kind: .appCopy, status: status)) }
                } else if level < Self.organiserDepth, Self.isOrganiserFolder(name) {
                    collect(in: url, level: level + 1, into: &found, isCancelled: isCancelled)
                }
            } else if status.isRegularFile, let kind = Self.kinds[ext] {
                // Files still arriving, and files whose contents are only in the cloud, are left out.
                guard !status.isCloudPlaceholder,
                      !FileClassifier.standard.isUnfinishedDownload(name, siblingKeys: siblingKeys)
                else { continue }
                found.append(Candidate(url: url, kind: kind, status: status))
            }
        }
    }
}

/// Remembers what was found inside installer files, keyed by the exact state of the file.
final class InspectionCache: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Inspection] = [:]

    func value(for url: URL, status: FileStat, make: () -> Inspection) -> Inspection {
        let key = "\(url.path)|\(status.device)|\(status.inode)|\(status.size)"
            + "|\(status.modifiedSeconds)|\(status.modifiedNanoseconds)"
        if let hit = lock.withLock({ values[key] }) { return hit }

        let made = make()
        // A failure may be passing (the image was busy), so only successes are kept.
        if case .contents = made {
            lock.withLock { values[key] = made }
        }
        return made
    }
}
