"""Owner's TEST RESET (owner 2026-12-07): before real users come, every number that signed in so far starts again from
step 1 (number -> OTP -> sign-up interview), while the staff side, the Command Center and everything staff made stay.

What goes, for every app account (ids in ``auth_accounts`` / ``user_profiles``):
  * everything "Delete account" removes (``account_privacy.erase_account``),
  * every other row that carries that person's id, EXCEPT the tables in ``KEEP_TABLES`` (staff, money records,
    support history, Command Center numbers),
  * the shops they own, with every row of those shops (tables with a ``business_id`` column, never ``svc_*`` =
    the recharge / bill shops staff set up),
  * the number -> account link, so the next sign-in is a brand new account.

``plan`` only counts; ``run`` changes. The route takes a verified off-server backup first and refuses without one.
"""
from __future__ import annotations

import sqlite3
from contextlib import closing
from typing import Any, Callable, Dict, List

USER_COLUMNS = ("user_id", "app_user_id", "seller_user_id", "buyer_user_id", "owner_user_id", "provider_user_id",
                "referrer_user_id", "referred_user_id", "participant_user_id", "requester_user_id", "responder_user_id")

# Staff side / Command Center / money and legal records: never touched by the reset.
KEEP_TABLES = {
    "account_deletions",            # the reset writes here (old phones are signed out)
    "admin_staff", "admin_audit_log", "admin_notifications", "cc_roles", "feature_flags", "integration_checks",
    "growth_api_usage", "flow_traces",
    "own_bills", "own_bill_files", "own_bill_senders", "own_bill_settings", "ops_alerts",  # our own tax papers + alerts
    "ai_usage_user_daily",          # Command Center cost numbers
    "ai_credit_ledger", "ai_credit_first_day", "billing_purchases", "growth_subscriptions",  # money records
    "shop_plan_terms", "shop_plan_shops", "shop_plan_carts", "shop_plan_uses", "shop_plan_settings",  # paid shop plans
    "kyc_consents",                 # consent records
    "benefit_campaigns", "rag_knowledge", "greeting_log", "priority_credits",
    "hybrid_support_tickets", "support_escalations",                    # support history
    "svc_shops", "svc_distributors", "svc_workers",                      # recharge shops + staff (staff side)
    "test_mode_testers", "test_testers",
}

# Shop-scoped tables that belong to the staff side even though they carry a business id.
KEEP_SHOP_TABLE_PREFIXES = ("svc_",)


def _tables(conn: sqlite3.Connection) -> Dict[str, List[str]]:
    out: Dict[str, List[str]] = {}
    for (name,) in conn.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall():
        if name.startswith("sqlite_"):
            continue
        out[name] = [row[1] for row in conn.execute(f'PRAGMA table_info("{name}")').fetchall()]
    return out


def accounts(db_path: str) -> List[str]:
    """Every app account id that ever signed in or saved a profile."""
    ids: set = set()
    with closing(sqlite3.connect(db_path)) as conn:
        tables = _tables(conn)
        if "auth_accounts" in tables:
            ids |= {r[0] for r in conn.execute("SELECT user_id FROM auth_accounts").fetchall() if r[0]}
        if "user_profiles" in tables:
            ids |= {r[0] for r in conn.execute("SELECT user_id FROM user_profiles").fetchall() if r[0]}
    return sorted(ids)


def _shops(conn: sqlite3.Connection, tables: Dict[str, List[str]], users: List[str]) -> List[str]:
    if "pos_businesses" not in tables or not users:
        return []
    marks = ",".join("?" * len(users))
    return [r[0] for r in conn.execute(f"SELECT id FROM pos_businesses WHERE owner_user_id IN ({marks})", users)]


def _chunks(items: List[str], size: int = 400):
    for i in range(0, len(items), size):
        yield items[i:i + size]


def _count_or_delete(conn: sqlite3.Connection, users: List[str], shops: List[str], delete: bool) -> Dict[str, int]:
    tables = _tables(conn)
    rows: Dict[str, int] = {}
    for name, columns in tables.items():
        if name in KEEP_TABLES:
            continue
        found = 0
        user_cols = [c for c in columns if c in USER_COLUMNS]
        shop_scoped = "business_id" in columns and not name.startswith(KEEP_SHOP_TABLE_PREFIXES)
        for col in user_cols:
            for part in _chunks(users):
                where = f'"{col}" IN ({",".join("?" * len(part))})'
                sql = f'DELETE FROM "{name}" WHERE {where}' if delete else f'SELECT COUNT(*) FROM "{name}" WHERE {where}'
                cur = conn.execute(sql, part)
                found += cur.rowcount if delete else cur.fetchone()[0]
        if shop_scoped and shops:
            for part in _chunks(shops):
                where = f'"business_id" IN ({",".join("?" * len(part))})'
                sql = f'DELETE FROM "{name}" WHERE {where}' if delete else f'SELECT COUNT(*) FROM "{name}" WHERE {where}'
                cur = conn.execute(sql, part)
                found += cur.rowcount if delete else cur.fetchone()[0]
        if name == "pos_businesses" and shops:
            for part in _chunks(shops):
                where = f'"id" IN ({",".join("?" * len(part))})'
                sql = f'DELETE FROM "{name}" WHERE {where}' if delete else f'SELECT COUNT(*) FROM "{name}" WHERE {where}'
                cur = conn.execute(sql, part)
                found += cur.rowcount if delete else cur.fetchone()[0]
        if found:
            rows[name] = found
    return rows


def plan(db_path: str) -> Dict[str, Any]:
    """What a reset would remove (counts only, nothing changes)."""
    users = accounts(db_path)
    with closing(sqlite3.connect(db_path)) as conn:
        tables = _tables(conn)
        shops = _shops(conn, tables, users)
        rows = _count_or_delete(conn, users, shops, delete=False)
    return {"accounts": len(users), "shops": len(shops), "rows": rows, "rows_total": sum(rows.values()),
            "kept": sorted(KEEP_TABLES)}


def run(db_path: str, erase_account: Callable[[str, str], Any]) -> Dict[str, Any]:
    """The reset itself. ``erase_account`` = account_privacy.erase_account (passed in to keep this module plain)."""
    users = accounts(db_path)
    with closing(sqlite3.connect(db_path)) as conn:
        shops = _shops(conn, _tables(conn), users)
    try:  # QR print files of those shops leave the disk (the rows go with the shop's business_id rows below)
        from app.services.pos_print import erase_shop_files

        erase_shop_files(db_path, shops)
    except Exception:
        pass
    for user_id in users:  # the same steps a person's own "Delete account" takes (cloned voices, calls ...)
        try:
            erase_account(db_path, user_id)
        except Exception:
            pass
    with closing(sqlite3.connect(db_path)) as conn:
        rows = _count_or_delete(conn, users, shops, delete=True)
        conn.commit()
    print(f"ASKODOX TEST RESET accounts={len(users)} shops={len(shops)} rows={sum(rows.values())}", flush=True)
    return {"accounts": len(users), "shops": len(shops), "rows": rows, "rows_total": sum(rows.values())}
