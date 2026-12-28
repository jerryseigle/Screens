#!/bin/bash
# Puts out a new version of Screens for Mac. Two steps, so nothing reaches anyone until it has been tried:
#
#   Scripts/release-mac.sh build 1.1.0      raises the version, builds it, has Apple notarize it and signs the update
#   Scripts/release-mac.sh publish 1.1.0    puts it where copies of Screens, the website and GitHub find it
#
# A beta is the same with a name such as 1.5.0-beta.1. It goes only on the website's versions page and GitHub, for people
# who choose it: installed copies and the usual download stay on the newest finished version.
#
# Write what's new in Apple/Resources/WhatsNew.txt before building. Commit and push between the two steps, because
# GitHub's release points at that commit. The key that signs updates is in this Mac's data protection
# keychain, used only through Scripts/update-signer.sh, and must never be in a file here. Without it, no copy of Screens accepts an update.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
step=${1:-} version=${2:-}
[[ $step =~ ^(build|publish)$ && $version =~ ^[0-9]+\.[0-9]+\.[0-9]+(-beta\.[0-9]+)?$ ]] || { sed -n '2,13p' "$0"; exit 64; }
# The version a beta will become, and what the app calls the beta.
base=${version%%-*} beta=
[ "$base" = "$version" ] || beta="beta ${version##*.}"

project=Screens.xcodeproj/project.pbxproj
notes=Apple/Resources/WhatsNew.txt
out=$root/build/release-$version
zip=$out/ChurchPolished-Screens-macOS.zip
feed=$out/mac.xml
team=AUHDQD4C7U
key_account=churchpolished-screens
site=https://app.churchpolished.com
bucket=screens-churchpolished-downloads
service=${SCREENS_CLOUD_SERVICE:-$root/../Screens-cloud-service}
website=${CHURCHPOLISHED_WEBSITE:-$root/../churchpolished-company/website/public}
profile=${SCREENS_CLOUDFLARE_PROFILE:-churchsimply}

say() { printf '\n%s\n' "$*"; }
stop() { echo "$*" >&2; exit 1; }
setting() { sed -n "s/.*$1 = \(.*\);/\1/p" "$project" | sort -u; }

python3 Scripts/make-update-feed.py --notes "$base" "$notes" > /dev/null

if [ "$step" = build ]; then
  [ -f Vendor/NDI/libndi.dylib ] || stop "NDI's library is missing from Vendor/NDI, so this copy would have no NDI."
  [ ! -e "$zip" ] || stop "$version was already built in $out. Move that folder away to build it again."
  mkdir -p "$out"
  # Every build has a higher number than the last, which is how a copy of a beta knows the finished version is newer.
  build=$(( $(setting CURRENT_PROJECT_VERSION) + 1 ))
  sed -i '' "s/MARKETING_VERSION = .*;/MARKETING_VERSION = $base;/; s/CURRENT_PROJECT_VERSION = .*;/CURRENT_PROJECT_VERSION = $build;/" "$project"
  say "Building Screens $version ($(setting CURRENT_PROJECT_VERSION))"
  xcodebuild archive -project Screens.xcodeproj -scheme Screens -configuration Release -destination 'generic/platform=macOS' \
    -archivePath "$out/Screens-mac.xcarchive" DEVELOPMENT_TEAM=$team CODE_SIGN_STYLE=Automatic SCREENS_BETA="$beta" -allowProvisioningUpdates > "$out/mac-archive.log" 2>&1 \
    || { grep -E 'error:' "$out/mac-archive.log" | sort -u; stop "The build failed. See $out/mac-archive.log"; }
  cat > "$out/mac.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>method</key><string>developer-id</string><key>destination</key><string>upload</string><key>signingStyle</key><string>automatic</string><key>teamID</key><string>$team</string></dict></plist>
PLIST
  say "Sending it to Apple to be notarized"
  xcodebuild -exportArchive -archivePath "$out/Screens-mac.xcarchive" -exportOptionsPlist "$out/mac.plist" -allowProvisioningUpdates > "$out/mac-export.log" 2>&1 \
    || { tail -20 "$out/mac-export.log"; stop "Apple didn't take the upload. See $out/mac-export.log"; }
  tries=0
  until xcodebuild -exportNotarizedApp -archivePath "$out/Screens-mac.xcarchive" -exportPath "$out/notarized" > "$out/notary.log" 2>&1; do
    tries=$((tries + 1))
    [ $tries -lt 60 ] || { tail -20 "$out/notary.log"; stop "Apple hasn't finished after 30 minutes. See $out/notary.log"; }
    sleep 30
  done
  rm -rf "$out/zip"; mkdir "$out/zip"
  ditto "$out/notarized/Screens.app" "$out/zip/ChurchPolished Screens.app"
  [ -f "$out/zip/ChurchPolished Screens.app/Contents/Frameworks/libndi.dylib" ] || stop "The finished app has no NDI in it, so it can't go out."
  xcrun stapler validate -q "$out/zip/ChurchPolished Screens.app"
  spctl --assess --type execute "$out/zip/ChurchPolished Screens.app"
  ditto -c -k --sequesterRsrc --keepParent "$out/zip/ChurchPolished Screens.app" "$zip"

  if [ -n "$beta" ]; then
    say "Screens $version is ready in $out. Nobody has it yet."
    echo "Try it, commit and push, then run: Scripts/release-mac.sh publish $version"
    exit 0
  fi

  say "Signing the update"
  tools=$(find build -path '*artifacts/sparkle/Sparkle/bin' -maxdepth 7 2>/dev/null | head -1)
  [ -x "$tools/sign_update" ] || stop "Sparkle's tools aren't here. Build Screens into build/check once first."
  tools=$root/$tools
  app="$out/zip/ChurchPolished Screens.app/Contents"
  signer() { Scripts/update-signer.sh "${app%/Contents}" $key_account "$@"; }
  [ "$(signer public)" = "$(/usr/libexec/PlistBuddy -c 'Print SUPublicEDKey' "$app/Info.plist")" ] \
    || stop "The key in this Mac's Keychain isn't the one Screens trusts, so no copy would accept this update."
  python3 Scripts/make-update-feed.py "$version" "$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$app/Info.plist")" "$site/updates/mac/$version.zip" \
    "$(stat -f %z "$zip")" "$(signer sign "$tools/sign_update" -p "$zip")" "$notes" "$out/unsigned.xml"
  # Sparkle signs a list inside the file, and only when its name ends in .xml.
  signer sign "$tools/sign_update" "$out/unsigned.xml"
  grep -q '^edSignature: ' "$out/unsigned.xml" || stop "The list of versions isn't signed, so no copy would accept it."
  mv "$out/unsigned.xml" "$feed"
  say "Screens $version is ready in $out. Nobody has it yet."
  echo "Try it, commit and push, then run: Scripts/release-mac.sh publish $version"
  exit 0
