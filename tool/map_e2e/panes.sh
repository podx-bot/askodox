#!/usr/bin/env bash
set -u
adb install -r panes.apk; adb logcat -c
adb shell am start -W -n com.askodox.askodox/.MainActivity
for i in $(seq 1 20); do sleep 3; [ "$(adb logcat -d | grep -c 'PANE .* made')" -ge 4 ] && break; done
sleep 6
set -- $(adb shell wm size | grep -oE '[0-9]+x[0-9]+' | tail -1 | tr x ' '); W=$1; H=$2
i=0
for name in plain eager listener surface ours; do
  y=$((H * (2 * i + 1) / 10)); i=$((i + 1))
  adb shell input tap $((W / 3)) $y; sleep 2
  adb shell input swipe $((W * 2 / 3)) $y $((W / 3)) $((y + 40)) 600; sleep 3
  echo "PANES $name tap=$(adb logcat -d | grep -c "PANE $name TAP") move=$(adb logcat -d | grep -c "PANE $name MOVE") made=$(adb logcat -d | grep -c "PANE $name made")"
done
adb logcat -d | grep -E "FATAL|E flutter|PlatformView" | tail -10 | cut -c1-200
