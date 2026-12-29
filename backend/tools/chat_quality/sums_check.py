"""Real-model check of sums (owner 2026-12-29): a drawn page of weights is read by the real photo reader, then added up in the chat on both
sides (a shop's talk, an ordinary person), each talk three times. Fails when one total is wrong.

    ANTHROPIC_API_KEY=... python tools/chat_quality/sums_check.py      (run in backend/, about 24 questions)"""
from __future__ import annotations

import io
import os
import random
import re
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ.setdefault("PODX_DATABASE_PATH", str(Path(tempfile.mkdtemp()) / "sums.db"))
os.environ.setdefault("SESSION_TOKEN_SECRET", "sums-check-not-a-real-secret-0001")
sys.path.insert(0, str(Path(__file__).resolve().parent))
from shop_talk_check import CAPS  # noqa: E402


def page(rows: list[tuple[float, int]]) -> bytes:
    """A weighing page: serial, weight, birds, in two columns."""
    from PIL import Image, ImageDraw, ImageFont

    image = Image.new("RGB", (1000, 1250), "#fbf8ee")
    draw = ImageDraw.Draw(image)
    font = ImageFont.load_default(size=34)
    for side in (0, 1):
        draw.text((60 + side * 480, 40), "No   Weight   Birds", font=font, fill="#223")
    for n, (weight, birds) in enumerate(rows):
        side, line = divmod(n, 20)
        x, y = 60 + side * 480, 100 + line * 54
        draw.text((x, y), f"{n + 1}", font=font, fill="#223")
        draw.text((x + 95, y), f"{weight:.2f}", font=font, fill="#223")
        draw.text((x + 285, y), f"{birds}", font=font, fill="#223")
    out = io.BytesIO()
    image.save(out, "JPEG", quality=88)
    return out.getvalue()


def main() -> int:
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.api.routes import pos_frontdesk, test_runs
    from app.services.attachment_facts import attachment_facts
    from app.services.exact_sums import numbers
    from app.services.session_tokens import issue_token

    app = create_app()
    client = TestClient(app)
    test_runs.who_tests = lambda *_a: (None, True)

    class _Req:
        pass

    _Req.app = app
    owner, person = "app-phone-9200009901", "app-phone-9200009902"
    pos_frontdesk._store(_Req).create_business(owner, {"name": "Sai Chicken", "registration_type": "unregistered", "state_code": "37"})
    heads = {who: {"Authorization": f"Bearer {issue_token(who, app.state.container.settings.session_token_secret)}"} for who in (owner, person)}
    for who in (owner, person):  # testers: a wrong total is put right before or under the answer (answer_checker.py), as on their phones
        test_runs._store(app.state.container).add_tester(who)

    def in_the_end(got: dict, who: str) -> str:
        """What stands in the chat when the look at the answer is over."""
        for _ in range(20 if got.get("check_id") else 0):
            time.sleep(3)
            end = client.get(f"/api/in-app/answer-check/{got['check_id']}", headers=heads[who]).json()
            if end["state"] != "wait":
                return end.get("text") or str(got.get("reply") or "")
        return str(got.get("reply") or "")

    luck = random.Random(29)
    rows = [(luck.randrange(3500, 5200) / 100, luck.randrange(12, 25)) for _ in range(34)]
    weight, birds = round(sum(r[0] for r in rows), 2), sum(r[1] for r in rows)
    reader = app.state.container.universal_image_service
    read = reader._analyze_multi_ai(page(rows), "image/jpeg", "ఇవన్నీ కలుపు")
    facts = attachment_facts("image", read)
    print(facts, flush=True)
    lost = [r for r in rows if r[0] not in numbers(facts)]
    print(f"photo: {len(rows) - len(lost)} of {len(rows)} weights read", flush=True)
    bad = int(bool(lost))
    true_facts = "Shows: weighing page\nType: DOCUMENT\nVisible text: No, Weight, Birds ; " + " ; ".join(f"{n}) {w:.2f} , {b}" for n, (w, b) in enumerate(rows, 1))
    photo = f"\nAttachment facts: {true_facts}"
    talks = [
        ([("మొత్తం బరువు, మొత్తం కోళ్ళు కలిపి చెప్పు" + photo, [weight, birds]), ("కిలోకి 123 రూపాయలు చొప్పున మొత్తం ఎంత?", [round(weight * 123, 2)])], "both"),
        ([("motham weight entha" + photo, [weight]), ("daniki 123 kalupu", [round(weight + 123, 2)])], "both"),
        ([("ఈ బిల్లులు కలుపు: 1250, 890.50, 2310", [4450.5]), ("ఇంకో 123 రూపాయలు యాడ్ చెయ్యి", [4573.5])], "both"),
        ([("45.5, 46.25, 44, 47.35, 43.9 కలిపి 123 తో గుణించు", [round(227 * 123, 2)])], "both"),
    ]
    for said, _who in talks:
        for who in (owner, person):
            for _again in range(3 if who == owner else 2):
                history: list[dict] = []
                caps = CAPS if who == owner else [{"seller_mode": "buyer_mode"}.get(c, c) for c in CAPS if c != "shopping_tools"]
                for words, want in said:
                    got = client.post("/api/in-app/assistant", headers=heads[who], json={"message": words, "locale": "te", "capabilities": caps, "history": history}).json()
                    reply = in_the_end(got, who)
                    ok = bool(re.search(r"[\u0c00-\u0c7f]", reply)) and all(any(abs(n - w) < 0.006 or (w > 1000 and abs(n - w) < 0.51) for n in numbers(reply)) for w in want)
                    bad += not ok
                    print(f"{'OK  ' if ok else 'FAIL'} [{'shop' if who == owner else 'me'} {got.get('action')}] {words.split(chr(10))[0]} -> {reply}   want {want}", flush=True)
                    history += [{"role": "user", "text": words}, {"role": "assistant", "text": reply}]
    for words in ("బైక్ లోన్ తీసుకోవాలా, డబ్బు దాచుకుని కొనాలా?", "భిన్నాలు ఎలా కలపాలి, నేర్పించు"):
        got = client.post("/api/in-app/assistant", headers=heads[person], json={"message": words, "locale": "te", "capabilities": CAPS, "history": []}).json()
        ok = got.get("action") != "exact_sums" and bool(got.get("reply"))
        bad += not ok
        print(f"{'OK  ' if ok else 'FAIL'} not a sum [{got.get('action')}] {words}", flush=True)
    print(f"{bad} wrong", flush=True)
    return int(bool(bad))


if __name__ == "__main__":
    raise SystemExit(main())
