#!/bin/zsh
# Draws every screen of the app to PNG files: tools/snapshots.sh <folder>
set -e
cd "${0:A:h}/.."
out="${1:?folder}"; mkdir -p "$out"
work="$(mktemp -d)"
swiftc -D SNAPSHOTS -target "$(uname -m)-apple-macos14.4" Sources/*.swift tools/Snapshots.swift -o "$work/snapshots"
"$work/snapshots" "$out"
