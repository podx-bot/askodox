"""Full audit 2026-12-28: who in a shop may see and do what. A member of the staff reads and does what his work and the owner's ticks
(pos_members.tools) give him, and no more; nobody reaches into another shop. Each test failed before its repair."""
from __future__ import annotations

import json
import re
import uuid
from datetime import datetime, timedelta, timezone

import pytest

from app.services import pos_hub
from app.services.pos_agents import PosAgents
from app.services.pos_bills import PosBills
from app.services.pos_delivery_jobs import PosDeliveryJobs
from app.services.pos_frontdesk import PosFrontDesk
from app.services.pos_payment_alerts import PosPaymentAlerts
from app.services.pos_quick_bill import PosQuickBill
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore
from app.services.pos_table_watch import PosTableWatch

OWNER = "app-phone-9100000001"
NOW = datetime(2026, 12, 1, 6, 0, tzinfo=timezone.utc)


def who(tail: int) -> str:
    return f"app-phone-91000000{tail:02d}"


class Shop:
    """One shop, a customer who owes money, and staff added with ``staff``."""

    def __init__(self, path: str) -> None:
        self.now = NOW
        self.store = PosStore(path, clock=lambda: self.now)
        self.bills = PosBills(self.store, clock=lambda: self.now)
        self.desk = PosFrontDesk(self.store, PosRestaurant(self.store), bills=self.bills)
        self.biz = self.store.create_business(OWNER, {"name": "Test Hotel", "template": "restaurant", "invoice_prefix": "TH", "state_code": "37",
                                                      "registration_type": "unregistered"})["id"]
        self.item = self.store.add_product(self.biz, OWNER, {"name": "Tea", "unit": "pcs", "price_paise": 6000})["id"]
        self.ravi = self.store.add_customer(self.biz, OWNER, {"name": "ZALPHA Ravi", "phone": "9444455555", "address": "Blue house"})["id"]
        self.bill = self.sell(OWNER, customer=self.ravi)["id"]
        self.next = 10

    def sell(self, user: str, price: int | None = None, customer: str = "") -> dict:
        line = {"product_id": self.item, "qty_milli": 1000, **({"unit_price_paise": price} if price is not None else {})}
        return self.store.create_invoice(self.biz, user, {"client_txn_id": uuid.uuid4().hex, "lines": [line], "customer_id": customer,
                                                          **({} if customer else {"pay_full_method": "cash"})})

    def staff(self, role: str, *ticks: str, all_of_role: bool = False) -> str:
        self.next += 1
        self.store.set_member(self.biz, OWNER, who(self.next)[-10:], role, tools=None if all_of_role else list(ticks))
        with self.store._connect() as conn:
            assert self.store.role_of(conn, self.biz, who(self.next)) == role  # signed in once
        return who(self.next)

    def tick(self, user: str, role: str, *ticks: str) -> None:
        self.store.set_member(self.biz, OWNER, user[-10:], role, tools=list(ticks))


@pytest.fixture()
def shop(tmp_path):
    return Shop(str(tmp_path / "pos.db"))


def refused(fn, *args, status: int = 403, code: str = "permission", **kw) -> PosError:
    with pytest.raises(PosError) as error:
        fn(*args, **kw)
    assert (error.value.status, error.value.code) == (status, code), error.value.message
    return error.value


def reads(shop: Shop) -> dict:
    s = shop.store
    return {"customers": lambda u: s.customers(shop.biz, u), "customer": lambda u: s.customer(shop.biz, u, shop.ravi),
            "customer rates": lambda u: s.customer_prices(shop.biz, u, shop.ravi), "account": lambda u: s.statement(shop.biz, u, shop.ravi, "2026-12"),
            "dues": lambda u: shop.bills.due_bills(shop.biz, u), "bill": lambda u: s.invoice(shop.biz, u, shop.bill),
            "bill list": lambda u: s.invoices(shop.biz, u), "bill history": lambda u: shop.bills.history(shop.biz, u),
            "speed of the bills": lambda u: s.bill_speed(shop.biz, u), "day": lambda u: s.day_summary(shop.biz, u, "2026-12-01")}


# ------------------------------------------------------------------------------- the shop's people and money (SA2)
@pytest.mark.parametrize("role,ticks", [("delivery", ("payalerts",)), ("delivery", ("payalerts", "desk")), ("waiter", ("payalerts", "tables")),
                                        ("kitchen", ("kitchen",)), ("attendant", ("payalerts",)), ("cashier", ("payalerts",))])
