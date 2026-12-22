#!/bin/bash
# Builds "build/Moor.app". Needs Xcode or its Command Line Tools (xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")"

app="build/Moor.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/Info.plist"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos13.0" \
    Sources/*.swift -o "$app/Contents/MacOS/Moor"
codesign --force --sign - "$app"
echo "Built $PWD/$app"
