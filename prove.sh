#!/bin/bash
# Temporary: times what a slow app costs, with the limit as it was and as it is now.
cd "$(dirname "$0")/probe"
swiftc victim.swift -o Victim; swiftc time.swift -o Time
mkdir -p Victim.app/Contents/MacOS; cp Victim Victim.app/Contents/MacOS/
for limit in app all; do
    open -n Victim.app; sleep 5; pid="$(pgrep -nx Victim)"
    ./Time "$pid" $limit; kill -9 "$pid"; sleep 1
done
exit 0
