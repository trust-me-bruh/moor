#!/bin/bash
# Builds "build/Moor.app". Needs Xcode or its Command Line Tools (xcode-select --install).
# It runs on this Mac's kind of processor, or on Apple silicon and Intel with --universal.
set -euo pipefail
cd "$(dirname "$0")"

case "${1-}" in
    "") processors=("$(uname -m)") ;;
    --universal) processors=(arm64 x86_64) ;;
    *) echo "Usage: ./build.sh [--universal]" >&2; exit 1 ;;
esac

app="build/Moor.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"
cp Icon/Moor.icns "$app/Contents/Resources/Moor.icns"
# Info.plist sets the version once, as CFBundleShortVersionString. macOS also wants it as the build number.
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
plutil -insert CFBundleVersion -string "$version" "$app/Contents/Info.plist"
plutil -insert MoorBuildDate -date "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$app/Contents/Info.plist"
# The menus show the commit, marked when the build has changes that are not in it.
if commit="$(git rev-parse --short HEAD 2>/dev/null)"; then
    [ -z "$(git status --porcelain)" ] || commit="$commit + changes"
    plutil -insert MoorCommit -string "$commit" "$app/Contents/Info.plist"
fi
parts=()
for processor in "${processors[@]}"; do
    swiftc -O -swift-version 5 -target "$processor-apple-macos13.0" Sources/*.swift -o "build/Moor-$processor"
    parts+=("build/Moor-$processor")
done
lipo -create "${parts[@]}" -output "$app/Contents/MacOS/Moor"
rm "${parts[@]}"
signing="$HOME/Library/Application Support/Moor/signing"
if [ -e "$signing/moor.keychain-db" ]; then
    # With the certificate from setup-signing.sh, macOS sees every build as the same app and keeps its permissions.
    security unlock-keychain -p "$(cat "$signing/password")" "$signing/moor.keychain-db"
    codesign --force --keychain "$signing/moor.keychain-db" --sign "Moor Signing" "$app"
else
    # Signed for this Mac only, and macOS sees every build as a different app.
    codesign --force --sign - "$app"
fi
echo "Built $PWD/$app"
