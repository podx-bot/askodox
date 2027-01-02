"""What the server throws away by itself, and when (full audit 2026-12-28).

The database, its backups, videos and voice files share one small disk. Notes and logs grew for ever; other things were
promised to go after a day or a month but went only when somebody used the same feature again. Now ONE list says it:

* ``CLEAN``  table -> the time column and the days a row stays. Each rule that is about a person names the line of the
  Privacy Center (``data_notices.RETENTION``) that tells it; the days must be in that line (tests/test_audit_space.py).
* ``KEPT``   tables with a log-like name that stay, and why. Money, bills, dues, stock, payments and "who changed what"
  are always here, never in ``CLEAN``.
* ``OWN``    tables whose own module removes old rows, when it is used or in its own job.

A new table whose name says log / event / sent / history ... must be in one of the three, or the guard test fails.
Rows go in small groups, so a shop that saves a bill at that moment never waits.
"""
from __future__ import annotations

import os
import sqlite3
import threading
import time
from collections import Counter
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, NamedTuple, Tuple

from app.services import (answer_library, camera_work, cloth_view, kept_papers, media_store, nothing_found, pos_attendance,
                          pos_delivery_jobs, pos_pack_check, pos_returns, shop_talk, shopkeeper_talk, volume)
from app.services.brave_web_search_provider import STALE_MAX_AGE, STALE_MAX_ROWS

IST = timezone(timedelta(hours=5, minutes=30))
EVERY_S = 2 * 3600    # one round this often; the first a few minutes after a start, when the first rush is over
FIRST_AFTER_S = 300
GROUP = 5000          # rows of one step
STEPS = 40            # steps of one table in one run; the rest goes with the next run
BIG_STAFF_PHOTO = 600 * 1024
SET_ASIDE_DAYS = 14   # time enough to look for what a restore lost


class Rule(NamedTuple):
    table: str
    column: str       # when the row was made; "" = only ``where`` decides
    days: float
    notice: str = ""  # the line of data_notices.RETENTION that tells it; "" = nothing about a person in it
    where: str = ""   # one more condition


