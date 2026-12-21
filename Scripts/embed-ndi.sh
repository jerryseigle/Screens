#!/bin/sh
# Puts the NDI runtime inside Screens.app, as ProPresenter does, so a church installs nothing extra for NDI.
# The library comes from the NDI SDK for Apple (ndi.video), which the developer downloads and accepts the license
# for. It is copied at build time and never committed to the repository. NDI® is a registered trademark of
# Vizrt NDI AB.
resources="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}"
# NDI's license notices go inside the app with the library they cover.
copy_notices() {
  for license in "$1/libndi_licenses.txt" "$1/NDI SDK License Agreement.pdf" "$1/../../licenses/libndi_licenses.txt" "$1/../../NDI SDK License Agreement.pdf"; do
    [ -f "$license" ] && cp -f "$license" "$resources/" 2>/dev/null
  done
}
if [ "$PLATFORM_NAME" != "macosx" ]; then
  # iPhone and iPad link the library into Screens itself (Config/Screens.xcconfig); only devices get it, because the
  # library has no slice for Apple silicon simulators.
  [ "$PLATFORM_NAME" = "iphoneos" ] || exit 0
  for candidate in "${SRCROOT}/Vendor/NDI/libndi_ios.a" "${NDI_SDK_DIR}/lib/iOS/libndi_ios.a" "/Library/NDI SDK for Apple/lib/iOS/libndi_ios.a"; do
    if [ -f "$candidate" ]; then copy_notices "$(dirname "$candidate")"; exit 0; fi
  done
  exit 0
fi
destination="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}"
for candidate in "${SRCROOT}/Vendor/NDI/libndi.dylib" "${NDI_SDK_DIR}/lib/macOS/libndi.dylib" "/Library/NDI SDK for Apple/lib/macOS/libndi.dylib"; do
  if [ -f "$candidate" ]; then
    mkdir -p "$destination"
    cp -f "$candidate" "$destination/libndi.dylib"
    install_name_tool -id "@rpath/libndi.dylib" "$destination/libndi.dylib" 2>/dev/null || true
    if [ -n "${EXPANDED_CODE_SIGN_IDENTITY}" ] && [ "${CODE_SIGNING_ALLOWED}" != "NO" ]; then
      codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY}" --timestamp=none "$destination/libndi.dylib"
    fi
    copy_notices "$(dirname "$candidate")"
    echo "Embedded the NDI runtime from $candidate"
    exit 0
  fi
done
echo "note: The NDI SDK for Apple is not installed, so NDI is not built into this copy. Screens still uses an NDI runtime installed on the Mac."
