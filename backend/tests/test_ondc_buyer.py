"""Owner 2026-12-19 "ONDC పని మొదలుపెట్టు": ASKODOX as an ONDC buyer app (design docs/designs/ondc-buyer/, section 8).

Covers: signatures on exact bytes, the one-yes rule (price seen = price confirmed, address leaves only after the yes),
never a second confirm, a seller that never confirms (checking -> cancel 999), callbacks that are not ours, mock never
reachable from outside, every retail domain, and the chat result section placed right after our own sellers."""
import json
import time

import pytest

from app.services.ondc import catalog as cat
from app.services.ondc import crypto, domains, mock as mock_mod
from app.services.ondc.buyer import OndcBuyer, OndcError, parse_quote
from app.services.ondc.config import MOCK_SUBSCRIBER, OndcConfig, may_see

USER, OTHER = "app-phone-9876500111", "app-phone-9876500112"
ADDRESS = {"name": "Ravi", "phone": "98765 00111", "building": "4-244", "locality": "Main road", "city": "Vuyyuru",
           "state": "Andhra Pradesh", "area_code": "521165", "gps": "16.3667,80.8433"}


@pytest.fixture()
def buyer(tmp_path, monkeypatch):
    monkeypatch.setenv("ASKODOX_ONDC_MODE", "mock")
    pushes = []
    b = OndcBuyer(str(tmp_path / "ondc.db"), notify=lambda *a: pushes.append(a))
    b.pushes = pushes
    return b


def _search(b, subject="atta", user=USER):
    return b.search(user, subject=subject, demand={}, lat=16.3667, lng=80.8433, area_code="521165", wait_ms=1500)


def _quote(b, item, qty=2, user=USER):
    row = b.chat_row(item)["ondc"]
    return b.quote(user, search_id=row["search_id"], bpp_id=row["bpp_id"], provider_id=row["provider_id"],
                   location_id=row["location_id"], lines=[{"item_id": row["item_id"], "qty": qty}])


# ------------------------------------------------------------------------------------------------- crypto ---
def test_signature_is_on_the_exact_bytes():
    private, public = crypto.new_signing_pair()
    body = b'{"context":{"action":"on_search"}}'
    header = crypto.auth_header(body, subscriber_id="seller.example.com", ukid="k1", private_b64=private)
    assert crypto.verify(header, body, public)["subscriber_id"] == "seller.example.com"
    with pytest.raises(crypto.SignatureError):  # one byte changed (a re-serialised body) = refused
        crypto.verify(header, body.replace(b":{", b": {"), public)
    with pytest.raises(crypto.SignatureError):  # out of its created / expires window
        crypto.verify(header, body, public, now=int(time.time()) + 3600)
    other_private, other_public = crypto.new_signing_pair()
    with pytest.raises(crypto.SignatureError):
        crypto.verify(header, body, other_public)


def test_registry_challenge_round_trip():
    ours_private, ours_public = crypto.new_encryption_pair()
    registry_private, registry_public = crypto.new_encryption_pair()
    challenge = crypto.encrypt_challenge("askodox-ok", sender_private_b64=registry_private,
                                         receiver_public_b64=ours_public)
    assert crypto.decrypt_challenge(challenge, our_private_b64=ours_private,
                                    ondc_public_b64=registry_public) == "askodox-ok"
    html = crypto.site_verification_html("req-1", crypto.new_signing_pair()[0])
    assert "ondc-site-verification" in html


# ------------------------------------------------------------------------------------------------ domains ---
@pytest.mark.parametrize("subject,code", [("2 kg atta", "ONDC:RET10"), ("boAt earphones", "ONDC:RET14"),
                                          ("pressure cooker 3 litre", "ONDC:RET16"), ("cotton saree", "ONDC:RET12"),
                                          ("claw hammer", "ONDC:RET1B"), ("tomato seeds", "ONDC:RET18")])
def test_every_retail_domain_is_reachable(subject, code):
    assert domains.pick({"subject": subject})[0] == code


def test_brain_category_wins_and_unknown_asks_search_wide():
    assert domains.pick({"subject": "gift for amma", "constraints": {"category_detected": "saree"}})[0] == "ONDC:RET12"
    assert domains.pick({"subject": "something new"}) == list(domains.WIDE)