def test_a_helper_reads_neither_customers_nor_bills_nor_the_days_money(shop, role, ticks):
    user = shop.staff(role, *ticks)
    for name, read in reads(shop).items():
        said = refused(read, user)
        assert "9444455555" not in said.message, name


@pytest.mark.parametrize("role", ["delivery", "waiter", "kitchen", "attendant"])
def test_no_list_of_ticks_is_not_a_tick(shop, role):
    """Older members have no list at all: they have what the role gives, not the pages the owner must tick by hand."""
    user = shop.staff(role, all_of_role=True)
    for read in reads(shop).values():
        refused(read, user)


def test_who_works_with_it_still_reads_it(shop):
    for user in (OWNER, shop.staff("manager", all_of_role=True), shop.staff("cashier", all_of_role=True), shop.staff("cashier", "sale"),
                 shop.staff("accountant", "gst")):
        for name, read in reads(shop).items():
            assert read(user) is not None, name
    counter = shop.staff("cashier", "collect")  # takes the money: the customers and bills, not the day's count
    assert reads(shop)["dues"](counter) and reads(shop)["customers"](counter)
    refused(reads(shop)["day"], counter)


def test_a_page_the_owner_ticked_by_hand_opens_for_every_role(shop):
    """The owner's decision of 2026-11-20: Bills and Day close may be looked at by whom he ticks."""
    user = shop.staff("waiter", "bills")
    assert shop.store.invoices(shop.biz, user) and shop.store.invoice(shop.biz, user, shop.bill)["number"] and shop.bills.history(shop.biz, user)["bills"]
    refused(shop.store.day_summary, shop.biz, user, "2026-12-01")
    refused(shop.store.customers, shop.biz, user)
    shop.tick(user, "waiter", "day")
    assert shop.store.day_summary(shop.biz, user, "2026-12-01")["sales_paise"] == 6000
    refused(shop.store.invoices, shop.biz, user)


def hub(shop: Shop, user: str) -> dict:
    with shop.store._connect() as conn:
        role = shop.store._require(conn, shop.biz, user, "view")
        return pos_hub.summary(conn, shop.biz, pos_hub.money_hidden(shop.store, conn, shop.biz, user, role))


def test_the_shops_first_page_keeps_its_keys_and_says_what_is_not_for_him(shop, monkeypatch):
    monkeypatch.setattr(pos_hub, "_today", lambda: "2026-12-01")
    owner, waiter, counter = hub(shop, OWNER), hub(shop, shop.staff("waiter", "tables")), hub(shop, shop.staff("cashier", "collect"))
    assert owner["sales"]["paise"] == 6000 and owner["dues"] == {"paise": 6000, "people": 1} and owner["money_hidden"] == []
    assert set(waiter) == set(owner), "installed phones wait for these keys"
    assert waiter["sales"] == {"paise": 0, "bills": 0} and waiter["dues"] == {"paise": 0, "people": 0} and waiter["split"]["cash_paise"] == 0
    assert waiter["money_hidden"] == ["sales", "split", "dues"] and waiter["menu"]["items"] == 1
    assert counter["dues"]["paise"] == 6000 and counter["money_hidden"] == ["sales", "split"]
    for te in (True, False):
        said = pos_hub.answer_text(waiter, te)
        assert "₹" not in said and ("ఓనర్" if te else "owner") in said, "never 'nothing was sold today'"
        assert "₹60" in pos_hub.answer_text(counter, te) and "₹60" in pos_hub.answer_text(owner, te)
        assert ("అమ్మకాలు" if te else "the sales") in pos_hub.answer_text(counter, te)


def test_numbers_of_colleagues_and_old_customers_are_for_who_sends_the_delivery(shop):
    jobs = PosDeliveryJobs(shop.store, clock=lambda: shop.now)
    rider, other, waiter, cashier = (shop.staff("delivery", "desk"), shop.staff("delivery", "desk"), shop.staff("waiter", "tables"),
                                     shop.staff("cashier", "sale"))
    assert {p["phone"] for p in jobs.people(shop.biz, cashier)["people"]} >= {rider[-10:]}
    assert shop.desk.receivers(shop.biz, cashier, "94444")["receivers"][0]["address"] == "Blue house"
    for user in (rider, waiter):
        refused(jobs.people, shop.biz, user)
        refused(shop.desk.receivers, shop.biz, user, "9")
    for person in (rider, other):
        job = jobs.create(shop.biz, OWNER, {"to": "Near the temple", "item": "Tea", "ask": "none", "collect_paise": 5000, "money_mode": "cash"})
        jobs.give(shop.biz, OWNER, job["id"], person)
        jobs.step(person, job["id"], "picked")
        jobs.step(person, job["id"], "done", money="cash", no_code="phone off")
    assert {p["user"] for p in jobs.day(shop.biz, cashier)["people"]} == {rider, other}
    assert [p["user"] for p in jobs.day(shop.biz, rider)["people"]] == [rider], "the cash he holds himself"


