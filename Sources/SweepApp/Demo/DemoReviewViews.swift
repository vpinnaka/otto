import SwiftUI
import SweepCore

/// The step between asking and anything happening: the list of what would be
/// acted on, each with a tick box, and two buttons. Cancel changes nothing;
/// the other button runs the simulation on what is ticked.
struct DemoReviewScreen: View {
    @ObservedObject var store: DemoStore
    let metrics: DemoMetrics
    let review: DemoReview

    var body: some View {
        let session = store.session
        DemoPage(metrics: metrics) {
            switch review.subject {
            case .plan: plan(session)
            case .task(let task): single(task, session)
            }
        } footer: {
            SimulationNote(metrics: metrics)
            DemoActions(metrics: metrics) {
                Button {
                    store.act { $0.cancel() }
                } label: {
                    DemoButtonLabel(metrics: metrics, text: "Cancel")
                }
                .demoSecondary(metrics)
                .keyboardShortcut(.cancelAction)

                Button {
                    store.act { $0.confirm() }
                } label: {
                    DemoButtonLabel(metrics: metrics, text: session.confirmTitle(for: review))
                }
                .demoPrimary(metrics)
                .disabled(review.picks.isEmpty)
            }
        }
    }

    // MARK: One kind of work

    @ViewBuilder
    private func single(_ task: DemoTask, _ session: DemoSession) -> some View {
        let words = Self.words(task)
        DemoSummary(metrics: metrics, tile: .task(task), title: words.title, text: words.text)
        DemoCaption(metrics: metrics, text: session.selectionCaption(for: review)) {
            if task == .apps {
                Button {
                    store.act { $0.go(.activity) }
                } label: {
                    Label("App activity", systemImage: "waveform.path.ecg")
                }
                .buttonStyle(.link)
                .font(metrics.note)
            }
        }
        DemoGroup(metrics: metrics) {
            ForEach(DemoCatalog.items(of: task)) { item in
                DemoCheckRow(
                    metrics: metrics, tile: .item(item.id), title: item.name,
                    detail: detail(for: item, session),
                    value: task == .downloads
                        ? DemoText.count(item.files.count, "file") : DemoText.size(item.megabytes),
                    isOn: review.picks.contains(item.id),
                    isLocked: session.state.blocked(item.id) != nil
                ) {
                    store.act { $0.togglePick(item.id) }
                }
            }
        }
        DemoNote(metrics: metrics, text: words.note)
    }

    /// For a duplicate, both places: the original that stays and the copy that goes.
    private func detail(for item: DemoItem, _ session: DemoSession) -> String {
        let note = session.note(for: item)
        guard item.task == .duplicates, session.state.blocked(item.id) == nil, let extra = item.extraPath else {
            return note
        }
        return "\(note) · Extra copy in \(extra)"
    }

    private static func words(_ task: DemoTask) -> (title: String, text: String, note: String) {
        switch task {
        case .cache:
            ("Clear temporary files", "Your logins and personal files stay intact.",
             "Caches rebuild as you use your apps.")
        case .downloads:
            ("Organize by type", "Each folder stays inside Downloads.",
             "You can undo this move from History.")
        case .duplicates:
            ("Review exact copies", "I’ll move only the selected extras to Trash.",
             "Each original stays in its current folder.")
        case .apps:
            ("Choose apps to quit", "Select apps to quit now, even if they’re active.",
             "Apps with unsaved work or playing audio stay open.")
        }
    }

    // MARK: The whole plan

    @ViewBuilder
    private func plan(_ session: DemoSession) -> some View {
        DemoSummary(metrics: metrics, title: "Ready when you are.", text: "Choose the tasks to run together.")
        DemoGroup(metrics: metrics) {
            ForEach(DemoTask.allCases, id: \.self) { task in
                let all = session.defaultIDs(.task(task))
                DemoCheckRow(
                    metrics: metrics, tile: .task(task), title: DemoText.label(task),
                    detail: Self.planDetail(task, all),
                    value: all.isEmpty ? "" : DemoText.amount(task, all),
                    isOn: !DemoCatalog.ids(review.picks, of: task).isEmpty,
                    isLocked: all.isEmpty
                ) {
                    store.act { $0.toggleGroup(task) }
                }
            }
        }
        DemoNote(metrics: metrics, text: "I’ll keep originals and skip apps with unsaved work.")
    }

    private static func planDetail(_ task: DemoTask, _ ids: [String]) -> String {
        switch task {
        case .cache: "Temporary files only"
        case .downloads: "Group files by type"
        case .duplicates: "Keeps the originals"
        case .apps: ids.isEmpty ? "No approved idle apps" : DemoCatalog.names(ids)
        }
    }
}

/// The receipt of one run: what changed, what was left alone, and the way back.
struct DemoResultScreen: View {
    @ObservedObject var store: DemoStore
    let metrics: DemoMetrics
    let receiptID: String

