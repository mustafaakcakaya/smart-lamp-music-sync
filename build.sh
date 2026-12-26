#!/bin/zsh
# Builds HueMuzik.app next to this script.
set -e
cd "${0:A:h}"
mkdir -p HueMuzik.app/Contents/MacOS
cp Info.plist HueMuzik.app/Contents/Info.plist
swiftc -O -target "$(uname -m)-apple-macos14.4" main.swift -o HueMuzik.app/Contents/MacOS/HueMuzik
codesign -s - -f HueMuzik.app
