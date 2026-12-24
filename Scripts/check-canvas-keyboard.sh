#!/bin/sh
# Checks typing, the keys and the pointer on the canvas of every editor, against the macOS Debug build. Pass the build's products
# folder when it isn't build/mac. It comes to the front while it runs, about a minute, so run one copy at a time.
set -eu
cd "$(dirname "$0")/.."
products=${1:-"$PWD/build/mac/Build/Products/Debug"}
contents="$products/Screens.app/Contents"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-canvas-check.XXXXXX")
trap 'rm -rf "$scratch"; defaults delete CanvasKeyboardChecks 2>/dev/null || true' EXIT
xcrun swiftc -parse-as-library -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$contents/MacOS" -Xlinker -rpath -Xlinker "$products" \
    Tests/Editor/CanvasKeyboardChecks.swift "$contents/MacOS/Screens.debug.dylib" -o "$scratch/CanvasKeyboardChecks"
"$scratch/CanvasKeyboardChecks" --screens-ui-test
