"""Counter camera P1 (owner 2026-12-18): the camera sees goods at the counter, the owner's phone asks "bill it?",
a person says yes / no / stop. Never a bill without a yes, never two bills for one ask, never a guessed count."""
from datetime import datetime, timedelta, timezone

import pytest

from app.services import camera_eyes as ce
from app.services.camera_eyes import CameraEyes, EyesError
from app.services.counter_camera import CounterCamera
from app.services.pos_payment_alerts import SCHEMA as ALERT_SCHEMA
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9400000501"
CASHIER = "app-phone-9400000502"


class FakeImages:
    def __init__(self, payload):
        self.payload, self.prompts = payload, []

    def analyze_with_prompt(self, images, prompt, **_):
        self.prompts.append(prompt)
        return self.payload, 1


class FakePush:
    def __init__(self):
        self.sent = []

    def notify_async(self, user, **kw):
        self.sent.append((user, kw))


@pytest.fixture()
def env(tmp_path, monkeypatch):
    now = [datetime(2026, 12, 18, 6, 0, tzinfo=timezone.utc)]
    db = str(tmp_path / "pos.db")
    store = PosStore(db, clock=lambda: now[0])
    biz = store.create_business(OWNER, {"name": "Tea Point", "template": "general", "invoice_prefix": "TP",
                                        "state_code": "37"})["id"]
    coffee = store.add_product(biz, OWNER, {"name": "Coffee", "unit": "pcs", "price_paise": 1500})["id"]
    tea = store.add_product(biz, OWNER, {"name": "Tea", "unit": "pcs", "price_paise": 1000})["id"]
    store.set_member(biz, OWNER, "9400000502", "cashier")
    with store._connect() as conn:
        store.role_of(conn, biz, CASHIER)  # the cashier signed in once (links the app account)
        for sql in ALERT_SCHEMA:
            conn.execute(sql)
    monkeypatch.setattr(ce, "_now", lambda: now[0])
    eyes = CameraEyes(db, store)
    secret = eyes.register_device(biz, OWNER)["secret"]
    cam = CounterCamera(store, eyes)
    return {"store": store, "biz": biz, "tea": tea, "coffee": coffee, "now": now, "cam": cam, "secret": secret}


def _see(env, payload, seq, push=None):
    return env["cam"].see(env["biz"], OWNER, env["secret"], b"jpeg", "image/jpeg", seq, FakeImages(payload), push)


TWO_TEA = {"items": [{"no": 2, "name": "tea", "count": 2, "sure": True, "maybe": []}]}


def _payment(env, amount, at, eid="ppe_1", test=0):
    with env["store"]._connect() as conn:
        conn.execute("INSERT INTO pos_payment_events (id, business_id, fingerprint, amount_paise, source_app, source_label,"
                     " status, verification, detected_at, received_at, reported_by, test, expires_at) VALUES"
                     " (?, ?, ?, ?, 'phonepe', 'PhonePe', 'notification_unverified', 'notification_only', ?, ?, ?, ?, ?)",
                     (eid, env["biz"], eid, amount, at.isoformat(), at.isoformat(), OWNER, test,
                      (at + timedelta(days=30)).isoformat()))


def test_off_by_default_and_only_a_boss_turns_it_on(env):
    assert _see(env, TWO_TEA, 1) == {"stopped": True}
    with pytest.raises(PosError):
        env["cam"].set_state(env["biz"], CASHIER, True)
    assert env["cam"].set_state(env["biz"], OWNER, True)["on"] is True
    with pytest.raises(EyesError):
        env["cam"].see(env["biz"], OWNER, "wrong-secret", b"jpeg", "image/jpeg", 2, FakeImages(TWO_TEA))


def test_seen_goods_ask_once_and_one_yes_makes_one_bill(env):
    env["cam"].set_state(env["biz"], OWNER, True)
    push = FakePush()
    out = _see(env, TWO_TEA, 7, push)
    assert out["seen"] is True
    assert _see(env, TWO_TEA, 7, push) == {"ask_id": out["ask_id"], "again": True}  # same hand-over sent again
    assert [u for u, _ in push.sent] == [CASHIER]  # never the phone that saw it (when someone else can answer)
    assert push.sent[0][1]["route"].endswith(f"?ask={out['ask_id']}") and "బిల్లు వేయనా" in push.sent[0][1]["body"]
    env["now"][0] += timedelta(seconds=20)
    _payment(env, 2000, env["now"][0])
    _payment(env, 2000, env["now"][0], eid="ppe_test", test=1)
    asks = env["cam"].asks(env["biz"], CASHIER)
    assert asks["on"] is True and len(asks["asks"]) == 1
    ask = asks["asks"][0]
    assert ask["total_paise"] == 2000 and ask["questions"] == [] and ask["upi"]["event_id"] == "ppe_1"
    assert ask["can_stop"] is False
    done = env["cam"].answer(env["biz"], CASHIER, ask["id"], "yes", total_paise=2000, pay="upi", upi_event_id="ppe_1")
    assert done["status"] == "billed" and done["invoice"]["status"] == "issued"
    again = env["cam"].answer(env["biz"], OWNER, ask["id"], "yes", total_paise=2000)
    assert again["invoice"]["id"] == done["invoice"]["id"]  # a second phone's yes is the same bill
    speed = env["store"].bill_speed(env["biz"], OWNER)
    assert speed["camera"]["bills"] == 1 and speed["by_person"]["bills"] == 0
    assert env["cam"].asks(env["biz"], CASHIER)["asks"] == []
    # the same payment is never offered for a second ask
    out2 = _see(env, TWO_TEA, 8, push)
    ask2 = [a for a in env["cam"].asks(env["biz"], CASHIER)["asks"] if a["id"] == out2["ask_id"]][0]
    assert ask2["upi"] is None


