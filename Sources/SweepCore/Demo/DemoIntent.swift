import Foundation

/// What a typed request asks for. Reading a request only ever picks a screen to
/// show; nothing here acts on anything.
public enum DemoIntent: Equatable, Sendable {
    /// Open a review. `ids` are the things named, or `nil` for "whatever is ready".
    case review(DemoSubject, ids: [String]?)
    /// Put something back. With no task, the most recent change.
    case undo(DemoTask?, ids: [String]?)
    case schedules
    case history
    /// Installers whose app is already installed. The sample world has none.
    case installers
    case help
    case space
    case unknown(Unknown)

    /// Why a request wasn't understood. The reason decides what happens next: only
    /// a request that simply matched nothing may be passed on for a second opinion.
    public enum Unknown: Equatable, Sendable {
        case empty
        case tooLong
        /// "Don't…", "…except…", "keep…": a request about what *not* to do.
        case negated
        /// A request to quit or put back something that isn't in the catalog, by
        /// that exact name. This includes one known name mixed with an unknown one.
        case unknownTarget
        /// Nothing matched.
        case noPattern
    }
}

/// The names a request may use for apps, and the id each one stands for.
///
/// A name counts only if it is in here in full: "Chrome Beta" is not "Chrome".
public struct AppNames: Sendable {
    /// Lower-cased name to id.
    public let ids: [String: String]

    public init(_ ids: [String: String]) {
        self.ids = ids
    }

    /// The sample catalog's apps, with the two longer names people use for them.
    public static let demo: AppNames = {
        var ids = Dictionary(uniqueKeysWithValues: DemoCatalog.appIDs.map { ($0, $0) })
        ids["google chrome"] = "chrome"
        ids["apple music"] = "music"
        return AppNames(ids)
    }()
}

/// The built-in commands. A fixed set of phrasings, read by rule, so they work
/// the same whether or not any language model is available.
public enum DemoCommands {

    /// The longest request that is read at all, in UTF-16 units.
    public static let lengthLimit = 512

