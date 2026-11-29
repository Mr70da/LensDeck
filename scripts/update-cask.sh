#!/bin/bash
# Points Casks/lensdeck.rb at a release: ./scripts/update-cask.sh 1.4.0 <sha256 of LensDeck-1.4.0.zip>
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$1"; SHA="$2"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)*$ ]] || { echo "bad version: $VERSION" >&2; exit 1; }
[[ "$SHA" =~ ^[0-9a-f]{64}$ ]] || { echo "bad sha256: $SHA" >&2; exit 1; }
sed -i '' -E "s/^  version \".*\"/  version \"$VERSION\"/; s/^  sha256 \".*\"/  sha256 \"$SHA\"/" Casks/lensdeck.rb
grep -E '^  (version|sha256) ' Casks/lensdeck.rb
