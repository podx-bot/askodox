"""Owner 2026-12-20 "కట్టు": when a chat search finds nothing to buy (design docs/designs/nothing-found section 8).

Covers: the closest-item names (parser, health asks never get a substitute, kept in the database, a late model is not
kept), asking nearby ASKODOX shops (who gets it -- shops that bill it, shops whose kind fits, never far / closed /
the buyer / a wild guess; subject + area only; one ask per deal; caps; pushes only in day hours; the shop's
"I can do this" still works), the Places phone for the Call button, and the EarnKaro staff-catalog platform."""
import dataclasses
import json
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.database.database import Database
from app.repositories.product_catalog_repository import ProductCatalogRepository
from app.repositories.universal_notification_repository import UniversalNotificationRepository
from app.services import nothing_found as nf
from app.services.ondc import domains
from app.services.pos_store import PosStore
from app.services.session_tokens import issue_token

IST = timezone(timedelta(hours=5, minutes=30))
DAY = datetime(2026, 12, 20, 11, 0, tzinfo=IST)
NIGHT = datetime(2026, 12, 20, 23, 0, tzinfo=IST)
BUYER = "app-phone-9100000001"


class _Box:
    pass


@pytest.fixture()
def box(tmp_path):
    path = str(tmp_path / "nf.db")
    c = _Box()
    c.settings = _Box()
    c.settings.database_path = path
    c.database = Database(path)
    c.universal_notification_repository = UniversalNotificationRepository(path)
    c.product_catalog_repository = ProductCatalogRepository(path)
    c.pos_store = PosStore(path)
    from app.services.shop_follows import SCHEMA

    with c.pos_store._connect() as conn:
        for sql in SCHEMA:
            conn.execute(sql)
    return c


def _shop(c, owner, template, lat=None, lng=None, address="Main road, Vuyyuru", status="open", items=()):
    store = c.pos_store
    biz = store.create_business(owner, {"name": f"Shop {template}", "state_code": "37", "template": template})
    bid = biz.get("id") or biz.get("business", {}).get("id")
    with store._connect() as conn:
        conn.execute("UPDATE pos_businesses SET address = ?, status = ? WHERE id = ?", (address, status, bid))
        if lat is not None:
            conn.execute("INSERT INTO shop_profiles (business_id, data, updated_at) VALUES (?, ?, ?)",
                         (bid, json.dumps({"lat": lat, "lng": lng}), "2026-12-20"))
    for name in items:
        store.add_product(bid, owner, {"name": name, "unit": "pcs", "price_paise": 1000})
    return bid


def _deal(subject, **extra):
    return {"id": extra.pop("id", 501), "user_id": BUYER, "side": "NEED", "status": "ACTIVE", "subject": subject,
            "location_text": "Vuyyuru, Andhra Pradesh", "latitude": 16.3667, "longitude": 80.8433, **extra}


# ------------------------------------------------------------------------------------------------ similar names ---
def test_names_parser_drops_junk_and_keeps_three():
    text = "1. Toor dal\n- Moong dal\n• https://x.com/dal\n12345\nToor Dal\n\"Masoor dal\"\nChana dal\n" + "x" * 50
    assert nf.parse_names(text, "toor dal") == ["Moong dal", "Masoor dal", "Chana dal"]


def test_similar_names_are_kept_and_the_model_is_asked_once(box):
    calls = []

    def write(prompt):
        calls.append(prompt)
        return "Moong dal\nMasoor dal"

    first = nf.similar_names(box, "Toor dal 1kg organic", "te", write_text=write)
    again = nf.similar_names(box, "toor dal 1kg ORGANIC", "te", write_text=write)
    assert first["names"] == ["Moong dal", "Masoor dal"] and again["names"] == first["names"]
    assert len(calls) == 1 and again.get("cached") and "Telugu" in calls[0]
    assert nf.similar_names(box, "toor dal 1kg organic", "xx", write_text=write)["names"]  # unknown lang -> en


def test_health_asks_never_get_a_substitute(box):
    for subject in ("Dolo 650 tablet", "cough syrup", "జ్వరం మందు", "बुखार की दवा", "vitamin D3"):
        out = nf.similar_names(box, subject, "en", write_text=lambda p: "Paracetamol")
        assert out["names"] == [] and out["skip"] == "health", subject