    /// Lower case, plain apostrophes, single spaces, and without the politeness
    /// around the edges ("could you … please?").
    public static func normalised(_ query: String) -> String {
        var text = query.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacing(#/[.!?]+$/#, with: "")
        text = text.replacing(#/\s+/#, with: " ")
        // The app can be addressed by name ("hey otto, …"). The names come from
        // `Brand`, so they are put into the pattern here, not written into it.
        let names = Brand.spokenNames.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        if let address = try? Regex("^(?:(?:hey )?(?:\(names)),? |(?:can|could|would) you |please,? )+") {
            text = text.replacing(address, with: "")
        }
        text = text.replacing(#/(?:,? (?:please|for me|right now|now))+$/#, with: "")
        return text
    }

    /// Reads a request.
    ///
    /// A request to quit or reopen apps is accepted only if every name in it is one
    /// of the catalog's apps, exactly. "Chrome and Zoom" or "Chrome Beta" is turned
    /// down whole rather than acted on in part.
    ///
    /// `apps` are the names that count as apps. `installers` says whether requests
    /// about installers are understood; the sample world has none, so there they
    /// are read as they always were.
    public static func intent(_ query: String?, apps: AppNames = .demo, installers: Bool = false) -> DemoIntent {
        guard let query else { return .unknown(.empty) }
        guard query.utf16.count <= lengthLimit else { return .unknown(.tooLong) }
        let text = normalised(query)
        guard !text.isEmpty else { return .unknown(.empty) }

        if text.contains(words(
            #/\b(?:schedul(?:e[ds]?|ing)|every|daily|hourly|weekly|tomorrow|tonight|automatically|at [0-9]+(?:am|pm)?)\b/#))
        {
            return .schedules
        }
        if text.contains(words(#/\b(?:no|not|don't|dont|never|without|except|skip|avoid|keep|exclude|but)\b/#)) {
            return .unknown(.negated)
        }
        if text.contains(words(#/\b(?:history|recent activity|what did you do)\b/#)) { return .history }
        if text.wholeMatch(of: #/(?:help(?: me)?|what can you do|show commands|commands)/#) != nil { return .help }
        if text.prefixMatch(of: #/(?:how much|show|check|what).*(?:space|storage|memory)/#) != nil { return .space }

        let undoVerb = text.prefixMatch(of: #/(?:undo|restore|re-?open|bring back)(?: |$)/#)
        let isUndo = undoVerb != nil
        let target = String(text[(undoVerb?.range.upperBound ?? text.startIndex)...])
            .replacing(words(#/\b(?:the|my|all)\b ?/#), with: "")
            .trimmingCharacters(in: .whitespaces)

        if text.wholeMatch(of: #/undo(?: (?:that|(?:the )?(?:last action|last cleanup|cleanup|last run)))?/#) != nil {
            return .undo(nil, ids: nil)
        }

        func made(_ task: DemoTask, _ ids: [String]?) -> DemoIntent {
            isUndo ? .undo(task, ids: ids) : .review(.task(task), ids: ids)
        }

        // The whole request is turned down if any app in it isn't recognized.
        let quitVerb = target.prefixMatch(of: #/(?:close|quit|exit|stop|shut down|turn off) /#)
        if isUndo || quitVerb != nil {
            let names = String(target[(quitVerb?.range.upperBound ?? target.startIndex)...])
            if names.wholeMatch(of: #/(?:(?:idle|unused|inactive|closed|running) )?(?:apps|applications)/#) != nil {
                return made(.apps, nil)
            }
            var ids: [String] = []
            var allKnown = true
            for part in nameParts(names) {
                guard let id = apps.ids[part] else {
                    allKnown = false
                    break
                }
                if !ids.contains(id) { ids.append(id) }
            }
            if allKnown, !ids.isEmpty { return made(.apps, ids) }
        }

        if let cache = target.wholeMatch(
            of: #/(?:(?:clean(?: up)?|clear|empty|remove|delete|review) )?(?:(app|application|browser) )?caches?/#)
        {
            guard let which = cache.output.1 else { return made(.cache, nil) }
            return made(.cache, [which == "browser" ? "browser" : "app"])
        }
        if target.wholeMatch(of: #/(?:(?:sort|organi[sz]e|clean up|tidy|review) )?downloads(?: folder)?/#) != nil {
            return made(.downloads, nil)
        }
        if target.wholeMatch(
            of: #/(?:(?:remove|delete|find|scan for|review|show|trash|clean up) )?(?:duplicates|duplicate files|extra copies|duplicate removal)/#)
            != nil
        {
            return made(.duplicates, nil)
        }
        if !isUndo {
            if installers, target.wholeMatch(
                of: #/(?:(?:remove|delete|trash|find|review|show|clean up) )?(?:(?:used|old|leftover) )?(?:installers|installer files|disk images)/#)
                != nil
            {
                return .installers
            }
            if target.wholeMatch(of: #/free(?: up)? (?:memory|ram)|(?:review|show) (?:idle|unused) apps/#) != nil {
                return .review(.task(.apps), ids: nil)
            }
            if target.wholeMatch(
                of: #/clean(?: up)?(?: mac| computer)?|(?:run |start |review |show )?(?:cleanup(?: plan)?|plan)|free(?: up)? (?:disk )?space/#)
                != nil
            {
                return .review(.plan, ids: nil)
            }
        }
        return .unknown(isUndo || quitVerb != nil ? .unknownTarget : .noPattern)
    }

    /// The app names in a request to quit apps, as typed (lower-cased), or `nil`
    /// if the request isn't one. Used to work out what a name that matched
    /// nothing might have meant; it decides nothing by itself.
    public static func quitNames(in query: String) -> [String]? {
        guard query.utf16.count <= lengthLimit else { return nil }
        let text = normalised(query).replacing(words(#/\b(?:the|my|all)\b ?/#), with: "")
        guard let verb = text.prefixMatch(of: #/(?:close|quit|exit|stop|shut down|turn off) /#) else { return nil }
        let parts = nameParts(String(text[verb.range.upperBound...]))
        return parts.isEmpty ? nil : parts
    }

    /// "a, b and c" as ["a", "b", "c"].
    private static func nameParts(_ names: String) -> [String] {
        var parts: [String] = []
        let pieces = names.split(
            separator: #/ *, *(?:and )?| (?:and|plus) | *[&+] */#, omittingEmptySubsequences: false)
        for piece in pieces.map(String.init) where !parts.contains(piece) { parts.append(piece) }
        return parts
    }

    /// "Yes", "OK", "go ahead" and the like. Typed into the chat these never
    /// confirm anything: only the button on the review does.
    public static func isAffirmation(_ query: String) -> Bool {
        guard query.utf16.count <= lengthLimit else { return false }
        let text = normalised(query)
        return text.wholeMatch(
            of: #/(?:y|yes|yep|yeah|yup|ok|okay|sure|confirm|confirmed|approve|approved|proceed|continue|do it|do that|go|go ahead|go for it|run it|yes do it|yes go ahead)/#)
            != nil
    }

    /// Word boundaries as the original prototype read them: plain ASCII words.
    private static func words<Output>(_ regex: Regex<Output>) -> Regex<Output> {
        regex.wordBoundaryKind(.simple).asciiOnlyWordCharacters()
    }
}
