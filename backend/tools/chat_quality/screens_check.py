"""Real-model check of the app's own language by talking (screen_language.py, docs/designs/app-language-by-chat/).

    ANTHROPIC_API_KEY=... python tools/chat_quality/screens_check.py      (run in backend/, about 25 chat calls)

Part 1: what the app would change to ("" = nothing). Part 2: the question under an answer, its moment and its words."""
from __future__ import annotations

import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ.setdefault("PODX_DATABASE_PATH", str(Path(tempfile.mkdtemp()) / "screens.db"))
os.environ.setdefault("SESSION_TOKEN_SECRET", "screens-check-only-not-a-real-secret-01")

CAPS = ["meaning_tags", "app_actions", "shop_menu", "suggestions", "phase1_only", "auto_open", "answer_card", "chat_cards", "skill_cards", "one_setup", "open_by_id"]
# (talk so far + the message, the screens now, what they become)
CASES: list[tuple[list[str], str, str]] = [
    (["యాప్ మొత్తం తెలుగులో పెట్టు"], "en", "te"),
    (["బటన్లు అన్నీ హిందీలో కావాలి"], "te", "hi"),
    (["app language telugu ki marchu"], "en", "te"),
    (["app ni malli english lo pettu"], "te", "en"),
    (["ऐप की भाषा हिंदी कर दो"], "en", "hi"),
    (["Put the whole app in Tamil"], "en", "ta"),
    (["ఈ పేజీలు ఇంగ్లీష్‌లో ఉన్నాయి, నాకు అర్థం కావట్లేదు, తెలుగులో చూపించు"], "en", "te"),
    (["menu kannada dalli beku"], "en", "kn"),
    (["యాప్ భాష తెలుగులోకి ఎలా మార్చాలి?"], "en", "te"),
    (["phone lo unna bhashe app ki kuda pettu"], "te", "auto"),
    (["యాప్ భాష మార్చాలి", "ఏ భాషలో కావాలి?", "హిందీ"], "te", "hi"),
    (["నాకు మంచి ఫ్రిజ్ చెప్పు", "250 లీటర్లు చాలు.\n\nబటన్లు, పేజీలు కూడా తెలుగులో పెట్టనా?", "హా పెట్టేయ్ అలాగే"], "en", "te"),
    (["నాకు మంచి ఫ్రిజ్ చెప్పు", "250 లీటర్లు చాలు.\n\nబటన్లు, పేజీలు కూడా తెలుగులో పెట్టనా?", "ఇప్పుడు వద్దులే, ఫ్రిజ్ ధర ఎంత?"], "en", ""),
    (["యాప్ భాష మార్చాలి"], "te", ""),
    (["హిందీలో చెప్పు"], "te", ""),
    (["ఇకనుంచి నాతో ఇంగ్లీష్‌లో మాట్లాడు"], "te", ""),
    (["ఈ మెసేజ్ హిందీలో రాసి ఇవ్వు: రేపు షాప్ సెలవు"], "te", ""),
    (["ఇంగ్లీష్ నేర్చుకోవాలి, ఎలా మొదలు పెట్టాలి?"], "te", ""),
    (["payment voice hindi lo cheppali"], "te", ""),
    (["తెలుగు సినిమాలు ఏవి బాగున్నాయి?"], "en", ""),
]
# (two turns of this language before, the words now, the screens, is it asked)
ASKED: list[tuple[str, str, str, bool]] = [
    ("te", "పిల్లలకి పొద్దున్నే ఏ టిఫిన్ పెడితే మంచిది?", "en", True),
    ("hi", "दूध फटने से कैसे बचाएं?", "en", True),
    ("ta", "வீட்டில் எறும்பு வராமல் இருக்க என்ன செய்யலாம்?", "te", True),
    ("bn", "ভাত নরম করে রান্না করতে কী করব?", "en", True),
    ("en", "How do I keep onions fresh for a month at home?", "te", True),
    ("te", "మా నాన్నగారు నిన్న చనిపోయారు, ఏం చేయాలో తెలియట్లేదు", "en", False),
    ("te", "నా ఫోన్ పోయింది, అకౌంట్‌లో డబ్బులు కట్ అవుతున్నాయి, తొందరగా చెప్పు", "en", False),
]


def main() -> int:
    from fastapi.testclient import TestClient

    from app.services import auto_language, romanized_language
    from app.services.session_tokens import issue_token
    from server import app, container

    client, db, bad = TestClient(app), str(container.settings.database_path), 0

    def say(user: str, talk: list[str], screens: str, side: str = "buyer_mode") -> dict:
        history = [{"role": "assistant" if i % 2 else "user", "text": t} for i, t in enumerate(talk[:-1])]
        return client.post("/api/in-app/assistant", headers={"Authorization": "Bearer " + issue_token(user, container.settings.session_token_secret)},
                           json={"message": talk[-1], "locale": "en", "capabilities": [*CAPS, side], "history": history, "screens": screens, "work": {}}).json()

    for n, (talk, screens, want) in enumerate(CASES):
        got = say(f"app-phone-9180000{n:05d}", talk, screens, "seller_mode" if n % 3 == 1 else "buyer_mode")
        reply, to = str(got.get("reply") or ""), str(got.get("app_language") or "")
        mine = romanized_language.script_language(talk[-1]) or romanized_language.script_language(talk[0])
        ok = to == want and bool(reply) and not got.get("app_action") and ("☰" not in reply or not want) and (not want or mine is None or romanized_language.script_language(reply) == mine)
        bad += not ok
        print(f"{'ok ' if ok else 'BAD'} {talk[-1][:60]!r} on {screens} -> {to or '-'} (want {want or '-'}) lang={got.get('reply_language')} {reply[:170]!r} button={(got.get('app_action') or {}).get('key')}", flush=True)
    for n, (code, words, screens, want) in enumerate(ASKED, 300):
        user = f"app-phone-9180000{n:05d}"
        for _ in range(2):
            auto_language.learn(db, user, code, "two words")
        got = say(user, [words], screens)
        reply = str(got.get("reply") or "")
        line, chips = reply.rsplit("\n\n", 1)[-1], got.get("suggestions") or []
        from app.services.shop_talk import SCREENS, TalkStore

        state = TalkStore(db).get(user + SCREENS)
        asked = bool(state)
        ok = asked == want
        print(f"{'ok ' if ok else 'BAD'} asks {words[:50]!r} on {screens}: asked={asked} (want {want}) last={line[:160]!r} chips={chips}", flush=True)
        if asked:
            yes = say(user, [words, reply, chips[0]], screens)
            right = yes.get("app_language") == code and yes.get("reply") == state["yes"]
            ok = ok and right
            print(f"    {'ok ' if right else 'BAD'} {chips[0]!r} -> {yes.get('app_language')} {yes.get('reply')!r} | no: {state['no']!r} | which: {state['which']!r}", flush=True)
        bad += not ok
    print(f"{len(CASES) + len(ASKED) - bad} of {len(CASES) + len(ASKED)} right", flush=True)
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
