import Foundation

/// An app as its Info.plist describes it: one found inside an installer, or one
/// installed on this Mac.
public struct BundledApp: Hashable, Sendable {
    public let bundleID: String
    public let name: String
    /// `CFBundleShortVersionString`, e.g. "3.2".
    public let version: String?

    public init(bundleID: String, name: String, version: String?) {
        self.bundleID = bundleID
        self.name = name
        self.version = version
    }

    /// Reads an app bundle on disk. `nil` when it has no Info.plist or declares no identifier.
    public static func read(bundle: URL) -> BundledApp? {
        guard let data = try? Data(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")) else {
            return nil
        }
        return parse(infoPlist: data, fileName: bundle.lastPathComponent)
    }

    /// - Parameter fileName: the bundle's name on disk, `Example.app`. People know an
    ///   app by that name, so it is preferred over the names inside the plist.
    public static func parse(infoPlist data: Data, fileName: String) -> BundledApp? {
        guard let info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              let id = info["CFBundleIdentifier"] as? String, !id.isEmpty
        else { return nil }

        var name = (fileName as NSString).deletingPathExtension
        if name.isEmpty {
            name = info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? id
        }
        let version = info["CFBundleShortVersionString"] as? String ?? info["CFBundleVersion"] as? String
        return BundledApp(bundleID: id, name: name, version: version)
    }
}

public struct InstalledApp: Hashable, Sendable {
    public let app: BundledApp
    public let url: URL

    public init(app: BundledApp, url: URL) {
        self.app = app
        self.url = url
    }
}

/// A package identifier and version named inside a `.pkg`.
public struct PackageRef: Hashable, Sendable {
    public let id: String
    public let version: String?

    public init(id: String, version: String?) {
        self.id = id
        self.version = version
    }
}

/// What an installer holds, as far as it matters for deciding whether it is still needed.
public struct InstallerContents: Hashable, Sendable {
    public var apps: [BundledApp]
    public var packages: [PackageRef]
    /// It also holds things that aren't an app, so removing it could lose something.
    public var hasOtherFiles: Bool

    public init(apps: [BundledApp] = [], packages: [PackageRef] = [], hasOtherFiles: Bool = false) {
        self.apps = apps
        self.packages = packages
        self.hasOtherFiles = hasOtherFiles
    }
}

public enum Inspection: Hashable, Sendable {
    case contents(InstallerContents)
    /// Otto couldn't look inside. The text says why, and reads on from "Kept because ".
    case unreadable(String)
}

public enum InstallerKind: String, Sendable {
    case diskImage, archive, package, appCopy

    public var title: String {
        switch self {
        case .diskImage: "Disk image"
        case .archive: "Zip archive"
        case .package: "Installer package"
        case .appCopy: "App copy"
        }
    }
}

public enum InstallerVerdict: Hashable, Sendable {
    /// Everything inside is installed at this version or a newer one, so the file
    /// isn't needed any more. The text names what was found: "Example 3.2 is installed".
    ///
    /// `apps` are the installed copies Otto found. `reliesOnReceipt` is set when
    /// there are none and the only evidence is macOS's record that a package was
    /// installed once. Such a record outlives whatever it installed, so it is good
    /// enough to offer the file to the user, and not good enough to remove it unasked.
    case installed(String, apps: [InstalledApp], reliesOnReceipt: Bool)
    /// Left where it is. The text reads on from "Kept because ".
    case keep(String)
}

/// A disk image, zip, package or stray app copy found in Downloads or on the Desktop.
public struct InstallerItem: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let kind: InstallerKind
    public let size: Int64
    public let modified: Date
    public let verdict: InstallerVerdict
    /// The file as it was when checked. Removal re-checks against this.
    let fingerprint: FileStat

    public var isRemovable: Bool {
        if case .installed = verdict { return true }
        return false
    }

    /// Otto found the installed app itself. Only these are removed without asking.
    public var isConfirmedByApp: Bool {
        if case .installed(_, let apps, let reliesOnReceipt) = verdict { return !apps.isEmpty && !reliesOnReceipt }
        return false
    }

    /// Why it can go, or why it is being kept.
    public var explanation: String {
        switch verdict {
        case .installed(let text, _, _): text
        case .keep(let text): text
        }
    }
}

public struct InstallerScan: Sendable {
    /// The ones that can go first, then the ones being kept; largest first within each.
    public let items: [InstallerItem]
    /// The folders that were actually looked in.
    public let searched: [URL]
    public let wasCancelled: Bool

    public var removable: [InstallerItem] { items.filter(\.isRemovable) }
    public var kept: [InstallerItem] { items.filter { !$0.isRemovable } }
    public var removableBytes: Int64 { removable.reduce(0) { $0 + $1.size } }

    /// What a run nobody is watching may remove, and what starts out ticked in the
    /// window: installers whose installed app Otto has actually seen.
    public var confirmed: [InstallerItem] { items.filter(\.isConfirmedByApp) }
    public var confirmedBytes: Int64 { confirmed.reduce(0) { $0 + $1.size } }
}

