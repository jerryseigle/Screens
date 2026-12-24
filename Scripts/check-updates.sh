#!/bin/bash
# Updates a test copy of Screens for real, from a list of versions served on this computer. The copy has its own ID,
# signing key and folder, so installed copies of Screens, their library and the real signing key are never touched.
# Pass the Debug build's products folder when it isn't build/mac. Set PICTURES to a folder to keep pictures of the window.
set -euo pipefail
cd "$(dirname "$0")/.."
products=${1:-"$PWD/build/mac/Build/Products/Debug"}
tools=$(find build -path '*artifacts/sparkle/Sparkle/bin' -maxdepth 7 | head -1)
identity=$(security find-identity -v -p codesigning | awk '/Apple Development/ { print $2; exit }')
[ -n "$identity" ] || identity=-
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-update-check.XXXXXX")
id=com.churchpolished.screens.update-check
port=8797
server=
trap '[ -z "$server" ] || kill "$server" 2>/dev/null || true; rm -rf "$scratch"; defaults delete $id 2>/dev/null || true' EXIT
mkdir "$scratch/feed" "$scratch/new"

# A signing key only this run knows.
openssl genpkey -algorithm ed25519 -outform DER -out "$scratch/key.der"
tail -c 32 "$scratch/key.der" | base64 > "$scratch/key"
public=$(openssl pkey -inform DER -in "$scratch/key.der" -pubout -outform DER | tail -c 32 | base64)

app="$scratch/Test.app"
ditto "$products/Screens.app" "$app"
plist="$app/Contents/Info.plist"
edit() { /usr/libexec/PlistBuddy -c "$1" "$2"; }
edit "Set CFBundleIdentifier $id" "$plist"
edit "Set SUPublicEDKey $public" "$plist"
# The copy never takes sign-ins or services meant for the real app.
for key in CFBundleURLTypes CFBundleDocumentTypes UTExportedTypeDeclarations; do edit "Delete $key" "$plist"; done
xcrun swiftc -parse-as-library -module-name UpdateChecks -I "$products" -F "$products" -Xlinker -rpath -Xlinker @executable_path -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    Tests/Updates/UpdateChecks.swift "$app/Contents/MacOS/Screens.debug.dylib" -o "$app/Contents/MacOS/Screens"
rm -f "$app/Contents/embedded.provisionprofile"
codesign --force --deep --sign "$identity" "$app" 2>/dev/null

# The new version: a stand-in that only notes that it was opened.
new="$scratch/new/Test.app"
mkdir -p "$new/Contents/MacOS"
cp "$plist" "$new/Contents/Info.plist"
edit "Set CFBundleShortVersionString 9.9.9" "$new/Contents/Info.plist"
edit "Set CFBundleVersion 9999" "$new/Contents/Info.plist"
xcrun clang Tests/Updates/NewVersion.c -o "$new/Contents/MacOS/Screens"
codesign --force --sign "$identity" "$new" 2>/dev/null
ditto -c -k --sequesterRsrc --keepParent "$new" "$scratch/feed/new.zip"
{ cat "$scratch/feed/new.zip"; echo changed; } > "$scratch/feed/wrong.zip"

printf '## 9.9.9\n- The newest change & a <second> thought.\n## 9.9.8\n- One you missed.\n## 0.0.1\n- One you have.\n' > "$scratch/notes.txt"
sign() { "$tools/sign_update" --ed-key-file "$scratch/key" "$@"; }
list() { # name, build, file
  python3 Scripts/make-update-feed.py 9.9.9 "$2" "http://localhost:$port/$3" "$(stat -f %z "$scratch/feed/$3")" "$(sign -p "$scratch/feed/new.zip")" "$scratch/notes.txt" "$scratch/feed/$1"
  sign "$scratch/feed/$1" > /dev/null
}
list good.xml 9999 new.zip
list same.xml 1 new.zip
list wrong-file.xml 9999 wrong.zip
sed 's/The newest change/Something else/' "$scratch/feed/good.xml" > "$scratch/feed/changed.xml"

python3 -m http.server $port --bind 127.0.0.1 --directory "$scratch/feed" > "$scratch/server.log" 2>&1 &
server=$!
SCREENS_UPDATE_FEED="http://localhost:$port/mac.xml" UPDATE_FOLDER="$scratch/feed" "$app/Contents/MacOS/Screens" --screens-ui-test
for _ in $(seq 60); do [ -f "$scratch/opened" ] && break; sleep 0.5; done
[ -f "$scratch/opened" ] || { echo "FAILED: The new version didn't open."; exit 1; }
[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$plist")" = 9.9.9 ] || { echo "FAILED: The new version isn't in place."; exit 1; }
echo "Verified a whole update: downloaded, checked, put in place and opened again as the new version."