def test_lookalikes_are_asked_and_the_total_is_checked_before_the_yes(env):
    env["cam"].set_state(env["biz"], OWNER, True)
    cup = {"items": [{"no": 2, "name": "cup", "count": 3, "sure": False, "maybe": [1]}]}
    ask_id = _see(env, cup, 1)["ask_id"]
    ask = env["cam"].asks(env["biz"], OWNER)["asks"][0]
    assert ask["total_paise"] is None and ask["questions"][0]["kind"] == "which"
    assert {o["name"] for o in ask["questions"][0]["options"]} == {"Tea", "Coffee"}
    with pytest.raises(PosError) as e:
        env["cam"].answer(env["biz"], OWNER, ask_id, "yes")
    assert e.value.code == "questions"
    lines = [{"product_id": env["tea"], "qty_milli": 2000}, {"product_id": env["coffee"], "qty_milli": 1000}]
    priced = env["cam"].price(env["biz"], OWNER, ask_id, lines)
    assert priced["total_paise"] == 3500
    with pytest.raises(PosError) as e:
        env["cam"].answer(env["biz"], OWNER, ask_id, "yes", lines=lines, total_paise=3000)
    assert e.value.code == "price_changed" and e.value.extra["total_paise"] == 3500
    assert env["cam"].asks(env["biz"], OWNER)["asks"][0]["status"] == "pending"  # put back, answerable again
    stranger = env["store"].add_product(env["biz"], OWNER, {"name": "Biscuit", "unit": "pcs", "price_paise": 500})["id"]
    with pytest.raises(PosError):
        env["cam"].price(env["biz"], OWNER, ask_id, [{"product_id": stranger, "qty_milli": 1000}])
    out = env["cam"].answer(env["biz"], OWNER, ask_id, "yes", lines=lines, total_paise=3500)
    assert out["status"] == "billed"


def test_unseen_counts_and_asked_prices_never_bill_by_themselves(env):
    env["cam"].set_state(env["biz"], OWNER, True)
    loose = env["store"].add_product(env["biz"], OWNER, {"name": "Saree", "unit": "pcs", "price_paise": 90000,
                                                         "track_serials": True})["id"]
    products = [p["id"] for p in sorted(
        [{"id": env["coffee"], "n": "Coffee"}, {"id": loose, "n": "Saree"}, {"id": env["tea"], "n": "Tea"}],
        key=lambda p: p["n"])]
    no_count = {"items": [{"no": products.index(env["tea"]) + 1, "name": "tea", "count": None, "sure": True}]}
    a = _see(env, no_count, 1)["ask_id"]
    ask = [x for x in env["cam"].asks(env["biz"], OWNER)["asks"] if x["id"] == a][0]
    assert ask["questions"][0]["kind"] == "count" and ask["total_paise"] is None
    priced = {"items": [{"no": products.index(loose) + 1, "name": "saree", "count": 1, "sure": True}]}
    b = _see(env, priced, 2)["ask_id"]
    ask = [x for x in env["cam"].asks(env["biz"], OWNER)["asks"] if x["id"] == b][0]
    assert ask["open_bill"] is True
    with pytest.raises(PosError) as e:
        env["cam"].answer(env["biz"], OWNER, b, "yes")
    assert e.value.code == "open_bill"
    assert _see(env, {"items": []}, 3) == {"seen": False}


def test_no_stop_expiry_and_billed_by_hand(env):
    cam, biz = env["cam"], env["biz"]
    cam.set_state(biz, OWNER, True)
    a = _see(env, TWO_TEA, 1)["ask_id"]
    assert cam.answer(biz, CASHIER, a, "no")["status"] == "no"
    b = _see(env, TWO_TEA, 2)["ask_id"]
    env["store"].create_invoice(biz, CASHIER, {"client_txn_id": "hand-bill-0001", "pay_full_method": "cash",
                                               "lines": [{"product_id": env["tea"], "qty_milli": 2000}]})
    cam.asks(biz, OWNER)  # works out the total, then sees the hand bill
    assert all(x["id"] != b for x in cam.asks(biz, OWNER)["asks"])
    c = _see(env, TWO_TEA, 3)["ask_id"]
    env["now"][0] += timedelta(minutes=16)
    assert all(x["id"] != c for x in cam.asks(biz, OWNER)["asks"])
    d = _see(env, TWO_TEA, 4)["ask_id"]
    with pytest.raises(PosError):
        cam.answer(biz, CASHIER, d, "stop")
    assert cam.answer(biz, OWNER, d, "stop")["stopped_today"] is True
    assert _see(env, TWO_TEA, 5) == {"stopped": True}
    with env["store"]._connect() as conn:
        counts = CounterCamera.day_counts(conn, biz, "2026-12-18")
    assert counts == {"yes": 0, "no": 2, "none": 2}


def test_counter_bill_is_never_offered_where_children_or_patients_are():
    assert "counter_bill" in [p["key"] for p in ce.plan_for("general")["places"]]
    place = [p for p in ce.plan_for("general")["places"] if p["key"] == "counter_bill"][0]
    assert place["opt_in"] is True and place["default_on"] is False
    assert "counter_bill" not in [p["key"] for p in ce.plan_for("salon")["places"]]
