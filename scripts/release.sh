#!/bin/bash
# Builds the app as it would be shipped: Release, with Apple's Hardened Runtime (no code can be slipped into Bloub while
# it runs). Signing for other people's Macs (Developer ID + notarization) is not part of this: it needs the paid account.
#   scripts/release.sh [build folder] [more xcodebuild settings]
set -e
cd "$(dirname "$0")/.."
out="${1:-.build-release}"
xcodebuild -project Assistant.xcodeproj -scheme Assistant -configuration Release -derivedDataPath "$out" \
  ENABLE_HARDENED_RUNTIME=YES CODE_SIGN_ENTITLEMENTS="$PWD/scripts/release.entitlements" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  "${@:2}" build -quiet
app="$out/Build/Products/Release/Assistant.app"
codesign --verify --deep --strict "$app"
info="$(codesign -dv --entitlements - "$app" 2>&1)"
echo "$info" | grep -q "runtime" || { echo "NOT hardened"; exit 1; }
echo "$info" | grep -q "get-task-allow" && { echo "debugging is still allowed"; exit 1; }
if strings "$app/Contents/MacOS/Assistant" | grep -qE -- '-menuDemo|-layoutCode'; then echo "test switches are still inside"; exit 1; fi
echo "OK: $app"
