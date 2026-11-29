#!/bin/bash
# Builds the app and packs it for a GitHub release: dist/LensDeck-<version>.zip (+ its SHA-256).
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
VERSION="$(cat VERSION)"
mkdir -p dist
ZIP="dist/LensDeck-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "LensDeck.app" "$ZIP"   # keeps the signature and permissions
shasum -a 256 "$ZIP" | tee "$ZIP.sha256"
echo "Upload $ZIP to a new GitHub release tagged v$VERSION"
