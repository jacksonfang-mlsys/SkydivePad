#!/bin/sh
# Build and install the control-gallery test fixture.
cd "$(dirname "$0")"
UDID=${UDID:-$(cat "$(dirname "$0")/.udid" 2>/dev/null)}
[ -n "$UDID" ] || { echo "Set UDID=<your iPad id> (see: xcrun devicectl list devices) or write it to app/.udid"; exit 1; }
xcodegen generate -q
xcodebuild -project SkydivePad.xcodeproj -scheme SkydiveGallery -destination "id=$UDID" -derivedDataPath build \
  -xcconfig Local.xcconfig -allowProvisioningUpdates build > build_gallery.log 2>&1
if ! grep -q 'BUILD SUCCEEDED' build_gallery.log; then grep -E ' error: ' build_gallery.log | sort -u | cut -c1-300 | head -20; echo BUILD FAILED; exit 1; fi
echo BUILD SUCCEEDED
xcrun devicectl device install app --device "$UDID" build/Build/Products/Debug-iphoneos/SkydiveGallery.app 2>&1 | grep -iE 'error|installed' | head -3
