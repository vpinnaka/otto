import SwiftUI
import SweepCore

/// "Ask Otto": the conversation, the commands it understands as buttons, and the
/// box to type in.
///
/// An exact command is answered by rule and opens its review at once. Anything
/// else may be passed to Apple's on-device model for a hint at which screen was
/// meant; when the model isn't there, the commands work all the same.
struct DemoChat: View {
    @ObservedObject var store: DemoStore
    let metrics: DemoMetrics

    static let samples: [(text: String, symbol: String)] = [
        ("Quit Chrome and Slack", "waveform.path.ecg"),
        ("Sort Downloads", "folder"),
        ("Clear caches", "sparkles"),
        ("Find duplicates", "square.on.square"),
        ("Show schedules", "calendar"),
        ("Undo", "arrow.uturn.backward"),
    ]

    private static let bottom = "bottom"

    var body: some View {
        let session = store.session
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: metrics.spacing) {
                        // The commands and the note about them belong to the
                        // empty conversation. Once it has begun they would
                        // take half the panel from it.
                        if session.messages.isEmpty {
                            welcome
                            chips
                            DemoNote(
                                metrics: metrics,
                                text: "You review every change first, and nothing on this Mac changes.",
                                symbol: "bubble.left")
                        } else {
                            ForEach(session.messages) { message in
                                exchange(message)
                            }
                        }
                        Color.clear
                            .frame(height: 1)
                            .id(Self.bottom)
                    }
                    .padding(.horizontal, metrics.gutter)
                    .padding(.top, metrics.compact ? 12 : 6)
                    .padding(.bottom, 8)
                    // On the same left line as every other screen.
                    .frame(maxWidth: metrics.compact ? .infinity : 760, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onAppear { proxy.scrollTo(Self.bottom, anchor: .bottom) }
                .onChange(of: session.messages) { proxy.scrollTo(Self.bottom, anchor: .bottom) }
            }
            .frame(height: metrics.compact ? 320 : nil)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    DemoComposer(store: store, metrics: metrics, focusOnAppear: true)
                    if !session.messages.isEmpty {
                        Button {
                            store.act { $0.clearConversation() }
                        } label: {
                            Image(systemName: "square.and.pencil")
                                .font(.system(size: metrics.compact ? 13 : 15))
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(DemoTheme.sub)
                        .help("New conversation")
                        .accessibilityLabel("New conversation")
                    }
                }
                modelLine
            }
            .padding(.horizontal, metrics.gutter)
            .padding(.top, 10)
            .padding(.bottom, metrics.compact ? 12 : 18)
            .frame(maxWidth: metrics.compact ? .infinity : 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { store.refreshModelStatus() }
    }

    // MARK: Before anything is asked

    @ViewBuilder
    private var welcome: some View {
        if metrics.compact {
            DemoSummary(
                metrics: metrics, title: "What can I do for you?",
                text: "Try a cleanup command or ask how much space you can free.")
        } else {
            VStack(spacing: 6) {
                GhostView(size: 118)
                Text("What can I do for you?")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(DemoTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Choose a suggestion or type a cleanup request.")
                    .font(.system(size: 15))
                    .foregroundStyle(DemoTheme.sub)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
        }
    }

    /// The commands, as buttons. A button sends exactly the words on it, so it
    /// never depends on a model.
    private var chips: some View {
        // Each button is as wide as its words, and a row wraps when it is full.
        FlowLayout(spacing: 8, centered: !metrics.compact) {
            ForEach(Self.samples, id: \.text) { sample in
                Button {
                    store.ask(sample.text)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: sample.symbol)
                            .frame(width: 16)
                            .accessibilityHidden(true)
                        Text(sample.text)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .font(.system(size: metrics.compact ? 12 : 14, weight: .medium))
                    .foregroundStyle(DemoTheme.accent)
                    .padding(.horizontal, metrics.compact ? 10 : 12)
                    .frame(minHeight: metrics.compact ? 32 : 38, alignment: .leading)
                    .background(DemoTheme.row, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(DemoTheme.line, lineWidth: 1)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Whether the on-device model can be asked. Shown so that "it didn't
    /// understand" never leaves someone wondering what else to try.
    @ViewBuilder
    private var modelLine: some View {
        switch store.model {
        case .unchecked:
            EmptyView()
        case .unavailable(let problem):
            // The sentence has the width; the button keeps its own.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(problem) Typed commands still work.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Check Again") { store.refreshModelStatus() }
                    .buttonStyle(.link)
                    .fixedSize()
            }
            .font(metrics.note)
            .foregroundStyle(DemoTheme.sub)
        case .available:
            DemoNote(
                metrics: metrics,
                text: "For other wording, Apple’s on-device model suggests which screen to open. "
                    + "It can’t select or run anything.",
                symbol: "cpu")
        }
    }

    // MARK: A question and its answer

    private func exchange(_ message: DemoMessage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message.question)
                .font(.system(size: metrics.compact ? 13 : 15))
                .foregroundStyle(DemoTheme.ink)
                .padding(.horizontal, 13)
                .padding(.vertical, 9)
                .background(DemoTheme.soft, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing)
                // Plain text on purpose. Selectable text is drawn by an AppKit view,
                // and asking that view for its accessibility label sent SwiftUI
                // into endless recursion (a crash with VoiceOver or any other
                // accessibility client).
                .accessibilityLabel("You asked: \(message.question)")

            HStack(alignment: .top, spacing: 8) {
                GhostView(size: metrics.compact ? 26 : 34)
                VStack(alignment: .leading, spacing: 8) {
                    if message.status == .pending {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Thinking…")
                                .foregroundStyle(DemoTheme.sub)
                            Button("Cancel") { store.stopThinking() }
                                .buttonStyle(.link)
                        }
                        .font(.system(size: metrics.compact ? 13 : 15))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        .background(DemoTheme.row, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    } else {
                        Text(message.answer)
                            .font(.system(size: metrics.compact ? 13 : 15))
                            .foregroundStyle(DemoTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 9)
                            .background(DemoTheme.row, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    }
                    if message.origin == .onDeviceModel {
                        Label("Suggested by Apple’s on-device model", systemImage: "cpu")
                            .font(metrics.note)
                            .foregroundStyle(DemoTheme.sub)
                    }
                    HStack(spacing: 10) {
                        if let action = message.action {
                            Button(action.title) { store.act { $0.perform(action) } }
                                .buttonStyle(.borderedProminent)
                                .tint(DemoTheme.primary)
                        }
                        if message.canRetry {
                            Button("Try Again") { store.retry(message) }
                                .buttonStyle(.bordered)
                        }
                    }
                }
                Spacer(minLength: metrics.compact ? 12 : 60)
            }
        }
    }
}
