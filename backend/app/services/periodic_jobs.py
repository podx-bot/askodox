"""Everything the server does by itself, run by three threads of its own (full audit, owner 2026-12-28).

* ``quick``    a person waits for it: an order nobody took, a delivery offer, a payment nobody heard, a camera alarm. Looked
               at every 5 seconds, and never behind anything below.
* ``slow``     reminders, reports, tidying up. The first round after a start is spread over the first minutes.
* ``outside``  asks other websites or the AI: one that answers slowly holds up only this lane.

One thread for all sixty meant: while one website did not answer, no new-order alarm rang. A job that fails is written in the
log (name and kind of error only, never the text: it can hold people's data) at once and then once an hour, is tried again
sooner than its next turn, and ``last_results`` says since when and how often, for the owner's alerts (ops_alerts.py)."""
from __future__ import annotations

import asyncio
import threading
import time
from datetime import datetime, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple

QUICK, SLOW, OUTSIDE, ANY = "quick", "slow", "outside", "any"
# a new job is `slow` unless it is named here
LANE_OF: Dict[str, str] = {
    **{name: QUICK for name in ("dispatch_tick", "desk_escalate", "payalert_missed", "unpaid_watch", "service_requests",
                                "table_watch", "care_tick", "commerce_chief", "camera_eyes_watch", "camera_jobs_tick", "followup_nudges",
                                "ondc_tick", "usage_flush")},
    **{name: OUTSIDE for name in ("feeds", "site_sync", "skill_runs", "correction_agent", "camera_lessons", "selfheal",
                                  "availability", "escrow_release", "company_agents", "customer_links", "answer_again")},
    "ops_alerts": ANY,  # tells the owner that a lane stands still, so whichever lane still moves starts it
}
WAKE = {QUICK: 5.0, SLOW: 15.0, OUTSIDE: 30.0}
FIRST = ("unfinished", "db_backup")  # what the last stop cut off, and the copy of the books: in the first round
SPREAD = 240.0  # the first round of everything that is not quick takes these seconds, one job after the other
SLOW_JOB = 5.0
LOG_AGAIN = 3600.0
TRY_AGAIN = 600.0  # a failed job: after 10 minutes, then 20, 40 ... never later than its own next turn
STUCK = 900.0
PUSH_WAIT = 5.0

Job = Tuple[str, float, Callable[[Any], Any]]


def _utc(at: Optional[float]) -> Optional[str]:
    return None if at is None else datetime.fromtimestamp(at, timezone.utc).isoformat(timespec="seconds")


