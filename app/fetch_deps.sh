#!/bin/sh
# Downloads the speech model and the prebuilt speech libraries (about 290 MB) into app/Models and app/Vendor.
# They are too large for the git repository, so they are attached to the GitHub release instead.
#
#   Models/sense_voice.int8.onnx, tokens.txt   SenseVoice-Small, as packaged by sherpa-onnx
#                                              (sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2024-07-17)
#   Models/silero_vad.onnx                     Silero VAD
#   Vendor/libsherpa-onnx.a, include/          sherpa-onnx v2.0.4 built with its build-ios.sh, static libraries merged with libtool
#   Vendor/onnxruntime.xcframework             the ONNX Runtime that build-ios.sh downloads
set -e
cd "$(dirname "$0")"
REPO=${REPO:-jacksonfang-mlsys/SkydivePad}
TAG=${TAG:-v0.1.0}
F=SkydivePad-deps.tar.gz
if [ -f Models/sense_voice.int8.onnx ] && [ -f Vendor/libsherpa-onnx.a ]; then echo "Models and Vendor are already here."; exit 0; fi
if command -v gh >/dev/null 2>&1 && gh release download "$TAG" --repo "$REPO" --pattern "$F" --clobber 2>/dev/null; then :
else curl -fL -o "$F" "https://github.com/$REPO/releases/download/$TAG/$F"; fi
tar -xzf "$F" && rm -f "$F"
ls Models Vendor
