#!/bin/sh
# Checks the detached Display panel, against the macOS Debug build. PICTURES=folder saves pictures of it.
# Usage: sh Scripts/check-display-panel-window.sh [folder of built products]
set -eu
cd "$(dirname "$0")/.."
products=$(cd "${1:-build/mac/Build/Products/Debug}" && pwd)
contents="$products/Screens.app/Contents"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-panel-check.XXXXXX")
trap 'rm -rf "$scratch"; defaults delete DisplayPanelWindowChecks 2>/dev/null || true' EXIT
xcrun swiftc -parse-as-library -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$contents/MacOS" -Xlinker -rpath -Xlinker "$products" \
    Tests/Interface/DisplayPanelWindowChecks.swift "$contents/MacOS/Screens.debug.dylib" -o "$scratch/DisplayPanelWindowChecks"
"$scratch/DisplayPanelWindowChecks" --screens-ui-test
