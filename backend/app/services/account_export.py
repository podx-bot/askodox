"""What "Download my data" hands over (full audit, owner 2026-12-28).

The tables with a plain user column were found by themselves; about a hundred others call the person `customer_user`,
`caller`, `requester`, `phone_key` ... and were left out without a word. They stand here, one line each. A new table that
names a person must be put into MINE or into NOT_HERE with its reason: tests/test_numbers_stay_hidden.py asks for it.
"""
from __future__ import annotations

import sqlite3
from typing import Any, Callable, Dict, List, Tuple

ROWS = 500

# table -> the columns that say "this row is about this person"
MINE: Dict[str, Tuple[str, ...]] = {
    # calls, links, people's talk
    "app_calls": ("caller", "callee"), "ask_links": ("owner",), "cl_messages": ("from_user",), "cl_threads": ("buyer_user",),
    "cl_visits": ("buyer_user",), "talk_reports": ("reporter",), "video_comments": ("author",), "video_messages": ("sender",),
    "video_preorders": ("buyer",), "video_reports": ("reporter",), "video_ai_settings": ("owner",), "notices": ("sender",),
    "advisor_leads": ("customer",), "skills": ("owner",), "pf_records": ("owner_ref",), "family_lists": ("created_by",),
    "family_list_items": ("added_by",), "work_teams": ("created_by",), "podx_meets": ("host_user_id",),
    "ptt_clips": ("sender_user_id",), "universal_reviews": ("reviewer_user_id",),
    # what I bought, booked, brought for repair, sent back
    "pos_desk_orders": ("customer_user",), "pos_desk_requests": ("customer_user",), "pos_bill_shares": ("customer_user",),
    "pos_bargains": ("customer_user",), "pos_group_buy_members": ("user",), "pos_returns": ("customer_user",),
    "pos_fair": ("customer_user",), "pos_bookings": ("customer_user", "customer_phone"), "pos_jobs": ("customer_user", "customer_phone"),
    "pos_month_members": ("customer_user", "customer_phone"), "pos_term_members": ("customer_user", "phone"),
    "pos_seat_tickets": ("customer_user", "phone"), "pos_table_reservations": ("customer_user",),
    "pos_selfshop_sessions": ("customer_user",), "pos_advance_consents": ("phone_key",), "escrow_holds": ("buyer_user",),
    "pos_runs_out": ("phone_key",), "pos_runs_out_made": ("phone_key",),  # how long what I took from a shop lasts
    "fu_plans": ("customer_user", "phone"), "hk_tokens": ("customer_user", "phone"), "hk_prescriptions": ("phone",),
    # my rides, parcels, home work
    "delivery_jobs": ("requester",), "dispatch_ratings": ("by_user",), "mobility_reports": ("reporter",),
    "trip_shares": ("customer",), "trip_cancel_fees": ("customer",), "trip_checks": ("customer",), "trip_ends": ("customer",), "trip_cancel_whys": ("customer",), "trip_share_no": ("customer",), "trip_sos": ("by_user",),
    "trip_points": ("person",), "visit_estimates": ("customer",), "wf_orders": ("customer_user",), "wf_ratings": ("customer_user",),
    "wf_complaints": ("customer_user",), "ride_bookings": ("passenger_user_id",), "ride_search_context": ("passenger_user_id",),
    "rides": ("driver_user_id",), "driver_kyc_profiles": ("driver_user_id",), "driver_kyc_documents": ("driver_user_id",),
    # my own work in a shop
    "pos_attendance": ("phone_key",), "pos_salary_paid": ("phone_key",), "pos_staff_advances": ("phone_key",),
    "pos_staff_bonus": ("phone_key",), "pos_staff_pay": ("phone_key",),
    "ai_cost_days": ("who",),  # what the AI did for me, counts
    # my home camera
    "camera_ai_links": ("owner",), "camera_ai_alerts": ("owner",), "camera_ai_join_tries": ("user",),
}

# Never handed over, whatever the row: staff's own notes about a claim (owner 2026-12-26: "tell nobody").
LEFT_OUT: Dict[str, Tuple[str, ...]] = {"pos_fair": ("mark", "verdict", "rider_user"), "app_calls": ("offer", "answer"),
                                        "pos_reviews": ("reports", "checked_at"),  # who reported it, when staff looked
                                        "pos_runs_out": ("by_user",),  # who in the shop wrote it
                                        "driver_kyc_profiles": ("reviewed_by",), "driver_kyc_documents": ("reviewed_by",)}

