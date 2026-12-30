#!/bin/bash
# Temporary: takes fixes out again to show that the tests notice. Never fails itself.
cd "$(dirname "$0")"
sed -i '' 's/store\.rename(setup,/store.rename(store.active,/; s/store\.delete(setup)/store.delete(store.active)/' Sources/Setups.swift
sed -i '' '/NSApp.mainMenu = .editing/d' Tests/MenuTests.swift
perl -0pi -e 's/AXUIElementSetMessagingTimeout\(AXUIElementCreateSystemWide\(\), limit\)\n\s*return AXUIElementCreateApplication\(process\)/let app = AXUIElementCreateApplication(process)\n        AXUIElementSetMessagingTimeout(app, limit)\n        return app/' Sources/Previews.swift
sed -i '' '/quitOthers(olderOnly: true)/d' Sources/main.swift
git diff --stat
swift test --filter "changesTheSetup|pastesInto" 2>&1 | grep -E "✘|✔|error:"
swift test --filter pickingFrom 2>&1 | grep -E "✘|✔|error:"
./build.sh | tail -1
ditto build/Moor.app "$RUNNER_TEMP/Moor.app"
open build/Moor.app; sleep 10
open -n "$RUNNER_TEMP/Moor.app"; sleep 25
echo "PROVE open copies:"; pgrep -lf "Moor.app/Contents/MacOS/Moor"
exit 0
