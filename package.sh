#!/bin/zsh
# Builds the app and puts it in dist/SmartLampMusicSync-<version>.dmg.
# For a download that opens on other Macs, set both:
#   SIGN_IDENTITY   "Developer ID Application: ..." certificate name
#   NOTARY_PROFILE  profile saved with `xcrun notarytool store-credentials`
set -e
cd "${0:A:h}"
./build.sh
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
dmg="dist/SmartLampMusicSync-$version.dmg"
folder="$(mktemp -d)"
chmod 755 "$folder"
cp -R SmartLampMusicSync.app "$folder/"
ln -s /Applications "$folder/Applications"
mkdir -p dist
hdiutil create -volname "Smart Lamp Music Sync" -srcfolder "$folder" -fs HFS+ -format UDZO -ov -quiet "$dmg"
if [[ -n "$SIGN_IDENTITY" ]]; then codesign -s "$SIGN_IDENTITY" ${SIGN_TIMESTAMP:---timestamp} "$dmg"; fi
if [[ -n "$NOTARY_PROFILE" ]]; then
  xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$dmg"
else
  echo "Not notarized: other Macs will block this download."
fi
shasum -a 256 "$dmg"
