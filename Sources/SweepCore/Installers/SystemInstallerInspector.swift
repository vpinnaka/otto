import Foundation

/// Looks inside installers with the tools macOS ships: `hdiutil` for disk images,
/// `zipinfo`/`unzip` for archives, `xar` and `pkgutil` for packages.
///
/// Nothing here changes an installer. A disk image is opened read-only, hidden from
/// Finder, in a private temporary folder, and closed again straight away. Images
/// that are encrypted or that show a license agreement are not opened at all: Otto
/// won't ask for a password or accept an agreement on anyone's behalf.
public struct SystemInstallerInspector: InstallerInspector {

    static let hdiutil = "/usr/bin/hdiutil"
    static let zipinfo = "/usr/bin/zipinfo"
    static let unzip = "/usr/bin/unzip"
    static let xar = "/usr/bin/xar"
    static let pkgutil = "/usr/sbin/pkgutil"

    public init() {}

    // MARK: Disk images

    /// Held from just before a disk image is opened until it has been closed again.
    ///
    /// It keeps two checks in one process from seeing each other's temporary mounts
    /// as images the user has open, and it is what lets the process wait, on its
    /// way out, for an image that is open at that moment to be closed.
    private static let imageLock = NSLock()

    /// Waits for any disk image Otto has open to be closed, and stops it opening
    /// another. Call this once, when the process is about to exit, so that quitting
    /// in the middle of a check doesn't leave an image mounted. It does not return
    /// the lock: nothing may be opened after it.
    ///
    /// Closing an image normally takes well under a second. The wait is limited so
    /// that an image that is slow to open can't hold up quitting, or logging out,
    /// for minutes. Returns `false` if the limit was reached; the image is then
    /// still mounted, hidden and read-only, until it is ejected or the Mac restarts.
    @discardableResult
    public static func finishDiskImageWork(waitingUpTo limit: TimeInterval = 15) -> Bool {
        imageLock.lock(before: Date().addingTimeInterval(limit))
    }

    /// `true` when no disk image is open right now, in which case nothing more
    /// will be opened either (see ``finishDiskImageWork()``).
    public static func finishDiskImageWorkIfIdle() -> Bool {
        imageLock.try()
    }

    public func inspectDiskImage(_ url: URL) -> Inspection {
        guard let info = Self.plist(Self.hdiutil, ["imageinfo", "-plist", url.path]) else {
            return .unreadable("it couldn't be read as a disk image")
        }
        let properties = info["Properties"] as? [String: Any] ?? [:]
        if properties["Encrypted"] as? Bool == true {
            return .unreadable("it is encrypted, so \(Brand.name) can't look inside")
        }
        if properties["Software License Agreement"] as? Bool == true {
            return .unreadable("it shows a license agreement before opening, so \(Brand.name) can't look inside")
        }

        let mountRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(Brand.command)-image-\(UUID().uuidString)", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: mountRoot, withIntermediateDirectories: true)) != nil else {
            return .unreadable("\(Brand.name) couldn't make a place to open it")
        }
        // `rmdir` only removes an empty folder, so it can't take a mounted volume with it.
        defer { rmdir(mountRoot.path) }

        Self.imageLock.lock()
        defer { Self.imageLock.unlock() }       // runs last, after the image is closed

        let attach = [
            "attach", "-plist", "-nobrowse", "-readonly", "-noverify", "-noautoopen", "-noautofsck",
            "-mountrandom", mountRoot.path, url.path,
        ]
        guard let attached = Self.plist(Self.hdiutil, attach, timeout: 180),
              let entities = attached["system-entities"] as? [[String: Any]]
        else { return .unreadable("it couldn't be opened") }

        let devices = entities.compactMap { $0["dev-entry"] as? String }
        defer { Self.detach(devices) }

        let mountPoints = entities.compactMap { $0["mount-point"] as? String }
        guard !mountPoints.isEmpty else { return .unreadable("it has nothing in it that \(Brand.name) can read") }

