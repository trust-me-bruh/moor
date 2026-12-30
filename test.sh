#!/bin/bash
# Runs the unit tests. Needs the same as build.sh: Xcode or its Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

options=()
# Swift finds its testing plugin in Xcode, but not always in the Command Line Tools.
plugin="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [ -d "$plugin" ]; then options=(-Xswiftc -plugin-path -Xswiftc "$plugin"); fi
log="$(mktemp)"
trap 'rm -f "$log"' EXIT
run() {
    swift test ${options[@]+"${options[@]}"} "$@" 2>&1 | tee "$log"
    # A test that ends the process early does so without an error, so look for the line that a full run ends with.
    if ! grep -q "Test run with" "$log"; then
        echo "The tests stopped before the end." >&2
        exit 1
    fi
}
run --skip MenuClickTests --skip AppMenuBarTests --skip PreviewPopoverTests --skip ShelfDragTests "$@"
if [ -n "${GITHUB_ACTIONS-}" ]; then
    run --filter MenuClickTests
    # Moves the real pointer.
    run --filter ShelfDragTests
    # Waits for pictures of real windows, which can take too long while other tests keep the Mac busy.
    run --filter PreviewPopoverTests
    # Opens other apps and waits for them, which upsets the timing of the other tests.
    run --filter AppMenuBarTests
fi
