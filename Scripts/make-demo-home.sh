#!/bin/bash
# Builds a pretend home folder for trying Otto without touching your real files.
#
#   Scripts/make-demo-home.sh /tmp/otto-demo
#   dist/Otto.app/Contents/Helpers/otto --home /tmp/otto-demo clean
#   open -n dist/Otto.app --args --home /tmp/otto-demo
#
# The folder is created fresh; the script refuses to write into one that exists.
#
# Add --plain to leave out the settings file, so Otto starts exactly as it does on
# a new Mac. Without it the demo home gets settings that make the small sample
# files count as worth suggesting, and that let background checks look everywhere
# straight away. No task is switched on either way.
set -euo pipefail
source "$(dirname "$0")/../Packaging/brand.sh"

target=""
plain=0
for argument in "$@"; do
    case "$argument" in
        --plain) plain=1 ;;
        -*) echo "unknown option $argument" >&2; exit 2 ;;
        *) target="$argument" ;;
    esac
done
if [[ -z "$target" ]]; then
    echo "usage: $0 <new-folder> [--plain]" >&2
    exit 2
fi
if [[ -e "$target" ]]; then
    echo "$target already exists; choose a new folder name." >&2
    exit 1
fi
mkdir -p "$target"
home="$(cd "$target" && pwd -P)"
staging="$(mktemp -d "${TMPDIR:-/tmp}/otto-demo-staging.XXXXXX")"
trap 'rm -rf "$staging"' EXIT

# blob <path> <kilobytes> [YYYYMMDDhhmm] — a file of random bytes, optionally back-dated.
blob() {
    mkdir -p "$(dirname "$home/$1")"
    head -c "$(( $2 * 1024 ))" /dev/urandom > "$home/$1"
    if [[ -n "${3:-}" ]]; then touch -t "$3" "$home/$1"; fi
}
# copy <from> <to> [YYYYMMDDhhmm] — an identical copy under another name.
copy() {
    mkdir -p "$(dirname "$home/$2")"
    cp "$home/$1" "$home/$2"
    if [[ -n "${3:-}" ]]; then touch -t "$3" "$home/$2"; fi
}

# --- Things the cleaner may empty -------------------------------------------
blob "Library/Caches/com.example.browser/Cache.db"            4200
blob "Library/Caches/com.example.browser/fsCachedData/0A1B"   1800
blob "Library/Caches/com.example.browser/fsCachedData/2C3D"    900
blob "Library/Caches/com.example.editor/index.cache"          2100
blob "Library/Caches/com.example.music/artwork.cache"         1300
blob "Library/Caches/com.apple.finder/thumbnails.data"         640   # Finder is always running: shows as "in use"
blob "Library/Caches/loose-cache.db"                           300
blob "Library/Logs/ExampleApp/app.log"                         220
blob "Library/Logs/ExampleApp/app.1.log"                       410
blob "Library/Logs/DiagnosticReports/ExampleApp-2026-11-02.ips" 96
blob "Library/Developer/Xcode/DerivedData/DemoProject-fjwqkz/Build/Products/Debug/Demo"  5200
blob "Library/Developer/Xcode/DerivedData/DemoProject-fjwqkz/Index.noindex/DataStore/v5" 2600
blob "Library/Developer/Xcode/DerivedData/ModuleCache.noindex/Foundation.pcm"            1900

# --- Things the cleaner must never touch ------------------------------------
blob "Library/Application Support/ExampleApp/database.sqlite"  150
blob "Library/Preferences/com.example.editor.plist"              2
blob ".Trash/thrown away last week.txt"                         12

# --- A messy Downloads folder for the organizer ------------------------------
blob "Downloads/IMG_2041.jpg"            1400 202403151030
blob "Downloads/IMG_2042.jpg"            1250 202403151031
blob "Downloads/Screenshot 2026-11-30.png" 380 202611301705
blob "Downloads/holiday-clip.mp4"        6100 202508021400
blob "Downloads/podcast-episode-12.mp3"  3300 202610110900
blob "Downloads/Q3 report.pdf"            210 202610011200
blob "Downloads/invoice-1182.pdf"          88 202611200930
blob "Downloads/budget-2027.xlsx"          64 202612011015
blob "Downloads/kickoff-deck.pptx"        940 202609121100
blob "Downloads/site-backup.tar.gz"      2800 202607040800
blob "Downloads/fonts.zip"                450 202605220900
blob "Downloads/ExampleApp-3.2.dmg"      4700 202611151300
blob "Downloads/resize-images.py"           3 202612051600
blob "Downloads/bracket-v2.stl"           720 202610281900
blob "Downloads/mystery-file.qqzx"         40
blob "Downloads/Unconfirmed 48213.crdownload" 900
blob "Downloads/Project Files/brief.docx"  55
blob "Downloads/Project Files/logo.png"   120
blob "Downloads/Images/IMG_2041.jpg"      300 202301010900   # a different photo that already has this name

