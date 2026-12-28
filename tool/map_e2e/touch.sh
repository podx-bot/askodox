#!/usr/bin/env bash
# Touches the map page like a person and checks what the page understood (see .github/workflows/map-pin-e2e.yml).
set -u
PKG=com.askodox.askodox
bad=0
log() { adb logcat -d | grep -E 'MAP_E2E|ASKODOX MAP|FATAL EXCEPTION|AndroidRuntime|E/flutter|E flutter|Google Maps Android API: Auth'; }
last() { log | grep -oE "MAP_E2E $1 .*" | tail -1 | cut -d' ' -f3-; }
count() { log | grep -c 'MAP_E2E NAMED'; }
ok() { echo "OK   $1"; }
no() { echo "::error::$1"; bad=1; }
shot() { adb exec-out screencap -p > "$1.png"; python3 - "$1" <<'PY' || true
import base64, io, sys
from PIL import Image
im = Image.open(sys.argv[1] + '.png').convert('RGB'); im.thumbnail((400, 900)); b = io.BytesIO(); im.save(b, 'JPEG', quality=50)
print('SHOT', sys.argv[1], base64.b64encode(b.getvalue()).decode())
PY
}
# metres between two "lat lng"
far() { python3 -c 'import math,sys; a,b,c,d=map(float,sys.argv[1:5]); print(round(math.hypot((a-c)*111320,(b-d)*111320*math.cos(math.radians(a)))))' $1 $2; }
# A slow emulator says "Pixel Launcher isn't responding" OVER the app and takes every touch (2026-12-28: looked like a
# broken map). Another app's box is closed and said aloud; our own app's box is a real failure.
clear_boxes() {
  for i in 1 2 3; do
    w=$(adb shell dumpsys window windows | grep -oE 'Application (Not Responding|Error): [A-Za-z0-9._]+' | sort -u | head -1)
    [ -z "$w" ] && return
    app=${w##* }
    if [ "$app" = "$PKG" ]; then no "our app: $w"; return; fi
    echo "::notice::the emulator's own box was closed: $w"
    adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS >/dev/null; adb shell am force-stop "$app"; sleep 2
  done
}
marked() { # name, names asked before, seconds
  sleep "$3"; if [ "$(count)" -gt "$2" ]; then ok "$1 -> $(last NAMED)"; else no "$1 marked nothing | $(last LINE)"; fi
}
pip install -q pillow >/dev/null 2>&1 || true
adb install -r map.apk
adb logcat -c
adb shell am start -W -n $PKG/.MainActivity
for i in $(seq 1 30); do sleep 3; [ -n "$(last RECT)" ] && [ "$(count)" -gt 0 ] && break; done
sleep 4; clear_boxes
[ -n "$(last GOOGLE)" ] && ok "Google's map draws it" || no "not Google's map"
[ "$(count)" -gt 0 ] && ok "by itself -> $(last NAMED)" || no "the phone's own place was not taken"; shot opened
set -- $(last RECT); X=$(($1 + $3 / 2)); Y=$(($2 + $4 / 2)); D=$(($3 / 5)); TOP=$(($2 / 6))
clear_boxes
r=$(log | grep -c 'RAW moved'); adb shell input swipe $((X - D)) $TOP $((X - 2 * D)) $TOP 500; sleep 3
[ "$(log | grep -c 'RAW moved')" -gt "$r" ] && { ok "a plain Google map moves here"; moves=1; } || { echo "::notice::with the dummy key even a plain Google map stands still here: only what the finger tells is checked"; moves=0; }
if [ $moves = 1 ]; then
  clear_boxes
  n=$(count); before=$(last NAMED); adb shell input swipe $((X + D)) $((Y + D)) $X $Y 500; marked 'moving the map' "$n" 5; shot moved
  m=$(far "$before" "$(last NAMED)"); [ "$m" -gt 30 ] && [ "$m" -lt 400 ] && ok "moved $m m" || no "moving the map: $m m"
fi
clear_boxes
n=$(count); before=$(last NAMED); adb shell input tap $((X - D)) $((Y + D)); marked 'a short tap' "$n" 5; shot tapped
far1=$(far "$before" "$(last NAMED)"); [ "$far1" -gt 60 ] && [ "$far1" -lt 400 ] && ok "the finger's place, $far1 m away" || no "a tap marked a place $far1 m away"
clear_boxes
n=$(count); adb shell input swipe $((X + D)) $((Y + D)) $((X + D + 6)) $((Y + D + 5)) 130; marked 'a real finger: 130 ms, slips a little' "$n" 5
clear_boxes
n=$(count); adb shell input swipe $((X - D)) $((Y - D)) $((X - D)) $((Y - D)) 900; marked 'a slow press' "$n" 5
clear_boxes
n=$(count); adb shell input tap $(last PLUS); sleep 4; [ "$(count)" -eq "$n" ] && ok "+ marks nothing by itself" || no "+ marked a place"
if [ $moves = 1 ]; then
  clear_boxes
  before=$(last NAMED); n=$(count); adb shell input tap $((X - D)) $((Y + D)); marked 'a tap after +' "$n" 5
  far2=$(far "$before" "$(last NAMED)"); [ $((far2 * 2)) -lt "$far1" ] && ok "+ came closer ($far1 m -> $far2 m for the same finger)" || no "+ did not come closer ($far1 m -> $far2 m)"
fi
shot closer
log | grep -vE 'RECT|PLUS|LINE|GOOGLE|RAW moved' | cut -c1-220 | tail -25
exit $bad
