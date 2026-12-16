import AppKit
import SwiftUI
import SweepCore

/// Colors and sizes for the preview, taken from the design it was handed over
/// with. Each color has a light and a dark value and follows the system setting.
enum DemoTheme {

    /// The blue of the main button on every screen (#095CDF).
    static let primary = Color(red: 9 / 255, green: 92 / 255, blue: 223 / 255)

    static let canvas = dynamic(light: rgb(0xF8F9FC), dark: rgb(0x162237))
    static let row = dynamic(light: NSColor.white.withAlphaComponent(0.8), dark: rgb(0xEDF6FF, 0.075))
    static let line = dynamic(light: rgb(0x1D3A5E, 0.125), dark: rgb(0xC1DFFF, 0.157))
    static let ink = dynamic(light: rgb(0x131D30), dark: rgb(0xF5F8FF))
    static let sub = dynamic(light: rgb(0x526076), dark: rgb(0xB9C8DD))
    /// Blue for words: darker on a light background, lighter on a dark one.
    static let accent = dynamic(light: rgb(0x095CDF), dark: rgb(0x91C3FF))
    static let soft = dynamic(light: rgb(0xE0EFFF), dark: rgb(0x1C4268))
    static let field = dynamic(light: .white, dark: rgb(0x243550))
    static let wash = dynamic(light: rgb(0x203D62, 0.043), dark: rgb(0xD1EAFF, 0.078))
    static let good = dynamic(light: rgb(0x087A46), dark: rgb(0x72E5AB))
    static let danger = dynamic(light: rgb(0xB72B37), dark: rgb(0xFF978F))

    static let tileTop = Color(nsColor: rgb(0xE7F3FF))
    static let tileBottom = Color(nsColor: rgb(0xC4E2FF))
    /// Words on the landscape picture, which is pale in both appearances.
    static let bannerInk = Color(nsColor: rgb(0x131D30))
    static let bannerSub = Color(nsColor: rgb(0x33415A))

    private static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    private static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
}

/// Sizes that differ between the window and the narrow menu bar panel.
struct DemoMetrics {
    let compact: Bool

    var gutter: CGFloat { compact ? 16 : 24 }
    var spacing: CGFloat { compact ? 12 : 16 }
    var rowHeight: CGFloat { compact ? 46 : 54 }
    var tile: CGFloat { compact ? 30 : 34 }
    // One scale for every screen. The panel uses the sizes macOS uses for
    // lists (13 for names, 11 for the line under them); the window is one step
    // up. Nothing is set smaller than 11 or heavier than semibold.
    var title: Font { .system(size: compact ? 13 : 14, weight: .medium) }
    var detail: Font { .system(size: compact ? 11 : 12) }
    var value: Font { .system(size: compact ? 12 : 13) }
    var heading: Font { .system(size: compact ? 15 : 20, weight: .semibold) }
    var section: Font { .system(size: compact ? 13 : 15, weight: .semibold) }
    var body: Font { .system(size: compact ? 12 : 13) }
    var note: Font { .system(size: compact ? 11 : 12) }
    var radius: CGFloat { compact ? 10 : 12 }
    /// The widest a list or a paragraph gets in the window, so an amount never
    /// sits far from the name it belongs to.
    var column: CGFloat { 734 }
}

// MARK: Tiles

/// The small picture at the start of a row. Made of system symbols only: the
/// sample apps are stand-ins, so no real app's icon is ever looked up.
struct DemoTile: View {
    enum Kind: Equatable {
        case task(DemoTask)
        case item(String)
        case symbol(String)
        /// A symbol in a color of its own.
        case tinted(String, Color)
        /// A real app's or file's own icon.
        case picture(NSImage)
    }

    let kind: Kind
    var size: CGFloat = 38

    var body: some View {
        if case .picture(let image) = kind {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            drawn
        }
    }