def test_a_late_or_failed_model_is_not_kept(box, monkeypatch):
    monkeypatch.setattr(nf, "MODEL_WAIT_SECONDS", 0.05)
    import time

    late = nf.similar_names(box, "blue umbrella", "en", write_text=lambda p: (time.sleep(0.3), "Raincoat")[1])
    assert late["names"] == [] and late["late"]
    assert nf.similar_names(box, "blue umbrella", "en", write_text=lambda p: "Raincoat")["names"] == ["Raincoat"]

    def boom(prompt):
        raise RuntimeError("down")

    assert nf.similar_names(box, "green umbrella", "en", write_text=boom)["names"] == []


# ------------------------------------------------------------------------------------------------- ask sellers ---
def test_strict_domain_pick_never_guesses_wide():
    assert domains.pick({"subject": "zqxw thing"}) == list(domains.WIDE)
    assert domains.pick({"subject": "zqxw thing"}, strict=True) == []
    assert nf.templates_for({"subject": "zqxw thing"}) == []
    assert "kirana" in nf.templates_for({"subject": "toor dal 5 kg"})
    assert "meat_fish" in nf.templates_for({"subject": "chicken 1 kg"})
    assert "pharmacy" in nf.templates_for({"subject": "vitamin tablets"})


def test_shops_that_bill_it_or_fit_and_are_near_get_it_others_do_not(box):
    bills = _shop(box, "app-phone-9200000001", "general", 16.37, 80.85, items=("Toor Dal 1kg",))
    fits = _shop(box, "app-phone-9200000002", "kirana", 16.40, 80.86)
    far = _shop(box, "app-phone-9200000003", "kirana", 17.70, 83.30)  # Visakhapatnam
    closed = _shop(box, "app-phone-9200000004", "kirana", 16.37, 80.84, status="closed")
    salon = _shop(box, "app-phone-9200000005", "salon", 16.37, 80.84)
    own = _shop(box, BUYER, "kirana", 16.37, 80.84)
    by_address = _shop(box, "app-phone-9200000006", "supermarket", address="Bus stand, Vuyyuru")
    targets = nf.shop_targets(box, _deal("toor dal"), BUYER)
    ids = [t["business_id"] for t in targets]
    assert ids[0] == bills, "a shop that bills it comes first"
    assert set(ids) == {bills, fits, by_address}
    for bid in (far, closed, salon, own):
        assert bid not in ids


def test_no_place_on_the_ask_means_no_shop_guessing(box):
    _shop(box, "app-phone-9200000011", "kirana", 16.37, 80.85)
    assert nf.shop_targets(box, _deal("toor dal", latitude=None, longitude=None, location_text=""), BUYER) == []


def test_ask_sends_subject_and_area_only_once_and_the_shop_can_answer(box):
    seller = "app-phone-9200000021"
    _shop(box, seller, "kirana", 16.37, 80.85)
    pushes = []
    deal = _deal("toor dal", price=900, quantity=5)
    out = nf.ask_sellers(box, deal, BUYER, notify=lambda u, **k: pushes.append((u, k)), now=DAY)
    assert out == {"sent": 1, "already": 0, "shops": 1}
    row = box.database.fetchone("SELECT * FROM universal_notifications WHERE target_user_id = ?", (seller,))
    assert row["status"] == "SENT", "SENT, so the existing 'I can do this' button is allowed"
    assert box.universal_notification_repository.was_targeted(501, seller)
    message = row["lead_message"]
    assert "toor dal" in message and "Vuyyuru" in message
    assert BUYER not in message and "9100000001" not in message and "900" not in message
    assert pushes[0][0] == seller and pushes[0][1]["event_key"] == f"order:want-501-{seller}:request"
    assert pushes[0][1]["route"] == "/updates"
    from app.services.push_service import PushService

    assert PushService.kind_of(pushes[0][1]["event_key"]) == "leads"
    again = nf.ask_sellers(box, deal, BUYER, notify=lambda u, **k: pushes.append((u, k)), now=DAY)
    assert again["sent"] == 0 and again["shops"] == 1 and again["repeat"] and len(pushes) == 1


def test_no_push_at_night_but_the_lead_is_kept(box):
    seller = "app-phone-9200000031"
    _shop(box, seller, "kirana", 16.37, 80.85)
    pushes = []
    out = nf.ask_sellers(box, _deal("toor dal", id=601), BUYER, notify=lambda u, **k: pushes.append(u), now=NIGHT)
    assert out["sent"] == 1 and pushes == []


