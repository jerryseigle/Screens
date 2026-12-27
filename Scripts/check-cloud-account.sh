#!/bin/sh
# Checks signing in, workspaces, syncing and media in the macOS Debug build against a copy of Screens Cloud running on
# this computer. Give its address: sh Scripts/check-cloud-account.sh http://localhost:8787
# A second address, a folder of built products, uses a build other than build/mac.
set -eu
cd "$(dirname "$0")/.."
address=${1:?Give the address of a copy of Screens Cloud running on this computer, such as http://localhost:8787}
products=$(cd "${2:-build/mac/Build/Products/Debug}" && pwd)
contents="$products/Screens.app/Contents"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-account-check.XXXXXX")
# The check keeps its preferences under its own name, and they go with it.
trap 'rm -rf "$scratch"; defaults delete ScreensCloudAccountChecks 2>/dev/null || true' EXIT
defaults delete ScreensCloudAccountChecks 2>/dev/null || true
xcrun swiftc -parse-as-library -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$contents/MacOS" -Xlinker -rpath -Xlinker "$products" \
    Tests/Cloud/CloudAccountChecks.swift "$contents/MacOS/Screens.debug.dylib" -o "$scratch/ScreensCloudAccountChecks"
"$scratch/ScreensCloudAccountChecks" "$address"
