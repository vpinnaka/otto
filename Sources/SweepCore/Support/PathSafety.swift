import Foundation

/// What `lstat(2)` says about one path. Symbolic links are described, never followed.
public struct FileStat: Hashable, Sendable {
    public let device: UInt64
    public let inode: UInt64
    public let size: Int64
    public let modifiedSeconds: Int64
    public let modifiedNanoseconds: Int64
    public let mode: UInt16
    public let flags: UInt32

    public var isRegularFile: Bool { mode & S_IFMT == S_IFREG }
    public var isDirectory: Bool { mode & S_IFMT == S_IFDIR }
    public var isSymbolicLink: Bool { mode & S_IFMT == S_IFLNK }

    /// The contents live only in the cloud (iCloud Drive, Dropbox, …). Reading the
    /// file would make macOS download it, so scanners leave these alone.
    public var isCloudPlaceholder: Bool { flags & UInt32(SF_DATALESS) != 0 }

    /// Hidden in Finder through the file flag rather than a leading dot.
    public var isFlaggedHidden: Bool { flags & UInt32(UF_HIDDEN) != 0 }

    public var modified: Date {
        Date(timeIntervalSince1970: Double(modifiedSeconds) + Double(modifiedNanoseconds) / 1_000_000_000)
    }

    public var identity: FileIdentity { FileIdentity(device: device, inode: inode) }

    /// Same file, and nothing has written to it since `other` was taken.
    public func isUnchanged(from other: FileStat) -> Bool {
        device == other.device && inode == other.inode && size == other.size
            && modifiedSeconds == other.modifiedSeconds
            && modifiedNanoseconds == other.modifiedNanoseconds
    }
}

/// Two paths with the same identity are the same file on disk (hard links, or one
/// file reached through two spellings of its path).
public struct FileIdentity: Hashable, Sendable {
    public let device: UInt64
    public let inode: UInt64
}

/// Path checks shared by every operation that moves or deletes files.
public enum PathSafety {

    public enum Relation: Sendable { case same, inside, outside }

    /// `lstat` for a URL. `nil` when nothing exists at that path.
    public static func status(of url: URL) -> FileStat? {
        var st = Darwin.stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        return FileStat(
            device: UInt64(UInt32(bitPattern: st.st_dev)),
            inode: UInt64(st.st_ino),
            size: Int64(st.st_size),
            modifiedSeconds: Int64(st.st_mtimespec.tv_sec),
            modifiedNanoseconds: Int64(st.st_mtimespec.tv_nsec),
            mode: UInt16(st.st_mode),
            flags: st.st_flags
        )
    }

    /// The physical location of `url`: every symbolic link resolved, names spelled the
    /// way the disk stores them, `/private` kept. Components that don't exist yet are
    /// appended unchanged to the deepest ancestor that does.
    ///
    /// Foundation's own helpers aren't used here because they rewrite `/private/tmp`
    /// to `/tmp` for some inputs and not others, which breaks prefix comparisons.
    public static func canonical(_ url: URL) -> URL {
        URL(fileURLWithPath: canonicalPath(url.path))
    }

    public static func canonicalPath(_ path: String) -> String {
        var existing = path.hasPrefix("/") ? path : URL(fileURLWithPath: path).path
        var missing: [String] = []
        while true {
            if let resolved = realpath(existing, nil) {
                defer { free(resolved) }
                var result = String(cString: resolved)
                for component in missing.reversed() {
                    result = (result as NSString).appendingPathComponent(component)
                }
                return result
            }
            let parent = (existing as NSString).deletingLastPathComponent
            if parent == existing || parent.isEmpty { return path }
            missing.append((existing as NSString).lastPathComponent)
            existing = parent
        }
    }

    /// Where `candidate` sits relative to `root` once both are resolved.
    ///
    /// Anything that can't be reasoned about (an unresolved `..`) counts as `outside`
    /// for "is this allowed?" questions. Callers asking "is this forbidden?" should use
    /// ``isSameOrInside(_:_:ignoringCase:)`` with `ignoringCase: true`, which errs the
    /// other way.
    public static func relation(of candidate: URL, to root: URL, ignoringCase: Bool = false) -> Relation {
        guard let child = components(canonicalPath(candidate.path), ignoringCase: ignoringCase),
              let parent = components(canonicalPath(root.path), ignoringCase: ignoringCase),
              child.count >= parent.count,
              Array(child.prefix(parent.count)) == parent
        else { return .outside }
        return child.count == parent.count ? .same : .inside
    }

    public static func isInside(_ candidate: URL, _ root: URL, ignoringCase: Bool = false) -> Bool {
        relation(of: candidate, to: root, ignoringCase: ignoringCase) == .inside
    }

    public static func isSameOrInside(_ candidate: URL, _ root: URL, ignoringCase: Bool = false) -> Bool {
        relation(of: candidate, to: root, ignoringCase: ignoringCase) != .outside
    }

    /// `true` when the path lies in a Trash folder: the user's `~/.Trash` or a
    /// volume's `.Trashes`. Otto never reads, moves or deletes anything in there.
    public static func isInTrash(_ url: URL) -> Bool {
        let names: Set<String> = [".trash", ".trashes"]
        let parts = canonicalPath(url.path).split(separator: "/").map { $0.lowercased() }
        return parts.contains(where: names.contains)
    }

    private static func components(_ path: String, ignoringCase: Bool) -> [String]? {
        var parts: [String] = []
        for piece in path.split(separator: "/", omittingEmptySubsequences: true) {
            if piece == "." { continue }
            if piece == ".." { return nil }
            let normalized = String(piece).precomposedStringWithCanonicalMapping
            parts.append(ignoringCase ? normalized.lowercased() : normalized)
        }
        return parts
    }
}

/// File-name arithmetic for "keep both" renames.
public enum FileNaming {

    private static let compoundExtensions = [".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst", ".tar.z", ".tar.lz"]

    /// Splits `report.pdf` into (`report`, `.pdf`) and `backup.tar.gz` into (`backup`, `.tar.gz`).
    /// Dot-files such as `.zshrc` have no extension.
    public static func split(_ name: String) -> (stem: String, ext: String) {
        let lower = name.lowercased()
        for compound in compoundExtensions where lower.hasSuffix(compound) && name.count > compound.count {
            return (String(name.dropLast(compound.count)), String(name.suffix(compound.count)))
        }
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex, name.index(after: dot) != name.endIndex else {
            return (name, "")
        }
        return (String(name[..<dot]), String(name[dot...]))
    }

    /// `numbered("report.pdf", 2)` is `report (2).pdf`.
    public static func numbered(_ name: String, _ number: Int) -> String {
        let (stem, ext) = split(name)
        return "\(stem) (\(number))\(ext)"
    }

    /// Comparison key that treats names the way a default macOS volume does:
    /// case-insensitive and Unicode-normalization-insensitive.
    public static func key(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// The first of `name`, `name (2)`, `name (3)`… whose key isn't in `taken`.
    public static func firstFree(_ name: String, taken: Set<String>) -> String {
        if !taken.contains(key(name)) { return name }
        var number = 2
        while true {
            let candidate = numbered(name, number)
            if !taken.contains(key(candidate)) { return candidate }
            number += 1
        }
    }
}
