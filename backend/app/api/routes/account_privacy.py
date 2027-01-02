"""Customer privacy actions that really work (no mock workflows).

* GET  /api/me/export  -- everything ASKODOX stores against the signed-in
  user's id, as JSON (listings, requests/orders, requirements, referrals,
  rewards, subscriptions...). Found generically across the database by the
  user-id columns, so new features are included automatically.
* DELETE /api/me       -- delete the account (explicit confirmation):
  listings are taken down, open requirements closed, and every session
  issued before now stops working. Orders already made with another person
  stay on record for them (and for fraud/dispute duties) -- stated plainly
  in the app before the user confirms.
"""
from __future__ import annotations

import re
import sqlite3
import time
from typing import Callable, Optional
from contextlib import closing

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import rate_limit

router = APIRouter(prefix="/api/me", tags=["privacy"])

_USER_COLUMNS = ("user_id", "app_user_id", "seller_user_id", "buyer_user_id", "owner_user_id",
                 "provider_user_id", "referrer_user_id", "referred_user_id", "participant_user_id",
                 "requester_user_id", "responder_user_id")
# Internal/staff tables are not the customer's data export.
_SKIP_TABLES = {"flow_traces", "admin_audit_log", "admin_staff", "admin_notifications", "feature_flags",
                "integration_checks", "growth_api_usage", "account_deletions",
                # A staff person's note about a customer's complaints: told to nobody (owner 2026-12-26), so never here.
                "pos_fair_clears"}
_SECRET_COLUMNS = {"token", "password", "otp", "otp_hash", "secret", "photo_jpeg", "jpeg"}


_SECRET_NAME = re.compile(r"(_hash|_enc|token|secret|passcode|_code|device_key)$")
_PERSON = re.compile(r"(app-phone-)(\d{4,})")


def _is_secret(column: str) -> bool:
    name = column.lower()
    return name in _SECRET_COLUMNS or bool(_SECRET_NAME.search(name))


def _own_row(row: dict, user_id: str) -> dict:
    """The person's own data, without somebody else's number. An account id IS the number, so "export my data" used to
    give the other side's number of every order and request, also before they agreed (full audit 2026-12-28)."""
    mine = user_id.rsplit("-", 1)[-1]

    def hide(m: "re.Match[str]") -> str:
        return m.group(0) if m.group(2) == mine else m.group(1) + "\u2022" * (len(m.group(2)) - 4) + m.group(2)[-4:]

    out = {k: _PERSON.sub(hide, v) if isinstance(v, str) else v for k, v in row.items()}
    if "requester_user_id" in row and row["requester_user_id"] != user_id and not row.get("contact_shared"):
        out.pop("delivery_address", None)  # shown only after the person said yes
    return out


def _db(request: Request) -> str:
    return request.app.state.container.settings.database_path


def _ensure(conn) -> None:
    conn.execute("CREATE TABLE IF NOT EXISTS account_deletions (user_id TEXT PRIMARY KEY, deleted_at INTEGER NOT NULL)")


def deleted_before(database_path: str, user_id: str, issued_at: int) -> bool:
    # Runs on EVERY signed request (session revocation): the worker thread's own connection, table made only when
    # missing (a CREATE per request took SQLite's write lock; owner 2026-12-10, speed fix 1).
    from app.database.reader import read_conn

    conn = read_conn(database_path)
    query = "SELECT deleted_at FROM account_deletions WHERE user_id=?"
    try:
        row = conn.execute(query, (user_id,)).fetchone()
    except sqlite3.OperationalError:
        _ensure(conn)
        row = conn.execute(query, (user_id,)).fetchone()
    return bool(row) and issued_at <= int(row[0])


def _user_tables(conn) -> list[tuple[str, list[str]]]:
    found = []
    for (table,) in conn.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall():
        if table in _SKIP_TABLES or table.startswith("sqlite_"):
            continue
        columns = [row[1] for row in conn.execute(f'PRAGMA table_info("{table}")').fetchall()]
        user_cols = [c for c in columns if c in _USER_COLUMNS]
        if user_cols:
            found.append((table, user_cols))
    return found


