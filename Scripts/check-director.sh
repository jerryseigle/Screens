#!/bin/sh
# Checks Director's rules with words, against the macOS Debug build. No sound is played or heard.
# Usage: sh Scripts/check-director.sh [folder of built products] [Bible file]
set -eu
cd "$(dirname "$0")/.."
products=$(cd "${1:-build/mac/Build/Products/Debug}" && pwd)
bible=${2:-}
contents="$products/Screens.app/Contents"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-director-check.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
build() {
    xcrun swiftc -parse-as-library -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$contents/MacOS" -Xlinker -rpath -Xlinker "$products" \
        "Tests/Director/$1.swift" "$contents/MacOS/Screens.debug.dylib" -o "$scratch/$1"
}
build EngineComparisonChecks & comparison=$!
build ElevenLabsChecks & internet=$!
build DirectorRulesChecks
wait $comparison
wait $internet
"$scratch/EngineComparisonChecks" --screens-ui-test
"$scratch/ElevenLabsChecks" --screens-ui-test
"$scratch/DirectorRulesChecks" ${bible:+"$bible"}
