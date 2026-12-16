import Foundation
import SweepCore

/// Where a second opinion comes from when a typed request matches none of the
/// built-in commands.
///
/// All a source can ever return is one screen out of a fixed list. It is given
/// the typed request and nothing else: no paths, no file contents, no list of
/// apps. It has no way to act on anything.
protocol SuggestionSource: Sendable {
    /// `nil` if the source can be asked right now. Otherwise why not, in words
    /// for the person. Checked afresh before each request.
    func unavailableReason() -> String?
    func suggest(for request: String) async throws -> DemoSuggestion
    /// What to tell the person when `suggest` failed with `error`.
    func explain(_ error: any Error) -> String
    /// Forgets the conversation so far.
    func startOver() async
}

/// No language model: the built-in commands are all there is. Used on Intel Macs,
/// on macOS releases before 26, and when a launch asks for it.
struct NoSuggestions: SuggestionSource {
    let reason: String

    func unavailableReason() -> String? { reason }
    func suggest(for request: String) async throws -> DemoSuggestion { throw CancellationError() }
    func explain(_ error: any Error) -> String { reason }
    func startOver() async {}
}

enum SuggestionSources {
    /// Apple's on-device model where this Mac and this build have it, otherwise
    /// nothing. There is deliberately no fallback to a model anywhere else.
    static func system(disabled: Bool) -> any SuggestionSource {
        if disabled {
            return NoSuggestions(reason: "The on-device model is switched off for this launch.")
        }
        #if canImport(FoundationModels) && arch(arm64)
        if #available(macOS 26.0, *) {
            return OnDeviceModel()
        }
        return NoSuggestions(reason: "Apple’s on-device model needs macOS 26 or later.")
        #else
        return NoSuggestions(reason: "Apple’s on-device model needs a Mac with Apple silicon.")
        #endif
    }
}

#if canImport(FoundationModels) && arch(arm64)
import FoundationModels

/// Apple's on-device language model, asked one question: which screen fits this
/// request?
///
/// The answer is constrained to a list of screen names by a schema built at run
/// time (the `@Generable` macro needs a compiler plug-in the Command Line Tools
/// don't ship). No tools are registered, so the model cannot call into Otto.
@available(macOS 26.0, *)
actor OnDeviceModel: SuggestionSource {

    private var session: LanguageModelSession?
    private var running: Task<DemoSuggestion, any Error>?

    /// Says what each screen is for, and sends everything else to "clarify". The
    /// wording was settled by trying made-up requests against the model; a
    /// request to delete personal files must not be answered with a screen.
    private static let instructions = """
        Choose the review screen of a Mac cleanup app that matches the request. You can only suggest a screen.
        caches: clear app caches, logs or temporary files.
        downloads: sort the Downloads folder into subfolders. Nothing is deleted.
        duplicates: find identical copies of files.
        apps: quit running applications, which frees memory.
        schedules: when cleanups run, or automatic cleanup.
        clarify: a greeting, a question about something else, a request that could mean more than one \
        screen, or a request to delete, erase or uninstall anything that is not a cache, a log or a duplicate.
        If you are not sure, choose clarify.
        """

    nonisolated func unavailableReason() -> String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: return "This Mac can’t run Apple’s on-device model."
            case .appleIntelligenceNotEnabled: return "Apple Intelligence is switched off in System Settings."
            case .modelNotReady: return "Apple’s on-device model is still downloading."
            @unknown default: return "Apple’s on-device model isn’t available right now."
            }
        @unknown default:
            return "Apple’s on-device model isn’t available right now."
        }
    }

    nonisolated func explain(_ error: any Error) -> String {
        guard let error = error as? LanguageModelSession.GenerationError else {
            return "Apple’s on-device model couldn’t answer."
        }
        switch error {
        case .unsupportedLanguageOrLocale: return "Apple’s on-device model doesn’t support this language."
        case .assetsUnavailable: return "Apple’s on-device model isn’t ready yet."
        case .exceededContextWindowSize: return "The conversation got too long for the on-device model."
        case .rateLimited, .concurrentRequests: return "Apple’s on-device model is busy."
        case .guardrailViolation, .refusal: return "Apple’s on-device model declined that request."
        default: return "Apple’s on-device model couldn’t answer."
        }
    }

    /// One request at a time: each waits for the one before it to finish, whether
    /// or not that one was canceled.
    func suggest(for request: String) async throws -> DemoSuggestion {
        let previous = running
        let task = Task { [weak self] () throws -> DemoSuggestion in
            _ = await previous?.result
            try Task.checkCancellation()
            guard let self else { throw CancellationError() }
            return try await self.respond(to: request)
        }
        running = task
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func respond(to request: String, isRetry: Bool = false) async throws -> DemoSuggestion {
        let screen = DynamicGenerationSchema(name: "Screen", anyOf: DemoSuggestion.allCases.map(\.rawValue))
        let schema = try GenerationSchema(
            root: .init(name: "Suggestion", properties: [.init(name: "screen", schema: screen)]),
            dependencies: [])
        let session = self.session
            ?? LanguageModelSession(model: SystemLanguageModel.default, instructions: Self.instructions)
        self.session = session
        do {
            let response = try await session.respond(to: request, schema: schema)
            let choice = try response.content.value(String.self, forProperty: "screen")
            // Anything outside the list is treated as "ask again".
            return DemoSuggestion(rawValue: choice) ?? .clarify
        } catch let error as LanguageModelSession.GenerationError {
            guard case .exceededContextWindowSize = error else { throw error }
            // The model's own memory of the conversation is full: start it afresh
            // and ask once more.
            self.session = nil
            if isRetry { throw error }
            return try await respond(to: request, isRetry: true)
        }
    }

    func startOver() {
        session = nil
    }
}
#endif