# --- Duplicates across Documents and Desktop ---------------------------------
blob "Documents/Reports/Q3 report.pdf"            210 202610011200
copy "Documents/Reports/Q3 report.pdf" "Documents/Reports/Q3 report copy.pdf" 202610150900
copy "Documents/Reports/Q3 report.pdf" "Documents/Old/Q3 report (final).pdf"  202611020900
blob "Documents/Photos/beach.jpg"                2600 202507191500
copy "Documents/Photos/beach.jpg" "Documents/Photos/beach (1).jpg"            202508010900
copy "Documents/Photos/beach.jpg" "Desktop/beach.jpg"                         202512010900
blob "Documents/Music/demo-track.wav"            7400 202404100900
copy "Documents/Music/demo-track.wav" "Documents/Music/Bounces/demo-track.wav" 202404110900
blob "Documents/Notes/meeting-notes.txt"            6
blob "Documents/Notes/ideas.txt"                    4
blob "Documents/Reports/Q4 plan.pdf"              260

# --- Installed apps, and installers that have done their job -----------------
# app <folder> <name> <bundle-id> <version> — a stand-in app: an Info.plist and a
# little ballast. It can't be launched; Otto only reads who it is.
app() {
    local bundle="$1/$2.app/Contents"
    mkdir -p "$bundle/MacOS"
    head -c 180000 /dev/urandom > "$bundle/MacOS/$2"
    cat > "$bundle/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$3</string>
    <key>CFBundleName</key><string>$2</string>
    <key>CFBundleExecutable</key><string>$2</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$4</string>
</dict>
</plist>
PLIST
}
# image <staging-folder> <volume-name> <path-in-home> — a real, small disk image.
image() {
    mkdir -p "$(dirname "$home/$3")"
    hdiutil create -quiet -srcfolder "$1" -volname "$2" -format UDZO "$home/$3"
}

# What is "installed" in this pretend home.
app "$home/Applications" "Example Notes" local.otto.demo.notes 3.2
app "$home/Applications" "Sketchpad"     local.otto.demo.sketch 1.8

# A disk image laid out the usual way: the app and a shortcut to /Applications.
app "$staging/notes-3.2" "Example Notes" local.otto.demo.notes 3.2
ln -s /Applications "$staging/notes-3.2/Applications"
image "$staging/notes-3.2" "Example Notes" "Downloads/Example Notes 3.2.dmg"

# The next version, downloaded and not installed yet. Otto keeps it.
app "$staging/notes-4.0" "Example Notes" local.otto.demo.notes 4.0
image "$staging/notes-4.0" "Example Notes" "Downloads/Example Notes 4.0.dmg"

# A disk image that holds documents, not an app. Otto keeps it.
mkdir -p "$staging/archive"
head -c 300000 /dev/urandom > "$staging/archive/Scans 2024.pdf"
image "$staging/archive" "Photo Archive" "Downloads/Photo Archive.dmg"

# A zipped app, the copy that was unzipped from it, and a zip of an app that
# isn't installed.
app "$staging/sketch" "Sketchpad" local.otto.demo.sketch 1.8
ditto -c -k --keepParent "$staging/sketch/Sketchpad.app" "$home/Downloads/Sketchpad-1.8.zip"
app "$home/Desktop" "Sketchpad" local.otto.demo.sketch 1.8
app "$staging/weather" "Weather Widget" local.otto.demo.weather 2.1
ditto -c -k --keepParent "$staging/weather/Weather Widget.app" "$home/Downloads/Weather Widget.zip"

# An installer package. It was never installed, so macOS has no record of it and
# Otto keeps it.
if [[ -x /usr/bin/pkgbuild ]]; then
    pkgbuild --quiet --root "$staging/sketch" --identifier local.otto.demo.sketch.pkg --version 1.8 \
        --install-location /Applications "$home/Downloads/Sketchpad Extras.pkg"
fi

# --- Settings -----------------------------------------------------------------
if [[ "$plain" -eq 0 ]]; then
    mkdir -p "$home/Library/Application Support/$BRAND_NAME"
    cat > "$home/Library/Application Support/$BRAND_NAME/settings.json" <<JSON
{
  "duplicateFolders" : ["$home/Documents", "$home/Desktop"],
  "automation" : {
    "checkAreas" : ["caches", "organize", "duplicates", "installers", "unusedApps"],
    "areasOffered" : ["organize", "duplicates", "installers"],
    "suggestCachesAbove" : 1000000,
    "suggestDuplicatesAbove" : 1000000,
    "organizeSettleMinutes" : 0
  }
}
JSON
fi

echo "Demo home created at $home"
echo "Try:  $BRAND_COMMAND --home \"$home\" suggest"
