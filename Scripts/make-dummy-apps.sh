#!/bin/bash
# Builds a few do-nothing apps for trying Otto's "Running Apps" list safely.
#
#   Scripts/make-dummy-apps.sh /tmp/otto-dummies
#   open -g /tmp/otto-dummies/*.app
#   open -n dist/Otto.app --args --home /tmp/otto-demo
#
# In sandbox mode (--home) Otto lists and quits only apps whose bundle identifier
# starts with "local.otto.dummy.", which is what these have. "Dummy Stubborn"
# declines to quit, the way an app with unsaved changes might; close it with
# Force Quit or `kill` when you are done. "Dummy Radio" asks macOS not to sleep
# while it is open, the way an app that is playing something does, so Otto
# never counts it as unused.
#
# The folder is created fresh; the script refuses to write into one that exists.
set -euo pipefail
source "$(dirname "$0")/../Packaging/brand.sh"

target="${1:-}"
if [[ -z "$target" ]]; then
    echo "usage: $0 <new-folder>" >&2
    exit 2
fi
if [[ -e "$target" ]]; then
    echo "$target already exists; choose a new folder name." >&2
    exit 1
fi
mkdir -p "$target"
out="$(cd "$target" && pwd -P)"

cat > "$out/dummy.swift" <<'SWIFT'
import AppKit
import IOKit.pwr_mgt

// A stand-in app: one small window and nothing else. A bundle whose identifier
// ends in ".stubborn" declines to quit; one that ends in ".radio" asks macOS not
// to sleep while it is open, as an app that is playing something does.
final class Delegate: NSObject, NSApplicationDelegate {
    var window: NSWindow?
    var awake: IOPMAssertionID = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Dummy"
        if Bundle.main.bundleIdentifier?.hasSuffix(".radio") == true {
            IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "\(name) is pretending to play something" as CFString, &awake)
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 70),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = name
        window.contentView = NSTextField(labelWithString: "   \(name): a stand-in app for trying Otto.")
        window.center()
        window.orderFront(nil)      // shown, but without taking the keyboard
        self.window = window
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Bundle.main.bundleIdentifier?.hasSuffix(".stubborn") == true ? .terminateCancel : .terminateNow
    }
}

let application = NSApplication.shared
let delegate = Delegate()
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()
SWIFT

swiftc -O -o "$out/dummy" "$out/dummy.swift"

# app <display name> <identifier suffix> <app category>
app() {
    local name="$1" suffix="$2" category="$3"
    local executable="${name// /}"
    local bundle="$out/$name.app"
    mkdir -p "$bundle/Contents/MacOS"
    cp "$out/dummy" "$bundle/Contents/MacOS/$executable"
    cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$name</string>
    <key>CFBundleDisplayName</key><string>$name</string>
    <key>CFBundleIdentifier</key><string>$BRAND_ID_PREFIX.dummy.$suffix</string>
    <key>CFBundleExecutable</key><string>$executable</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>$category</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
    codesign --force --sign - "$bundle" >/dev/null 2>&1
}

app "Dummy Player"   player   public.app-category.music
app "Dummy Radio"    radio    public.app-category.music
app "Dummy Editor"   editor   public.app-category.developer-tools
app "Dummy Notes"    notes    public.app-category.productivity
app "Dummy Sheets"   sheets   public.app-category.productivity
app "Dummy Stubborn" stubborn public.app-category.utilities

rm -f "$out/dummy" "$out/dummy.swift"
echo "Dummy apps created in $out"
echo "Open them with:  open -g \"$out\"/*.app"
