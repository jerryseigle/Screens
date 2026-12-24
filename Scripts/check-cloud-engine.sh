#!/bin/sh
# Checks that setting up in the cloud gives what a Mac gives, with the macOS Debug build and the engine for the cloud
# (Scripts/build-cloud-engine.sh). Needs Node and a Bible file in Screens' format, such as kjv.json:
# sh Scripts/check-cloud-engine.sh kjv.json. A second argument, a folder of built products, uses a build other than build/mac.
set -eu
bible=$(cd "$(dirname "${1:?Give a Bible file in the format of Screens, such as kjv.json}")" && pwd)/$(basename "$1")
cd "$(dirname "$0")/.."
products=$(cd "${2:-build/mac/Build/Products/Debug}" && pwd)
contents="$products/Screens.app/Contents"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-engine-check.XXXXXX")
trap 'rm -rf "$scratch"; defaults delete ScreensCloudEngineChecks 2>/dev/null || true' EXIT
xcrun swiftc -parse-as-library -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$contents/MacOS" -Xlinker -rpath -Xlinker "$products" \
    Tests/Cloud/CloudEngineChecks.swift "$contents/MacOS/Screens.debug.dylib" -o "$scratch/ScreensCloudEngineChecks"
node --no-warnings Tests/Cloud/cloud-engine-checks.mjs "$scratch/ScreensCloudEngineChecks" build/cloud-engine/release/CloudEngine.wasm "$bible"
