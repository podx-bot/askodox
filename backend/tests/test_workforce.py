"""Workers under an authority (owner plan 2026-11-24, steps 3-6 + owner changes 11:17 / 11:40 / 11:49)."""
from datetime import datetime, timedelta, timezone

import pytest

from app.services import workforce as wfm
from app.services.pos_delivery_jobs import PosDeliveryJobs
from app.services.pos_store import PosError, PosStore
from app.services.workforce import Workforce

OWNER = "app-phone-9400000801"
OWNER2 = "app-phone-9400000805"
LAXMI = "app-phone-9400000802"
RAJU = "app-phone-9400000803"
CUSTOMER = "app-phone-9400000804"
T0 = datetime(2026, 12, 1, 6, 30, tzinfo=timezone.utc)
GSTIN = "37AAAAA0000A1Z"


def _gstin():
    base = GSTIN
    chars = wfm._GST_CHARS
    total = 0
    for i, ch in enumerate(base):
        p = chars.index(ch) * (2 if i % 2 else 1)
        total += p // 36 + p % 36
    return base + chars[(36 - total % 36) % 36]


@pytest.fixture()
def env(tmp_path, monkeypatch):
    now = [T0]
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    pushes = []
    notify = lambda u, t, b, r, k, *rest: pushes.append((u, t, b, r, k))  # noqa: E731
    shop = store.create_business(OWNER, {"name": "Sai Travels", "state_code": "37"})["id"]
    small = store.create_business(OWNER2, {"name": "Small Tiffin", "state_code": "37"})["id"]
    monkeypatch.setattr(Workforce, "_category", lambda self, conn, biz: "transport" if biz == shop else "food")
    jobs = PosDeliveryJobs(store, notify=notify, clock=lambda: now[0])
    wf = Workforce(store, notify=notify, clock=lambda: now[0])
    return store, wf, jobs, shop, small, pushes, now


def _worker(wf, user, name, types=("delivery", "car_driver"), **extra):
    return wf.save_worker(user, {"name": name, "work_types": list(types), "town": "Vuyyuru", "adult": True, **extra})


def test_gst_and_udyam_formats():
    assert wfm.gstin_ok(_gstin())
    assert not wfm.gstin_ok(GSTIN + ("0" if _gstin()[-1] != "0" else "1"))
    assert wfm.udyam_ok("UDYAM-AP-07-0012345") and not wfm.udyam_ok("UDYAM-AP-7-12345")


def test_worker_signup_needs_18_plus_and_a_work_type(env):
    _, wf, *_ = env
    with pytest.raises(PosError) as adult:
        wf.save_worker(LAXMI, {"name": "Laxmi", "work_types": ["delivery"]})
    assert adult.value.code == "adult"
    with pytest.raises(PosError):
        wf.save_worker(LAXMI, {"name": "Laxmi", "work_types": ["astronaut"], "adult": True})
    me = _worker(wf, LAXMI, "Laxmi")["worker"]
    assert me["name"] == "Laxmi" and "phone" not in me


def test_cards_only_for_gst_udyam_never_a_phone_invite_and_join(env):
    store, wf, jobs, shop, small, pushes, _ = env
    _worker(wf, LAXMI, "Laxmi")
    _worker(wf, RAJU, "Raju", types=("cook",))
    with pytest.raises(PosError) as gate:
        wf.cards(shop, OWNER)
    assert gate.value.code == "gate"
    wf.set_authority(small, OWNER2, {})  # no GST / Udyam = a small shop
    with pytest.raises(PosError):
        wf.cards(small, OWNER2)
    wf.set_authority(shop, OWNER, {"gstin": _gstin(), "address": "Main road, Vuyyuru", "prices": {"delivery": 5000}})
    cards = wf.cards(shop, OWNER)["cards"]
    assert [c["name"] for c in cards] == ["Laxmi"], "a travels business sees delivery / driver workers, not cooks"
    assert all("phone" not in c for c in cards)
    wf.invite(shop, OWNER, LAXMI, "licence")
    assert pushes[-1][0] == LAXMI and "licence" in pushes[-1][2]
    team = wf.authority(shop, OWNER)["team"]
    assert team[0]["status"] == "invited" and "phone" not in team[0]
    wf.answer_invite(LAXMI, shop, True)
    team = wf.authority(shop, OWNER)["team"]
    assert team[0]["phone"] == "9400000802", "the phone only after the worker joined"
    assert [c["key"] for c in team[0]["suggested_checks"]] == ["licence"]
    assert any(p["id"] == LAXMI for p in jobs.people(shop, OWNER)["people"]), "joined = can get step-1 jobs too"