class PeriodicJobs:
    def __init__(self, container: Any, *, jobs: List[Job] | None = None) -> None:
        self.container = container
        self.jobs = jobs if jobs is not None else default_jobs()
        self._last: Dict[str, float] = {}
        self._results: Dict[str, Any] = {}
        self._now: Dict[str, Tuple[str, float]] = {}  # lane -> (the job running there, since when)
        self.history: Dict[str, Dict[str, Any]] = {}
        self._pick = threading.Lock()
        self._stop = threading.Event()
        self._threads: List[threading.Thread] = []

    # ------------------------------------------------------------------ one round
    def run_once(self, lane: str = "") -> Dict[str, Any]:
        """Every job (of this lane) whose time has come, one after the other."""
        for name, every, job in self.jobs:
            if self._stop.is_set():
                break
            if lane and LANE_OF.get(name, SLOW) not in (lane, ANY):
                continue
            with self._pick:
                now = time.monotonic()
                if now - self._last.get(name, -1e9) < every:
                    continue
                self._last[name] = now
            self._now[lane] = (name, now)
            try:
                result, failed = job(self.container), None
            except Exception as error:  # isolated: the next job still runs
                result, failed = None, type(error).__name__
            finally:
                self._now.pop(lane, None)
            self._note(name, every, result, failed, time.monotonic() - now)
        return self.last_results

    def _note(self, name: str, every: float, result: Any, failed: Optional[str], took: float) -> None:
        told = self.history.setdefault(name, {"last_ok": None, "since": None, "fails": 0, "logged": 0.0})
        at = time.time()
        told["last_run"], told["seconds"] = at, round(took, 1)
        if took >= SLOW_JOB:
            print(f"ASKODOX JOB SLOW: {name} s={took:.0f}", flush=True)
        if failed is None:
            if told["fails"]:
                print(f"ASKODOX JOB WORKS AGAIN: {name} after={told['fails']}", flush=True)
            told.update(last_ok=at, since=None, fails=0, logged=0.0)
            self._results[name] = result
            return
        told["fails"] += 1
        told["since"] = told["since"] or at
        if at - told["logged"] >= LOG_AGAIN:
            told["logged"] = at
            print(f"ASKODOX JOB FAILED: {name} why={failed} times={told['fails']}", flush=True)
        self._results[name] = {"error": failed, "fails": told["fails"], "since": _utc(told["since"]), "last_ok": _utc(told["last_ok"])}
        soon = min(every, TRY_AGAIN * 2 ** min(told["fails"] - 1, 8))
        self._last[name] -= every - soon

    @property
    def last_results(self) -> Dict[str, Any]:
        """job -> what it answered, or ``{"error", "fails", "since", "last_ok"}``. A job that is still running after a quarter
        of an hour is said too: everything behind it waits."""
        out = dict(self._results)
        now = time.monotonic()
        for name, since in list(self._now.values()):
            if now - since >= STUCK:
                told = self.history.get(name) or {}
                out[name] = {"error": "STUCK", "fails": int(told.get("fails") or 0), "running_s": int(now - since),
                             "since": _utc(time.time() - (now - since)), "last_ok": _utc(told.get("last_ok"))}
        return out

    # ------------------------------------------------------------------ the three threads
    def _spread(self) -> None:
        """All of them at once made the first minute after a new version the slowest one."""
        now = time.monotonic()
        later = [(name, every) for name, every, _ in self.jobs if LANE_OF.get(name, SLOW) != QUICK and name not in FIRST]
        for at, (name, every) in enumerate(later):
            self._last.setdefault(name, now - every + 10.0 + SPREAD * at / len(later))

    def start(self) -> None:
        if self._threads:
            return
        self._stop.clear()
        self._spread()
        lanes = [lane for lane in WAKE if any(LANE_OF.get(name, SLOW) == lane for name, _every, _job in self.jobs)]
        self._threads = [threading.Thread(target=self._loop, args=(lane,), name=f"jobs-{lane}", daemon=True) for lane in lanes]
        for thread in self._threads:
            thread.start()

    def _loop(self, lane: str) -> None:
        while not self._stop.is_set():
            try:
                self.run_once(lane)
            except Exception as error:  # the lane must live on
                print(f"ASKODOX JOB LANE: {lane} why={type(error).__name__}", flush=True)
            self._stop.wait(WAKE[lane])

    async def stop(self, wait: float = 3.0) -> None:
        """No new job; the one that is running gets a moment, the server does not wait longer for it."""
        self._stop.set()
        threads, self._threads = self._threads, []
        until = time.monotonic() + wait
        while any(thread.is_alive() for thread in threads) and time.monotonic() < until:
            await asyncio.sleep(0.05)


def _push_all(push: Any, messages: List[Tuple[str, Dict[str, str]]]) -> int:
    """Side by side, and waited for only a moment: a push company that does not answer takes 10 seconds for each phone, and the
    next order alarm must not wait behind that. The late ones still go out in their own threads."""
    left, sent = list(messages), []

    def work() -> None:
        while left:
            try:
                user, words = left.pop(0)
                sent.append(bool(push.notify(user, **words)))
            except Exception:  # noqa: BLE001 - the next person is still told
                pass

    threads = [threading.Thread(target=work, name="job-push", daemon=True) for _ in range(min(8, len(left)))]
    until = time.monotonic() + PUSH_WAIT
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join(max(0.0, until - time.monotonic()))
    return sum(sent)


def _order_desk(container: Any) -> Any:
    """The shops' order desk. Made here when nobody opened an order page since the start: an order that waited while a new
    version started was otherwise told to nobody (full audit 2026-12-28)."""
    desk = getattr(container, "pos_frontdesk", None)
    if desk is None and getattr(container, "settings", None) is not None:
        from types import SimpleNamespace

        from app.api.routes.pos_frontdesk import _desk

        request: Any = SimpleNamespace(app=SimpleNamespace(state=SimpleNamespace(container=container)))
        desk = _desk(request)
    return desk


def _promotions(container: Any) -> Any:
    from app.api.routes.platform import platform

    return platform(container).run_due_promotions()


def _selfheal(container: Any) -> Any:
    from app.services.self_healing import engine

    return engine(container).scan()


def _feeds(container: Any) -> Any:
    """Universal Sources feeds that are due (older than sources.feed_refresh_hours)."""
    from app.api.routes.universal_deals import _universal_sources

    return _universal_sources(container).sync_due_feeds(actor="system:scheduler", limit=3)


def _crm_reminders(container: Any) -> Any:
    """Business CRM follow-ups whose time has come: one push to the assigned staff member (once each)."""
    from app.services.pos_crm import PosCrm
    from app.services.pos_store import PosStore
    from app.services.push_service import push_service

    store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
    due = PosCrm(store).due_reminders()
    sent = 0
    push = push_service(container)
    for item in due:
        if item.get("app_user_id"):
            sent += push.notify(item["app_user_id"], title="Follow-up time", body=str(item["note"])[:160],
                                route=f"/pos/{item['business_id']}/crm?tab=followups",
                                event_key=f"crm_followup:{item['id']}")
    return {"due": len(due), "pushed": sent}


