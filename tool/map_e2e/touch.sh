#!/usr/bin/env bash
# Touches the map page like a person and checks what the page understood (see .github/workflows/map-pin-e2e.yml).
set -u
PKG=com.askodox.askodox
bad=0
log() { adb logcat -d | grep -E 'MAP_E2E|ASKODOX MAP|FATAL EXCEPTION|AndroidRuntime|E/flutter|E flutter|Google Maps Android'; }
last() { log | grep -oE "MAP_E2E $1 .*" | tail -1 | cut -d' ' -f3-; }
count() { log | grep -c 'MAP_E2E NAMED'; }
shot() { adb exec-out screencap -p > "$1.png"; python3 - "$1" <<'PY' || true
import base64, io, sys
from PIL import Image
im = Image.open(sys.argv[1] + '.png').convert('RGB'); im.thumbnail((400, 900)); b = io.BytesIO(); im.save(b, 'JPEG', quality=50)
print('SHOT', sys.argv[1], base64.b64encode(b.getvalue()).decode())
PY
}
pip install -q pillow >/dev/null 2>&1 || true
adb install -r map.apk
adb logcat -c
adb shell am start -W -n $PKG/.MainActivity
for i in $(seq 1 30); do sleep 3; [ -n "$(last RECT)" ] && [ "$(count)" -gt 0 ] && break; done
sleep 4
echo "opened: rect=$(last RECT) named=$(last NAMED) line=$(last LINE)"; shot opened
check() { # name, how many names were asked before, seconds to wait
  sleep "$3"; local now; now=$(count)
  if [ "$now" -gt "$2" ]; then echo "OK   $1 -> $(last NAMED) | $(last LINE)"; else echo "::error::$1 marked nothing | $(last LINE)"; bad=1; fi
}
[ "$(count)" -gt 0 ] && echo "OK   by itself -> $(last NAMED)" || { echo "::error::the phone's own place was not taken"; bad=1; }
set -- $(last RECT); X=$(($1 + $3 / 2)); Y=$(($2 + $4 / 2)); D=$(($3 / 5))
n=$(count); adb shell input swipe $X $Y $((X - D)) $((Y - D)) 500; check 'moving the map' "$n" 5; shot moved
n=$(count); adb shell input tap $((X - D)) $((Y + D)); check 'a short tap' "$n" 5; shot tapped
n=$(count); adb shell input swipe $((X + D)) $((Y + D)) $((X + D + 6)) $((Y + D + 5)) 130; check 'a real finger (130 ms, slips a little)' "$n" 5
n=$(count); adb shell input swipe $((X - D)) $((Y - D)) $((X - D)) $((Y - D)) 900; check 'a slow press' "$n" 5
n=$(count); adb shell input tap $(last PLUS); sleep 3; n2=$(count); [ "$n2" -eq "$n" ] && echo "OK   + keeps the place" || echo "note: + asked the name again ($n -> $n2)"
shot closer
log | grep -vE 'RECT|PLUS|LINE' | cut -c1-240 | tail -30
exit $bad