def test_documents_open_only_with_the_workers_code_view_only(env):
    _, wf, _, shop, _, _, now = env
    _worker(wf, LAXMI, "Laxmi")
    wf.set_authority(shop, OWNER, {"udyam": "UDYAM-AP-07-0012345", "address": "Vuyyuru"})
    wf.invite(shop, OWNER, LAXMI)
    wf.answer_invite(LAXMI, shop, True)
    doc = wf.add_doc(LAXMI, "licence", b"\xff\xd8jpeg", "image/jpeg")
    with pytest.raises(PosError):
        wf.doc_image(shop, OWNER, LAXMI, doc["id"])
    code = wf.doc_code(LAXMI, shop)["code"]
    with pytest.raises(PosError):
        wf.open_docs(shop, OWNER, LAXMI, "000000" if code != "000000" else "111111")
    opened = wf.open_docs(shop, OWNER, LAXMI, code)
    assert opened["view_only"] and opened["docs"][0]["kind"] == "licence"
    assert wf.doc_image(shop, OWNER, LAXMI, doc["id"])[0] == b"\xff\xd8jpeg"
    with pytest.raises(PosError):
        wf.open_docs(shop, OWNER, LAXMI, code)  # one time only
    now[0] = T0 + timedelta(minutes=11)
    with pytest.raises(PosError):
        wf.doc_image(shop, OWNER, LAXMI, doc["id"])


def _team(wf, jobs, shop, *workers):
    wf.set_authority(shop, OWNER, {"gstin": _gstin(), "address": "Vuyyuru", "prices": {"delivery": 5000},
                                   "assigned_money": "upi"})
    for user, name in workers:
        _worker(wf, user, name)
        wf.invite(shop, OWNER, user)
        wf.answer_invite(user, shop, True)
        jobs.set_status(user, "free")


def test_customer_order_worker_takes_it_cash_authority_told(env):
    _, wf, jobs, shop, _, pushes, _ = env
    _team(wf, jobs, shop, (LAXMI, "Laxmi"), (RAJU, "Raju"))
    options = wf.authorities_for("delivery")["options"]
    assert options[0]["name"] == "Sai Travels" and options[0]["price_paise"] == 5000 and "phone" not in options[0]
    order = wf.place(CUSTOMER, {"work_type": "delivery", "business_id": shop, "place": "Param"})
    assert order["label"].startswith("#") and "worker_phone" not in order
    assert {LAXMI, RAJU} <= {p[0] for p in pushes if "ఒప్పుకుంటారా" in p[2]}
    taken = wf.worker_answer(LAXMI, order["id"], True)
    assert taken["money_mode"] == "cash" and taken["taken_by"] == "worker", "owner 11:17: self-taken = cash"
    assert any("Laxmi #" in p[1] and p[0] == OWNER for p in pushes), "the authority is told at once"
    seen = wf.order(CUSTOMER, order["id"])
    assert seen["worker_name"] == "Laxmi" and seen["worker_phone"] == "9400000802"
    with pytest.raises(PosError):
        wf.worker_answer(RAJU, order["id"], True)
    wf.done(LAXMI, order["id"])
    wf.record_share(shop, OWNER, order["id"], 3000)
    assert wf.ack_share(LAXMI, order["id"])["share_ack"] is True


