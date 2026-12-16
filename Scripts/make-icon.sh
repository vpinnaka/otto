#!/bin/bash
# Draws the app icon and writes Packaging/AppIcon.icns and Packaging/AppIcon.png.
#
# The icon is the ghost from Packaging/Artwork/ghost.png on a blue rounded square
# (the blue of the app's primary buttons). The square, its light and its shadows
# are drawn here in code; only the ghost is a picture. Run this again if the ghost
# artwork or the drawing below changes: Scripts/build-app.sh copies the .icns as
# it is and does not redraw it.
set -euo pipefail
cd "$(dirname "$0")/.."

ghost="Packaging/Artwork/ghost.png"
[[ -f "$ghost" ]] || { echo "error: $ghost is missing" >&2; exit 1; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cat > "$work/icon.swift" <<'SWIFT'
import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 3, let picture = NSImage(contentsOfFile: arguments[1]),
      let ghost = picture.cgImage(forProposedRect: nil, context: nil, hints: nil)
else { fatalError("usage: icon <ghost.png> <out.png>") }

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let side = 1024
guard let g = CGContext(
    data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
else { fatalError("could not create a bitmap") }
g.interpolationQuality = .high

func rgb(_ hex: UInt32) -> CGColor {
    CGColor(colorSpace: space, components: [
        CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, 1])!
}
func fade(_ alpha: CGFloat) -> CGGradient {
    CGGradient(
        colorsSpace: space, colors: [CGColor(gray: 1, alpha: alpha), CGColor(gray: 1, alpha: 0)] as CFArray,
        locations: [0, 1])!
}

// The standard macOS icon shape: an 824-point rounded square inside a 1024 canvas.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

g.saveGState()
g.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: CGColor(gray: 0, alpha: 0.32))
g.addPath(shape)
g.setFillColor(rgb(0x0F63E6))
g.fillPath()
g.restoreGState()

g.saveGState()
g.addPath(shape)
g.clip()
// Blue, lighter at the top. The middle is close to the app's button blue (#095CDF).
let blues = [rgb(0x3D8BFF), rgb(0x0F63E6), rgb(0x0A3FB0)] as CFArray
g.drawLinearGradient(
    CGGradient(colorsSpace: space, colors: blues, locations: [0, 0.5, 1])!,
    start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
// A soft light behind the ghost, so it lifts off the square.
g.drawRadialGradient(
    fade(0.30), startCenter: CGPoint(x: 512, y: 540), startRadius: 0,
    endCenter: CGPoint(x: 512, y: 540), endRadius: 430, options: [])
// The shadow the ghost casts on the "floor" under it.
g.saveGState()
g.setFillColor(CGColor(gray: 0, alpha: 0.16))
g.setShadow(offset: .zero, blur: 26, color: CGColor(gray: 0, alpha: 0.30))
g.fillEllipse(in: CGRect(x: 322, y: 196, width: 380, height: 40))
g.restoreGState()
// The ghost itself.
g.saveGState()
g.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: CGColor(gray: 0, alpha: 0.22))
let size: CGFloat = 760
g.draw(ghost, in: CGRect(x: 512 - size / 2, y: 512 - size / 2 + 6, width: size, height: size))
g.restoreGState()
g.restoreGState()

// A thin light edge along the top, as on system icons.
g.saveGState()
g.addPath(shape)
g.clip()
g.addPath(CGPath(roundedRect: body.insetBy(dx: 2, dy: 2), cornerWidth: 183, cornerHeight: 183, transform: nil))
g.setLineWidth(4)
g.replacePathWithStrokedPath()
g.clip()
g.drawLinearGradient(fade(0.45), start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 560), options: [])
g.restoreGState()

guard let image = g.makeImage(),
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
else { fatalError("could not encode PNG") }
try png.write(to: URL(fileURLWithPath: arguments[2]))
SWIFT

swiftc -O -o "$work/icon" "$work/icon.swift"
"$work/icon" "$ghost" "$work/icon-1024.png"

iconset="$work/AppIcon.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$work/icon-1024.png" --out "$iconset/icon_${size}x${size}.png" >/dev/null
    double=$(( size * 2 ))
    sips -z "$double" "$double" "$work/icon-1024.png" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done

mkdir -p Packaging
iconutil -c icns "$iconset" -o Packaging/AppIcon.icns
cp "$work/icon-1024.png" Packaging/AppIcon.png
echo "Wrote Packaging/AppIcon.icns and Packaging/AppIcon.png"
