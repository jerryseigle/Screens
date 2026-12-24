#!/bin/sh
# Checks Move from ProPresenter with the macOS Debug build, using a made-up ProPresenter folder and a throwaway library.
# Usage: sh Scripts/check-propresenter-move.sh [folder of built products] [a real ProPresenter folder, folder for pictures]
# With a real folder it moves that one into the throwaway library, says what came over and saves pictures of its slides.
set -eu
cd "$(dirname "$0")/.."
products=$(cd "${1:-build/mac/Build/Products/Debug}" && pwd)
contents="$products/Screens.app/Contents"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-propresenter-check.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -parse-as-library -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$contents/MacOS" -Xlinker -rpath -Xlinker "$products" \
    Tests/Imports/ProPresenterMoveChecks.swift "$contents/MacOS/Screens.debug.dylib" -o "$scratch/ProPresenterMoveChecks"
if [ $# -gt 1 ]; then
    "$scratch/ProPresenterMoveChecks" "$3" -studio.library.path "$3/Library" "$2"
else
    "$scratch/ProPresenterMoveChecks" "$scratch" -studio.library.path "$scratch/Library"
fi
