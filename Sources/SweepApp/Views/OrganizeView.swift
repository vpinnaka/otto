import SwiftUI
import SweepCore

/// Organize: pick a folder, preview where each file would go, move, and undo if wanted.
struct OrganizeView: View {
    let state: AppState
    @ObservedObject private var model: OrganizeModel
    @ObservedObject private var settings: SettingsBox

    init(state: AppState) {
        self.state = state
        self.model = state.organize
        self.settings = state.settings
    }

    private var folderName: String { model.folder.lastPathComponent }

    var body: some View {
        ToolPage(
            title: "Organize",
            subtitle: "Sorts the loose files in a folder into subfolders such as Images and Documents. "
                + "Files are only moved, never deleted or overwritten, and every run can be undone."
        ) {
            VStack(spacing: 0) {
                controls
                Divider()
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } bar: {
            if model.phase == .preview, let plan = model.plan, !plan.isEmpty {
                previewBar(plan)
            }
        }
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 14) {
            Menu {
                ForEach(model.folders, id: \.path) { folder in
                    Button {
                        model.select(folder)
                    } label: {
                        if folder.path == model.folder.path {
                            Label(state.displayPath(folder), systemImage: "checkmark")
                        } else {
                            Text(state.displayPath(folder))
                        }
                    }
                }
                Divider()
                Button("Choose Folder…") { model.chooseFolder() }
            } label: {
                Label(state.displayPath(model.folder), systemImage: "folder")
            }
            .fixedSize()
            .help("The folder to organize")

            Picker("Arrange", selection: $settings.value.organizeLayout) {
                ForEach(OrganizeLayout.allCases, id: \.self) { layout in
                    Text(layout.title).tag(layout)
                }
            }
            .fixedSize()

            Toggle("Move unrecognized files into “Other”", isOn: $settings.value.moveUnrecognized)
                .toggleStyle(.checkbox)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .disabled(model.isBusy)
        .onChange(of: settings.value.organizeLayout) { model.optionsChanged() }
        .onChange(of: settings.value.moveUnrecognized) { model.optionsChanged() }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle:
            idle
        case .planning:
            BusyPanel(title: "Looking through \(folderName)…")
        case .preview:
            if let plan = model.plan {
                if plan.isEmpty {
                    nothingToMove(plan)
                } else {
                    previewList(plan)
                }
            }
        case .moving:
            BusyPanel(title: "Moving files…", progress: model.progress)
        case .done:
            if let report = model.report {
                moved(report)
            } else if let undo = model.undoReport {
                undone(undo)
            }
        }
    }

    private var idle: some View {
        Hero(
            symbol: "folder.badge.gearshape",
            title: "Tidy up \(folderName)",
            message: "\(Brand.name) shows you where every file would go before anything moves. "
                + "Folders, apps, hidden files and downloads still in progress stay where they are."
        ) {
            VStack(spacing: 12) {
                Button("Preview") { model.preview() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)

                if let message = model.errorMessage {
                    Notice(kind: .warning, text: message)
                        .frame(maxWidth: 460)
                }
                if model.folder.path == state.environment.folder("Downloads").path {
                    AutomationNote(task: .organize, state: state)
                }
                if let record = model.undoable {
                    HStack(spacing: 6) {
                        Text("Last organized \(record.date.formatted(date: .abbreviated, time: .shortened)): "
                            + "\(Format.count(record.moves.count, "file")) moved.")
                            .foregroundStyle(.secondary)
                        Button("Undo") { model.undoLast() }
                            .buttonStyle(.link)
                    }
                    .font(.callout)
                }
            }
        }
    }

    private func nothingToMove(_ plan: OrganizePlan) -> some View {
        Hero(
            symbol: "checkmark.circle",
            title: "\(folderName) is already tidy",
            message: plan.leftAlone.isEmpty
                ? "There are no loose files to sort."
                : "There are no loose files to sort. \(leftAloneSummary(plan))",
            tint: .green
        ) {
            Button("Done") { model.reset() }
        }
    }

    private func leftAloneSummary(_ plan: OrganizePlan) -> String {
        let counts = Dictionary(grouping: plan.leftAlone, by: \.reason)
        let parts = LeftAlone.Reason.allCases.compactMap { reason -> String? in
            guard let items = counts[reason], !items.isEmpty else { return nil }
            return "\(items.count) \(reason.explanation.lowercased())"
        }
        return "Staying put: " + parts.joined(separator: ", ") + "."
    }

    // MARK: Preview

