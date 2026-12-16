import Foundation
import UniformTypeIdentifiers

/// The folders the organizer sorts files into.
public enum FileKind: String, CaseIterable, Codable, Sendable {
    case images, videos, audio, documents, spreadsheets, presentations
    case archives, installers, code, models, other

    public var folderName: String {
        switch self {
        case .images: "Images"
        case .videos: "Videos"
        case .audio: "Audio"
        case .documents: "Documents"
        case .spreadsheets: "Spreadsheets"
        case .presentations: "Presentations"
        case .archives: "Archives"
        case .installers: "Installers"
        case .code: "Code"
        case .models: "3D Models"
        case .other: "Other"
        }
    }
}

/// Maps a file name to a ``FileKind`` from its extension.
public struct FileClassifier: Sendable {

    public static let standard = FileClassifier()

    static let extensions: [FileKind: [String]] = [
        .images: [
            "jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "tiff", "tif", "bmp", "svg", "ico",
            "icns", "avif", "jxl", "raw", "cr2", "cr3", "nef", "arw", "dng", "orf", "rw2", "psd", "ai", "eps",
        ],
        .videos: ["mp4", "mov", "m4v", "mkv", "avi", "webm", "wmv", "flv", "mpg", "mpeg", "3gp", "mts", "m2ts"],
        .audio: ["mp3", "m4a", "wav", "aac", "flac", "ogg", "opus", "aiff", "aif", "wma", "mid", "midi", "m4b", "caf"],
        .documents: ["pdf", "doc", "docx", "txt", "rtf", "md", "pages", "odt", "tex", "epub", "mobi", "djvu"],
        .spreadsheets: ["xls", "xlsx", "csv", "tsv", "numbers", "ods"],
        .presentations: ["ppt", "pptx", "key", "odp"],
        .archives: ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "tbz2", "xz", "txz", "zst", "lz", "lzma", "cab"],
        .installers: ["dmg", "pkg", "mpkg", "iso", "exe", "msi", "deb", "rpm", "apk", "ipa"],
        .code: [
            "swift", "py", "js", "mjs", "ts", "jsx", "tsx", "c", "h", "cpp", "hpp", "cc", "m", "mm",
            "java", "kt", "go", "rs", "rb", "php", "sh", "zsh", "bash", "pl", "lua", "r", "sql", "cs", "dart",
            "html", "htm", "css", "scss", "json", "xml", "yaml", "yml", "toml", "ini", "ipynb", "plist",
        ],
        .models: ["stl", "obj", "fbx", "glb", "gltf", "usdz", "usd", "3mf", "step", "stp", "blend"],
    ]

    /// Suffixes browsers and download tools give a file that is still arriving.
    static let unfinishedSuffixes = ["crdownload", "part", "download", "partial", "opdownload", "aria2"]

    private let lookup: [String: FileKind]

    public init() {
        var lookup: [String: FileKind] = [:]
        for (kind, extensions) in FileClassifier.extensions {
            for ext in extensions { lookup[ext] = kind }
        }
        self.lookup = lookup
    }

    /// `nil` when the extension is missing or means nothing to Otto or to macOS.
    public func kind(ofFileNamed name: String) -> FileKind? {
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return nil }
        if let known = lookup[ext] { return known }

        // Fall back to what macOS knows about the extension.
        guard let type = UTType(filenameExtension: ext), !type.isDynamic else { return nil }
        if type.conforms(to: .image) { return .images }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .videos }
        if type.conforms(to: .spreadsheet) { return .spreadsheets }
        if type.conforms(to: .presentation) { return .presentations }
        if type.conforms(to: .diskImage) { return .installers }
        if type.conforms(to: .archive) { return .archives }
        if type.conforms(to: .sourceCode) || type.conforms(to: .script) { return .code }
        if type.conforms(to: .threeDContent) { return .models }
        if type.conforms(to: .pdf) || type.conforms(to: .text) || type.conforms(to: .compositeContent) {
            return .documents
        }
        return nil
    }

    /// A download that hasn't finished: `movie.mp4.crdownload` itself, and also
    /// `movie.mp4` while `movie.mp4.part` sits next to it (Firefox reserves the final
    /// name with an empty file). `siblingKeys` holds ``FileNaming/key(_:)`` of every
    /// name in the same folder.
    public func isUnfinishedDownload(_ name: String, siblingKeys: Set<String>) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        if FileClassifier.unfinishedSuffixes.contains(ext) { return true }
        return FileClassifier.unfinishedSuffixes.contains { siblingKeys.contains(FileNaming.key("\(name).\($0)")) }
    }
}
