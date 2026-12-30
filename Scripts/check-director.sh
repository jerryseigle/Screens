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
build MicrophoneOrderChecks & order=$!
build ElevenLabsChecks & elevenlabs=$!
build ServiceScriptChecks & script=$!
build PremiumChecks & premium=$!
build DirectorHiddenChecks & hidden=$!
build DirectorRulesChecks
wait $order
wait $elevenlabs
wait $script
wait $premium
wait $hidden
# They don't depend on each other, and one that fails doesn't hide the rest.
"$scratch/MicrophoneOrderChecks" --screens-ui-test > "$scratch/order.txt" 2>&1 & order=$!
"$scratch/ElevenLabsChecks" --screens-ui-test > "$scratch/elevenlabs.txt" 2>&1 & elevenlabs=$!
"$scratch/ServiceScriptChecks" --screens-ui-test > "$scratch/script.txt" 2>&1 & script=$!
"$scratch/PremiumChecks" --screens-ui-test > "$scratch/premium.txt" 2>&1 & premium=$!
"$scratch/DirectorHiddenChecks" --screens-ui-test > "$scratch/hidden.txt" 2>&1 & hidden=$!
"$scratch/DirectorRulesChecks" ${bible:+"$bible"} > "$scratch/rules.txt" 2>&1 & rules=$!
failed=0
for job in $order $elevenlabs $script $premium $hidden $rules; do wait $job || failed=1; done
cat "$scratch/order.txt" "$scratch/elevenlabs.txt" "$scratch/script.txt" "$scratch/premium.txt" "$scratch/hidden.txt" "$scratch/rules.txt"
[ $failed = 0 ] || { echo "Some failed."; exit 1; }
