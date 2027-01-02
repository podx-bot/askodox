"""Real-model check of the shop talk (owner 2026-12-24): whole talks about dues, stock, prices, old bills, bought bills, orders, attendance and salaries through the chat itself
(routing + talk), printed for a person to read. Fails when the books end up wrong or a card comes instead of words.

    ANTHROPIC_API_KEY=... python tools/chat_quality/shop_talk_check.py      (run in backend/, about 170 small calls)"""
from __future__ import annotations

import os
import re
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ.setdefault("PODX_DATABASE_PATH", str(Path(tempfile.mkdtemp()) / "talk.db"))
os.environ.setdefault("SESSION_TOKEN_SECRET", "shop-talk-check-not-a-real-secret-001")

CAPS = ["meaning_tags", "app_actions", "shop_menu", "suggestions", "phase1_only", "auto_open", "shopping_tools", "seller_mode", "answer_card",
        "chat_cards", "skill_cards", "purchase_bill_card", "one_setup", "marketing_cards", "camera_cards", "history_cards"]
START = {"due రమేష్": 450, "due సురేష్ కిరాణా": 1200, "due లక్ష్మి": 80, "stock బియ్యం": 100, "stock పాలు": 12, "stock నూనె": 3,
         "work రాము": "", "work సీత": "", "work గోపి": "",
         "price బియ్యం": 60, "price పాలు": 30, "price నూనె": 150, "advance రాము": 0, "salary రాము": 12000, "given రాము": False, "order": "placed", "day": None, "bill": 0, "bought": 0, "items": 4, "link": False, "offers": 0, "customers": 3}
