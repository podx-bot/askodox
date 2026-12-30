"""Owner 2026-12-25: a bought bill was read from its photo and talked over, "save all of it" started from the beginning and nothing
showed where it went. Now the talk itself saves it (one yes), says where, and shows it again when asked."""
import pytest

from app.services import ai_choice, shop_talk as st
from app.services.pos_bill_photo import PosBillPhoto
from app.services.pos_purchases import PosPurchases
from tests.test_shop_talk import CASHIER, OWNER, Brain, Shop, say, use


class Buying(Shop):
    def __init__(self, path):
        super().__init__(path)
        self.buys = PosBillPhoto(self.store, PosPurchases(self.store))
        self.reads = st.TalkStore(path)

    def desk(self, user=OWNER):
        return st.Desk(user, store=self.store, bills=self.bills, attendance=self.att, dues=self.dues, buys=self.buys, reads=self.reads)

    def shop_ref(self):
        return st._id("h", self.id)

    def saved(self):
        return self.buys.purchases.purchases(self.id, OWNER)


@pytest.fixture()
def shop(tmp_path):
    return Buying(str(tmp_path / "pos.db"))


def line(name, milli, cost, unit="kg", rate=0, **more):
    return {"name": name, "unit": unit, "qty_milli": milli, "cost_paise": cost, "rate_bp": rate, "ask": [], **more}


def read(*lines, **more):
    return {"read": True, "supplier": {"name": "Sri Lakshmi Traders", "gstin": "", "phone": ""}, "supplier_name": "Sri Lakshmi Traders",
            "bill_no": "", "bill_date": "", "total_paise": None, "lines": list(lines), **more}


def propose(shop, **given):
    return use("propose", changes=[{"kind": "purchase", "id": shop.shop_ref(), **given}])


def test_a_bill_read_before_is_saved_with_one_yes_and_says_where(shop):
    shop.reads.keep_bill_read(OWNER, shop.id, read(line("Rice", 50_000, 4000), line("పప్పు", 10_000, 9000), bill_no="77", total_paise=290_000))
    brain = Brain([propose(shop, photo=next(iter(_photos(shop))))])
    asked = st.turn({}, "మొత్తం సేవ్ చెయ్యి", shop.desk(), ask=brain)
    assert "NOT ENTERED YET" in brain.seen[0][0] and "50 kg Rice" in brain.seen[0][0]
    assert "Sri Lakshmi Traders దగ్గర కొన్నవి" in asked["reply"] and "₹2,900" in asked["reply"] and asked["reply"].endswith("కొన్న బిల్లుగా సేవ్ చేయనా?")
    assert not shop.saved() and shop.stock() == 100_000, "nothing before the yes"
    done = st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())
    assert done["reply"].startswith("కొన్న బిల్లు సేవ్ చేశాను.") and "స్టాక్" in done["reply"] and done["chips"] == ["కొన్న బిల్లులు చూపించు"]
    row, = shop.saved()
    assert (row["supplier_name"], row["supplier_bill_no"], row["total_paise"]) == ("Sri Lakshmi Traders", "77", 290_000)
    stock = {p["name"]: p["stock_milli"] for p in shop.store.products(shop.id, OWNER)}
    assert stock == {"Rice": 150_000, "పప్పు": 10_000}
    st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())
    assert len(shop.saved()) == 1, "the same yes twice saves once"
    # "save it" once more: told it is saved, no fresh start
    again = Brain([propose(shop, photo=next(iter(_photos(shop))))], [say("ఆ బిల్లు ఇప్పటికే సేవ్ అయింది.")])
    st.turn({}, "సేవ్ చెయ్యి", shop.desk(), ask=again)
    assert "ALREADY SAVED" in str(again.seen[0][0]) and "ALREADY SAVED" in str(again.seen[1][1]) and len(shop.saved()) == 1


def _photos(shop):
    desk = shop.desk()
    desk.look()
    return desk.photos


def test_where_is_it_saved_is_read_from_the_books(shop):
    asked = st.turn({}, "రాజు దగ్గర 20 కిలోల బియ్యం 800 కి కొన్నాను", shop.desk(), ask=Brain([propose(
        shop, name="రాజు", bought=[{"name": "బియ్యం", "qty": 20, "unit": "kg", "line_rupees": 800}])]))
    assert "₹800" in asked["reply"] and "₹40" in asked["reply"]
    st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())
    assert shop.stock() == 120_000 and shop.saved()[0]["supplier_bill_no"].startswith("SLIP-")
    brain = Brain([use("bought_bills", supplier="రాజు")], [say("రాజు దగ్గర కొన్న బిల్లు ₹800 ఉంది.")])
    st.turn({}, "ఎక్కడ సేవ్ అయింది?", shop.desk(), ask=brain)
    told = str(brain.seen[1][1])
    assert "from రాజు" in told and "₹800" in told and "20" in told
    # the same goods on the same day: said, and still their choice
    twice = st.turn({}, "మళ్ళీ", shop.desk(), ask=Brain([propose(shop, name="రాజు", bought=[{"name": "బియ్యం", "qty": 20, "unit": "kg", "line_rupees": 800}])]))
    assert "ఇప్పటికే ఒకటి ఉంది" in twice["reply"]
    # and it can be taken back
    gone = st.turn({}, "ఆ బిల్లు రద్దు", shop.desk(), ask=Brain([use("propose", changes=[
        {"kind": "purchase_cancel", "id": shop.shop_ref(), "number": shop.saved()[0]["supplier_bill_no"]}])]))
    assert "రద్దు" in gone["reply"]
    st.turn(gone["state"], "అవును", shop.desk(), ask=Brain())
    assert shop.stock() == 100_000 and shop.saved()[0]["status"] == "cancelled"


