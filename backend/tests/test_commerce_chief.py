"""The buy-and-sell CEO (owner 2027-01-01): every running sale is watched, helped in the same minute, and a person comes last. Made-up data only."""
import json
from datetime import timedelta

import pytest

from app.services import commerce_chief, order_care
from app.services.commerce_chief import CommerceChief
from app.services.pos_store import PosError
from tests.test_order_care import BUYER, OTHER, OWNER, Shop, plain_settings  # noqa: F401 - the same shop, desk and clock


class Sale(Shop):
    def __init__(self, tmp_path, template="restaurant"):
        super().__init__(tmp_path, template)
        self.people, self.closed_tasks, self.asked = [], [], []
        self.chief = CommerceChief(self.desk, riders=self, person=lambda row, what: self.people.append((row["id"], what)), finished=self.closed_tasks.append)

    def ask_again(self, business_id, user, job_id, ask):  # the delivery engine, as the chief calls it
        self.asked.append((business_id, user, job_id, ask))

    def after(self, **time):
        self.now[0] += timedelta(**time)
        return self.chief.tick()

    def told(self, user):
        return [p for p in self.pushes if p[0] == user and p[4].startswith("chief:")]

    def rows(self):
        with self.store._connect() as conn:
            return [dict(r) for r in conn.execute("SELECT * FROM chief_troubles ORDER BY found_at, id")]

    def stage(self, oid, stage):
        with self.store._tx() as conn:
            conn.execute("UPDATE pos_desk_orders SET stage = ?, updated_at = ? WHERE id = ?", (stage, self.now[0].isoformat(), oid))


@pytest.fixture()
def sale(tmp_path):
    return Sale(tmp_path)


def test_an_order_nobody_sees_is_helped_step_by_step(sale):
    oid = sale.place()
    sale.stage(oid, "placed")
    assert sale.after(minutes=1)["found"] == 0  # the first minute belongs to the shop
    sale.after(minutes=3)
    assert len(sale.told(OWNER)) == 1 and not sale.told(BUYER)
    sale.after(seconds=30)
    assert len(sale.told(OWNER)) == 1  # never twice for one step
    sale.after(minutes=5)
    (buyer,) = sale.told(BUYER)
    assert "రద్దు" in buyer[2] and buyer[3] == f"/order-desk/track/{oid}"
    sale.after(minutes=7)
    assert len(sale.people) == 1
    seen = sale.chief.board()
    assert seen["open"][0]["with_person"] and seen["open"][0]["step"] == "accept" and len(seen["open"][0]["did"]) == 3
    sale.stage(oid, "accepted")
    sale.after(minutes=1)
    (row,) = sale.rows()
    assert row["how"] == "person" and sale.closed_tasks == [row["id"]]
    assert sale.chief.board()["today"]["solved"] == 1 and not sale.chief.board()["open"]


def test_a_shop_that_answers_after_the_ring_is_counted_as_helped(sale):
    oid = sale.place()
    sale.stage(oid, "placed")
    sale.after(minutes=4)
    sale.stage(oid, "accepted")
    sale.after(minutes=2)
    board = sale.chief.board()
    assert board["solved"][0]["how_key"] == "agent" and board["today"]["by_agent"] == 1 and not sale.people and not sale.told(BUYER)


def test_a_sale_that_ended_is_never_called_solved_by_us(sale):
    oid = sale.place()
    sale.stage(oid, "placed")
    sale.after(minutes=4)
    sale.stage(oid, "cancelled")
    sale.after(minutes=1)
    assert sale.rows()[0]["how"] == "lost" and sale.chief.board()["today"]["lost"] == 1


def test_late_on_the_way_and_waiting_at_the_counter(sale):
    oid = sale.place()
    sale.stage(oid, "preparing")
    with sale.store._tx() as conn:
        conn.execute("UPDATE pos_desk_orders SET promise_by = ? WHERE id = ?", ((sale.now[0] + timedelta(minutes=20)).isoformat(), oid))
    sale.after(minutes=25)
    assert not sale.rows()
    sale.after(minutes=6)
    assert sale.rows()[0]["trouble"] == "not_ready"
    sale.stage(oid, "ready")
    sale.after(minutes=1)
    sale.after(minutes=61)
    assert [r["trouble"] for r in sale.rows()] == ["not_ready", "not_taken"] and "పార్సిల్" in sale.told(BUYER)[-1][1]


def test_nobody_to_bring_it(sale):
    oid = sale.place(txn="chief-dlv-0001", kind="delivery", address="Test street 1", phone=BUYER[-10:])
    sale.stage(oid, "ready")
    with sale.store._tx() as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS pos_dlv_jobs (id TEXT, desk_order_id TEXT, status TEXT, created_at TEXT)")
        conn.execute("INSERT INTO pos_dlv_jobs (id, desk_order_id, status, created_at) VALUES ('j1', ?, 'asking', ?)", (oid, sale.now[0].isoformat()))
    sale.after(minutes=11)
    assert sale.asked == [(sale.biz, OWNER, "j1", "auto")]
    sale.after(minutes=5)
    assert sale.told(OWNER)[-1][3] == f"/pos/{sale.biz}/deliveries"
    with sale.store._tx() as conn:
        conn.execute("UPDATE pos_dlv_jobs SET status = 'given'")
    sale.after(minutes=1)
    assert sale.rows()[0]["how"] == "agent"


