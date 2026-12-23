"""Real-model check of the in-chat cards a signed-in seller gets (owner phone test 2026-12-23: "customers must pay first
for delivery" was explained instead of set, so no yes / change / no row came).

    ANTHROPIC_API_KEY=... python tools/chat_quality/cards_check.py      (run in backend/, about 17 small chat calls)

A case = the messages so far (person, ASKODOX, person ...) -> the card expected ("" = words only)."""
from __future__ import annotations

import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ.setdefault("PODX_DATABASE_PATH", str(Path(tempfile.mkdtemp()) / "cards.db"))
os.environ.setdefault("SESSION_TOKEN_SECRET", "cards-check-only-not-a-real-secret-0001")

CAPS = ["meaning_tags", "app_actions", "shop_menu", "suggestions", "phase1_only", "auto_open", "shopping_tools",
        "seller_mode", "answer_card", "chat_cards", "skill_cards", "purchase_bill_card", "one_setup"]
ASKED = "డెలివరీకి ముందే డబ్బు కట్టాలనే నియమం మీ షాప్ ఆర్డర్ల కోసం సెట్ చేయవచ్చు. మీరు ఈ నియమం పెట్టాలనుకుంటున్నారా?"
CASES: list[tuple[list[str], str]] = [
    (["డెలివరీకి కస్టమర్లు ముందే డబ్బు కట్టాలి"], "order_rule"),
    (['"డెలివరీకి కస్టమర్లు ముందే డబ్బు కట్టాలి"'], "order_rule"),
    (["delivery ki munde dabbulu kattali"], "order_rule"),
    (["Customers must pay first for delivery"], "order_rule"),
    (["ग्राहक डिलीवरी से पहले पैसे दें"], "order_rule"),
    (["కస్టమర్లు డెలివరీ అందాక డబ్బు కడితే చాలు"], "order_rule"),
    (["రాత్రి 10 తర్వాత ఆర్డర్లు వద్దు"], "order_rule"),
    (["కనీసం 200 ఆర్డర్ ఉండాలి"], "order_rule"),
    (["డెలివరీకి కస్టమర్లు ముందే డబ్బు కట్టాలి", ASKED, "అవును"], "order_rule"),
    # The card endpoint offers nothing for a question (is_question), so either answer ends in the explanation.
    (["ముందే డబ్బు కట్టడం ఎలా పని చేస్తుంది?"], "|order_rule"),
    (["What does cash on delivery mean?"], ""),
    (["ఈ రోజు ఎవరు పనికి వచ్చారో వేయి"], "skill:shop_attendance"),
    (["రాము బాకీ 500 కట్టాడు"], "skill:shop_dues"),
    (["టీ ధర 15 కి మార్చు"], "skill:shop_prices"),
    (["హాజరు ఎలా వేయాలి?"], ""),
    (["బాకీ అంటే ఏమిటి?"], ""),
    (["ఈ రోజు వర్షం పడుతుందా?"], ""),
]


def main() -> int:
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.services.session_tokens import issue_token

    app = create_app()
    client = TestClient(app)
    token = issue_token("app-phone-9000000001", os.environ["SESSION_TOKEN_SECRET"])
    bad = 0
    for messages, want in CASES:
        history = [{"role": "assistant" if i % 2 else "user", "text": text} for i, text in enumerate(messages[:-1])]
        response = client.post("/api/in-app/assistant", headers={"Authorization": f"Bearer {token}"}, json={
            "message": messages[-1], "locale": "te", "capabilities": CAPS, "history": history})
        got = response.json() if response.status_code == 200 else {}
        skill = str((got.get("entities") or {}).get("skill") or "")
        ok = got.get("chat_card", "?") in want.partition(":")[0].split("|") and (":" not in want or skill == want.partition(":")[2])
        bad += not ok
        print("OK  " if ok else "FAIL", "| want", want or "-", "| got", got.get("chat_card") or "-", "|", got.get("action"),
              "|", messages[-1], "| skill:", skill, "|",
              str(got.get("reply") or response.text)[:160].replace("\n", " "), flush=True)
    print(f"{len(CASES) - bad} of {len(CASES)} right")
    return 1 if bad > 2 else 0  # the model's words vary from run to run; every FAIL line is still printed


if __name__ == "__main__":
    sys.exit(main())
