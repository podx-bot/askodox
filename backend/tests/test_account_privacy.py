"""Privacy actions are real: data export and confirmed account deletion."""
import pytest
import uuid

from fastapi.testclient import TestClient

from app.services.session_tokens import issue_token


def _auth(container, user):
    return {"Authorization": f"Bearer {issue_token(user, container.settings.session_token_secret)}"}


def test_export_and_delete_my_account():
    from server import app, container

    app.state.watch_sessions()  # another test file's app may have been made since: this app's own check again
    client = TestClient(app)
    user = "app-phone-91" + str(uuid.uuid4().int)[:10]
    headers = _auth(container, user)
    listed = client.post("/api/products/mine", headers=headers,
                         json={"seller_user_id": user, "subject": "privacy test mixer grinder", "price": 3000})
    assert listed.status_code == 200, listed.text

    assert client.get("/api/me/export").status_code == 401
    export = client.get("/api/me/export", headers=headers).json()
    assert export["user_id"] == user
    assert any(row.get("subject") == "privacy test mixer grinder" for row in export["data"].get("seller_products", []))
    assert "token" not in str(export).lower().split("seller_products")[0]

    def on_sale():  # only this person's: another test file sells a mixer grinder too
        return [r for r in container.product_catalog_repository.search_active("privacy test mixer grinder")
                if r["seller_user_id"] == user]

    assert len(on_sale()) == 1

    # Deletion needs an explicit confirmation.
    assert client.delete("/api/me?confirm=yes", headers=headers).status_code == 422
    done = client.delete("/api/me?confirm=DELETE", headers=headers).json()
    assert done["deleted"] is True and done["listings_removed"] == 1

    # The old session no longer works; the listing is no longer searchable.
    assert client.get("/api/me/export", headers=headers).status_code == 401
    assert not on_sale()


def test_seller_removes_only_their_own_listing():
    from server import app, container

    client = TestClient(app)
    seller, other = ("app-phone-91" + str(uuid.uuid4().int)[:10] for _ in range(2))
    listing = client.post("/api/products/mine", headers=_auth(container, seller),
                          json={"seller_user_id": seller, "subject": "remove test pressure cooker"}).json()["id"]
    assert client.delete(f"/api/products/mine/{listing}", headers=_auth(container, other)).status_code == 404
    assert client.delete(f"/api/products/mine/{listing}").status_code == 401
    assert client.delete(f"/api/products/mine/{listing}", headers=_auth(container, seller)).json()["removed"] is True
    assert client.get("/api/products/mine", headers=_auth(container, seller)).json()["items"] == []


def test_deleting_the_account_takes_the_pickup_places_along_and_leaves_other_peoples():
    """A return and a job with a pickup keep their record at the shop; the person's address and map point go."""
    import sqlite3

    from app.api.routes.account_privacy import erase_account
    from server import app, container

    client = TestClient(app)
    user, other = ("app-phone-91" + str(uuid.uuid4().int)[:10] for _ in range(2))
    for who in (user, other):  # the services make their tables on their first use
        client.get("/api/me/returns", headers=_auth(container, who))
        client.get("/api/pos/me/jobs", headers=_auth(container, who))
    db = container.settings.database_path

    def put(conn, table, given):
        row = {}
        for _, name, kind, notnull, default, pk in conn.execute(f"PRAGMA table_info({table})"):
            if name in given:
                row[name] = given[name]
            elif pk or (notnull and default is None):
                row[name] = uuid.uuid4().hex if "TEXT" in kind.upper() else 0
        conn.execute(f"INSERT INTO {table} ({', '.join(row)}) VALUES ({', '.join('?' * len(row))})", tuple(row.values()))

    with sqlite3.connect(db) as conn:
        for who in (user, other):
            put(conn, "pos_returns", {"customer_user": who, "address": "4-12, Temple Street", "lat": 16.36, "lng": 80.84, "status": "accepted"})
            put(conn, "pos_jobs", {"customer_user": who, "pickup_addr": "4-12, Temple Street", "pickup_lat": 16.36, "pickup_lng": 80.84})

    erase_account(db, user)

    with sqlite3.connect(db) as conn:
        def left(who):
            return (conn.execute("SELECT address, lat, lng FROM pos_returns WHERE customer_user = ?", (who,)).fetchall()
                    + conn.execute("SELECT pickup_addr, pickup_lat, pickup_lng FROM pos_jobs WHERE customer_user = ?", (who,)).fetchall())

        assert left(user) == [("", None, None)] * 2
        assert left(other) == [("4-12, Temple Street", 16.36, 80.84)] * 2


