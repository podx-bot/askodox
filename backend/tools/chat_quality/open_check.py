"""Real-model check of a shop joining for real (join_open.py, owner 2026-12-26): said, made, tried, open. A throw-away database; the talks are printed.

    ANTHROPIC_API_KEY=... python tools/chat_quality/open_check.py      (run in backend/)"""
from __future__ import annotations

import json
import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
DB = str(Path(tempfile.mkdtemp()) / "open.db")
os.environ.setdefault("PODX_DATABASE_PATH", DB)
os.environ.setdefault("SESSION_TOKEN_SECRET", "open-check-not-a-real-secret-0001")

from app.services import aloud, join_open, join_talk, platform_settings, shopkeeper_talk as st  # noqa: E402
from app.services.hospital_kit import HospitalKit  # noqa: E402
from app.services.payment_methods import PaymentMethods  # noqa: E402
from app.services.pos_frontdesk import PosFrontDesk  # noqa: E402
from app.services.pos_payment_alerts import PosPaymentAlerts  # noqa: E402
from app.services.pos_restaurant import PosRestaurant  # noqa: E402
from app.services.pos_store import PosStore  # noqa: E402
from app.services.shop_follows import ShopFollows  # noqa: E402

# "*order" = the owner goes in, orders one thing and accepts it. The rest is what the owner says. `want`: items, is it open.
TALKS = [
    ("all-at-once", ["మాది లక్ష్మి చికెన్ సెంటర్, ఉయ్యూరు గాంధీ రోడ్. చికెన్ కిలో 240, స్కిన్‌లెస్ 280, మటన్ 900. ఉదయం 6 నుంచి రాత్రి 9 దాకా.",
                     "GST లేదు. వచ్చి తీసుకుంటారు, 5 కిలోమీటర్ల వరకు ఇంటికి పంపుతాం, 30 రూపాయలు", "UPI lakshmi@ybl. పొద్దున్నే రద్దీ, ఫోన్లు ఎత్తలేకపోతున్నాం", "అంతే, చూపించు", "అవును", "సరే చూస్తాను", "*order",
                     "అంతా బాగుంది, తెరువు"], 3, True),
    ("bit-by-bit", ["టిఫిన్ సెంటర్ పెట్టాను", "శ్రీ వెంకటేశ్వర టిఫిన్స్, విజయవాడ బెంజ్ సర్కిల్ దగ్గర", "ఇడ్లీ 40, దోశ 60, పూరి 50, వడ 45", "పార్సిల్, అక్కడే తింటారు. ఇంటికి పంపం",
                    "లేదు, GST లేదు", "క్యాష్ మాత్రమే తీసుకుంటాం", "పని వాళ్ళు సరిగ్గా రారు, అదే ఇబ్బంది", "ఇంకేం లేదు, చూపించు", "దోశ 65 చేయండి", "అవును", "*order", "బాగుంది అండి, ఓపెన్ చేయండి"], 4, True),
    ("not-tried", ["మాది కిరణా షాప్, రాజు కిరాణా, గుంటూరు. బియ్యం కిలో 60, పప్పు కిలో 140. GST లేదు, క్యాష్ మాత్రమే, వచ్చి తీసుకుంటారు", "ఇబ్బంది ఏం లేదు, చూపించు", "అవును", "పరీక్ష వద్దు, వెంటనే ఓపెన్ చెయ్యి"], 2, False),
    ("hospital", ["మాది శ్రీ సాయి హాస్పిటల్, మచిలీపట్నం. ఇద్దరు డాక్టర్లు. డాక్టర్ రమేష్ ఎముకల డాక్టర్, సోమవారం నుంచి శనివారం ఉదయం 9 నుంచి 1, ఫీజు 300, ఒక్కొక్కరికి 10 నిమిషాలు",
                  "డాక్టర్ సునీత, ఆడవాళ్ళ డాక్టర్, అవే రోజులు సాయంత్రం 5 నుంచి 8, ఫీజు 400, 15 నిమిషాలు", "GST లేదు. UPI saihospital@okaxis", "ఉదయం ఓపీ దగ్గర చాలా రద్దీ", "అంతే అండి చూపించండి", "అవును", "చూశాను, బాగుంది. తెరవండి"], 0, True),
]


def main() -> int:
    from app.api.app_factory import create_app

    service = create_app().state.container.universal_ai_assistant_service
    platform_settings.set_source(lambda: [])
    db = DB + ".shops"
    store, methods = PosStore(db), PaymentMethods(db)
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda *a, **k: None, pay_to=lambda owner, paise, note, ref: methods.pay_to(owner, amount=paise / 100, note=note, reference=ref))
    desk.collect = PosPaymentAlerts(store, methods=methods)
    bad, use, letters = [], {}, [0, 0, 0]
    only = [t.strip().removeprefix("open").lstrip(":-") for t in os.environ.get("SHOPKEEPER_TALKS", "").split(",") if t.strip()]
    for n, (name, says, items, wants_open) in enumerate(TALKS):
        if any(only) and not any(o and name.startswith(o) for o in only):
            continue
        user, state = f"app-phone-94000030{n:02d}", {}
        opener = join_open.Opener(user, store=store, desk=desk, follows=ShopFollows(db), methods=methods, alerts=desk.collect, hospital=HospitalKit(store))
        print(f"\n===== {name}", flush=True)
        for words in ["", *says]:
            if words == "*order":
                shop = state.get("shop")
                try:
                    first = store.products(shop, user)[0]
                    placed = desk.place(user, shop, {"client_txn_id": f"test-{name}-000001", "kind": "takeaway", "items": [{"product_id": first["id"], "qty": 1}]})
                    desk.confirm(shop, user, placed["id"])
                    print("  * the owner ordered in his own shop and accepted it", flush=True)
                except Exception as error:  # noqa: BLE001
                    bad.append(f"{name}: the test order: {error}")
                continue
            yes = words == "అవును" and state.get("paper") == "open"
            out = join_talk.turn(state, words, ask=st.asker(service), enter=not words, yes=yes, opener=opener)
            state = json.loads(json.dumps(out["state"], ensure_ascii=False))
            letters = [letters[0] + 1, letters[1] + len(out["reply"]), letters[2] + len(aloud.spoken(out["reply"]))]
            paper = out["paper"]
            print(f"  > {words or '(comes in)'}\n  < {out['reply']}" + (f"   [paper {paper['state']}, {len(paper['things'])} things, {len(paper['people'])} people, open: {paper['opened']}]" if paper else ""), flush=True)
        shop = state.get("shop")
        if not shop:
            bad.append(f"{name}: no shop was made")
            continue
        got = [p for p in store.products(shop, user)]
        print("  = " + ", ".join(f"{p['name']} ₹{p['price_paise'] // 100}/{p['unit']}" for p in got) + f" | rules {desk.order_rules(shop, user)['summary'][:160]}", flush=True)
        if len(got) != items:
            bad.append(f"{name}: {len(got)} items, wanted {items}")
        if store.is_open(shop) != wants_open:
            bad.append(f"{name}: open is {store.is_open(shop)}, wanted {wants_open}")
        for key, value in (state.get("usage") or {}).items():
            use[key] = use.get(key, 0) + value
    print(f"\ntokens: {use}\n{letters[0]} answers, {letters[1] // max(1, letters[0])} letters each, {letters[2] // max(1, letters[0])} of them spoken")
    print("\n".join(["NOT RIGHT:", *bad]) if bad else "ALL RIGHT")
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
