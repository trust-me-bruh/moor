set +e
exec 2>&1
PS4='+ $SECONDS: '
t() { perl -e 'alarm shift; exec @ARGV' "$@"; }
db="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
grant() { sudo sqlite3 "$db" "drop table if exists tmpx; create table tmpx as select * from access where service='kTCCServiceAppleEvents' and client='/bin/bash' limit 1; update tmpx set client='$1', client_type=$2, auth_value=2, csreq=NULL, indirect_object_identifier_type=0, indirect_object_identifier='$3', indirect_object_code_identity=NULL; insert or replace into access select * from tmpx; drop table tmpx;"; }
shot() { t 10 screencapture -x /tmp/s.png; sips -Z 1400 -s format jpeg -s formatOptions 45 /tmp/s.png --out /tmp/s.jpg >/dev/null; echo "SHOT $1 $(base64 -i /tmp/s.jpg | tr -d '\n')"; }
music() { t 20 osascript -e "tell application \"Music\" to $1"; }
for c in /bin/bash /opt/hca/hosted-compute-agent /usr/bin/osascript /tmp/probe; do grant $c 1 com.apple.Music; grant $c 1 com.spotify.client; done
sudo killall tccd
t 90 brew install --cask spotify 2>&1 | tail -1 &
t 60 pip3 install --break-system-packages -q mutagen pillow 2>&1 | tail -1
for i in 1 2 3; do t 20 say -o /tmp/song$i.m4a --file-format=m4af "this is a rather long song number $i that goes on and on and on, and then goes on further still, until it ends at some point, but not yet, because there is more to say about it, and so on and so forth, until the very end of the song"; done
python3 - <<'P'
from mutagen.mp4 import MP4, MP4Cover
from PIL import Image
import io
for i,(n,a,c) in enumerate([("Harbor Lights","The Moorings",(40,110,200)),("Low Tide","The Moorings",(220,120,40)),("A Very Long Song Title That Does Not Fit On One Line","Somebody With A Long Name And Friends",(60,160,90))],1):
    b=io.BytesIO(); Image.new("RGB",(300,300),c).save(b,"PNG")
    f=MP4(f"/tmp/song{i}.m4a"); f["\xa9nam"]=n; f["\xa9ART"]=a; f["covr"]=[MP4Cover(b.getvalue(),MP4Cover.FORMAT_PNG)]; f.save()
P
swiftc probe/main.swift -o /tmp/probe & swiftc probe/mouse.swift -o /tmp/mouse & ./build.sh & wait; echo "$SECONDS built"
mkdir -p "$HOME/Library/Application Support/Moor"
cat > "$HOME/Library/Application Support/Moor/config.json" <<'J'
{"activeIndex":0,"autoHide":false,"edge":"bottom","iconSize":48,"showRunningApps":false,"magnification":false,
"setups":[{"id":"11111111-1111-1111-1111-111111111111","name":"T","items":[
{"id":"22222222-2222-2222-2222-222222222222","kind":"file","target":"/System/Applications/Music.app"},
{"id":"33333333-3333-3333-3333-333333333333","kind":"file","target":"/Applications/Spotify.app"}]}]}
J
sudo xattr -dr com.apple.quarantine /Applications/Spotify.app; echo "$SECONDS open"; t 20 open -a Music; t 20 open /Applications/Spotify.app; sleep 6; echo "$SECONDS opened"
t 10 osascript -e 'tell application "Music" to activate'
shot start
for i in 1 2 3; do t 20 osascript -e "set f to (POSIX file \"/tmp/song$i.m4a\") as alias" -e 'tell application "Music" to add f'; done
sleep 2; music "get name of every track of playlist \"Library\""; music "get name of every playlist"
t 20 osascript -e 'tell application "Music" to play playlist "Library"' || t 20 open -a Music /tmp/song1.m4a
sleep 2; music "get {player state, name of current track, artist of current track}"
echo "--- probe"; t 20 /tmp/probe
echo "$SECONDS moor"; t 20 open build/Moor.app; sleep 4; /tmp/mouse list
read x y w h l < <(/tmp/mouse list | tail -1)
mx=$(echo "$x+34"|bc); my=$(echo "$y+34"|bc); sx=$(echo "$x+90"|bc)
/tmp/mouse move $mx $my; sleep 2; echo "--- no permission"; /tmp/mouse list; shot ask
/tmp/mouse move 400 200; sleep 1
grant io.github.jimmy1977.moor 0 com.apple.Music; grant io.github.jimmy1977.moor 0 com.spotify.client; sudo killall tccd; sleep 1
/tmp/mouse move $mx $my; sleep 2.5; echo "--- allowed"; /tmp/mouse list; shot card
read px py pw ph pl < <(/tmp/mouse list | sort -k4 -n | tail -1)
nx=$(echo "$px+$pw-26-${INSET:-0}"|bc); cy=$(echo "$py+36"|bc)
/tmp/mouse click $nx $cy; sleep 1.5; echo "after next:"; music "get {player state, name of current track}"; shot next
/tmp/mouse click $(echo "$nx-30"|bc) $cy; sleep 1.5; echo "after pause:"; music "get {player state, name of current track}"; shot paused
/tmp/mouse move $sx $my; sleep 2.5; echo "--- spotify"; /tmp/mouse list; shot spotify
echo "--- system question"; sudo sqlite3 "$db" "delete from access where client='io.github.jimmy1977.moor'"; sudo killall tccd; sleep 1
/tmp/mouse move 400 200; sleep 1; /tmp/mouse move $mx $my; sleep 2.5; /tmp/mouse list
read px py pw ph pl < <(/tmp/mouse list | sort -k4 -n | tail -1)
/tmp/mouse click $(echo "$px+46"|bc) $(echo "$py+63"|bc); sleep 3; shot question
exit 0