def _night_reports(container: Any) -> Any:
    """Each shop's day report, once per day, to the owner + people with the reports permission (pos_reports.py)."""
    from app.services.pos_reports import PosReports
    from app.services.pos_store import PosStore
    from app.services.push_service import push_service

    store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
    push = push_service(container)

    def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
        push.notify(user_id, title=title, body=body, route=route, event_key=event_key)

    return PosReports(store, notify=notify).run_night()


def _availability(container: Any) -> Any:
    """"Tell me when it is available": new listings matching a buyer's watch -> one push each."""
    from app.api.routes.availability import store
    from app.api.routes.platform import platform
    from app.services import availability_watch
    from app.services.push_service import push_service

    push = push_service(container)
    return availability_watch.run(container, store(container), notify=push.notify,
                                  record=platform(container).repo.record_event)


def _owner_alerts(container: Any) -> Any:
    """Unmet demand / AI knowledge gaps over the threshold -> Command Center + push to demand staff."""
    from app.api.routes.command_center import command_center
    from app.api.routes.platform import platform
    from app.services import governance as gov
    from app.services import owner_alerts
    from app.services.push_service import push_service

    return owner_alerts.run(platform(container).repo, command_center(container), notify=push_service(container).notify,
                            has_permission=gov.has_permission)


def _payalert_missed(container: Any) -> Any:
    """Owner 2026-11-18: a phone that was sent a payment sound and never answered -> ONE push to the shop owner
    (whose phone, why) + ONE push to that phone's person (open ASKODOX, do the one step)."""
    from app.services.pos_payment_alerts import PosPaymentAlerts, missed_texts
    from app.services.pos_store import PosStore
    from app.services.push_service import push_service

    store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
    alerts = getattr(container, "pos_payment_alerts", None)
    if alerts is None or alerts.store is not store:
        alerts = PosPaymentAlerts(store)
    push = push_service(container)
    items = alerts.missed_sounds()
    messages: List[Tuple[str, Dict[str, str]]] = []
    for item in items:
        t = missed_texts(item)
        biz = item["business_id"]
        messages.append((item["owner"], {"title": t["owner_title"], "body": t["owner_body"], "route": f"/me/payment-alerts/{biz}/who",
                                         "event_key": f"payalert_missed:{item['event_id']}:{item['device_id']}"}))
        if item["user_id"] != item["owner"]:
            messages.append((item["user_id"], {"title": t["phone_title"], "body": t["phone_body"], "route": f"/pos/{biz}/payment-alerts",
                                               "event_key": f"payalert_missed_me:{item['event_id']}:{item['device_id']}"}))
    return {"missed": len(items), "pushed": _push_all(push, messages)}


def _dues_followup(container: Any) -> Any:
    """Baaki follow-up by itself: reminders to the customer, the promised date back to the shop (pos_dues_followup.py)."""
    from app.services.pos_bills import PosBills
    from app.services.pos_dues_followup import PosDuesFollowup
    from app.services.pos_store import PosStore
    from app.services.push_service import push_service

    store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
    push = push_service(container)

    def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
        push.notify(user_id, title=title, body=body, route=route, event_key=event_key)

    from app.services.pos_dues_followup import auto_whatsapp

    from app.services.ai_credits import AiCredits

    send, state, base = auto_whatsapp(container)
    credits = AiCredits(container.settings.database_path)
    bills = PosBills(store)
    follow = PosDuesFollowup(store, bills, notify=notify, whatsapp=send, auto=state, base_url=base, credits=credits)
    result = follow.run()
    try:  # bills ASKODOX sends by itself (paid automatic option); never stops the baaki run
        from app.services.pos_bill_auto import PosBillAuto, auto_bill_whatsapp

        bill_send, bill_state, _base = auto_bill_whatsapp(container)
        result["bills_auto"] = PosBillAuto(store, bills, follow, whatsapp=bill_send, auto=bill_state, credits=credits,
                                           base_url=base).run()
    except Exception as problem:
        print(f"ASKODOX BILL AUTO job fault={type(problem).__name__}", flush=True)
    return result


def _expiry_alerts(container: Any) -> Any:
    """Stock that expires soon -> ONE push a day to the shop owner (no searching by hand; owner 2026-11-19)."""
    from app.services.pos_store import PosStore
    from app.services.push_service import push_service

    store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
    push = push_service(container)
    shops = store.expiring_soon_all()
    sent = 0
    for shop in shops:
        names = ", ".join(shop["names"][:3]) + (f" +{shop['count'] - 3}" if shop["count"] > 3 else "")
        sent += bool(push.notify(shop["owner"], title=f"{shop['name']}: {shop['count']} expiring / ఎక్స్‌పైరీ దగ్గర",
                                 body=names, route=f"/pos/{shop['business_id']}/stock-report",
                                 event_key=f"expiry:{shop['business_id']}:{shop['day']}"))
    return {"shops": len(shops), "pushed": sent}


