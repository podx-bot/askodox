"""ASKODOX Answer (owner 2026-12-02): answer mode picks up at once; the call knows where Call was pressed and
ASKODOX Answer gets the REAL facts of that shop / item / bill -- order and money facts only for that customer."""
from contextlib import closing

from app.services import call_context
from app.services.app_calls import AppCalls
from app.services.pos_store import PosStore

OWNER = "app-phone-9100000001"
CUSTOMER = "app-phone-9300000022"
STRANGER = "app-phone-9400000033"


def _shop(tmp_path):
    db = str(tmp_path / "c.db")
    store = PosStore(db)
    biz = store.create_business(OWNER, {"name": "Sai Kirana", "registration_type": "unregistered", "state_code": "37",
                                        "template": "kirana", "invoice_prefix": "SK", "address": "Main road"})["id"]
    rice = store.add_product(biz, OWNER, {"name": "Rice 1kg", "unit": "pcs", "price_paise": 6000, "rate_bp": 0})
    cust = store.add_customer(biz, OWNER, {"name": "Ravi", "phone": "9300000022"})
    store.create_invoice(biz, OWNER, {"client_txn_id": "bill-ctx-1", "payments": [], "customer_id": cust["id"],
                                      "lines": [{"product_id": rice["id"], "qty_milli": 2000}]})
    return db, store, biz, rice


def test_item_and_shop_facts_come_from_the_shop_records(tmp_path):
    db, store, biz, rice = _shop(tmp_path)
    with closing(store._connect()) as conn:
        ctx = call_context.build(conn, biz, "item", rice["id"], STRANGER)
    assert ctx["owner"] == OWNER and ctx["kind"] == "item" and "Rice 1kg" in ctx["label_en"]
    assert "Rs 60 per pcs" in ctx["facts"] and "Shop: Sai Kirana" in ctx["facts"] and "Main road" in ctx["facts"]
    with closing(store._connect()) as conn:
        assert call_context.build(conn, "nope", "shop", "", STRANGER)["owner"] == ""


def test_dues_facts_only_for_that_customer(tmp_path):
    db, store, biz, _ = _shop(tmp_path)
    with closing(store._connect()) as conn:
        mine = call_context.build(conn, biz, "dues", "", CUSTOMER)["facts"]
        other = call_context.build(conn, biz, "dues", "", STRANGER)["facts"]
    assert "unpaid balance here: Rs 120" in mine
    assert "Rs 120" not in other and "No bills of this caller" in other


def test_answer_mode_picks_up_at_once_with_the_call_facts(tmp_path):
    made, told = [], []
    calls = AppCalls(str(tmp_path / "a.db"), notify=lambda u, t, b, r, k: told.append((u, b)),
                     open_ai_link=lambda callee, me, them, facts: made.append(facts) or "t" * 32)
    calls.save_settings(OWNER, ai_answer=False, ai_note="Home delivery till 9 pm.", label="Sai", mode="answer")
    assert calls.settings(OWNER)["mode"] == "answer" and calls.settings(OWNER)["ai_answer"] is True
    call = calls.start(CUSTOMER, OWNER, "OFFER", {"kind": "item", "label": "Item: Rice 1kg",
                                                   "facts": "Rice 1kg: Rs 60 per pcs", "business_id": ""})
    assert call["state"] == "ai" and call["ai_path"] == "/c/" + "t" * 32 and call["about_label"] == "Item: Rice 1kg"
    assert made == ["Home delivery till 9 pm.\nRice 1kg: Rs 60 per pcs"]
    assert calls.incoming(OWNER) == [], "nothing rings in answer mode"
    assert any("ASKODOX Answer" in body and "Rice 1kg" in body for _, body in told)
    owner_side = calls.recent(OWNER)[0]
    assert owner_side["ai_token"] == "t" * 32 and "ai_path" not in owner_side
    calls.save_settings(OWNER, ai_answer=False, ai_note="", label="Sai", mode="me")
    assert calls.start(CUSTOMER, OWNER, "OFFER")["state"] == "ringing"


def test_route_call_to_a_shop_reaches_its_owner(tmp_path, monkeypatch):
    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "r.db"))
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.services.session_tokens import issue_token

    app = create_app()
    client = TestClient(app)
    store = PosStore(str(tmp_path / "r.db"))
    biz = store.create_business(OWNER, {"name": "Sai Kirana", "registration_type": "unregistered", "state_code": "37",
                                        "template": "kirana", "invoice_prefix": "SK"})["id"]
    secret = app.state.container.settings.session_token_secret
    me = {"Authorization": f"Bearer {issue_token(CUSTOMER, secret)}"}
    owner = {"Authorization": f"Bearer {issue_token(OWNER, secret)}"}
    assert client.put("/api/me/call-settings", headers=owner, json={"mode": "answer"}).json()["settings"]["mode"] == "answer"
    made = client.post("/api/calls", headers=me, json={"business": biz, "about": "shop", "offer": "O"})
    assert made.status_code == 200, made.text
    assert made.json()["call"]["state"] == "ai" and made.json()["call"]["peer"]
    assert client.post("/api/calls", headers=me, json={"business": "missing", "offer": "O"}).status_code == 404


