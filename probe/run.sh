set +e
exec 2>&1
t() { perl -e 'alarm shift; exec @ARGV' "$@"; }
shot() { t 10 screencapture -x /tmp/s.png; sips -Z 1400 -s format jpeg -s formatOptions 45 /tmp/s.png --out /tmp/s.jpg >/dev/null; echo "SHOT $1 $(base64 -i /tmp/s.jpg | tr -d '\n')"; }
mkdir -p /tmp/page; cp probe/page.html /tmp/page/index.html
t 30 say -o /tmp/page/song.m4a --file-format=m4af "$(for i in $(seq 30); do echo "this is a rather long song that goes on and on, "; done)"
sips -z 300 300 -s format png Icon/Moor.icns --out /tmp/page/cover.png >/dev/null
swiftc probe/mouse.swift -o /tmp/mouse & ./build.sh & wait %1 %2; wait_=$?; echo "$SECONDS built"
sudo xattr -dr com.apple.quarantine "/Applications/Google Chrome.app"
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --user-data-dir=/tmp/chrome --no-first-run --no-default-browser-check --disable-gpu --autoplay-policy=no-user-gesture-required file:///tmp/page/index.html >/tmp/chrome.log 2>&1 &
for i in $(seq 25); do sleep 2; np0=$(osascript -l JavaScript -e "ObjC.import('AppKit'); \$.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework').load; String(\$.NSClassFromString('MRNowPlayingRequest').localNowPlayingItem.nowPlayingInfo.allKeys)" 2>/dev/null); [ -n "$np0" ] && [ "$np0" != undefined ] && break; done; echo "$SECONDS playing? $np0"; head -c 1500 /tmp/chrome.log; pgrep -lf "Google Chrome" | cut -c1-90 | head -4; shot start
python3 - <<'P'
import re
s=open('Sources/NowPlaying.swift').read()
src=re.search(r'static let source = """\n(.*?)\n    """',s,re.S)[1]
open('/tmp/np.js','w').write(src)
P
np() { t 10 osascript -l JavaScript -e "$(cat /tmp/np.js)" "$@"; }
time np; np
cat > /tmp/dump.js <<'J'
function run(){ $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework').load;
const r=$.NSClassFromString('MRNowPlayingRequest'), i=r.localNowPlayingItem, o={};
o.keys=ObjC.deepUnwrap(i.nowPlayingInfo.allKeys);
for (const k of ['artwork','artworkData','artworkURL','artworkIdentifier']) try { const v=i.valueForKey(k); o[k]=String(ObjC.unwrap(v)).slice(0,120) } catch(e){ o[k]='ERR '+e }
try { o.imageLength = i.artwork.imageData.length } catch(e) { o.imageError=String(e) }
try { o.meta = String(ObjC.unwrap(i.metadata.description)).slice(0,1500) } catch(e) { o.metaError=String(e) }
return JSON.stringify(o,null,1) }
J
echo "--- dump"; t 10 osascript -l JavaScript /tmp/dump.js
echo "--- wrong app"; np com.example.other 4
echo "--- next"; np com.google.Chrome 4; echo "--- toggle"; np com.google.Chrome 2; sleep 1; np; echo "--- toggle"; np com.google.Chrome 2; echo "--- previous"; np com.google.Chrome 5
mkdir -p "$HOME/Library/Application Support/Moor"
cat > "$HOME/Library/Application Support/Moor/config.json" <<'J'
{"activeIndex":0,"autoHide":false,"edge":"bottom","iconSize":48,"showRunningApps":false,"magnification":false,
"setups":[{"id":"11111111-1111-1111-1111-111111111111","name":"T","items":[
{"id":"22222222-2222-2222-2222-222222222222","kind":"file","target":"/Applications/Google Chrome.app"},
{"id":"33333333-3333-3333-3333-333333333333","kind":"file","target":"/System/Library/CoreServices/Finder.app"}]}]}
J
sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "select client,auth_value from access where service='kTCCServiceScreenCapture'"
t 20 open build/Moor.app; for i in $(seq 30); do sleep 1; [ -n "$(/tmp/mouse list)" ] && break; done; sleep 2; echo "$SECONDS moor"; pgrep -lf Moor.app
read x y w h l < <(/tmp/mouse list | tail -1)
mx=$(echo "$x+34"|bc); my=$(echo "$y+34"|bc); fx=$(echo "$x+90"|bc)
/tmp/mouse move $mx $my; sleep 2.5; echo "--- chrome"; /tmp/mouse list; shot card
read px py pw ph pl < <(/tmp/mouse list | sort -k4 -n | tail -1)
nx=$(echo "$px+$pw-39"|bc); cy=$(echo "$py+30"|bc)
for try in 1; do /tmp/mouse click $nx $cy; sleep 1.5; echo "after next:"; np; shot next
/tmp/mouse click $(echo "$nx-30"|bc) $cy; sleep 1.5; echo "after pause:"; np; shot paused; done
/tmp/mouse move $fx $my; sleep 2.5; echo "--- finder"; /tmp/mouse list; shot finder
sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "create table tmpx as select * from access where service='kTCCServiceScreenCapture' limit 1; update tmpx set client='io.github.jimmy1977.moor', client_type=0, auth_value=2, csreq=NULL; insert or replace into access select * from tmpx; drop table tmpx;"
sudo killall tccd; pkill -x Moor; sleep 1
sed -i '' 's/"autoHide"/"windowPreviews":true,"autoHide"/' "$HOME/Library/Application Support/Moor/config.json"
/tmp/mouse move 400 200; t 20 open build/Moor.app; sleep 4; /tmp/mouse move $mx $my; sleep 5; echo "--- with previews"; /tmp/mouse list; shot both
exit 0
