"""DEMO WORLD on one phone / tablet (owner 2026-12-19): the REAL app (debug build) on an Android emulator, signed in
as a demo shop owner and then as a demo customer of the demo-world TEST server, opens EVERY page one by one and
notes for each page:

  * the app closed / froze (crash, ANR)            * a Flutter error (red screen, exception, "overflowed" = text or
  * the server answered 5xx while the page loaded    buttons that do not fit this screen size)

plus a screenshot of every page with a problem and of a few sample pages. Nothing real is sent: the app talks only
to the test server on this computer (10.0.2.2), which has no AI / WhatsApp / push / payment keys.

  python tool/demo_world/phone_sweep.py --routes routes.json --personas personas.json --secret S --profile pixel_6 \
      --server-log server.log --out out_dir [--lang te] [--max 0]
"""
from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import time
from collections import Counter, defaultdict
from typing import Any, Dict, List, Optional
from xml.sax.saxutils import escape

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.normpath(os.path.join(HERE, "..", "..", "backend")))
from app.services.session_tokens import issue_token  # noqa: E402

PKG = "com.askodox.askodox"
SHOP_PARAM = re.compile(r"^/(pos|desk|biz|me/business|me/payment-alerts|me/money)/:")
SKIP = ("/admin", "/print/", "/staff-workspace")  # staff console pages need a Command Center login
FLUTTER_ERR = re.compile(r"EXCEPTION CAUGHT BY|Unhandled Exception|overflowed by|FATAL EXCEPTION|ANR in " + PKG
                         + r"|Another exception was thrown")
WHY = re.compile(r"FATAL|Fatal signal|AndroidRuntime|backtrace|SIGSEGV|SIGABRT|tombstone|E/flutter|Unhandled|died|Killing|"
                 r"lowmemorykiller|lmkd|Process .* has died|ANR in|OutOfMemory|Abort message", re.I)
NOISE = re.compile(r"SocketException|Connection refused|HandshakeException|Failed host lookup|ClientException")


def sh(*args: str, timeout: int = 60, check: bool = False) -> str:
    try:
        r = subprocess.run(list(args), capture_output=True, timeout=timeout)
        out = r.stdout.decode("utf-8", "replace")
        if check and r.returncode != 0:
            raise RuntimeError(f"{args}: {r.stderr.decode()[:300]}")
        return out
    except subprocess.TimeoutExpired:
        return ""


def adb(*args: str, timeout: int = 60) -> str:
    return sh("adb", *args, timeout=timeout)


def prefs_xml(phone: str, name: str, token: str, lang: str, seller: bool) -> str:
    items = {
        "askodox.onboarding.complete": True, "askodox.guide.intro_seen.v1": True, "askodox.terms.accepted.v1": True,
        "askodox.location.asked_on_start.v1": True, "askodox.mode.seller.v1": seller,
    }
    strings = {"askodox.profile.mobile": "91" + phone, "askodox.profile.name": name, "askodox.auth.token": token,
               "askodox.locale": lang}
    lines = ['<?xml version="1.0" encoding="utf-8" standalone="yes" ?>', "<map>"]
    for k, v in strings.items():
        lines.append(f'    <string name="flutter.{k}">{escape(v)}</string>')
    for k, v in items.items():
        lines.append(f'    <boolean name="flutter.{k}" value="{"true" if v else "false"}" />')
    lines.append("</map>")
    return "\n".join(lines) + "\n"