        var contents = InstallerContents()
        for point in mountPoints {
            let folder = URL(fileURLWithPath: point, isDirectory: true)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: point) else {
                contents.hasOtherFiles = true
                continue
            }
            for name in names where !name.hasPrefix(".") {
                let entry = folder.appendingPathComponent(name)
                guard let status = PathSafety.status(of: entry) else { continue }
                // The usual shortcut to /Applications, and Finder's hidden layout files.
                if status.isSymbolicLink || status.isFlaggedHidden { continue }

                if status.isDirectory, (name as NSString).pathExtension.lowercased() == "app",
                   let app = BundledApp.read(bundle: entry) {
                    contents.apps.append(app)
                } else {
                    contents.hasOtherFiles = true
                }
            }
        }
        return .contents(contents)
    }

    /// Closes an image opened by ``inspectDiskImage(_:)``. Never forced: if something
    /// is still reading from it, it is left for macOS to close.
    private static func detach(_ devices: [String]) {
        // The shortest name is the whole image (`/dev/disk4`, not `/dev/disk4s1`).
        guard let device = devices.min(by: { $0.count < $1.count }) else { return }
        for attempt in 0..<3 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.5) }
            if Subprocess.run(hdiutil, ["detach", device, "-quiet"])?.status == 0 { return }
        }
    }

    public func mountedImagePaths() -> Set<String> {
        // Not while this process has an image of its own open for a look.
        Self.imageLock.lock()
        defer { Self.imageLock.unlock() }
        guard let info = Self.plist(Self.hdiutil, ["info", "-plist"]),
              let images = info["images"] as? [[String: Any]]
        else { return [] }
        return Set(images.compactMap { $0["image-path"] as? String }.map(PathSafety.canonicalPath))
    }

    // MARK: Zip archives

    public func inspectArchive(_ url: URL) -> Inspection {
        guard let listing = Subprocess.run(Self.zipinfo, ["-1", url.path]), listing.status == 0,
              let text = String(data: listing.output, encoding: .utf8)
                ?? String(data: listing.output, encoding: .isoLatin1)
        else { return .unreadable("it couldn't be read as a zip archive") }

        // Finder adds `__MACOSX` and `.DS_Store` entries of its own; they aren't contents.
        let entries = text.split(separator: "\n").map(String.init).filter { entry in
            !entry.isEmpty && !entry.hasPrefix("__MACOSX/") && entry != "__MACOSX"
                && (entry as NSString).lastPathComponent != ".DS_Store"
        }
        let entrySet = Set(entries)

        var roots: [String] = []
        var rootFiles = Set<String>()
        for entry in entries {
            let top = String(entry.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true).first ?? "")
            guard !top.isEmpty else { continue }
            if !roots.contains(top) { roots.append(top) }
            if entry == top { rootFiles.insert(top) }      // no slash at all: a file at the top level
        }

        var contents = InstallerContents()
        for root in roots {
            let member = "\(root)/Contents/Info.plist"
            guard !rootFiles.contains(root), (root as NSString).pathExtension.lowercased() == "app",
                  entrySet.contains(member),
                  let plist = Subprocess.run(Self.unzip, ["-p", url.path, Self.escaped(member)]), plist.status == 0,
                  let app = BundledApp.parse(infoPlist: plist.output, fileName: root)
            else {
                contents.hasOtherFiles = true
                continue
            }
            contents.apps.append(app)
        }
        return .contents(contents)
    }

    /// `unzip` reads member names as patterns; this makes one match itself and nothing else.
    static func escaped(_ member: String) -> String {
        var result = ""
        for character in member {
            if "*?[]\\".contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }

    // MARK: Packages

    public func inspectPackage(_ url: URL) -> Inspection {
        guard FileManager.default.isExecutableFile(atPath: Self.xar) else {
            return .unreadable("this version of macOS has no tool for reading packages")
        }
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(Brand.command)-package-\(UUID().uuidString)", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)) != nil else {
            return .unreadable("\(Brand.name) couldn't make a place to read it")
        }
        defer { try? FileManager.default.removeItem(at: scratch) }      // Otto's own scratch folder

        // Only the small files that say what the package is; never its payload.
        // Nothing in the package is run, and it is not installed.
        _ = Subprocess.run(Self.xar, ["-x", "-f", url.path, "-C", scratch.path, "Distribution", "PackageInfo"])

        // A package with several parts keeps each part's description one folder down.
        var files = [scratch.appendingPathComponent("Distribution"), scratch.appendingPathComponent("PackageInfo")]
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: scratch.path)) ?? []).sorted() {
            files.append(scratch.appendingPathComponent(name).appendingPathComponent("PackageInfo"))
        }

        var contents = InstallerContents()
        for file in files {
            guard let status = PathSafety.status(of: file), status.isRegularFile, status.size < 8_000_000,
                  let data = try? Data(contentsOf: file)
            else { continue }
            let manifest = PackageManifest.read(data)
            for package in manifest.packages {
                if let index = contents.packages.firstIndex(where: { $0.id == package.id }) {
                    if contents.packages[index].version == nil { contents.packages[index] = package }
                } else {
                    contents.packages.append(package)
                }
            }
            for app in manifest.apps where !contents.apps.contains(where: { $0.bundleID == app.bundleID }) {
                contents.apps.append(app)
            }
        }
        guard !contents.packages.isEmpty else { return .unreadable("\(Brand.name) couldn't tell what it installs") }
        return .contents(contents)
    }

    public func receiptVersion(forPackage id: String) -> String? {
        guard let info = Self.plist(Self.pkgutil, ["--pkg-info-plist", id]) else { return nil }
        return info["pkg-version"] as? String
    }

    // MARK: Helpers

    private static func plist(_ tool: String, _ arguments: [String], timeout: TimeInterval = 60) -> [String: Any]? {
        guard let result = Subprocess.run(tool, arguments, timeout: timeout), result.status == 0 else { return nil }
        return (try? PropertyListSerialization.propertyList(from: result.output, format: nil)) as? [String: Any]
    }
}

