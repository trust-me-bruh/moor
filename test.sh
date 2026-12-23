#!/bin/bash
# Runs the unit tests. Needs the same as build.sh: Xcode or its Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

options=()
# Swift finds its testing plugin in Xcode, but not always in the Command Line Tools.
plugin="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [ -d "$plugin" ]; then options=(-Xswiftc -plugin-path -Xswiftc "$plugin"); fi
swift test ${options[@]+"${options[@]}"} "$@"
