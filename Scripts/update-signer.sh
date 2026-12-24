#!/bin/bash
# Signs updates with the key in this Mac's data protection keychain, so macOS never asks for a password.
# Builds the helper in build/update-signer the first time, using the Developer ID profile inside a released Screens.app:
#
#   Scripts/update-signer.sh <Screens.app> <key name> public
#   Scripts/update-signer.sh <Screens.app> <key name> sign <sign_update> <its arguments>
set -euo pipefail
cd "$(dirname "$0")/.."
screens=$1; shift
app=$PWD/build/update-signer/UpdateSigner.app
source=Scripts/UpdateSigner/UpdateSigner.swift
if [ ! -x "$app/Contents/MacOS/UpdateSigner" ] || [ "$source" -nt "$app/Contents/MacOS/UpdateSigner" ] || [ "$0" -nt "$app/Contents/MacOS/UpdateSigner" ]; then
  team=AUHDQD4C7U
  # The profile covers this ID and every keychain group of the team, so the helper needs no App ID of its own.
  id=com.churchpolished.screens
  work=$(mktemp -d "${TMPDIR:-/tmp}/update-signer.XXXXXX")
  trap 'rm -rf "$work"' EXIT
  mkdir -p "$app/Contents/MacOS"
  cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>UpdateSigner</string><key>CFBundleIdentifier</key><string>$id</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleName</key><string>UpdateSigner</string><key>LSBackgroundOnly</key><true/></dict></plist>
PLIST
  cat > "$work/entitlements.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>com.apple.application-identifier</key><string>$team.$id</string><key>com.apple.developer.team-identifier</key><string>$team</string><key>keychain-access-groups</key><array><string>$team.com.churchpolished.update-signing</string></array></dict></plist>
PLIST
  cp "$screens/Contents/embedded.provisionprofile" "$app/Contents/embedded.provisionprofile"
  xcrun swiftc -parse-as-library -O "$source" -o "$work/UpdateSigner"
  mv "$work/UpdateSigner" "$app/Contents/MacOS/UpdateSigner"
  identity=$(security find-identity -v -p codesigning | awk -v team="$team" '/Developer ID Application/ && index($0, team) { print $2; exit }')
  codesign --force --options runtime --timestamp=none --entitlements "$work/entitlements.plist" --sign "$identity" "$app" 2>/dev/null
fi
"$app/Contents/MacOS/UpdateSigner" "$@"
