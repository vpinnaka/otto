import AppKit
import SweepCore

/// Drives the Organize tool: pick a folder → preview → move → (undo).
@MainActor
final class OrganizeModel: ObservableObject {

    enum Phase: Equatable { case idle, planning, preview, moving, done }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var folder: URL
    @Published private(set) var plan: OrganizePlan?
    @Published private(set) var report: OrganizeReport?
    @Published private(set) var undoReport: UndoReport?
    /// The most recent run in the current folder that can still be undone.
    @Published private(set) var undoable: OrganizeRecord?
    @Published private(set) var errorMessage: String?
    @Published private(set) var progress: Double = 0

    /// Called when the user asks for a preview of Downloads themselves.
    var onUse: () -> Void = {}
    /// Called after files have been moved or put back.
    var onDone: () -> Void = {}

    private let environment: SweepEnvironment
    private let settings: SettingsBox

    init(environment: SweepEnvironment, settings: SettingsBox) {
        self.environment = environment
        self.settings = settings
        self.folder = environment.folder("Downloads")
        refreshUndoable()
    }

    var isBusy: Bool { phase == .planning || phase == .moving }

    /// Downloads, Desktop and Documents, then any folders the user added.
    var folders: [URL] {
        let builtIn = ["Downloads", "Desktop", "Documents"].map(environment.folder)
        let added = settings.value.organizeFolders.map { URL(fileURLWithPath: $0, isDirectory: true) }
        var seen = Set<String>()
        return (builtIn + added).filter { seen.insert($0.path).inserted }
    }

    // MARK: Folder

    func select(_ url: URL) {
        guard !isBusy, url.path != folder.path else { return }
        folder = url
        clear()
    }

    /// Lets the user pick any folder. Whether Otto will organize it is decided by
    /// the engine's folder policy when the preview is made.
    func chooseFolder() {
        guard !isBusy else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = environment.home
        panel.prompt = "Choose"
        panel.message = "Choose a folder to organize"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let path = PathSafety.canonical(url).path
        if !folders.contains(where: { $0.path == path }) {
            settings.value.organizeFolders.append(path)
        }
        select(URL(fileURLWithPath: path, isDirectory: true))
    }

    // MARK: Actions

    /// Works out what would move where. Reads only.
    func preview() {
        guard !isBusy else { return }
        // Background checks only ever look at Downloads, so only that counts.
        if folder.path == environment.folder("Downloads").path { onUse() }
        phase = .planning
        errorMessage = nil
        report = nil
        undoReport = nil

        let engine = environment.organizer
        let history = environment.history
        let folder = folder
        let options = settings.value.organizeOptions

        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                (Result { try engine.plan(for: folder, options: options) }, history.latestUndoable(in: folder))
            }.value
            guard let self, self.folder.path == folder.path else { return }
            self.undoable = outcome.1
            switch outcome.0 {
            case .success(let plan):
                self.plan = plan
                self.phase = .preview
            case .failure(let error):
                self.plan = nil
                self.errorMessage = error.localizedDescription
                self.phase = .idle
            }
        }
    }

    /// Re-plans after the layout options change, if a preview is on screen.
    func optionsChanged() {
        if phase == .preview { preview() }
    }

    /// Moves the files in the current preview.
    func apply() {
        guard phase == .preview, let plan, !plan.isEmpty else { return }
        phase = .moving
        progress = 0

        let engine = environment.organizer
        let history = environment.history
        let relay = ProgressRelay<Double> { [weak self] fraction in self?.progress = fraction }

        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                engine.apply(plan, history: history, progress: { done, total in
                    relay.send(total == 0 ? 1 : Double(done) / Double(total))
                })
            }.value
            guard let self else { return }
            self.report = result
            self.plan = nil
            self.undoable = result.recordID.flatMap(history.record)
            self.phase = .done
            self.onDone()
        }
    }

    /// Puts the files from the last run in this folder back.
    func undoLast() {
        guard !isBusy, let record = undoable else { return }
        phase = .moving
        progress = 0

        let engine = environment.organizer
        let history = environment.history
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                engine.undo(record, history: history)
            }.value
            guard let self else { return }
            self.undoReport = result
            self.report = nil
            self.plan = nil
            self.undoable = nil
            self.phase = .done
            self.onDone()
        }
    }

    func reset() {
        guard !isBusy else { return }
        clear()
    }

    func showInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    private func clear() {
        plan = nil
        report = nil
        undoReport = nil
        undoable = nil
        errorMessage = nil
        phase = .idle
        refreshUndoable()
    }

    /// Looks up whether the current folder has a run that can still be undone.
    private func refreshUndoable() {
        let history = environment.history
        let folder = folder
        Task { [weak self] in
            let record = await Task.detached { history.latestUndoable(in: folder) }.value
            guard let self, self.folder.path == folder.path, self.phase == .idle else { return }
            self.undoable = record
        }
    }
}
