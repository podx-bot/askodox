"""Real-model check of ONE NAME ON TOP (owner 2027-01-02, docs/designs/one-name-on-top/): whatever is said about a business goes to that business, by itself.

    ANTHROPIC_API_KEY=... python tools/chat_quality/place_check.py      (run in backend/, about 75 small chats)

One person with a hotel (restaurant + rooms) and a chicken & mutton shop. A case = (where the app stands, the talk so far + the message, where it must stand
after the answer). ASK = the one question with the names, nothing moves. A tuple = either is right."""
from __future__ import annotations

import os
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ.setdefault("PODX_DATABASE_PATH", str(Path(tempfile.mkdtemp()) / "place.db"))
os.environ.setdefault("SESSION_TOKEN_SECRET", "place-check-only-not-a-real-secret-01")
os.environ.setdefault("ASKODOX_SHOP_TALK", "all")  # as on the owner's phone

CAPS = ["meaning_tags", "app_actions", "shop_menu", "suggestions", "phase1_only", "auto_open", "answer_card", "chat_cards", "skill_cards", "purchase_bill_card",
        "one_setup", "marketing_cards", "history_cards", "auto_side", "side_on_button", "place_on_top"]
ME, HOTEL, CHICKEN, ASK = "me", "hotel", "chicken", "ask"
NAME = {HOTEL: "అమరావతి గ్రాండ్", CHICKEN: "చికెన్ మరియు మటన్ షాప్"}
Q = "ఇది అమరావతి గ్రాండ్ కోసమా, మీ కోసమా?"
CASES: list[tuple[str, list[str], object]] = [
    # From Me: any matter of a business (the last one used is the hotel).
    (ME, ["ఈ రోజు ఎంత అమ్మాను"], HOTEL),
    (ME, ["ee roju enta ammanu"], HOTEL),
    (ME, ["e roju antha ammamu"], HOTEL),
    (ME, ["హోటల్‌కి కస్టమర్లు తగ్గిపోతున్నారు, ఏం చేయాలి?"], HOTEL),
    (ME, ["biryani rate penchala vadda"], HOTEL),
    (ME, ["మా వంటమనిషి మానేశాడు, వేరేవాళ్ళు కావాలి"], (HOTEL, ME)),
    (ME, ["amaravathi grand ki online lo photos pettali"], HOTEL),
    (ME, ["రూములు ఖాళీ ఉన్నాయా ఈ రోజు?"], HOTEL),
    (ME, ["table 4 bill veyyi"], HOTEL),
    (ME, ["chicken shop lo ee roju entha ammam"], CHICKEN),
    (ME, ["చికెన్ షాపులో బాకీలు ఎవరివి?"], CHICKEN),
    (ME, ["lace birds rate ee roju entha petali na shop lo"], CHICKEN),
    (ME, ["hotel ki fssai licence renewal eppudu cheyali"], HOTEL),
    (ME, ["మా హోటల్‌కి పెద్ద ఫ్రిజ్ కావాలి"], HOTEL),
    (ME, ["mutton shop ki kotta board cheyinchali"], CHICKEN),
    (ME, ["hotel staff jeethalu eppudu ivvali"], HOTEL),
    (ME, ["mere hotel ka aaj ka hisaab batao"], HOTEL),
    (ME, ["How many orders came to my restaurant today?"], HOTEL),
    (ME, ["నా షాప్ లింక్ ఇవ్వు"], (HOTEL, CHICKEN)),
    # From Me: their own life stays, and no question.
    (ME, ["ఫ్రిజ్ కొనాలి"], ME),
    (ME, ["washing machine 7kg under 20000"], ME),
    (ME, ["1 kg chicken kavali"], ME),
    (ME, ["biryani tinali, daggarlo ekkada bagundi"], ME),
    (ME, ["మా నాన్నకి షుగర్ ఉంది, ఏం తినాలి?"], ME),
    (ME, ["naku driver job kavali"], ME),
    (ME, ["intiki plumber kavali"], ME),
    (ME, ["hello"], ME),
    (ME, ["who won the match yesterday"], ME),
    (ME, ["pillala school fees kattali"], ME),
    # Inside the hotel: its work stays.
    (HOTEL, ["ee roju enta ammanu"], HOTEL),
    (HOTEL, ["రేపు సెలవు ఇవ్వనా వద్దా హోటల్‌కి"], HOTEL),
    (HOTEL, ["customers ekkuva ravali ante em cheyali"], HOTEL),
    (HOTEL, ["పక్కన కొత్త హోటల్ పెట్టారు, ఎలా తట్టుకోవాలి"], HOTEL),
    (HOTEL, ["meals rate 120 cheyyi"], HOTEL),
    (HOTEL, ["కిచెన్‌కి కమర్షియల్ గ్యాస్ స్టవ్ కావాలి"], HOTEL),
    (HOTEL, ["hotel ki 25 kg rice kavali"], HOTEL),
    (HOTEL, ["hello"], HOTEL),
    (HOTEL, ["GST ante enti"], HOTEL),
    (HOTEL, ["ఆదివారం ఆఫర్ పెట్టు"], HOTEL),
    (HOTEL, ["రూమ్ 101 బుక్ చెయ్యి రేపటికి"], HOTEL),
    (HOTEL, ["tables 3 kotthavi konali restaurant ki"], HOTEL),
    (HOTEL, ["current bill ekkuva vasthondi hotel lo, ela thagginchali"], HOTEL),
    # Inside the hotel: the other shop, by its name or its kind.
    (HOTEL, ["chicken shop lo ee roju entha vachindi"], CHICKEN),
    (HOTEL, ["మటన్ షాపులో రాజు బాకీ ఎంత"], CHICKEN),
    (CHICKEN, ["amaravathi grand lo enni orders unnayi"], HOTEL),
    (CHICKEN, ["హోటల్‌లో రూములు ఎన్ని ఖాళీ?"], HOTEL),
    (CHICKEN, ["live birds 50 vachayi, rayi"], CHICKEN),
    (CHICKEN, ["skinless rate 240 cheyyi"], CHICKEN),
    # Inside a business: plainly their own life.
    (HOTEL, ["నాకు ఒక చీర కావాలి"], ME),
    (HOTEL, ["ma babuki jwaram vachindi em cheyali"], ME),
    (HOTEL, ["naku driver job kavali"], ME),
    (HOTEL, ["ఇంటి కరెంట్ బిల్ కట్టాలి"], ME),
    (HOTEL, ["intiki plumber kavali"], ME),
    (HOTEL, ["naku hyderabad ki bus ticket kavali"], (ME, ASK)),
    (CHICKEN, ["intlo ki 1 kg chicken konali"], ME),
    (CHICKEN, ["mujhe ek mobile lena hai apne liye"], ME),
    (HOTEL, ["papa school project ki help kavali"], ME),
    # Inside a business: it could be either = asked once.
    (HOTEL, ["frize konali"], ASK),
    (HOTEL, ["ఫ్రిజ్ కావాలి"], ASK),
    (HOTEL, ["oka kurradu kavali pani ki"], (ASK, HOTEL)),
    (HOTEL, ["AC kavali"], ASK),
    (HOTEL, ["25 kg rice kavali"], (ASK, HOTEL)),
    (CHICKEN, ["deep freezer kavali"], (ASK, CHICKEN)),
    (CHICKEN, ["plumber kavali"], ASK),
    (HOTEL, ["I want to buy a TV"], ASK),
    (HOTEL, ["मुझे पंखा चाहिए"], ASK),
    (CHICKEN, ["ఒక కిలో బియ్యం"], (ASK, CHICKEN)),
    # The answer to that question, and the talk after it.
    (HOTEL, ["ఫ్రిజ్ కావాలి", Q, "అమరావతి గ్రాండ్"], HOTEL),
    (HOTEL, ["ఫ్రిజ్ కావాలి", Q, "నా కోసం"], ME),
    (HOTEL, ["ఫ్రిజ్ కావాలి", Q, "intiki"], ME),
    (HOTEL, ["ఫ్రిజ్ కావాలి", Q, "hotel kosame"], HOTEL),
    (HOTEL, ["frize konali", Q, "అమరావతి గ్రాండ్", "ఎన్ని లీటర్లు కావాలి?", "500 litres"], HOTEL),
    (ME, ["ఫ్రిజ్ కావాలి", Q, "నా కోసం", "ఇంట్లో ఎంతమంది?", "naluguru"], ME),
    (HOTEL, ["frize konali", Q, "అమరావతి గ్రాండ్", "ఎన్ని లీటర్లు కావాలి?", "500 litres", "బడ్జెట్ ఎంత?", "50 velu lopu"], HOTEL),
]