# Tables that name a person and are NOT part of that person's file, with the reason.
_SHOP = "the shop's own books: the person only wrote or changed the row there"
_COUNT = "a counter or a lock, nothing about the person"
_CODE = "only a code made from the id, or our own bookkeeping"
_OLD = "an old table no phone in use writes to"
NOT_HERE: Dict[str, str] = {
    **dict.fromkeys((
        "business_lessons", "camera_job_item_sends", "camera_job_sends", "camera_job_staff", "camera_job_team_answers", "camera_studies",
        "camera_trial_moment_tokens", "camera_trials", "care_cases", "care_hidden", "counter_camera_asks", "counter_camera_names",
        "counter_camera_shops", "fu_checks", "item_name_learned", "pos_advance_entries", "pos_advance_settings", "pos_agent_actions",
        "pos_agent_settings", "pos_alert_settings", "pos_att_reminders", "pos_bargain_rules", "pos_cashbook", "pos_closing_time",
        "pos_collect_settings", "pos_crm_activity", "pos_crm_complaints", "pos_crm_followups", "pos_crm_leads", "pos_crm_quotes",
        "pos_customer_suggest_skips", "pos_day_close", "pos_dlv_jobs", "pos_drafts", "pos_due_settings", "pos_invoices", "pos_kots",
        "pos_ledger", "pos_order_items", "pos_order_rules", "pos_orders", "pos_pack_checks", "pos_payment_events", "pos_payment_requests",
        "pos_payments", "pos_price_lists", "pos_print_devices", "pos_print_files", "pos_print_jobs", "pos_product_history",
        "pos_provider_accounts", "pos_purchase_orders", "pos_purchases", "pos_recipes", "pos_return_rules", "pos_school_gate",
        "pos_school_health", "pos_school_registers", "pos_selfshop_checks", "pos_selfshop_settings", "pos_service_photos",
        "pos_stock_moves", "pos_supplier_ledger", "pos_table_sits", "pos_table_turns", "pos_table_waitlist", "pos_tasks",
        "pos_term_payments", "pos_term_visits", "pos_unpaid_asks", "pos_unpaid_settings", "rx_targets", "shop_camera_settings",
        "shop_links", "shop_plan_settings", "svc_proofs"), _SHOP),
    **dict.fromkeys(("camera_ai_codes", "camera_eye_account_usage", "camera_plan_looks", "hits", "ask_link_turns", "staff_call_pending",
                     "test_testers", "payalert_shape_votes", "payalert_shape_staff"), _COUNT),
}


def ids_of(user_id: str) -> List[str]:
    """How this person can stand in a row: the account, the older spelling of it, the bare number."""
    from app.services.account_identity import indian_key

    key = indian_key(user_id)
    return list(dict.fromkeys([user_id] + ([f"app-phone-{key}", key] if key else [])))


def _value(value: Any) -> Any:
    return f"[a picture or file, {len(value)} bytes]" if isinstance(value, (bytes, bytearray, memoryview)) else value


def collect(conn: sqlite3.Connection, user_id: str, plain: Dict[str, List[str]], clean: Callable[[str, sqlite3.Row], dict],
            ) -> Tuple[Dict[str, List[dict]], List[str]]:
    """(rows by table, the tables that hold more than ROWS rows). ``plain`` = tables found by their user column."""
    tables = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
    ids, data, more = ids_of(user_id), {}, []
    for table, columns in {**{t: tuple(c) for t, c in plain.items()}, **{t: c for t, c in MINE.items() if t not in plain}}.items():
        if table not in tables:
            continue
        have = {r[1] for r in conn.execute(f'PRAGMA table_info("{table}")')}
        columns = tuple(c for c in columns if c in have)
        if not columns:
            continue
        who = [user_id] if table in plain else ids
        where = " OR ".join(f'"{c}" IN ({",".join("?" * len(who))})' for c in columns)
        rows = conn.execute(f'SELECT * FROM "{table}" WHERE {where} ORDER BY rowid DESC LIMIT {ROWS + 1}'
                            if _has_rowid(conn, table) else f'SELECT * FROM "{table}" WHERE {where} LIMIT {ROWS + 1}',
                            who * len(columns)).fetchall()
        if len(rows) > ROWS:
            more.append(table)
        if rows:
            hidden = LEFT_OUT.get(table, ())
            data[table] = [{k: _value(v) for k, v in clean(table, r).items() if k not in hidden} for r in rows[:ROWS]]
    return data, more


def _has_rowid(conn: sqlite3.Connection, table: str) -> bool:
    try:
        conn.execute(f'SELECT rowid FROM "{table}" LIMIT 1')
        return True
    except sqlite3.OperationalError:
        return False