def _studio_reminders(container: Any) -> Any:
    """ASKODOX Studio return-deadline / shoot reminders (owner 2026-11-21), once per purchase and kind."""
    from app.api.routes.studio import send_reminders

    return send_reminders(container)


def _shop_activity(container: Any) -> Any:
    """Each shop's working days copied into shop_activity_days (owner 2026-11-23: do shops keep using ASKODOX?).
    Payment events are deleted after 90 days; the roll-up keeps the days for the Command Center retention page."""
    from app.services.shop_retention import shop_retention

    return shop_retention(container).roll()


def _ai_cost_guard(container: Any) -> Any:
    """AI cost guard (owner 2026-11-25, automation 6): today's AI bill against the staff's daily budget
    (``automation.ai_cost_daily_inr``; 0 = off). At 80% and at 100% -- once each per day -- the Command Center gets a
    notification and growth staff a push. It only warns; nobody's AI is cut by it."""
    from app.api.routes.automations import automations, cost_guard_now
    from app.api.routes.command_center import command_center
    from app.services import governance as gov
    from app.services.push_service import push_service

    guard = cost_guard_now(container)
    if not automations(container).cost_alert_due(guard):
        return {"state": guard["state"], "alerted": False}
    cc = command_center(container)
    title = (f"AI ఖర్చు ఈ రోజు ₹{guard['today_cost_inr']:.0f} (బడ్జెట్ ₹{guard['budget_inr']:.0f} లో "
             f"{guard['percent']}%). AI Credits పేజీలో ఎవరు ఎక్కువ వాడుతున్నారో చూడండి.")
    cc.notify_once(f"ai_cost:{guard['state']}:{automations(container)._today().isoformat()}", "ai_cost", title)
    pushed = 0
    try:
        for person in cc.list_staff():
            if person.get("active") and person.get("app_user_id") and gov.has_permission(
                    person.get("permissions") or [], "growth:view"):
                pushed += int(push_service(container).notify(
                    person["app_user_id"], title="ASKODOX: AI ఖర్చు హెచ్చరిక", body=title[:170], route="/admin/command-center",
                    event_key=f"ai_cost:{guard['state']}:{automations(container)._today().isoformat()}") or 0)
    except Exception:
        pass
    return {"state": guard["state"], "alerted": True, "pushed": pushed}


def _table_watch(container: Any) -> Any:
    """Owner 2026-11-27: a table whose customer sat 5 minutes with nobody going to it -> ONE spoken push to the floor
    staff (owner / manager / waiter / cashier). QR only; one indexed read a minute."""
    from app.services.pos_restaurant import PosRestaurant
    from app.services.pos_store import PosStore
    from app.services.pos_table_watch import PosTableWatch, alert_text, clean_text
    from app.services.push_service import push_service

    store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
    watch = getattr(container, "pos_table_watch", None)
    if watch is None or watch.store is not store:
        PosRestaurant(store)  # the tables themselves: on a new database nobody had made them yet
        watch = PosTableWatch(store)
    items = watch.due_alerts()
    messages: List[Tuple[str, Dict[str, str]]] = []

    def say(item: Dict[str, Any], t: Dict[str, str]) -> None:
        messages.extend((user, {"title": t["title"], "body": t["body"], "route": t["route"], "event_key": f"{t['key']}:{user}"})
                        for user in item["users"])

    for item in items:
        say(item, alert_text(item))
    # Owner 2026-12-09: a finished table nobody cleaned -> ONE push to the waiters / manager (sooner when people wait)
    cleans = watch.due_clean_alerts()
    for item in cleans:
        say(item, clean_text(item))
    return {"due": len(items), "clean": len(cleans), "pushed": _push_all(push_service(container), messages)}


def _closing_reminder(container: Any) -> Any:
    """Owner 2026-11-27: ONE push at the owner's own closing time -- "close today's stock". A time only, no quantity."""
    from app.services.pos_closing_time import PosClosingTime, reminder_text
    from app.services.pos_store import PosStore
    from app.services.push_service import push_service

    store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
    items = PosClosingTime(store).due()
    push = push_service(container)
    sent = 0
    for item in items:
        t = reminder_text(item)
        sent += bool(push.notify(item["owner"], title=t["title"], body=t["body"], route=t["route"], event_key=t["key"]))
    return {"due": len(items), "pushed": sent}


def _correction_agent(container: Any) -> Any:
    """Night agent: drafts fixes for new wrong-answer reports + proposes general rules (staff approve)."""
    from app.api.routes.platform import platform
    from app.services import correction_agent

    ai = getattr(container, "universal_ai_assistant_service", None)
    writer = (lambda prompt: ai.write_text(prompt, max_tokens=3000)) if ai and getattr(ai, "any_model", False) else None
    return correction_agent.run(platform(container), writer)