def test_a_delivery_going_on_is_seen_by_who_works_the_orders_or_goes_with_it(shop):
    """The shop's list of deliveries and the counter's live cards hold the customer's number, home and pin, and the colleagues' numbers."""
    jobs, rider = PosDeliveryJobs(shop.store, clock=lambda: shop.now), shop.staff("delivery", "desk")
    order = place(shop, "delivery")
    shop.desk.confirm(shop.biz, OWNER, order)
    job = jobs.create(shop.biz, OWNER, {"to": "Green house, Main road", "item": "Tea", "ask": [rider], "desk_order_id": order})["id"]
    for user in (shop.staff("attendant", "payalerts"), shop.staff("waiter", "payalerts"), shop.staff("cashier", "payalerts"),
                 shop.staff("accountant", "gst")):
        assert jobs.jobs(shop.biz, user)["jobs"] == [] and jobs.live(shop.biz, user)["deliveries"] == []
        refused(jobs.job, shop.biz, user, job, status=404, code="job")
    colleague = shop.staff("delivery", "desk")  # sees that one is going on, not whose home it is
    assert jobs.job(shop.biz, colleague, job)["asks"] == [] and "customer_phone" not in jobs.live(shop.biz, colleague)["deliveries"][0]
    for user in (OWNER, shop.staff("cashier", "sale"), shop.staff("waiter", "tables")):
        assert jobs.job(shop.biz, user, job)["asks"][0]["phone"] == rider[-10:]
        assert jobs.live(shop.biz, user)["deliveries"][0]["customer_phone"] == "9444466666"
    helper = shop.staff("attendant", "payalerts")
    jobs.ask_again(shop.biz, OWNER, job, [helper])
    asked = jobs.job(shop.biz, helper, job)  # now it concerns him: where it goes, not how to reach the others
    assert asked["to"] and [a["user"] for a in asked["asks"]] == [helper] and not asked["maps_url"]
    assert "customer_phone" not in jobs.live(shop.biz, helper)["deliveries"][0]
    jobs.give(shop.biz, OWNER, job, helper)
    assert jobs.job(shop.biz, helper, job)["customer_phone"] == "9444466666", "he brings it"


# ------------------------------------------------------------------------------- what the owner took off (ticks)
def test_the_price_on_a_bill_is_its_own_tick(shop):
    manager = shop.staff("manager", "sale")
    refused(shop.sell, manager, 100, code="price_override")
    quick = PosQuickBill(shop.store)
    line = {"name": "Tea", "amount_paise": 100, "count": 1}
    refused(quick.make, shop.biz, manager, {"client_txn_id": uuid.uuid4().hex, "lines": [line], "payments": []}, code="price_override")
    assert shop.sell(manager)["totals"]["grand_total_paise"] == 6000
    shop.tick(manager, "manager", "sale", "price_change")
    assert shop.sell(manager, 100)["totals"]["grand_total_paise"] == 100
    assert shop.sell(shop.staff("manager", all_of_role=True), 100)["totals"]["grand_total_paise"] == 100


def test_a_dish_sent_to_the_kitchen_is_cancelled_by_who_was_given_it(shop):
    tables = PosRestaurant(shop.store)
    order = tables.open_order(shop.biz, OWNER, {"kind": "takeaway", "client_txn_id": uuid.uuid4().hex})
    tables.add_items(shop.biz, OWNER, order["id"], [{"product_id": shop.item, "qty_milli": 1000, "client_txn_id": uuid.uuid4().hex}])
    tables.send_kot(shop.biz, OWNER, order["id"])
    dish = tables.order(shop.biz, OWNER, order["id"])["items"][0]["id"]
    manager = shop.staff("manager", "tables")
    refused(tables.remove_item, shop.biz, manager, order["id"], dish, "wrong")
    shop.tick(manager, "manager", "tables", "bills")
    assert tables.remove_item(shop.biz, manager, order["id"], dish, "wrong")