    private var drawn: some View {
        let look = Self.look(kind)
        return RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
            .fill(look.fill)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: look.symbol)
                    .font(.system(size: size * 0.5, weight: .medium))
                    .foregroundStyle(look.ink)
            }
            .accessibilityHidden(true)
    }

    private struct Look {
        let symbol: String
        let ink: Color
        let fill: AnyShapeStyle
    }

    private static func tint(_ symbol: String, _ color: Color) -> Look {
        Look(symbol: symbol, ink: color, fill: AnyShapeStyle(color.opacity(0.16)))
    }

    private static func solid(_ symbol: String, _ top: Color, _ bottom: Color) -> Look {
        Look(symbol: symbol, ink: .white,
             fill: AnyShapeStyle(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom)))
    }

    private static func look(_ kind: Kind) -> Look {
        let blue = Color(red: 0.07, green: 0.45, blue: 0.97)
        switch kind {
        case .task(.cache): return tint("sparkles", blue)
        case .task(.downloads): return tint("folder.fill", Color(red: 0.93, green: 0.6, blue: 0.05))
        case .task(.duplicates): return tint("square.on.square", Color(red: 0.89, green: 0.25, blue: 0.4))
        case .task(.apps): return tint("waveform.path.ecg", Color(red: 0.1, green: 0.62, blue: 0.36))
        case .symbol(let name): return tint(name, blue)
        case .tinted(let name, let color): return tint(name, color)
        case .picture: return tint("questionmark", blue)
        case .item(let id):
            switch id {
            case "app": return tint("square.stack.3d.up", blue)
            case "browser": return tint("globe", blue)
            case "images": return tint("photo.on.rectangle", blue)
            case "documents": return tint("doc.text", blue)
            case "installers": return tint("shippingbox", blue)
            case "surf": return solid("play.fill", Color(red: 0.15, green: 0.73, blue: 0.84), Color(red: 0, green: 0.33, blue: 0.55))
            case "hike": return solid("photo", Color(red: 0.53, green: 0.8, blue: 0.95), Color(red: 0.15, green: 0.39, blue: 0.47))
            case "itinerary": return tint("doc.text", blue)
            case "chrome": return tint("globe", Color(red: 0.86, green: 0.27, blue: 0.22))
            case "slack": return tint("number", Color(red: 0.42, green: 0.15, blue: 0.5))
            case "safari": return tint("safari", blue)
            case "pages": return solid("pencil.line", Color(red: 1, green: 0.72, blue: 0.25), Color(red: 0.93, green: 0.45, blue: 0.04))
            case "music": return solid("music.note", Color(red: 1, green: 0.44, blue: 0.49), Color(red: 0.91, green: 0.13, blue: 0.28))
            default: return tint("questionmark", blue)
            }
        }
    }
}

// MARK: Rows

/// A rounded box of rows with hairlines between them.
struct DemoGroup<Content: View>: View {
    let metrics: DemoMetrics
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            // Every row draws a line under itself; the last one is cut off here.
            .padding(.bottom, -1)
            .background(DemoTheme.row)
            .clipShape(RoundedRectangle(cornerRadius: metrics.radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: metrics.radius, style: .continuous)
                    .strokeBorder(DemoTheme.line, lineWidth: 1)
            }
    }
}

/// The inside of a row: picture, two lines of words, a figure at the end.
struct DemoRowLabel<Trailing: View>: View {
    let metrics: DemoMetrics
    var tile: DemoTile.Kind?
    let title: String
    var detail: String = ""
    var value: String = ""
    /// The detail in full, for the tooltip, when the detail is a short form.
    var hint: String = ""
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: metrics.compact ? 10 : 12) {
            if let tile { DemoTile(kind: tile, size: metrics.tile) }
            VStack(alignment: .leading, spacing: 1) {
                // A long file or app name keeps both ends, so the part that
                // tells two rows apart ("…appendix 07.pdf") stays readable.
                Text(title)
                    .font(metrics.title)
                    .foregroundStyle(DemoTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(title)
                if !detail.isEmpty {
                    // One line, cut in the middle if it must be, as Finder does
                    // with a long path. The whole of it is in the tooltip.
                    Text(detail)
                        .font(metrics.detail)
                        .foregroundStyle(DemoTheme.sub)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(hint.isEmpty ? detail : hint)
                }
            }
            // No minimum: the stack's spacing on either side already keeps the
            // label and the figure apart, and in the panel every point counts.
            Spacer(minLength: 0)
            if !value.isEmpty {
                Text(value)
                    .font(metrics.value)
                    .monospacedDigit()
                    .foregroundStyle(DemoTheme.sub)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            trailing()
        }
        .padding(.horizontal, metrics.compact ? 12 : 14)
        .frame(maxWidth: .infinity, minHeight: metrics.rowHeight, maxHeight: metrics.rowHeight, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(DemoTheme.line)
                .frame(height: 1)
                .padding(.leading, metrics.compact ? 12 : 14)
        }
    }
}

extension DemoRowLabel where Trailing == EmptyView {
    init(
        metrics: DemoMetrics, tile: DemoTile.Kind? = nil, title: String, detail: String = "", value: String = "",
        hint: String = ""
    ) {
        self.init(metrics: metrics, tile: tile, title: title, detail: detail, value: value, hint: hint) { EmptyView() }
    }
}