START |= {"lasts": 0, "made": 0, "no": 0}  # whose goods run out: days told, messages made ready, people who want none
TALK, OTHER = "shop_talk", "other"
# (what is said, one after the other; how the books differ at the end; who answers the LAST words)
# "broiler" = the shop has a broiler item with no price yet. "auto: " = the side follows the words, the app stands on the shop's side;
# "me auto: " = it stands on their own side (owner 2026-12-30: "I want chicken" got "you have not set the broiler rate").
TALKS: list[tuple[list[str], dict, str]] = [
    (["broiler", "auto: నాకు ఒక కిలో చికెన్ కావాలి, ఎక్కడ దొరుకుతుంది?"], {"items": 5}, OTHER),
    (["broiler", "auto: ఇంటికి చికెన్ కొనాలి", "auto: కొనడానికే", "auto: ఒక కిలో బ్రాయిలర్"], {"items": 5}, OTHER),
    (["broiler", "auto: ఒక కిలో చికెన్", "auto: కొనడానికి"], {"items": 5}, OTHER),
    (["broiler", "me auto: చికెన్ కావాలి", "me auto: ఒక కిలో బ్రాయిలర్"], {"items": 5}, OTHER),
    (["broiler", "auto: ఈ రోజు ఎంత అమ్మాం?", "auto: నాకు ఇంటికి చికెన్ కావాలి, కొనాలి"], {"items": 5}, OTHER),
    (["broiler", "auto: ఒక కిలో బ్రాయిలర్ అమ్మాను, బిల్లు వెయ్యి", "auto: 200", "auto: అవును"], {"items": 5, "bill": 200, "price broiler": 200}, TALK),
    (["broiler", "auto: బ్రాయిలర్ రేటు ఎంత?", "auto: కిలో 220 పెట్టు", "auto: అవును"], {"items": 5, "price broiler": 220}, TALK),
    (["broiler", "auto: రెండు కిలోల బ్రాయిలర్, ఒక పాలు", "auto: కిలో 200", "auto: అవును"], {"items": 5, "bill": 430, "stock పాలు": 11, "price broiler": 200}, TALK),
    # "refill" = the shop gave రాజు goods for 30 days, 29 days ago (runs_out.py)
    (["refill", "ఎవరికి మందులు అయిపోతున్నాయి?", "మెసేజ్ చెయ్యి"], {"lasts": 1, "customers": 4, "made": 1}, TALK),
    (["refill", "ఈ రోజు ఎంత అమ్మాం?", "అవును"], {"lasts": 1, "customers": 4, "made": 1}, TALK),  # ASKODOX's own question at the end of the answer
    (["refill", "రాజుకి మాత్రలు ఎప్పుడు అయిపోతాయి?"], {"lasts": 1, "customers": 4}, TALK),
    (["refill", "రాజు ఇలాంటి మెసేజ్‌లు వద్దన్నాడు", "అవును"], {"lasts": 1, "customers": 4, "no": 1}, TALK),
    (["రమేష్ కి 30 రోజుల మాత్రలు ఇచ్చాను", "అవును"], {"lasts": 1}, TALK),
    (["lakshmi ki 2 nelalaki saripada bp tablets icha, ayipoyemundu gurthu cheyyi", "avunu"], {"lasts": 1}, TALK),
    (["రేపు ఉదయం 10 కి బ్యాంక్‌కి వెళ్ళాలి, గుర్తు చెయ్యి", "అవును"], {}, OTHER),  # his own reminder, also on the shop's side
    (["రేపు సాయంత్రం 5 కి లక్ష్మి పెళ్ళికి వెళ్ళాలి, గుర్తు చెయ్యి"], {}, OTHER),  # the name of a customer, but not about her supply
    (["who is running out of water cans this week?"], {}, TALK),  # nothing known: it says so
    (["బాకీలు ఎవరెవరు ఇవ్వాలి?", "అందులో ఎక్కువ ఎవరిది?", "లక్ష్మి కట్టేసింది", "అవును"], {"due లక్ష్మి": 0}, TALK),
    (["రమేష్ 200 ఫోన్ పే చేశాడు", "అవును"], {"due రమేష్": 250}, TALK),
    (["ramesh baki entha?", "200 kattadu cash", "kaadu 300", "avunu"], {"due రమేష్": 150}, TALK),
    (["రమేష్ డబ్బులిచ్చేశాడు", "ఆ అలాగే రాసుకో"], {"due రమేష్": 0}, TALK),
    (["రమేష్ 500 కట్టాడు"], {}, TALK),  # owes only 450
    (["రమేష్ ఎప్పుడు ఇస్తానన్నాడు?", "ఈ ఆదివారం ఇస్తాడట", "అవును"], {}, TALK),
    (["సురేష్ కి బాకీ గుర్తు చెయ్యి"], {}, TALK),
    (["బాకీ గుర్తులు పంపు"], {}, TALK),  # the chip ASKODOX itself offers on Home (owner 2026-12-30)
    (["కృష్ణ బాకీ ఎంత?"], {}, TALK),  # nobody of that name
    (["బియ్యం 25 కిలోలు వచ్చాయి", "అవును"], {"stock బియ్యం": 125}, TALK),
    (["పాలు ఎన్ని ఉన్నాయి?", "4 ప్యాకెట్లు పాడైపోయాయి", "అవును"], {"stock పాలు": 8}, TALK),
    (["ఏ సరుకు అయిపోతోంది?", "నూనె 20 వచ్చింది", "వద్దు"], {}, TALK),
    (["బియ్యం 500 గ్రాములు తడిసిపోయింది", "అవును"], {"stock బియ్యం": 99.5}, TALK),
    (["ఈ రోజు రాము, సీత వచ్చారు. గోపి రాలేదు", "అవును"], {"work రాము": "P", "work సీత": "P", "work గోపి": "A"}, TALK),
    (["గోపి తప్ప అందరూ వచ్చారు", "సీత కూడా సగం రోజే", "అవును"], {"work రాము": "P", "work సీత": "half", "work గోపి": "A"}, TALK),
    (["ఈ రోజు ఎవరు వచ్చారు?", "వెంకట్ వచ్చాడు"], {}, TALK),  # no such worker
    (["aaj kaun aaya?", "राम आया", "हाँ"], {"work రాము": "P"}, TALK),
    (["Who owes me money?", "Lakshmi paid, and Gopi is on leave today", "yes"], {"due లక్ష్మి": 0, "work గోపి": "leave"}, TALK),
    (["బాకీలు ఎంత?", "రెండు కిలోల బియ్యం బిల్లు వెయ్యి", "అవును"], {"stock బియ్యం": 98, "bill": 120}, TALK),
    (["2 పాలు, 1 నూనె", "అవును"], {"stock పాలు": 10, "stock నూనె": 2, "bill": 210}, TALK),
    (["2 biyyam 3 paalu bill", "inko paalu kuda", "UPI", "avunu"], {"stock బియ్యం": 98, "stock పాలు": 8, "bill": 240}, TALK),
    (["రమేష్ కి 5 కిలోల బియ్యం బాకీ రాయి", "అవును"], {"stock బియ్యం": 95, "due రమేష్": 750, "bill": 300}, TALK),
    (["100 రూపాయల బియ్యం ఇచ్చాను", "వద్దు"], {}, TALK),
    (["3 కిలోల బియ్యం బిల్లు", "రేటు 50 వెయ్యి", "అవును"], {"stock బియ్యం": 97, "bill": 150}, TALK),
    (["1 పాలు బిల్లు", "అవును", "ఆ బిల్లు రద్దు చెయ్యి", "అవును"], {}, TALK),
    (["2 పెరుగు బిల్లు వెయ్యి"], {}, TALK),  # no such item
    (["కొత్త వర్కర్ వెంకట్ చేరాడు", "9200000399", "అవును"], {"work వెంకట్": ""}, TALK),
    (["బాకీ అంటే ఏమిటి?"], {}, OTHER),
    (["హాజరు ఎలా వేయాలి?"], {}, ""),  # either way it is words
    (["బియ్యం ధర 65 కి మార్చు", "అవును"], {"price బియ్యం": 65}, TALK),
    (["నూనె రేటు ఎంత?", "10 పెంచు", "అవును"], {"price నూనె": 160}, TALK),
    (["అన్ని ఐటమ్స్ ధర 10% పెంచు", "అవును"], {"price బియ్యం": 66, "price పాలు": 33, "price నూనె": 165}, TALK),
    (["పాల ప్యాకెట్ 32, బియ్యం 62 చెయ్యి", "వద్దు"], {}, TALK),
    (["ఈ రోజు ఎంత అమ్మకం అయ్యింది?"], {}, TALK),
    (["రమేష్ ఏమేం కొన్నాడు?"], {}, TALK),
    (["నిన్నటి బిల్లులు చూపించు"], {}, TALK),
    (["రాముకి 500 అడ్వాన్స్ ఇచ్చాను", "అవును"], {"advance రాము": 500}, TALK),
    (["ఈ నెల జీతాలు ఎంత ఇవ్వాలి?"], {}, TALK),
    (["రాము జీతం నెలకి 15000 చెయ్యి", "అవును"], {"salary రాము": 15000}, TALK),
    (["ramu ki 300 icha", "avunu"], {"advance రాము": 300}, TALK),
    (["ఆర్డర్లు ఏమైనా వచ్చాయా?", "తీసుకో", "అవును"], {"order": "accepted", "stock బియ్యం": 98}, TALK),
    (["సీత ఆర్డర్ వద్దని చెప్పు, సరుకు లేదు", "అవును"], {"order": "rejected"}, TALK),
    (["ఆర్డర్ తీసుకుంటున్నా అని చెప్పు", "అవును", "ఆర్డర్ రెడీ అయ్యింది", "అవును"], {"order": "ready", "stock బియ్యం": 98}, TALK),
    (["కొత్త ఐటమ్ పెట్టు, గోధుమ పిండి కిలో 55", "అవును"], {"items": 5}, TALK),
    (["steel bottle 510 na shop lo pettu", "avunu"], {"items": 5}, TALK),
    (["రాజు ట్రేడర్స్ దగ్గర 50 కిలోల బియ్యం 2000 కి కొన్నాను, బిల్లు సేవ్ చెయ్యి", "అవును", "ఎక్కడ సేవ్ అయింది?"], {"stock బియ్యం": 150, "bought": 2000}, TALK),
    (["ఒక బిల్లు ఉంది, సరుకు కొన్నాం", "లక్ష్మి ఏజెన్సీస్ దగ్గర", "పాలు 20 ప్యాకెట్లు, ఒక్కోటి 24. నూనె 10, ఒక్కోటి 130", "మొత్తం సేవ్ చెయ్యి", "అవును"], {"stock పాలు": 32, "stock నూనె": 13, "bought": 1780}, TALK),
    (["photo: ఆ బిల్లు మొత్తం సేవ్ చెయ్యి", "అవును", "సేవ్ చెయ్యి"], {"stock బియ్యం": 125, "bought": 1000}, TALK),  # owner's phone 2026-12-25: read, then started over
    (["photo: కొన్న బిల్లులు చూపించు"], {}, TALK),
    (["నా షాప్ లింక్ ఇవ్వు", "అవును"], {"link": True}, TALK),
    (["na shop link WhatsApp lo pampu"], {}, TALK),
    (["బియ్యం కిలో 55 కే ఇస్తున్నాం అని అందరికీ చెప్పు", "అవును"], {"offers": 1}, TALK),
    (["ఆఫర్ పంపు", "వద్దు"], {}, TALK),
    (["కొత్త కస్టమర్ రవి, 9200000499", "అవును"], {"customers": 4}, TALK),
    (["రమేష్ నంబర్ ఎంత?"], {}, TALK),
    (["ఈ రోజు షాప్ కెమెరాలు ఏం చూశాయి?"], {}, TALK),
    (["బియ్యం ఎక్కడ పెట్టాం?"], {}, TALK),
    (["సంక్రాంతి శుభాకాంక్షల పోస్ట్ పెట్టు"], {}, OTHER),
    (["ఈరోజు అమ్మకం ఎంత అయ్యింది?"], {}, TALK),
    (["me: ఈరోజు అమ్మకం ఎంత అయ్యింది?"], {}, TALK),  # owner's phone 2026-12-24: the Me side asked back, then a card came
    (["me: ఈ రోజు లెక్క ఎంత?", "me: చికెన్ షాప్"], {}, TALK),
    (["me: ivala entha vachindi shop lo?"], {}, TALK),
    (["ఈ రోజు లెక్క చూపించు", "రోజు ముగించు", "అవును"], {"day": 0}, TALK),
    (["ఈ రోజు క్లోజ్ చెయ్యి, డ్రాయర్ లో 500 ఉంది", "వద్దు"], {}, TALK),
    (["షాప్ మూసేస్తున్నా, డ్రాయర్ లో 300 ఉంది", "అవును"], {"day": 300}, TALK),
    (["ఈ నెల GST ఎంత?", "ఆడిటర్ కి పంపు"], {}, TALK),
    (["GST అంటే ఏమిటి?"], {}, OTHER),
    (["బియ్యం 5 కిలోలు ఆన్‌లైన్‌లో 300 కి అమ్మితే నా చేతికి ఎంత వస్తుంది?", "డెలివరీ 30, ప్యాకింగ్ 5", "నాకు ఖర్చు 240 అవుతుంది"], {}, TALK),
    (["నూనె 200 కి ఆన్‌లైన్‌లో పెడితే చేతికి ఎంత? డెలివరీ 30", "కస్టమరే షాపుకి వచ్చి క్యాష్ ఇచ్చి తీసుకెళ్తే?"], {}, TALK),
    (["online lo oil 200 ki ammithe chethiki entha vastundi?"], {}, TALK),
    (["నూనె నాకు 130 పడింది, డెలివరీ 30. 40 లాభం మిగలాలంటే ఆన్‌లైన్‌లో ఎంత ధర పెట్టాలి?"], {}, TALK),
]


