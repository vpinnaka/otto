import Foundation

/// Disk usage of one file or one folder tree.
public struct TreeMeasure: Sendable, Equatable {
    /// Space actually allocated on disk, which is what deleting gives back.
    public var bytes: Int64 = 0
    public var files: Int = 0
    public var newestChange: Date?
    /// Some part of the tree couldn't be read, so `bytes` is a lower bound.
    public var incomplete = false

    public init() {}
}

public enum FileSizing {

    private static let keys: [URLResourceKey] = [
        .isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .contentModificationDateKey,
    ]

    /// Walks `url` without following symbolic links.
    public static func measure(_ url: URL, isCancelled: () -> Bool = { false }) -> TreeMeasure {
        var result = TreeMeasure()
        guard let status = PathSafety.status(of: url) else { return result }

        if !status.isDirectory {
            if status.isRegularFile { add(url, to: &result) }
            return result
        }

        let problems = Flag()
        guard let walker = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in problems.raised = true; return true }
        ) else {
            result.incomplete = true
            return result
        }

        var visited = 0
        for case let entry as URL in walker {
            add(entry, to: &result)
            visited += 1
            if visited % 512 == 0, isCancelled() {
                result.incomplete = true
                break
            }
        }
        if problems.raised { result.incomplete = true }
        return result
    }

    private static func add(_ url: URL, to result: inout TreeMeasure) {
        guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { return }
        result.bytes += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        result.files += 1
        if let changed = values.contentModificationDate, changed > (result.newestChange ?? .distantPast) {
            result.newestChange = changed
        }
    }

    private final class Flag { var raised = false }
}

public enum Format {

    /// `2.31 GB`, the way Finder writes sizes.
    public static func bytes(_ count: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: max(0, count))
    }

    /// `1 file`, `3 files`.
    public static func count(_ number: Int, _ singular: String, _ plural: String? = nil) -> String {
        "\(number.formatted()) \(number == 1 ? singular : (plural ?? singular + "s"))"
    }

    /// A path with the home folder shortened to `~`.
    public static func path(_ url: URL, home: URL) -> String {
        let homePath = home.path
        let path = url.path
        if path == homePath { return "~" }
        if path.hasPrefix(homePath + "/") { return "~" + path.dropFirst(homePath.count) }
        return path
    }
}