def _db_backup(container: Any) -> Any:
    """Encrypted copies of the database to an off-server bucket: every night, and when the newest is six hours old."""
    from app.services import auto_backup

    return auto_backup.run_soon(container.settings.database_path)


def _tts_cache_trim(container: Any) -> Any:
    """Owner 2026-12-19: the ElevenLabs voice cache on the volume gets a ceiling (oldest-heard lines go first)."""
    import os

    from app.services import elevenlabs_tts

    folder = os.path.join(os.path.dirname(os.path.abspath(container.settings.database_path)), "tts_cache")
    result = elevenlabs_tts.trim_disk_cache(folder)
    if result["removed"]:
        print(f"ASKODOX VOICE CACHE trimmed removed={result['removed']} freed={result['freed']} "
              f"left_bytes={result['bytes']} limit={result['limit']}", flush=True)
    return result


def _tidy_up(container: Any) -> Any:
    """Old notes, logs and made files go after the days promised, pictures get smaller, the disk gets its room back."""
    from app.services import tidy_up

    return tidy_up.run_soon(container)


def _field_seal(container: Any) -> Any:
    """Seal personal columns written before encryption existed (a few hundred rows a run); pack long old ones small."""
    from app.services import field_crypt

    db = container.settings.database_path
    return {**field_crypt.seal_existing(db), "packed": field_crypt.pack_existing(db)}


def _camera_lessons(container: Any) -> Any:
    """Kind-level lessons from consenting shops' camera counts -> NEW drafts for staff (no shop names / counts)."""
    import sqlite3

    from app.services.pos_store import PosStore
    from app.services.shop_cameras import ShopCameras

    db = container.settings.database_path
    store = getattr(container, "pos_store", None) or PosStore(db)

    def kit_of(business_id: str) -> str:
        try:
            with sqlite3.connect(db) as conn:
                row = conn.execute("SELECT template FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
            return str(row[0] or "") if row else ""
        except sqlite3.Error:
            return ""

    return {"drafted": ShopCameras(db, store).draft_lessons(kit_of)}


def _dispatch_tick(container: Any) -> Any:
    """Owner 2026-12-01: the dispatcher's 20 s offers move on even when nobody opens the app (every read also moves
    them), and trip points older than 24 h are deleted."""
    from app.api.routes.dispatch import tick_all

    return tick_all(container)


def _followup_nudges(container: Any) -> Any:
    """Follow-up plans (owner 2026-12-01): the reminder ladder -- at the time, 30 min later, the shop after 3 missed days,
    a family member only when the customer said yes. Every rung once; nothing at night."""
    from app.api.routes.followups import plans

    return plans(container).nudges()


def _site_sync(container: Any) -> Any:
    """Owner 2026-12-04: once a day each shop's own website is read again (price / stock / gone)."""
    from app.services.pos_frontdesk import PosFrontDesk
    from app.services.pos_restaurant import PosRestaurant
    from app.services.pos_site_import import PosSiteImport
    from app.services.pos_store import PosStore

    store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
    desk = getattr(container, "pos_frontdesk", None)
    if desk is None or desk.store is not store:
        desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda *a, **k: None, pay_to=lambda *a: [])
    return PosSiteImport(store, desk).sync_due()


def _desk_escalate(container: Any) -> Any:
    """Load test 2026-12-19: orders nobody accepted in a minute -> the owner is told; safe-pay orders whose money never
    came lapse; steps that move by time move -- for EVERY shop, here, instead of inside each buyer's tracking read."""
    desk = _order_desk(container)
    if desk is None:
        return {"skipped": "no order desk yet"}
    return {"owners_told": desk.escalate_due()}


def _setup_shops(container: Any) -> Any:
    """A shop that joined by a talk and was never tried by its owner: told the next day and once after three days (owner 2026-12-26)."""
    from datetime import datetime, timedelta, timezone

    from app.services import join_open
    from app.services.pos_store import PosStore
    from app.services.push_service import push_service

    now = datetime.now(timezone.utc)
    if not 9 <= (now + timedelta(hours=5, minutes=30)).hour < 20:
        return {"skipped": "night"}
    store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
    told = join_open.waiting(store, now)
    for shop in told:
        push_service(container).notify_async(shop["user"], title=f"{shop['name']}: ఇంకా తెరవలేదు · Not open yet",
                                             body="ఒక పరీక్ష ఆర్డర్ చేసి చూడండి. అంతా బాగుంటే తెరుద్దాం. (One test order, then it opens)",
                                             route="/shopkeeper-talk?mode=open", event_key=f"setup:{shop['id']}:{shop['nth']}")
    return {"told": len(told)}