def test_buyer_and_shop_daily_caps(box, monkeypatch):
    seller = "app-phone-9200000041"
    _shop(box, seller, "kirana", 16.37, 80.85)
    monkeypatch.setattr(nf, "SHOP_WANTS_A_DAY", 2)
    sent = [nf.ask_sellers(box, _deal("toor dal", id=700 + i), BUYER, now=DAY)["sent"] for i in range(nf.BUYER_ASKS_A_DAY)]
    assert sent == [1, 1, 0, 0, 0], "a shop gets at most its daily share"
    with pytest.raises(nf.AskError) as caught:
        nf.ask_sellers(box, _deal("toor dal", id=799), BUYER, now=DAY)
    assert caught.value.status == 429


def test_shops_already_told_by_the_search_are_counted_not_told_twice(box):
    seller = "app-phone-9200000051"
    _shop(box, seller, "kirana", 16.37, 80.85)
    repo = box.universal_notification_repository
    lead = repo.reserve_notification(801, BUYER, seller, 1, None, None, "New ASKODOX request: toor dal")
    repo.mark_sent(lead, f"in-app:801:{seller}")
    out = nf.ask_sellers(box, _deal("toor dal", id=801), BUYER, now=DAY)
    assert out == {"sent": 0, "already": 1, "shops": 1}


# --------------------------------------------------------------------------------------------------- endpoints ---
@pytest.fixture()
def api(monkeypatch, tmp_path):
    # A fresh app on its own database: the shared ``server`` container can be closed by an earlier test.
    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "api.db"))
    from app.api.app_factory import create_app

    from app.api.routes.universal_deals import router as deals_router

    app = create_app()
    app.include_router(deals_router)  # mounted in server.py, as in production
    return TestClient(app), app.state.container


def _auth(container, user):
    return {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}


def test_similar_endpoint_is_public_and_health_is_skipped(api, monkeypatch):
    client, container = api
    monkeypatch.setattr(container.universal_ai_assistant_service, "write_text",
                        lambda prompt, max_tokens=1024: "Raincoat\nPoncho", raising=False)
    subject = "umbrella " + uuid.uuid4().hex[:6]
    answer = client.post("/deals/similar", json={"subject": subject, "lang": "te"})
    assert answer.status_code == 200, answer.text
    assert answer.json()["names"] == ["Raincoat", "Poncho"]
    assert client.post("/deals/similar", json={"subject": "Crocin tablet"}).json()["skip"] == "health"


def test_ask_sellers_endpoint_only_for_the_buyers_own_active_need(api):
    client, container = api
    buyer = "app-phone-93" + str(uuid.uuid4().int)[:10]
    stranger = "app-phone-94" + str(uuid.uuid4().int)[:10]
    body = {"user_id": buyer, "raw_text": "zqxw gadget", "intent": "buy", "subject": "zqxw gadget",
            "category": "product", "quantity": None, "unit": None, "price": None,
            "location": {"label": "Vuyyuru", "latitude": 16.3667, "longitude": 80.8433, "radius_km": 5},
            "dynamic_fields": {}}
    created = client.post("/deals", json=body, headers=_auth(container, buyer))
    assert created.status_code == 200, created.text
    deal_id = created.json()["id"]
    assert client.post(f"/deals/{deal_id}/ask-sellers").status_code in (401, 403)
    assert client.post(f"/deals/{deal_id}/ask-sellers", headers=_auth(container, stranger)).status_code == 404
    mine = client.post(f"/deals/{deal_id}/ask-sellers", headers=_auth(container, buyer))
    assert mine.status_code == 200, mine.text
    assert set(mine.json()) >= {"sent", "already", "shops"}


# ------------------------------------------------------------------------------------------- phone / earnkaro ---
def test_places_phone_is_a_dialable_number():
    from app.services.google_maps_service import _phone

    assert _phone("098480 12345") == "09848012345" and _phone("+91 98480-12345") == "+919848012345"
    assert _phone("call us") == "" and _phone("") == ""


def test_earnkaro_is_a_catalog_platform():
    from app.services import affiliate_catalog as ac

    assert "earnkaro" in ac.PLATFORMS and "ekaro.in" in ac.PLATFORMS["earnkaro"]["hosts"]
