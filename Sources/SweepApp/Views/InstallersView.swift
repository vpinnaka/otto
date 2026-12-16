import SwiftUI
import SweepCore

/// Installers: find disk images, zips and packages whose app is already installed,
/// tick the ones that should go, move them to the Trash.
struct InstallersView: View {
    let state: AppState
    @ObservedObject private var model: InstallersModel
    @ViewState private var confirming = false

    init(state: AppState) {
        self.state = state
        self.model = state.installers
    }

    var body: some View {
        ToolPage(
            title: "Installers",
            subtitle: "Finds disk images, zip files, packages and leftover app copies in Downloads and on the "
                + "Desktop whose app is already installed. The ones you tick move to the Trash; the apps stay."
        ) {
            switch model.phase {
            case .idle:
                idle
            case .scanning:
                BusyPanel(title: "Looking inside installers…", detail: model.activity, cancel: model.cancel)
            case .review:
                review
            case .removing:
                BusyPanel(title: "Moving to the Trash…", progress: model.progress, cancel: model.cancel)
            case .done:
                done
            }
        } bar: {
            if model.phase == .review, let scan = model.scan, !scan.removable.isEmpty {
                reviewBar
            }
        }
        .confirmationDialog(
            "Move \(Format.count(model.selectedItems.count, "installer")) to the Trash?",
            isPresented: $confirming
        ) {
            Button("Move to Trash", role: .destructive) { model.removeSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The apps themselves stay installed. You can put an installer back from the Trash. "
                + "The \(Format.bytes(model.selectedBytes)) is freed when you empty the Trash yourself; "
                + "\(Brand.name) never empties it.")
        }
    }

    // MARK: Idle

    private var idle: some View {
        Hero(
            symbol: "shippingbox",
            title: "Find installers you no longer need",
            message: "\(Brand.name) looks inside each one to see which app it holds, then checks that the same version "
                + "or a newer one is in your Applications folder. Disk images are opened read-only and closed "
                + "again; nothing is run or installed. Anything \(Brand.name) can't be sure about is kept."
        ) {
            Button("Look for Installers") { model.startScan() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            AutomationNote(task: .installers, state: state)
        }
    }

    // MARK: Review

    @ViewBuilder
    private var review: some View {
        if let scan = model.scan {
            if scan.items.isEmpty {
                Hero(
                    symbol: "checkmark.circle",
                    title: "No installers found",
                    message: "There are no disk images, zip files with an app inside, packages or app copies "
                        + "in \(searchedText(scan)).",
                    tint: .green
                ) {
                    Button("Look Again") { model.startScan() }
                }
            } else {
                List {
                    Section {
                        Group {
                            sectionHeader(
                                "No longer needed",
                                detail: scan.removable.isEmpty
                                    ? ""
                                    : "\(Format.count(scan.removable.count, "item")), "
                                        + Format.bytes(scan.removableBytes))
                        }
                        .listRowSeparator(.hidden, edges: .top)
                        if scan.removable.isEmpty {
                            Text("Nothing here has done its job yet. Everything \(Brand.name) found is listed below "
                                + "with the reason it is being kept.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(scan.removable) { item in
                            InstallerRow(
                                item: item,
                                location: state.displayPath(item.url.deletingLastPathComponent()),
                                isOn: Binding(
                                    get: { model.isSelected(item) },
                                    set: { model.setSelected(item, $0) }),
                                reveal: { model.showInFinder(item) })
                        }
                    }

                    if !scan.kept.isEmpty {
                        Section {
                            Group {
                                sectionHeader("Kept", detail: Format.count(scan.kept.count, "item"))
                            }
                            .listRowSeparator(.hidden, edges: .top)
                            ForEach(scan.kept) { item in
                                InstallerRow(
                                    item: item,
                                    location: state.displayPath(item.url.deletingLastPathComponent()),
                                    isOn: .constant(false),
                                    reveal: { model.showInFinder(item) })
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

    private func searchedText(_ scan: InstallerScan) -> String {
        let names = scan.searched.map(state.displayPath)
        return names.isEmpty ? "Downloads or on the Desktop" : names.formatted(.list(type: .or))
    }

    private func sectionHeader(_ title: String, detail: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            Text(detail)
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private var reviewBar: some View {
        ActionBar {
            let count = model.selectedItems.count
            Text(count == 0
                ? "Nothing ticked"
                : "\(Format.count(count, "installer")) ticked, \(Format.bytes(model.selectedBytes))")
                .foregroundStyle(.secondary)
        } trailing: {
            Button("Look Again") { model.startScan() }
            Button("Move to Trash…") { confirming = true }
                .buttonStyle(.borderedProminent)
                .disabled(model.selectedItems.isEmpty)
        }
    }

    // MARK: Done

    @ViewBuilder
    private var done: some View {
        if let report = model.report {
            ResultPage(
                symbol: report.removed.isEmpty ? "exclamationmark.circle" : "checkmark.circle.fill",
                tint: report.removed.isEmpty ? .orange : .green,
                title: report.removed.isEmpty
                    ? "Nothing was moved"
                    : "Moved \(Format.count(report.removed.count, "installer")) to the Trash",
                message: report.removed.isEmpty
                    ? "Every ticked installer was left where it is."
                    : "\(Format.bytes(report.bytesMovedToTrash)) will be freed when you empty the Trash. "
                        + "Until then you can put any of them back."
            ) {
                if !report.skipped.isEmpty {
                    IssueList(
                        title: "Left where they are",
                        lines: report.skipped.map { "\($0.item.url.lastPathComponent): \($0.reason)" })
                }
            } actions: {
                Button("Look Again") { model.startScan() }
                Button("Done") { model.reset() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

private struct InstallerRow: View {
    let item: InstallerItem
    let location: String
    @Binding var isOn: Bool
    let reveal: () -> Void

    private var symbol: String {
        switch item.kind {
        case .diskImage: "externaldrive"
        case .archive: "doc.zipper"
        case .package: "shippingbox"
        case .appCopy: "app"
        }
    }

    /// macOS remembers installing the package, but Otto couldn't find what it installed.
    private var needsALook: Bool { item.isRemovable && !item.isConfirmedByApp }

    var body: some View {
        HStack(spacing: 8) {
            if item.isRemovable {
                Toggle("Move \(item.url.lastPathComponent) to the Trash", isOn: $isOn)
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .help("Tick to move this to the Trash")
            } else {
                // Nothing to tick here. The invisible box keeps pictures and
                // names on one line with the rows that have one.
                Toggle("", isOn: .constant(false))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .hidden()
                    .accessibilityHidden(true)
            }
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(item.url.lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if needsALook {
                        Badge(text: "Your call", tint: .orange)
                            .help("macOS has a record of this package being installed, but \(Brand.name) can't see "
                                + "what it installed, so it isn't ticked for you.")
                    }
                }
                Text(item.isRemovable
                    ? "\(item.explanation) · \(location)"
                    : "Kept because \(item.explanation) · \(location)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    // One line, so every row is the same height. The whole of
                    // it is in the tooltip.
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.isRemovable
                        ? "\(item.explanation) · \(location)"
                        : "Kept because \(item.explanation) · \(location)")
            }
            .padding(.leading, 2)
            .contentShape(Rectangle())
            .onTapGesture {
                if item.isRemovable { isOn.toggle() }
            }

            Spacer(minLength: 8)
            Text(item.kind.title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            SizeText(bytes: item.size)

            Button(action: reveal) {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("Show in Finder")
            .accessibilityLabel("Show \(item.url.lastPathComponent) in Finder")
        }
        .contextMenu {
            Button("Show in Finder", action: reveal)
        }
    }
}
