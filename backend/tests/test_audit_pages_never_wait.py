"""The second reading of the full audit (2026-12-28): the guard in test_audit_engine.py looks at the pages of an EMPTY shop and leaves out every
page that needs an id. Here the shop has a running order, an order from its link, a list of a customer who shops by himself, a table, a
bill, a delivery, a talk group ...: every page of theirs is opened while somebody else's save holds the database. A page that only
shows may not wait for it (a customer following his order stood still for up to 20 seconds, then got an error)."""
import json
import re
import sqlite3
import threading
import uuid

import pytest
from fastapi.testclient import TestClient

from app.database import pool, sqlite_defaults
from app.database.database import Database
from app.services import rate_limit
from app.services.session_tokens import issue_token

OWNER, CUSTOMER = "app-phone-9600000001", "app-phone-9700000002"


class Shop:
    def __init__(self, path, monkeypatch):
        from app.api.app_factory import create_app

        monkeypatch.setenv("PODX_DATABASE_PATH", path)
        monkeypatch.setenv("SESSION_TOKEN_SECRET", "never-wait")
        monkeypatch.delenv("ASKODOX_DB_POOL", raising=False)
        monkeypatch.setattr(rate_limit, "check", lambda *a, **k: None)
        monkeypatch.setattr(rate_limit, "check_key", lambda *a, **k: None)
        self.path, self.app = path, create_app()
        self.http = TestClient(self.app, raise_server_exceptions=False, follow_redirects=False)
        secret = self.app.state.container.settings.session_token_secret
        self.head = {who: {"Authorization": f"Bearer {issue_token(who, secret)}"} for who in (OWNER, CUSTOMER)}
        self.id = self.made("POST", "/api/pos/businesses", name="Never Wait", state_code="36", template="restaurant")["id"]
        self.base = f"/api/pos/businesses/{self.id}"

    def made(self, method, path, who=OWNER, **body):
        out = self.http.request(method, path, headers=self.head[who], json={**body})
        assert out.status_code < 300, (path, out.status_code, out.text[:300])
        return out.json()

    def first(self, sql, *args):
        with sqlite3.connect(self.path) as conn:
            row = conn.execute(sql, args).fetchone()
        return row[0] if row else None

    def fill(self):
        """One of everything a page can be about; what stands in the address of each page."""
        from app.services.pos_frontdesk import QR_PREFIX

        def txn():
            return uuid.uuid4().hex[:16]

        made, b = self.made, self.base
        item = made("POST", f"{b}/products", name="Dosa", unit="plate", price_paise=6000)["id"]
        customer = made("POST", f"{b}/customers", name="Ravi", phone="9700000002")["id"]
        bill = made("POST", f"{b}/invoices", client_txn_id=txn(), customer_id=customer, lines=[{"product_id": item, "qty_milli": 2000}], payments=[])["id"]
        order = made("POST", "/api/pos/order-desk/orders", CUSTOMER, code=f"{QR_PREFIX}{self.id}", items=[{"product_id": item, "qty": 2}],
                     kind="delivery", address="12 Main Road, Uyyuru", name="Ravi", phone="9700000002", client_txn_id=txn())["id"]
        lead = made("POST", f"{b}/crm/leads", name="Lead", phone="9700000003")["id"]
        supplier = made("POST", f"{b}/suppliers", name="Dairy", phone="9700000004")["id"]
        table = made("POST", f"{b}/tables", name="T1", seats=4)["id"]
        table_order = made("POST", f"{b}/orders", kind="dine_in", table_id=table, guests=2)["id"]
        made("PUT", f"{b}/link", slug="never-wait", enabled=True)
        bill_link = re.search(r"/b/([A-Za-z0-9_-]+)", json.dumps(made("POST", f"{b}/bills/{bill}/send", phone="9700000005"))).group(1)
        job = made("POST", f"{b}/jobs", item="fan repair", name="Ravi", phone="9700000002")["id"]
        code = made("PUT", f"{b}/selfshop", enabled=True, minutes=60)["code"]
        made("POST", f"{b}/desk/orders/{order}/confirm", decisions={})
        made("POST", f"{b}/desk/orders/{order}/ride")
        ask = re.search(r"/c/([A-Za-z0-9_-]+)", json.dumps(made("POST", "/api/me/ask-links", ask="when will you pay", facts="due 500"))).group(1)
        group = made("POST", "/api/ptt/channels", name="g", display_name="o")["channel"]["id"]
        listed = made("POST", "/api/pos/selfshop/join", CUSTOMER, code=code)
        listed = listed.get("id") or listed["session"]["id"]
        web = self.http.post("/s/never-wait/order", data={"name": "Ravi", "phone": "9700000007", "via": "shop", f"q_{item}": "1", "kind": "takeaway"})
        assert web.status_code == 303, web.text[:300]
        self.order, self.list, self.group, self.web = order, listed, group, web.headers["location"].rsplit("/", 1)[-1]
        self.track = self.first("SELECT track_token FROM pos_dlv_jobs LIMIT 1") or "x"
        delivery = self.first("SELECT id FROM pos_dlv_jobs LIMIT 1") or "x"
        self.names = {
            "business_id": self.id, "product_id": item, "customer_id": customer, "invoice_id": bill, "order_id": order, "lead_id": lead,
            "supplier_id": supplier, "job_id": job, "slug": "never-wait", "local_date": "2026-12-28", "user_id": OWNER, "channel_id": group,
            "session_id": listed, "code": "1234", "kind": "map", "lang": "hi", "delivery_id": delivery, "id": self.id, "biz": self.id,
        }
        self.tokens = {"/b/": bill_link, "/t/": self.track, "/s/": self.web, "/c/": ask}
        self.table_order = table_order

    def pages(self):
        out = []
        for path in sorted({r.path for r in self.app.routes if "GET" in (getattr(r, "methods", None) or ())}):
            if "{" not in path or path.endswith(("/changes", "/video")) or path.startswith(("/openapi", "/docs", "/redoc")):
                continue  # /changes waits by design, a video is made outside
            names = dict(self.names)
            names["token"] = next((t for start, t in self.tokens.items() if path.startswith(start)), "x")
            if "/orders/{order_id}" in path and "/desk/" not in path and "businesses" in path:
                names["order_id"] = self.table_order
            out.append((path, re.sub(r"\{(\w+)(?::\w+)?\}", lambda m: str(names.get(m.group(1)) or "x"), path)))
        return out + [(p, p) for p in ("/api/pos/order-desk/mine", "/api/me/feed", "/api/dispatch/me", f"{self.base}/desk/orders",
                                       f"{self.base}/desk/orders?lane=delivery", f"{self.base}/selfshop", "/api/me/delivery-jobs")]