# ------------------------------------------------------------------------------------------------ catalog ---
def test_only_items_a_buyer_can_finish_today():
    shop = dict(mock_mod.SHOPS[0])
    net = mock_mod.MockNetwork.__new__(mock_mod.MockNetwork)
    items = [net._item(shop, row) for row in shop["items"]]
    items[0]["quantity"]["available"]["count"] = "0"  # out of stock
    items[1]["tags"] = [{"code": "custom_group", "list": [{"code": "id", "value": "CG1"}]}]  # needs a choice
    items[2]["time"] = {"label": "disable"}
    body = {"context": {"bpp_id": "s.example.com", "bpp_uri": "https://s.example.com/ondc", "domain": "ONDC:RET10"},
            "message": {"catalog": {"bpp/providers": [{"id": "P1", "descriptor": {"name": "Shop"},
                                                       "locations": [{"id": "L1", "gps": "16.37,80.85"}],
                                                       "items": items}]}}}
    shown, not_shown = cat.parse(body, buyer_gps=(16.3667, 80.8433))
    assert not_shown == {"out_of_stock": 1, "needs_choice": 1, "disabled": 1, "pay_first": 1}
    assert {i["item_id"] for i in shown} == {"oil1", "dal1"}
    assert all(i["km"] is not None and i["price_paise"] > 0 for i in shown)


# ------------------------------------------------------------------------------------------------ the flow ---
def test_search_quote_one_yes_status_cancel(buyer):
    found = _search(buyer)
    assert found["status"] == "ok" and found["not_shown"].get("pay_first", 0) >= 1
    row = buyer.chat_row(found["items"][0])
    assert row["origin"] == "ondc" and row["open_strategy"] == "ondc_cart" and row["destination_url"] == ""
    assert row["test"] is True and row["subtitle"].startswith("పరీక్ష")  # a mock shop always says "test"
    quote = _quote(buyer, found["items"][0])
    assert quote["state"] == "quoted" and quote["quote"]["total_paise"] > 0 and quote["pay"] == "on_delivery"
    assert buyer._order_row(quote["id"])["address"] == ""  # nothing about the buyer left before the yes
    with pytest.raises(OndcError) as err:  # someone else's order does not exist for them
        buyer.confirm(OTHER, quote["id"], quote_hash=quote["quote_hash"], client_txn_id="t-000001", address=ADDRESS)
    assert err.value.code == "not_found"
    with pytest.raises(OndcError) as err:  # a yes to an old price is never sent
        buyer.confirm(USER, quote["id"], quote_hash="0" * 16, client_txn_id="t-000001", address=ADDRESS)
    assert err.value.code == "changed"
    placed = buyer.confirm(USER, quote["id"], quote_hash=quote["quote_hash"], client_txn_id="t-000001",
                           address=ADDRESS)
    assert placed["state"] == "accepted"
    confirms = lambda: sum(1 for r in buyer._conn().execute(  # noqa: E731
        "SELECT action FROM ondc_messages WHERE action = 'confirm'"))
    again = buyer.confirm(USER, quote["id"], quote_hash=quote["quote_hash"], client_txn_id="t-000001",
                          address=ADDRESS)
    assert again["state"] == "accepted" and confirms() == 1  # a retry never sends a second confirm
    assert buyer.status(USER, quote["id"])["seller_state"] == "Packed"
    assert buyer.cancel(USER, quote["id"], "010")["state"] == "cancelled"
    assert [o["id"] for o in buyer.orders(USER)] == [quote["id"]] and buyer.orders(OTHER) == []
    assert buyer.pushes  # the buyer heard about the seller's news


def test_changed_total_asks_again(buyer, monkeypatch):
    found = _search(buyer, "earphones")
    quote = _quote(buyer, found["items"][0], qty=1)
    monkeypatch.setattr(mock_mod, "DELIVERY_PAISE", 6000)  # the seller's init price differs from the quote
    with pytest.raises(OndcError) as err:
        buyer.confirm(USER, quote["id"], quote_hash=quote["quote_hash"], client_txn_id="t-000002", address=ADDRESS)
    assert err.value.code == "changed"
    new = err.value.extra["order"]
    assert new["quote"]["total_paise"] == quote["quote"]["total_paise"] + 3000 and new["state"] == "quoted"
    assert sum(1 for _ in buyer._conn().execute("SELECT 1 FROM ondc_messages WHERE action = 'confirm'")) == 0
    placed = buyer.confirm(USER, quote["id"], quote_hash=new["quote_hash"], client_txn_id="t-000003",
                           address=ADDRESS)
    assert placed["state"] == "accepted"