fi

# Publishing: everything is checked first, and the record that points people at it goes last.
[ -f "$zip" ] && { [ -n "$beta" ] || [ -f "$feed" ]; } || stop "Build $version first."
[ "$(setting MARKETING_VERSION)" = "$base" ] || stop "The project is at $(setting MARKETING_VERSION), not $base."
[ -z "$(git status --porcelain)" ] || stop "Commit everything first, so GitHub's release is the code people get."
commit=$(git rev-parse HEAD)
[ -n "$(git branch -r --contains "$commit")" ] || stop "Push this commit first."
cd "$service"
wrangler() { npx wrangler "$@" --profile "$profile"; }
if curl -sf -o /dev/null -I "$site/updates/mac/$version.zip"; then
  [ "$(curl -s "$site/updates/mac/$version.zip" | shasum -a 256)" = "$(shasum -a 256 < "$zip")" ] || stop "A different $version is already out. Raise the version."
fi
if [ -n "$beta" ]; then say "This offers Screens $version on the website's versions page and GitHub. Installed copies don't get it."
else say "This gives Screens $version to everyone: installed copies, the website's button and GitHub."; fi
python3 "$root/Scripts/make-update-feed.py" --notes "$base" "$root/$notes"
# The versions page's list is read first, so a version is only ever added to it.
curl -sf "$site/updates/mac/versions" -o "$out/versions-before.json" || stop "The list of versions couldn't be read, so nothing was put out."
grep -q '"version"' "$out/versions-before.json" || stop "The list of versions online is empty. Put the earlier ones in it first."
python3 "$root/Scripts/make-version-list.py" "$out/versions-before.json" "$version" "$(stat -f %z "$zip")" "$(date +%F)" "$root/$notes" "$out/versions.json"
if [ "${3:-}" != --yes ]; then
  read -r -p "Put it out? Type the version to confirm: " answer
  [ "$answer" = "$version" ] || stop "Nothing was put out."
fi
wrangler r2 object put "$bucket/releases/$version.zip" --remote --content-type application/zip --file "$zip"
[ "$(curl -sf "$site/updates/mac/$version.zip" | shasum -a 256)" = "$(shasum -a 256 < "$zip")" ] || stop "The file at $site/updates/mac/$version.zip isn't the one that was built, so nobody was told about it."
list_version() { wrangler r2 object put "$bucket/updates/versions.json" --remote --content-type application/json --file "$out/versions.json"; }
if [ -n "$beta" ]; then
  list_version
  cd "$root"
  python3 Scripts/make-update-feed.py --notes "$base" "$notes" > "$out/notes.md"
  gh release create "v$version" "$zip" --target "$commit" --title "Screens $base $beta for Mac" --notes-file "$out/notes.md" --prerelease --latest=false
  say "Screens $version is on the versions page. Nobody else gets it."
  exit 0
fi
wrangler r2 object put "$bucket/updates/mac.xml" --remote --content-type application/rss+xml --file "$feed"
printf '{"version":"%s","file":"releases/%s.zip"}' "$version" "$version" > "$out/mac.json"
wrangler r2 object put "$bucket/updates/mac.json" --remote --content-type application/json --file "$out/mac.json"
list_version
curl -sf "$site/updates/mac" | cmp - "$feed" || stop "The list of versions online isn't the one that was signed."
cd "$root"
python3 Scripts/make-update-feed.py --notes "$version" "$notes" > "$out/notes.md"
gh release create "v$version" "$zip" --target "$commit" --title "Screens $version for Mac" --notes-file "$out/notes.md" --latest
say "Screens $version is out."
# The small text under the website's download buttons says which version they give. The website is in a private project.
if [ -d "$website" ]; then
  grep -rlE 'Version [0-9]+\.[0-9]+\.[0-9]+' "$website" --include='*.html' | while read -r page; do
    sed -i '' -E "s/Version [0-9]+\.[0-9]+\.[0-9]+, [0-9]+ MB/Version $version, $(( ($(stat -f %z "$zip") + 500000) / 1000000 )) MB/g; s/Version [0-9]+\.[0-9]+\.[0-9]+/Version $version/g" "$page"
  done
  echo "The website's pages now say $version. Commit them in that project, push, and put the website online."
else
  echo "The website isn't at $website, so change its version there by hand."
fi
