#!/bin/sh
# Speaks two whole made-up services to Director with this Mac's own AI and checks what stays on the screens. No sound is played or heard. Takes about ten minutes, because one AI answers and its speed is part of the check.
# Usage: sh Scripts/check-director-service.sh [folder of built products] [talk, service, story or pictures for only that part]
set -eu
cd "$(dirname "$0")/.."
products=$(cd "${1:-build/mac/Build/Products/Debug}" && pwd)
contents="$products/Screens.app/Contents"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-director-service.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -parse-as-library -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$contents/MacOS" -Xlinker -rpath -Xlinker "$products" \
    Tests/Director/DirectorServiceReplay.swift "$contents/MacOS/Screens.debug.dylib" -o "$scratch/DirectorServiceReplay"
failed=0
# Single lines first, then the service at the pace of talking, so its answers come as fast as they would at church.
try() {
    jobs=""
    for part in $2; do "$scratch/DirectorServiceReplay" --screens-ui-test $1 "$part" > "$scratch/$1$part" 2>&1 & jobs="$jobs $!"; done
    for job in $jobs; do wait "$job" || failed=1; done
    for part in $2; do cat "$scratch/$1$part"; done
}
only=${2:-}
[ -n "$only" ] && [ "$only" != talk ] || try talk "0 1 2 3 4"
[ -n "$only" ] && [ "$only" != service ] || for part in 0 1 2 3; do try service $part; done
[ -n "$only" ] && [ "$only" != story ] || for part in 0 1 2; do try story $part; done
# The second service again, with most of its slides made into images.
[ -n "$only" ] && [ "$only" != pictures ] || for part in 0 1 2; do try pictures $part; done
[ $failed = 0 ] && echo "All passed." || { echo "Some failed."; exit 1; }