@pytest.fixture()
def shop(tmp_path, monkeypatch):
    made = Shop(str(tmp_path / "shop.db"), monkeypatch)
    made.fill()
    return made


def _while_somebody_saves(shop, monkeypatch, pages):
    """What waited, and which pages answered something else than before."""
    before = {(who, page): shop.http.get(page, headers=shop.head[who]).status_code for who in shop.head for _, page in pages}
    # The steps an order takes by itself are due again at every look.
    shop.app.state.container.pos_frontdesk._looked.clear()
    waited, now = [], ["", ""]
    real, real_get = pool._Cursor.execute, pool._ConnectionPool.get

    def execute(self, sql, *args):
        try:
            return real(self, sql, *args)
        except sqlite3.OperationalError as error:
            lease = self.lease
            # The visits of a shop's link are written every few seconds in a thread of their own (shop_links.py): no page waits for it.
            page_itself = threading.current_thread().name != "shop-link-counts"
            if page_itself and "locked" in str(error) and lease._pool.waits.get(id(lease._conn)) != 0:  # 0 = asked "now or never", nobody waits
                waited.append((now[0], " ".join(sql.split())[:80]))
            raise

    def get(self, **k):
        return real_get(self, **{**k, "timeout": 0.02 if k.get("timeout", 15) else 0})

    monkeypatch.setattr(pool._Cursor, "execute", execute)
    monkeypatch.setattr(pool._ConnectionPool, "get", get)
    saving = sqlite_defaults._original(shop.path, isolation_level=None)
    saving.execute("BEGIN IMMEDIATE")
    other = []
    try:
        for who in shop.head:
            for path, page in pages:
                now[0] = f"{path} ({'owner' if who == OWNER else 'customer'})"
                got = shop.http.get(page, headers=shop.head[who]).status_code
                if got != before[(who, page)]:
                    other.append((now[0], before[(who, page)], got))
    finally:
        saving.execute("ROLLBACK")
        saving.close()
    return waited, other, before


