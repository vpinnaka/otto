#!/bin/bash
# Builds the app: the menu bar app with its command-line tool inside, signed ad hoc
# so it runs on this Mac without a developer account. The app's name comes from
# Packaging/brand.sh, so the result is dist/<Name>.app.
#
#   Scripts/build-app.sh               universal (Apple silicon + Intel)
#   APP_NATIVE_ONLY=1 Scripts/build-app.sh    this Mac's architecture only (faster)
#   APP_OUT=/some/folder Scripts/build-app.sh  put the app there, leaving dist/ alone
#
# Needs only the Xcode Command Line Tools. Nothing is installed; the result stays in dist/
# (or in the folder named by APP_OUT).
set -euo pipefail
cd "$(dirname "$0")/.."
source Packaging/brand.sh

# The code has its own copy of the name. A build where the two differ would look
# for its settings in one place and be signed as another.
brand_swift=Sources/SweepCore/Support/Brand.swift
for pair in "name = \"$BRAND_NAME\"" "command = \"$BRAND_COMMAND\"" "identifierPrefix = \"$BRAND_ID_PREFIX\""; do
    if ! grep -qF "static let $pair" "$brand_swift"; then
        echo "Packaging/brand.sh and $brand_swift disagree (expected: $pair). Make them match." >&2
        exit 1
    fi
done

archs=(--arch arm64 --arch x86_64)
if [[ "${APP_NATIVE_ONLY:-}" == "1" ]]; then
    archs=()
fi
# ${archs[@]+...} keeps bash 3.2 (the one macOS ships) happy when the array is empty.
flags=(-c release ${archs[@]+"${archs[@]}"})

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Packaging/Info.plist)"
minimum="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Packaging/Info.plist)"
sdk="$(xcrun --show-sdk-version)"

# Record which SDK the app was built with. Without this, a Command Line Tools build
# is stamped with the minimum macOS version instead, and macOS then draws the app
# in the older style it keeps for apps built years ago.
stamp=(-Xlinker -platform_version -Xlinker macos -Xlinker "$minimum" -Xlinker "$sdk")

swift build "${flags[@]}" "${stamp[@]}" --product SweepApp
swift build "${flags[@]}" "${stamp[@]}" --product sweep
bin="$(swift build "${flags[@]}" --show-bin-path)"

# Package.swift sets the minimum macOS version the code is compiled for;
# Info.plist tells macOS what to enforce. They have to agree.
for arch in $(lipo -archs "$bin/SweepApp"); do
    built="$(otool -arch "$arch" -l "$bin/SweepApp" | awk '/LC_BUILD_VERSION/ {found = 1} found && /minos/ {print $2; exit}')"
    if [[ "$built" != "$minimum" ]]; then
        echo "The $arch build targets macOS $built but Info.plist says $minimum. Make them match." >&2
        exit 1
    fi
done

out="${APP_OUT:-dist}"
app="$out/$BRAND_NAME.app"

# The pictures the app shows: the ghost, the landscape behind the overview and the
# menu bar mark. Each has a plain stand-in in the code, so a missing file would
# go unnoticed at run time; stop here instead.
artwork=(ghost.png band.png MenuMark.svg NOTICES.txt)
for file in "${artwork[@]}"; do
    if [[ ! -f "Packaging/Artwork/$file" ]]; then
        echo "Packaging/Artwork/$file is missing." >&2
        exit 1
    fi
done

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"
cp "$bin/SweepApp" "$app/Contents/MacOS/$BRAND_NAME"
# The tool can't sit next to the app's executable: the two names differ only in
# case, which is the same name on a case-insensitive disk.
cp "$bin/sweep" "$app/Contents/Helpers/$BRAND_COMMAND"
sed -e "s/@NAME@/$BRAND_NAME/g" -e "s/@BUNDLE_ID@/$BRAND_BUNDLE_ID/g" Packaging/Info.plist > "$app/Contents/Info.plist"
plutil -lint -s "$app/Contents/Info.plist"
cp Packaging/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
# Before signing: the signature covers everything in Resources.
for file in "${artwork[@]}"; do
    if [[ "$file" == "NOTICES.txt" ]]; then
        cp "Packaging/Artwork/$file" "$app/Contents/Resources/Artwork-NOTICES.txt"
    else
        cp "Packaging/Artwork/$file" "$app/Contents/Resources/$file"
    fi
done
printf 'APPL????' > "$app/Contents/PkgInfo"

# Inside out: the helper first, then the bundle that contains it.
codesign --force --sign - "$app/Contents/Helpers/$BRAND_COMMAND"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"

echo "Built $app (version $version, $(lipo -archs "$app/Contents/MacOS/$BRAND_NAME"))"
