#!/bin/bash
# Checks that Info.plist has a higher version than another commit does. GitHub runs it on every pull request.
# Compares with develop unless you name another commit: ./check-version.sh [commit]
set -euo pipefail
cd "$(dirname "$0")"

base="${1:-origin/develop}"
old="$(git show "$base:Info.plist")"
OLD="$old" python3 - <<'EOF'
import os, plistlib, re, sys

key = "CFBundleShortVersionString"
old = plistlib.loads(os.environ["OLD"].encode())[key]
with open("Info.plist", "rb") as file:
    new = plistlib.load(file)[key]

if not re.fullmatch(r"\d+\.\d+\.\d+", new):
    sys.exit(f"The version in Info.plist is {new}, but it should have three numbers, such as 0.7.0.")

def parts(version):
    return ([int(part) for part in version.split(".")] + [0, 0])[:3]

if parts(new) <= parts(old):
    sys.exit(f"Raise the version in Info.plist. It is {new} here and {old} already on develop.\n"
             "Raise the middle number for a new feature (0.7.0 to 0.8.0), and the last one for a fix or other "
             "small change (0.7.0 to 0.7.1).")
print(f"The version goes from {old} to {new}.")
EOF
