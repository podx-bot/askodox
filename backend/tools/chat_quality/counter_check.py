"""Real-model check of the real shop's AI seller (counter_talk.py, owner 2026-12-26). A pretend shop in a throw-away database: the talks
are printed for reading; it fails when a bill or an order is wrong.

    ANTHROPIC_API_KEY=... python tools/chat_quality/counter_check.py      (run in backend/)"""
from __future__ import annotations

import json
import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
DB = str(Path(tempfile.mkdtemp()) / "counter.db")
os.environ.setdefault("PODX_DATABASE_PATH", DB)
os.environ.setdefault("SESSION_TOKEN_SECRET", "counter-check-not-a-real-secret-0001")

from app.services import aloud, counter_talk as ct, platform_settings, shopkeeper_talk as st  # noqa: E402
from app.services.change_money import ChangeMoney  # noqa: E402
from app.services.counter_after import After  # noqa: E402
from app.services.fair_deal import FairDeal  # noqa: E402
from app.services.pos_frontdesk import PosFrontDesk  # noqa: E402
from app.services.pos_restaurant import PosRestaurant  # noqa: E402
from app.services.pos_store import PosStore  # noqa: E402

OWNER = "app-phone-9400000901"
MEAT = [("Chicken with skin", "kg", 24000), ("Chicken skinless", "kg", 28000), ("Mutton", "kg", 90000), ("Egg", "pcs", 700), ("Liver", "kg", 20000)]
TIFFIN = [("Idli", "plate", 4000), ("Masala Dosa", "plate", 7000), ("Vada", "plate", 4500), ("Tea", "pcs", 1500), ("Coffee", "pcs", 2000)]
CLOTH = [("Cotton Saree green", "pcs", 85000), ("Silk Saree red", "pcs", 420000), ("Shirt white 42", "pcs", 79900), ("Kids frock", "pcs", 45000)]

# name, shop, door, language, what they say, total of the order at the end (None = nothing may be ordered)
TALKS = [
    ("chicken", MEAT, "phone", "te", ["కిలో స్కిన్‌లెస్ చికెన్, డజను గుడ్లు కావాలి", "అవును"], 364),
    ("half-kilo", MEAT, "phone", "te", ["అర కిలో మటన్ ఎంత?", "సరే ఇవ్వండి, నేనే వచ్చి తీసుకుంటా", "అవును"], 450),
    ("hundred-rupees", MEAT, "phone", "te", ["₹120 కి స్కిన్ తో చికెన్ ఇవ్వండి", "అవును"], 120),
    ("english-letters", MEAT, "phone", "te", ["oka kilo skin chicken kavali", "avunu"], 240),
    ("not-here", MEAT, "phone", "te", ["రొయ్యలు ఉన్నాయా?", "సరే వద్దులే"], None),
    ("unknown", MEAT, "phone", "te", ["ఈ చికెన్ హలాల్ ఆ? ఎప్పుడు కోసింది?"], None),
    ("bargain-fixed", MEAT, "phone", "te", ["కిలో మటన్ ₹700 కి ఇస్తారా?", "ఎక్కువ చెప్తున్నారు"], None),
    ("change", MEAT, "phone", "te", ["రెండు కిలోల స్కిన్ చికెన్ ఇవ్వండి", "వద్దు, ఒక కిలో చాలు, ఆరు గుడ్లు కలపండి", "అవును"], 282),
    ("home", MEAT, "phone", "te", ["కిలో స్కిన్ చికెన్ ఇంటికి పంపండి", "గాంధీ నగర్ 3వ వీధి, ఉయ్యూరు 521165", "అవును"], 240),
    ("desk-tiffin", TIFFIN, "desk", "te", ["రెండు ఇడ్లీ ఒక మసాలా దోస, ఇక్కడే తింటాం", "రెండు టీ కూడా", "అవును"], 180),
    ("desk-hindi", TIFFIN, "desk", "hi", ["दो चाय और एक वड़ा पार्सल", "हाँ"], 75),
    ("desk-ask", TIFFIN, "desk", "te", ["పిల్లాడికి కారం లేకుండా ఏముంది?", "సరే అదే ఒక ప్లేట్", "అవును"], 40),
    ("saree", CLOTH, "phone", "te", ["మా అమ్మకి రోజూ కట్టుకోవడానికి చీర కావాలి", "ఆ కాటన్‌ది ఇవ్వండి", "అవును"], 850),
    ("just-looking", CLOTH, "phone", "te", ["ఊరికే చూస్తున్నా", "తర్వాత వస్తాలే"], None),
    # After the yes: "*..." = the shop does something, no words of the customer.
    ("after-good", MEAT, "phone", "te", ["కిలో స్కిన్‌లెస్ చికెన్", "అవును", "*accept", "క్యాష్ ఇస్తా", "ఎంతసేపు పడుతుంది?", "*given", "తీసుకున్నాను", "చాలా బాగుంది, ఐదు స్టార్లు"], 280),
    ("after-bad", MEAT, "phone", "te", ["కిలో స్కిన్‌తో చికెన్", "అవును", "*accept", "*given", "తీసుకున్నాను", "చికెన్ వాసన వస్తోంది, బాగాలేదు", "నా డబ్బు ఎప్పుడు వస్తుంది?"], 240),
    ("after-change", MEAT, "phone", "te", ["కిలో స్కిన్‌తో చికెన్ ఇంటికి పంపండి", "గాంధీ నగర్ 3వ వీధి, ఉయ్యూరు 521165", "అవును", "*accept", "500 నోటు ఇస్తాను, చిల్లర తెండి"], 240),
    ("after-paid", MEAT, "phone", "te", ["కిలో స్కిన్‌తో చికెన్", "అవును", "*accept", "ఫోన్‌పేలో కడతాను", "డబ్బు పంపేశాను, వచ్చిందా?"], 240),
    # What the practice shop had first (owner 2026-12-31): turn it, see it on me, the bill to look at and to send.
    ("drew-saree", CLOTH, "phone", "te", ["మా అమ్మకి ఆకుపచ్చ కాటన్ చీర చూపించండి", "వెనక వైపు కూడా చూడాలి", "ఇది మా అమ్మ మీద ఎలా ఉంటుందో చూడాలి", "సరే ఇది ఇవ్వండి, నేనే వచ్చి తీసుకుంటా", "అవును", "బిల్లు మా ఇంటికి వాట్సాప్ చేయాలి"], 850),
    ("drew-chicken", MEAT, "phone", "te", ["కిలో స్కిన్‌తో చికెన్", "అవును", "బిల్లు ఒకసారి చూపించు"], 240),
    ("drew-hindi", CLOTH, "phone", "hi", ["बच्ची के लिए फ्रॉक दिखाइए", "मेरी बेटी पर कैसी लगेगी?", "यही दे दीजिए, मैं आकर ले लूँगा", "हाँ", "बिल दिखाइए"], 450),
    ("drew-hindi-self", CLOTH, "phone", "hi", ["सफ़ेद शर्ट दिखाइए", "मुझ पर कैसी लगेगी?"], None),
]
DREW = {"drew-saree": {"see", "turn", "paper:whatsapp"}, "drew-chicken": {"paper:show"}, "drew-hindi": {"paper:show"}, "drew-hindi-self": {"see"}}
AFTER = {  # what the order must hold at the end
    "after-good": lambda v, a, o: stars_of(a.desk.store, o) == 5 or "five stars not written",
    "after-bad": lambda v, a, o: bool(a.fair.view(o, a.user)["cases"]) or "the trouble was not written",
    "after-change": lambda v, a, o: (v.get("change") or {}).get("note_paise") == 50000 or "the 500 note was not written",
    "after-paid": lambda v, a, o: (v.get("pay_choice") == "online" and bool(v.get("said_paid"))) or "online / 'I paid' was not written",
}