def test_seller_never_confirms_then_cancel_999(buyer, monkeypatch):
    import app.services.ondc.buyer as mod

    found = _search(buyer, "cooker")
    quote = _quote(buyer, found["items"][0], qty=1)
    monkeypatch.setattr(mod, "CONFIRM_WAIT", 0.3)
    monkeypatch.setattr(mock_mod.MockNetwork, "_confirm", lambda self, body: (None, None))
    view = buyer.confirm(USER, quote["id"], quote_hash=quote["quote_hash"], client_txn_id="t-000004",
                         address=ADDRESS)
    assert view["state"] == "checking"  # never "failed" while the seller may still answer
    later = time.time() + 600
    buyer.clock = lambda: later
    assert buyer.tick()["given_up"] == 1
    assert buyer.view(quote["id"])["state"] == "not_placed"
    cancels = [r["action"] for r in buyer._conn().execute("SELECT action FROM ondc_messages WHERE action='cancel'")]
    assert cancels == ["cancel"]


def test_one_order_is_one_shop_and_prices_come_from_our_copy(buyer):
    found = _search(buyer, "atta")
    row = buyer.chat_row(found["items"][0])["ondc"]
    with pytest.raises(OndcError) as err:
        buyer.quote(USER, search_id=row["search_id"], bpp_id=row["bpp_id"], provider_id=row["provider_id"],
                    location_id="L-OTHER", lines=[{"item_id": row["item_id"], "qty": 1}])
    assert err.value.code == "one_shop"
    with pytest.raises(OndcError) as err:  # another person's search is not theirs to order from
        buyer.quote(OTHER, search_id=row["search_id"], bpp_id=row["bpp_id"], provider_id=row["provider_id"],
                    location_id=row["location_id"], lines=[{"item_id": row["item_id"], "qty": 1}])
    assert err.value.code == "gone"


# ----------------------------------------------------------------------------------------------- callbacks ---
def test_callbacks_that_are_not_ours_are_refused(buyer):
    _search(buyer)
    net = buyer._mock()
    body = {"context": {"action": "on_confirm", "bap_id": buyer.cfg().subscriber_id, "bpp_id": MOCK_SUBSCRIBER,
                        "transaction_id": "nope", "message_id": "nope"}, "message": {}}
    raw = json.dumps(body).encode()
    header = crypto.auth_header(raw, subscriber_id=MOCK_SUBSCRIBER, ukid="k", private_b64=net.private)
    assert buyer.handle_callback("on_confirm", raw, header)[0] == 401  # mock is never reachable from outside
    assert buyer.handle_callback("on_confirm", raw, header, internal=True)[0] == 400  # unknown transaction
    forged_private, _ = crypto.new_signing_pair()
    header = crypto.auth_header(raw, subscriber_id=MOCK_SUBSCRIBER, ukid="k", private_b64=forged_private)
    assert buyer.handle_callback("on_confirm", raw, header, internal=True)[0] == 401  # bad signature


def test_real_mode_needs_a_registry_key(tmp_path, monkeypatch):
    monkeypatch.setenv("ASKODOX_ONDC_MODE", "preprod")
    monkeypatch.setenv("ASKODOX_ONDC_SUBSCRIBER_ID", "ondc.askodox.com")
    seller_private, seller_public = crypto.new_signing_pair()
    keys = {("seller.example.com", "k9"): seller_public}
    b = OndcBuyer(str(tmp_path / "o.db"), lookup=lambda s, u, d: keys.get((s, u), ""))
    body = {"context": {"action": "on_search", "bap_id": "ondc.askodox.com", "bpp_id": "seller.example.com",
                        "transaction_id": "t", "message_id": "m"}, "message": {}}
    raw = json.dumps(body).encode()
    good = crypto.auth_header(raw, subscriber_id="seller.example.com", ukid="k9", private_b64=seller_private)
    assert b.handle_callback("on_search", raw, good)[0] == 400  # signed fine, but not one of OUR searches
    unknown = crypto.auth_header(raw, subscriber_id="seller.example.com", ukid="zz", private_b64=seller_private)
    assert b.handle_callback("on_search", raw, unknown)[0] == 401
    mock_signed = crypto.auth_header(raw, subscriber_id=MOCK_SUBSCRIBER, ukid="k9", private_b64=seller_private)
    assert b.handle_callback("on_search", raw, mock_signed)[0] == 401