def place(shop: Shop, kind: str = "takeaway") -> str:
    code = shop.desk.qr_codes(shop.biz, OWNER)["shop"]
    return shop.desk.place(f"app-phone-95555{uuid.uuid4().int % 10**5:05d}", code, {
        "kind": kind, "name": "Buyer", "phone": "9444466666", "address": "Green house, Main road" if kind == "delivery" else "",
        "items": [{"product_id": shop.item, "qty": 1}], "client_txn_id": uuid.uuid4().hex})["id"]


def test_the_live_orders_open_for_whom_the_owner_gave_them(shop):
    order, tables = place(shop), PosTableWatch(shop.store)
    sound_only = shop.staff("cashier", "payalerts")
    for act in (lambda: shop.desk.orders(shop.biz, sound_only), lambda: shop.desk.order(shop.biz, sound_only, order),
                lambda: shop.desk.confirm(shop.biz, sound_only, order), lambda: shop.desk.people(shop.biz, sound_only),
                lambda: shop.desk.bill(shop.biz, sound_only, order), lambda: tables.watch(shop.biz, sound_only),
                lambda: shop.desk.set_availability(shop.biz, sound_only, shop.item, False)):
        refused(act)
    for user in (OWNER, shop.staff("cashier", "desk"), shop.staff("waiter", "tables"), shop.staff("kitchen", "kitchen"), shop.staff("cashier", "sale"),
                 shop.staff("cashier", all_of_role=True)):
        assert [o["id"] for o in shop.desk.orders(shop.biz, user)["orders"]] == [order]
    assert shop.desk.menu_admin(shop.biz, sound_only)["items"], "the menu itself is no secret"
    shop.desk.set_availability(shop.biz, shop.staff("cashier", "items"), shop.item, False)


def test_accepts_orders_and_the_desks_own_settings_are_the_owners_word_too(shop):
    order, chosen, routed = place(shop), shop.staff("cashier", "payalerts"), shop.staff("cashier", "payalerts")
    shop.store.set_member(shop.biz, OWNER, chosen[-10:], "cashier", accepts_orders=True)
    assert shop.desk.orders(shop.biz, chosen)["counts"]["new"] == 1
    refused(shop.desk.orders, shop.biz, routed)
    shop.desk.set_desk_settings(shop.biz, OWNER, {"ready": [routed]}, None)
    assert shop.desk.order(shop.biz, routed, order)["id"] == order


def test_nobody_is_called_to_a_page_that_then_refuses_him(shop):
    quiet, waiter = shop.staff("cashier", "payalerts"), shop.staff("waiter", "tables")
    with shop.store._connect() as conn:
        assert shop.desk._targets(conn, shop.biz, "ready") == [OWNER, waiter]
        assert quiet not in shop.desk._staff_users(conn, shop.biz) and waiter in shop.desk._staff_users(conn, shop.biz)


def test_a_delivery_given_to_a_colleague_without_the_desk_is_his_to_see(shop):
    first, second = place(shop, "delivery"), place(shop, "delivery")
    colleague = shop.staff("waiter", "payalerts")
    for order in (first, second):
        shop.desk.confirm(shop.biz, OWNER, order)
    refused(shop.desk.orders, shop.biz, colleague)
    shop.desk.assign(shop.biz, OWNER, first, "", colleague)
    assert [o["id"] for o in shop.desk.orders(shop.biz, colleague)["orders"]] == [first]
    assert shop.desk.order(shop.biz, colleague, first)["track"] is None
    refused(shop.desk.order, shop.biz, colleague, second, status=404, code="order")


def test_an_agent_of_the_team_is_as_strong_as_the_person(shop):
    team = PosAgents(shop.store)
    manager, cashier, waiter = shop.staff("manager", "sale"), shop.staff("cashier", "payalerts"), shop.staff("waiter", "tables")
    assert team.agents(shop.biz, manager) == [] and team.agents(shop.biz, cashier) == []
    refused(team.ask, shop.biz, cashier, "sales", "who is new?")
    refused(team.propose, shop.biz, manager, "finance", "record_payment", {"customer_id": shop.ravi, "amount_paise": 100, "method": "cash"})
    waits = team.propose(shop.biz, OWNER, "finance", "record_payment", {"customer_id": shop.ravi, "amount_paise": 100, "method": "cash"})["id"]
    assert team.actions(shop.biz, waiter) == [] and team.team(shop.biz, waiter)["pending"] == 0
    refused(team.action, shop.biz, waiter, waits, status=404, code="action")
    assert [a["id"] for a in team.actions(shop.biz, manager)] == [waits], "he decides it"
    team.set_settings(shop.biz, OWNER, approvers="owner")
    assert team.actions(shop.biz, manager) == []