class PushTokenRequest(BaseModel):
    token: str = Field(min_length=20, max_length=4096)
    platform: str = "android"


@router.post("/push-token")
def register_push_token(payload: PushTokenRequest, request: Request) -> dict:
    """This phone's FCM token, so request updates reach it in the
    background (only sent when push is configured on the server)."""
    from app.services.push_service import push_service

    user_id = _authenticated_app_user(request)
    service = push_service(request.app.state.container)
    service.register(user_id, payload.token.strip(), payload.platform)
    return {"registered": True, "push_configured": service.configured}


@router.delete("/push-token")
def remove_push_tokens(request: Request) -> dict:
    from app.services.push_service import push_service

    push_service(request.app.state.container).unregister(_authenticated_app_user(request))
    return {"removed": True}


class NotificationSettingsRequest(BaseModel):
    enabled: bool = True
    muted: list[str] = Field(default_factory=list, max_length=10)


@router.get("/notification-settings")
def get_notification_settings(request: Request) -> dict:
    from app.services.push_service import push_service

    return push_service(request.app.state.container).prefs(_authenticated_app_user(request))


@router.put("/notification-settings")
def put_notification_settings(payload: NotificationSettingsRequest, request: Request) -> dict:
    """The app's Notifications switches; background pushes obey them."""
    from app.services.push_service import push_service

    return push_service(request.app.state.container).set_prefs(
        _authenticated_app_user(request), enabled=payload.enabled, muted=payload.muted)


@router.get("/export")
def export_my_data(request: Request) -> dict:
    user_id = _authenticated_app_user(request)
    # It reads every table of the database: a few times a day is plenty for a person, and a script gets no further.
    rate_limit.check_key(user_id, "my_data", limit=10, window_seconds=86_400,
                         words="You have downloaded your data many times today. Please try again tomorrow.")
    from app.services import account_export
    from app.services.field_crypt import open_

    def clean(table: str, row: sqlite3.Row) -> dict:
        return _own_row({k: open_(row[k]) for k in row.keys() if not _is_secret(k)}, user_id)

    with closing(sqlite3.connect(_db(request))) as conn:
        conn.row_factory = sqlite3.Row
        data, more = account_export.collect(conn, user_id, dict(_user_tables(conn)), clean)
    # "more": tables with older rows than the newest 500 given here; before 2026-12-28 they were cut without a word.
    return {"user_id": user_id, "exported_at": int(time.time()), "data": data, "more": more}


@router.delete("")
def delete_my_account(request: Request, confirm: str = "") -> dict:
    """DELETE /api/me?confirm=DELETE (the typed confirmation from the app)."""
    user_id = _authenticated_app_user(request)
    if confirm.strip().upper() != "DELETE":
        raise HTTPException(status_code=422, detail="Type DELETE to confirm account deletion")
    report = getattr(request.app.state.container, "usage_report", None)
    if report is not None:
        report.forget(user_id)
    from app.services.push_service import push_service

    def tell(who: str, title: str, body: str, route: str, key: str) -> None:
        push_service(request.app.state.container).notify_async(who, title=title, body=body, route=route, event_key=f"{key}:{who}")

    return erase_account(_db(request), user_id, tell)


