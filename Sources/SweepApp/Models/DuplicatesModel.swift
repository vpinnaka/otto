import AppKit
import SweepCore

/// Drives the Duplicates tool: choose folders → scan → tick copies → confirm → result.
@MainActor
final class DuplicatesModel: ObservableObject {

    enum Phase: Equatable { case idle, scanning, review, removing, done }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var result: DuplicateScanResult?
    @Published private(set) var report: DuplicateRemovalReport?
    @Published private(set) var errorMessage: String?
    @Published private(set) var activity = ""
    @Published private(set) var progress: Double?
    /// Ids of the copies that will go to the Trash.
    @Published private(set) var selection: Set<DuplicateFile.ID> = []

    /// Called when the user starts a scan themselves.
    var onUse: () -> Void = {}
    /// Called after the tool has changed something on disk.
    var onDone: () -> Void = {}

    private let environment: SweepEnvironment
    private let settings: SettingsBox
    private var cancelCurrent: (() -> Void)?

    /// Folders offered as one-click additions.
    static let standardFolders = ["Downloads", "Documents", "Desktop", "Pictures"]

    init(environment: SweepEnvironment, settings: SettingsBox) {
        self.environment = environment
        self.settings = settings

        // The very first time, start the list off with the usual places. Nothing is
        // read from them until the user presses Find Duplicates.
        if !settings.value.hasLaunchedBefore, settings.value.duplicateFolders.isEmpty {
            settings.value.duplicateFolders = ["Downloads", "Documents", "Desktop"]
                .map { environment.folder($0) }
                .filter(Self.isFolder)
                .map(\.path)
        }
    }

    private static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Standard folders that exist and aren't in the list yet.
    var suggestedFolders: [String] {
        let current = Set(settings.value.duplicateFolders)
        return Self.standardFolders.filter { name in
            let url = environment.folder(name)
            return Self.isFolder(url) && !current.contains(PathSafety.canonical(url).path)
        }
    }

    var isBusy: Bool { phase == .scanning || phase == .removing }

