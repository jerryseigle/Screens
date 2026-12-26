#!/bin/sh
# Checks the sound meters in the Display panel, without any sound being heard, against the macOS Debug build. PICTURES=folder saves pictures, and BACKDROP=picture.png puts a picture behind them.
# Usage: sh Scripts/check-display-meters.sh [folder of built products]
set -eu
cd "$(dirname "$0")/.."
products=$(cd "${1:-build/mac/Build/Products/Debug}" && pwd)
contents="$products/Screens.app/Contents"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-meters-check.XXXXXX")
trap 'rm -rf "$scratch"; defaults delete DisplayMetersChecks 2>/dev/null || true' EXIT
xcrun swiftc -parse-as-library -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$contents/MacOS" -Xlinker -rpath -Xlinker "$products" \
    Tests/Interface/DisplayMetersChecks.swift "$contents/MacOS/Screens.debug.dylib" -o "$scratch/DisplayMetersChecks"
"$scratch/DisplayMetersChecks" --screens-ui-test