def test_refusing_while_free_is_a_minus_point_but_not_while_off(env):
    _, wf, jobs, shop, _, _, _ = env
    _team(wf, jobs, shop, (LAXMI, "Laxmi"), (RAJU, "Raju"))
    one = wf.place(CUSTOMER, {"work_type": "delivery", "business_id": shop})
    out = wf.worker_answer(RAJU, one["id"], False)
    assert out["minus_point"] is True
    jobs.set_status(LAXMI, "off")
    two = wf.place(CUSTOMER, {"work_type": "delivery", "business_id": shop})
    assert two["id"] not in [o["id"] for o in wf.worker_orders(LAXMI)["offers"]], "an OFF worker is not asked"
    assert wf.badge(RAJU)["minus_points"] == 1 and wf.badge(RAJU)["rating"] == 1
    assert wf.badge(LAXMI)["minus_points"] == 0
    assigned = wf.assign(shop, OWNER, two["id"], LAXMI)
    assert assigned["money_mode"] == "upi" and assigned["taken_by"] == "authority", "assigned = the authority's choice"


def test_home_entry_asks_once_without_police_verification(env):
    _, wf, jobs, shop, _, _, _ = env
    wf.set_authority(shop, OWNER, {"gstin": _gstin(), "address": "Vuyyuru", "agency": True})
    wf.save_worker(LAXMI, {"name": "Laxmi", "work_types": ["ayah"], "adult": True})
    wf.invite(shop, OWNER, LAXMI)
    wf.answer_invite(LAXMI, shop, True)
    jobs.set_status(LAXMI, "free")
    order = wf.place(CUSTOMER, {"work_type": "ayah", "business_id": shop})
    assert wf.worker_orders(LAXMI)["offers"] == [], "home work never reaches an unverified worker by itself"
    with pytest.raises(PosError) as ask:
        wf.assign(shop, OWNER, order["id"], LAXMI)
    assert ask.value.code == "home_entry"
    assert wf.assign(shop, OWNER, order["id"], LAXMI, "confirm_home")["status"] == "assigned"


def test_ratings_once_per_month_complaints_and_badge(env):
    store, wf, jobs, shop, _, pushes, now = env
    _team(wf, jobs, shop, (LAXMI, "Laxmi"))
    wf.save_worker(LAXMI, {"name": "Laxmi", "work_types": ["delivery"], "adult": True, "udyam": "UDYAM-AP-07-0099999",
                           "upi": "laxmi@ybl"})
    order = wf.place(CUSTOMER, {"work_type": "delivery", "business_id": shop})
    with pytest.raises(PosError):
        wf.rate(CUSTOMER, order["id"], 5)  # not done yet
    wf.worker_answer(LAXMI, order["id"], True)
    wf.done(LAXMI, order["id"])
    assert wf.rate(CUSTOMER, order["id"], 5)["counted"] is True
    with pytest.raises(PosError):
        wf.rate(CUSTOMER, order["id"], 5)
    jobs.set_status(LAXMI, "free")
    second = wf.place(CUSTOMER, {"work_type": "delivery", "business_id": shop})
    wf.worker_answer(LAXMI, second["id"], True)
    wf.done(LAXMI, second["id"])
    assert wf.rate(CUSTOMER, second["id"], 5)["counted"] is False, "same customer counts once a month"
    badge = wf.badge(LAXMI)
    assert badge["has"] is False and badge["steps"]["udyam"] and not badge["steps"]["days"]
    c = wf.complain(CUSTOMER, order["id"], "late")
    assert any(p[0] == OWNER and "ఫిర్యాదు" in p[1] for p in pushes)
    assert wf.badge(LAXMI)["open_complaints"] == 1
    wf.answer_complaint(shop, OWNER, c["id"], "sorry", True)
    assert wf.badge(LAXMI)["open_complaints"] == 0