def test_baaki_reminder_call_rings_the_customer_free(tmp_path, monkeypatch):
    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "d.db"))
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.services.session_tokens import issue_token

    app = create_app()
    client = TestClient(app)
    store = PosStore(str(tmp_path / "d.db"))
    biz = store.create_business(OWNER, {"name": "Sai Kirana", "registration_type": "unregistered", "state_code": "37",
                                        "template": "kirana", "invoice_prefix": "SK"})["id"]
    rice = store.add_product(biz, OWNER, {"name": "Rice 1kg", "unit": "pcs", "price_paise": 6000, "rate_bp": 0})
    cust = store.add_customer(biz, OWNER, {"name": "Ravi", "phone": "9300000022"})
    inv = store.create_invoice(biz, OWNER, {"client_txn_id": "bill-call-1", "payments": [], "customer_id": cust["id"],
                                            "lines": [{"product_id": rice["id"], "qty_milli": 2000}]})
    secret = app.state.container.settings.session_token_secret
    owner = {"Authorization": f"Bearer {issue_token(OWNER, secret)}"}
    me = {"Authorization": f"Bearer {issue_token(CUSTOMER, secret)}"}
    # Not on ASKODOX yet -> the owner uses WhatsApp.
    assert client.post(f"/api/pos/businesses/{biz}/dues/{inv['id']}/call", headers=owner).status_code == 404
    with closing(store._connect()) as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS auth_accounts (phone_key TEXT PRIMARY KEY, user_id TEXT NOT NULL,"
                     " created_at TEXT NOT NULL, last_sign_in_at TEXT NOT NULL, sign_ins INTEGER NOT NULL DEFAULT 0)")
        conn.execute("INSERT INTO auth_accounts VALUES ('9300000022', ?, 'x', 'x', 1)", (CUSTOMER,))
        conn.commit()
    listed = client.get(f"/api/pos/businesses/{biz}/dues/reminders", headers=owner).json()["items"]
    assert listed and listed[0]["on_askodox"] is True
    made = client.post(f"/api/pos/businesses/{biz}/dues/{inv['id']}/call", headers=owner)
    assert made.status_code == 200, made.text
    ring = client.get("/api/calls/incoming", headers=me).json()["calls"][0]
    assert ring["peer"] == "Sai Kirana" and "120" in ring["reminder"] and ring["business_id"] == biz
    assert client.post(f"/api/pos/businesses/{biz}/dues/{inv['id']}/call", headers=owner).status_code == 409
    done = client.post(f"/api/calls/{ring['id']}/end", headers=me, json={"reason": "heard"}).json()["call"]
    assert done["state"] == "ended" and done["end_reason"] == "heard"


def test_caller_sees_greeting_ai_and_owner_replies_and_many_calls_keep_answering(tmp_path, monkeypatch):
    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "t.db"))
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.services.session_tokens import issue_token

    app = create_app()
    client = TestClient(app)
    secret = app.state.container.settings.session_token_secret
    me = {"Authorization": f"Bearer {issue_token(CUSTOMER, secret)}"}
    owner = {"Authorization": f"Bearer {issue_token(OWNER, secret)}"}
    store = PosStore(str(tmp_path / "t.db"))
    biz = store.create_business(OWNER, {"name": "Sai Kirana", "registration_type": "unregistered", "state_code": "37",
                                        "template": "kirana", "invoice_prefix": "SK"})["id"]
    client.put("/api/me/call-settings", headers=owner, json={"mode": "answer"})
    from app.services.ask_links import MAX_OPEN, AskLinks

    links = AskLinks(str(tmp_path / "t.db"))
    for n in range(MAX_OPEN):  # the owner's open-talk limit is already full
        links.create(OWNER, owner_label="Sai", ask=f"Earlier call {n}", lang="te")
    last = client.post("/api/calls", headers=me, json={"business": biz, "offer": "O"}).json()["call"]
    assert last["state"] == "ai", "ASKODOX Answer must keep answering a busy shop"
    talk = client.get(f"/api/calls/{last['id']}/ai-talk", headers=me).json()
    assert "ASKODOX Answer" in talk["ask"] and talk["turns"] == []
    client.post(f"/api/me/ask-links/{last['ai_token']}/say", headers=owner, json={"text": "Open till 9 pm"})
    talk = client.get(f"/api/calls/{last['id']}/ai-talk", headers=me).json()
    assert [t["who"] for t in talk["turns"]] == ["owner"] and talk["turns"][0]["text"] == "Open till 9 pm"
    assert client.get(f"/api/calls/{last['id']}/ai-talk", headers=owner).status_code == 409


def test_order_call_reaches_the_right_person_only(tmp_path):
    import sqlite3

    from app.services.pos_frontdesk import PosFrontDesk
    from app.services.pos_restaurant import PosRestaurant

    db = str(tmp_path / "o.db")
    store = PosStore(db)
    biz = store.create_business(OWNER, {"name": "Sai Kirana", "registration_type": "unregistered", "state_code": "37",
                                        "template": "kirana", "invoice_prefix": "SK"})["id"]
    rice = store.add_product(biz, OWNER, {"name": "Rice 1kg", "unit": "pcs", "price_paise": 6000, "rate_bp": 0})
    desk = PosFrontDesk(store, PosRestaurant(store))
    order = desk.place(CUSTOMER, biz, {"client_txn_id": "call-order-1", "kind": "takeaway",
                                       "items": [{"product_id": rice["id"], "qty": 1}]})
    conn = sqlite3.connect(db)
    assert call_context.order_callee(conn, order["id"], CUSTOMER, "shop") == {"callee": OWNER, "business": biz}
    assert call_context.order_callee(conn, order["id"], CUSTOMER, "delivery") == {"error": "no_delivery_person"}
    conn.execute("UPDATE pos_desk_orders SET assignee_user = ? WHERE id = ?", ("app-phone-9500000044", order["id"]))
    conn.commit()
    assert call_context.order_callee(conn, order["id"], CUSTOMER, "delivery")["callee"] == "app-phone-9500000044"
    assert call_context.order_callee(conn, order["id"], "app-phone-9500000044", "")["callee"] == CUSTOMER
    assert call_context.order_callee(conn, order["id"], OWNER, "")["callee"] == CUSTOMER
    assert call_context.order_callee(conn, order["id"], STRANGER, "shop") == {}
