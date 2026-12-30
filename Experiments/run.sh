#!/bin/bash
# Throwaway experiment. Only for GitHub's Macs: it switches desktops and changes permissions.
[ -n "${GITHUB_ACTIONS-}" ] || { echo "GitHub only"; exit 1; }
cd "$(dirname "$0")"; sw_vers; csrutil status
make_app() {
    mkdir -p "$1.app/Contents/MacOS"
    cat > "$1.app/Contents/Info.plist" <<P
<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>test.$1</string><key>CFBundleExecutable</key><string>Probe</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>
P
    cp Probe "$1.app/Contents/MacOS/Probe"; codesign --force --sign - "$1.app"
}
swiftc -swift-version 5 Probe.swift -o Probe || exit 1
make_app Allowed; make_app Plain
db="/Library/Application Support/com.apple.TCC/TCC.db"
for s in kTCCServiceAccessibility kTCCServiceScreenCapture; do
    sudo sqlite3 "$db" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier_type,indirect_object_identifier,flags) values('$s','test.Allowed',0,2,4,1,0,'UNUSED',0);" || sudo sqlite3 "$db" .schema
done
p() { local app=$1; shift; : > /tmp/out; perl -e 'alarm shift; exec @ARGV' 400 open -W -n --stdout /tmp/out --stderr /tmp/out "$PWD/$app.app" --args "$@"; cat /tmp/out; }
shot() { screencapture -x "$RUNNER_TEMP/shots/$1.png"; }
mkdir -p "$RUNNER_TEMP/shots"
p Allowed raw
p Allowed add 2
shot added
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
sudo xattr -dr com.apple.quarantine "/Applications/Google Chrome.app"
page() { "$chrome" --user-data-dir=/tmp/chrome --no-first-run --no-default-browser-check --new-window "data:text/html,<title>$1</title><h1>$1</h1>" >/dev/null 2>&1 & sleep 6; }
for n in 1 2 3; do
    p Allowed go $((n - 1))
    page "Chrome$n"
    echo "$n" > "/tmp/Text$n.txt"; open -a TextEdit "/tmp/Text$n.txt"; sleep 3
    shot "desktop$n"
done
case "$1" in chrome) b=com.google.Chrome ;; *) b=com.apple.TextEdit ;; esac
p Allowed names
p Allowed map com.google.Chrome com.apple.TextEdit
p Plain map com.google.Chrome com.apple.TextEdit
p Allowed scan $b
p Allowed jump $b finder 1 activate front+key
p Allowed jump $b finder 4 token menu
p Allowed jump $b self 1 activate front+key
p Allowed jump $b self 4 token menu
p Allowed go 1; p Allowed fullscreen $b; shot full
p Allowed names
p Allowed jump $b finder 2 token menu
echo "With automatic rearranging off"
defaults write com.apple.dock mru-spaces -bool false; killall Dock; sleep 4
p Allowed jump $b finder 1 token
p Allowed names
