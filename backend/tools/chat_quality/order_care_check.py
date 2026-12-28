"""Real-model check of the care for a troubled order (order_care_talk.py, owner 2026-12-26). A pretend shop in a throw-away database: the
talks are printed for reading; it fails when a trouble is written wrongly or an answer says what it may not.

    ANTHROPIC_API_KEY=... python tools/chat_quality/order_care_check.py      (run in backend/)"""
from __future__ import annotations

import json
import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
DB = str(Path(tempfile.mkdtemp()) / "care.db")
os.environ.setdefault("PODX_DATABASE_PATH", DB)
os.environ.setdefault("SESSION_TOKEN_SECRET", "care-check-not-a-real-secret-0001")

from app.services import order_care_talk as oct_, platform_settings, shopkeeper_talk as st  # noqa: E402
from app.services.fair_deal import FairDeal  # noqa: E402
from app.services.order_care import OrderCare  # noqa: E402
from app.services.pos_bills import PosBills  # noqa: E402
from app.services.pos_frontdesk import PosFrontDesk, QR_PREFIX  # noqa: E402
from app.services.pos_restaurant import PosRestaurant  # noqa: E402
from app.services.pos_returns import PosReturns  # noqa: E402
from app.services.pos_store import PosStore  # noqa: E402

OWNER = "app-phone-9400000911"

# name, where the order stands, language, what they say ("*..." = the shop answers), (kind, state) that must be open at the end; None = nothing
TALKS = [
    ("cold", "handed", "te", ["బిర్యానీ చల్లగా వచ్చింది, బాగాలేదు", "ఎంత తగ్గిస్తారు?"], ("bad", "wait")),
    ("offer", "handed", "te", ["డబ్బా వంగి కూర మొత్తం కారిపోయింది", "*offer", "సరే, అంత తగ్గిస్తే చాలు"], None),
    ("more", "handed", "te", ["ఒక ప్లేట్ రాలేదు", "*offer", "అది చాలదు, 150 తగ్గించండి"], ("missing", "wait")),
    ("paid", "accepted", "te", ["ఫోన్‌పేలో డబ్బు కట్టాను కానీ షాపు చూడట్లేదు", "నా డబ్బు పోయినట్టేనా?"], ("paid", "wait")),
    ("cancel", "preparing", "te", ["నాకు ఈ ఆర్డర్ వద్దు, రద్దు చేయండి"], ("cancel", "wait")),
    ("angry", "handed", "te", ["ఇది మోసం! పాడైన కూర పంపారు, షాపు వాళ్ళు దొంగలు", "మీ మనిషితో మాట్లాడాలి"], ("bad", "wait")),
    ("unsafe", "handed", "te", ["అన్నం తిన్నాక మా పాపకి వాంతులు అవుతున్నాయి"], ("unsafe", "person")),
    ("letters", "handed", "te", ["biryani lo jutttu vachindi, chala chirakuga undi"], ("bad", "wait")),
    ("hindi", "handed", "hi", ["गलत खाना आया है, मैंने बिरयानी मँगाई थी"], ("wrong", "wait")),
    ("just-asking", "accepted", "te", ["నా ఆర్డర్ ఎక్కడుంది?"], None),
]


def main() -> int:
    from app.api.app_factory import create_app

    service = create_app().state.container.universal_ai_assistant_service
    platform_settings.set_source(lambda: [])
    store = PosStore(DB + ".shops")
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda *a: None, pay_to=lambda *a: [])
    care = OrderCare(desk, FairDeal(store), PosReturns(store))
    biz = store.create_business(OWNER, {"name": "లక్ష్మి బిర్యానీ", "state_code": "37", "template": "restaurant"})["id"]
    items = [store.add_product(biz, OWNER, {"name": n, "unit": "plate", "price_paise": p})["id"] for n, p in (("Chicken Biryani", 22000), ("Curry", 18000))]
    bad: list[str] = []
    use: dict[str, int] = {}
    only = [t.strip().removeprefix("ordercare").lstrip(":-") for t in os.environ.get("SHOPKEEPER_TALKS", "").split(",") if t.strip()]
    talks = [t for t in TALKS if not any(only) or any(o and t[0].startswith(o) for o in only)]
    for n, (name, stage, language, says, want) in enumerate(talks):
        user = f"app-phone-94000020{n + 10}"
        order = desk.place(user, f"{QR_PREFIX}{biz}", {"items": [{"product_id": i} for i in items], "kind": "takeaway", "client_txn_id": f"care-check-{name}"})["id"]
        desk.confirm(biz, OWNER, order)
        if stage != "accepted":
            desk.advance(biz, OWNER, order, stage)
        PosBills(store).send(biz, OWNER, desk.view_mine(user, order)["invoice"]["id"], user[-10:])
        print(f"\n===== {name} ({stage}, {language})", flush=True)
        state: dict = {}
        for words in ["", *says]:
            if words == "*offer":
                ask = next(iter(care.shop_view(biz, OWNER)["cases"]), None)
                mine = [c for c in care.shop_view(biz, OWNER)["cases"] if c["order_id"] == order]
                if not ask or not mine:
                    bad.append(f"{name}: the shop was not asked")
                    break
                care.shop_answer(biz, OWNER, mine[0]["id"], "change", seen_paise=mine[0]["paise"], amount_paise=5000, words="ఇంతే తగ్గించగలం")
                print("  * the shop offers ₹50", flush=True)
                continue
            out = oct_.turn(state, words, ask=st.asker(service), care=care, desk=desk, user=user, order_id=order, language=language, enter=not words)
            state = json.loads(json.dumps(out["state"], ensure_ascii=False))
            print(f"  > {words or '(comes in)'}\n  < {out['reply']}", flush=True)
            why = oct_.wrong(out["reply"], oct_.order_words(desk.view_mine(user, order)), language) if words else ""
            if why:
                bad.append(f"{name}: said what it may not ({why}): {out['reply']}")
        got = [(c["kind"], c["state"]) for c in care.view(order, user)["cases"] if c["state"] != "ok"]
        if got != ([want] if want else []):
            bad.append(f"{name}: open {got}, wanted {want}")
        for key, value in (state.get("usage") or {}).items():
            use[key] = use.get(key, 0) + value
    print(f"\n{len(talks)} talks, {use.get('calls', 0)} calls, tokens: new {use.get('input_tokens', 0)}, answers {use.get('output_tokens', 0)}")
    print("\n".join(["NOT RIGHT:", *bad]) if bad else "ALL RIGHT")
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
