import Foundation

/// Takes a file out of the way without destroying it.
///
/// Duplicate removal goes through this protocol rather than calling `FileManager`
/// directly, so tests and the sandbox mode can swap the real Trash for a plain folder.
public protocol Trasher: Sendable {
    /// Returns where the file ended up, when known.
    @discardableResult
    func trash(_ url: URL) throws -> URL?
}

/// Moves files to the macOS Trash, where the user can put them back from Finder.
/// Otto only ever adds to the Trash; it never empties it or removes anything from it.
public struct SystemTrasher: Trasher {
    public init() {}

    @discardableResult
    public func trash(_ url: URL) throws -> URL? {
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        return result as URL?
    }
}

/// Moves files into an ordinary folder, keeping both when names collide.
public struct FolderTrasher: Trasher {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    @discardableResult
    public func trash(_ url: URL) throws -> URL? {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = url.lastPathComponent
        var name = original
        var attempt = 1
        while true {
            let destination = directory.appendingPathComponent(name)
            do {
                try FileManager.default.moveItem(at: url, to: destination)
                return destination
            } catch let error as CocoaError where error.code == .fileWriteFileExists && attempt < 10_000 {
                attempt += 1
                name = FileNaming.numbered(original, attempt)
            }
        }
    }
}
