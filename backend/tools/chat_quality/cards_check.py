"""Real-model check of the in-chat cards a signed-in seller gets (owner phone test 2026-12-23: "customers must pay first
for delivery" was explained instead of set, so no yes / change / no row came).

    ANTHROPIC_API_KEY=... python tools/chat_quality/cards_check.py      (run in backend/, about 23 small chat calls)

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
        "seller_mode", "answer_card", "chat_cards", "skill_cards", "purchase_bill_card", "one_setup", "marketing_cards", "camera_cards"]
ME_SIDE = "me: "  # asked on the Me side by someone who has a shop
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
    (["సీత 200 ఇచ్చింది, బాకీలో వేసుకో"], "skill:shop_dues"),
    (["Ravi paid 1000 of his due"], "skill:shop_dues"),
    (["టీ ధర 15 కి మార్చు"], "skill:shop_prices"),
    (["రెండు కాఫీ, మూడు టీ"], "skill:shop_new_bill"),
    (["రెండు కాఫీ, మూడు టీ", "సరే.", "బిల్లు వెయ్యాలి"], "skill:shop_new_bill"),
    (["హాజరు ఎలా వేయాలి?"], ""),
    (["బాకీ అంటే ఏమిటి?"], ""),
    # Asked ABOUT a job = words only; asked to SEE their own records = the card (2026-12-24).
    (["బిల్లు ఎలా వేయాలి?"], ""),
    (["How do I send an offer to customers?"], ""),
    (["ग्राहक का बकाया कैसे लिखें?"], ""),
    (["నాకు ఎవరెవరు బాకీ ఉన్నారు?"], "skill:shop_dues"),
    (["ఈ రోజు హాజరు వేద్దాం"], "skill:shop_attendance"),
    (["ఈ రోజు వర్షం పడుతుందా?"], ""),
    (["నా షాప్ లింక్ ఇవ్వు"], "skill:shop_link"),
    (["me: నా షాప్ లింక్ ఇవ్వు"], "skill:shop_link"),
    (["share my shop link"], "skill:shop_link"),
    (["ఆఫర్ అందరికీ పంపు"], "skill:send_offer"),
    (["సంక్రాంతి శుభాకాంక్షలు పోస్ట్ పెట్టు"], "skill:shop_post"),
    (["రమణ 9876501234 కస్టమర్ గా చేర్చు"], "skill:shop_customers"),
    (["me: బాకీలు చూపించు"], "skill:shop_dues"),
    (["బాకీలు చూపించు"], "skill:shop_dues"),
    (["naa shop link WhatsApp lo pampu"], "skill:shop_link"),
    (["కస్టమర్ల లిస్ట్ చూపించు"], "skill:shop_customers"),
    (["మన షాప్‌లో ఆయిల్ స్టాక్ ఎంత ఉంది?"], "skill:shop_find"),
    (["5 లీటర్ల ఆయిల్ ఎక్కడ పెట్టాం?"], "skill:shop_find"),
    (["ఫోటో తీసి గుడ్లు లెక్కపెట్టు"], "skill:shop_count"),
    (["ఈ రోజు షాప్ కెమెరాలు ఏం చూశాయి?"], "skill:camera_today"),
    (["కెమెరా పనులు ఎవరికి ఇవ్వాలో పెట్టు"], "skill:camera_people"),
    (["పాలు 20 ప్యాకెట్లు వచ్చాయి"], "skill:shop_stock_in"),
    (["me: 2 కిలోల చికెన్ కావాలి"], ""),
    (["షాప్ లింక్ అంటే ఏమిటి?"], ""),
    # Should I keep this item? (2026-12-24): the answer itself, from pretend shopping rows (_Shops below).
    (["స్టీల్ బాటిల్ 1 లీటర్ పెట్టనా? మూడు వందల ఇరవై కి ఇస్తున్నారు"], "do:stock_check:\u20b9320\n"),
    (["na kirana shop lo steel bottle pettana, 320 ki vastundi"], "do:stock_check:\u20b9320\n"),
    (["Will phone covers sell in my shop?"], "do:stock_check"),
    (["నా షాప్‌లో కొత్తగా ఏం పెట్టొచ్చు?"], "do:stock_check"),
    (["స్టీల్ బాటిల్ 1 లీటర్ పెట్టనా? 320 కి ఇస్తున్నారు", "పెట్టొచ్చు, కొనే ధర ₹320.", "₹285 కి ఇస్తే పెట్టనా?"], "do:stock_check:\u20b9285\n"),
    (["స్టీల్ బాటిల్ ₹510 నా షాప్‌లో పెట్టు"], "skill:shop_items"),
]


class _Shops:
    """Pretend outside shops (no search key here): the real model still reads the ask and picks the rows."""
    last_error = False
    configured = True

    def __init__(self):
        self.providers = [self]

    def shopping(self, query, limit=20):
        rows = [("Steel Water Bottle 1 Litre", 499, 1240), ("Insulated Steel Bottle 1000 ml", 549, 310),
                ("1L Stainless Steel Bottle", 489, 95), ("Steel Bottle 1 L pack of 3", 1399, 80),
                ("Silicone cover for steel bottle", 99, 40), ("Hard Phone Cover", 199, 2100),
                ("Shockproof Phone Case", 249, 800), ("Clear Phone Cover", 149, 90)]
        return [{"title": t, "price": f"\u20b9{p:,}.00", "shop": f"Shop {i}", "reviews": r, "url": f"https://s{i}.example/x"}
                for i, (t, p, r) in enumerate(rows)]

    def __call__(self, query, limit=8):
        return [{"title": "Best selling items", "snippet": "Steel bottles and phone covers sell well", "url": "https://x.example/1",
                 "host": "x.example"}]


def main() -> int:
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.services.session_tokens import issue_token

    app = create_app()
    client = TestClient(app)
    from app.services import stock_check

    real_run = stock_check.run
    stock_check.run = lambda *a, **kw: real_run(*a, **{**kw, "chain": _Shops()})
    token = issue_token("app-phone-9000000001", os.environ["SESSION_TOKEN_SECRET"])
    bad = 0
    from app.api.routes import in_app_assistant

    in_app_assistant._has_shop = lambda request, user: user.endswith("2")
    keeper = issue_token("app-phone-9000000002", os.environ["SESSION_TOKEN_SECRET"])
    for messages, want in CASES:
        me = messages[-1].startswith(ME_SIDE)
        messages = [*messages[:-1], messages[-1].removeprefix(ME_SIDE)]
        history = [{"role": "assistant" if i % 2 else "user", "text": text} for i, text in enumerate(messages[:-1])]
        response = client.post("/api/in-app/assistant", headers={"Authorization": f"Bearer {keeper if me else token}"}, json={
            "message": messages[-1], "locale": "te", "capabilities": [("buyer_mode" if c == "seller_mode" and me else c) for c in CAPS], "history": history})
        got = response.json() if response.status_code == 200 else {}
        skill = str((got.get("entities") or {}).get("skill") or "")
        if want.startswith("do:"):
            _do, action, cost = (want + ":").split(":", 2)  # cost = the buying price line that must be in the sum
            line = f"\u0c15\u0c4a\u0c28\u0c47 \u0c27\u0c30: {cost.rstrip(':')}"
            ok = got.get("action") == action and "\u20b9" in str(got.get("reply")) and (
                not cost.strip(":") or line in str(got.get("reply")))
        else:
            ok = got.get("chat_card", "?") in want.partition(":")[0].split("|") and (":" not in want or skill == want.partition(":")[2])
        bad += not ok
        print("OK  " if ok else "FAIL", "| want", want or "-", "| got", got.get("chat_card") or "-", "|", got.get("action"),
              "|", messages[-1], "| skill:", skill or [got.get("app_action"), got.get("entities")] if not ok else skill, "|",
              str(got.get("reply") or response.text)[:420 if want.startswith('do:') else 160].replace("\n", " "), flush=True)
    print(f"{len(CASES) - bad} of {len(CASES)} right")
    return 1 if bad > 2 else 0  # the model's words vary from run to run; every FAIL line is still printed


if __name__ == "__main__":
    sys.exit(main())
