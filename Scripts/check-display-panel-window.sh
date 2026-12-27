#!/bin/sh
# Checks the detached Display panel and where Ask AI sits, against the macOS Debug build. PICTURES=folder saves pictures of it.
# Usage: sh Scripts/check-display-panel-window.sh [folder of built products]
set -eu
cd "$(dirname "$0")/.."
products=$(cd "${1:-build/mac/Build/Products/Debug}" && pwd)
contents="$products/Screens.app/Contents"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-panel-check.XXXXXX")
trap 'rm -rf "$scratch"; for name in DisplayPanelWindowChecks AskAIPlaceChecks; do defaults delete $name 2>/dev/null || true; done' EXIT
build() {
    xcrun swiftc -parse-as-library -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$contents/MacOS" -Xlinker -rpath -Xlinker "$products" \
        "Tests/Interface/$1.swift" "$contents/MacOS/Screens.debug.dylib" -o "$scratch/$1"
}
build DisplayPanelWindowChecks &
first=$!
build AskAIPlaceChecks
wait $first
"$scratch/DisplayPanelWindowChecks" --screens-ui-test
"$scratch/AskAIPlaceChecks" --screens-ui-test
