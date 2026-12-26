#!/bin/zsh
# Builds SmartLampMusicSync.app next to this script, for Apple silicon and Intel.
# SIGN_IDENTITY picks a signing certificate; without it the app is signed for this Mac only.
set -e
cd "${0:A:h}"
app=SmartLampMusicSync.app
work="$(mktemp -d)"
swiftc -O -target arm64-apple-macos14.4 Sources/*.swift -o "$work/arm64" &
swiftc -O -target x86_64-apple-macos14.4 Sources/*.swift -o "$work/x86_64"
wait $!
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
lipo -create "$work/arm64" "$work/x86_64" -o "$app/Contents/MacOS/SmartLampMusicSync"
cp Resources/Info.plist "$app/Contents/"
cp -R Resources/AppIcon.icns Resources/*.lproj "$app/Contents/Resources/"
if [[ -n "$SIGN_IDENTITY" ]]; then
  codesign -s "$SIGN_IDENTITY" -f --options runtime ${SIGN_TIMESTAMP:---timestamp} "$app"
else
  codesign -s - -f --options runtime "$app"
fi
codesign --verify --strict "$app"
