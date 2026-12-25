#!/bin/sh
# Builds an UNSIGNED SkydivePad.ipa in dist/. Users sign it themselves (Sideloadly, AltStore, Xcode, ...).
set -e
cd "$(dirname "$0")"
xcodegen generate -q
rm -rf build-release dist/Payload
xcodebuild -project SkydivePad.xcodeproj -scheme SkydivePad -configuration Release -sdk iphoneos -derivedDataPath build-release \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build > build-release.log 2>&1 || { grep -E ' error: ' build-release.log | head; echo BUILD FAILED; exit 1; }
mkdir -p dist/Payload
cp -R build-release/Build/Products/Release-iphoneos/SkydivePad.app dist/Payload/
(cd dist && rm -f SkydivePad-unsigned.ipa && zip -qry SkydivePad-unsigned.ipa Payload && rm -rf Payload)
ls -la dist/SkydivePad-unsigned.ipa