def test_badge_after_days_jobs_rating_then_independent_orders_capped(env, monkeypatch):
    store, wf, jobs, shop, _, _, now = env
    monkeypatch.setitem(wfm.SETTINGS, "workforce.badge_days", 90)
    monkeypatch.setattr(wfm, "_setting", lambda k: {"workforce.badge_jobs": 2}.get(k, wfm.SETTINGS[k]))
    _team(wf, jobs, shop, (LAXMI, "Laxmi"))
    wf.save_worker(LAXMI, {"name": "Laxmi", "work_types": ["delivery"], "adult": True, "udyam": "UDYAM-AP-07-0099999",
                           "upi": "laxmi@ybl"})
    for i in range(2):
        o = wf.place(f"app-phone-94000009{i:02d}", {"work_type": "delivery", "business_id": shop})
        wf.worker_answer(LAXMI, o["id"], True)
        wf.done(LAXMI, o["id"])
        wf.rate(f"app-phone-94000009{i:02d}", o["id"], 5)
        jobs.set_status(LAXMI, "free")
    assert wf.badge(LAXMI)["has"] is False
    now[0] = T0 + timedelta(days=91)
    assert wf.badge(LAXMI)["has"] is True
    independent = [o for o in wf.authorities_for("delivery")["options"] if o["kind"] == "independent"]
    assert independent and "స్వతంత్రుడు" in independent[0]["label"]
    with pytest.raises(PosError) as cap:
        wf.place(CUSTOMER, {"work_type": "delivery", "worker": LAXMI, "price_paise": 250000})
    assert cap.value.code == "cap"
    own = wf.place(CUSTOMER, {"work_type": "delivery", "worker": LAXMI, "price_paise": 50000})
    wf.worker_answer(LAXMI, own["id"], True)
    assert wf.order(CUSTOMER, own["id"])["pay_upi"] == "laxmi@ybl", "a స్వతంత్రుడు is paid to his own UPI"


def test_monthly_posting_and_site_attendance(env):
    _, wf, jobs, shop, _, _, _ = env
    _team(wf, jobs, shop, (RAJU, "Raju"))
    post = wf.post(shop, OWNER, {"worker": RAJU, "site": "ABC Factory", "shift": "night", "month": "2026-12",
                                 "lat": 16.36, "lon": 80.84})
    with pytest.raises(PosError) as far:
        wf.mark_site(RAJU, post["id"], "face_live", 16.50, 80.84)
    assert far.value.code == "far"
    assert wf.mark_site(RAJU, post["id"], "face_live", 16.3601, 80.8401)["site"] == "ABC Factory"
    seen = wf.postings(shop, OWNER, "2026-12")["postings"][0]
    assert seen["name"] == "Raju" and seen["shift"] == "night" and len(seen["days_present"]) == 1


def test_work_types_come_from_the_command_center():
    rows = [{"data": {"key": "painter", "label_en": "Painter", "categories": "real_estate,services"}, "status": "ACTIVE"},
            {"data": {"key": "cook"}, "status": "DISABLED"}]
    wfm.set_source(lambda: rows, key="test-db")
    try:
        keys = [w["key"] for w in wfm.work_types()]
        assert "painter" in keys and "cook" not in keys
        assert "painter" in wfm.types_for_category("services")
    finally:
        wfm.set_source(None)


def test_moving_work_keeps_pickup_and_drop(env):
    """Owner 2026-12-10 (/hire advice): pin, drop, destination -- moving work keeps both ends."""
    from app.services.workforce import work_types

    _, wf, jobs, shop, _, _, _ = env
    _team(wf, jobs, shop, (LAXMI, "Laxmi"))
    moves = {w["key"]: bool(w.get("moves")) for w in work_types()}
    assert moves["delivery"] and moves["parcel"] and moves["car_driver"]
    assert not moves["cook"] and not moves["house_help"]
    order = wf.place(CUSTOMER, {"work_type": "delivery", "business_id": shop, "place": "Vuyyuru bus stand",
                                "drop": "Kankipadu market"})
    assert order["place"] == "Vuyyuru bus stand → Kankipadu market"
    plain = wf.place(CUSTOMER, {"work_type": "delivery", "business_id": shop, "place": "Param"})
    assert plain["place"] == "Param"