def _unpaid_watch(container: Any) -> Any:
    """Owner 2026-12-24: goods given and the money did not come -> one silent message to the owner and the cashier."""
    from app.services import unpaid_watch

    desk = _order_desk(container)
    if desk is None:
        return {"skipped": "no order desk yet"}
    return unpaid_watch.service(container, desk).tick()


def _service_requests(container: Any) -> Any:
    """Recharge / bill requests by shops: 2 min accept -> next shop, 10 min reminders, 24 h refund -> strike."""
    from app.api.routes.assisted_services import services

    return services(container).tick()


def _mentor_weekly(container: Any) -> Any:
    """ASKODOX Mentor (owner 2026-12-07): Monday morning, one 'this week's review is ready' push per active owner."""
    from app.api.routes.mentor import weekly_tick

    return weekly_tick(container)


def _skill_runs(container: Any) -> Any:
    """Skill Engine (owner 2026-12-04): every skill a person switched on runs at its own time."""
    from app.api.routes.skills import tick

    return tick(container)


def _reel_machine(container: Any) -> Any:
    """Reel Machine (owner 2026-12-07): start due reels (threads only), give back stuck ones, send due pushes."""
    from app.api.routes.reel_machine import tick

    return tick(container)


def _paymail_purge(container: Any) -> Any:
    """ASKODOX payment mail (owner 2026-12-08): mail events kept 30 days; the bank's sentence never waits past a day."""
    from app.api.routes.paymail import purge_tick

    return purge_tick(container)


def _advisor_leads_purge(container: Any) -> Any:
    """Insurance / card leads (owner 2026-12-24): gone after 90 days, also when nobody opens the desk."""
    from app.services.advisor_desk import AdvisorDesks

    return AdvisorDesks(container.settings.database_path).purge()


def _change_purge(container: Any) -> Any:
    from app.services.change_money import ChangeMoney
    from app.services.pos_store import PosStore

    return {"rows": ChangeMoney(PosStore(container.settings.database_path)).purge()}


def _fair_tick(container: Any) -> Any:
    """Keep the goods, pay less (owner 2026-12-25): the shop is reminded; photos 90 days."""
    from app.api.routes.fair_deal import engine_of

    return engine_of(container).tick()


def _call_back_remind(container: Any) -> Any:
    """Nobody called a customer back yet: support staff and the owner are reminded (owner 2026-12-27)."""
    from app.services import call_back
    from app.services.push_service import push_service

    def tell(title: str, body: str, key: str) -> None:
        for who in call_back.people(container, owner_too=True):
            push_service(container).notify(who, title=title, body=body, route=call_back.ROUTE, event_key=key)

    return {"told": call_back.remind(container.settings.database_path, tell)}


def _care_tick(container: Any) -> Any:
    """Order care (owner 2026-12-26): a silent shop is reminded once, then an ASKODOX person looks; settled cases close."""
    from app.api.routes.order_care import engine_of

    return engine_of(container).tick()


def _commerce_chief(container: Any) -> Any:
    """The buy-and-sell CEO (owner 2027-01-01): every sale that runs now is walked from A to Z; what stands still is helped at once."""
    from app.api.routes.commerce_chief import engine_of

    return engine_of(container).tick()


def _page_feedback_purge(container: Any) -> Any:
    """Page feedback (owner 2026-12-09): photos / videos 90 days, words 1 year."""
    from app.api.routes.page_feedback import feedback

    return feedback(container).purge()


def _forget_places(container: Any) -> Any:
    """Deleted accounts (2026-12-27): the home address leaves an order that was still on its way."""
    from app.services.forget_places import purge
    from app.services.pos_store import PosStore

    return purge(PosStore(container.settings.database_path))


def _outbound_purge(container: Any) -> Any:
    """Outbound taps (owner 2026-12-11): raw taps 90 days, daily totals without visitors or searches 400 days."""
    from app.api.routes.outbound_clicks import service

    return service(container).purge()


def _camera_trial_tick(container: Any) -> Any:
    """Camera trial (owner 2026-12-18): clock starts at the first data; report + one push at the end; 30 days -> expired."""
    from app.api.routes.camera_trial import trial_tick

    return trial_tick(container)


def _camera_jobs_tick(container: Any) -> Any:
    """Camera jobs (owner 2026-12-18): close stale work (20 min phone, 60 min going, quiet DVR); 30 days kept."""
    from app.api.routes.camera_jobs import jobs_tick

    return jobs_tick(container)


def _camera_eyes_watch(container: Any) -> Any:
    """Camera eyes (owner 2026-12-10): an armed camera phone gone quiet at night -> one alarm; sealed boxes 7 days."""
    from app.api.routes.camera_eyes import watch_tick

    return watch_tick(container)


def _escrow_release(container: Any) -> Any:
    """Owner 2026-12-11: safe-pay money goes to the shop after delivery proof + the return window; refunds of
    refused / cancelled orders; unpaid baskets lapse."""
    from app.api.routes.buyer_cart import run_release

    return run_release(container)