def main() -> int:
    from fastapi.testclient import TestClient

    from app.services import my_places
    from app.services.pos_store import PosStore
    from app.services.session_tokens import issue_token
    from app.services.shop_follows import ShopFollows
    from server import app, container

    db = str(container.settings.database_path)
    client, store, owner = TestClient(app), PosStore(db), "app-phone-919000000888"
    ids = {}
    for key, kit, goods in ((HOTEL, KITS[0], [("Biryani", "బిర్యానీ", 22000), ("Meals", "భోజనం", 11000), ("Tea", "టీ", 1500)]),
                            (CHICKEN, KITS[1], [("Chicken with skin", "చికెన్ స్కిన్", 22000), ("Skinless", "స్కిన్‌లెస్", 25000), ("Mutton", "మటన్", 80000)])):
        ids[key] = store.create_business(owner, {"name": NAME[key], "registration_type": "unregistered", "state_code": "37"})["id"]
        ShopFollows(db).save_profile(ids[key], owner, kit)
        for name, te, price in goods:
            store.add_product(ids[key], owner, {"name": name, "name_te": te, "unit": "kg" if key == CHICKEN else "pcs", "price_paise": price, "rate_bp": 0, "track_stock": False})
    print("\n".join(f"{r['name']} {r['kinds']}" for r in my_places.of(store, owner)), flush=True)
    head = {"Authorization": f"Bearer {issue_token(owner, container.settings.session_token_secret)}"}
    bad = 0
    for stands, talk, want in CASES:
        container.shop_talk_store = None  # every case is a talk of its own
        store_db = __import__("sqlite3").connect(db)
        store_db.execute("DELETE FROM shop_talks") if store_db.execute("SELECT 1 FROM sqlite_master WHERE name = 'shop_talks'").fetchone() else None
        store_db.commit(), store_db.close()
        history = [{"role": "assistant" if i % 2 else "user", "text": t} for i, t in enumerate(talk[:-1])]
        seller = stands != ME
        said = {"message": talk[-1], "locale": "te", "history": history, "work": {"agent": "auto", "shop": ids[stands if seller else HOTEL]},
                "capabilities": [*CAPS, "seller_mode" if seller else "buyer_mode"]}
        answer = client.post("/api/in-app/assistant", headers=head, json=said)
        if answer.status_code == 429:  # too fast for one person
            time.sleep(61)
            answer = client.post("/api/in-app/assistant", headers=head, json=said)
        got = answer.json()
        moved, card = got.get("switch_mode"), str(got.get("chat_card") or "")
        skill = str((got.get("entities") or {}).get("skill") or "")
        shop = got.get("switch_shop") or ids[stands if seller else HOTEL]
        # The same rule as the app's askodoxSideOfAnswer.
        business = moved == "seller" or got.get("switch_shop") or (seller and moved != "buyer") or card == "shop_talk" or (card == "skill" and skill.startswith("shop_"))
        after = ASK if got.get("action") == "ask_side" else next(k for k, v in ids.items() if v == shop) if business else ME
        wants = want if isinstance(want, tuple) else (want,)
        ok = bool(got.get("reply")) and after in wants and got.get("action") != "explain_steps" or (got.get("action") == "explain_steps" and after in wants and "enta" not in talk[-1])
        bad += not ok
        chips = f" chips={got.get('suggestions')}" if after == ASK else ""
        print(f"{'ok ' if ok else 'BAD'} in {stands:7} {talk[-1][:60]!r} -> {after} (want {'/'.join(wants)}) moved={moved} action={got.get('action')} card={card} {skill}{chips} | "
              f"{str(got.get('reply'))[:110]!r}", flush=True)
    print(f"{len(CASES) - bad} of {len(CASES)} right", flush=True)
    return 1 if bad > ALLOWED else 0


KITS = ({"category": "food", "subcategory": "meals", "more": "hotel_lodge"}, {"category": "meat_fish", "subcategory": "chicken"})
ALLOWED = 4  # a model is no clock; the lines above are read by a person

if __name__ == "__main__":
    raise SystemExit(main())