CLEAN: Tuple[Rule, ...] = (
    # A year and a bit: staff pages look back up to 365 days.
    Rule("pf_events", "at", 400, "app_records"),
    Rule("ai_usage_user_daily", "day", 400, "app_records"),
    Rule("ai_cost_days", "day", 400, "app_records"),
    Rule("ai_cost_hours", "day", 800),  # sums of an hour, nobody in them: this year beside the last
    Rule("video_events", "created_at", 400, "app_records"),
    Rule("shop_ready_runs", "at", 30),  # one row a shop: is its list being made now
    Rule("growth_events", "created_at", 400, "app_records"),
    Rule("demand_alerts", "sent_at", 400, "app_records"),
    Rule("pf_promo_deliveries", "at", 400, "app_records"),
    Rule("radio_usage", "day", 400, "app_records"),
    Rule("discovery_daily", "day", 400),
    Rule("companion_guide_metrics", "day", 400),
    Rule("outside_demand", "day", 400),
    Rule("product_page_clicks", "day", 400),
    Rule("shop_link_counts", "day", 400),
    Rule("app_count_days", "day", 400),
    Rule("company_meeting_days", "day", 400),
    Rule("pf_record_history", "at", 365, "app_records"),
    Rule("affiliate_product_history", "at", 365),
    Rule("pos_runs_out", "at", 400, "runs_out"),
    # Half a year.
    Rule("push_sent", "sent_at", 180, "sent_notes"),
    Rule("app_calls", "created_at", 180, "sent_notes"),
    Rule("universal_notifications", "created_at", 180, "sent_notes"),
    Rule("want_asks", "at", 180, "sent_notes"),
    Rule("scheduled_task_deliveries", "created_at", 180, "sent_notes"),
    Rule("no_match_events", "created_at", 180, "sent_notes"),
    Rule("image_studio_uses", "created_at", 180, "sent_notes"),
    Rule("match_notifications", "created_at", 180, "sent_notes"),
    Rule("user_correction_audit", "created_at", 180, "sent_notes"),
    Rule("automation_log", "at", 180, "sent_notes"),
    Rule("pos_runs_out_made", "day", 180, "runs_out"),
    Rule("kept_papers", "at", kept_papers.KEEP_DAYS, "kept_papers"),
    Rule("counter_camera_asks", "at", 180),
    Rule("pos_bill_timing", "at", 180),
    Rule("pos_report_sends", "local_date", 180),
    Rule("demand_intelligence_signals", "created_at", 180),
    Rule("admin_incident_history", "last_seen", 180),
    Rule("fin_misses", "last_at", 180),
    # Three months.
    Rule("in_app_deal_notifications", "created_at", 90, "old_notifications"),
    Rule("talk_messages", "created_at", 90, "old_notifications",
         # the newest of a room stays (the next message counts on from it); a report nobody looked at keeps its message
         "seq < (SELECT MAX(m.seq) FROM talk_messages m WHERE m.room_id = talk_messages.room_id) AND id NOT IN"
         " (SELECT message_id FROM talk_reports WHERE status = 'OPEN')"),
    Rule("inbound_messages", "created_at", 90, "old_notifications"),
    Rule("delivery_statuses", "created_at", 90, "old_notifications"),
    Rule("conversation_observability", "created_at", 90, "old_notifications"),
    Rule("external_commerce_events", "created_at", 90, "old_notifications"),
    Rule("dispatch_runs", "updated_at", 90, "old_notifications"),
    Rule("admin_notifications", "created_at", 90),
    Rule("cc_healing_log", "created_at", 90),
    Rule("pos_att_photos", "created_at", pos_attendance.PHOTO_KEEP_DAYS, "attendance_photos"),
    Rule("pos_return_photos", "created_at", pos_returns.PHOTO_KEEP_DAYS, "order_photos"),
    Rule("pos_camera_work_log", "at", camera_work.LOG_DAYS, "camera_work"),
    # A month or two.
    Rule("insurer_numbers", "fetched_at", 60),
    Rule("counter_camera_daily", "day", 60),
    Rule("pos_camera_work_daily", "day", 60),
    Rule("pos_bill_auto_days", "day", 60),
    Rule("pos_due_auto_days", "day", 60),
    Rule("pos_due_owner_days", "day", 60),
    Rule("item_name_calls", "day", 60),
    Rule("item_name_meant", "at", 30),
    Rule("pos_table_sits", "sat_at", 30),
    Rule("pos_route_cache", "at", pos_delivery_jobs.ROUTE_DAYS),
    Rule("radio_area_cache", "fetched_at", 30),
    Rule("similar_item_names", "at", nothing_found.NAME_KEEP_DAYS),
    Rule("answer_library", "saved_at", answer_library.KEEP_DAYS, "answer_library"),
    Rule("shopkeeper_talks", "updated_at", shopkeeper_talk.KEEP_DAYS, "shopkeeper_talk"),
    Rule("cloth_views", "created_at", cloth_view.KEEP_DAYS, "cloth_views"),
    Rule("pos_pack_photos", "created_at", pos_pack_check.KEEP_DAYS, "order_photos"),
    Rule("ask_links", "expires_at", 30, "ask_links"),
    Rule("ask_link_turns", "", 30, "ask_links", "token NOT IN (SELECT token FROM ask_links)"),
    # Days and hours.
    Rule("search_last_good", "fetched_at", STALE_MAX_AGE.days),
    Rule("shop_bill_reads", "at", shop_talk.READ_DAYS, "shop_talk"),
    Rule("worker_tracking_updates", "created_at", 1, "ride_safety"),
    Rule("wf_doc_codes", "expires_at", 1),
    Rule("pos_camera_work_reels", "made_at", camera_work.REEL_HOURS / 24, "camera_work"),
    Rule("pos_video_clip_drafts", "made_at", 3 / 24),
    Rule("shop_talks", "at", shop_talk.FRESH_S / 86400, "shop_talk"),
    Rule("company_meetings_open", "until", 0),
    # What a task without a signed-in person wrote before 2026-12-28 (scheduled_task_service.py): of no use to anybody.
    Rule("scheduled_task_deliveries", "", 0, "", "task_id NOT IN (SELECT id FROM scheduled_tasks WHERE signed = 1)"),
    # No time of its own: the last 2,000 trips keep where they go; an older trip is long over.
    Rule("trip_targets", "", 0, "", "rowid < (SELECT MAX(rowid) FROM trip_targets) - 2000"),
)