/// Reads what a package says about itself in its `Distribution` or `PackageInfo` file.
enum PackageManifest {

    struct Contents {
        /// One entry per identifier, in the order first mentioned, with a version if any mention gives one.
        var packages: [PackageRef] = []
        /// The apps the package puts on the disk, as the package describes them.
        var apps: [BundledApp] = []
    }

    static func read(_ data: Data) -> Contents {
        let collector = Collector()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = collector
        parser.parse()

        var contents = Contents()
        var versions: [String: String] = [:]
        var order: [String] = []
        for (id, version) in collector.packages {
            if !order.contains(id) { order.append(id) }
            if let version, !version.isEmpty, versions[id] == nil { versions[id] = version }
        }
        contents.packages = order.map { PackageRef(id: $0, version: versions[$0]) }
        for app in collector.apps where !contents.apps.contains(where: { $0.bundleID == app.bundleID }) {
            contents.apps.append(app)
        }
        return contents
    }

    /// `Example` for `./Applications/Example.app`; `nil` for anything that isn't an
    /// app in its own right (a framework, or a helper app tucked inside another app).
    static func appName(fromBundlePath path: String) -> String? {
        let parts = path.split(separator: "/").map(String.init).filter { $0 != "." }
        guard let last = parts.last, (last as NSString).pathExtension.lowercased() == "app",
              !parts.dropLast().contains(where: { !($0 as NSString).pathExtension.isEmpty })
        else { return nil }
        let name = (last as NSString).deletingPathExtension
        return name.isEmpty ? nil : name
    }

    private final class Collector: NSObject, XMLParserDelegate {
        var packages: [(String, String?)] = []
        var apps: [BundledApp] = []

        func parser(
            _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
            qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]
        ) {
            switch elementName {
            case "pkg-ref":
                if let id = attributeDict["id"], !id.isEmpty { packages.append((id, attributeDict["version"])) }
            case "pkg-info":
                if let id = attributeDict["identifier"], !id.isEmpty { packages.append((id, attributeDict["version"])) }
            case "bundle":
                if let id = attributeDict["id"], !id.isEmpty, let path = attributeDict["path"],
                   let name = PackageManifest.appName(fromBundlePath: path) {
                    apps.append(BundledApp(
                        bundleID: id, name: name, version: attributeDict["CFBundleShortVersionString"]))
                }
            default:
                break
            }
        }
    }
}

/// Runs one of the system's command-line tools and collects what it prints.
enum Subprocess {

    struct Result {
        let status: Int32
        let output: Data
    }

    /// `nil` when the tool is missing or couldn't be started. Nothing is ever typed
    /// into the tool: its input is empty, so a tool that stops to ask a question fails.
    static func run(_ tool: String, _ arguments: [String], timeout: TimeInterval = 60) -> Result? {
        guard FileManager.default.isExecutableFile(atPath: tool) else { return nil }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        do { try process.run() } catch { return nil }

        let state = State(process: process, reader: pipe.fileHandleForReading)
        let reading = DispatchGroup()
        reading.enter()
        DispatchQueue.global(qos: .utility).async {
            state.collect()
            reading.leave()
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
            state.stopIfStillRunning()
        }
        process.waitUntilExit()
        reading.wait()
        return Result(status: process.terminationStatus, output: state.output)
    }

    private final class State: @unchecked Sendable {
        private let process: Process
        private let reader: FileHandle
        private let lock = NSLock()
        private var data = Data()

        init(process: Process, reader: FileHandle) {
            self.process = process
            self.reader = reader
        }

        var output: Data { lock.withLock { data } }

        func collect() {
            let read = reader.readDataToEndOfFile()
            lock.withLock { data = read }
        }

        func stopIfStillRunning() {
            if process.isRunning { process.terminate() }
        }
    }
}
