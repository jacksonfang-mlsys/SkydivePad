#!/bin/sh
# Build, install on the connected iPad. Local.xcconfig holds DEVELOPMENT_TEAM (not committed).
cd "$(dirname "$0")"
UDID=${UDID:-$(cat "$(dirname "$0")/.udid" 2>/dev/null)}
[ -n "$UDID" ] || { echo "Set UDID=<your iPad id> (see: xcrun devicectl list devices) or write it to app/.udid"; exit 1; }
xcodegen generate -q
xcodebuild -project SkydivePad.xcodeproj -scheme SkydivePad -destination "id=$UDID" -derivedDataPath build \
  -xcconfig Local.xcconfig -allowProvisioningUpdates build > build.log 2>&1
if ! grep -q 'BUILD SUCCEEDED' build.log; then grep -E ' error: ' build.log | sort -u | cut -c1-300 | head -20; echo BUILD FAILED; exit 1; fi
echo BUILD SUCCEEDED
[ "$1" = "noinstall" ] && exit 0
xcrun devicectl device install app --device "$UDID" build/Build/Products/Debug-iphoneos/SkydivePad.app 2>&1 | grep -iE 'error|installed' | head -3
