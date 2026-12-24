#!/bin/sh
# Checks running one Mac from another with two copies of the macOS Debug build, against a copy of Screens Cloud running
# on this computer. Give its address: sh Scripts/check-mac-to-mac.sh http://127.0.0.1:8787
set -eu
cd "$(dirname "$0")/.."
address=${1:?Give the address of a copy of Screens Cloud running on this computer, such as http://127.0.0.1:8787}
products="$PWD/build/mac/Build/Products/Debug"
contents="$products/Screens.app/Contents"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-macs.XXXXXX")
building=
# Each copy keeps its preferences under its own name, and they go with it.
forget() { for name in ScreensBuildingMac ScreensHomeMac; do defaults delete "$name" 2>/dev/null || true; done; }
trap 'if [ -n "$building" ]; then kill "$building" 2>/dev/null || true; wait "$building" 2>/dev/null || true; fi; rm -rf "$scratch"; forget' EXIT
forget
xcrun swiftc -parse-as-library -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$contents/MacOS" -Xlinker -rpath -Xlinker "$products" \
    Tests/Cloud/MacToMacChecks.swift "$contents/MacOS/Screens.debug.dylib" -o "$scratch/ScreensBuildingMac"
cp "$scratch/ScreensBuildingMac" "$scratch/ScreensHomeMac"
shared=$(mktemp -d "$scratch/run.XXXXXX")
"$scratch/ScreensBuildingMac" "$address" "$shared" building &
building=$!
"$scratch/ScreensHomeMac" "$address" "$shared" home
