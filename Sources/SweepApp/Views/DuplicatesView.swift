import SwiftUI
import SweepCore

/// Duplicates: choose folders, find identical files, tick the extra copies, move them to the Trash.
struct DuplicatesView: View {
    let state: AppState
    @ObservedObject private var model: DuplicatesModel
    @ObservedObject private var settings: SettingsBox
    @ViewState private var confirming = false

    init(state: AppState) {
        self.state = state
        self.model = state.duplicates
        self.settings = state.settings
    }

    private static let sizeChoices: [(label: String, bytes: Int64)] = [
        ("1 KB", 1024), ("100 KB", 102_400), ("1 MB", 1_048_576), ("10 MB", 10_485_760), ("100 MB", 104_857_600),
    ]

    var body: some View {
        ToolPage(
            title: "Duplicates",
            subtitle: "Finds files with exactly the same contents, whatever they're called. "
                + "One copy of each always stays; the copies you tick move to the Trash."
        ) {
            switch model.phase {
            case .idle:
                setup
            case .scanning:
                BusyPanel(
                    title: "Looking for duplicates…", detail: model.activity,
                    progress: model.progress, cancel: model.cancel)
            case .review:
                review
            case .removing:
                BusyPanel(
                    title: "Moving to the Trash…", progress: model.progress, cancel: model.cancel)
            case .done:
                done
            }
        } bar: {
            switch model.phase {
            case .idle:
                setupBar
            case .review:
                if let result = model.result, !result.groups.isEmpty {
                    reviewBar
                }
            default:
                EmptyView()
            }
        }
        .confirmationDialog(
            "Move \(Format.count(model.selectedFiles.count, "duplicate file")) to the Trash?",
            isPresented: $confirming
        ) {
            Button("Move to Trash", role: .destructive) { model.removeSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("One copy of each file stays where it is. You can put the others back from the Trash. "
                + "The \(Format.bytes(model.selectedBytes)) is freed when you empty the Trash yourself; "
                + "\(Brand.name) never empties it.")
        }
    }

    // MARK: Setup

    private var setup: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Folders to check")
                        .font(.headline)

                    VStack(spacing: 0) {
                        if model.folders.isEmpty {
                            Text("No folders yet. Add one below.")
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                        }
                        ForEach(Array(model.folders.enumerated()), id: \.element.path) { index, folder in
                            if index > 0 { Divider() }
                            HStack(spacing: 8) {
                                Image(systemName: "folder")
                                    .foregroundStyle(.tint)
                                    .accessibilityHidden(true)
                                Text(state.displayPath(folder))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Button {
                                    model.remove(folder)
                                } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.borderless)
                                .help("Stop checking this folder")
                                .accessibilityLabel("Remove \(folder.lastPathComponent)")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                        }
                    }
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))

                    HStack(spacing: 8) {
                        Button("Add Folder…") { model.addFolders() }
                        ForEach(model.suggestedFolders, id: \.self) { name in
                            Button {
                                model.addStandardFolder(name)
                            } label: {
                                Label(name, systemImage: "plus")
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Options")
                        .font(.headline)
                    Picker("Ignore files smaller than", selection: $settings.value.duplicateMinimumSize) {
                        ForEach(Self.sizeChoices, id: \.bytes) { choice in
                            Text(choice.label).tag(choice.bytes)
                        }
                    }
                    .fixedSize()
                    Toggle("Skip developer folders (node_modules, .git, build output)",
                           isOn: $settings.value.duplicatesSkipDeveloperFolders)
                    Toggle("Include hidden files", isOn: $settings.value.duplicatesIncludeHidden)
                }

                if let message = model.errorMessage {
                    Notice(kind: .warning, text: message)
                }

                Notice(kind: .info, text: "Checking only reads your files. Apps, photo libraries and other "
                    + "packages are skipped, and so are files kept only in iCloud.")
                AutomationNote(task: .duplicates, state: state)
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var setupBar: some View {
        ActionBar {
            Text(model.folders.isEmpty
                ? "Add a folder to begin"
                : "\(Format.count(model.folders.count, "folder")) to check")
                .foregroundStyle(.secondary)
        } trailing: {
            Button("Find Duplicates") { model.startScan() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(model.folders.isEmpty)
        }
    }

    // MARK: Review

    @ViewBuilder
    private var review: some View {
        if let result = model.result {
            if result.groups.isEmpty {
                Hero(
                    symbol: "checkmark.circle",
                    title: "No duplicates found",
                    message: "Checked \(Format.count(result.stats.filesExamined, "file")) in "
                        + "\(Format.count(result.roots.count, "folder")).\(skippedSummary(result.stats))",
                    tint: .green
                ) {
                    Button("Change Folders") { model.reset() }
                }
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Format.count(result.duplicateCount, "extra copy", "extra copies")) "
                                + "in \(Format.count(result.groups.count, "set"))")
                                .font(.headline)
                            Text("Up to \(Format.bytes(result.reclaimableBytes)) could be freed. "
                                + "Ticked copies go to the Trash.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Menu("Tick") {
                            Button("All but the oldest copy") { model.select(keeping: .oldest) }
                            Button("All but the newest copy") { model.select(keeping: .newest) }
                            Button("All but the copy with the shortest path") { model.select(keeping: .shortestPath) }
                            Divider()
                            Button("Nothing") { model.clearSelection() }
                        }
                        .fixedSize()
                        .help("Choose which copy to keep in every group")
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)

                    if let message = model.errorMessage {
                        Notice(kind: .warning, text: message)
                            .padding(.horizontal, 24)
                            .padding(.bottom, 8)
                    }
                    Divider()

                    List {
                        ForEach(result.groups) { group in
                            Section {
                                Group {
                                    HStack(spacing: 8) {
                                        Text(group.files.first?.url.lastPathComponent ?? "")
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer(minLength: 8)
                                        Text("\(group.files.count) copies, \(Format.bytes(group.size)) each")
                                            .font(.callout)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.vertical, 4)
                                }
                                .listRowSeparator(.hidden, edges: .top)
                                ForEach(group.files) { file in
                                    DuplicateRow(
                                        file: file,
                                        location: state.displayPath(file.url.deletingLastPathComponent()),
                                        isOn: Binding(
                                            get: { model.isSelected(file) },
                                            set: { model.setSelected(file, in: group, $0) }),
                                        canTick: model.canSelect(file, in: group),
                                        reveal: { model.showInFinder(file) })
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
    }

    private func skippedSummary(_ stats: DuplicateScanStats) -> String {
        var parts: [String] = []
        if stats.skippedCloudOnly > 0 { parts.append("\(stats.skippedCloudOnly) kept only in iCloud") }
        if stats.skippedUnreadable > 0 { parts.append("\(stats.skippedUnreadable) that couldn't be read") }
        return parts.isEmpty ? "" : " Skipped " + parts.joined(separator: " and ") + "."
    }

    private var reviewBar: some View {
        ActionBar {
            let count = model.selectedFiles.count
            Text(count == 0
                ? "Nothing ticked"
                : "\(Format.count(count, "file")) ticked, \(Format.bytes(model.selectedBytes))")
                .foregroundStyle(.secondary)
        } trailing: {
            Button("Change Folders") { model.reset() }
            Button("Move to Trash…") { confirming = true }
                .buttonStyle(.borderedProminent)
                .disabled(model.selectedFiles.isEmpty)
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
                    : "Moved \(Format.count(report.removed.count, "file")) to the Trash",
                message: report.removed.isEmpty
                    ? "Every ticked file was left where it is."
                    : "\(Format.bytes(report.bytesMovedToTrash)) will be freed when you empty the Trash. "
                        + "Until then you can put any of them back."
            ) {
                if !report.skipped.isEmpty {
                    IssueList(
                        title: "Left where they are",
                        lines: report.skipped.map { "\($0.file.url.lastPathComponent): \($0.reason)" })
                }
            } actions: {
                Button("Check Again") { model.startScan() }
                Button("Done") { model.reset() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

private struct DuplicateRow: View {
    let file: DuplicateFile
    let location: String
    @Binding var isOn: Bool
    let canTick: Bool
    let reveal: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            // The checkbox is separate from the name so that the copy being kept,
            // whose box can't be ticked, still reads at full strength.
            Toggle("Move \(file.url.lastPathComponent) to the Trash", isOn: $isOn)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(!canTick)
                .help(canTick
                    ? "Tick to move this copy to the Trash"
                    : "This is the last copy left in its group, so it stays")

            VStack(alignment: .leading, spacing: 1) {
                Text(file.url.lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(location)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            .padding(.leading, 2)
            .contentShape(Rectangle())
            .onTapGesture {
                if canTick { isOn.toggle() }
            }

            Spacer(minLength: 8)

            if !isOn {
                Badge(text: "Keeping", tint: .green)
            }
            Text(file.age.formatted(date: .abbreviated, time: .omitted))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 92, alignment: .trailing)

            Button(action: reveal) {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("Show in Finder")
            .accessibilityLabel("Show \(file.url.lastPathComponent) in Finder")
        }
        .contextMenu {
            Button("Show in Finder", action: reveal)
        }
    }
}