def erase_account(db_path: str, user_id: str, tell: Optional[Callable[..., None]] = None) -> dict:
    """Everything "Delete account" removes for one person (also used by the owner's test reset, test_reset.py)."""
    now = int(time.time())
    done: dict[str, int] = {}
    try:  # QR print: the person's files leave the disk at once (own connection, before the rest)
        from app.services.pos_print import erase_user_files

        done["print_files_removed"] = erase_user_files(db_path, user_id)
    except Exception:
        pass
    with closing(sqlite3.connect(db_path)) as conn:
        _ensure(conn)
        # EVERY table, not only those _user_tables names: a table that calls the person "customer_user", "owner" or
        # "caller" was never found there, so its lines below had never run (2026-12-27).
        tables = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        if "seller_products" in tables:
            done["listings_removed"] = conn.execute(
                "UPDATE seller_products SET active=0 WHERE seller_user_id=? AND active=1", (user_id,)).rowcount
        if "universal_need_offer_records" in tables:
            done["requirements_closed"] = conn.execute(
                "UPDATE universal_need_offer_records SET status='CLOSED' WHERE user_id=? AND status='ACTIVE'",
                (user_id,)).rowcount
        if "user_profiles" in tables:
            conn.execute("DELETE FROM user_profiles WHERE user_id=?", (user_id,))  # name, photo, addresses
        if "catalog_item_photos" in tables:
            conn.execute("DELETE FROM catalog_item_photos WHERE seller_user_id=?", (user_id,))
        if "push_tokens" in tables:
            conn.execute("DELETE FROM push_tokens WHERE user_id=?", (user_id,))  # no more notifications
        if "push_prefs" in tables:
            conn.execute("DELETE FROM push_prefs WHERE user_id=?", (user_id,))
        for ride_table, col in (("trip_cancel_fees", "customer"), ("trip_cancel_fees", "partner_user"),
                                ("trip_sos", "by_user"), ("trip_shares", "customer"), ("trip_checks", "customer"),
                                ("trip_ends", "customer"), ("trip_share_no", "customer"),
                                ("trip_cancel_whys", "customer"), ("trip_cancel_whys", "partner_user"),
                                ("partner_pay_when", "user_id")):
            if ride_table in tables:  # rides safety (2026-12-22): fees, SOS rows, shared links, ride checks
                conn.execute(f"DELETE FROM {ride_table} WHERE {col}=?", (user_id,))
        if "flow_progress" in tables:  # the manager agent's setup asks go with the account
            conn.execute("DELETE FROM flow_progress WHERE user_id=?", (user_id,))
        for owned_table in ("user_devices", "ptt_members"):
            if owned_table in tables:  # paired devices / push-to-talk memberships go with the account
                conn.execute(f"DELETE FROM {owned_table} WHERE app_user_id=?", (user_id,))
        if "pos_members" in tables:  # POS staff access ends; the shop's issued invoices stay (tax records)
            done["pos_memberships_ended"] = conn.execute(
                "UPDATE pos_members SET active=0, app_user_id=NULL WHERE app_user_id=?", (user_id,)).rowcount
        from app.services.page_feedback import erase_in as erase_page_feedback

        from app.services.usage_report import erase_in as erase_usage

        erase_usage(conn, user_id)  # how much / which kind of work they used (counts)
        from app.services.ai_usage_meter import erase_in as erase_cost_book

        erase_cost_book(conn, user_id)  # what the AI's work for them cost us
        from app.services.company_agents import erase_in as erase_company_reports

        erase_company_reports(conn, user_id)  # our night reports about their shops, photos they allowed in our posts
        from app.services.answer_checker import erase_in as erase_answer_checks

        erase_answer_checks(conn, user_id)  # a tester's chat turns kept to check the answers
        from app.services.answer_again import erase_in as erase_asked_again

        erase_asked_again(conn, user_id)  # the same turns, kept to ask a repaired mistake again
        from app.services.shopkeeper_talk import erase_in as erase_shopkeeper_talks

        erase_shopkeeper_talks(conn, user_id)  # demo shop talks of testers
        from app.services.poster_shop import erase_in as erase_last_poster

        erase_last_poster(conn, user_id)  # the words of the last poster
        from app.services.kept_papers import erase_in as erase_kept_papers

        erase_kept_papers(conn, user_id)  # their OP slips, tickets, bills
        from app.services.cloth_view import erase_in as erase_cloth_views

        erase_cloth_views(conn, user_id)  # sarees they turned into a 360 view
        from app.services.advisor_desk import erase_in as erase_advisor_desk

        erase_advisor_desk(conn, user_id)  # insurance / card leads this person gave, and an advisor's own desk + papers
        from app.services.online_plans import erase_in as erase_talk_days

        erase_talk_days(conn, user_id)  # how many AI answers they had each day
        from app.services.demand_real import erase_in as erase_demand

        erase_demand(conn, user_id)  # estimates of works at home, his visit amount, words told in a job
        from app.services.fair_deal import erase_in as erase_fair

        erase_fair(conn, user_id)  # what they said about an order, their photos, any mark
        from app.services.call_back import erase_in as erase_call_backs

        erase_call_backs(conn, user_id)  # which of their troubles we called about
        from app.services.order_care import erase_in as erase_order_care

        erase_order_care(conn, user_id)  # their words about a troubled order; an open case ends
        from app.services.forget_places import erase_in as erase_order_places
        from app.services.pos_delivery_jobs import erase_in as erase_fetch_places

        erase_order_places(conn, user_id)  # home address + map point on orders that are over (running ones: periodic job)
        erase_fetch_places(conn, user_id)  # a delivery person on the way to fetch their return
        from app.services.pos_returns import erase_in as erase_return_places

        erase_return_places(conn, user_id)  # where their returned things were to be picked up
        from app.services.shop_follows import erase_in as erase_shop_places

        erase_shop_places(conn, user_id)  # where their shops stand on the map (often a home)
        from app.services.video_files import erase_in as erase_videos

        erase_videos(conn, user_id)  # videos they put into the app; the files go right after (below)
        from app.services.item_reels import erase_in as erase_item_reels

        erase_item_reels(conn, user_id)  # the short reels of the items of their shops
        from app.services.turn_view import erase_in as erase_item_turns

        erase_item_turns(conn, user_id)  # their items seen from all sides
        from app.services.reel_machine import erase_in as erase_reels

        erase_reels(conn, user_id)  # auto reels: the plan (it went on by itself), its photos and videos
        from app.services.availability_watch import erase_in as erase_watches

        erase_watches(conn, user_id)  # "tell me when it is there"
        from app.services.workforce import erase_in as erase_workforce

        waiting = erase_workforce(conn, user_id)  # a worker's card, papers and place; the address on work they hired
        from app.services.runs_out import erase_in as erase_runs_out

        erase_runs_out(conn, user_id)  # how long a shop's goods last them; their "no messages" stays as a mark
        from app.services.shop_talk import erase_in as erase_shop_talks

        erase_shop_talks(conn, user_id)  # the last words of a shop talk
        erase_page_feedback(conn, user_id)  # page advice, photos / videos, tester group
        if "fin_callbacks" in tables:  # finance call-back requests (they hold the number) go with the account
            conn.execute("DELETE FROM fin_callbacks WHERE user_id=?", (user_id,))
        for own_table in ("phone_health_reports", "automation_dismissals", "guide_facts", "guide_sessions", "guide_reminder_dismissals",
                          "guide_feature_waiters", "me_due_reminders", "prepared_offers", "buyer_cart_items", "buyer_baskets", "buddy_uses", "ondc_orders", "ondc_txns",
                          "notice_deliveries", "notice_asks"):
            if own_table in tables:  # phone reports the person sent + the cards they put away go with the account
                conn.execute(f"DELETE FROM {own_table} WHERE user_id=?", (user_id,))
        if "notices" in tables:  # offers the person sent (words + picture)
            conn.execute("DELETE FROM notices WHERE sender=?", (user_id,))
            conn.execute("DELETE FROM notice_deliveries WHERE sender=?", (user_id,))
        if "pos_service_photos" in tables:  # wave 2: the person's ask photos / print files and old-phone photos go
            conn.execute("DELETE FROM pos_service_photos WHERE (stage IN ('ask', 'file') AND owner_kind = 'job' AND"
                         " owner_id IN (SELECT id FROM pos_jobs WHERE customer_user = ?)) OR (owner_kind = 'exchange'"
                         " AND owner_id IN (SELECT id FROM pos_exchange_requests WHERE user_id = ?))", (user_id, user_id))
        for own_table in ("me_measurements", "pos_exchange_requests"):  # tailoring measurements, exchange asks
            if own_table in tables:
                conn.execute(f"DELETE FROM {own_table} WHERE user_id=?", (user_id,))
        if "pos_jobs" in tables:  # the shop keeps its job card; the person's address and measurement copy leave it
            pos_job_cols = {r[1] for r in conn.execute("PRAGMA table_info(pos_jobs)")}
            if "measurements" in pos_job_cols:
                conn.execute("UPDATE pos_jobs SET measurements = '', pickup_addr = '' WHERE customer_user = ?", (user_id,))
            if "pickup_lat" in pos_job_cols:
                conn.execute("UPDATE pos_jobs SET pickup_lat = NULL, pickup_lng = NULL WHERE customer_user = ?", (user_id,))
        if "rx_requests" in tables:  # wave 2B: prescription photos, the asks and the shops' replies go with the account
            conn.execute("DELETE FROM rx_photos WHERE request_id IN (SELECT id FROM rx_requests WHERE user_id=?)", (user_id,))
            conn.execute("DELETE FROM rx_targets WHERE request_id IN (SELECT id FROM rx_requests WHERE user_id=?)",
                         (user_id,))
            done["prescriptions_removed"] = conn.execute("DELETE FROM rx_requests WHERE user_id=?", (user_id,)).rowcount
        if "cl_posts" in tables:  # wave 2B: the person's own posts (photos, chats, visits, reports) and their chats go
            own = "SELECT id FROM cl_posts WHERE user_id=?"
            conn.execute(f"DELETE FROM cl_messages WHERE thread_id IN (SELECT id FROM cl_threads WHERE post_id IN ({own})"
                         " OR buyer_user=?)", (user_id, user_id))
            for child in ("cl_threads", "cl_photos", "cl_visits", "cl_reports"):
                conn.execute(f"DELETE FROM {child} WHERE post_id IN ({own})", (user_id,))
            conn.execute("DELETE FROM cl_threads WHERE buyer_user=?", (user_id,))
            conn.execute("DELETE FROM cl_messages WHERE from_user=?", (user_id,))
            conn.execute("DELETE FROM cl_visits WHERE buyer_user=?", (user_id,))
            conn.execute("DELETE FROM cl_reports WHERE user_id=?", (user_id,))
            done["posts_removed"] = conn.execute("DELETE FROM cl_posts WHERE user_id=?", (user_id,)).rowcount
        if "family_list_members" in tables:  # family shopping list: the person leaves; the others keep the list
            from app.services.family_lists import FamilyLists

            conn.commit()
            FamilyLists(db_path).delete_user(user_id)
        if "svc_requests" in tables:  # recharge / bill requests: saved numbers go, requests lose the number
            from app.services.assisted_services import AssistedServices

            conn.commit()
            AssistedServices(db_path).delete_user(user_id)
        if "fu_plans" in tables:  # follow-up plans: the person's plans stop and lose the number
            from app.services.followup_plans import FollowUpPlans
            from app.services.pos_store import PosStore

            conn.commit()
            FollowUpPlans(PosStore(db_path)).delete_user(user_id)
        if "hk_tokens" in tables:  # hospital tokens / prescriptions lose the person's number; allergies go
            from app.services.hospital_kit import HospitalKit
            from app.services.pos_store import PosStore

            conn.commit()
            HospitalKit(PosStore(db_path)).delete_user(user_id)
        if "ask_links" in tables:  # AI ask links the person sent + every reply in them go with the account
            conn.execute("DELETE FROM ask_link_turns WHERE token IN (SELECT token FROM ask_links WHERE owner=?)",
                         (user_id,))
            conn.execute("DELETE FROM ask_links WHERE owner=?", (user_id,))
        if "skills" in tables:  # Skill Engine: the person's own skills + their runs (ready skills for all hold nothing personal)
            conn.execute("DELETE FROM skill_runs WHERE skill_id IN (SELECT id FROM skills WHERE owner=?)", (user_id,))
            conn.execute("DELETE FROM skills WHERE owner=?", (user_id,))
        if "auto_dub_voices" in tables:  # the cloned voice goes (here and at ElevenLabs) + any waiting videos
            from app.services.auto_dub import AutoDub

            conn.commit()
            dub = AutoDub(db_path)
            dub.delete_voice(user_id)
            dub.delete_user_jobs(user_id)
        if "own_pets" in tables:  # the pet's photo and its videos
            from app.services.pet_videos import PetVideos

            conn.commit()
            PetVideos(db_path).erase_user(user_id)
        if "app_calls" in tables:  # in-app call records + call settings go with the account
            for sql in ("DELETE FROM app_call_ice WHERE call_id IN (SELECT id FROM app_calls WHERE caller=? OR callee=?)",
                        "DELETE FROM app_calls WHERE caller=? OR callee=?"):
                conn.execute(sql, (user_id, user_id))
            conn.execute("DELETE FROM app_call_settings WHERE user_id=?", (user_id,))
        if "paymail_addresses" in tables:  # ASKODOX payment mail: address, mail events and blocks go with the account
            for table in ("paymail_addresses", "paymail_events", "paymail_blocked"):
                conn.execute(f"DELETE FROM {table} WHERE user_id=?", (user_id,))
        if "payalert_shape_votes" in tables:  # shared bank-SMS wording: this person's answers go with the account
            from app.services.payment_shapes import person_key

            conn.execute("DELETE FROM payalert_shape_votes WHERE person=?", (person_key(user_id),))
        if "mentor_notes" in tables:  # ASKODOX Mentor answers + choices go with the account
            conn.execute("DELETE FROM mentor_notes WHERE user_id=?", (user_id,))
            conn.execute("DELETE FROM mentor_weekly_pushes WHERE user_id=?", (user_id,))
        if "signup_interviews" in tables:  # the sign-up interview talk goes with the account
            conn.execute("DELETE FROM signup_interviews WHERE user_id=?", (user_id,))
        if "early_access_unlocks" in tables:  # pages the interview opened for this person
            conn.execute("DELETE FROM early_access_unlocks WHERE user_id=?", (user_id,))
        if "conversation_backups" in tables:  # chat history backup goes with the account
            conn.execute("DELETE FROM conversation_backups WHERE user_id=?", (user_id,))
        for memory_table in ("profile_memory_items", "profile_memory_history", "profile_memory_settings",
                             "profile_memory_facts", "read_script", "read_letters", "spoken_languages", "home_lines"):
            if memory_table in tables:  # conversation memory goes with the account
                conn.execute(f"DELETE FROM {memory_table} WHERE user_id=?", (user_id,))
        for team_table in ("work_team_members", "work_team_steps"):
            if team_table in tables:  # Work Mode team: the person leaves; the others keep their team
                conn.execute(f"DELETE FROM {team_table} WHERE user_id=?", (user_id,))
        conn.execute("INSERT OR REPLACE INTO account_deletions(user_id, deleted_at) VALUES(?,?)", (user_id, now))
        conn.commit()
    try:  # the video files leave the disk now, the bucket with the next run of the media job
        from app.services.media_store import forget_marked

        forget_marked(db_path)
    except Exception:
        pass
    for notice in waiting if tell else ():  # somebody was waiting for this person
        try:
            tell(*notice)
        except Exception:
            pass
    return {"deleted": True, **done,
            "kept": "Orders already made with another person stay on record for them."}