_MONEY = "money: who paid what, what was agreed, what was sent to a payment company"
_WHO = "who changed what: needed to answer a complaint"
_THEIRS = "the person's own words or things; they go when the person removes them or the account"
_ONCE = "remembers that something was done once; one small row, and without it the person is asked or told again"
_FEW = "a handful of rows a day at most, or one per person / item"
KEPT: Dict[str, str] = {
    **dict.fromkeys(("billing_events", "escrow_events", "pf_payment_events", "partner_conversion_events",
                     "partner_revenue_events", "revenue_daily_rollup", "sponsored_events", "sponsored_search_daily",
                     "pos_provider_webhook_events", "pos_day_close", "pos_unpaid_asks", "svc_events", "shop_plan_uses",
                     "ai_credit_first_day", "ai_usage_prices", "street_vendor_alert_ledger", "pos_drafts", "ai_credit_ledger",
                     "business_ledger_entries", "pf_ledger", "pos_ledger", "pos_supplier_ledger"), _MONEY),
    **dict.fromkeys(("admin_audit_log", "admin_action_runs", "pos_audit", "pos_product_history", "pf_state_history", "kyc_events",
                     "support_escalation_history", "mobility_reports", "pos_desk_events", "talk_reports"), _WHO),
    **dict.fromkeys(("order_messages", "in_app_deal_messages", "video_messages", "video_reports", "profile_memory_history",
                     "cl_messages", "cl_photos", "cl_reports", "reel_drafts", "reel_plan_photos", "catalog_item_photos",
                     "pos_product_photos", "pos_item_photos", "pos_product_clips", "pos_product_turns", "pos_review_photos", "pos_service_photos", "growth_catalog_drafts",
                     "greeting_log", "read_letters", "spoken_languages", "reel_plans", "reel_switch"), _THEIRS),
    **dict.fromkeys(("fu_nudges", "pos_rating_asks", "pos_warranty_sent", "pos_alert_share_asks", "reengagement_alerts",
                     "seller_interest_deliveries", "page_feedback_seen", "mentor_weekly_pushes", "staff_call_scrubbed",
                     "staff_call_shops", "staff_call_pending", "staff_call_days", "pos_runs_out_asked", "pos_no_messages"), _ONCE),
    **dict.fromkeys(("ai_usage_daily", "growth_api_usage", "api_billing_alerts", "ops_link_looks", "shop_activity_days",
                     "studio_voice_cache", "supply_gaps", "svc_demand", "owner_otp_codes", "app_call_settings", "test_runs",
                     "pos_alert_devices", "pos_alert_listen", "pos_alert_settings", "pos_alert_share", "pos_report_settings",
                     "pos_selfshop_codes", "pos_work_status", "proactive_alert_preferences", "company_photo_ok",
                     "counter_camera_names", "item_name_learned", "item_name_words"), _FEW),
    # Work that is asked for and done: an order, a delivery, a repair -- not a log.
    **dict.fromkeys(("delivery_jobs", "employer_jobs", "local_mobility_jobs", "pos_dlv_jobs", "pos_dlv_asks", "pos_jobs",
                     "pos_print_jobs"), "work that was asked for and done, with its money"),
}
OWN: Dict[str, str] = {
    "app_call_ice": "app_calls.py", "app_integrity_reports": "app_integrity.py", "buddy_uses": "buddy.py",
    "call_backs": "call_back.py", "camera_ai_alerts": "camera_ai.py", "camera_ai_codes": "camera_ai.py",
    "camera_eye_account_usage": "camera_eyes.py", "camera_eye_alerts": "camera_eyes.py", "camera_eye_relay": "camera_eyes.py",
    "camera_eye_table_calls": "camera_eyes.py", "camera_eye_usage": "camera_eyes.py", "camera_plan_looks": "camera_eyes.py",
    "camera_gate_days": "gate_check.py", "camera_job_item_sends": "camera_jobs.py", "camera_job_red_sends": "camera_jobs.py",
    "camera_job_sends": "camera_jobs.py", "shop_camera_reads": "camera_jobs.py", "cc_healing_bypass": "self_healing.py",
    "answer_again": "answer_again.py", "answer_checks": "answer_checker.py", "company_reports": "company_agents.py", "discovery_events": "tidy_up.py", "eye_reports": "eye_reports.py",
    "flow_traces": "command_center_repository.py", "result_diagnostics": "result_orchestrator.py",
    "hits": "shared_memory.py", "kept": "shared_memory.py",
    "notice_asks": "notice_offers.py", "notice_deliveries": "notice_offers.py", "ondc_messages": "buyer.py",
    "ops_alerts": "ops_alerts.py", "outbound_clicks": "outbound_clicks.py", "outbound_daily": "outbound_clicks.py",
    "own_bill_days": "own_bills.py", "paymail_events": "paymail.py", "phone_health_reports": "phone_health.py",
    "pos_alert_deliveries": "pos_payment_alerts.py", "pos_payment_events": "pos_payment_alerts.py",
    "pos_fair_photos": "fair_deal.py", "pos_table_turns": "pos_table_watch.py", "ptt_clips": "push_to_talk.py",
    "radio_audio_cache": "travel_radio.py", "revenue_events": "partner_revenue_repository.py", "rx_photos": "rx_orders.py",
    "server_errors": "ops_alerts.py", "skill_runs": "skill_engine.py", "svc_signal_reports": "assisted_services.py",
    "talk_days": "online_plans.py", "test_mode_events": "test_diagnostics.py", "test_run_results": "test_runs.py",
    "trip_photos": "trip_live.py", "usage_days": "usage_report.py", "usage_minutes": "usage_report.py",
}
DISCOVERY_DAYS = 60   # one row per search and source; after that one number a day (``discovery_daily``) for staff pages


