#!/bin/sh
# Checks the Mac app's Google Drive uploads and downloads against a stand-in for Google on this computer. Run after
# building the macOS Debug build. Nothing is sent to Google.
set -eu
cd "$(dirname "$0")/.."
products="$PWD/build/mac/Build/Products/Debug"
contents="$products/Screens.app/Contents"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-drive-check.XXXXXX")
port=8799
python3 Tests/Cloud/stand_in_google.py "$port" &
google=$!
trap 'kill "$google" 2>/dev/null || true; rm -rf "$scratch"' EXIT
xcrun swiftc -parse-as-library -I "$products" -Xlinker -rpath -Xlinker "$contents/MacOS" \
    Tests/Cloud/DriveTransferChecks.swift "$contents/MacOS/Screens.debug.dylib" -o "$scratch/DriveTransferChecks"
"$scratch/DriveTransferChecks" "http://127.0.0.1:$port"