def test_the_night_report_goes_to_who_may_open_it(shop):
    from app.services.pos_reports import PosReports

    sent = []
    money, stock = shop.staff("manager", "gst"), shop.staff("manager", "stock")
    reports = PosReports(shop.store, notify=lambda user, *_a, **_k: sent.append(user))
    reports.run_night(datetime(2026, 12, 2, 1, 0, tzinfo=timezone.utc))
    assert OWNER in sent and money in sent and stock not in sent


# ------------------------------------------------------------------------------- a payment phone the owner removed
def test_a_removed_payment_phone_stays_removed_until_the_owner_turns_it_on(shop):
    pushes = []
    alerts = PosPaymentAlerts(shop.store, notify=lambda user, *_a, **_k: pushes.append(user))
    cashier, phone = shop.staff("cashier", "payalerts"), {"device_key": "cashierphone1", "label": "Phone"}
    alerts.register_device(shop.biz, OWNER, {"device_key": "ownerphone111"})
    device = alerts.register_device(shop.biz, cashier, phone)["device_id"]
    alerts.revoke_device(shop.biz, OWNER, device)

    def heard() -> bool:
        with shop.store._connect() as conn:
            return cashier in alerts._allowed_with_devices(conn, shop.biz, alerts._settings_row(conn, shop.biz), "")

    refused(alerts.register_device, shop.biz, cashier, phone, code="device_revoked")  # what the app does at every start
    assert not heard() and next(d for d in alerts.devices(shop.biz, OWNER) if d["id"] == device)["revoked"]
    shop.tick(cashier, "cashier", "payalerts", "sale")  # another tick is not "turn the sound on"
    refused(alerts.register_device, shop.biz, cashier, phone, code="device_revoked")

    alerts.set_hears(shop.biz, OWNER, cashier[-4:], True)
    assert cashier in pushes, "asked to open the app once"
    assert alerts.register_device(shop.biz, cashier, phone)["device_id"] == device and heard()
    alerts.revoke_device(shop.biz, OWNER, device)  # the same from the Staff page: off, then on
    shop.tick(cashier, "cashier", "sale")
    shop.tick(cashier, "cashier", "sale", "payalerts")
    assert alerts.register_device(shop.biz, cashier, phone)["device_id"] == device
    alerts.revoke_device(shop.biz, cashier, device)  # taken off by himself: his to put back
    assert alerts.register_device(shop.biz, cashier, phone)["device_id"] == device


def test_who_paid_is_read_by_whom_the_owner_left_the_payment_sound(shop):
    alerts = PosPaymentAlerts(shop.store)
    refused(alerts.events, shop.biz, shop.staff("manager", "stock"), code="payment_alerts")
    for user in (OWNER, shop.staff("cashier", "payalerts"), shop.staff("cashier", "sale"), shop.staff("manager", all_of_role=True)):
        assert alerts.events(shop.biz, user)["events"] == []


# ------------------------------------------------------------------------------- another shop's papers (SA1, SA7), money for nothing (SA8)
def test_a_held_bill_with_a_taken_id_is_saved_under_its_own(shop):
    other = shop.store.create_business("app-phone-9200000001", {"name": "Other", "template": "kirana", "state_code": "37",
                                                                "registration_type": "unregistered"})["id"]
    mine = shop.store.save_draft(shop.biz, OWNER, {"kind": "hold", "title": "Table 4", "payload": {"a": 1}, "id": "drf_phone_made"})
    assert mine["id"] == "drf_phone_made", "an id the phone made stays"
    theirs = shop.store.save_draft(other, "app-phone-9200000001", {"kind": "hold", "title": "Theirs", "payload": {"b": 2}, "id": mine["id"]})
    assert theirs["id"] != mine["id"]
    assert [d["title"] for d in shop.store.drafts(shop.biz, OWNER)] == ["Table 4"]
    assert [d["title"] for d in shop.store.drafts(other, "app-phone-9200000001")] == ["Theirs"]


def test_a_paid_look_at_a_photo_is_for_who_can_use_it(shop):
    from app.services.camera_work import CameraWork

    work, asked = CameraWork(shop.store, clock=lambda: shop.now), []

    class Reader:
        def __getattr__(self, name):
            asked.append(name)
            raise AttributeError(name)

    for user in (shop.staff("waiter", "tables"), shop.staff("delivery", "desk"), shop.staff("cashier", "payalerts")):
        refused(work.read, shop.biz, user, [(b"x" * 20, "image/jpeg")], Reader())
    with shop.store._connect() as conn:
        assert not conn.execute("SELECT 1 FROM pos_camera_work_daily").fetchall() and not asked, "nothing counted, nothing paid"


