#!/bin/bash
# Builds a copy of Screens to try on this Mac, signed so it can read the sign-ins, keys and Bibles the installed app
# saved. A copy without that signing finds none of them, and signs the Mac out of Screens Cloud.
# About and Settings call it "internal test" after the version. Scripts/release-mac.sh never does, so a release can't
# carry the words by mistake.
# Usage: Scripts/build-mac.sh [folder in build, "mac" by default]
set -euo pipefail
cd "$(dirname "$0")/.."
folder="build/${1:-mac}"
app="$PWD/$folder/Build/Products/Debug/Screens.app"
if pgrep -f "^$app/Contents/MacOS/Screens" > /dev/null; then
  echo "That copy of Screens is open. Quit it first, or build into another folder." >&2
  exit 1
fi
xcodebuild -project Screens.xcodeproj -scheme Screens -configuration Debug -destination 'platform=macOS' -derivedDataPath "$folder" \
  DEVELOPMENT_TEAM="${TEAM:-AUHDQD4C7U}" CODE_SIGN_STYLE=Automatic CODE_SIGN_ENTITLEMENTS=Config/macOS.entitlements SCREENS_BETA="internal test" -allowProvisioningUpdates build \
  2>&1 | grep -E "error:|BUILD" || true
codesign -d --entitlements - --xml "$app" 2> /dev/null | grep -q keychain-access-groups || { echo "This copy can't read saved sign-ins. Don't open it." >&2; exit 1; }
echo "Ready: $app"