    var body: some View {
        let session = store.session
        if let receipt = session.state.receipt(receiptID) {
            let left = session.state.remaining(receipt)
            let gone = receipt.ids.count - left.count
            DemoPage(metrics: metrics) {
                DemoSummary(
                    metrics: metrics, title: session.headline(for: receipt),
                    text: "\(receipt.label) · \(DemoText.stamp(receipt.at, now: session.state.now)) · Simulated")
                if !receipt.ids.isEmpty {
                    DemoGroup(metrics: metrics) {
                        ForEach(DemoTask.allCases.filter { !DemoCatalog.ids(receipt.ids, of: $0).isEmpty }, id: \.self) { task in
                            let ids = DemoCatalog.ids(receipt.ids, of: task)
                            let stillChanged = DemoCatalog.ids(left, of: task)
                            DemoLinkRow(
                                metrics: metrics, tile: .task(task),
                                title: stillChanged.isEmpty ? "Undone" : DemoText.finished(task),
                                detail: Self.where(task, ids),
                                value: DemoText.amount(task, stillChanged.isEmpty ? ids : stillChanged)
                            ) {
                                store.act { $0.go(.detail(receipt: receipt.id, task: task)) }
                            }
                        }
                    }
                }
                if !receipt.skips.isEmpty {
                    DemoCaption(metrics: metrics, text: "Left unchanged")
                    DemoGroup(metrics: metrics) {
                        ForEach(receipt.skips, id: \.id) { skip in
                            DemoRowLabel(
                                metrics: metrics, tile: .item(skip.id),
                                title: DemoCatalog.item(skip.id)?.name ?? skip.id,
                                detail: skip.reason, value: "Skipped")
                        }
                    }
                }
                if receipt.ids.isEmpty {
                    DemoNote(metrics: metrics, text: "Your schedule will check again at the next run.", symbol: "clock")
                } else {
                    DemoNote(
                        metrics: metrics,
                        text: gone > 0
                            ? "\(DemoText.count(gone, "change")) undone."
                            : "Open a task to see details or undo individual changes.",
                        symbol: "info.circle")
                }
                SimulationNote(
                    metrics: metrics,
                    text: "This was a simulation on sample data. No real app was quit and no real file was touched.")
            } footer: {
                DemoActions(metrics: metrics) {
                    if !left.isEmpty {
                        Button {
                            store.act { $0.undoAll(receipt: receipt.id) }
                        } label: {
                            DemoButtonLabel(metrics: metrics, text: "Undo")
                        }
                        .demoSecondary(metrics)
                    }
                    Button {
                        store.act { $0.goHome() }
                    } label: {
                        DemoButtonLabel(metrics: metrics, text: "Done")
                    }
                    .demoPrimary(metrics)
                    .keyboardShortcut(.defaultAction)
                }
            }
        } else {
            DemoPage(metrics: metrics) {
                DemoSummary(
                    metrics: metrics, tile: .symbol("clock.arrow.circlepath"), title: "Activity expired",
                    text: "The demo keeps the last 100 entries.")
            } footer: {
                DemoActions(metrics: metrics) {
                    Button {
                        store.act { $0.goHome() }
                    } label: {
                        DemoButtonLabel(metrics: metrics, text: "Done")
                    }
                    .demoPrimary(metrics)
                }
            }
        }
    }

    private static func `where`(_ task: DemoTask, _ ids: [String]) -> String {
        switch task {
        case .apps: DemoCatalog.names(ids)
        case .downloads: "Inside Downloads"
        case .duplicates: "Originals kept"
        case .cache: "Temporary files"
        }
    }
}

/// One kind of work from a receipt, item by item, each with its own undo.
struct DemoDetailScreen: View {
    @ObservedObject var store: DemoStore
    let metrics: DemoMetrics
    let receiptID: String
    let task: DemoTask

