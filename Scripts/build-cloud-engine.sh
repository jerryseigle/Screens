#!/bin/sh
# Builds the commands of Screens for Screens Cloud (CloudEngine) as WebAssembly. Needs the Swift 6.4.2 toolchain and its
# WebAssembly SDK, both from swift.org.
# Usage: sh Scripts/build-cloud-engine.sh [debug|release]
set -eu
cd "$(dirname "$0")/.."
version=6.4.2
swift="$HOME/Library/Developer/Toolchains/swift-$version-RELEASE.xctoolchain/usr/bin/swift"
[ -x "$swift" ] || { echo "Install the Swift $version toolchain from swift.org first."; exit 1; }
"$swift" build --package-path CloudEngine --scratch-path build/cloud-engine --swift-sdk "swift-$version-RELEASE_wasm" -c "${1:-release}" \
  -Xcc -D_WASI_EMULATED_MMAN -Xcc -D_WASI_EMULATED_SIGNAL -Xcc -D_WASI_EMULATED_PROCESS_CLOCKS -Xcc -D_WASI_EMULATED_GETPID \
  -Xlinker -lwasi-emulated-mman -Xlinker -lwasi-emulated-signal -Xlinker -lwasi-emulated-process-clocks -Xlinker -lwasi-emulated-getpid -Xlinker --strip-all -Xlinker -z -Xlinker stack-size=2097152
