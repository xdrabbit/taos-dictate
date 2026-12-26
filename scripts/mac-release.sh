#!/bin/bash
# Build TAOS for the Mac, signed with Developer ID, notarized by Apple and stapled,
# ready to download from taoslite.com. Run on Ada.
#   scripts/mac-release.sh [out-dir]
# Needs: the "Developer ID Application" certificate in the login keychain, and
# notary credentials saved as "taos-notary" (xcrun notarytool store-credentials).
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-/Volumes/Ada-2TB-ext/taos-dictate-build/mac-release}"
DD=/Volumes/Ada-2TB-ext/taos-dictate-build/ddmac-devid
mkdir -p "$OUT"

xcodegen generate -q
xcodebuild -project TaosDictate.xcodeproj -scheme TaosMac -configuration Release \
  -derivedDataPath "$DD" -destination "generic/platform=macOS" ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" DEVELOPMENT_TEAM=5T5U7YF7HP \
  PROVISIONING_PROFILE_SPECIFIER="" OTHER_CODE_SIGN_FLAGS="--timestamp" \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  clean build | grep -E "error:|BUILD" || true

APP="$DD/Build/Products/Release/TAOS Dictate.app"
codesign --verify --strict --deep "$APP"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$APP/Contents/Info.plist")

rm -rf "$OUT/TAOS Dictate.app"; ditto "$APP" "$OUT/TAOS Dictate.app"
ZIP="$OUT/TAOS-Dictate-$VERSION-$BUILD.zip"
rm -f "$ZIP"; ditto -c -k --keepParent "$OUT/TAOS Dictate.app" "$ZIP"

xcrun notarytool submit "$ZIP" --keychain-profile taos-notary --wait
xcrun stapler staple "$OUT/TAOS Dictate.app"
# Re-zip with the ticket stapled, so it opens offline too.
rm -f "$ZIP"; ditto -c -k --keepParent "$OUT/TAOS Dictate.app" "$ZIP"

spctl --assess --type execute --verbose "$OUT/TAOS Dictate.app"
echo "Ready: $ZIP"