class Phone:
    def __init__(self, a: argparse.Namespace) -> None:
        self.a = a
        self.out = a.out
        os.makedirs(os.path.join(self.out, "shots"), exist_ok=True)
        self.results: List[Dict[str, Any]] = []
        self.log_pos = 0
        self.shot_n = 0
        self.no_key: Dict[str, int] = defaultdict(int)
        self.info: Dict[str, Any] = {}
        self.dead_starts = 0
        self.persona = ""
        self.cur_persona: Dict[str, Any] = {}
        self.cur_seller = False
        self.t0 = time.time()

    def save(self, extra: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
        fails = [r for r in self.results if not r["ok"]]
        out = {**self.info, "pages": len(self.results), "passed": len(self.results) - len(fails), "failed": len(fails),
               "seconds": int(time.time() - self.t0), "no_key_503": dict(self.no_key), "results": self.results,
               **(extra or {})}
        with open(os.path.join(self.out, "phone.json"), "w") as f:
            json.dump(out, f, ensure_ascii=False, indent=1)
        return out

    def exit_info(self) -> List[str]:
        """Android 11+: why the app's last process ended (crash, native crash, low memory, killed, exit itself)."""
        out = adb("shell", "dumpsys", "activity", "exit-info", PKG, timeout=30)
        keep = [ln.strip()[:240] for ln in out.splitlines()
                if re.search(r"reason=|description=|status=|importance=|timestamp=|subreason=", ln)]
        return ["EXIT " + x for x in keep[:12]]

    def alive(self) -> bool:
        return bool(adb("shell", "pidof", PKG).strip())

    def sign_in(self, persona: Dict[str, Any], seller: bool) -> None:
        token = issue_token("app-phone-" + persona["phone"], self.a.secret)
        xml = prefs_xml(persona["phone"], persona["name"], token, self.a.lang, seller)
        path = os.path.join(self.out, "prefs.xml")
        with open(path, "w") as f:
            f.write(xml)
        adb("shell", "am", "force-stop", PKG)
        adb("push", path, "/data/local/tmp/askodox_prefs.xml")
        adb("shell", f"run-as {PKG} sh -c 'mkdir -p shared_prefs && cat /data/local/tmp/askodox_prefs.xml > "
                     f"shared_prefs/FlutterSharedPreferences.xml'")

    def clear_dialogs(self) -> None:
        """Google's "turn on location" box (asked by the app) can stay on top after the app is stopped and then
        swallows the next start: close it with Back."""
        for _ in range(3):
            top = adb("shell", "dumpsys activity activities | grep -E 'topResumedActivity|mResumedActivity' | head -2")
            if top.strip() and PKG not in top:
                adb("shell", "input", "keyevent", "KEYCODE_BACK")
                time.sleep(1)
            else:
                return

    def start(self, route: Optional[str] = None) -> bool:
        """Cold start. If the app does not stay up, the reason (Android's crash lines) is kept as a result."""
        adb("shell", "am", "force-stop", PKG)
        self.clear_dialogs()
        adb("logcat", "-c")
        # NEW_TASK | CLEAR_TASK: a picker / settings box another app opened inside ASKODOX's task (photo picker,
        # Google's location box) is cleared with the task, so it cannot swallow the start
        args = ["shell", "am", "start", "-W", "-f", "0x10008000", "-n", f"{PKG}/.MainActivity"]
        if route:
            args += ["--es", "askodox_route", route]
        said = adb(*args, timeout=90)
        time.sleep(self.a.first_wait)
        if self.alive():
            self.dead_starts = 0
            return True
        # not up: what the launcher said, the activity manager's lines, the processes
        print("  START SAID:", " | ".join(x.strip() for x in said.splitlines() if x.strip())[:400], flush=True)
        am = [ln[:240] for ln in adb("logcat", "-d", "-v", "brief", "-s", "ActivityTaskManager:*", "ActivityManager:*",
                                    timeout=30).splitlines() if "askodox" in ln][-15:]
        for ln in am:
            print("  AM:", ln, flush=True)
        print("  PS:", adb("shell", "ps -A | grep -i askodox").strip()[:300], flush=True)
        log = adb("logcat", "-d", "-v", "brief", timeout=30).splitlines()
        why = [ln[:240] for ln in log if WHY.search(ln) and (PKG in ln or "flutter" in ln or "libc" in ln or "DEBUG" in ln
                                                           or "ActivityManager" in ln or "lowmemory" in ln.lower())][:40]
        why += self.exit_info()
        self.dead_starts += 1
        self.results.append({"persona": self.persona, "pattern": "(app start)", "route": route or "/", "ok": False,
                             "problems": ["APP DID NOT START"] + why[:6], "trace": "\n".join(why), "shot": self.shot("no_start"),
                             "ms": 0})
        return False

    def server_errors(self) -> List[str]:
        try:
            with open(self.a.server_log, "rb") as f:
                f.seek(self.log_pos)
                chunk = f.read().decode("utf-8", "replace")
                self.log_pos = f.tell()
        except OSError:
            return []
        lines = chunk.splitlines()
        # 503 = a service the test server has no key for (AI voice, maps ...): noted, not a page fault
        for ln in lines:
            m = re.search(r'"(GET|POST|PUT|PATCH|DELETE) ([^ ?"]+)[^"]*" 503', ln)
            if m:
                self.no_key[re.sub(r"[0-9a-f]{8,}|biz_[0-9a-f]+|\d{4,}", "*", m.group(2))] += 1
        return [ln.strip()[:200] for ln in lines if re.search(r'" 5(0[0-24-9]|[1-9]\d) ', ln)]

    def shot(self, label: str) -> str:
        self.shot_n += 1
        name = f"{self.shot_n:03d}_{re.sub(r'[^A-Za-z0-9]+', '_', label)[:60]}.jpg"
        png = subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=30).stdout
        if png:
            try:  # small pictures: the report zip stays small
                import io
                from PIL import Image

                img = Image.open(io.BytesIO(png)).convert("RGB")
                img.thumbnail((540, 1200))
                img.save(os.path.join(self.out, "shots", name), "JPEG", quality=60)
            except Exception:
                return ""
        return name

    def visit(self, persona_name: str, pattern: str, route: str, sample: bool) -> None:
        adb("logcat", "-c")
        self.server_errors()  # skip what came before
        self.clear_dialogs()  # a picker / box the last page opened
        t0 = time.time()
        adb("shell", "am", "start", "-n", f"{PKG}/.MainActivity", "--es", "askodox_route", route)
        time.sleep(self.a.wait)
        problems: List[str] = []
        alive = self.alive()
        if not alive:
            problems.append("APP CLOSED")
        log = adb("logcat", "-d", "-v", "brief", timeout=30)
        bad = [ln for ln in log.splitlines() if FLUTTER_ERR.search(ln) and not NOISE.search(ln)]
        # the line after the "EXCEPTION CAUGHT BY" header says what it was
        detail = []
        lines = log.splitlines()
        trace = ""
        for i, ln in enumerate(lines):
            if "EXCEPTION CAUGHT BY" in ln or "Unhandled Exception" in ln or "overflowed by" in ln:
                detail.append(" | ".join(x.split(":", 1)[-1].strip() for x in lines[i:i + 3])[:300])
                if not trace:  # where in our code it happened
                    trace = "\n".join(x.split(":", 1)[-1].rstrip() for x in lines[i:i + 40]
                                      if "package:podx/" in x or "Exception" in x or "Error" in x)[:3000]
        if bad:
            problems += detail[:4] or [b[:300] for b in bad[:4]]
        srv = self.server_errors()
        if srv:
            problems += ["SERVER " + s for s in srv[:3]]
        shot = self.shot(f"{persona_name}{route}") if (problems or sample) else ""
        self.results.append({"persona": persona_name, "pattern": pattern, "route": route, "ok": not problems,
                             "problems": problems, "shot": shot, "ms": int((time.time() - t0) * 1000),
                             **({"trace": trace} if problems and trace else {})})
        if not alive:
            # what Android said when the app closed (the cleared log of this page)
            why = [ln[:240] for ln in log.splitlines() if WHY.search(ln)][:30] + self.exit_info()
            if why:
                self.results[-1]["trace"] = "\n".join(why)
            if not self.start():
                self.sign_in(self.cur_persona, self.cur_seller)  # the app may have signed itself out: sign in again
                self.start()

    def monkey(self, persona: Dict[str, Any], events: int) -> None:
        """Random taps / swipes inside the app (like Firebase's Robo test): any crash or freeze is noted."""
        self.persona, self.cur_persona, self.cur_seller = "monkey", persona, True
        self.sign_in(persona, True)
        self.start()
        adb("logcat", "-c")
        self.server_errors()
        out = adb("shell", "monkey", "-p", PKG, "--pct-syskeys", "0", "--pct-appswitch", "0", "--pct-anyevent", "0",
                  "--throttle", "250", "-s", "1219", "-v", str(events), timeout=1800)
        log = adb("logcat", "-d", "-v", "brief", timeout=30)
        problems = []
        if "// CRASH" in out:
            problems.append("CRASH " + " ".join(l.strip() for l in out.splitlines() if l.startswith("// ") and "CRASH" in l)[:300])
        if "NOT RESPONDING" in out:
            problems.append("FROZE (ANR)")
        lines = log.splitlines()
        traces = []
        for i, ln in enumerate(lines):
            if ("EXCEPTION CAUGHT BY" in ln or "Unhandled Exception" in ln) and not NOISE.search(ln):
                problems.append(" | ".join(x.split(":", 1)[-1].strip() for x in lines[i:i + 3])[:300])
                traces.append("\n".join(x.split(":", 1)[-1].rstrip() for x in lines[i:i + 45]
                                        if "package:podx/" in x or "Exception" in x or "Error" in x)[:2500])
        problems += ["SERVER " + s for s in self.server_errors()[:5]]
        self.results.append({"persona": "monkey", "pattern": f"random {events} taps", "route": "-", "ok": not problems,
                             "problems": problems[:12], "trace": "\n----\n".join(traces[:4]),
                             "shot": self.shot("monkey_end"), "ms": 0})

    def sweep(self, persona_name: str, persona: Dict[str, Any], routes: List[tuple], seller: bool) -> None:
        self.persona, self.cur_persona, self.cur_seller = persona_name, persona, seller
        self.sign_in(persona, seller)
        self.start()
        self.shot(f"{persona_name}_home")
        for n, (pattern, route) in enumerate(routes):
            if self.dead_starts >= 3:
                self.results.append({"persona": persona_name, "pattern": "(stopped)", "route": route, "ok": False,
                                     "problems": [f"APP DOES NOT START ANY MORE: {len(routes) - n} pages not opened"],
                                     "shot": "", "ms": 0})
                break
            if n and n % 30 == 0:  # a fresh start now and then: the page stack stays small
                self.start()
            self.visit(persona_name, pattern, route, sample=(n % 25 == 0))
            if n % 20 == 0:
                print(f"  {persona_name} {n}/{len(routes)} {route}", flush=True)
                self.save()  # a slow old phone that runs out of time still leaves what it saw