    var body: some View {
        let session = store.session
        let receipt = session.state.receipt(receiptID)
        let ids = DemoCatalog.ids(receipt?.ids ?? [], of: task)
        let left = DemoCatalog.ids(receipt.map(session.state.remaining) ?? [], of: task)
        DemoPage(metrics: metrics) {
            DemoSummary(
                metrics: metrics, tile: .task(task), title: DemoText.amount(task, ids),
                text: receipt.map { "\($0.label) · \(DemoText.stamp($0.at, now: session.state.now)) · Simulated" } ?? "")
            DemoGroup(metrics: metrics) {
                ForEach(ids, id: \.self) { id in
                    let isChanged = left.contains(id)
                    DemoRowLabel(
                        metrics: metrics, tile: .item(id), title: DemoCatalog.item(id)?.name ?? id,
                        detail: isChanged ? Self.done(task, id) : "Undone"
                    ) {
                        if isChanged {
                            Button(task == .apps ? "Reopen" : "Undo") {
                                store.act { $0.restore(receipt: receiptID, ids: [id]) }
                            }
                            .buttonStyle(.link)
                            .accessibilityLabel("\(task == .apps ? "Reopen" : "Undo") \(DemoCatalog.item(id)?.name ?? id)")
                        } else {
                            Image(systemName: "checkmark")
                                .foregroundStyle(DemoTheme.good)
                                .accessibilityLabel("Undone")
                        }
                    }
                }
            }
            DemoNote(metrics: metrics, text: "Undo affects only these simulated changes.", symbol: "info.circle")
        } footer: {
            DemoActions(metrics: metrics) {
                if !left.isEmpty {
                    Button {
                        store.act { $0.undoGroup(receipt: receiptID, task: task) }
                    } label: {
                        DemoButtonLabel(metrics: metrics, text: "Undo All")
                    }
                    .demoSecondary(metrics)
                }
                Button {
                    store.act { $0.back() }
                } label: {
                    DemoButtonLabel(metrics: metrics, text: "Done")
                }
                .demoPrimary(metrics)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private static func done(_ task: DemoTask, _ id: String) -> String {
        guard let item = DemoCatalog.item(id) else { return "" }
        switch task {
        case .apps: return "App closed"
        case .cache: return "\(DemoText.size(item.megabytes)) cleared"
        case .downloads: return "Downloads/\(item.name)"
        case .duplicates: return "Kept \(item.note)"
        }
    }
}

/// Every run so far, newest first. The same list in the panel and in the window.
struct DemoHistoryScreen: View {
    @ObservedObject var store: DemoStore
    let metrics: DemoMetrics

    var body: some View {
        let session = store.session
        let history = session.state.history
        DemoPage(metrics: metrics) {
            if history.isEmpty {
                VStack(spacing: 6) {
                    GhostView(size: metrics.compact ? 70 : 100)
                    Text("No activity yet")
                        .font(metrics.heading)
                        .foregroundStyle(DemoTheme.ink)
                    Text("Your simulated runs and undo options will appear here.")
                        .font(metrics.detail)
                        .foregroundStyle(DemoTheme.sub)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                DemoCaption(metrics: metrics, text: "Most recent first")
                DemoGroup(metrics: metrics) {
                    ForEach(history) { receipt in
                        let left = session.state.remaining(receipt).count
                        DemoLinkRow(
                            metrics: metrics,
                            tile: .symbol(receipt.ids.isEmpty ? "clock" : (left > 0 ? "checkmark" : "arrow.uturn.backward")),
                            title: receipt.label,
                            detail: Self.outcome(receipt, left: left),
                            value: DemoText.stamp(receipt.at, now: session.state.now)
                        ) {
                            store.act { $0.go(.result(receipt.id)) }
                        }
                    }
                }
                SimulationNote(metrics: metrics, text: "Every entry here is a simulated run on sample data.")
            }
        } footer: {
            DemoActions(metrics: metrics) {
                if history.isEmpty {
                    Button {
                        store.act { $0.openTab(.clock) }
                    } label: {
                        DemoButtonLabel(metrics: metrics, text: "Try a scheduled check")
                    }
                    .demoPrimary(metrics)
                } else {
                    Button {
                        store.act { $0.goHome() }
                    } label: {
                        DemoButtonLabel(metrics: metrics, text: "Done")
                    }
                    .demoPrimary(metrics)
                }
            }
        }
    }

    private static func outcome(_ receipt: DemoReceipt, left: Int) -> String {
        if receipt.ids.isEmpty { return "No changes" }
        if left == 0 { return "Undone" }
        return DemoText.count(left, "change") + (receipt.undone.isEmpty ? "" : " · Partly undone")
    }
}

/// Opened from chat when asked to put something back: says what, and waits.
struct DemoRestoreScreen: View {
    @ObservedObject var store: DemoStore
    let metrics: DemoMetrics
    let receiptID: String
    let ids: [String]

    var body: some View {
        DemoPage(metrics: metrics) {
            DemoSummary(
                metrics: metrics, tile: .symbol("arrow.uturn.backward"), title: "Restore these items?",
                text: DemoCatalog.names(ids))
            SimulationNote(metrics: metrics, text: "This puts back a simulated change. Nothing on this Mac changes.")
        } footer: {
            DemoActions(metrics: metrics) {
                Button {
                    store.act { $0.back() }
                } label: {
                    DemoButtonLabel(metrics: metrics, text: "Cancel")
                }
                .demoSecondary(metrics)
                .keyboardShortcut(.cancelAction)
                Button {
                    store.act { $0.confirmRestore() }
                } label: {
                    DemoButtonLabel(metrics: metrics, text: "Restore")
                }
                .demoPrimary(metrics)
            }
        }
    }
}
