#!/usr/bin/env bash
# Touches the map page like a person and prints what the page did (see .github/workflows/map-pin-e2e.yml).
set -u
PKG=com.askodox.askodox
lines() { adb logcat -d | grep -E 'MAP_E2E|ASKODOX MAP|FATAL EXCEPTION|E AndroidRuntime|E flutter|Google Android Maps|Authorization' | cut -c1-260; }
shot() { adb exec-out screencap -p > "$1.png"; python3 - "$1" <<'PY' || true
import base64, io, sys
from PIL import Image
im = Image.open(sys.argv[1] + '.png').convert('RGB'); im.thumbnail((360, 800)); b = io.BytesIO(); im.save(b, 'JPEG', quality=45)
print('SHOT', sys.argv[1], base64.b64encode(b.getvalue()).decode())
PY
}
pip install -q pillow >/dev/null 2>&1 || true
adb install -r map.apk
adb logcat -c
adb shell am start -W -n $PKG/.MainActivity
sleep 30
adb shell wm size; adb shell wm density
set -- $(adb shell wm size | grep -oE '[0-9]+x[0-9]+' | tail -1 | tr x ' ')
W=$1; H=$2; X=$((W / 2)); Y=$((H * 70 / 100))
shot opened
echo "--- short tap at $X,$Y"; adb shell input tap $X $Y; sleep 4; shot tapped
echo "--- a finger: 120 ms, moves a little"; adb shell input swipe $((X - 60)) $((Y - 90)) $((X - 54)) $((Y - 86)) 120; sleep 4
echo "--- slow press 700 ms"; adb shell input swipe $((X + 80)) $((Y + 60)) $((X + 80)) $((Y + 60)) 700; sleep 4
echo "--- drag"; adb shell input swipe $X $Y $((X - 250)) $((Y - 200)) 500; sleep 4; shot dragged
lines