# ---- the place on the map (owner 2026-12-27)
HOUSE = {"lat": 16.361234, "lng": 80.841234}
RAJU_HOME = {"lat": 16.402345, "lon": 80.882345}


def _numbers(value):
    """Every number and text in an answer, whatever its key is called."""
    if isinstance(value, dict):
        return [x for v in value.values() for x in _numbers(v)]
    if isinstance(value, (list, tuple)):
        return [x for v in value for x in _numbers(v)]
    return [value]


def _tells(answer, *point):
    return any((isinstance(x, float) and abs(x - p) < 0.005) or (isinstance(x, str) and f"{p:.3f}" in x)
               for x in _numbers(answer) for p in point)


def test_the_exact_place_of_the_work_only_for_who_goes_there(env):
    store, wf, jobs, shop, _, pushes, _ = env
    _team(wf, jobs, shop, (LAXMI, "Laxmi"), (RAJU, "Raju"))
    _worker(wf, RAJU, "Raju", **RAJU_HOME)
    house = (HOUSE["lat"], HOUSE["lng"])
    order = wf.place(CUSTOMER, {"work_type": "delivery", "business_id": shop, "place": "4-12, Temple Street", **HOUSE,
                                "drop": "Market", "drop_lat": 16.43, "drop_lng": 80.99})
    assert (order["lat"], order["lng"], order["drop_lat"], order["drop_lng"]) == (*house, 16.43, 80.99), "the customer's own"

    offer = wf.worker_orders(RAJU)["offers"][0]
    assert offer["place"].startswith("4-12, Temple Street") and offer["km_away"] == 6
    assert not _tells(offer, *house) and "lat" not in offer and "drop_lat" not in offer
    assert wf.worker_orders(LAXMI)["offers"][0]["km_away"] is None, "Laxmi showed no place of her own"
    assert "lat" not in wf.order(RAJU, order["id"])
    # Raju is a member of the shop as its delivery person: that opens the shop's list, not the customer's house.
    assert "lat" not in wf.authority_orders(shop, RAJU)["orders"][0]
    assert wf.authority_orders(shop, OWNER)["orders"][0]["lat"] == HOUSE["lat"], "whoever sends the worker"

    taken = wf.worker_answer(LAXMI, order["id"], True)
    assert (taken["lat"], taken["lng"]) == house and wf.worker_orders(LAXMI)["mine"][0]["drop_lng"] == 80.99
    assert "lat" not in wf.order(RAJU, order["id"]), "asked, but somebody else goes"
    assert not _tells(pushes, *house)

    wf.done(LAXMI, order["id"])
    assert "lat" not in wf.worker_orders(LAXMI)["mine"][0], "the work is over"
    with store._connect() as conn:
        row = conn.execute("SELECT lat, lng, drop_lat, drop_lng, place FROM wf_orders WHERE id = ?", (order["id"],)).fetchone()
    assert tuple(row)[:4] == (None, None, None, None) and row["place"]


def test_a_place_without_a_name_does_not_tell_the_point_in_words(env):
    """The map writes the coordinates when it finds no name; an offer must not say them."""
    _, wf, jobs, shop, _, pushes, _ = env
    _team(wf, jobs, shop, (LAXMI, "Laxmi"))
    order = wf.place(CUSTOMER, {"work_type": "delivery", "business_id": shop, "place": "16.36123, 80.84123, near Bus stand", **HOUSE})
    offer = wf.worker_orders(LAXMI)["offers"][0]
    assert offer["place"].endswith("near Bus stand") and not _tells([offer, pushes], HOUSE["lat"], HOUSE["lng"])
    assert "16.36123" in wf.order(CUSTOMER, order["id"])["place"]
    assert "16.36123" in wf.worker_answer(LAXMI, order["id"], True)["place"], "the one who goes reads all of it"


