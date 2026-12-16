import SwiftUI
import SweepCore

/// Clean Up: measure caches and logs, tick what should go, confirm, clear.
struct CleanupView: View {
    let state: AppState
    @ObservedObject private var model: CleanupModel
    @ViewState private var confirming = false

    init(state: AppState) {
        self.state = state
        self.model = state.cleanup
    }

    var body: some View {
        ToolPage(
            title: "Clean Up",
            subtitle: "Clears app caches, logs and Xcode build data: files that are rebuilt when they're "
                + "needed. Clean Up never touches the Trash, Downloads or Documents."
        ) {
            switch model.phase {
            case .idle:
                idle
            case .scanning:
                BusyPanel(title: "Measuring caches and logs…", detail: model.activity, cancel: model.cancel)
            case .review:
                review
            case .cleaning:
                BusyPanel(title: "Clearing…", detail: model.activity, cancel: model.cancel)
            case .done:
                done
            }
        } bar: {
            if model.phase == .review, let scan = model.scan, scan.totalBytes > 0 {
                reviewBar
            }
        }
        .confirmationDialog(
            "Permanently delete \(Format.bytes(model.selectedBytes)) of caches and logs?",
            isPresented: $confirming
        ) {
            Button("Delete \(Format.bytes(model.selectedBytes))", role: .destructive) {
                model.cleanSelected()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmationMessage)
        }
    }

    private var confirmationMessage: String {
        var text = "\(Format.count(model.selectedItems.count, "item")) will be cleared. "
            + "These files are deleted straight away, not moved to the Trash, so this can't be undone. "
            + "Apps rebuild what they need."
        let inUse = model.selectedInUseCount
        if inUse > 0 {
            text += "\n\n\(Format.count(inUse, "ticked item")) "
                + (inUse == 1 ? "belongs to an app that is" : "belong to apps that are")
                + " open now. Quit those apps first for a complete clean."
        }
        return text
    }

    // MARK: Idle

    private var idle: some View {
        Hero(
            symbol: "sparkles",
            title: "See what can be cleared",
            message: "\(Brand.name) measures three places: your caches, your logs and Xcode's build data. "
                + "Scanning only measures. You see the list and confirm before this page deletes anything."
        ) {
            Button("Scan") { model.startScan() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            AutomationNote(task: .caches, state: state)
        }
    }

    // MARK: Review

    @ViewBuilder
    private var review: some View {
        if let scan = model.scan {
            if scan.totalBytes == 0 {
                Hero(
                    symbol: "checkmark.circle",
                    title: "Nothing to clear",
                    message: emptyMessage(for: scan),
                    tint: .green
                ) {
                    Button("Scan Again") { model.startScan() }
                }
            } else {
                List {
                    ForEach(scan.categories) { category in
                        Section {
                            Group {
                                header(for: category)
                            }
                            .listRowSeparator(.hidden, edges: .top)
                            sectionNote(for: category)
                            ForEach(category.cleanableItems) { item in
                                CleanupRow(item: item, isOn: Binding(
                                    get: { model.isSelected(item) },
                                    set: { model.setSelected(item, $0) }))
                            }
                            if !category.blockedItems.isEmpty {
                                Label(
                                    "\(Format.count(category.blockedItems.count, "folder")) macOS keeps private "
                                        + "\(category.blockedItems.count == 1 ? "is" : "are") left alone.",
                                    systemImage: "lock")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 8)
            }
        }
    }

    private func emptyMessage(for scan: CleanupScan) -> String {
        let blocked = scan.categories.reduce(0) { $0 + $1.blockedItems.count }
        if blocked > 0 {
            return "Your caches and logs are already empty, apart from "
                + "\(Format.count(blocked, "folder")) macOS keeps private."
        }
        return "Your caches and logs are already empty."
    }

    @ViewBuilder
    private func sectionNote(for category: CleanupCategoryScan) -> some View {
        if let refusal = category.refusal {
            Label(refusal, systemImage: "lock")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else if !category.isPresent {
            Text("\(state.displayPath(category.category.root)) doesn't exist on this Mac.")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else if category.cleanableItems.isEmpty {
            Text("Nothing to clear here.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func header(for category: CleanupCategoryScan) -> some View {
        HStack(alignment: .center, spacing: 8) {
            // One switch for the whole category. It shows a dash when only some
            // of the items are ticked.
            Toggle(sources: category.cleanableItems.map { item in
                Binding(get: { model.isSelected(item) }, set: { model.setSelected(item, $0) })
            }, isOn: \.self) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(category.category.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(category.category.summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 2)
            }
            .toggleStyle(.checkbox)
            .disabled(category.cleanableItems.isEmpty)
            .help("Tick or untick everything in \(category.category.title)")

            Spacer(minLength: 12)

            if category.totalBytes > 0 {
                Text("\(Format.bytes(model.selectedBytes(in: category))) of \(Format.bytes(category.totalBytes))")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var reviewBar: some View {
        ActionBar {
            let count = model.selectedItems.count
            Text(count == 0
                ? "Nothing ticked"
                : "\(Format.bytes(model.selectedBytes)) in \(Format.count(count, "item")) ticked")
                .foregroundStyle(.secondary)
        } trailing: {
            Button("Scan Again") { model.startScan() }
            Button("Clear…") { confirming = true }
                .buttonStyle(.borderedProminent)
                .disabled(model.selectedItems.isEmpty)
        }
    }

    // MARK: Done

    @ViewBuilder
    private var done: some View {
        if let report = model.report {
            ResultPage(
                symbol: report.freedBytes > 0 ? "checkmark.circle.fill" : "exclamationmark.circle",
                tint: report.freedBytes > 0 ? .green : .orange,
                title: report.freedBytes > 0 ? "Freed \(Format.bytes(report.freedBytes))" : "Nothing was freed",
                message: doneMessage(for: report)
            ) {
                if !report.partial.isEmpty {
                    IssueList(
                        title: "Partly cleared (some files were in use)",
                        lines: report.partial.map { outcome in
                            "\(outcome.item.name): \(outcome.problems.first ?? "some files couldn't be removed")"
                        })
                }
                if !report.refused.isEmpty {
                    IssueList(
                        title: "Left alone",
                        lines: report.refused.map { "\($0.item.name): \($0.refusal ?? "not allowed")" })
                }
            } actions: {
                Button("Scan Again") { model.startScan() }
                Button("Done") { model.reset() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func doneMessage(for report: CleanupReport) -> String {
        var parts = ["\(Format.count(report.cleaned.count, "item")) cleared."]
        if report.wasCancelled {
            parts.append("You stopped it before it finished.")
        }
        return parts.joined(separator: " ")
    }
}

private struct CleanupRow: View {
    let item: CleanupItem
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 8) {
                Image(systemName: item.isDirectory ? "folder" : "doc")
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if item.inUse {
                    Badge(text: "App is open", tint: .orange)
                        .help("This belongs to an app that is running. Quit the app to clear it completely.")
                }
                Spacer(minLength: 8)
                if let changed = item.lastChanged {
                    Text(changed, format: .relative(presentation: .named))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                SizeText(bytes: item.bytes)
            }
            .padding(.leading, 2)
        }
        .toggleStyle(.checkbox)
    }
}
