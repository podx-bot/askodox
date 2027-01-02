"""Real-model check of the automatic language (auto_language.py; owner 2027-01-01: "frize konali" and "dep frezee" came back in English).

    ANTHROPIC_API_KEY=... python tools/chat_quality/language_check.py      (run in backend/, about 30 small chat calls)

A case = (the language this person usually speaks or "", the talk so far + the message, the language expected, letters expected: native / latin).
The phone always says English: that must never decide."""
from __future__ import annotations

import os
import re
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ.setdefault("PODX_DATABASE_PATH", str(Path(tempfile.mkdtemp()) / "language.db"))
os.environ.setdefault("SESSION_TOKEN_SECRET", "language-check-only-not-a-real-secret-01")

CAPS = ["meaning_tags", "app_actions", "shop_menu", "suggestions", "phase1_only", "auto_open", "buyer_mode", "answer_card", "chat_cards", "one_setup", "lang_lock"]
N, L = "native", "latin"
CASES: list[tuple[str, list[str], str, str]] = [
    ("", ["frize konali"], "te", L),
    ("te", ["dep frezee"], "te", L),
    ("", ["frize konali", "What size fridge do you want?", "dep frezee"], "te", L),
    ("", ["నాకు ఫ్రిజ్ కావాలి", "ఎంత పెద్దది కావాలి?", "dep frezee"], "te", N),
    ("", ["fridge konali anukuntuna entha avthadi"], "te", L),
    ("te", ["washing machine 7kg"], "te", L),
    ("", ["ma abbai ki cycle"], "te", L),
    ("", ["AC lagwana hai ghar me"], "hi", L),
    ("", ["mujhe purana phone bechna h"], "hi", L),
    ("", ["fridge vaanganum"], "ta", L),
    ("", ["fridge thagolbeku"], "kn", L),
    ("", ["fridge vanganam"], "ml", L),
    ("", ["ekta fridge kinbo"], "bn", L),
    ("", ["mala fridge ghyaycha aahe"], "mr", L),
    ("", ["ਮੈਨੂੰ ਫਰਿੱਜ ਚਾਹੀਦਾ ਹੈ"], "pa", N),
    ("", ["મારે ફ્રિજ લેવું છે"], "gu", N),
    ("", ["నాకు మంచి ఫ్రిజ్ చెప్పు"], "te", N),
    ("te", ["मुझे फ्रिज लेना है"], "hi", N),
    ("te", ["I want to buy a fridge for a family of four, which size is enough?"], "en", L),
    ("te", ["నాకు ఫ్రిజ్ కావాలి", "ఎంత పెద్దది కావాలి?", "Please tell me which one uses less electricity"], "en", L),
    ("te", ["Please tell me which fridge uses less electricity", "Inverter models use less.", "sare 5 star enta untadi"], "te", L),
    ("", ["I need a deep freezer", "What size?", "ok"], "en", L),
    ("te", ["నాకు ఫ్రిజ్ కావాలి", "Which size do you want?", "ok"], "te", N),
    ("en", ["deep freezer"], "en", L),
    ("te", ["Samsung 253L"], "te", ""),
    ("hi", ["Samsung 253L"], "hi", L),
    ("te", ["Translate into Hindi: I will come tomorrow morning"], "", N),
    ("", ["enta"], "te", ""),
    ("", ["bathroom tap leak avthundi"], "te", L),
    ("", ["ghar ke liye sofa dekhna tha"], "hi", L),
    ("", ["scooty service pannanum"], "ta", L),
    ("", ["bike repair madsbeku"], "kn", L),
    ("", ["best phone under 15000"], "en", L),
    ("te", ["biryani"], "te", ""),
    ("te", ["how much is a new tyre"], "en", L),
    ("", ["akka pelli ki chira"], "te", L),
    ("", ["plumber ni pampandi"], "te", L),
    ("", ["dudh kitne ka hai"], "hi", L),
    ("", ["naalaikku car venum"], "ta", L),
    ("te", ["presher cuker 5 ltr"], "te", L),
    ("te", ["ratri 9 ki marchu"], "te", L),
    ("te", ["repu ratri amma ki phone cheyyali"], "te", ""),
    ("te", ["naalaikku car venum"], "ta", L),
]
WISHES = [("from now on answer me in Hindi only", "hi"), ("ఇకనుంచి ఇంగ్లీష్‌లోనే చెప్పు", "en"), ("write a birthday wish in Hindi", ""), ("naku telugu lo cheppu idi", ""),
          ("యాప్ మొత్తం ఇంగ్లీష్‌లో పెట్టు", ""), ("app buttons hindi lo kavali", "")]


def main() -> int:
    from fastapi.testclient import TestClient

    from app.services import auto_language, romanized_language
    from app.services.session_tokens import issue_token
    from server import app, container

    client, db = TestClient(app), str(container.settings.database_path)
    took, real = [], auto_language.Hearing.__init__

    def listening(self, ask, *args, **kwargs):
        def timed(prompt):
            began = time.monotonic()
            got = ask(prompt)
            took.append((time.monotonic() - began, got))
            return got
        real(self, timed, *args, **kwargs)

    auto_language.Hearing.__init__ = listening

    def say(n: int, usual: str, talk: list[str]) -> dict:
        user = f"app-phone-9190000{n:05d}"
        for _ in range(3 if usual else 0):
            auto_language.learn(db, user, usual, "two words")
        history = [{"role": "assistant" if i % 2 else "user", "text": t} for i, t in enumerate(talk[:-1])]
        return client.post("/api/in-app/assistant", headers={"Authorization": "Bearer " + issue_token(user, container.settings.session_token_secret)},
                           json={"message": talk[-1], "locale": "en", "capabilities": CAPS, "history": history}).json()

    bad = 0
    for n, (usual, talk, language, letters) in enumerate(CASES):
        took.clear()
        got = say(n, usual, talk)
        reply, lang = str(got.get("reply") or ""), str(got.get("reply_language") or "")
        native = sum(1 for ch in reply if any(a <= ord(ch) <= b for a, b, _ in romanized_language.SCRIPTS))
        wrote = N if native * 2 > len(re.findall(r"[A-Za-z]", reply)) else L
        reads = romanized_language.romanized_language(reply) if wrote == L else romanized_language.script_language(reply)
        mixed = bool(language) and reads not in (None, language, *(("hi",) if language == "mr" else ()))
        ok = bool(reply) and not mixed and (not language or lang == language) and letters in ("", wrote)
        bad += not ok
        print(f"{'ok ' if ok else 'BAD'}{' READS ' + str(reads) if mixed else ''} usual={usual or '-':2} {talk[-1][:60]!r} -> {lang} {wrote} (want {language or '-'} {letters}) heard={[f'{s:.2f}s ' + ' '.join(t.split()) for s, t in took]} | {reply[:110]!r} chips={got.get('suggestions')}", flush=True)
    for n, (words, wish) in enumerate(WISHES, 500):
        say(n, "te", [words])
        got = auto_language.remembered(db, f"app-phone-9190000{n:05d}")[0]
        ok = got == wish
        bad += not ok
        print(f"{'ok ' if ok else 'BAD'} wish {words!r} -> {got!r} (want {wish!r})", flush=True)
    print(f"{len(CASES) + len(WISHES) - bad} of {len(CASES) + len(WISHES)} right", flush=True)
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