def fill(pattern: str, p: Dict[str, Any]) -> str:
    if SHOP_PARAM.match(pattern):
        pattern = re.sub(r":[A-Za-z_]+", p["shop_id"], pattern, count=1)
    pattern = pattern.replace(":slug", p.get("slug", "demo"))
    return re.sub(r":[A-Za-z_]+", "demo", pattern)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--routes", required=True)
    ap.add_argument("--personas", required=True)
    ap.add_argument("--secret", required=True)
    ap.add_argument("--profile", required=True)
    ap.add_argument("--server-log", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--lang", default="te")
    ap.add_argument("--max", type=int, default=0)
    ap.add_argument("--wait", type=float, default=3.0)
    ap.add_argument("--first-wait", type=float, default=15.0)
    ap.add_argument("--monkey", type=int, default=1500)
    a = ap.parse_args()
    routes = json.load(open(a.routes))
    patterns = routes.get("shown_now") or routes.get("all") or []
    patterns = [p for p in patterns if not p.startswith(SKIP)]
    pp = json.load(open(a.personas))
    owner = {"phone": pp["owner"], "name": "Demo Owner"}
    buyer = {"phone": pp["buyer"], "name": "Demo Buyer"}
    rider = {"phone": pp["rider"], "name": "Demo Rider"}
    owner_routes = [(p, fill(p, pp)) for p in patterns]
    buyer_routes = [(p, fill(p, pp)) for p in patterns if not SHOP_PARAM.match(p) and not p.startswith(("/my-shop",))]
    rider_routes = [(p, fill(p, pp)) for p in patterns if re.search(r"deliver|work|job|rider|trip", p)]
    if a.max:
        owner_routes, buyer_routes, rider_routes = owner_routes[:a.max], buyer_routes[:a.max // 2], rider_routes[:a.max // 4]
    ph = Phone(a)
    for perm in ("ACCESS_FINE_LOCATION", "ACCESS_COARSE_LOCATION", "CAMERA", "RECORD_AUDIO", "POST_NOTIFICATIONS",
                 "READ_CONTACTS"):
        adb("shell", "pm", "grant", PKG, f"android.permission.{perm}")
    info = {"profile": a.profile, "lang": a.lang,
            "android": adb("shell", "getprop", "ro.build.version.release").strip(),
            "size": adb("shell", "wm", "size").strip(), "density": adb("shell", "wm", "density").strip()}
    print(info, flush=True)
    ph.info = info
    ph.sweep("owner", owner, owner_routes, seller=True)
    ph.sweep("customer", buyer, buyer_routes, seller=False)
    ph.sweep("rider", rider, rider_routes, seller=False)
    if a.monkey:
        ph.monkey(owner, a.monkey)
    out = ph.save({"finished": True})
    fails = [r for r in ph.results if not r["ok"]]
    print(f"{a.profile}: pages={out['pages']} passed={out['passed']} failed={out['failed']} in {out['seconds']}s")
    kinds = Counter()
    for r in fails:
        for pr in r["problems"]:
            kinds[re.sub(r"biz_[0-9a-f]+|\d+\.\d+\.\d+\.\d+:\d+|\(\d+\)", "*", pr)[:160]] += 1
    print("problem kinds:")
    for k, v in kinds.most_common(40):
        print(f"  {v:4d} x {k}")
    print("services without a key on the test server (503):", dict(ph.no_key))
    for r in fails[:80]:
        print(f"  FAIL {r['persona']} {r['route']}: {' || '.join(r['problems'])[:300]}")


if __name__ == "__main__":
    main()