# ------------------------------------------------------------------------------- every page of a shop, asked over HTTP
NOT_A_HELPERS = ("9444455555", "ZALPHA", "Blue house", "9444466666", "Green house")  # the customer of the books, and of an order


def test_no_page_of_the_shop_shows_a_helper_the_customers(monkeypatch, tmp_path):
    """All GET pages under /businesses/{business_id}, with the shop's real ids, asked by staff who hear payments only. A new page that
    forgets to ask what the person may do fails here."""
    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token

    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "rights.db"))
    from app.api.app_factory import create_app

    monkeypatch.setattr(rate_limit, "check", lambda *_a, **_k: None)
    app = create_app()
    client, secret = TestClient(app, raise_server_exceptions=False), app.state.container.settings.session_token_secret

    def ask(way: str, path: str, user: str = OWNER, **body):
        return client.request(way, path, json=body or None, headers={"Authorization": "Bearer " + issue_token(user, secret)})

    def made(way: str, path: str, user: str = OWNER, **body) -> dict:
        answer = ask(way, path, user, **body)
        assert answer.status_code == 200, (path, answer.text)
        return answer.json()

    biz = made("POST", "/api/pos/businesses", name="Rights Hotel", state_code="37", template="restaurant")["id"]
    base = f"/api/pos/businesses/{biz}"
    item = made("POST", f"{base}/products", name="Tea", unit="pcs", price_paise=6000)["id"]
    ravi = made("POST", f"{base}/customers", name="ZALPHA Ravi", phone="9444455555", address="Blue house")["id"]
    bill = made("POST", f"{base}/invoices", client_txn_id=uuid.uuid4().hex, customer_id=ravi, payments=[],
                lines=[{"product_id": item, "qty_milli": 1000}])["id"]
    order = made("POST", "/api/pos/order-desk/orders", "app-phone-9444466666", code=made("GET", f"{base}/desk/qr")["shop"],
                 kind="delivery", name="ZALPHA Buyer", phone="9444466666", address="Green house, Main road", client_txn_id=uuid.uuid4().hex,
                 items=[{"product_id": item, "qty": 1}])["id"]
    job = made("POST", f"{base}/delivery-jobs", to="Green house, Main road", item="Tea", ask="none", desk_order_id=order)["id"]
    lead = made("POST", f"{base}/crm/leads", name="ZALPHA Lead", phone="9444455555")["id"]
    ids = {"business_id": biz, "product_id": item, "customer_id": ravi, "invoice_id": bill, "job_id": job, "lead_id": lead, "local_date": "2026-12-28",
           "order_id": order, "agent": "finance"}
    helpers = {}
    for n, (role, ticks) in enumerate((("delivery", ["payalerts"]), ("attendant", ["payalerts"]), ("waiter", ["payalerts"]),
                                       ("cashier", ["payalerts"])), start=60):
        made("POST", f"{base}/members", phone=who(n)[-10:], role=role, tools=ticks)
        helpers[role] = who(n)

    pages = sorted({r.path for r in app.routes if "GET" in (getattr(r, "methods", None) or ()) and r.path.startswith("/api/pos/businesses/{business_id}/")})
    assert len(pages) > 100
    told, broken, owner_sees = [], [], 0
    for page in pages:
        path = re.sub(r"\{(\w+)[^}]*\}", lambda m: ids.get(m.group(1), "none"), page)
        query = "?month=2026-12&q=ZALPHA&date_from=2026-01-01&date_to=2027-12-31"
        owner_sees += any(word in ask("GET", path + query).text for word in NOT_A_HELPERS)
        for role, user in helpers.items():
            answer = ask("GET", path + query, user)
            if any(word in answer.text for word in NOT_A_HELPERS):
                told.append((role, page))
            if answer.status_code == 500:
                broken.append((role, page))
    assert owner_sees >= 6, "the pages do hold what this looks for"
    assert not told and not broken, json.dumps({"told": told, "broken": broken}, indent=1)
    assert ask("POST", f"{base}/products/photo", helpers["waiter"], images=[{"data": "aGVsbG8gd29ybGQ=", "mime": "image/jpeg"}]).status_code == 403
