#!/bin/sh
# Checks that files can be dropped anywhere on the slides page, against the macOS Debug build.
# Usage: sh Scripts/check-slide-drops.sh [folder of built products]
set -eu
cd "$(dirname "$0")/.."
products=$(cd "${1:-build/mac/Build/Products/Debug}" && pwd)
contents="$products/Screens.app/Contents"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-drop-check.XXXXXX")
trap 'rm -rf "$scratch"; defaults delete SlideDropChecks 2>/dev/null || true' EXIT
xcrun swiftc -parse-as-library -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$contents/MacOS" -Xlinker -rpath -Xlinker "$products" \
    Tests/Interface/SlideDropChecks.swift "$contents/MacOS/Screens.debug.dylib" -o "$scratch/SlideDropChecks"
"$scratch/SlideDropChecks" --screens-ui-test