    private func previewList(_ plan: OrganizePlan) -> some View {
        let newFolders = Set(plan.newFolders.map(\.path))
        let leftAlone = Dictionary(grouping: plan.leftAlone, by: \.reason)

        return List {
            ForEach(plan.movesByFolder, id: \.folder) { entry in
                Section {
                    Group {
                        HStack(spacing: 8) {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(.tint)
                                .accessibilityHidden(true)
                            Text(relativePath(of: entry.folder, in: plan.root))
                                .font(.headline)
                                .foregroundStyle(.primary)
                            if newFolders.contains(entry.folder.path) {
                                Badge(text: "New folder", tint: .green)
                            }
                            Spacer()
                            Text(Format.count(entry.moves.count, "file"))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowSeparator(.hidden, edges: .top)
                    ForEach(entry.moves) { move in
                        MoveRow(move: move)
                    }
                }
            }

            if !plan.leftAlone.isEmpty {
                Section {
                    Group {
                        Text("Staying where they are")
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .padding(.vertical, 4)
                    }
                    .listRowSeparator(.hidden, edges: .top)
                    ForEach(LeftAlone.Reason.allCases, id: \.self) { reason in
                        if let items = leftAlone[reason], !items.isEmpty {
                            HStack(spacing: 8) {
                                Text(reason.explanation)
                                Text(sample(of: items))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 8)
                                Text("\(items.count)")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .padding(.horizontal, 8)
    }

    private func relativePath(of folder: URL, in root: URL) -> String {
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        return folder.path.hasPrefix(prefix) ? String(folder.path.dropFirst(prefix.count)) : folder.lastPathComponent
    }

    private func sample(of items: [LeftAlone]) -> String {
        let names = items.prefix(3).map(\.url.lastPathComponent)
        return names.joined(separator: ", ") + (items.count > 3 ? "…" : "")
    }

    private func previewBar(_ plan: OrganizePlan) -> some View {
        ActionBar {
            let folders = plan.movesByFolder.count
            Text("\(Format.count(plan.moves.count, "file")), \(Format.bytes(plan.totalBytes)), "
                + "into \(Format.count(folders, "folder"))"
                + (plan.newFolders.isEmpty ? "" : " (\(plan.newFolders.count) new)"))
                .foregroundStyle(.secondary)
        } trailing: {
            Button("Cancel") { model.reset() }
                .keyboardShortcut(.cancelAction)
            Button("Organize \(Format.count(plan.moves.count, "File"))") { model.apply() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }

    // MARK: Results

    private func moved(_ report: OrganizeReport) -> some View {
        let folders = Set(report.moved.map { $0.to.deletingLastPathComponent().path }).count
        return ResultPage(
            symbol: report.moved.isEmpty ? "exclamationmark.circle" : "checkmark.circle.fill",
            tint: report.moved.isEmpty ? .orange : .green,
            title: report.moved.isEmpty
                ? "Nothing was moved"
                : "Moved \(Format.count(report.moved.count, "file")) into \(Format.count(folders, "folder"))",
            message: report.wasCancelled
                ? "You stopped it before it finished. What did move can be undone."
                : "Nothing was deleted. Undo puts every file back where it was."
        ) {
            if !report.failed.isEmpty {
                IssueList(
                    title: "Left where they were",
                    lines: report.failed.map { "\($0.file.lastPathComponent): \($0.reason)" })
            }
        } actions: {
            if model.undoable != nil {
                Button("Undo") { model.undoLast() }
            }
            Button("Show in Finder") { model.showInFinder() }
            Button("Done") { model.reset() }
                .keyboardShortcut(.defaultAction)
        }
    }

    private func undone(_ report: UndoReport) -> some View {
        ResultPage(
            symbol: "arrow.uturn.backward.circle.fill",
            tint: .accentColor,
            title: "Put \(Format.count(report.restored.count, "file")) back",
            message: report.removedFolders.isEmpty
                ? "\(folderName) is as it was before."
                : "\(folderName) is as it was before. "
                    + "\(Format.count(report.removedFolders.count, "empty folder")) \(Brand.name) had made "
                    + "\(report.removedFolders.count == 1 ? "was" : "were") removed."
        ) {
            if !report.skipped.isEmpty {
                IssueList(
                    title: "Not put back",
                    lines: report.skipped.map { "\($0.file.lastPathComponent): \($0.reason)" })
            }
        } actions: {
            Button("Show in Finder") { model.showInFinder() }
            Button("Done") { model.reset() }
                .keyboardShortcut(.defaultAction)
        }
    }
}

private struct MoveRow: View {
    let move: PlannedMove

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: move.kind.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(move.source.lastPathComponent)
                .lineLimit(1)
                .truncationMode(.middle)
            if move.isRenamed {
                Badge(text: "Saved as \(move.destination.lastPathComponent)", tint: .orange)
                    .help("A file with this name is already there, so this one gets a number instead of replacing it.")
            }
            Spacer(minLength: 8)
            SizeText(bytes: move.size)
        }
    }
}
