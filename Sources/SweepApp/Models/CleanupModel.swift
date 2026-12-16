import Foundation
import SweepCore

/// Drives the Clean Up tool: scan → review → confirm → result.
@MainActor
final class CleanupModel: ObservableObject {

    enum Phase: Equatable { case idle, scanning, review, cleaning, done }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var scan: CleanupScan?
    @Published private(set) var report: CleanupReport?
    @Published private(set) var activity = ""
    /// Ids of the items that will be cleaned.
    @Published var selection: Set<CleanupItem.ID> = []

    /// Called when the user starts a scan themselves.
    var onUse: () -> Void = {}
    /// Called after the tool has changed something on disk.
    var onDone: () -> Void = {}

    private let engine: CleanupEngine
    private var cancelCurrent: (() -> Void)?

    init(environment: SweepEnvironment) {
        self.engine = environment.cleanup
    }

    var isBusy: Bool { phase == .scanning || phase == .cleaning }

    var selectedItems: [CleanupItem] {
        scan?.allItems.filter { $0.isCleanable && selection.contains($0.id) } ?? []
    }

    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.bytes } }

    /// How many ticked items belong to apps that are open right now.
    var selectedInUseCount: Int { selectedItems.filter(\.inUse).count }

    // MARK: Actions

    /// Measures what could be cleared. Reads only.
    func startScan() {
        guard !isBusy else { return }
        onUse()
        phase = .scanning
        activity = ""
        report = nil

        let engine = engine
        let relay = ProgressRelay<String> { [weak self] name in self?.activity = name }
        let job = Task.detached(priority: .userInitiated) {
            engine.scan(
                running: WorkspaceAppSource.runningIdentifiers(),
                progress: { relay.send($0) },
                isCancelled: { Task.isCancelled })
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
                self.selection = result.defaultSelection
                self.phase = .review
            }
        }
    }

    /// Permanently deletes the ticked items. Only called from the confirmation dialog.
    func cleanSelected() {
        let items = selectedItems
        guard phase == .review, !items.isEmpty else { return }
        phase = .cleaning
        activity = ""

        let engine = engine
        let relay = ProgressRelay<String> { [weak self] name in self?.activity = name }
        let job = Task.detached(priority: .userInitiated) {
            engine.clean(items, progress: { relay.send($0) }, isCancelled: { Task.isCancelled })
        }
        cancelCurrent = { job.cancel() }

        Task { [weak self] in
            let result = await job.value
            guard let self else { return }
            self.cancelCurrent = nil
            self.report = result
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

    func isSelected(_ item: CleanupItem) -> Bool {
        selection.contains(item.id)
    }

    func setSelected(_ item: CleanupItem, _ selected: Bool) {
        if selected { selection.insert(item.id) } else { selection.remove(item.id) }
    }

    func selectedBytes(in category: CleanupCategoryScan) -> Int64 {
        category.cleanableItems.filter { selection.contains($0.id) }.reduce(0) { $0 + $1.bytes }
    }
}
