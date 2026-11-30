#!/bin/bash
# Runs the unit tests on a Mac that has only the Command Line Tools (no XCTest there):
# compiles the tests together with the app's logic and a tiny stand-in for XCTest.
# With Xcode installed, just use `swift test`.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$(mktemp -d)"
SRC=(Sources/LensDeck/*.swift)
FILES=()
for f in "${SRC[@]}"; do
  case "$(basename "$f")" in main.swift|AppDelegate.swift|Workspace.swift|VirtualDisplay.swift|GlassesScreenSize.swift) ;; *) FILES+=("$f") ;; esac
done
sed 's/^import XCTest$/import Foundation/; s/^@testable import LensDeck$//' Tests/LensDeckTests/CoreTests.swift > "$OUT/CoreTests.swift"
swiftc -O -module-name LensDeckLocalTests "${FILES[@]}" scripts/XCTestShim.swift "$OUT/CoreTests.swift" -o "$OUT/tests" 2>&1 | grep -v "warning:" || true
"$OUT/tests"
