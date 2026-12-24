#!/bin/sh
# Run against the macOS Debug build. The fixture uses an in-memory service and a fake planning provider.
set -eu
cd "$(dirname "$0")/.."
products=${1:-"$PWD/build/mac/Build/Products/Debug"}
products=$(cd "$products" && pwd)
contents="$products/Screens.app/Contents"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-command-check.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
bundle="$scratch/CatalogAudit.app/Contents"
mkdir -p "$bundle/MacOS"
ln -s "$contents/Resources" "$bundle/Resources"
cat > "$bundle/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>CatalogAudit</string>
<key>CFBundleIdentifier</key><string>org.screens.tests.catalog</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
xcrun swiftc -parse-as-library -D SCREENS_COVERAGE_CHECK \
    -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$contents/MacOS" -Xlinker -rpath -Xlinker "$products" \
    Tests/PlanningCenter/PlanningCenterChecks.swift Tests/MCP/OperatorCoverageChecks.swift \
    "$contents/MacOS/Screens.debug.dylib" -o "$bundle/MacOS/CatalogAudit"
"$bundle/MacOS/CatalogAudit" --screens-ui-test
# Then every control in the interface must lead to one of those commands.
"$contents/MacOS/Screens" --list-commands > "$scratch/commands.json"
python3 Scripts/check-control-commands.py "$scratch/commands.json"