def test_orders_without_a_place_and_from_before_still_open(env, tmp_path):
    _, wf, jobs, shop, _, _, now = env
    _team(wf, jobs, shop, (LAXMI, "Laxmi"))
    for bad in ({}, {"lat": 0, "lng": 0}, {"lat": 16.36}, {"lat": 95, "lng": 80.8}, {"lat": float("nan"), "lng": 80.8}):
        order = wf.place(CUSTOMER, {"work_type": "delivery", "business_id": shop, "place": "Param", **bad})
        assert order["place"] == "Param" and "lat" not in order, bad
    assert wf.worker_orders(LAXMI)["offers"][0]["km_away"] is None

    old = PosStore(str(tmp_path / "old.db"), clock=lambda: now[0])
    with old._connect() as conn:  # a database made before the map
        for statement in wfm.SCHEMA:
            conn.execute(statement)
        conn.execute("INSERT INTO wf_orders (id, business_id, order_no, customer_user, work_type, place, status, worker_user,"
                     " created_at, updated_at) VALUES ('o1', 'b1', 7, ?, 'cook', 'My house', 'taken', ?, 'x', 'x')", (CUSTOMER, LAXMI))
    for _ in range(2):  # twice: the columns are added once
        later = Workforce(old, clock=lambda: now[0])
    assert later.my_orders(CUSTOMER)["orders"][0]["place"] == "My house"
    assert "lat" not in later.worker_orders(LAXMI)["mine"][0]


def test_a_workers_own_place_is_never_told_to_anybody_else(env, monkeypatch):
    _, wf, jobs, shop, _, _, _ = env
    wf.set_authority(shop, OWNER, {"gstin": _gstin(), "address": "Vuyyuru", "lat": 16.42, "lon": 80.80})
    _worker(wf, RAJU, "Raju", udyam="UDYAM-AP-07-0099999", upi="raju@ybl", **RAJU_HOME)
    home = tuple(RAJU_HOME.values())
    mine = wf.me(RAJU)["worker"]
    assert (mine["lat"], mine["lon"]) == home, "he sees his own"

    real_badge = wf._badge
    monkeypatch.setattr(wf, "_badge", lambda conn, user: {**real_badge(conn, user), "has": True})
    seen = [wf.cards(shop, OWNER), wf.authorities_for("delivery", 16.36, 80.84)]
    wf.invite(shop, OWNER, RAJU)
    wf.answer_invite(RAJU, shop, True)
    jobs.set_status(RAJU, "free")
    order = wf.place(CUSTOMER, {"work_type": "delivery", "business_id": shop, "place": "Param", **HOUSE})
    wf.worker_answer(RAJU, order["id"], True)
    seen += [wf.authority(shop, OWNER), wf.order(CUSTOMER, order["id"]), wf.my_orders(CUSTOMER), wf.authority_orders(shop, OWNER)]
    assert not any(_tells(answer, *home) for answer in seen)
    assert seen[0]["cards"][0]["km_away"] == 9


def test_asking_from_many_places_does_not_find_a_workers_home(env, monkeypatch):
    """Three exact distances give a home away. Two neighbours half a street apart must look the same from everywhere."""
    _, wf, _, shop, _, _, _ = env
    monkeypatch.setattr(wf, "_badge", lambda conn, user: {"has": True})
    _worker(wf, RAJU, "Raju", lat=16.4021, lon=80.8821)
    _worker(wf, LAXMI, "Laxmi", lat=16.3979, lon=80.8779)
    asked = [(16.36 + i * 0.0007, 80.84 + i * 0.0011) for i in range(40)]
    for lat, lon in asked:
        near = {o["name"]: o["km_away"] for o in wf.authorities_for("delivery", lat, lon)["options"]}
        assert near["Raju"] == near["Laxmi"] and isinstance(near["Raju"], int) and near["Raju"] >= 1
        # The other way round: a business that moves its own place about.
        wf.set_authority(shop, OWNER, {"gstin": _gstin(), "address": "Vuyyuru", "lat": lat, "lon": lon})
        cards = {c["name"]: c["km_away"] for c in wf.cards(shop, OWNER)["cards"]}
        assert cards["Raju"] == cards["Laxmi"] == near["Raju"]


