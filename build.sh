#!/bin/zsh
# Builds NotaLambasi.app next to this script.
set -e
cd "${0:A:h}"
mkdir -p NotaLambasi.app/Contents/MacOS
cp Info.plist NotaLambasi.app/Contents/Info.plist
swiftc -O -target "$(uname -m)-apple-macos14.4" main.swift -o NotaLambasi.app/Contents/MacOS/NotaLambasi
codesign -s - -f NotaLambasi.app