def test_delete_my_account_reaches_the_tables_that_call_the_person_something_else(tmp_path):
    """customer_user, owner, caller, sender ...: these rows stayed for good, because the tables were never found."""
    import sqlite3

    from app.api.routes.account_privacy import erase_account
    from app.services.app_calls import AppCalls
    from app.services.ask_links import AskLinks
    from app.services.followup_plans import FollowUpPlans
    from app.services.hospital_kit import HospitalKit
    from app.services.notice_broadcast import NoticeBroadcast
    from app.services.payment_shapes import PaymentShapes, person_key
    from app.services.pos_store import PosStore
    from app.services.pos_work import PosJobs
    from app.services.service_orders import ServiceOrders
    from app.services.skill_engine import SkillEngine

    db = str(tmp_path / "erase.db")
    store = PosStore(db)
    AppCalls(db), AskLinks(db), FollowUpPlans(store), HospitalKit(store), PosJobs(store), ServiceOrders(store)
    NoticeBroadcast(db, setting=lambda key: 0), PaymentShapes(db), SkillEngine(db)
    me, other = "app-phone-919000000001", "app-phone-919000000002"

    def put(conn, table, given):
        row, cols = dict(given), list(conn.execute(f"PRAGMA table_info({table})"))
        assert set(given) <= {c[1] for c in cols}, table
        for _, name, kind, notnull, default, pk in cols:
            if name not in row and (pk or (notnull and default is None)):
                row[name] = uuid.uuid4().hex if "TEXT" in kind.upper() else 0
        conn.execute(f"INSERT INTO {table} ({', '.join(row)}) VALUES ({', '.join('?' * len(row))})", tuple(row.values()))

    with sqlite3.connect(db) as conn:
        for who in (me, other):
            digits = who[-10:]
            put(conn, "app_calls", {"caller": who})
            put(conn, "ask_links", {"owner": who})
            put(conn, "skills", {"owner": who})
            put(conn, "notices", {"sender": who})
            put(conn, "payalert_shape_votes", {"person": person_key(who)})
            put(conn, "fu_plans", {"customer_user": who, "phone": digits})
            put(conn, "hk_tokens", {"customer_user": who, "phone": digits})
            put(conn, "pos_jobs", {"id": f"job-{who}", "customer_user": who, "pickup_addr": "4-12, Temple Street"})
            put(conn, "pos_service_photos", {"owner_kind": "job", "owner_id": f"job-{who}", "stage": "ask"})

    erase_account(db, me)

    with sqlite3.connect(db) as conn:
        def rows(table, where, *values):
            return conn.execute(f"SELECT COUNT(*) FROM {table} WHERE {where}", values).fetchone()[0]

        for who, stays in ((me, 0), (other, 1)):
            for table, column in (("app_calls", "caller"), ("ask_links", "owner"), ("skills", "owner"), ("notices", "sender"),
                                  ("fu_plans", "customer_user"), ("hk_tokens", "customer_user")):
                assert rows(table, f"{column} = ?", who) == stays, (table, who)
            assert rows("payalert_shape_votes", "person = ?", person_key(who)) == stays
            assert rows("pos_service_photos", "owner_id = ?", f"job-{who}") == stays
            assert rows("pos_jobs", "id = ? AND pickup_addr != ''", f"job-{who}") == stays
            assert rows("pos_jobs", "id = ?", f"job-{who}") == 1  # the shop keeps its job card
        assert rows("fu_plans", "phone = ?", me[-10:]) == rows("hk_tokens", "phone = ?", me[-10:]) == 0


def test_every_service_that_can_forget_a_person_is_asked_to():
    """An ``erase_in`` nobody calls is a promise not kept: a worker's papers and home point stayed that way."""
    import pathlib
    import re

    app_dir = pathlib.Path(__file__).resolve().parents[1] / "app"
    called = (app_dir / "api/routes/account_privacy.py").read_text(encoding="utf-8")
    able = [f.stem for f in (app_dir / "services").glob("*.py") if re.search(r"^def erase_in\(", f.read_text(encoding="utf-8"), re.M)]
    assert able and [name for name in able if f"services.{name} import erase_in" not in called] == []