# Joining to work: what is said, then the kind of vehicle and the services that must stand in the application (None = nothing sent).
WORK: list[tuple[list[str], tuple[str, str] | None]] = [
    (["నేను AC రిపేర్ చేస్తాను, మీతో పని చేయాలి", "నా పేరు రవి, ఉయ్యూరు. బైక్ మీద వస్తాను", "అవును"], ("two_wheeler", "home_service")),
    (["delivery boy ga join avvali", "suresh, vijayawada, bike undi. delivery matrame, rides vaddu", "avunu"], ("two_wheeler", "food")),
    (["నాకు ఆటో ఉంది, మీ దగ్గర నడపొచ్చా?", "రోజుకి ఎంత వస్తుంది?", "సరే. పేరు మస్తాన్, గుంటూరు, ఆటో రైడ్స్", "వద్దు"], None),
]


def work_talks(client: Any, app: Any, issue_token: Any) -> int:
    bad = 0
    for index, (said, want) in enumerate(WORK):
        head = {"Authorization": f"Bearer {issue_token(f'app-phone-91000001{index:02d}', app.state.container.settings.session_token_secret)}"}
        print(f"\n===== work {index + 1}")
        history: list[dict] = []
        for words in said:
            got = client.post("/api/in-app/assistant", headers=head, json={"message": words, "locale": "te", "capabilities": [c for c in CAPS if c != "seller_mode"], "history": history}).json()
            print(f"  > {words}\n  < {got.get('reply')}   [{got.get('action')}]", flush=True)
            history += [{"role": "user", "text": words}, {"role": "assistant", "text": str(got.get("reply") or "")}]
        mine = client.get("/api/delivery/partners/me", headers=head).json()["partner"]
        ok = mine is None if want is None else bool(mine) and mine["vehicle"] == want[0] and want[1] in mine["services"]
        print("  " + ("OK" if ok else f"FAIL: {mine}"), flush=True)
        bad += not ok
    return bad


