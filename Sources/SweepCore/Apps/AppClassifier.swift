import Foundation

/// Decides which ``AppGroup`` a running app belongs to.
///
/// In order: a short table of well-known apps whose declared category is missing or
/// unhelpful, then whether the app handles web links, then the category the app
/// declares in its own Info.plist. Anything left over is `other`.
public struct AppClassifier: Sendable {

    public static let standard = AppClassifier()

    /// Exact bundle identifiers, lower-cased.
    static let known: [String: AppGroup] = [
        // Browsers
        "com.apple.safari": .browsers, "com.apple.safaritechnologypreview": .browsers,
        "com.google.chrome": .browsers, "com.google.chrome.canary": .browsers,
        "org.mozilla.firefox": .browsers, "org.mozilla.firefoxdeveloperedition": .browsers,
        "com.microsoft.edgemac": .browsers, "company.thebrowser.browser": .browsers,
        "company.thebrowser.dia": .browsers, "com.brave.browser": .browsers,
        "com.operasoftware.opera": .browsers, "com.vivaldi.vivaldi": .browsers,
        "com.kagi.kagimacos": .browsers, "app.zen-browser.zen": .browsers,
        "com.duckduckgo.macos.browser": .browsers, "org.chromium.chromium": .browsers,
        "org.torproject.torbrowser": .browsers,

        // Chat & mail
        "com.apple.mail": .communication, "com.apple.mobilesms": .communication,
        "com.apple.facetime": .communication, "com.tinyspeck.slackmacgap": .communication,
        "com.hnc.discord": .communication, "us.zoom.xos": .communication,
        "com.microsoft.teams": .communication, "com.microsoft.teams2": .communication,
        "com.microsoft.outlook": .communication, "net.whatsapp.whatsapp": .communication,
        "ru.keepcoder.telegram": .communication, "org.whispersystems.signal-desktop": .communication,
        "com.readdle.smartemail-mac": .communication, "com.facebook.archon": .communication,
        "com.skype.skype": .communication, "com.cisco.webexmeetingsapp": .communication,
        "org.mozilla.thunderbird": .communication,

        // Music & video
        "com.apple.music": .media, "com.apple.tv": .media, "com.apple.podcasts": .media,
        "com.apple.quicktimeplayerx": .media, "com.spotify.client": .media,
        "org.videolan.vlc": .media, "com.colliderli.iina": .media,

        // Developer tools
        "com.apple.terminal": .developer, "com.googlecode.iterm2": .developer,
        "com.apple.dt.xcode": .developer, "com.microsoft.vscode": .developer,
        "dev.zed.zed": .developer, "com.todesktop.230313mzl4w4u92": .developer,
        "com.github.githubclient": .developer, "com.docker.docker": .developer,
        "dev.warp.warp-stable": .developer, "com.mitchellh.ghostty": .developer,
        "com.sublimetext.4": .developer, "com.apple.iphonesimulator": .developer,
        "com.postmanlabs.mac": .developer,
    ]

    /// Bundle-identifier prefixes, lower-cased.
    static let knownPrefixes: [(prefix: String, group: AppGroup)] = [
        ("com.jetbrains.", .developer),
        ("com.google.android.studio", .developer),
    ]

    /// `LSApplicationCategoryType` values, without the `public.app-category.` prefix.
    static let categories: [String: AppGroup] = [
        "developer-tools": .developer,
        "social-networking": .communication,
        "music": .media, "video": .media, "entertainment": .media,
        "graphics-design": .creative, "photography": .creative,
        "productivity": .productivity, "business": .productivity, "finance": .productivity,
        "education": .productivity, "reference": .productivity,
        "utilities": .utilities,
        "games": .games,
    ]

    public init() {}

    public func group(for app: RunningApp) -> AppGroup {
        group(bundleID: app.bundleID, categoryType: app.categoryType, claimsWebLinks: app.claimsWebLinks)
    }

    public func group(bundleID: String?, categoryType: String?, claimsWebLinks: Bool) -> AppGroup {
        if let id = bundleID?.lowercased() {
            if let known = Self.known[id] { return known }
            if let match = Self.knownPrefixes.first(where: { id.hasPrefix($0.prefix) }) { return match.group }
        }
        if claimsWebLinks { return .browsers }

        if let category = categoryType?.lowercased() {
            let short = category.replacingOccurrences(of: "public.app-category.", with: "")
            if let mapped = Self.categories[short] { return mapped }
            if short.hasSuffix("-games") { return .games }      // action-games, puzzle-games, …
        }
        return .other
    }
}