def test_a_change_said_in_the_talk_wins_over_the_photo_and_an_odd_total_is_said(shop):
    shop.reads.keep_bill_read(OWNER, shop.id, read(line("Rice", 50_000, 4000), total_paise=200_000))
    asked = st.turn({}, "బియ్యం 45 కిలోలే", shop.desk(), ask=Brain([propose(shop, photo=next(iter(_photos(shop))), bought=[{"name": "Rice", "qty": 45}])]))
    assert "45" in asked["reply"] and "₹1,800" in asked["reply"]
    odd = st.turn({}, "మొత్తం 2500", shop.desk(), ask=Brain([propose(shop, name="రాజు", rupees=2500, bought=[{"name": "Rice", "qty": 50, "rupees": 40}])]))
    assert "బిల్లు మీద ₹2,500 ఉంది, సరుకు కలిపితే ₹2,000" in odd["reply"]
    st.turn(odd["state"], "అవును", shop.desk(), ask=Brain())
    assert shop.saved()[0]["total_paise"] == 200_000


def test_save_said_to_the_save_question_is_the_yes(shop):
    asked = st.turn({}, "కొన్నాను", shop.desk(), ask=Brain([propose(shop, name="రాజు", bought=[{"name": "Rice", "qty": 5, "rupees": 40}])]))
    assert st.turn(asked["state"], "మొత్తం సేవ్ చెయ్యి.", shop.desk(), ask=Brain())["wrote"] == 1 and len(shop.saved()) == 1
    # for anything else "save" is no answer by itself
    other = st.turn({}, "5 కిలోలు వచ్చాయి", shop.desk(), ask=Brain([use("propose", changes=[{"kind": "stock_in", "id": shop.ref("i", "బియ్యం"), "qty": 5}])]))
    assert st.turn(other["state"], "సేవ్", shop.desk(), ask=Brain([say("సరే?")]))["wrote"] == 0


@pytest.mark.parametrize("given, told", [
    ({"bought": [{"name": "Rice", "qty": 5, "rupees": 40}]}, "From whom"),
    ({"name": "రాజు"}, "What was bought"),
    ({"name": "రాజు", "bought": [{"name": "Rice", "rupees": 40}]}, "How much Rice"),
    ({"name": "రాజు", "bought": [{"name": "Rice", "qty": 5}]}, "At what cost"),
    ({"name": "రాజు", "photo": "p999", "bought": [{"name": "Rice", "qty": 5, "rupees": 4}]}, "not a bill read"),
])
def test_only_the_missing_thing_is_asked(shop, given, told):
    brain = Brain([propose(shop, **given)], [say("సరే, చెప్పండి?")])
    done = st.turn({}, "బిల్లు", shop.desk(), ask=brain)
    assert told in str(brain.seen[1][1]) and not done["state"]["waiting"] and not shop.saved()


def test_a_cashier_cannot_and_the_reads_are_ones_own(shop):
    shop.reads.keep_bill_read(OWNER, shop.id, read(line("Rice", 1000, 4000)))
    desk = shop.desk(CASHIER)
    assert "BOUGHT BILLS: not allowed" in desk.look() and not desk.photos
    brain = Brain([propose(shop, name="రాజు", bought=[{"name": "Rice", "qty": 5, "rupees": 4}])], [say("ఇది ఓనర్ చేయాలి.")])
    st.turn({}, "కొన్నాం", desk, ask=brain)
    assert "may not" in str(brain.seen[1][1]) and not shop.saved()
    with shop.reads._connect() as conn:
        st.erase_in(conn, OWNER)
        conn.commit()
    assert not shop.reads.bill_reads(OWNER)


