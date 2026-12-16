import SwiftUI
import SweepCore

/// SwiftUI's `State` property wrapper under another name.
///
/// In the macOS 27 SDK, writing `@State` expands a macro whose compiler plug-in
/// ships only with the full Xcode app. Going through this alias uses the plain
/// property wrapper instead, so Otto also builds with just the Command Line Tools.
typealias ViewState<Value> = SwiftUI.State<Value>

/// The frame every tool shares: a heading, the working area, and a bar of actions.
struct ToolPage<Content: View, Bar: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let content: () -> Content
    @ViewBuilder let bar: () -> Bar

    var body: some View {
        // The same heading, edges and background as the overview and the
        // reviews, so every page of the window reads as one app.
        let metrics = DemoMetrics(compact: false)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(metrics.heading)
                    .foregroundStyle(DemoTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(metrics.body)
                    .foregroundStyle(DemoTheme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, metrics.gutter)
            .padding(.top, 16)
            .padding(.bottom, 14)

            Divider()
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            bar()
        }
        .background(DemoTheme.canvas)
    }
}

/// The strip along the bottom of a page: a summary on the left, buttons on the right.
struct ActionBar<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                leading()
                Spacer(minLength: 12)
                trailing()
            }
            .padding(.horizontal, DemoMetrics(compact: false).gutter)
            .padding(.vertical, 12)
        }
        .background(.bar)
    }
}

/// A centred symbol, headline and explanation, with buttons underneath.
struct Hero<Actions: View>: View {
    let symbol: String
    let title: String
    let message: String
    var tint: Color = .accentColor
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 42))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tint)
                .frame(height: 54)
                .accessibilityHidden(true)
            Text(title)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
                .fixedSize(horizontal: false, vertical: true)
            actions()
                .padding(.top, 6)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shown while a scan or a change is under way.
struct BusyPanel: View {
    let title: String
    var detail: String = ""
    /// `nil` shows a spinner; a value from 0 to 1 shows a bar.
    var progress: Double? = nil
    var cancel: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            if let progress {
                ProgressView(value: min(max(progress, 0), 1))
                    .frame(width: 260)
            } else {
                ProgressView()
                    .controlSize(.large)
            }
            Text(title)
                .font(.headline)
            Text(detail.isEmpty ? " " : detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 420)
            if let cancel {
                Button("Stop", action: cancel)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A small colored label, such as "App is open" or "New folder".
struct Badge: View {
    let text: String
    var tint: Color = .secondary

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.16), in: Capsule())
            .foregroundStyle(tint)
            .fixedSize()
    }
}

/// A file size, right-aligned in a fixed column so rows line up.
struct SizeText: View {
    let bytes: Int64
    var width: CGFloat = 78

    var body: some View {
        Text(Format.bytes(bytes))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .frame(width: width, alignment: .trailing)
    }
}

/// A one-line note with a symbol in front, for warnings and explanations.
struct Notice: View {
    enum Kind { case info, warning, success }

    let kind: Kind
    let text: String

    private var symbol: String {
        switch kind {
        case .info: "info.circle"
        case .warning: "exclamationmark.triangle.fill"
        case .success: "checkmark.circle.fill"
        }
    }

    private var tint: Color {
        switch kind {
        case .info: .secondary
        case .warning: .orange
        case .success: .green
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A titled list of things that went differently from plan, cut off after a few lines.
struct IssueList: View {
    let title: String
    let lines: [String]
    var limit = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            ForEach(Array(lines.prefix(limit).enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            if lines.count > limit {
                Text("…and \(lines.count - limit) more")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: 460, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// The result of a finished job: a tick, what happened, any exceptions, and what to do next.
struct ResultPage<Details: View, Actions: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let message: String
    @ViewBuilder let details: () -> Details
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 42))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(tint)
                    .frame(height: 54)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                    .fixedSize(horizontal: false, vertical: true)
                details()
                HStack(spacing: 10) {
                    actions()
                }
                .padding(.top, 6)
            }
            .padding(28)
            .frame(maxWidth: .infinity)
        }
    }
}

/// Shown on a tool's own page while Otto also does that job by itself, so the
/// page never suggests that nothing happens without a click when something does.
struct AutomationNote: View {
    let task: AutomationTask
    let state: AppState
    @ObservedObject private var settings: SettingsBox
    @ObservedObject private var automation: AutomationModel

    init(task: AutomationTask, state: AppState) {
        self.task = task
        self.state = state
        self.settings = state.settings
        self.automation = state.automation
    }

    private var text: String {
        if let next = automation.nextRun(of: task) {
            return "\(Brand.name) also does this on its own. Next run \(AutomationModel.when(next, now: automation.now))."
        }
        return "This is switched on under Automation, but no schedule runs it yet."
    }

    var body: some View {
        if settings.value.automation.isEnabled(task) {
            HStack(spacing: 6) {
                Image(systemName: Tool.automation.symbol)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(text)
                    .foregroundStyle(.secondary)
                Button("Change…") { state.open(.automation) }
                    .buttonStyle(.link)
            }
            .font(.callout)
        }
    }
}

extension FileKind {
    /// The symbol shown next to files of this kind.
    var symbol: String {
        switch self {
        case .images: "photo"
        case .videos: "film"
        case .audio: "music.note"
        case .documents: "doc.text"
        case .spreadsheets: "tablecells"
        case .presentations: "rectangle.on.rectangle"
        case .archives: "archivebox"
        case .installers: "shippingbox"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .models: "cube"
        case .other: "doc"
        }
    }
}