    var folders: [URL] {
        settings.value.duplicateFolders.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    var selectedFiles: [DuplicateFile] {
        result?.groups.flatMap(\.files).filter { selection.contains($0.id) } ?? []
    }

    var selectedBytes: Int64 { selectedFiles.reduce(0) { $0 + $1.size } }

    // MARK: Folders

    func addFolders() {
        guard !isBusy else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = environment.home
        panel.prompt = "Add"
        panel.message = "Choose folders to check for duplicate files"
        guard panel.runModal() == .OK else { return }
        add(panel.urls)
    }

    /// Adds the folders Otto is able to check, and says why for any it isn't.
    func add(_ urls: [URL]) {
        var paths = settings.value.duplicateFolders
        var refused: [String] = []
        for url in urls {
            do {
                let folder = try environment.duplicates.policy.validate(url, for: .duplicateScan)
                if !paths.contains(folder.path) { paths.append(folder.path) }
            } catch {
                refused.append("“\(url.lastPathComponent)” wasn't added. \(explain(error, for: url))")
            }
        }
        settings.value.duplicateFolders = paths
        errorMessage = refused.isEmpty ? nil : refused.joined(separator: "\n")
    }

    /// In sandbox mode "your home folder" is the pretend one, which the standard
    /// wording doesn't make clear.
    private func explain(_ error: Error, for url: URL) -> String {
        if environment.isSandbox, let rejection = error as? FolderRejection,
           rejection == .outsideUserSpace || rejection == .containsHomeFolder {
            return "\(Brand.name) is in sandbox mode, where it only works inside the pretend home folder "
                + "\(environment.home.path)."
        }
        return error.localizedDescription
    }

    func addStandardFolder(_ name: String) {
        add([environment.folder(name)])
    }

    func remove(_ folder: URL) {
        guard !isBusy else { return }
        settings.value.duplicateFolders.removeAll { $0 == folder.path }
        errorMessage = nil
    }

    // MARK: Scan

    /// Looks for identical files. Reads only.
    func startScan() {
        guard !isBusy else { return }
        let folders = folders
        guard !folders.isEmpty else {
            errorMessage = "Add at least one folder to check."
            return
        }
        onUse()
        phase = .scanning
        errorMessage = nil
        report = nil
        activity = "Listing files…"
        progress = nil

        let finder = environment.duplicates
        let options = settings.value.duplicateOptions
        let rule = settings.value.keepRule
        let relay = ProgressRelay<DuplicateProgress> { [weak self] update in
            switch update {
            case .listing(let seen):
                self?.activity = "Listing files… \(seen.formatted())"
                self?.progress = nil
            case .comparing(let done, let total):
                self?.activity = "Comparing \(done.formatted()) of \(total.formatted()) same-sized files"
                self?.progress = total == 0 ? 1 : Double(done) / Double(total)
            }
        }
        let job = Task.detached(priority: .userInitiated) {
            Result {
                try finder.scan(folders, options: options, progress: { relay.send($0) }, isCancelled: { Task.isCancelled })
            }
        }
        cancelCurrent = { job.cancel() }

        Task { [weak self] in
            let outcome = await job.value
            guard let self else { return }
            self.cancelCurrent = nil
            switch outcome {
            case .failure(let error):
                self.errorMessage = error.localizedDescription
                self.phase = self.result == nil ? .idle : .review
            case .success(let scan) where scan.wasCancelled:
                self.phase = self.result == nil ? .idle : .review
            case .success(let scan):
                self.result = scan
                self.selection = Self.suggestion(for: scan.groups, rule: rule)
                self.phase = .review
            }
        }
    }

    func cancel() {
        cancelCurrent?()
    }

    func reset() {
        guard !isBusy else { return }
        result = nil
        report = nil
        selection = []
        errorMessage = nil
        phase = .idle
    }

    // MARK: Selection

    private static func suggestion(for groups: [DuplicateGroup], rule: KeepRule) -> Set<DuplicateFile.ID> {
        Set(groups.flatMap { $0.suggestedRemovals(by: rule).map(\.id) })
    }

    /// Ticks every copy except the one `rule` keeps, in every group.
    func select(keeping rule: KeepRule) {
        settings.value.keepRule = rule
        selection = Self.suggestion(for: result?.groups ?? [], rule: rule)
    }

    func clearSelection() {
        selection = []
    }

    func isSelected(_ file: DuplicateFile) -> Bool {
        selection.contains(file.id)
    }

    /// The last unticked copy in a group can't be ticked: one copy always stays.
    /// (The engine enforces the same rule on its own.)
    func canSelect(_ file: DuplicateFile, in group: DuplicateGroup) -> Bool {
        if selection.contains(file.id) { return true }
        return group.files.filter { !selection.contains($0.id) }.count > 1
    }

    func setSelected(_ file: DuplicateFile, in group: DuplicateGroup, _ selected: Bool) {
        if selected {
            guard canSelect(file, in: group) else { return }
            selection.insert(file.id)
        } else {
            selection.remove(file.id)
        }
    }

    // MARK: Remove

    /// Moves the ticked copies to the Trash. Only called from the confirmation dialog.
    func removeSelected() {
        guard phase == .review, let groups = result?.groups, !selection.isEmpty else { return }
        phase = .removing
        activity = "Moving to the Trash…"
        progress = 0

        let remover = environment.remover
        let selection = selection
        let relay = ProgressRelay<Double> { [weak self] fraction in self?.progress = fraction }
        let job = Task.detached(priority: .userInitiated) {
            remover.remove(selection, from: groups, progress: { done, total in
                relay.send(total == 0 ? 1 : Double(done) / Double(total))
            }, isCancelled: { Task.isCancelled })
        }
        cancelCurrent = { job.cancel() }

        Task { [weak self] in
            let outcome = await job.value
            guard let self else { return }
            self.cancelCurrent = nil
            self.report = outcome
            self.result = nil
            self.selection = []
            self.phase = .done
            self.onDone()
        }
    }

    func showInFinder(_ file: DuplicateFile) {
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }
}