def test_an_order_in_care_is_only_shown(sale):
    oid = sale.place()
    sale.stage(oid, "placed")
    sale.care.report(oid, "other", BUYER, words="test words")
    sale.after(minutes=30)
    assert {r["trouble"] for r in sale.rows()} == {"care"} and not sale.told(OWNER) and not sale.told(BUYER)
    assert sale.chief.board()["open"][0]["with_person"]


def test_a_test_order_and_an_old_order_are_left_alone(sale):
    oid = sale.place()
    sale.stage(oid, "placed")
    with sale.store._tx() as conn:
        conn.execute("UPDATE pos_desk_orders SET is_test = 1")
    sale.after(minutes=30)
    with sale.store._tx() as conn:
        conn.execute("UPDATE pos_desk_orders SET is_test = 0")
    sale.after(days=3)
    assert not [r for r in sale.rows() if r["trouble"] != "no_rate"]


def test_buyers_who_could_not_order_are_counted_without_a_name(sale):
    sale.stage(sale.place(), "done")
    with sale.store._tx() as conn:
        conn.execute("UPDATE pos_businesses SET status = 'paused', status_changed_at = ?", (sale.now[0].isoformat(),))
    for who in (BUYER, OTHER):
        with pytest.raises(PosError):
            sale.place(txn=f"chief-no-{who[-4:]}", user=who)
    sale.after(minutes=1)
    row = next(r for r in sale.rows() if r["trouble"] == "refused")
    assert sale.told(OWNER)[0][1].startswith("2 మంది") and row["thing"].startswith(sale.biz)
    with sale.store._connect() as conn:
        assert not any(BUYER[-10:] in json.dumps(dict(r)) for r in conn.execute("SELECT * FROM chief_refused"))
    sale.after(hours=25)
    assert any(r["trouble"] == "left_closed" for r in sale.rows())


def test_items_without_a_rate_wait_for_the_day(sale):
    sale.stage(sale.place(), "done")
    sale.store.add_product(sale.biz, OWNER, {"name": "Test Bread", "unit": "pcs", "price_paise": 0})
    sale.now[0] = sale.now[0].replace(hour=17)  # 22:30 in India
    sale.chief.tick()
    assert not sale.told(OWNER)
    sale.after(hours=12)
    assert sale.told(OWNER)[-1][3] == f"/pos/{sale.biz}/ready"


def test_the_nearest_other_shop_that_has_the_same(sale, monkeypatch):
    oid = sale.place()
    near = sale.store.create_business(OTHER, {"name": "Sai Bakery", "template": "bakery", "state_code": "37"})["id"]
    trial = sale.store.create_business(OTHER, {"name": "Test Bakery", "template": "bakery", "state_code": "37"})["id"]
    for shop in (near, trial):
        sale.store.add_product(shop, OTHER, {"name": "Test Cake", "unit": "pcs", "price_paise": 21000})
    spots = {sale.biz: (16.36, 80.84), near: (16.37, 80.85), trial: (16.36, 80.84)}
    monkeypatch.setattr(sale.desk, "shop_pins", lambda ids: {i: spots[i] for i in ids})
    assert sale.chief.other_shop(sale.row(oid)) == "Sai Bakery"
    spots[near] = (17.9, 80.85)
    assert sale.chief.other_shop(sale.row(oid)) == ""  # too far is no way out


def test_off_means_off(sale):
    sale.stage(sale.place(), "placed")
    sale.chief.on = lambda: False
    assert sale.after(minutes=30) == {"off": 1} and not sale.rows()


def test_every_trouble_has_its_words():
    steps = {k for k, _ in commerce_chief.STEPS}
    for key, plan in commerce_chief.TROUBLES.items():
        assert plan["step"] in steps and plan["te"]
        times = [m for m, _ in plan["help"]]
        assert times == sorted(times) and all(hasattr(CommerceChief, f"_{w}") and w in commerce_chief.DID and w in commerce_chief.NEXT for _, w in plan["help"])
        assert "person" not in [w for _, w in plan["help"]][:-1], f"{key}: a person comes last"
    assert set(order_care.ARRIVED) <= set(commerce_chief.MADE)


def test_the_page_over_http(tmp_path, monkeypatch):
    from fastapi.testclient import TestClient

    import server
    from app.api.routes import commerce_chief as route

    client = TestClient(server.app)
    assert client.get("/admin/cc/commerce-chief").status_code in (401, 403)
    engine = route.engine_of(server.app.state.container)
    assert "steps" in engine.board() and isinstance(engine.tick(), dict)
