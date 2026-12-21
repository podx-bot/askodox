"""Play Store bundle only (owner 2026-11-10): drop what Google Play does not allow or what Phase 1 never uses.

The sideloaded APK keeps these (its GitHub in-app updater needs REQUEST_INSTALL_PACKAGES). Run right
before `flutter build appbundle`; it edits the working copy of the manifest, never the committed file.
  - REQUEST_INSTALL_PACKAGES: Play apps update through Play only.
  - SYSTEM_ALERT_WINDOW + FOREGROUND_SERVICE_SPECIAL_USE + the floating bubble service: the bubble ("write in other
    apps") was taken out again by the owner 2026-12-08 23:35 ("later"), so Play builds drop them again.
  - FOREGROUND_SERVICE_CAMERA + the camera eyes keep service (owner 2026-12-15, Play Console foreground service
    declaration asks for a demo video): Camera eyes is not open to users yet (early access), so Play builds drop
    screen-off watching; the camera eyes page then keeps the screen on (AskodoxEyesKeep falls back by itself).
    Bring it back together with the Play declaration + video on the day Camera eyes opens.
"""
import re
import sys

PATH = sys.argv[1] if len(sys.argv) > 1 else "android/app/src/main/AndroidManifest.xml"
DROP_PERMISSIONS = ("android.permission.REQUEST_INSTALL_PACKAGES", "android.permission.SYSTEM_ALERT_WINDOW",
                    "android.permission.FOREGROUND_SERVICE_SPECIAL_USE", "android.permission.FOREGROUND_SERVICE_CAMERA")
DROP_SERVICES = (".AskodoxFloatingCompanionService", ".AskodoxEyesKeepService")

text = open(PATH, encoding="utf-8").read()
for perm in DROP_PERMISSIONS:
    text, n = re.subn(r'[ \t]*<uses-permission[^>]*android:name="%s"[^>]*/>\n?' % re.escape(perm), "", text)
    print(f"{perm}: removed {n}")
for name in DROP_SERVICES:
    # Either <service ... /> or <service ...>...</service>; never runs past the service's own end.
    pattern = (r'[ \t]*<service\s(?:(?!<service\s)[^>])*android:name="%s"(?:[^>]*?/>|[^>]*>.*?</service>)\n?'
               % re.escape(name))
    text, n = re.subn(pattern, "", text, flags=re.S)
    print(f"service {name}: removed {n}")
    if 'android:name="%s"' % name in text:
        sys.exit(f"still declared: service {name}")
for perm in DROP_PERMISSIONS:
    if perm in text:
        sys.exit(f"still declared: {perm}")
open(PATH, "w", encoding="utf-8").write(text)