@pytest.mark.parametrize("card, data", [
    ("skill", {"action": "record_worker_advance", "entities": {"skill": "shop_advance"}}),
    ("order_rule", {"action": "shop_talk"}),
    ("order_rule", {"action": "shop_orders"}),
    ("order_rule", {"action": "accept_order"}),
    ("", {"action": "shop_purchase_bills"}),
    ("", {"action": "show_bought_bills"}),
])
def test_a_half_named_job_still_reaches_the_talk(card, data):
    chose = {"chat_card": card}
    ai_choice.settle_skill(chose, data, dict(data.get("entities") or {}), ("skill", "order_rule", "shop_talk"))
    assert chose["chat_card"] == "shop_talk"
    rule = {"chat_card": "order_rule"}
    ai_choice.settle_skill(rule, {"action": "set_order_rule"}, {}, ("skill", "order_rule", "shop_talk"))
    assert rule["chat_card"] == "order_rule"


def test_the_card_is_only_for_a_photo_that_comes_now():
    lines = ai_choice.cards_block(("skill", "shop_talk"))
    assert "BILL OF GOODS THEY BOUGHT" in lines and "PHOTO comes with this very message" in lines
    assert "PHOTO comes with this very message" not in ai_choice.cards_block(("skill",))


def test_the_chat_sends_a_known_bill_to_the_talk_and_a_new_photo_to_the_card(tmp_path, monkeypatch):
    from types import SimpleNamespace as N

    from app.api.routes import in_app_assistant as route

    kept = st.TalkStore(str(tmp_path / "t.db"))
    monkeypatch.setattr(route, "shop_talk_store", lambda _r: kept)
    monkeypatch.setattr(route, "_signed_user", lambda _r: OWNER)
    chosen = {"chat_card": "skill", "entities": {"skill": "shop_purchase_bill"}}

    def known(message, *before, decision=chosen):
        return route._bought_bill_known(None, decision, N(message=message, history=[N(text=t) for t in before]))

    photo = "ఇది చూడు\nAttachment facts: a bill"
    assert not known(photo), "a photo sent now: the card reads it"
    assert not known("సేవ్ చెయ్యి", photo), "sent just before and not read yet: still on the phone, the card reads it"
    assert known("సేవ్ చెయ్యి", "రాజు దగ్గర కొన్నాను"), "told in words"
    kept.keep_bill_read(OWNER, "biz", read(line("Rice", 1000, 4000)))
    assert known("సేవ్ చెయ్యి", photo) and not known(photo)
    assert not known("x", decision={"chat_card": "skill", "entities": {"skill": "shop_link"}})
    kept.bill_entered(OWNER, business="biz")
    assert kept.bill_reads(OWNER)[0]["entered"]


def test_the_photo_page_keeps_its_read_and_marks_it_saved(tmp_path, monkeypatch):
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.api.routes import in_app_assistant, test_runs
    from app.services.session_tokens import issue_token

    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "app.db"))
    client = TestClient(create_app())
    head = {"Authorization": f"Bearer {issue_token(OWNER, client.app.state.container.settings.session_token_secret)}"}
    shop = client.post("/api/pos/businesses", headers=head, json={"name": "Sai Kirana", "registration_type": "unregistered", "state_code": "37"}).json()["id"]
    monkeypatch.setattr(test_runs, "who_tests", lambda *_a: (None, True))
    monkeypatch.setattr(client.app.state.container.universal_ai_assistant_service, "anthropic_api_key", "k", raising=False)
    monkeypatch.setattr(PosBillPhoto, "preview", lambda *_a, **_k: read(line("Rice", 1000, 4000)))
    assert client.post(f"/api/pos/businesses/{shop}/purchases/photo", headers=head, json={"images": [{"data": "aGk=", "mime": "image/jpeg"}]}).status_code == 200
    reads = in_app_assistant.shop_talk_store(type("R", (), {"app": client.app}))
    assert [r["entered"] for r in reads.bill_reads(OWNER)] == [False]
    out = client.post(f"/api/pos/businesses/{shop}/purchases/from-photo", headers=head, json={
        "client_txn_id": "card-save-1", "supplier": {"name": "Raju"}, "supplier_bill_no": "9", "lines": [{"name": "Rice", "unit": "kg", "qty_milli": 1000, "cost_paise": 4000}]})
    assert out.status_code == 200, out.text
    assert [r["entered"] for r in reads.bill_reads(OWNER)] == [True]


def test_an_item_named_as_the_records_write_it_is_that_item(shop):
    """Real model 2026-12-30: "పాలు / Milk packet" was saved as a new item beside the old one, and the stock did not move."""
    before = len(shop.store.products(shop.id, OWNER))
    for name in ("బియ్యం / Rice", "బియ్యం / Rice (₹60)", "బియ్యం / Rice [no 1] (₹60)"):
        asked = st.turn({}, "x", shop.desk(), ask=Brain([propose(shop, name="రాజు", bought=[{"name": name, "qty": 10, "rupees": 40}])]))
        assert "బియ్యం / Rice" not in asked["reply"]
    st.turn(asked["state"], "అవును", shop.desk(), ask=Brain())
    assert len(shop.store.products(shop.id, OWNER)) == before and shop.stock() == 110_000