def _due_reminders(container: Any) -> Any:
    """Owner 2026-12-11: policy / bill / RC due dates -> the person's push on the marked days (9 AM India or later)."""
    from app.api.routes.due_reminders import send_due

    return send_due(container)


def _service_extras(container: Any) -> Any:
    """Owner 2026-12-11 (wave 2): warranty reminders after done app orders; job / exchange photos 90 days after close."""
    from app.services.pos_store import PosStore
    from app.services.shop_extras import ShopExtras

    store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
    extras = ShopExtras(store)
    return {"warranty": extras.warranty_scan(), "photos_pruned": extras.service.prune()}


def _people_market(container: Any) -> Any:
    """Owner 2026-12-11 (wave 2B): prescription asks expire after 48 h and their photos go after 30 days; people's
    posts expire 30 days after going live (the poster is told and may renew)."""
    from app.services.classifieds import Classifieds
    from app.services.pos_store import PosStore
    from app.services.push_service import push_service
    from app.services.rx_orders import RxOrders

    store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)

    def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
        try:
            push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)
        except Exception:
            pass

    return {"rx_photos_pruned": RxOrders(store).prune(), "posts_expired": Classifieds(store, notify=notify).expire()}


def _print_purge(container: Any) -> Any:
    """QR print: files go on time (draft 1 h, reject / cancel at once, 2 h after handing over, 24 h at most), auto-claimed
    jobs turn ready after 2 minutes, paid-but-not-printed warnings (pos_print.py)."""
    from app.services import pos_print

    return pos_print.tick(container)


def _media_store(container: Any) -> Any:
    """Owner 2026-12-19: videos move from the server disk to the bucket (disk copy removed only once it opens there)."""
    from app.services import media_store

    return media_store.run_soon(container.settings.database_path)


def _usage_flush(container: Any) -> Any:
    """Usage report (owner 2026-12-16): the counts of the last minute go to the database."""
    from app.services.usage_report import usage_report

    return usage_report(container).flush()


def _usage_purge(container: Any) -> Any:
    from app.services.usage_report import usage_report

    return {"rows": usage_report(container).purge()}


def _ops_alerts(container: Any) -> Any:
    """Quota, keys, builds, affiliate items, errors, backup, our own bills -> one alert each (owner 2026-12-16)."""
    from app.services import ops_alerts

    return ops_alerts.run_soon(container)


def _ondc_tick(container: Any) -> Any:
    """ONDC orders the seller never confirmed: ask, then cancel 999 + tell the buyer; purge old catalog rows."""
    from app.services.ondc.config import config

    if not config().on:
        return {"off": True}
    from app.services.ondc.service import ondc_buyer

    return ondc_buyer(container).tick()


def _staff_calls(container: Any) -> Any:
    """Shops staff marked "joined" before they had signed in: send the buyer's request once they have."""
    from app.services import staff_calls
    from app.services.push_service import push_service

    def notify(user_id: str, **kwargs: Any) -> None:
        push_service(container).notify_async(user_id, **kwargs)

    return staff_calls.tick(container, notify=notify)


def _flow_watch(container: Any) -> Any:
    """Manager agent: the first unfinished setup step of each new shop, asked by itself (flow_watch.py)."""
    from app.services import staff_calls
    from app.services.flow_watch import FlowWatch
    from app.services.push_service import push_service

    def notify(user_id: str, **kwargs: Any) -> None:
        push_service(container).notify_async(user_id, **kwargs)

    def escalate(data: Dict[str, Any]) -> Any:
        from app.api.routes.platform import platform
        from app.api.routes.staff_workspace import create_task_once

        data = dict(data, assignee_role=staff_calls._role(container))
        record, _new = create_task_once(platform(container), data, actor="system:flow_watch")
        return record

    return FlowWatch(container.settings.database_path, notify=notify, escalate=escalate,
                     skip_user=lambda user: staff_calls._staff_or_tester(container, user)).run()


def _notice_results(container: Any) -> Any:
    """Offer notifications: tell each sender once how the offer did; drop old ones (notice_offers.py)."""
    from app.services import platform_settings
    from app.services.notice_broadcast import NoticeBroadcast
    from app.services.notice_offers import NoticeOffers
    from app.services.push_service import push_service

    offers = NoticeOffers(NoticeBroadcast(container.settings.database_path, setting=platform_settings.get))
    offers.purge()
    return offers.tell_results(push_service(container).notify)


def _company_agents(container: Any) -> Any:
    """ASKODOX's own company agents: one short report a role, once a night, only when the owner switched it on."""
    from app.services import company_agents

    return company_agents.run_soon(container)


def _answer_checker(container: Any) -> Any:
    """The chat answers of staff and testers are read again; what is wrong waits for the owner's yes."""
    from app.services import answer_checker

    return answer_checker.look_soon(container)