def test_who_may_see():
    staff = dict(signed_in=True, staff_or_tester=True)
    person = dict(signed_in=True, staff_or_tester=False)
    assert not may_see(OndcConfig(mode="off"), **staff)
    assert may_see(OndcConfig(mode="mock"), **staff)
    assert not may_see(OndcConfig(mode="mock", audience="everyone"), **person)  # mock is never for real buyers
    assert not may_see(OndcConfig(mode="prod", audience="everyone"), **person)  # until the complaints flow exists
    assert not may_see(OndcConfig(mode="mock"), signed_in=False, staff_or_tester=True)


def test_quote_parser_reads_paise():
    order = {"quote": {"price": {"value": "424.50"}, "ttl": "PT15M",
                       "breakup": [{"title": "Atta", "@ondc/org/title_type": "item", "price": {"value": "340"}},
                                   {"title": "Delivery", "@ondc/org/title_type": "delivery",
                                    "price": {"value": "84.50"}}]},
             "fulfillments": [{"@ondc/org/TAT": "PT60M"}]}
    quote = parse_quote(order)
    assert quote["total_paise"] == 42450 and [x["paise"] for x in quote["lines"]] == [34000, 8450]


# ------------------------------------------------------------------------------------------ chat sections ---
def test_ondc_section_comes_right_after_our_own_sellers():
    from app.services import result_orchestrator as ro

    assert ro.section_of({"origin": "ondc", "match_source": "ondc", "segment": "ondc"}) == "ondc"
    assert ro.DEFAULT_ORDER[:2] == ("local", "ondc")
    assert "ondc" in ro.GROUP_TO_SECTIONS["local"]


def test_discovery_start_rules(monkeypatch):
    from app.services.ondc import discover

    monkeypatch.setenv("ASKODOX_ONDC_MODE", "mock")
    need = {"subject": "atta", "side": "NEED", "latitude": 16.3, "longitude": 80.8, "constraints": {}}
    assert discover.start(None, need, {}, user_id="", service_need=False) == (None, "off")
    assert discover.start(None, need, {"results.ondc": False}, user_id=USER, service_need=False) == (None, "disabled")
    assert discover.start(None, {**need, "side": "OFFER"}, {}, user_id=USER, service_need=False)[1] == "not_applicable"
    assert discover.start(None, need, {}, user_id=USER, service_need=True)[1] == "not_applicable"
    no_point = {**need, "latitude": None}
    assert discover.start(None, no_point, {}, user_id=USER, service_need=False)[1] == "needs_location"
    monkeypatch.setenv("ASKODOX_ONDC_MODE", "off")
    assert discover.start(None, need, {}, user_id=USER, service_need=False) == (None, "off")


def test_protocol_routes(tmp_path, monkeypatch):
    from types import SimpleNamespace

    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    from app.api.routes import ondc as routes

    app = FastAPI()
    app.include_router(routes.protocol_router)
    app.state.container = SimpleNamespace(settings=SimpleNamespace(database_path=str(tmp_path / "r.db"),
                                                                   secrets_key="", secrets_key_previous=""))
    client = TestClient(app)
    monkeypatch.setenv("ASKODOX_ONDC_MODE", "off")
    assert client.post("/ondc/on_search", content=b"{}").status_code == 404  # off = nothing is open
    monkeypatch.setenv("ASKODOX_ONDC_MODE", "mock")
    answer = client.post("/ondc/on_search", content=b"{}", headers={"Authorization": "x"})
    assert answer.status_code == 401 and answer.json()["message"]["ack"]["status"] == "NACK"
    big = client.post("/ondc/on_search", content=b"x", headers={"content-length": str(routes.MAX_CALLBACK_BYTES + 1)})
    assert big.status_code == 413
    assert client.get("/ondc-site-verification.html").status_code == 404  # only in a real mode with a request id
    assert client.post("/ondc/on_subscribe", json={"subscriber_id": "x", "challenge": "y"}).status_code == 404
