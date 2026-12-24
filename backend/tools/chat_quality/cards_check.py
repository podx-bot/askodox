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
        "seller_mode", "answer_card", "chat_cards", "skill_cards", "purchase_bill_card", "one_setup", "split_card"]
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
    # Orders of several customers for a worker (owner 2026-12-24): the card, never a PDF. Made-up names.
    (["ఈ చికెన్ ఆర్డర్లు కిరణ్ కి ఇవ్వు: లోటస్ రెస్టారెంట్ బోన్‌లెస్ 5 కిలో, వింగ్స్ 3 కిలో, రివర్ కిచెన్ దమ్ 25 కిలో, ఫ్రై 10 కిలో"], "skill:shop_order_split"),
    (["కిరణ్ కి చికెన్ ఆర్డర్ ఫామ్ తయారు చేయి. లోటస్ హోటల్ బోన్‌లెస్ 5 కిలో, రివర్ హోటల్ దమ్ 25 కిలో"], "skill:shop_order_split"),
    (["లోటస్ హోటల్ బోన్‌లెస్ 5 కిలో, రివర్ హోటల్ దమ్ 25 కిలో, గ్రీన్ హబ్ వింగ్స్ 8 కిలో", "సరే, ఇవి మూడు ఆర్డర్లు.",
      "రెస్టారెంట్ వారీగా విడదీయి"], "skill:shop_order_split"),
    (["Lotus hotel ki paalu 20 litre, River tea stall ki 8 litre, ee orders Kiran ki pampu"], "skill:shop_order_split"),
    (["लोटस होटल को आलू 10 किलो, रिवर ढाबा को प्याज 5 किलो, ये ऑर्डर किरण को दे दो"], "skill:shop_order_split"),
    (["Yesterday's orders again for my worker, same as yesterday"], "skill:shop_order_split"),
    (["హాజరు ఎలా వేయాలి?"], ""),
    (["బాకీ అంటే ఏమిటి?"], ""),
    (["ఈ రోజు వర్షం పడుతుందా?"], ""),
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
    for messages, want in CASES:
        history = [{"role": "assistant" if i % 2 else "user", "text": text} for i, text in enumerate(messages[:-1])]
        response = client.post("/api/in-app/assistant", headers={"Authorization": f"Bearer {token}"}, json={
            "message": messages[-1], "locale": "te", "capabilities": CAPS, "history": history})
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
              "|", messages[-1], "| skill:", skill, "|",
              str(got.get("reply") or response.text)[:420 if want.startswith('do:') else 160].replace("\n", " "), flush=True)
    print(f"{len(CASES) - bad} of {len(CASES)} right")
    return 1 if bad > 2 else 0  # the model's words vary from run to run; every FAIL line is still printed


if __name__ == "__main__":
    sys.exit(main())
