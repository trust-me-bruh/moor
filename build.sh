#!/bin/bash
# Builds "build/Moor.app". Needs Xcode or its Command Line Tools (xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")"

app="build/Moor.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/Info.plist"
plutil -insert MoorBuildDate -date "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$app/Contents/Info.plist"
# The menus show the commit, marked when the build has changes that are not in it.
if commit="$(git rev-parse --short HEAD 2>/dev/null)"; then
    [ -z "$(git status --porcelain)" ] || commit="$commit + changes"
    plutil -insert MoorCommit -string "$commit" "$app/Contents/Info.plist"
fi
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos13.0" \
    Sources/*.swift -o "$app/Contents/MacOS/Moor"
codesign --force --sign - "$app"
echo "Built $PWD/$app"
