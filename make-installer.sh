#!/bin/bash
# Builds "build/Moor.dmg", the disk image people download to install Moor without building it.
# It runs on Apple silicon and Intel Macs. Needs the same as build.sh.
set -euo pipefail
cd "$(dirname "$0")"

./build.sh --universal
codesign --verify --strict --all-architectures build/Moor.app
signature="$(codesign --display --verbose=2 build/Moor.app 2>&1)"
if ! grep -q "^Authority=Moor Signing$" <<< "$signature"; then
    echo "Note: this build is not signed with the certificate from setup-signing.sh, so do not publish it."
    echo "People who update to it would have to allow window previews again."
fi

contents="$(mktemp -d)"
trap 'rm -rf "$contents"' EXIT
chmod 755 "$contents"
ditto build/Moor.app "$contents/Moor.app"
ln -s /Applications "$contents/Applications"
cp "Installer/Read me first.txt" "$contents/"
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
hdiutil create -quiet -ov -fs HFS+ -format UDZO -volname "Moor $version" -srcfolder "$contents" build/Moor.dmg
hdiutil verify -quiet build/Moor.dmg
echo "Built $PWD/build/Moor.dmg, version $version"
