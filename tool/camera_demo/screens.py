"""CAMERA DEMO, the phone screens (owner 2026-12-19): after the camera demo ran on the TEST server, the REAL app
(debug build) on an emulator is signed in as each person of the demo shop and opens the page a camera's work lands
on, then takes a screenshot -- what that person really sees. Uses the demo world's phone helpers.

  python tool/camera_demo/screens.py --config OUT/config.json --server server.json --out OUT/screens
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.normpath(os.path.join(HERE, "..", "demo_world")))
from phone_sweep import PKG, Phone, adb, issue_token, prefs_xml  # noqa: E402

# the guide card "ASKODOX మీకు కొత్తా?" was answered on this phone: the screenshots show the page, not the card
GUIDE = '{"page": false, "boxes": false, "mistakes": false, "voice": false, "asked": true}'


def sign_in(p: Phone, phone: str, name: str, seller: bool) -> None:
    from xml.sax.saxutils import escape
    xml = prefs_xml(phone, name, issue_token("app-phone-" + phone, p.a.secret), p.a.lang, seller)
    xml = xml.replace("</map>", f'    <string name="flutter.askodox.guide.help.v1">{escape(GUIDE)}</string>\n</map>')
    path = os.path.join(p.out, "prefs.xml")
    with open(path, "w") as f:
        f.write(xml)
    adb("shell", "am", "force-stop", PKG)
    adb("push", path, "/data/local/tmp/askodox_prefs.xml")
    adb("shell", f"run-as {PKG} sh -c 'mkdir -p shared_prefs && cat /data/local/tmp/askodox_prefs.xml > "
                 f"shared_prefs/FlutterSharedPreferences.xml'")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--config", required=True)
    ap.add_argument("--server", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--lang", default="te")
    a = ap.parse_args()
    cfg = json.load(open(a.config))
    srv = json.load(open(a.server)) if os.path.exists(a.server) else {}
    K, C = cfg["shops"]["kirana"], cfg["shops"]["chicken"]
    ask = (srv.get("counter_ask") or {}).get("id", "")
    oid = srv.get("order_id") or ""
    shots = [  # (key, person, phone, route, seller, wait seconds)
        ("owner_camera_jobs", "owner", K["people"]["owner"], f"/pos/{K['id']}/camera-jobs", True, 9),
        ("owner_counter_ask", "owner", K["people"]["owner"], f"/pos/{K['id']}/sale" + (f"?ask={ask}" if ask else ""), True, 9),
        ("owner_cameras", "owner", K["people"]["owner"], f"/pos/{K['id']}/cameras", True, 8),
        ("owner_camera_eyes", "owner", K["people"]["owner"], f"/pos/{K['id']}/camera-eyes", True, 8),
        ("cashier_camera_jobs", "cashier", K["people"]["cashier"], f"/pos/{K['id']}/camera-jobs", True, 8),
        ("cashier_counter_ask", "cashier", K["people"]["cashier"], f"/pos/{K['id']}/sale" + (f"?ask={ask}" if ask else ""), True, 9),
        ("attendant_camera_jobs", "attendant", K["people"]["attendant"], f"/pos/{K['id']}/camera-jobs", True, 8),
        ("manager_camera_jobs", "manager", K["people"]["manager"], f"/pos/{K['id']}/camera-jobs", True, 8),
        ("chicken_owner_jobs", "owner", C["people"]["owner"], f"/pos/{C['id']}/camera-jobs", True, 8),
        ("chicken_attendant_jobs", "attendant", C["people"]["attendant"], f"/pos/{C['id']}/camera-jobs", True, 8),
    ]
    if oid:
        shots.append(("buyer_pack_check", "buyer", K["people"]["buyer"], f"/order-desk/track/{oid}", False, 9))
    ns = argparse.Namespace(out=a.out, secret=cfg["secret"], lang=a.lang, first_wait=6, wait=6, server_log="")
    p = Phone(ns)
    done = {}
    # a slow emulator's "Pixel Launcher isn't responding" box must not cover the app's page
    adb("shell", "settings", "put", "global", "hide_error_dialogs", "1")
    for key, who, phone, route, seller, wait in shots:
        sign_in(p, phone, f"Demo {who}", seller)
        ok = p.start(route)
        time.sleep(wait)
        adb("shell", "am", "broadcast", "-a", "android.intent.action.CLOSE_SYSTEM_DIALOGS")
        time.sleep(1)
        name = p.shot(key)
        done[key] = {"who": who, "route": route.replace(K["id"], ":id").replace(C["id"], ":id"), "shot": name,
                     "started": ok}
        print(key, ok, name, flush=True)
    adb("shell", "am", "force-stop", PKG)
    json.dump(done, open(os.path.join(a.out, "screens.json"), "w"), indent=1)


if __name__ == "__main__":
    main()