def test_a_deleted_account_leaves_no_home_on_its_orders(tmp_path):
    """Orders that are over lose the place at once; one on its way keeps it until it is over; later orders stay."""
    import sqlite3

    from app.api.routes.account_privacy import erase_account
    from app.services.forget_places import purge
    from app.services.pos_delivery_jobs import PosDeliveryJobs
    from app.services.pos_frontdesk import PosFrontDesk
    from app.services.pos_restaurant import PosRestaurant
    from app.services.pos_store import PosStore

    db = str(tmp_path / "orders.db")
    store = PosStore(db)
    PosFrontDesk(store, PosRestaurant(store)), PosDeliveryJobs(store)
    me, other = "app-phone-919000000001", "app-phone-919000000002"

    def order(conn, key, who, stage, placed="datetime('now', '-1 hour')"):
        conn.execute("INSERT INTO pos_desk_orders (id, business_id, source, kind, customer_user, address, landmark, lat, lng, items_json,"
                     f" stage, client_txn_id, placed_at, updated_at) VALUES (?, 'b', 'shop_qr', 'delivery', ?, '4-12, Temple Street',"
                     f" 'blue gate', 16.36, 80.84, '[]', ?, ?, {placed}, {placed})", (key, who, stage, key))

    def left():
        with sqlite3.connect(db) as conn:
            return {r[0]: r[1:] for r in conn.execute("SELECT id, address, landmark, lat, lng FROM pos_desk_orders")}

    gone, kept = ("", "", None, None), ("4-12, Temple Street", "blue gate", 16.36, 80.84)
    with sqlite3.connect(db) as conn:
        order(conn, "over", me, "done"), order(conn, "coming", me, "out_for_delivery"), order(conn, "theirs", other, "done")
        from app.services.trip_live import SCHEMA as TRIPS
        for statement in TRIPS:
            conn.execute(statement)
        for key in ("over", "theirs"):
            conn.execute("INSERT INTO pos_dlv_jobs (id, business_id, desk_order_id, from_text, to_text, status, created_at, updated_at, created_by, order_no)"
                         " VALUES (?, 'b', ?, 'Shop', '4-12, Temple Street', 'done', '', '', '', 1)", (f"job-{key}", key))
            conn.execute("INSERT INTO trip_targets (trip_key, pickup_lat, pickup_lng, drop_lat, drop_lng) VALUES (?, 1, 1, 16.36, 80.84)", (f"shop:job-{key}",))
    erase_account(db, me)
    with sqlite3.connect(db) as conn:
        assert dict(conn.execute("SELECT id, to_text FROM pos_dlv_jobs")) == {"job-over": "", "job-theirs": "4-12, Temple Street"}
        assert dict(conn.execute("SELECT trip_key, drop_lat FROM trip_targets")) == {"shop:job-over": None, "shop:job-theirs": 16.36}
    assert left() == {"over": gone, "coming": kept, "theirs": kept}
    with sqlite3.connect(db) as conn:
        order(conn, "came-back", me, "done", "datetime('now', '+1 hour')")
        conn.execute("UPDATE pos_desk_orders SET stage = 'done' WHERE id = 'coming'")
    assert purge(store) == 1
    assert left() == {"over": gone, "coming": gone, "theirs": kept, "came-back": kept}
    assert purge(store) == 0


@pytest.mark.parametrize("me", ["app-phone-919000000001", "app-phone-9000000001"])
def test_an_order_on_a_shops_page_loses_the_home_with_the_account_too(tmp_path, me):
    """The link page writes "weblink-<10 digits>", the sign-in may have the 91 (2027-01-02)."""
    import sqlite3

    from app.api.routes.account_privacy import erase_account
    from app.services.forget_places import purge
    from app.services.pos_frontdesk import PosFrontDesk
    from app.services.pos_restaurant import PosRestaurant
    from app.services.pos_store import PosStore

    db = str(tmp_path / "orders.db")
    store = PosStore(db)
    PosFrontDesk(store, PosRestaurant(store))
    with sqlite3.connect(db) as conn:
        for key, who, stage in (("over", "weblink-9000000001", "done"), ("coming", "weblink-9000000001", "out_for_delivery"),
                                ("theirs", "weblink-9000000002", "done")):
            conn.execute("INSERT INTO pos_desk_orders (id, business_id, source, kind, customer_user, address, items_json, stage, client_txn_id,"
                         " placed_at, updated_at) VALUES (?, 'b', 'shop_link', 'delivery', ?, '4-12, Temple Street', '[]', ?, ?,"
                         " datetime('now', '-1 hour'), datetime('now'))", (key, who, stage, key))

    def left():
        with sqlite3.connect(db) as conn:
            return {key for key, address in conn.execute("SELECT id, address FROM pos_desk_orders") if address}

    erase_account(db, me)
    assert left() == {"coming", "theirs"}
    with sqlite3.connect(db) as conn:
        conn.execute("UPDATE pos_desk_orders SET stage = 'done' WHERE id = 'coming'")
    assert purge(store) == 1 and left() == {"theirs"}