/// A row that goes somewhere when clicked.
struct DemoLinkRow: View {
    let metrics: DemoMetrics
    var tile: DemoTile.Kind?
    let title: String
    var detail: String = ""
    var value: String = ""
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            DemoRowLabel(metrics: metrics, tile: tile, title: title, detail: detail, value: value) {
                Image(systemName: "chevron.right")
                    .font(.system(size: metrics.compact ? 10 : 12, weight: .semibold))
                    .foregroundStyle(DemoTheme.sub.opacity(0.7))
                    .accessibilityHidden(true)
            }
            .background(hovering ? DemoTheme.wash : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A row with a tick box. A locked row can't be ticked and says why in its detail.
///
/// The box is drawn here, not by a system checkbox: a system checkbox lines up
/// with the first line of its label, which leaves it above the middle of a
/// two-line row.
struct DemoCheckRow: View {
    let metrics: DemoMetrics
    var tile: DemoTile.Kind?
    let title: String
    var detail: String = ""
    var value: String = ""
    var hint: String = ""
    let isOn: Bool
    var isLocked = false
    let toggle: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        // A locked row is not a disabled button: disabling would grey its words
        // out, and they are what says why it can't be chosen. It keeps its full
        // colours, shows a lock where the box would be, and does nothing.
        Button(action: { if !isLocked { toggle() } }) {
            HStack(spacing: 0) {
                Image(systemName: isLocked ? "lock.fill" : (isOn ? "checkmark.square.fill" : "square"))
                    .font(.system(size: isLocked ? 12 : 16, weight: .regular))
                    .foregroundStyle(isLocked ? DemoTheme.sub : (isOn ? DemoTheme.primary : DemoTheme.sub))
                    .frame(width: 18, height: 18)
                    .padding(.leading, metrics.compact ? 12 : 14)
                    .accessibilityHidden(true)
                DemoRowLabel(metrics: metrics, tile: tile, title: title, detail: detail, value: value, hint: hint)
                    .padding(.leading, -2)
            }
            .background(hovering && !isLocked ? DemoTheme.wash : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(!isLocked)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(([isLocked ? "can’t be chosen" : (isOn ? "ticked" : "not ticked"), hint.isEmpty ? detail : hint, value])
            .filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(isLocked ? [] : .isButton)
        // Replacing the element above drops the button's own press action, so
        // it is put back here: without it VoiceOver could read a row and not tick it.
        .modifier(PressAction(isOffered: !isLocked, action: toggle))
    }
}

/// A press for accessibility, offered only while there is something to press.
private struct PressAction: ViewModifier {
    let isOffered: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        if isOffered {
            content.accessibilityAction(.default, action)
        } else {
            content
        }
    }
}

/// A row with a switch at the end.
struct DemoSwitchRow: View {
    let metrics: DemoMetrics
    var tile: DemoTile.Kind?
    let title: String
    var detail: String = ""
    let isOn: Bool
    let set: (Bool) -> Void

    var body: some View {
        DemoRowLabel(metrics: metrics, tile: tile, title: title, detail: detail) {
            Toggle(title, isOn: Binding(get: { isOn }, set: { set($0) }))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(metrics.compact ? .small : .regular)
                .tint(.green)
        }
    }
}

// MARK: Words

/// A picture or the ghost with a heading and a line under it, at the top of a screen.
struct DemoSummary: View {
    let metrics: DemoMetrics
    var tile: DemoTile.Kind?
    let title: String
    let text: String

    var body: some View {
        HStack(spacing: metrics.compact ? 10 : 16) {
            if let tile {
                DemoTile(kind: tile, size: metrics.compact ? 44 : 58)
            } else {
                GhostView(size: metrics.compact ? 52 : 70)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(metrics.heading)
                    .foregroundStyle(DemoTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if !text.isEmpty {
                    Text(text)
                        .font(metrics.compact ? .system(size: 12) : .system(size: 15))
                        .foregroundStyle(DemoTheme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// A small heading over a group, optionally with something at its far end.
struct DemoCaption<Trailing: View>: View {
    let metrics: DemoMetrics
    let text: String
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack {
            Text(text)
                .font(metrics.section)
                .foregroundStyle(DemoTheme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing()
        }
    }
}

extension DemoCaption where Trailing == EmptyView {
    init(metrics: DemoMetrics, text: String) {
        self.init(metrics: metrics, text: text) { EmptyView() }
    }
}

/// A line of small print with a symbol in front.
struct DemoNote: View {
    let metrics: DemoMetrics
    let text: String
    var symbol = "checkmark.shield"
    var tint: Color = DemoTheme.sub

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol)
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(metrics.note)
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Says, wherever something is about to "run", that it is a simulation.
struct SimulationNote: View {
    let metrics: DemoMetrics
    var text = "Simulation only. These are sample files and apps; nothing on this Mac changes."

    var body: some View {
        DemoNote(metrics: metrics, text: text, symbol: "flask", tint: DemoTheme.accent)
    }
}

/// The label that marks every screen of the preview as a demo.
struct DemoTag: View {
    var text = "Demo · sample data"

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(DemoTheme.primary)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(DemoTheme.sub)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(DemoTheme.wash, in: Capsule())
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Demo mode, sample data only")
    }
}

// MARK: Buttons

/// The row of buttons at the foot of a screen. In the window they sit at the
/// trailing edge; in the narrow panel they share the width.
struct DemoActions<Content: View>: View {
    let metrics: DemoMetrics
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 10) {
            if !metrics.compact { Spacer(minLength: 0) }
            content()
        }
        .controlSize(.large)
    }
}

extension View {
    /// The one main button of a screen.
    func demoPrimary(_ metrics: DemoMetrics) -> some View {
        self.buttonStyle(.borderedProminent)
            .tint(DemoTheme.primary)
            .frame(maxWidth: metrics.compact ? .infinity : nil)
    }

    /// Any other button at the foot of a screen. It takes the width its label
    /// needs and leaves the rest to the main button.
    func demoSecondary(_ metrics: DemoMetrics) -> some View {
        self.buttonStyle(.bordered)
            .fixedSize()
    }
}

/// The button on the overview's banner. It keeps its blue whether or not the
/// window is in front and in both appearances: the system's own style turns
/// gray in a background window, and gray on the pale picture can't be read.
struct BannerButtonStyle: ButtonStyle {
    /// The live overview's banner is shorter than the sample one.
    var small = false

    func makeBody(configuration: Configuration) -> some View {
        let radius: CGFloat = small ? 8 : 12
        return configuration.label
            .font(.system(size: small ? 13 : 15, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, small ? 16 : 14)
            .frame(minHeight: small ? 32 : 40)
            .background(
                DemoTheme.primary.opacity(configuration.isPressed ? 0.8 : 1),
                in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// The body of a foot-of-screen button: wide enough to be an easy target.
struct DemoButtonLabel: View {
    let metrics: DemoMetrics
    let text: String
    var symbol: String?

    var body: some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol)
                    .accessibilityHidden(true)
            }
            Text(text)
                .lineLimit(1)
        }
        .frame(minWidth: metrics.compact ? nil : 96, maxWidth: metrics.compact ? .infinity : nil)
    }
}

/// A screen: what scrolls, and what stays put at the bottom.
struct DemoPage<Content: View, Footer: View>: View {
    let metrics: DemoMetrics
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    var body: some View {
        VStack(spacing: 0) {
            if metrics.compact {
                // The panel is as tall as the screen needs, up to a limit. A
                // longer screen scrolls, with a line where it passes under the
                // buttons.
                ViewThatFits(in: .vertical) {
                    column
                    ScrollView { column }
                        .overlay(alignment: .bottom) { Divider() }
                }
                .frame(maxHeight: Self.panelLimit)
            } else {
                ScrollView { column }
            }
            VStack(alignment: .leading, spacing: 10) { footer() }
                .padding(.horizontal, metrics.gutter)
                .padding(.top, 10)
                .padding(.bottom, metrics.compact ? 12 : 18)
                .frame(maxWidth: metrics.compact ? .infinity : 980, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The tallest a panel screen's content gets before it scrolls.
    static var panelLimit: CGFloat { 430 }

    private var column: some View {
        VStack(alignment: .leading, spacing: metrics.spacing) { content() }
            .padding(.horizontal, metrics.gutter)
            .padding(.top, metrics.compact ? 12 : 6)
            .padding(.bottom, metrics.compact ? 12 : 18)
            .frame(maxWidth: metrics.compact ? .infinity : 980, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Lays buttons out left to right at their own widths and starts a new row when
/// the next one doesn't fit, so no label is ever squeezed or cut.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    /// Rows sit in the middle of the width, not at its leading edge.
    var centered = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(of: subviews, in: proposal.width ?? .infinity)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? (rows.map(\.width).max() ?? 0), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(of: subviews, in: bounds.width) {
            var x = bounds.minX + (centered ? max(0, (bounds.width - row.width) / 2) : 0)
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(of subviews: Subviews, in width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let widened = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if !row.indices.isEmpty, widened > width {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}
