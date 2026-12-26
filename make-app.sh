#!/bin/zsh
# Builds FaceLock.app so macOS gives it its own Camera and Accessibility permissions.
#   ./make-app.sh        for this Mac, installed in /Applications
#   ./make-app.sh dmg    for every MacBook (Apple silicon and Intel), as build/FaceLock.dmg
set -euo pipefail
cd "$(dirname "$0")"
app=build/FaceLock.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
if [[ "${1:-}" == dmg ]]; then
  for chip in arm64 x86_64; do
    swift build -c release --triple $chip-apple-macosx14.0 --scratch-path .build/$chip 2>&1 | grep -v "search path" | tail -1
  done
  lipo -create .build/{arm64,x86_64}/release/facelock -output "$app/Contents/MacOS/facelock"
else
  swift build -c release 2>&1 | grep -v "search path" | tail -1
  cp .build/release/facelock "$app/Contents/MacOS/facelock"
fi
cp Info.plist "$app/Contents/Info.plist"
cp Icon/AppIcon.icns LICENSE Model/LICENSE-SFace "$app/Contents/Resources/"
cp -R Model/SFace.mlpackage "$app/Contents/Resources/"
# The hardened runtime stops other programs injecting code into FaceLock or reading its memory.
# A fixed local certificate keeps macOS permissions (Camera, Accessibility) across updates; ad-hoc is the fallback.
identity="FaceLock Local Signing"
if ! security find-identity -p codesigning | grep -q "$identity"; then
  echo "warning: '$identity' certificate not found, signing ad-hoc (permissions reset on every rebuild)"
  identity=-
fi
codesign --force --options runtime --entitlements FaceLock.entitlements --sign "$identity" "$app"

if [[ "${1:-}" == dmg ]]; then
  disk=build/dmg
  rm -rf "$disk" build/FaceLock.dmg
  mkdir "$disk"
  mv "$app" "$disk/"
  ln -s /Applications "$disk/Applications"
  cp docs/first-open.txt "$disk/If your Mac won't open it.txt"
  hdiutil create -quiet -volname FaceLock -srcfolder "$disk" -format UDZO build/FaceLock.dmg
  rm -rf "$disk"
  echo "made build/FaceLock.dmg ($(du -h build/FaceLock.dmg | cut -f1 | tr -d ' '))"
  exit
fi
# Install: one copy in /Applications (the login item points there), then restart it.
dest=/Applications/FaceLock.app
pkill -f "FaceLock.app/Contents/MacOS/facelock" || true
rm -rf "$dest"
ditto "$app" "$dest"
rm -rf "$app"
open "$dest"
echo "installed $dest"