def _tables(conn: sqlite3.Connection) -> Dict[str, Dict[str, str]]:
    names = [r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")]
    wanted = {rule.table for rule in CLEAN} | {"discovery_events", "app_calls", "shop_posts"}
    return {n: {r[1]: str(r[2]).upper() for r in conn.execute(f'PRAGMA table_info("{n}")')} for n in names if n in wanted}


def _before(rule: Rule, kind: str, now: datetime) -> Any:
    """The moment a row must be older than, in the form that column holds: a number, or text (then the day alone is
    compared, which is right for every way a time is written here)."""
    moment = now - timedelta(days=rule.days)
    if kind in ("INTEGER", "REAL", "NUMERIC"):
        return moment.timestamp()
    return moment.date().isoformat() if rule.days >= 1 else moment.isoformat()


def clean_rows(db_path: str, *, now: datetime | None = None, rules: Tuple[Rule, ...] = CLEAN, pause: float = 0.02) -> Dict[str, int]:
    now = now or datetime.now(timezone.utc)
    gone: Dict[str, int] = {}
    with closing(sqlite3.connect(db_path, timeout=20)) as conn:
        tables = _tables(conn)
        for rule in rules:
            columns = tables.get(rule.table)
            if columns is None or (rule.column and rule.column not in columns):
                continue
            where, values = [], []
            if rule.column:
                where.append(f'"{rule.column}" < ?')
                values.append(_before(rule, columns[rule.column], now))
                if columns[rule.column] not in ("INTEGER", "REAL", "NUMERIC"):
                    where.append(f'"{rule.column}" != \'\'')
            still = "".join(f" AND {part}" for part in where)
            if rule.where:
                where.append(f"({rule.where})")
            old = " AND ".join(where)
            try:
                for _step in range(STEPS):
                    # Looked for first, without holding the database: a table of a million rows takes a second to look
                    # through, and a bill must not wait for that second. Then only the rows found, by their number, and only
                    # the time is asked again: ``where`` looks into other tables, and asked for every row it held bills up
                    # for 17 seconds.
                    rows = conn.execute(f'SELECT rowid FROM "{rule.table}" WHERE {old} LIMIT {GROUP}', values).fetchall()
                    if not rows:
                        break
                    count = conn.executemany(f'DELETE FROM "{rule.table}" WHERE rowid = ?{still}',
                                             [(r[0], *values) for r in rows]).rowcount
                    conn.commit()
                    if count > 0:
                        gone[rule.table] = gone.get(rule.table, 0) + count
                    if len(rows) < GROUP:
                        break
                    time.sleep(pause)
            except sqlite3.Error as error:  # one table must never stop the others
                conn.rollback()
                print(f"ASKODOX TIDY UP table={rule.table} error={type(error).__name__}", flush=True)
        for table, count in _special_rows(conn, tables, now).items():
            gone[table] = gone.get(table, 0) + count
    return gone


def _special_rows(conn: sqlite3.Connection, tables: Dict[str, Any], now: datetime) -> Dict[str, int]:
    gone: Dict[str, int] = {}

    def beyond(table: str, look: str, most: int) -> None:
        """Rows past the newest ``most``: looked for first, like above, so no bill waits while pictures are looked through."""
        rows = conn.execute(look, (most,)).fetchall()
        if rows:
            conn.executemany(f'DELETE FROM "{table}" WHERE rowid = ?', [(r[0],) for r in rows])
            conn.commit()
            gone[table] = len(rows)

    if "discovery_events" in tables:
        # The staff page asks "how often did each source answer" for up to a year: a number a day tells it as well.
        conn.execute("CREATE TABLE IF NOT EXISTS discovery_daily (day TEXT NOT NULL, source TEXT NOT NULL, status TEXT NOT NULL,"
                     " n INTEGER NOT NULL, PRIMARY KEY (day, source, status))")
        cut = (now - timedelta(days=DISCOVERY_DAYS)).date().isoformat()
        for _step in range(STEPS):
            oldest = conn.execute("SELECT MIN(created_at) FROM discovery_events").fetchone()[0]
            if not oldest or oldest[:10] >= cut:
                break
            day = oldest[:10]
            rows = conn.execute("SELECT rowid, source, status FROM discovery_events WHERE substr(created_at, 1, 10) = ? LIMIT ?",
                                (day, GROUP)).fetchall()  # a busy day takes several steps
            conn.executemany("INSERT INTO discovery_daily (day, source, status, n) VALUES (?,?,?,?)"
                             " ON CONFLICT (day, source, status) DO UPDATE SET n = n + excluded.n",
                             [(day, source, status, n) for (source, status), n in Counter((r[1], r[2]) for r in rows).items()])
            conn.executemany("DELETE FROM discovery_events WHERE rowid = ?", [(r[0],) for r in rows])
            gone["discovery_events"] = gone.get("discovery_events", 0) + len(rows)
            conn.commit()
    if "app_calls" in tables:
        # How the two phones found each other (their network addresses): of no use once the call is over.
        conn.execute("UPDATE app_calls SET offer = '', answer = '' WHERE created_at < ? AND (offer != '' OR answer != '')",
                     ((now - timedelta(days=1)).isoformat(),))
        conn.commit()
    if "shop_posts" in tables:
        from app.services.shop_follows import POSTS_KEPT

        beyond("shop_posts", "SELECT row FROM (SELECT rowid AS row, ROW_NUMBER() OVER (PARTITION BY business_id ORDER BY"
                             " created_at DESC) AS place FROM shop_posts) WHERE place > ?", POSTS_KEPT)
    if "search_last_good" in tables:
        beyond("search_last_good", "SELECT rowid FROM search_last_good ORDER BY fetched_at DESC LIMIT -1 OFFSET ?", STALE_MAX_ROWS)
    return gone


# ---------------------------------------------------------------------------------------------------- made files --

def _made_files(db_path: str) -> List[Tuple[str, int]]:
    """(folder, seconds a file in it lives): pictures, papers and videos the chat made; their links end after a day."""
    from app.services import diagram_file, document_file, photo_video, presentation_file, sheet_file

    return [(module.folder(db_path), module.KEEP_SECONDS)
            for module in (diagram_file, document_file, sheet_file, presentation_file, photo_video)]


def clean_files(db_path: str, *, now: float | None = None) -> Dict[str, int]:
    now = time.time() if now is None else now
    out = {"files": 0, "bytes": 0}

    def drop(entry: os.DirEntry, older_than: float) -> None:
        try:
            info = entry.stat(follow_symlinks=False)
            if entry.is_file(follow_symlinks=False) and now - info.st_mtime > older_than:
                os.remove(entry.path)
                out["files"] += 1
                out["bytes"] += info.st_size
        except OSError:
            pass

    for folder, seconds in _made_files(db_path):  # only the folder itself: answer_pictures/kept has its own ceiling
        gone = volume.make_way(folder, seconds, now=now)
        out["files"] += gone["files"]
        out["bytes"] += gone["bytes"]
    base, name = os.path.split(os.path.abspath(db_path))
    for entry in list(os.scandir(base)):  # the database that a restored copy took the place of (auto_backup.restore_wished)
        if entry.name.startswith(f"{name}.before-restore-"):
            drop(entry, SET_ASIDE_DAYS * 86400)
    for name in volume.FOLDERS:  # writes that a restart or a full disk cut off
        folder = os.path.join(base, name)
        for entry in list(os.scandir(folder)) if os.path.isdir(folder) else ():
            if ".part" in entry.name:
                drop(entry, 3600)
    return out


def shrink_staff_photos(db_path: str, *, limit: int = 30) -> Dict[str, int]:
    """Item photos staff added before 2026-12-28 were kept as they came from the camera (up to 5 MB). Same name, same link."""
    from app.services import small_picture

    folder = os.path.join(os.path.dirname(os.path.abspath(db_path)), "staff_uploads")
    out = {"photos": 0, "saved": 0}
    with closing(sqlite3.connect(db_path, timeout=20)) as conn:
        for entry in sorted(os.scandir(folder), key=lambda e: e.name) if os.path.isdir(folder) else ():
            if out["photos"] >= limit:
                break
            if not entry.name.lower().endswith((".jpg", ".jpeg")) or entry.stat().st_size <= BIG_STAFF_PHOTO:
                continue
            if media_store.done_once(conn, f"staff_photo:{entry.name}"):
                continue
            with open(entry.path, "rb") as handle:
                old = handle.read()
            new, _mime = small_picture.small(old)
            if len(new) < len(old):
                volume.save_whole(entry.path, new)
                out["saved"] += len(old) - len(new)
            # Once each, also one that is still big: made anew every two hours it would lose a little each time.
            media_store.mark_once(conn, f"staff_photo:{entry.name}")
            conn.commit()
            out["photos"] += 1
    return out


# ------------------------------------------------------------------------------------------- the database file itself --

VACUUM_HOURS = (2, 5)              # India time: nobody makes bills
VACUUM_FROM = 50 * volume.MB       # empty pages worth the trouble
VACUUM_LARGEST = 800 * volume.MB   # a bigger file would hold everybody up for too long


def give_back(db_path: str, *, now: datetime | None = None) -> Dict[str, Any]:
    """Removed rows leave empty pages inside the file; SQLite uses them again but never gives them back. The write-ahead
    file is emptied every run; at night, at most once a week and only when a quarter of the file is empty and the disk has
    room for a second copy, the file is packed once (writers wait those few seconds)."""
    now = now or datetime.now(timezone.utc)
    out: Dict[str, Any] = {}
    with closing(sqlite3.connect(db_path, timeout=20, isolation_level=None)) as conn:
        # Waiting for a slow reader here would keep every bill waiting too: a second at most, the next round does it.
        conn.execute("PRAGMA busy_timeout = 1000")
        out["wal_left"] = conn.execute("PRAGMA wal_checkpoint(TRUNCATE)").fetchone()[1]
        conn.execute("PRAGMA busy_timeout = 20000")
        page, pages, empty = (int(conn.execute(f"PRAGMA {name}").fetchone()[0]) for name in ("page_size", "page_count", "freelist_count"))
        size, free = page * pages, page * empty
        out.update(db=size, empty=free)
        hour = now.astimezone(IST).hour
        if (free < VACUUM_FROM or free * 4 < size or size - free > VACUUM_LARGEST or not VACUUM_HOURS[0] <= hour < VACUUM_HOURS[1]
                or not volume.room_for(db_path, 2 * (size - free))):
            return out
        conn.execute("CREATE TABLE IF NOT EXISTS tidy_marks (name TEXT PRIMARY KEY, value TEXT NOT NULL)")
        last = conn.execute("SELECT value FROM tidy_marks WHERE name = 'packed'").fetchone()
        if last and last[0] > (now - timedelta(days=7)).isoformat():
            return out
        started = time.monotonic()
        conn.execute("VACUUM")
        # Row numbers may be new now, so the pictures are looked through once more (small_picture.shrink_kept).
        conn.execute("DELETE FROM tidy_marks WHERE name LIKE 'small:%'")
        conn.execute("INSERT OR REPLACE INTO tidy_marks VALUES ('packed', ?)", (now.isoformat(),))
        conn.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        out.update(packed=True, seconds=round(time.monotonic() - started, 1),
                   db=page * int(conn.execute("PRAGMA page_count").fetchone()[0]), empty=0)
    return out


# ------------------------------------------------------------------------------------------------------------ the job --

def _own_purges(container: Any) -> List[Tuple[str, Callable[[], Any]]]:
    """Modules that clean up only while somebody uses them: asked here too."""
    from app.services import auto_dub, db_backup, demand_real, explainer, item_reels, push_to_talk, small_picture, turn_view
    from app.services.pos_payment_alerts import PosPaymentAlerts
    from app.services.pos_store import PosStore

    db = container.settings.database_path
    return [("payment_voice", lambda: _payment_voice(PosPaymentAlerts(PosStore(db)))),
            ("voice_clips", lambda: push_to_talk.PushToTalk(db).purge_expired()),
            ("dubbed_videos", lambda: auto_dub.AutoDub(db).purge()),
            ("downloads", db_backup.purge_expired),
            ("stories", lambda: explainer.trim_kept(db)),
            ("item_reels", lambda: item_reels.tidy(db)),
            ("item_turns", lambda: turn_view.tidy(db)),
            ("old_pictures", lambda: small_picture.shrink_kept(db)),
            ("staff_photos", lambda: shrink_staff_photos(db))]


def _payment_voice(alerts: Any) -> None:
    with alerts.store._tx() as conn:
        alerts._purge(conn)


_started, _last_round, _running = time.monotonic(), 0.0, threading.Lock()
_trouble = ""  # what went wrong in the last round, until a round goes well: the owner's alerts read it (ops_alerts.check_jobs)


def run_soon(container: Any) -> Dict[str, Any]:
    """Called by the periodic jobs every few minutes; a round runs beside them, so an order never waits for it."""
    global _last_round
    now = time.monotonic()
    said = {"error": _trouble} if _trouble else {}
    if now - _started < FIRST_AFTER_S or (_last_round and now - _last_round < EVERY_S) or not _running.acquire(blocking=False):
        return {"waits": True, **said}
    _last_round = now

    def work() -> None:
        global _trouble
        try:
            out = run(container)
            _trouble = ", ".join(f"{name} {part['error']}" for name, part in out.items() if isinstance(part, dict) and part.get("error"))
        except Exception as error:  # noqa: BLE001
            _trouble = type(error).__name__
            print(f"ASKODOX TIDY UP stopped error={_trouble}", flush=True)
        finally:
            _running.release()

    threading.Thread(target=work, name="tidy-up", daemon=True).start()
    return {"started": True, **said}


def run(container: Any) -> Dict[str, Any]:
    db = container.settings.database_path
    out: Dict[str, Any] = {}
    for name, work in [("rows", lambda: clean_rows(db)), ("files", lambda: clean_files(db)), *_own_purges(container),
                       ("file", lambda: give_back(db))]:
        try:
            result = work()
            if result:
                out[name] = result
        except Exception as error:  # noqa: BLE001 - one must never stop the others
            out[name] = {"error": type(error).__name__}
    rows, files, file = (out.get(name) or {} for name in ("rows", "files", "file"))
    print(f"ASKODOX TIDY UP rows={sum(n for n in rows.values() if isinstance(n, int))} files={files.get('files', 0)}"
          f" db_mb={file.get('db', 0) // volume.MB} empty_mb={file.get('empty', 0) // volume.MB}"
          f" packed={bool(file.get('packed'))}", flush=True)
    return out
