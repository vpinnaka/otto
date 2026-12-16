#!/bin/bash
# Wraps the built app in a disk image with a shortcut to Applications, so that
# installing is: open the image, drag the app onto Applications.
#
#   Scripts/build-app.sh && Scripts/make-dmg.sh
#   APP_OUT=/some/folder ...             work in that folder, leaving dist/ alone
set -euo pipefail
cd "$(dirname "$0")/.."
source Packaging/brand.sh

out="${APP_OUT:-dist}"
app="$out/$BRAND_NAME.app"
if [[ ! -d "$app" ]]; then
    echo "$app isn't there yet. Run Scripts/build-app.sh first." >&2
    exit 1
fi

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
dmg="$out/$BRAND_NAME-$version.dmg"

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/$BRAND_NAME.app"
ln -s /Applications "$stage/Applications"

rm -f "$dmg"
hdiutil create -volname "$BRAND_NAME" -srcfolder "$stage" -fs HFS+ -format UDZO -quiet "$dmg"
hdiutil verify -quiet "$dmg"

echo "Created $dmg ($(du -h "$dmg" | cut -f1 | tr -d ' '))"
