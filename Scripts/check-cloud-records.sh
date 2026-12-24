#!/bin/sh
# Checks cloud workspace records against the macOS Debug build. Optionally pass a records file saved from
# GET /api/w/<workspace>/changes?since=0 to check a running workspace's records as well.
set -eu
cd "$(dirname "$0")/.."
products="$PWD/build/mac/Build/Products/Debug"
contents="$products/Screens.app/Contents"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-cloud-check.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -parse-as-library -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$contents/MacOS" -Xlinker -rpath -Xlinker "$products" \
    Tests/Cloud/WorkspaceRecordsChecks.swift "$contents/MacOS/Screens.debug.dylib" -o "$scratch/WorkspaceRecordsChecks"
"$scratch/WorkspaceRecordsChecks" "$@"
