#!/bin/sh
# Checks Ask AI: what runs without an AI, which commands it finds, each service's wire format and what it may not do. Nothing leaves this computer: the answers are made up here.
# Usage: sh Scripts/check-ask-ai.sh [folder of built products]
set -eu
cd "$(dirname "$0")/.."
products=$(cd "${1:-build/mac/Build/Products/Debug}" && pwd)
contents="$products/Screens.app/Contents"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-ask-ai-check.XXXXXX")
trap 'rm -rf "$scratch"; defaults delete AskAIChecks 2>/dev/null || true' EXIT
xcrun swiftc -parse-as-library -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$contents/MacOS" -Xlinker -rpath -Xlinker "$products" \
    Tests/Assistant/AskAIChecks.swift "$contents/MacOS/Screens.debug.dylib" -o "$scratch/AskAIChecks"
"$scratch/AskAIChecks" --screens-ui-test