def test_no_page_about_an_order_a_list_or_a_group_waits_for_somebody_elses_save(shop, monkeypatch):
    pages = shop.pages()
    assert len(pages) > 200
    waited, other, before = _while_somebody_saves(shop, monkeypatch, pages)
    shown = {page for (_, page), status in before.items() if status == 200}
    for page in ("/api/pos/order-desk/mine", f"/api/pos/order-desk/mine/{shop.order}", f"/api/pos/order-desk/mine/{shop.order}/pack",
                 f"/s/never-wait/o/{shop.web}", f"{shop.base}/selfshop/sessions/{shop.list}", f"/api/ptt/channels/{shop.group}/clips",
                 f"{shop.base}/desk/orders", f"/t/{shop.track}"):
        assert page in shown, f"{page} is not looked at here any more"
    assert not waited, "look first, write only when something is due (app/database/look_first.py):\n" + "\n".join(map(str, sorted(set(waited))))
    assert not other, other


def test_an_order_still_moves_by_itself_when_its_customer_looks(shop):
    """Not waiting is not forgetting: with nobody saving, a look moves what is due; when somebody saves, the next look does."""
    import threading

    from app.services.pos_frontdesk import PosFrontDesk
    from app.services.pos_restaurant import PosRestaurant
    from app.services.pos_store import PosStore

    store = PosStore(shop.path)
    desk = PosFrontDesk(store, PosRestaurant(store))
    assert shop.first("SELECT stage FROM pos_desk_orders WHERE id = ?", shop.order) == "accepted"

    seen = []
    with store._tx():  # somebody else saves: a look in another thread shows what there is, at once
        look = threading.Thread(target=lambda: seen.append(desk.view_mine(CUSTOMER, shop.order)["stage"]))
        look.start()
        look.join(5)
        assert not look.is_alive() and seen == ["accepted"]
    assert desk.view_mine(CUSTOMER, shop.order)["stage"] == "preparing", "the next look moves it"
    with store._tx() as conn:  # the connection of a try goes back to waiting as usual
        assert conn.execute("PRAGMA busy_timeout").fetchone()[0] >= 10_000


def test_a_table_made_on_another_connection_is_known_before_it_is_asked_for_again(tmp_path):
    """The rare one: only when the table was born after this connection last read anything (GitHub, 2026-12-28)."""
    path = str(tmp_path / "born.db")
    ours = Database(path)
    ours.connection.execute("PRAGMA busy_timeout=50")
    ours.fetchone("SELECT COUNT(*) FROM sqlite_master")
    other = sqlite_defaults._original(path, isolation_level=None)
    other.execute("CREATE TABLE born(x)")
    other.execute("BEGIN IMMEDIATE")
    try:
        ours.execute("CREATE TABLE IF NOT EXISTS born(x)")
        ours.execute("CREATE TABLE IF NOT EXISTS born(x)")
    finally:
        other.execute("ROLLBACK")
        other.close()
