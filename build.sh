#!/bin/zsh
# Builds SmartLampMusicSync.app next to this script.
set -e
cd "${0:A:h}"
mkdir -p SmartLampMusicSync.app/Contents/MacOS
cp Info.plist SmartLampMusicSync.app/Contents/Info.plist
swiftc -O -target "$(uname -m)-apple-macos14.4" main.swift -o SmartLampMusicSync.app/Contents/MacOS/SmartLampMusicSync
codesign -s - -f SmartLampMusicSync.app
