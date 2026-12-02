#!/bin/sh
# Puts the NDI runtime inside Screens.app, as ProPresenter does, so a church installs nothing extra for NDI.
# The library comes from the NDI SDK for Apple (ndi.video), which the developer downloads and accepts the license
# for. It is copied at build time and never committed to the repository. NDI® is a registered trademark of
# Vizrt NDI AB.
[ "$PLATFORM_NAME" = "macosx" ] || exit 0
destination="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}"
for candidate in "${NDI_SDK_DIR}/lib/macOS/libndi.dylib" "/Library/NDI SDK for Apple/lib/macOS/libndi.dylib" "${SRCROOT}/Vendor/NDI/libndi.dylib"; do
  if [ -f "$candidate" ]; then
    mkdir -p "$destination"
    cp -f "$candidate" "$destination/libndi.dylib"
    install_name_tool -id "@rpath/libndi.dylib" "$destination/libndi.dylib" 2>/dev/null || true
    if [ -n "${EXPANDED_CODE_SIGN_IDENTITY}" ] && [ "${CODE_SIGNING_ALLOWED}" != "NO" ]; then
      codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY}" --timestamp=none "$destination/libndi.dylib"
    fi
    for license in "$(dirname "$candidate")/../../licenses/libndi_licenses.txt" "$(dirname "$candidate")/../../NDI SDK License Agreement.pdf"; do
      [ -f "$license" ] && cp -f "$license" "${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/" 2>/dev/null
    done
    echo "Embedded the NDI runtime from $candidate"
    exit 0
  fi
done
echo "note: The NDI SDK for Apple is not installed, so NDI is not built into this copy. Screens still uses an NDI runtime installed on the Mac."
