"""The real app (web build) in Chrome against the TEST server: tap / type / read by the words on the screen. The brain is
answered here (`say(..., card=...)`), because a test server has no AI key: this proves the card, not the AI's choice."""
from __future__ import annotations

import json
import os
import re
import sys
import time

from playwright.sync_api import sync_playwright

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "demo_world"))
import world  # noqa: E402,F401  (puts backend/ on the path)
from app.services.session_tokens import issue_token  # noqa: E402

CORS = {"access-control-allow-origin": "*", "access-control-allow-headers": "*", "access-control-allow-methods": "*"}


class App:
    def __init__(self, web: str, api: str, secret: str, phone: str, name: str, *, seller: bool = True, lang: str = "te",
                 size=(390, 844)):
        self.web, self.api, self.errors, self.calls, self.next, self.shop_talk = web, api, [], [], None, None
        self.pw = sync_playwright().start()
        self.br = self.pw.chromium.launch(executable_path=os.environ.get("CHROME", "/usr/bin/google-chrome"),
                                          args=["--no-sandbox", "--disable-gpu", "--use-gl=swiftshader"])
        self.ctx = self.br.new_context(viewport={"width": size[0], "height": size[1]}, device_scale_factor=2, locale=lang)
        prefs = {"askodox.onboarding.complete": True, "askodox.guide.intro_seen.v1": True, "askodox.terms.accepted.v1": True,
                 "askodox.location.asked_on_start.v1": True, "askodox.mode.seller.v1": seller,
                 "askodox.profile.mobile": "91" + phone, "askodox.profile.name": name,
                 "askodox.auth.token": issue_token("app-phone-" + phone, secret), "askodox.locale": lang}
        self.ctx.add_init_script("const p=%s;for(const k in p)if(localStorage.getItem('flutter.'+k)===null)"
                                 "localStorage.setItem('flutter.'+k,JSON.stringify(p[k]));" % json.dumps(prefs))
        self.ctx.route("**/*", self._route)
        self.p = self.ctx.new_page()
        self.p.on("pageerror", lambda e: self.errors.append(str(e)[:300]))
        self.p.on("console", lambda m: self.errors.append(m.text[:300]) if m.type == "error" else None)

    def _route(self, route) -> None:
        r = route.request
        if r.url.startswith(self.web) or r.url.startswith(("blob:", "data:")):
            return route.continue_()
        m = re.match(r"https?://[^/]+(/(?:api|health|debug|deals|onboarding|auth)[^ ]*)", r.url)
        if not m:
            return route.abort()  # never the live server, never the internet
        if r.method == "OPTIONS":
            return route.fulfill(status=204, headers=CORS)
        path = m.group(1)
        if "/in-app/assistant" in path:
            self.asked = json.loads(r.post_data or "{}")
            d = self.next or {"reply": "సరే.", "source": "universal_ai", "action": "answer_question"}
            self.next = None
            body = json.dumps({"type": "final", "decision": d}, ensure_ascii=False) + "\n"
            return route.fulfill(status=200, headers={**CORS, "content-type": "application/x-ndjson; charset=utf-8"}, body=body)
        if self.shop_talk and r.method == "POST" and re.search(r"/businesses/[^/]+/ask$", path):
            body, self.shop_talk = json.dumps(self.shop_talk, ensure_ascii=False), None
            return route.fulfill(status=200, headers={**CORS, "content-type": "application/json; charset=utf-8"}, body=body)
        try:
            resp = route.fetch(url=self.api + path)
        except Exception:  # the page closed meanwhile
            return route.abort()
        if r.method != "GET":
            self.calls.append((r.method, path, r.post_data, resp.status))
        if resp.status >= 500:
            self.errors.append(f"SERVER {resp.status} {path}")
        route.fulfill(response=resp, headers={**resp.headers, **CORS})

    def wait(self, seconds: float) -> None:
        self.p.wait_for_timeout(seconds * 1000)  # never time.sleep: the page's own requests would stop too

    def start(self) -> None:
        self.p.goto(self.web + "/", wait_until="load")
        self.p.wait_for_selector("flt-semantics-placeholder", state="attached", timeout=90000)
        self.wait(3)
        self.p.evaluate("document.querySelector('flt-semantics-placeholder').click()")
        self.wait(2)

    def text(self) -> str:
        return self.p.evaluate("""() => [...document.querySelectorAll('flt-semantics')].map(e => {
          const own=[...e.childNodes].filter(n=>n.nodeType===3||n.tagName==='SPAN').map(n=>n.textContent).join(' ');
          return (e.getAttribute('aria-label')||'')+' '+own}).map(s=>s.trim()).filter(Boolean).join('\\n')""")

    def nodes(self):
        return self.p.evaluate("""() => [...document.querySelectorAll('flt-semantics,flt-semantics input,flt-semantics textarea')].map(e => {
          const own=[...e.childNodes].filter(n=>n.nodeType===3||n.tagName==='SPAN').map(n=>n.textContent).join(' ');
          const r=e.getBoundingClientRect();
          return {t:((e.getAttribute('aria-label')||'')+' '+own).trim(),role:e.getAttribute('role')||e.tagName.toLowerCase(),x:r.x,y:r.y,w:r.width,h:r.height}})
          .filter(n=>n.w>0&&n.h>0)""")

    def find(self, words: str, role: str = "", last: bool = True):
        hit = [n for n in self.nodes() if words in n["t"] and (not role or n["role"] == role)]
        hit.sort(key=lambda n: (n["t"].strip() != words, n["w"] * n["h"]))
        exact = [n for n in hit if n["t"].strip() == words] or hit[:1]
        return (exact[-1] if last else exact[0]) if exact else None

    def tap(self, words: str, role: str = "", wait: float = 1.5, last: bool = True) -> None:
        for _ in range(12):
            n = self.find(words, role, last)
            if n and 60 < n["y"] + n["h"] / 2 < self.p.viewport_size["height"] - 90:
                self.p.mouse.click(n["x"] + n["w"] / 2, n["y"] + n["h"] / 2)
                self.wait(wait)
                return
            if n is None:
                self.wait(0.5)
                continue
            self.p.mouse.move(195, 400)
            self.p.mouse.wheel(0, 200 if n["y"] > 400 else -200)
            self.wait(0.4)
        raise AssertionError(f"not on the screen: {words}\n{self.text()[-1500:]}")

    def tap_xy(self, words: str) -> None:
        n = self.find(words, "button")
        self.p.mouse.click(n["x"] + n["w"] / 2, n["y"] + n["h"] / 2)
        self.wait(1.5)

    def has(self, *words: str, wait: float = 8) -> None:
        end = time.time() + wait
        while time.time() < end:
            t = self.text()
            if all(w in t for w in words):
                return
            self.wait(0.4)
        raise AssertionError(f"missing {[w for w in words if w not in t]}\n{t[-1500:]}")

    def say(self, words: str, skill: str = "", **entities) -> None:
        """Type [words] in the chat and send; with [skill] the brain's answer is that card."""
        self.next = {"reply": "సరే.", "source": "universal_ai", "confidence": 0.95, "action": "none", "chat_card": "skill" if skill else "",
                     "entities": {**({"skill": skill} if skill else {}), **entities}}
        self._send(words)

    def say_talk(self, words: str, page: str) -> None:
        """The shop talk that answers BEFORE the brain (`POST .../ask`) says "open this page"."""
        self.shop_talk = {"intent": "open", "open": page, "reply": "తెరుస్తున్నాను."}
        self._send(words)
        assert self.shop_talk is None, "the shop talk was not asked: " + words

    def say_action(self, words: str, key: str, route: str) -> None:
        """The brain names a page (app_action) and no card."""
        self.next = {"reply": "సరే.", "source": "universal_ai", "confidence": 0.95, "action": "none", "chat_card": "", "entities": {},
                     "app_action": {"key": key, "route": route, "label": "తెరువు"}}
        self._send(words)

    def _send(self, words: str) -> None:
        box = [n for n in self.nodes() if n["role"] == "textarea"][-1]
        self.p.mouse.click(box["x"] + 60, box["y"] + box["h"] / 2)
        self.wait(0.5)
        self.p.keyboard.insert_text(words)
        self.wait(0.6)
        send = self.find("పంపు", "button") or self.find("Send", "button")
        assert send, self.text()[-800:]
        self.p.mouse.click(send["x"] + send["w"] / 2, send["y"] + send["h"] / 2)
        self.wait(3)

    def shot(self, path: str) -> None:
        self.p.screenshot(path=path)

    def close(self) -> None:
        self.br.close()
        self.pw.stop()