public struct RemovedInstaller: Hashable, Sendable {
    public let item: InstallerItem
    public let trashedTo: URL?
}

public struct SkippedInstaller: Hashable, Sendable {
    public let item: InstallerItem
    public let reason: String
}

public struct InstallerRemovalReport: Sendable {
    public let removed: [RemovedInstaller]
    public let skipped: [SkippedInstaller]
    public let wasCancelled: Bool

    public var bytesMovedToTrash: Int64 { removed.reduce(0) { $0 + $1.item.size } }
}

/// Decides whether an installer has done its job.
public enum InstallerRules {

    /// An installer may go only when Otto has seen for itself that everything in it
    /// is already installed. A file name that happens to match an app is never enough:
    /// a disk image called "Notes" may be somebody's private documents.
    ///
    /// - Parameter ignoringCopyAt: the resolved path of the item being judged, when
    ///   it is an app itself. An app is never taken as proof of its own installation.
    public static func verdict(
        for inspection: Inspection,
        installed: [String: [InstalledApp]],
        receiptVersion: (String) -> String?,
        ignoringCopyAt own: String? = nil
    ) -> InstallerVerdict {
        let contents: InstallerContents
        switch inspection {
        case .unreadable(let why): return .keep(why)
        case .contents(let found): contents = found
        }
        guard !contents.apps.isEmpty || !contents.packages.isEmpty else {
            return .keep("it doesn't contain an app")
        }
        if contents.hasOtherFiles {
            return .keep("it holds other files as well as the app")
        }

        var matched: [InstalledApp] = []
        var notes: [String] = []
        for app in contents.apps {
            let copies = (installed[app.bundleID.lowercased()] ?? []).filter { copy in
                own == nil || PathSafety.canonicalPath(copy.url.path) != own
            }
            guard !copies.isEmpty else {
                return .keep("\(app.name) isn't in your Applications folder")
            }
            guard let version = app.version, !version.isEmpty else {
                return .keep("its version of \(app.name) couldn't be read")
            }
            let standings = copies.map { ($0, standing(installed: $0.app.version, installer: version)) }
            guard let match = standings.first(where: { $0.1 == .covered })?.0 else {
                if standings.contains(where: { $0.1 == .installerIsNewer }) {
                    return .keep("it is newer than the \(app.name) you have installed")
                }
                return .keep("its version (\(version)) can't be compared with the \(app.name) you have installed")
            }
            matched.append(match)
            notes.append("\(match.app.name) \(match.app.version ?? version) is installed")
        }

        for package in contents.packages {
            guard let have = receiptVersion(package.id) else {
                return .keep("macOS has no record of it being installed")
            }
            if let version = package.version, !version.isEmpty,
               standing(installed: have, installer: version) != .covered {
                return .keep("it isn't the version macOS has a record of installing")
            }
        }
        // With no app to point at, macOS's own record is all there is to go on.
        if matched.isEmpty {
            notes.append("macOS has a record of installing it")
        }
        return .installed(notes.formatted(.list(type: .and)), apps: matched, reliesOnReceipt: matched.isEmpty)
    }

    public enum Standing: Sendable { case covered, installerIsNewer, unclear }

    /// How the installed version stands against the installer's.
    ///
    /// Versions made only of dotted numbers are compared piece by piece, so 3.10 is
    /// later than 3.9 and 3.2 equals 3.2.0. Anything else ("3.2b1", "2026a") has no
    /// order Otto can trust, so it counts only when the two are exactly the same.
    public static func standing(installed: String?, installer: String?) -> Standing {
        guard let installed = installed?.trimmingCharacters(in: .whitespaces), !installed.isEmpty,
              let installer = installer?.trimmingCharacters(in: .whitespaces), !installer.isEmpty
        else { return .unclear }
        guard let have = numbers(installed), let offered = numbers(installer) else {
            return installed.caseInsensitiveCompare(installer) == .orderedSame ? .covered : .unclear
        }
        for index in 0..<max(have.count, offered.count) {
            let x = index < have.count ? have[index] : 0
            let y = index < offered.count ? offered[index] : 0
            if x != y { return x > y ? .covered : .installerIsNewer }
        }
        return .covered
    }

    /// `true` when the installed version is the installer's version or a later one.
    public static func covers(installed: String?, installer: String?) -> Bool {
        standing(installed: installed, installer: installer) == .covered
    }

    /// "3.10.1" as [3, 10, 1]; `nil` for anything that isn't dotted whole numbers.
    private static func numbers(_ version: String) -> [Int]? {
        let pieces = version.split(separator: ".", omittingEmptySubsequences: false)
        guard !pieces.isEmpty, pieces.count <= 8 else { return nil }
        var result: [Int] = []
        for piece in pieces {
            guard !piece.isEmpty, piece.count <= 9, piece.allSatisfy(\.isASCII), piece.allSatisfy(\.isNumber),
                  let number = Int(piece)
            else { return nil }
            result.append(number)
        }
        return result
    }
}