def test_an_older_app_keeps_the_place_and_a_taken_away_pin_goes(env):
    _, wf, *_ = env
    _worker(wf, RAJU, "Raju", **RAJU_HOME)
    assert _worker(wf, RAJU, "Raju", km=20)["worker"]["lat"] == RAJU_HOME["lat"], "same town, the app sent no place"
    moved = wf.save_worker(RAJU, {"name": "Raju", "work_types": ["delivery"], "town": "Guntur", "adult": True})["worker"]
    assert moved["lat"] is None, "another town: the old place is wrong"
    _worker(wf, RAJU, "Raju", **RAJU_HOME)
    assert _worker(wf, RAJU, "Raju", lat=None, lon=None)["worker"]["lat"] is None
    assert _worker(wf, RAJU, "Raju", lat=0, lon=0)["worker"]["lat"] is None


def test_the_nearest_business_comes_first_from_the_shops_own_pin(env, monkeypatch):
    store, wf, jobs, shop, small, _, _ = env
    from app.services.shop_follows import ShopFollows

    monkeypatch.setattr(Workforce, "_category", lambda self, conn, biz: "transport")
    _team(wf, jobs, shop, (LAXMI, "Laxmi"))
    wf.set_authority(small, OWNER2, {"gstin": _gstin(), "address": "Gudivada"})
    _worker(wf, RAJU, "Raju")
    wf.invite(small, OWNER2, RAJU)
    wf.answer_invite(RAJU, small, True)
    pins = {shop: {"lat": "16.50", "lng": "80.84"}, small: {"lat": "16.37", "lng": "80.84"}}
    monkeypatch.setattr(ShopFollows, "_fields", staticmethod(lambda conn, biz: pins.get(biz, {})))
    near = wf.authorities_for("delivery", HOUSE["lat"], HOUSE["lng"])["options"]
    assert [o["business_id"] for o in near] == [small, shop] and near[0]["km_away"] == 1.0
    assert [o["km_away"] for o in wf.authorities_for("delivery")["options"]] == [None, None], "no place told, no distance"


def test_a_deleted_account_takes_its_places_along(env, tmp_path):
    """Through the real "Delete account", not erase_in alone: nothing called it once, and the shop still saw the house."""
    from app.api.routes.account_privacy import erase_account

    store, wf, jobs, shop, _, _, _ = env
    db, neighbour = str(tmp_path / "pos.db"), "app-phone-9400000806"
    _team(wf, jobs, shop, (LAXMI, "Laxmi"))
    _worker(wf, LAXMI, "Laxmi", **RAJU_HOME)
    _worker(wf, RAJU, "Raju", **RAJU_HOME)
    for who in (LAXMI, RAJU):
        wf.add_doc(who, "licence", b"\xff\xd8jpeg", "image/jpeg")
    posting = wf.post(shop, OWNER, {"worker": LAXMI, "site": "Apartment gate"})
    wf.mark_site(LAXMI, posting["id"], "face_live", *RAJU_HOME.values())
    work = {"work_type": "delivery", "business_id": shop, "place": "4-12, Temple Street", **HOUSE,
            "drop_lat": 16.43, "drop_lng": 80.99}
    going = wf.place(CUSTOMER, work)["id"]
    wf.worker_answer(LAXMI, going, True)
    waiting = wf.place(CUSTOMER, work)["id"]
    others = wf.place(neighbour, work)["id"]

    erase_account(db, CUSTOMER)
    seen = {o["id"]: o for o in wf.authority_orders(shop, OWNER)["orders"]}
    assert waiting not in seen, "nobody waits for this work any more"
    assert seen[going]["place"] == "" and not {"lat", "lng", "drop_lat", "drop_lng"} & set(seen[going])
    assert seen[others]["place"] == work["place"] and seen[others]["lat"] == HOUSE["lat"], "a neighbour's order stays"

    erase_account(db, LAXMI)
    assert wf.authority(shop, OWNER)["team"] == [] and wf.me(LAXMI)["worker"] is None
    assert [c["name"] for c in wf.cards(shop, OWNER)["cards"]] == ["Raju"], "a deleted worker is offered to nobody"
    with store._connect() as conn:
        assert [r["user_id"] for r in conn.execute("SELECT user_id FROM wf_docs")] == [RAJU]
        assert [tuple(r) for r in conn.execute("SELECT lat, lon FROM wf_post_attendance")] == [(None, None)]
    assert wf.postings(shop, OWNER)["postings"][0]["days_present"], "the agency keeps the days"


