import AppKit
import SweepCore
import SwiftUI

/// The ghost, the landscape behind the overview, and the menu bar mark.
///
/// The pictures are copied into the app bundle when it is built
/// (`Scripts/build-app.sh`). A bare `swift run` has no bundle, so each picture has
/// a plain stand-in and nothing depends on a file being there.
@MainActor
enum Artwork {

    static let ghost: NSImage? = load("ghost", "png")
    static let band: NSImage? = load("band", "png")

    /// The ghost for the menu bar: one color, drawn by macOS in whatever the menu
    /// bar needs. 32 × 28 in the file; shown 17 points tall.
    static let menuMark: NSImage? = {
        guard let image = load("MenuMark", "svg") else { return nil }
        let height: CGFloat = 17
        image.size = NSSize(width: (height * image.size.width / image.size.height).rounded(), height: height)
        image.isTemplate = true
        return image
    }()

    /// For `--snapshot`: which pictures were found.
    static var report: String {
        func found(_ image: NSImage?) -> String { image == nil ? "stand-in" : "loaded" }
        return "artwork: ghost=\(found(ghost)) band=\(found(band)) menuMark=\(found(menuMark))"
    }

    private static func load(_ name: String, _ type: String) -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: type),
              let image = NSImage(contentsOf: url),
              image.isValid, image.size.width > 0, image.size.height > 0
        else { return nil }
        return image
    }
}

/// The icon in the menu bar.
@MainActor
enum StatusIcon {

    /// The ghost mark, or the sparkles symbol where the mark isn't to hand. With
    /// `badged`, a dot at the bottom right says Otto has noticed something worth
    /// a look.
    static func image(badged: Bool) -> NSImage? {
        guard let mark = Artwork.menuMark
            ?? NSImage(systemSymbolName: "sparkles", accessibilityDescription: Brand.name)
        else { return nil }
        guard badged else {
            mark.isTemplate = true
            mark.accessibilityDescription = Brand.name
            return mark
        }
        let image = NSImage(size: mark.size, flipped: false) { bounds in
            mark.draw(in: bounds)
            let dot = NSRect(x: bounds.maxX - 6, y: 0, width: 6, height: 6)
            NSColor.black.setFill()
            // A clear ring keeps the dot apart from the drawing behind it.
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "\(Brand.name), with suggestions"
        return image
    }
}

/// The ghost mascot. A still picture: it never moves, so there is nothing for
/// Reduce Motion to switch off.
struct GhostView: View {
    let size: CGFloat

    var body: some View {
        Group {
            if let image = Artwork.ghost {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                // Stand-in when the picture isn't in a bundle.
                ZStack {
                    Circle().fill(Color(red: 0.84, green: 0.92, blue: 1))
                    Image(systemName: "sparkles")
                        .font(.system(size: size * 0.46, weight: .medium))
                        .foregroundStyle(Color(red: 0.04, green: 0.36, blue: 0.87))
                }
                .padding(size * 0.08)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The landscape behind the overview's plan. Its left half is pale, which is
/// where the words go; the scenery sits on the right.
struct BandBackdrop: View {
    var body: some View {
        if let image = Artwork.band {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
        } else {
            LinearGradient(
                colors: [Color(red: 0.93, green: 0.97, blue: 1), Color(red: 0.62, green: 0.82, blue: 1)],
                startPoint: .leading, endPoint: .trailing)
        }
    }
}
