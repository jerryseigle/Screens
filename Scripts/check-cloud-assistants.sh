#!/bin/sh
# Checks that a chatbot in the cloud does what one on this Mac does, with the macOS Debug build against a copy of
# Screens Cloud running on this computer. Give its address: sh Scripts/check-cloud-assistants.sh http://127.0.0.1:8787
# A second address, a folder of built products, uses a build other than build/mac.
set -eu
cd "$(dirname "$0")/.."
address=${1:?Give the address of a copy of Screens Cloud running on this computer, such as http://127.0.0.1:8787}
products=$(cd "${2:-build/mac/Build/Products/Debug}" && pwd)
contents="$products/Screens.app/Contents"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-assistant-check.XXXXXX")
# The check keeps its preferences under its own name, and they go with it.
trap 'rm -rf "$scratch"; defaults delete ScreensCloudAssistantChecks 2>/dev/null || true' EXIT
defaults delete ScreensCloudAssistantChecks 2>/dev/null || true
xcrun swiftc -parse-as-library -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$contents/MacOS" -Xlinker -rpath -Xlinker "$products" \
    Tests/Cloud/CloudAssistantChecks.swift "$contents/MacOS/Screens.debug.dylib" -o "$scratch/ScreensCloudAssistantChecks"
"$scratch/ScreensCloudAssistantChecks" "$address"
