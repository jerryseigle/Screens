#!/bin/sh
# Checks that previews already on screen show their media once it downloads, against the macOS Debug build.
set -eu
cd "$(dirname "$0")/.."
products="$PWD/build/mac/Build/Products/Debug"
contents="$products/Screens.app/Contents"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-arrival-check.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -parse-as-library -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$contents/MacOS" -Xlinker -rpath -Xlinker "$products" \
    Tests/Rendering/MediaArrivalChecks.swift "$contents/MacOS/Screens.debug.dylib" -o "$scratch/MediaArrivalChecks"
"$scratch/MediaArrivalChecks"
