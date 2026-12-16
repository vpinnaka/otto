import AppKit
import SweepCore

/// Drives the Installers tool: look → tick → confirm → result.
@MainActor
final class InstallersModel: ObservableObject {

    enum Phase: Equatable { case idle, scanning, review, removing, done }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var scan: InstallerScan?
    @Published private(set) var report: InstallerRemovalReport?
    @Published private(set) var activity = ""
    @Published private(set) var progress: Double?
    /// Ids of the installers that will go to the Trash.
    @Published private(set) var selection: Set<InstallerItem.ID> = []

    /// Called when the user starts a look themselves.
    var onUse: () -> Void = {}
    /// Called after the tool has changed something on disk.
    var onDone: () -> Void = {}

    private let environment: SweepEnvironment
    private var cancelCurrent: (() -> Void)?

    init(environment: SweepEnvironment) {
        self.environment = environment
    }

    var isBusy: Bool { phase == .scanning || phase == .removing }

    var selectedItems: [InstallerItem] {
        scan?.removable.filter { selection.contains($0.id) } ?? []
    }

    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.size } }

    // MARK: Actions

    /// Looks for installers whose app is already installed. Reads only: a disk
    /// image is opened read-only and closed again, and nothing is run or installed.
    func startScan() {
        guard !isBusy else { return }
        onUse()
        phase = .scanning
        activity = ""
        progress = nil
        report = nil

        let finder = environment.installers
        let running = WorkspaceAppSource.runningBundlePaths()
        let relay = ProgressRelay<String> { [weak self] name in self?.activity = name }
        let job = Task.detached(priority: .userInitiated) {
            finder.scan(
                runningBundlePaths: running, progress: { relay.send($0) }, isCancelled: { Task.isCancelled })
        }
        cancelCurrent = { job.cancel() }

        Task { [weak self] in
            let result = await job.value
            guard let self else { return }
            self.cancelCurrent = nil
            if result.wasCancelled {
                self.phase = self.scan == nil ? .idle : .review
            } else {
                self.scan = result
                // Ticked to begin with: only the ones whose installed app was found.
                self.selection = Set(result.confirmed.map(\.id))
                self.phase = .review
            }
        }
    }

    /// Moves the ticked installers to the Trash. Only called from the confirmation dialog.
    func removeSelected() {
        let items = selectedItems
        guard phase == .review, !items.isEmpty else { return }
        phase = .removing
        activity = ""
        progress = 0

        let remover = environment.installerRemover
        let running = WorkspaceAppSource.runningBundlePaths()
        let relay = ProgressRelay<Double> { [weak self] fraction in self?.progress = fraction }
        let job = Task.detached(priority: .userInitiated) {
            remover.remove(items, runningBundlePaths: running, progress: { done, total in
                relay.send(total == 0 ? 1 : Double(done) / Double(total))
            }, isCancelled: { Task.isCancelled })
        }
        cancelCurrent = { job.cancel() }

        Task { [weak self] in
            let outcome = await job.value
            guard let self else { return }
            self.cancelCurrent = nil
            self.report = outcome
            self.scan = nil
            self.selection = []
            self.phase = .done
            self.onDone()
        }
    }

    func cancel() {
        cancelCurrent?()
    }

    func reset() {
        guard !isBusy else { return }
        scan = nil
        report = nil
        selection = []
        phase = .idle
    }

    // MARK: Selection

    func isSelected(_ item: InstallerItem) -> Bool {
        selection.contains(item.id)
    }

    func setSelected(_ item: InstallerItem, _ selected: Bool) {
        guard item.isRemovable else { return }
        if selected { selection.insert(item.id) } else { selection.remove(item.id) }
    }

    /// Ticks the installers whose installed app Otto found, and nothing else.
    func selectConfirmed() {
        selection = Set(scan?.confirmed.map(\.id) ?? [])
    }

    func clearSelection() {
        selection = []
    }

    func showInFinder(_ item: InstallerItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }
}