def _answer_again(container: Any) -> Any:
    """A mistake that was put right is asked again, until it stays right (answer_again.py)."""
    from app.services import answer_again

    return answer_again.run_soon(container)


def _online_plans(container: Any) -> Any:
    """Online orders of the shops' plans: the trial's day words, ends of plans, "80 % used", "it waits" (online_plans.py)."""
    from datetime import datetime, timezone

    from app.services import online_plans
    from app.services.push_service import push_service

    return online_plans.tick(container.settings.database_path, datetime.now(timezone.utc), push_service(container).notify_async)


def _unfinished(container: Any) -> Any:
    """What a restart cut in the middle: notifications go on or the money goes back, videos and actions say "again"."""
    from app.services import unfinished_work

    return unfinished_work.run(container)


def _customer_links(_container: Any) -> Any:
    """Does askodox.com hand our bill pages on? Then the links customers get say askodox.com (customer_links.py)."""
    from app.services import customer_links

    return {"links": customer_links.look()}


def default_jobs() -> List[Tuple[str, float, Callable[[Any], Any]]]:
    return [("usage_flush", 60.0, _usage_flush), ("usage_purge", 21600.0, _usage_purge),
            ("promotions", 60.0, _promotions), ("selfheal", 120.0, _selfheal), ("feeds", 900.0, _feeds),
            ("crm_reminders", 300.0, _crm_reminders), ("availability", 600.0, _availability),
            ("owner_alerts", 900.0, _owner_alerts), ("ops_alerts", 900.0, _ops_alerts), ("night_reports", 600.0, _night_reports),
            ("payalert_missed", 60.0, _payalert_missed), ("dues_followup", 3600.0, _dues_followup),
            ("expiry_alerts", 3600.0, _expiry_alerts), ("studio_reminders", 1800.0, _studio_reminders),
            ("shop_activity", 21600.0, _shop_activity), ("ai_cost_guard", 1800.0, _ai_cost_guard),
            ("table_watch", 60.0, _table_watch), ("closing_reminder", 60.0, _closing_reminder),
            ("correction_agent", 21600.0, _correction_agent), ("db_backup", 1800.0, _db_backup),
            ("tts_cache_trim", 3600.0, _tts_cache_trim), ("media_store", 300.0, _media_store),
            ("tidy_up", 600.0, _tidy_up), ("field_seal", 3600.0, _field_seal), ("camera_lessons", 86400.0, _camera_lessons),
            ("dispatch_tick", 15.0, _dispatch_tick), ("followup_nudges", 300.0, _followup_nudges),
            ("service_requests", 30.0, _service_requests), ("desk_escalate", 20.0, _desk_escalate),
            ("unpaid_watch", 30.0, _unpaid_watch),
            ("setup_shops", 3600.0, _setup_shops),
            ("site_sync", 3600.0, _site_sync), ("skill_runs", 60.0, _skill_runs),
            ("mentor_weekly", 1800.0, _mentor_weekly), ("reel_machine", 60.0, _reel_machine),
            ("paymail_purge", 3600.0, _paymail_purge),
            ("page_feedback_purge", 21600.0, _page_feedback_purge), ("change_purge", 21600.0, _change_purge), ("fair_tick", 600.0, _fair_tick), ("care_tick", 60.0, _care_tick), ("commerce_chief", 60.0, _commerce_chief), ("call_back_remind", 600.0, _call_back_remind), ("advisor_leads_purge", 21600.0, _advisor_leads_purge),
            ("outbound_purge", 21600.0, _outbound_purge), ("forget_places", 21600.0, _forget_places),
            ("camera_eyes_watch", 300.0, _camera_eyes_watch),
            ("camera_trial_tick", 300.0, _camera_trial_tick),
            ("camera_jobs_tick", 60.0, _camera_jobs_tick),
            ("due_reminders", 60.0, _due_reminders),
            ("escrow_release", 300.0, _escrow_release), ("service_extras", 3600.0, _service_extras),
            ("people_market", 3600.0, _people_market), ("print_purge", 600.0, _print_purge),
            ("ondc_tick", 60.0, _ondc_tick), ("staff_calls", 300.0, _staff_calls),
            ("flow_watch", 600.0, _flow_watch), ("online_plans", 60.0, _online_plans), ("notice_results", 600.0, _notice_results),
            ("company_agents", 600.0, _company_agents), ("answer_checker", 600.0, _answer_checker), ("answer_again", 3600.0, _answer_again), ("unfinished", 300.0, _unfinished),
            ("customer_links", 300.0, _customer_links)]


def own_memory_jobs() -> List[Tuple[str, float, Callable[[Any], Any]]]:
    """What EVERY process of the server must do for itself: write down what it counted, and see what it keeps, in its own memory."""
    return [("usage_flush", 60.0, _usage_flush), ("customer_links", 300.0, _customer_links)]