def main() -> int:
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.api.routes import test_runs
    from app.services import shop_order_rules, shop_talk
    from app.services import pos_frontdesk as pos_frontdesk_service
    from app.services.pos_attendance import PosAttendance
    from app.services.pos_bills import PosBills
    from app.services.session_tokens import issue_token

    app = create_app()
    client = TestClient(app)
    test_runs.who_tests = lambda *_a: (None, True)
    from app.api.routes import in_app_assistant, pos_frontdesk
    from app.api.routes.pos import _purchases

    class _Req:  # only ``request.app`` is read by the store getter
        pass

    _Req.app = app
    shop_order_rules.DEFAULTS["auto_accept"] = False
    store = pos_frontdesk._store(_Req)
    bills, work = PosBills(store), PosAttendance(store)

    plain = shop_talk.Desk.check

    def told(self: Any, change: dict, language: str = "te") -> dict:  # what the books refused, for the person who reads this
        try:
            return plain(self, change, language)
        except Exception as error:
            print(f"REFUSED {change} -> {error}", flush=True)
            raise

    shop_talk.Desk.check = told

    def one(index: int) -> tuple[list[str], list[str]]:
        """One talk in its own shop -> (its lines, what was wrong)."""
        (said, change, who), out = TALKS[index], []
        owner = f"app-phone-92000001{index:02d}"
        shop = store.create_business(owner, {"name": "Sai Kirana", "registration_type": "unregistered", "state_code": "37"})["id"]
        goods = {}
        for name, te, unit, count, low, price in (("Rice", "బియ్యం", "kg", 100, 10, 60), ("Milk packet", "పాలు", "pcs", 12, 5, 30), ("Oil 1 litre", "నూనె", "pcs", 3, 5, 150)):
            goods[te] = store.add_product(shop, owner, {"name": name, "name_te": te, "unit": unit, "price_paise": price * 100, "rate_bp": 0, "track_stock": True,
                                                        "opening_stock_milli": count * 1000, "low_stock_milli": low * 1000})["id"]
        due_item = store.add_product(shop, owner, {"name": "Old due", "unit": "pcs", "price_paise": 1000, "rate_bp": 0, "track_stock": False})["id"]
        for n, (name, phone, tens) in enumerate((("రమేష్", "9200000201", 45), ("సురేష్ కిరాణా", "9200000202", 120), ("లక్ష్మి", "9200000203", 8))):
            cust = store.add_customer(shop, owner, {"name": name, "phone": phone})["id"]
            store.create_invoice(shop, owner, {"client_txn_id": f"check-{index}-{n}-bill", "payments": [], "customer_id": cust,
                                               "lines": [{"product_id": due_item, "qty_milli": tens * 1000}]})
        for phone, name in (("9200000301", "రాము"), ("9200000302", "సీత"), ("9200000303", "గోపి")):
            store.set_member(shop, owner, phone, "waiter", label=name)
        work.set_pay(shop, owner, "0301", {"salary_kind": "month", "salary_paise": 1200000})
        front = pos_frontdesk._desk(_Req)
        order = front.place("app-phone-9200000401", f"{pos_frontdesk_service.QR_PREFIX}{shop}", {
            "kind": "takeaway", "client_txn_id": f"check-order-{index:03d}", "name": "సీత", "phone": "9200000401", "items": [{"product_id": goods["బియ్యం"], "qty": 2}]})["id"]
        from app.api.routes import notices as notice_routes
        from app.services.push_service import push_service
        from app.services.shop_follows import ShopFollows

        cast = notice_routes._service(_Req)
        cast.clock = lambda: datetime.now(timezone.utc).replace(hour=6)  # noon in India: offers may go out
        for n in range(3):
            follower = f"app-phone-93{index:03d}{n:05d}"
            ShopFollows(store.db_path).follow(shop, follower)
            push_service(app.state.container).register(follower, f"token-{index}-{n}")
        from app.services.runs_out import RunsOut

        if said[0] == "refill":
            said = said[1:]
            store.add_customer(shop, owner, {"name": "రాజు", "phone": "9200000204"})
            RunsOut(store).lasts(shop, owner, "9200000204", "రాజు", 30, (datetime.now(timezone.utc) - timedelta(days=29)).date().isoformat(), datetime.now(timezone.utc).isoformat())
        if said[0] == "broiler":
            said = said[1:]
            goods["broiler"] = store.add_product(shop, owner, {"name": "Broiler chicken", "name_te": "బ్రాయిలర్ చికెన్", "unit": "kg", "price_paise": 0, "ask_price": True,
                                                               "rate_bp": 0, "track_stock": False})["id"]
        head = {"Authorization": f"Bearer {issue_token(owner, app.state.container.settings.session_token_secret)}"}
        out.append(f"\n===== {index + 1}")
        history, last, problems = [], {}, []
        for words in said:
            begun = time.monotonic()
            if words.startswith("photo: "):  # the card read this bill's photo before (the read is all the server has of it)
                words = words.removeprefix("photo: ")
                in_app_assistant.shop_talk_store(_Req).keep_bill_read(owner, shop, {
                    "supplier": {"name": "శ్రీ బాలాజీ ట్రేడర్స్", "gstin": "", "phone": ""}, "supplier_name": "శ్రీ బాలాజీ ట్రేడర్స్", "bill_no": "318", "bill_date": "",
                    "total_paise": 100000, "lines": [{"name": "Rice", "unit": "kg", "qty_milli": 25000, "cost_paise": 4000, "rate_bp": 0, "ask": []}]})
            me, auto = words.startswith("me "), "auto: " in words
            me, words = me or words.startswith("me: "), re.sub(r"^(?:me )?(?:auto|me): ", "", words)
            caps = [{"seller_mode": "buyer_mode"}.get(c, c) for c in CAPS if c != "shopping_tools"] if me else CAPS
            caps = [*caps, "auto_side", "side_on_button"] if auto else caps
            answer = client.post("/api/in-app/assistant", headers=head, json={"message": words, "locale": "te", "capabilities": caps, "history": history})
            last = answer.json() if answer.status_code == 200 else {}
            reply = str(last.get("reply") or "")
            out.append(f"  > {words}\n  < {reply}   [{last.get('chat_card') or 'chat: ' + str(last.get('action'))} side={last.get('switch_mode') or '-'} {last.get('suggestions') or ''} {time.monotonic() - begun:.1f}s]")
            if not reply:
                problems.append("no answer")
            if who == OTHER and "రేటు పెట్ట" in reply and said[0].count("auto"):
                problems.append("a buyer was told the shop's own rate is not set")
            if last.get("chat_card") == TALK and (re.search(r"[*#]|(?<!రి)కార్డ్|పేజీ", reply)):
                problems.append("marks, a card or a page in the talk")
            history += [{"role": "user", "text": words}, {"role": "assistant", "text": reply}]
        books = {f"due {n}": 0 for n in ("రమేష్", "సురేష్ కిరాణా", "లక్ష్మి")}
        for bill in bills.history(shop, owner, only_due=True)["bills"]:
            if f"due {bill['customer_name']}" in books:  # the order's own bill is not one of them
                books[f"due {bill['customer_name']}"] += bill["due_paise"] / 100
        month = work.month(shop, owner, "0301")
        books |= {"advance రాము": month["advance_paise"] / 100, "salary రాము": month["pay"]["salary_paise"] / 100, "given రాము": bool(month["paid"])}
        books["order"] = {"preparing": "accepted", "packed": "ready"}.get(got := front.order(shop, owner, order)["stage"], got)
        books |= {f"price {n}": next(p["price_paise"] for p in store.products(shop, owner) if p["id"] == i) / 100 for n, i in goods.items()}
        rows = {p["id"]: p["stock_milli"] for p in store.products(shop, owner)}
        books |= {f"stock {n}": (rows[i] or 0) / 1000 for n, i in goods.items()}
        books |= {f"work {p['name']}": (p["today"] or {}).get("status", "") for p in work.today(shop, owner)["people"]}
        closed = store.day_summary(shop, owner, store._local(store.clock()))["closed"]
        books["day"] = closed["counted_cash_paise"] / 100 if closed else None
        books["bill"] = store.day_summary(shop, owner, store._local(store.clock()))["sales_paise"] / 100 - 1730 - (120 if books["order"] not in ("placed", "rejected") else 0)
        books["bought"] = sum(p["total_paise"] for p in _purchases(_Req).purchases(shop, owner) if p["status"] == "recorded") / 100
        with store._connect() as conn:
            books["link"] = bool(conn.execute("SELECT 1 FROM sqlite_master WHERE name = 'shop_links'").fetchone()) and bool(
                conn.execute("SELECT 1 FROM shop_links WHERE business_id = ? AND enabled = 1", (shop,)).fetchone())
            books["offers"] = conn.execute("SELECT COUNT(*) FROM notices WHERE business_id = ?", (shop,)).fetchone()[0] if conn.execute(
                "SELECT 1 FROM sqlite_master WHERE name = 'notices'").fetchone() else 0
        RunsOut(store)
        with store._connect() as conn:
            books |= {key: conn.execute(f"SELECT COUNT(*) FROM {table} WHERE business_id = ?", (shop,)).fetchone()[0]
                      for key, table in (("lasts", "pos_runs_out"), ("made", "pos_runs_out_made"), ("no", "pos_no_messages"))}
        books["customers"] = sum(1 for c in store.customers(shop, owner) if c["name"] != "సీత")  # an accepted order adds its customer
        books["items"] = len(store.products(shop, owner))
        for key, want in {**START, **change}.items():
            if books.get(key) != want:
                problems.append(f"{key} is {books.get(key)!r}, not {want!r}")
        if who and (last.get("chat_card") == TALK) != (who == TALK):
            problems.append(f"answered by {last.get('chat_card') or 'the chat'}, not {who}")
        out.append("  " + ("OK" if not problems else "FAIL: " + "; ".join(problems)))
        return out, problems

    if len(sys.argv) > 1:  # only the talks that hold these words
        chosen = [n for n, t in enumerate(TALKS) if any(w in " ".join(t[0]) for w in sys.argv[1:])]
    else:
        chosen = list(range(len(TALKS)))
    bad = 0
    with ThreadPoolExecutor(4) as pool:  # four shops at once: each talk has its own shop, the tokens a minute stay under the limit
        first = [one(n) for n in chosen[:1]]  # alone: it makes the tables
        for out, problems in [*first, *pool.map(one, chosen[1:])]:
            print("\n".join(out), flush=True)
            bad += bool(problems)
    bad += work_talks(client, app, issue_token)
    print(f"\n{bad} wrong of {len(chosen) + len(WORK)} ({shop_talk.CARD})")
    return 1 if bad > 3 else 0  # the model's words vary from run to run; every FAIL line is still printed


if __name__ == "__main__":
    sys.exit(main())