def test_the_places_through_the_app_routes(monkeypatch):
    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "pos_store", None, raising=False)
    client = TestClient(app)
    auth = lambda user: {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}  # noqa: E731
    card = {"name": "Raju", "work_types": ["delivery"], "town": "Vuyyuru", "adult": True}
    saved = lambda **more: client.put("/api/me/work", json={**card, **more}, headers=auth(RAJU)).json()["worker"]["lat"]  # noqa: E731
    assert saved(**RAJU_HOME) == RAJU_HOME["lat"] and saved() == RAJU_HOME["lat"] and saved(lat=None, lon=None) is None

    shop = client.post("/api/pos/businesses", headers=auth(OWNER), json={"name": "Sai Travels", "state_code": "37"}).json()["id"]
    assert client.put(f"/api/pos/businesses/{shop}/workforce", headers=auth(OWNER),
                      json={"gstin": _gstin(), "address": "Vuyyuru"}).status_code == 200
    client.get(f"/api/pos/businesses/{shop}/delivery-jobs", headers=auth(OWNER))  # the order numbers' table is made there
    order = {"work_type": "delivery", "business_id": shop, "place": "4-12, Temple Street"}
    placed = client.post("/api/hire/orders", json={**order, **HOUSE}, headers=auth(CUSTOMER)).json()
    assert placed["lng"] == HOUSE["lng"]
    assert "lat" not in client.post("/api/hire/orders", json=order, headers=auth(CUSTOMER)).json(), "an older app"
    assert client.get("/api/hire/options?work_type=delivery&lat=16.361&lon=80.841", headers=auth(CUSTOMER)).status_code == 200


def test_nobody_waits_for_a_person_whose_account_is_gone(env, tmp_path):
    from app.api.routes.account_privacy import erase_account

    store, wf, jobs, shop, _, _, _ = env
    db, told = str(tmp_path / "pos.db"), []
    _team(wf, jobs, shop, (LAXMI, "Laxmi"), (RAJU, "Raju"))
    work = {"work_type": "delivery", "business_id": shop, "place": "4-12, Temple Street"}
    first = wf.place(CUSTOMER, work)["id"]
    wf.worker_answer(LAXMI, first, True)

    erase_account(db, LAXMI, lambda *notice: told.append(notice))
    seen = wf.my_orders(CUSTOMER)["orders"][0]
    assert (seen["status"], seen["taken_by"]) == ("open", "")
    assert {n[0] for n in told} == {OWNER, CUSTOMER}
    assert wf.assign(shop, OWNER, first, RAJU)["status"] == "assigned", "the shop can send somebody else"

    told.clear()
    erase_account(db, CUSTOMER, lambda *notice: told.append(notice))
    assert [n[0] for n in told] == [RAJU], "he must not go to a house nobody waits in"
    assert wf.worker_orders(RAJU)["mine"] == []
