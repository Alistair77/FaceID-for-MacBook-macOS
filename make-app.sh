#!/bin/zsh
# Builds FaceLock.app so macOS gives it its own Camera and Accessibility permissions.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release 2>&1 | grep -v "search path" | tail -1
app=build/FaceLock.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp .build/release/facelock "$app/Contents/MacOS/facelock"
cp Info.plist "$app/Contents/Info.plist"
mkdir -p "$app/Contents/Resources" && cp Icon/AppIcon.icns "$app/Contents/Resources/"
cp -R Model/SFace.mlpackage "$app/Contents/Resources/"
# The hardened runtime stops other programs injecting code into FaceLock or reading its memory.
# A fixed local certificate keeps macOS permissions (Camera, Accessibility) across rebuilds; ad-hoc is the fallback.
identity="FaceLock Local Signing"
if security find-identity -p codesigning | grep -q "$identity"; then
  codesign --force --options runtime --entitlements FaceLock.entitlements --sign "$identity" "$app"
else
  echo "warning: '$identity' certificate not found, signing ad-hoc (permissions reset on every rebuild)"
  codesign --force --options runtime --entitlements FaceLock.entitlements --sign - "$app"
fi
# Install: one copy in /Applications (the login item points there), then restart it.
dest=/Applications/FaceLock.app
pkill -f "FaceLock.app/Contents/MacOS/facelock" || true
rm -rf "$dest"
ditto "$app" "$dest"
rm -rf "$app"
open "$dest"
echo "installed $dest"