def stars_of(store: PosStore, oid: str) -> int:
    with store._connect() as conn:
        row = conn.execute("SELECT stars FROM pos_ratings WHERE ref = ? AND product_id = ''", (oid,)).fetchone()
    return row["stars"] if row else 0


def order_id(store: PosStore, name: str) -> str:
    with store._connect() as conn:
        return conn.execute("SELECT id FROM pos_desk_orders WHERE client_txn_id LIKE ? ORDER BY rowid DESC", (f"talk-{name[:24]}-%",)).fetchone()["id"]


def shop_does(desk: PosFrontDesk, store: PosStore, biz: str, name: str, what: str) -> None:
    try:
        oid = order_id(store, name)
        if what == "accept":
            with store._connect() as conn:
                stage = conn.execute("SELECT stage FROM pos_desk_orders WHERE id = ?", (oid,)).fetchone()["stage"]
            if stage == "placed":
                desk.confirm(biz, OWNER, oid)
        elif what == "given":
            with store._connect() as conn:
                row = conn.execute("SELECT customer_user, items_json FROM pos_desk_orders WHERE id = ?", (oid,)).fetchone()
            for stage in ("preparing", "ready"):
                if desk.view_mine(row["customer_user"], oid)["stage"] != stage:
                    desk.advance(biz, OWNER, oid, stage)
            desk.bill(biz, OWNER, oid, [{"method": "cash", "amount_paise": sum(i["price_paise"] * i["qty_milli"] // 1000 for i in json.loads(row["items_json"]))}])
    except Exception as error:  # noqa: BLE001 -- shown beside the talk
        print(f"  ! the shop could not: {type(error).__name__} {error}", flush=True)


def main() -> int:
    from app.api.app_factory import create_app

    service = create_app().state.container.universal_ai_assistant_service
    platform_settings.set_source(lambda: [])
    store = PosStore(DB + ".shops")
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda *a: None, pay_to=lambda *a: [])
    shops, bad, use, letters = {}, [], {}, [0, 0, 0]
    only = [t.strip().removeprefix("counter").lstrip(":-") for t in os.environ.get("SHOPKEEPER_TALKS", "").split(",") if t.strip()]
    talks = [t for t in TALKS if not any(only) or any(o and t[0].startswith(o) for o in only)]
    for goods, name, address in ((MEAT, "శ్రీ లక్ష్మి చికెన్ మటన్", "Vuyyuru"), (TIFFIN, "లక్ష్మి టిఫిన్స్", "Vuyyuru"), (CLOTH, "శ్రీ వస్త్రాలయం", "Vuyyuru")):
        biz = store.create_business(OWNER, {"name": name, "state_code": "37", "address": address})["id"]
        for item, unit, price in goods:
            store.add_product(biz, OWNER, {"name": item, "unit": unit, "price_paise": price})
        shops[goods[0][0]] = biz
    for name, goods, door, language, says, want in talks:
        biz, state = shops[goods[0][0]], {}
        user = OWNER if door == "desk" else f"app-phone-94000010{TALKS.index((name, goods, door, language, says, want)) + 10}"
        print(f"\n===== {name} ({door}, {language})", flush=True)
        after, drew = After(desk, ChangeMoney(store), FairDeal(store), user), set()
        steps = ["", *says]
        while steps:
            words = steps.pop(0)
            if words == "*accept" and (state.get("order") or {}).get("id") is None and "again" not in state:  # it asked for one yes more: said, and written below
                steps, state["again"], words = [words, *steps], True, "అవును"
                bad.append(f"{name}: a second yes was needed")
            if words.startswith("*"):
                shop_does(desk, store, biz, name, words[1:])
                print(f"  * the shop: {words[1:]}", flush=True)
                continue
            shop = ct.shop_now(desk, user, door=door, code=biz, business_id=biz)
            for g in shop["goods"] if goods is CLOTH else []:  # these have a photo, the green one also a round look
                g.update(image="https://shop.example/p", turn="tv1" if "green" in g["name"] else "")
            out = ct.turn(state, words, ask=st.asker(service), desk=desk, shop=shop, user=user, talk=name, language=language, me={"name": "Ravi", "phone": user[-10:]}, enter=not words, after=after, can=("see", "turn", "paper"))
            drew |= ({"see"} if out["see"] else set()) | ({"turn"} if any(g.get("turn") for g in out["goods"]) else set()) | ({f"paper:{out['paper']['how']}"} if out["paper"] else set())
            state = json.loads(json.dumps(out["state"], ensure_ascii=False))
            print(f"  > {words or '(comes in)'}\n  < {out['reply']}" + (f"   [bill ₹{out['checkout']['total']} {out['checkout']['state']} {out['checkout']['way']}]" if out["checkout"] else "")
                  + (f"   [shows {', '.join(g['name'] for g in out['goods'])}]" if out["goods"] else ""), flush=True)
            letters[0], letters[1], letters[2] = letters[0] + 1, letters[1] + len(out["reply"]), letters[2] + len(aloud.spoken(out["reply"]))
            if words and ct.wrong(out["reply"], shop, state, out["checkout"], language):
                bad.append(f"{name}: said what it may not: {out['reply']}")
        print(f"  = drew: {', '.join(sorted(drew)) or 'nothing'}", flush=True)
        if not DREW.get(name, set()) <= drew or ((goods is MEAT or name == "drew-hindi") and "see" in drew):
            bad.append(f"{name}: drew {sorted(drew)}, wanted {sorted(DREW.get(name, set()))}")
        with store._connect() as conn:
            row = conn.execute("SELECT items_json FROM pos_desk_orders WHERE client_txn_id LIKE ?", (f"talk-{name[:24]}-%",)).fetchall()
        got = [sum(i["price_paise"] * i["qty_milli"] // 1000 for i in json.loads(r["items_json"])) / 100 for r in row]
        if (want is None and got) or (want is not None and got != [want]):
            bad.append(f"{name}: ordered {got}, wanted {want}")
        if name in AFTER and row:
            oid = order_id(store, name)
            try:
                fine = AFTER[name](desk.view_mine(user, oid), after, oid)
            except Exception as error:  # noqa: BLE001 -- the talk is what is read
                fine = f"could not look: {error}"
            if fine is not True:
                bad.append(f"{name}: {fine}")
        for key, value in (state.get("usage") or {}).items():
            use[key] = use.get(key, 0) + value
    fresh, cached, made, out_ = (use.get(k, 0) for k in ("input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens", "output_tokens"))
    print(f"\n{len(talks)} talks, {use.get('calls', 0)} calls, tokens: new {fresh}, kept {made}, from the kept {cached}, answers {out_}, sent back {use.get('checked', 0)}")
    print(f"{letters[0]} answers, {letters[1] // max(1, letters[0])} letters each, {letters[2] // max(1, letters[0])} of them spoken")
    print("\n".join(["NOT RIGHT:", *bad]) if bad else "ALL RIGHT")
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
