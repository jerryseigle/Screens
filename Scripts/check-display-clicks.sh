#!/bin/sh
# Checks that clicks on the Display panel's cards land on the right button, against the macOS Debug build.
set -eu
cd "$(dirname "$0")/.."
products="$PWD/build/mac/Build/Products/Debug"
contents="$products/Screens.app/Contents"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-click-check.XXXXXX")
trap 'rm -rf "$scratch"; defaults delete DisplayCardClickChecks 2>/dev/null || true' EXIT
xcrun swiftc -parse-as-library -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$contents/MacOS" -Xlinker -rpath -Xlinker "$products" \
    Tests/Interface/DisplayCardClickChecks.swift "$contents/MacOS/Screens.debug.dylib" -o "$scratch/DisplayCardClickChecks"
"$scratch/DisplayCardClickChecks" --screens-ui-test
