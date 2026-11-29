#!/bin/bash
# Builds "LensDeck.app" next to this script. Needs Xcode or the Command Line Tools (xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")"

VERSION="$(cat VERSION)"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"

swift build -c release

APP="LensDeck.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/LensDeck "$APP/Contents/MacOS/LensDeck"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $BUILD" "$APP/Contents/Info.plist"

# Ad-hoc sign so macOS will launch it. The explicit requirement ("this bundle id") keeps the app's
# identity the same across rebuilds, so permissions like Screen Recording survive a rebuild
# (by default an ad-hoc app is identified by a hash of its code, which changes every build).
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' Info.plist)"
codesign --force -s - -r="designated => identifier \"$BUNDLE_ID\"" "$APP"

echo "Done: $(pwd)/$APP (version $VERSION)"
