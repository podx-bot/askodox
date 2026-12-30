"""AUTO DELIVERY & RIDES in the chat (owner decisions 2026-12-01) -- the AI dispatcher, the bid model, the live trip,
the outside-app hand-off and the join invite, over BOTH engines (network = delivery_jobs.py, shop = pos_delivery_jobs.py).

Customer:  POST /api/dispatch/request              (from the chat fare card: find a person now)
           GET  /api/dispatch/me                   (Home pill + chat cards: my trip, my offers, my driving)
           GET  /api/dispatch/trips/{job_id}       (the live card)
           POST /api/dispatch/trips/{job_id}/choose|cancel|rate
           GET  /api/dispatch/trips/{job_id}/photo/{step}
Partner:   POST /api/dispatch/offers/{engine}/{job_id}/answer   (accept / quote / decline + reason)
           POST /api/dispatch/trips/{engine}/{job_id}/location  (only while on that trip)
           POST /api/dispatch/trips/{engine}/{job_id}/step|proof
           GET|POST|DELETE /api/dispatch/consent   ("location shared during trips")
Everyone:  GET  /api/dispatch/join-invite, POST /api/dispatch/outside/tap
Staff:     GET  /admin/cc/mobility/dispatch        (outside-app demand + open loops)

One engine for every category (food, grocery, medical, parcel, bike / auto / cab, goods, home-service visits): the
kind only decides the suggested prices (fare_estimate.KIND_VEHICLE) and which outside apps fit (outside_apps.APPS).
"""
from __future__ import annotations

import base64
import binascii
import logging
import sqlite3
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, HTTPException, Request, Response
from pydantic import BaseModel, ConfigDict, Field

from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import delivery_jobs as dj
from app.services import fare_estimate as fares
from app.services import outside_apps
from app.services.delivery_jobs import DeliveryError
from app.services.dispatch import DECLINE_REASONS, DECLINE_WORDS, Dispatcher, DispatchError
from app.services.trip_live import TripError, TripLive, metres
from app.services.trip_safety import IN_HOURS, SHARE_AFTER_END, TripSafety, end_is_proven, is_night, is_passenger

router = APIRouter(prefix="/api/dispatch", tags=["dispatch"])
admin_router = APIRouter(tags=["dispatch-admin"])
log = logging.getLogger("askodox.dispatch")

STEPS = ("finding", "coming", "arrived", "on_trip", "done")
STEP_WORDS = {"finding": ("వెతుకుతున్నాం", "Finding"), "coming": ("వస్తున్నారు", "Coming"),
              "arrived": ("వచ్చారు", "Arrived"), "on_trip": ("దారిలో", "On the way"), "done": ("అయింది", "Done")}
STEP_OF = {dj.REQUESTED: 0, dj.PARTNER_SEARCH: 0, dj.NEEDS_PARTNER: 0, dj.NEEDS_CONFIGURATION: 0,
           dj.PARTNER_ACCEPTED: 1, dj.EN_ROUTE_PICKUP: 1, dj.ARRIVED_PICKUP: 2, dj.PICKED_UP: 3, dj.IN_TRANSIT: 3,
           dj.ARRIVED_DROP: 3, dj.DELIVERED: 4, dj.CONFIRMED: 4, dj.CANCELLED: 0}
LIVE = {dj.PARTNER_ACCEPTED, dj.EN_ROUTE_PICKUP, dj.ARRIVED_PICKUP, dj.PICKED_UP, dj.IN_TRANSIT, dj.ARRIVED_DROP}
OPEN = {dj.REQUESTED, dj.PARTNER_SEARCH} | LIVE | {dj.DELIVERED}
# The person travelling IS the customer for a ride: their own eyes confirm the drop. Everything else is handed over.
NO_DROP_PROOF = set(dj.RIDE_KINDS) | {"home_service"}


# ------------------------------------------------------------------ shared objects (one per database file)
def _one(container: Any, attr: str, make):
    path = container.settings.database_path
    current = getattr(container, attr, None)
    if current is None or getattr(current, "db_path", None) != path:
        current = make(path)
        try:
            setattr(container, attr, current)
        except Exception:
            pass
    return current


def dispatcher(container: Any) -> Dispatcher:
    return _one(container, "dispatcher", Dispatcher)


def trips(container: Any) -> TripLive:
    return _one(container, "trip_live", lambda p: TripLive(p, maps=getattr(container, "google_maps_service", None)))


def safety(container: Any) -> TripSafety:
    return _one(container, "trip_safety", TripSafety)


def demand(container: Any) -> outside_apps.OutsideDemand:
    return _one(container, "outside_demand", outside_apps.OutsideDemand)


def _db(container: Any) -> sqlite3.Connection:
    conn = sqlite3.connect(container.settings.database_path, timeout=10)
    conn.row_factory = sqlite3.Row
    conn.execute("CREATE TABLE IF NOT EXISTS dispatch_partner_users (partner_id TEXT PRIMARY KEY, user_id TEXT NOT NULL,"
                 " at TEXT NOT NULL)")
    return conn


def remember_partner(container: Any, partner_id: str, user: str) -> None:
    """Which app account answers for a partner record (partner records keep only a hashed ref): set when the partner
    goes online / opens the app, so an offer can reach their phone within its 20 s."""
    conn = _db(container)
    try:
        conn.execute("INSERT OR REPLACE INTO dispatch_partner_users (partner_id, user_id, at) VALUES (?,?,?)",
                     (partner_id, user, datetime.now(timezone.utc).isoformat()))
        conn.commit()
    finally:
        conn.close()


def _partner_user(container: Any, partner_id: str) -> str:
    conn = _db(container)
    try:
        row = conn.execute("SELECT user_id FROM dispatch_partner_users WHERE partner_id = ?", (partner_id,)).fetchone()
    finally:
        conn.close()
    return row["user_id"] if row else ""


_PAY_WHEN = ("CREATE TABLE IF NOT EXISTS partner_pay_when (user_id TEXT PRIMARY KEY, pay_when TEXT NOT NULL,"
             " updated_at TEXT NOT NULL)")


def partner_pay_when(container: Any, user: str) -> str:
    """Owner 2026-12-22: the driver decides when the fare is paid: "after" getting down (default) or "before" boarding."""
    conn = _db(container)
    try:
        conn.execute(_PAY_WHEN)
        row = conn.execute("SELECT pay_when FROM partner_pay_when WHERE user_id = ?", (user,)).fetchone()
    finally:
        conn.close()
    return row["pay_when"] if row else "after"


_VISIT_FEE = "CREATE TABLE IF NOT EXISTS partner_visit_fee (user_id TEXT PRIMARY KEY, rupees INTEGER NOT NULL, updated_at TEXT NOT NULL)"


def partner_visit_fee(container: Any, user: str) -> int:
    """What a worker takes for coming and looking, as he said it himself (0 = not said: staff's table counts)."""
    conn = _db(container)
    try:
        conn.execute(_VISIT_FEE)
        row = conn.execute("SELECT rupees FROM partner_visit_fee WHERE user_id = ?", (user,)).fetchone()
    finally:
        conn.close()
    return int(row["rupees"]) if row else 0


def keep_visit_fee(container: Any, user: str, rupees: int) -> int:
    conn = _db(container)
    try:
        conn.execute(_VISIT_FEE)
        conn.execute("INSERT INTO partner_visit_fee (user_id, rupees, updated_at) VALUES (?,?,?) ON CONFLICT(user_id) DO"
                     " UPDATE SET rupees = excluded.rupees, updated_at = excluded.updated_at",
                     (user, int(rupees), datetime.now(timezone.utc).isoformat()))
        conn.commit()
    finally:
        conn.close()
    return int(rupees)


def his_first_amount(container: Any, job: Dict[str, Any], user: str) -> Optional[int]:
    """What a plain yes of this person takes: his own rate for a visit at home, else the first of the three."""
    prices = _prices(job)
    if not prices:
        return None
    own = partner_visit_fee(container, user) if job["kind"] == "home_service" else 0
    return own if own and not fares.check_quote(own, prices) else prices["p1"]


def talk_route(job: Dict[str, Any]) -> str:
    """A job asked for by talk opens its own talk page from a push; every other one the Home card."""
    return f"/shopkeeper-talk?mode=demand&job={job['id']}" if (job.get("details") or {}).get("talk") else "/"


def _pay_words(job: Dict[str, Any], when: str, te: bool, *, driver: bool = False) -> str:
    fare = job.get("agreed_fare")
    money = f"₹{fare:g} " if isinstance(fare, (int, float)) else ""
    ride = job.get("kind") in dj.RIDE_KINDS
    if te:
        at = ("ఎక్కే ముందు" if ride else "పికప్ దగ్గర") if when == "before" else ("దిగిన తర్వాత" if ride else "చేరాక")
        return f"{at} {money}{'తీసుకోండి' if driver else 'డ్రైవర్‌కి నేరుగా కట్టాలి'}"
    at = ("before boarding" if ride else "at pickup") if when == "before" else ("after getting down" if ride else "on delivery")
    return f"{'Take' if driver else 'Pay the driver directly'} {money}{at}"


def _push(container: Any, user: str, title: str, body: str, key: str, route: str = "/") -> None:
    if not user:
        return
    try:
        from app.services.push_service import push_service

        push_service(container).notify_async(user, title=title, body=body, route=route, event_key=key)
    except Exception:
        pass


def _delivery():
    from app.api.routes import delivery

    return delivery


def _error(error: Exception) -> HTTPException:
    if isinstance(error, (DispatchError, TripError)):
        return HTTPException(status_code=error.status, detail={"code": error.code, "message": str(error)})
    if isinstance(error, DeliveryError):
        return _delivery()._error(error)
    return HTTPException(status_code=400, detail=str(error))


# ------------------------------------------------------------------ network engine adapter
def _prices(job: Dict[str, Any]) -> Optional[Dict[str, Any]]:
    """The job's three numbers at the heat KEPT on the job when it was made (never moves while it is offered)."""
    details = job.get("details") or {}
    if job["kind"] == "home_service" and details.get("visit_fee"):
        return fares.visit_prices(int(details["visit_fee"]))
    heat = str((details.get("heat") or {}).get("level") or "calm")
    return fares.suggest(job["kind"], job.get("distance_km"), vehicle=str(details.get("fare_vehicle") or ""), heat=heat)


def _busy(container: Any, partner_id: str, user: str = "", skip_job: str = "") -> bool:
    return safety(container).busy_partner(partner_id, user or _partner_user(container, partner_id), skip_job=skip_job)


def _candidates(container: Any, job: Dict[str, Any]) -> List[Dict[str, Any]]:
    d = dispatcher(container)
    out = []
    for o in job.get("offered") or []:
        if o.get("kind") != "independent" or _busy(container, o["partner_id"], skip_job=job["id"]):
            continue
        out.append({"id": o["partner_id"], "label": o.get("name", ""), "km": o.get("distance_km"),
                    "rating": d.rating_of("network", o["partner_id"])})
    return out


def _apply(container: Any, job_id: str, got: Dict[str, Any]) -> None:
    """The loop's changes for a network job -> pushes, the booking, the honest "nobody"."""
    js = _delivery().jobs(container)
    job = js.get(job_id)
    if not job or not got:
        return
    for entry in got.get("new") or []:
        user = _partner_user(container, entry["id"])
        first = his_first_amount(container, job, user)
        money = f" · ₹{first}" if first else ""
        waits = Dispatcher.offer_seconds((dispatcher(container).get("network", job_id) or {}).get("meta") or {})
        left = f"{waits // 60} min" if waits >= 60 else f"{waits} s"
        if job["kind"] == "home_service":
            title, where = "కొత్త పని · New work", f"{(job.get('details') or {}).get('item_description', '')} · {(job.get('drop') or {}).get('label', '')}"
        else:
            title, where = "కొత్త ట్రిప్ · New trip", f"{(job.get('pickup') or {}).get('label', '')} → {(job.get('drop') or {}).get('label', '')}"
        _push(container, user, title + money, f"{where} · {left}", f"dispatch:{job_id}:offer:{entry['id']}", talk_route(job))
    won = got.get("won")
    if won and job["status"] == dj.PARTNER_SEARCH:
        user = _partner_user(container, won["id"])
        if not user:
            bids = [b for b in job.get("bids") or [] if b.get("partner_id") == won["id"] and b.get("by") == "partner"]
            user = bids[-1].get("actor", "") if bids else ""
        if _busy(container, won["id"], user, skip_job=job_id):
            # The winner took another trip meanwhile (two accepts / a late quote win): never two bookings for one person.
            log.info("ASKODOX DISPATCH busy winner job=%s", job_id)
            got2 = dispatcher(container).restart("network", job_id, _candidates(container, job))
            if got2.get("new") or got2.get("nobody"):
                _apply(container, job_id, {**got2, "won": None})
            return
        amount = won.get("amount")
        if amount is None:
            amount = his_first_amount(container, job, user)
        try:
            job = js.book(job_id, partner_id=won["id"], partner_user=user, amount=amount, how=won.get("by", "first"))
        except DeliveryError:
            return
        try:  # frozen on the trip: a later change of the driver's choice never touches it
            job = js.set_details(job_id, pay_when=partner_pay_when(container, user)) or job
        except Exception:
            log.exception("dispatch: pay_when not kept for %s", job_id)
        t = trips(container)
        pick, drop = job.get("pickup") or {}, job.get("drop") or {}
        t.set_targets(f"network:{job_id}",
                      (pick["latitude"], pick["longitude"]) if pick.get("latitude") is not None else None,
                      (drop["latitude"], drop["longitude"]) if drop.get("latitude") is not None else None)
        t.make_otps(f"network:{job_id}", ("pickup",) if job["kind"] in NO_DROP_PROOF else ("pickup", "drop"))
        _push(container, job["requester"], "దొరికారు · Booked", f"₹{amount:g}" if amount is not None else "",
              f"dispatch:{job_id}:booked", talk_route(job))
        if job["kind"] == "home_service":
            _push(container, user, "పని మీదే · The work is yours", (job.get("drop") or {}).get("label", ""), f"dispatch:{job_id}:yours", talk_route(job))
        else:
            _push(container, user, "ట్రిప్ మీదే · The trip is yours", "OTP అడిగి తీసుకోండి · Ask the OTP at pickup",
                  f"dispatch:{job_id}:yours", talk_route(job))
        log.info("ASKODOX DISPATCH booked job=%s how=%s", job_id, won.get("by"))
    if got.get("nobody") and job["status"] == dj.PARTNER_SEARCH:
        js.nobody(job_id)
        if not job.get("is_test"):
            demand(container).shown(job["kind"], job.get("pickup") or {})
        log.info("ASKODOX DISPATCH nobody job=%s kind=%s", job_id, job["kind"])


# ------------------------------------------------------------------ a tester's own job (owner 2026-12-26, demand_real.py)
OFFER_SECONDS_FOR = {"home_service": 180}  # a worker at another house needs longer than a driver
CUSTOMER_SECONDS = 180  # an amount above the agreed one waits this long for the customer's yes
RETRY_MINUTES = 10
RETRY_EVERY = 20  # seconds between two looks for somebody new


def _test_partners(container: Any, asker: str = "") -> List[Dict[str, Any]]:
    """Approved, papers checked, and themselves staff or testers: a practice of ours never reaches anybody else."""
    from app.api.routes.test_runs import is_test_person

    delivery = _delivery()
    mine = [(p, _partner_user(container, p["id"])) for p in delivery._partners(container) if p.get("status") == "ACTIVE" and not delivery.docs_missing(p)]
    return [p for p, who in mine if who != asker and is_test_person(container, who)]  # nobody is asked for their own need


def keep_looking(container: Any, job_id: str) -> None:
    """The customer wants to wait: for ten minutes everybody new who is free is asked, nobody twice."""
    from datetime import timedelta

    _delivery().jobs(container).set_retry(job_id, (dispatcher(container).clock() + timedelta(minutes=RETRY_MINUTES)).isoformat())
    _look_again(container, job_id, at_once=True)


def _look_again(container: Any, job_id: str, *, at_once: bool = False) -> bool:
    js, now = _delivery().jobs(container), dispatcher(container).clock()
    job = js.get(job_id)
    if not job or not job.get("retry_until") or job["status"] != dj.NEEDS_PARTNER:
        return False
    if now >= datetime.fromisoformat(job["retry_until"]):
        js.set_retry(job_id, None)
        _push(container, job["requester"], "ఇంకా ఎవరూ దొరకలేదు · Nobody yet", "వేరే దారి చూద్దాం · Let us see another way", f"dispatch:{job_id}:retry_over", talk_route(job))
        return True
    last = ((job.get("details") or {}).get("looked_at")) or ""
    if last and not at_once and (now - datetime.fromisoformat(last)).total_seconds() < RETRY_EVERY:
        return False
    js.set_details(job_id, looked_at=now.isoformat())
    from app.services.owner_os import match_delivery

    pick = job.get("pickup") or {}
    match = match_delivery([p for p in _test_partners(container, job.get("requester") or "") if not _busy(container, p["id"])
                            and dj.can_do(p, str((job.get("details") or {}).get("trade") or ""))] if job.get("is_test") else [],
                           service=dj.SERVICE_FOR_KIND.get(job["kind"], job["kind"]), latitude=pick.get("latitude"), longitude=pick.get("longitude"), limit=30)
    d = dispatcher(container)
    run = d.get("network", job_id) or {}
    asked = {a["id"] for a in run.get("asked") or []} | set((run.get("meta") or {}).get("not") or [])
    fresh = [c for c in match["independent"] if c["id"] not in asked]
    if not fresh:
        return False
    js.offer_more(job_id, [{"partner_id": c["id"], "name": c["name"], "distance_km": c["distance_km"], "kind": "independent"} for c in fresh])
    cands = [{"id": c["id"], "label": c["name"], "km": c["distance_km"], "rating": d.rating_of("network", c["id"])} for c in fresh]
    _apply(container, job_id, d.more("network", job_id, cands) if run else d.start("network", job_id, cands, (job.get("details") or {}).get("run") or {}))
    return True


def _tick(container: Any, job: Dict[str, Any]) -> Dict[str, Any]:
    if job.get("retry_until"):
        _look_again(container, job["id"])
        job = _delivery().jobs(container).get(job["id"]) or job
    d = dispatcher(container)
    run = d.get("network", job["id"])
    if run and run["state"] in ("running", "quoting"):
        _apply(container, job["id"], d.tick("network", job["id"]))
        job = _delivery().jobs(container).get(job["id"]) or job
    return job


def tick_all(container: Any) -> Dict[str, Any]:
    """Periodic backstop (job ``dispatch_tick``): every open loop of both engines, plus the 24 h point purge."""
    d = dispatcher(container)
    moved = 0
    for got in d.tick_all():
        moved += 1
        if got["engine"] == "network":
            _apply(container, got["job_id"], got)
        else:
            try:
                from app.services.pos_delivery_jobs import PosDeliveryJobs
                from app.services.pos_store import PosStore

                store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
                PosDeliveryJobs(store, notify=lambda u, t, b, r, k: _push(container, u, t, b, k, r), dispatcher=d,
                                trips=trips(container))._apply_dispatch(got["run"].get("business_id", "")
                                                                         or _shop_of(store, got["job_id"]),
                                                                         got["job_id"], got)
            except Exception:
                log.exception("dispatch: shop tick failed")
    for job_id in _delivery().jobs(container).retrying():
        moved += int(_look_again(container, job_id))
    checks = _ride_checks(container)
    from app.services.demand_real import visits

    visits(container).purge()
    return {"moved": moved, "checked": checks, "purged": trips(container).purge(keep=safety(container).sos_trips() + safety(container).ends_waiting())}


def _shop_of(store: Any, job_id: str) -> str:
    with store._connect() as conn:
        row = conn.execute("SELECT business_id FROM pos_dlv_jobs WHERE id = ?", (job_id,)).fetchone()
    return row["business_id"] if row else ""


def _shop_jobs(request: Request):
    from app.api.routes.pos_delivery import _jobs

    return _jobs(request)


# ------------------------------------------------------------------ cards
def _person(container: Any, job: Dict[str, Any]) -> Optional[Dict[str, Any]]:
    if not job.get("partner_id") or job["status"] not in LIVE | {dj.DELIVERED, dj.CONFIRMED}:
        return None
    partner = next((p for p in _delivery()._partners(container) if p["id"] == job["partner_id"]), None) or {}
    d = partner.get("data") or {}
    return {"name": partner.get("name") or "", "vehicle": d.get("vehicle") or "", "vehicle_number":
            d.get("vehicle_number") or "", "verified": bool(d.get("verified")),
            "phone": _delivery()._phone_of(job.get("partner_user") or ""),
            "rating": dispatcher(container).rating_of("network", job["partner_id"])}


def _heading(status: str) -> str:
    return "pickup" if status in (dj.PARTNER_ACCEPTED, dj.EN_ROUTE_PICKUP, dj.ARRIVED_PICKUP) else "drop"


def card(container: Any, job: Dict[str, Any], user: str, te: bool = True) -> Dict[str, Any]:
    """The ONE live card (customer view). Map points, route, ETA, 5-step bar, person, call / message, OTP, quotes;
    nobody -> the honest line + outside apps + the join invite."""
    key = f"network:{job['id']}"
    t = trips(container)
    status = job["status"]
    step = STEP_OF.get(status, 0)
    view = dispatcher(container).view("network", job["id"])
    out: Dict[str, Any] = {
        "kind": "trip", "engine": "network", "job_id": job["id"], "trip_kind": job["kind"], "status": status,
        "stage": _delivery().STAGE_TEXT.get(status, status), "step": step,
        "steps": [STEP_WORDS[s][0 if te else 1] for s in STEPS], "pickup": job.get("pickup") or {},
        "drop": job.get("drop") or {}, "km": job.get("distance_km"), "prices": _prices(job), "dispatch": view,
        "agreed_fare": job.get("agreed_fare"), "person": _person(container, job), "live": status in LIVE,
        "cancellable": status in dj.CANCELLABLE, "rate": status in (dj.DELIVERED, dj.CONFIRMED),
        "nobody": status == dj.NEEDS_PARTNER, "cancelled": status == dj.CANCELLED,
        "heat": ((job.get("details") or {}).get("heat") or {}).get("level", "calm"),
        "sos": job["kind"] in dj.RIDE_KINDS and status in LIVE,
    }
    ended = safety(container).end_state(job["id"]) if status in (dj.DELIVERED, dj.CONFIRMED) and job.get("requester") == user else ""
    if ended in ("open", "in"):  # also after a star: it must not switch the help off
        out["ended_ask"], out["sos"] = ended, True  # the driver ended it, the passenger has not said they got down
    out["ask_why"] = bool(out["cancellable"] and job.get("partner_user") and is_passenger(job["kind"]))
    for q in (view or {}).get("quotes") or []:  # said BEFORE the customer chooses this driver
        q["pay_when"] = partner_pay_when(container, _partner_user(container, q.get("id") or ""))
    when = (job.get("details") or {}).get("pay_when") or ""
    if when and job.get("requester") == user and (status in LIVE or status in (dj.DELIVERED, dj.CONFIRMED)):
        out["pay_when"], out["pay_text"] = when, _pay_words(job, when, te)
        fare = job.get("agreed_fare")
        if isinstance(fare, (int, float)) and fare > 0 and job.get("partner_user") and status != dj.CONFIRMED \
                and (when == "before" or status in (dj.ARRIVED_DROP, dj.DELIVERED)):
            out["pay"] = _direct_pay(container, job["partner_user"], fare, "ASKODOX ride", job["id"])
    if out["sos"] and job.get("requester") == user:
        g = safety(container)
        out["sharing"] = g.sharing(job["id"], user)
        if status in LIVE and not out["sharing"] and not g.said_no_share(job["id"], user):
            out["share_offer"] = "night" if is_night() else "battery"  # battery: only the phone knows whether it is low
        row = g.check_row(job["id"])
        if row.get("asked_at") and not row.get("answer"):
            out["check"] = {"reason": row.get("reason") or "", "asked_at": row["asked_at"]}
    if out["cancellable"] and job.get("requester") == user:
        out["cancel_fee"] = fee_for(container, job)
    if status in LIVE:
        out["driver"] = t.latest(key)
        eta = t.eta(key, _heading(status))
        out["eta"] = eta
        if eta and eta.get("minutes") is not None and "eta_first" not in (job.get("details") or {}) \
                and status in (dj.PARTNER_ACCEPTED, dj.EN_ROUTE_PICKUP):
            try:
                _delivery().jobs(container).set_details(job["id"], eta_first=round(float(eta["minutes"]), 1))
            except DeliveryError:
                pass
        out["pill"] = (f"{max(1, round(eta['minutes']))} min" if eta and eta.get("minutes") is not None else "")
        proofs = t.proofs(key)
        if job.get("requester") == user:
            out["otp"] = {s: p["otp"] for s, p in proofs.items() if not p["done"]}
        out["proofs"] = {s: {"done": p["done"], "method": p["method"], "photo": p["photo"]} for s, p in proofs.items()}
    if out["nobody"]:
        out["honest"] = outside_apps.honest_line(job["kind"], te)
        out["outside"] = outside_apps.buttons(job["kind"], job.get("pickup") or {}, job.get("drop") or {})
        out["area"] = outside_apps.OutsideDemand.area(job.get("pickup") or {})
        out["invite"] = outside_apps.invite(te, after_handoff=True)
    return out


def _driver_offer(container: Any, job: Dict[str, Any], seconds_left: int, te: bool) -> Dict[str, Any]:
    details = dict(job.get("details") or {})
    for k in dj.PRIVATE_DETAIL_KEYS:
        details.pop(k, None)
    return {"kind": "offer", "engine": "network", "job_id": job["id"], "trip_kind": job["kind"],
            "from": (job.get("pickup") or {}).get("label", ""), "to": (job.get("drop") or {}).get("label", ""),
            "pickup": {k: (job.get("pickup") or {}).get(k) for k in ("latitude", "longitude")},
            "km": job.get("distance_km"), "seconds_left": seconds_left, "prices": _prices(job), "details": details, "route": talk_route(job),
            "heat": ((job.get("details") or {}).get("heat") or {}).get("level", "calm"),
            "hint": ((_prices(job) or {}).get("hint_te" if te else "hint_en") or ""),
            "reasons": [{"id": r, "label": DECLINE_WORDS[r][0 if te else 1]} for r in DECLINE_REASONS]}


def _driver_trip(container: Any, job: Dict[str, Any], te: bool) -> Dict[str, Any]:
    key = f"network:{job['id']}"
    status = job["status"]
    nxt = dj.TRIP_PATH[dj.TRIP_PATH.index(status) + 1] if status in dj.TRIP_PATH[:-1] else None
    proofs = trips(container).proofs(key)
    needs = ""
    if nxt == dj.PICKED_UP and not proofs.get("pickup", {}).get("done", True):
        needs = "pickup"
    if nxt == dj.DELIVERED and "drop" in proofs and not proofs["drop"]["done"]:
        needs = "drop"
    target = job.get("pickup") if _heading(status) == "pickup" else job.get("drop")
    target = target or {}
    maps_url = ("https://www.google.com/maps/dir/?api=1&destination="
                f"{target.get('latitude')},{target.get('longitude')}") if target.get("latitude") is not None else ""
    details = dict(job.get("details") or {})
    return {"kind": "driving", "engine": "network", "job_id": job["id"], "trip_kind": job["kind"], "status": status,
            "step": STEP_OF.get(status, 0), "steps": [STEP_WORDS[s][0 if te else 1] for s in STEPS],
            "next": nxt, "needs_proof": needs, "heading_to": _heading(status), "maps_url": maps_url,
            "from": (job.get("pickup") or {}).get("label", ""), "to": (job.get("drop") or {}).get("label", ""),
            "customer_phone": details.get("contact_phone") or _delivery()._phone_of(job.get("requester") or ""),
            "agreed_fare": job.get("agreed_fare"), "share_location": status in LIVE, "every_seconds": 12,
            "can_release": status in (dj.PARTNER_ACCEPTED, dj.EN_ROUTE_PICKUP, dj.ARRIVED_PICKUP),
            "can_no_show": status == dj.ARRIVED_PICKUP,
            "sos": job["kind"] in dj.RIDE_KINDS and status in LIVE,
            # Owner 2026-12-22: a partner sees the customer's stars only AFTER accepting (never to pick and choose).
            "pay_when": details.get("pay_when") or "after",
            "pay_text": _pay_words(job, details.get("pay_when") or "after", te, driver=True),
            "customer_rating": _customer_stars(container, job.get("requester") or "")}


def _shop_offer(view: Dict[str, Any], seconds_left: int, te: bool) -> Dict[str, Any]:
    return {"kind": "offer", "engine": "shop", "job_id": view["id"], "trip_kind": "local_delivery",
            "shop": view.get("shop", ""), "label": view.get("label", ""), "from": view.get("from", ""),
            "to": view.get("to", ""), "item": view.get("item", ""), "km": view.get("km"), "fee_paise": view.get("fee_paise"),
            "collect_paise": view.get("collect_paise"), "seconds_left": seconds_left, "prices": None,
            "reasons": [{"id": r, "label": DECLINE_WORDS[r][0 if te else 1]} for r in DECLINE_REASONS]}


def _shop_driving(view: Dict[str, Any], te: bool) -> Dict[str, Any]:
    status = view.get("status")
    return {"kind": "driving", "engine": "shop", "job_id": view["id"], "trip_kind": "local_delivery",
            "status": status, "step": 1 if status == "given" else 3, "steps": [STEP_WORDS[s][0 if te else 1] for s in STEPS],
            "next": "picked" if status == "given" else "done", "needs_proof": "", "label": view.get("label", ""),
            "heading_to": "pickup" if status == "given" else "drop", "maps_url": view.get("maps_url", ""),
            **({"way_url": view["way_url"]} if view.get("way_url") else {}),
            "from": view.get("from", ""), "to": view.get("to", ""), "collect_paise": view.get("collect_paise"),
            "change": view.get("change"),  # owner 2026-12-25: the note the customer gives, the change to bring
            "code_needed": bool(view.get("code_needed")),  # #687: the customer's 4-digit delivery code at the door
            "share_location": status in ("given", "picked"), "every_seconds": 12, "shop": view.get("shop", "")}


# ------------------------------------------------------------------ customer
class Point(BaseModel):
    model_config = ConfigDict(extra="forbid")
    label: str = Field(default="", max_length=160)
    latitude: Optional[float] = Field(default=None, ge=-90, le=90)
    longitude: Optional[float] = Field(default=None, ge=-180, le=180)


class RequestBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    kind: str = Field(default="", max_length=30)
    vehicle: str = Field(default="", max_length=20)  # a fare-card vehicle key (bike / auto / cab / parcel_bike ...)
    pickup: Point
    drop: Point
    item: str = Field(default="", max_length=200)
    notes: str = Field(default="", max_length=300)
    te: bool = True
    client_txn_id: str = Field(default="", max_length=64)  # one id for one yes: tapped again after a lost answer = the same trip


@router.post("/request")
def request_trip(body: RequestBody, request: Request) -> dict:
    """Find a person NOW for this trip (any category): the job + the dispatcher; nobody -> the honest card."""
    from app.api.routes.command_center import feature_enabled
    from app.services import rate_limit

    rate_limit.check(request, "dispatch_request", limit=12)
    user = _authenticated_app_user(request)
    container = request.app.state.container
    job = open_request(container, user, body, matching=feature_enabled(container, "delivery.matching"))
    out = card(container, job, user, body.te)
    owed = safety(container).unpaid_once(user)
    if owed:
        out["unpaid_fee"] = {"id": owed["id"], "amount": owed["amount"], "pay": _fee_pay(container, owed)}
    return out


def open_request(container: Any, user: str, body: RequestBody, *, matching: bool, is_test: bool = False, road_km: Optional[float] = None,
                 heat: Optional[Dict[str, Any]] = None, kept: Optional[Dict[str, Any]] = None, run: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    """The job and its first person asked. A tester's job (``is_test``) is asked of testers only, brings the road and the rush its
    amount was worked out from, and ``run`` = how the asking goes (the limit the customer agreed to, how long one person is asked)."""
    kind = body.kind or fares.VEHICLE_KIND.get(body.vehicle, "")
    if kind not in dj.KINDS:
        raise HTTPException(status_code=422, detail={"code": "kind", "message": "Say what it is: ride, parcel, goods ..."})
    delivery = _delivery()
    before = delivery.jobs(container).asked_before(user, body.client_txn_id)
    if before:
        return _same_request(container, before, kind, run)
    pickup = delivery._resolve_point(container, delivery.Point(**body.pickup.model_dump()), "pickup")
    drop = delivery._resolve_point(container, delivery.Point(**body.drop.model_dump()), "drop")
    rule = delivery._service_rule(container, kind, pickup.get("label") or "")
    guard = safety(container)
    if is_passenger(kind) and guard.open_ride_of(user):
        raise HTTPException(status_code=409, detail={
            "code": "one_ride", "message": "You already have a ride running. Finish or cancel it first.",
            "message_te": "మీ రైడ్ ఒకటి ఇప్పటికే నడుస్తోంది. అది అయ్యాక లేదా రద్దు చేశాక కొత్తది అడగండి."})
    ready = _test_partners(container, user) if is_test else [p for p in delivery._partners(container) if not delivery.docs_missing(p)]
    ready = [p for p in ready if dj.can_do(p, str((kept or {}).get("trade") or ""))]
    free_partners = [p for p in ready if not _busy(container, p["id"])]
    heat = heat or rush_near(container, kind, pickup, user, free_partners)
    details: Dict[str, Any] = {"via": "chat", "heat": heat, **(kept or {})}
    if body.vehicle in fares.VEHICLES:
        details["fare_vehicle"] = body.vehicle
        if body.vehicle == "cab_xl":
            details["vehicle_preference"] = "suv"
    if body.item:
        details["item_description"] = body.item
    if body.notes:
        details["notes"] = body.notes
    try:
        job = delivery.jobs(container).create(
            requester=user, kind=kind, pickup=pickup, drop=drop,
            partners=free_partners,
            matching_enabled=matching, integration_ready=lambda key: False,
            details=details, fare_rule=rule, is_test=is_test, road_km=road_km, client_txn_id=body.client_txn_id)
    except DeliveryError as error:
        raise _error(error) from None
    if job.pop("again", False):  # the first tap came in at the same instant: it asks the people
        return job
    if job["status"] == dj.PARTNER_SEARCH:
        cands = _candidates(container, job)
        if cands:
            _apply(container, job["id"], dispatcher(container).start("network", job["id"], cands, {"kind": kind, **(run or {})}))
        else:
            delivery.jobs(container).nobody(job["id"])
            if not is_test:
                demand(container).shown(kind, pickup)
        job = delivery.jobs(container).get(job["id"]) or job
    elif job["status"] in (dj.NEEDS_PARTNER, dj.NEEDS_CONFIGURATION) and not is_test:
        demand(container).shown(kind, pickup)
    log.info("ASKODOX DISPATCH request job=%s kind=%s status=%s heat=%s test=%s", job["id"], kind, job["status"], heat.get("level"), int(is_test))
    return job


def _same_request(container: Any, job: Dict[str, Any], kind: str, run: Optional[Dict[str, Any]]) -> Dict[str, Any]:
    """The same yes again: the trip that is already being asked, never a second set of people. Only when the first try stopped
    before anybody was asked (the server went down in between) does the asking start now."""
    age = (datetime.now(timezone.utc) - datetime.fromisoformat(job["created_at"])).total_seconds()
    if job["status"] == dj.PARTNER_SEARCH and age > 20 and dispatcher(container).get("network", job["id"]) is None:
        cands = _candidates(container, job)
        if cands:
            _apply(container, job["id"], dispatcher(container).start("network", job["id"], cands, {"kind": kind, **(run or {})}))
    return _delivery().jobs(container).get(job["id"]) or job


def rush_near(container: Any, kind: str, pickup: Dict[str, Any], user: str, free_partners: List[Dict[str, Any]]) -> Dict[str, Any]:
    guard = safety(container)
    requests = guard.demand_near(kind, pickup, user)
    return {"level": fares.heat_level(requests, guard.free_near(free_partners, pickup)), "requests": requests,
            "at": datetime.now(timezone.utc).isoformat()}


def _mine(container: Any, user: str, job_id: str) -> Dict[str, Any]:
    job = _delivery().jobs(container).get(job_id)
    if job is None or job["requester"] != user:
        raise HTTPException(status_code=404, detail="Trip not found")
    return job


@router.get("/trips/{job_id}")
def get_trip(job_id: str, request: Request, te: bool = True) -> dict:
    user = _authenticated_app_user(request)
    container = request.app.state.container
    job = _delivery().jobs(container).get(job_id)
    if job is None or user not in (job["requester"], job.get("partner_user")):
        raise HTTPException(status_code=404, detail="Trip not found")
    job = _tick(container, job)
    if job["requester"] == user:
        return card(container, job, user, te)
    return _driver_trip(container, job, te)


class ChooseBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    partner_id: str = Field(min_length=1, max_length=60)


@router.post("/trips/{job_id}/choose")
def choose(job_id: str, body: ChooseBody, request: Request, te: bool = True) -> dict:
    """The customer picks a quote (e.g. the higher-rated person): booked at that person's own amount."""
    user = _authenticated_app_user(request)
    container = request.app.state.container
    _mine(container, user, job_id)
    try:
        got = dispatcher(container).choose("network", job_id, body.partner_id)
    except DispatchError as error:
        raise _error(error) from None
    _apply(container, job_id, got)
    return card(container, _mine(container, user, job_id), user, te)


class ReasonBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    reason: str = Field(default="", max_length=200)
    # None = an older app (never shown a fee): the cancel stays free. False with a fee due = 409 ``fee`` with the amount.
    accept_fee: Optional[bool] = None
    why: str = Field(default="", pattern="^(|not_needed|late|driver_asked)$")  # kept apart: the driver never reads it


def _distances(container: Any, job: Dict[str, Any]) -> tuple:
    """Metres to the pickup of the first and the latest trip point after accept (None when there are none)."""
    pick = job.get("pickup") or {}
    if pick.get("latitude") is None or not job.get("accepted_at"):
        return None, None
    target = (float(pick["latitude"]), float(pick["longitude"]))
    pts = trips(container).points_since(f"network:{job['id']}", job["accepted_at"])
    if not pts:
        return None, None
    return metres((pts[0]["lat"], pts[0]["lng"]), target), metres((pts[-1]["lat"], pts[-1]["lng"]), target)


def fee_for(container: Any, job: Dict[str, Any]) -> int:
    p = _prices(job) or {}
    if job["kind"] == "home_service" and p:  # he stands at the door: his coming is paid; on the way: a small amount
        first, last = _distances(container, job)
        fee = int(job.get("agreed_fare") or 0) if job["status"] == dj.ARRIVED_PICKUP else min(p["cancel_fee"], int(job.get("agreed_fare") or 0))
        return safety(container).fee_due(job, fee=fee, first_metres=first, last_metres=last)
    vehicle = str(p.get("vehicle") or (job.get("details") or {}).get("fare_vehicle") or "")
    first, last = _distances(container, job)
    return safety(container).fee_due(job, fee=fares.cancel_fee(vehicle), first_metres=first, last_metres=last)


def cancel_owed(container: Any, job: Dict[str, Any], why: str = "") -> int:
    """The fee of cancelling now. Nothing when it was the driver's own wish (staff keep the amount and the word)."""
    fee = fee_for(container, job)
    return 0 if fee and why == "driver_asked" and safety(container).driver_asked_free(job["requester"]) else fee


class VisitFeeBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    rupees: int = Field(ge=fares.VISIT_LOWEST, le=fares.VISIT_HIGHEST)


@router.put("/visit-fee")
def set_visit_fee(body: VisitFeeBody, request: Request) -> dict:
    """A home worker's own amount for coming and looking, for the NEXT works."""
    user = _authenticated_app_user(request)
    return {"visit_fee": keep_visit_fee(request.app.state.container, user, body.rupees)}


class PayWhenBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    when: str = Field(pattern="^(before|after)$")


@router.put("/pay-when")
def set_pay_when(body: PayWhenBody, request: Request) -> dict:
    """The driver's own choice, for the NEXT trips. Its own small table: changing it never sends a partner to review."""
    user = _authenticated_app_user(request)
    conn = _db(request.app.state.container)
    try:
        conn.execute(_PAY_WHEN)
        conn.execute("INSERT INTO partner_pay_when (user_id, pay_when, updated_at) VALUES (?,?,?) ON CONFLICT(user_id) DO"
                     " UPDATE SET pay_when = excluded.pay_when, updated_at = excluded.updated_at",
                     (user, body.when, datetime.now(timezone.utc).isoformat()))
        conn.commit()
    finally:
        conn.close()
    return {"pay_when": body.when}


def _direct_pay(container: Any, receiver: str, amount: float, note: str, ref: str) -> Dict[str, Any]:
    """The receiver's OWN UPI (when saved); none = cash. ASKODOX never holds it."""
    try:
        from app.services.payment_methods import PaymentMethods

        ways = PaymentMethods(container.settings.database_path).pay_to(receiver, amount=float(amount), note=note, reference=ref)
        return next(({"upi_link": w["upi_link"]} for w in ways if w.get("upi_link")), {})
    except Exception:
        return {}


def _fee_pay(container: Any, fee: Dict[str, Any]) -> Dict[str, Any]:
    """How the customer pays the partner directly (the partner's own UPI when saved). ASKODOX never holds it."""
    try:
        from app.services.payment_methods import PaymentMethods

        ways = PaymentMethods(container.settings.database_path).pay_to(
            fee["partner_user"], amount=float(fee["amount"]), note="ASKODOX", reference=fee["id"])
    except Exception:
        ways = []
    upi = next((w for w in ways if w.get("upi_link")), None)
    return {"upi_link": upi["upi_link"]} if upi else {"upi_link": ""}


@router.post("/trips/{job_id}/cancel")
def cancel(job_id: str, body: ReasonBody, request: Request, te: bool = True) -> dict:
    user = _authenticated_app_user(request)
    container = request.app.state.container
    return card(container, cancel_trip(container, user, job_id, body), user, te)


def cancel_trip(container: Any, user: str, job_id: str, body: ReasonBody) -> Dict[str, Any]:
    job = _mine(container, user, job_id)
    g = safety(container)
    due = fee_for(container, job) if body.accept_fee is not None else 0
    owed = cancel_owed(container, job, body.why) if due else 0
    if owed and not body.accept_fee:
        raise HTTPException(status_code=409, detail={
            "code": "fee", "amount": owed,
            "message": f"The driver has already started. Cancelling now = ₹{owed} to the driver.",
            "message_te": f"డ్రైవర్ బయలుదేరారు. ఇప్పుడు రద్దు చేస్తే డ్రైవర్‌కి ₹{owed} ఇవ్వాలి."})
    try:
        job = _delivery().jobs(container).cancel_as(job_id, actor=user, note=body.reason,
                                                     allowed=dj.CANCELLABLE) if job["requester"] == user else job
    except DeliveryError as error:
        raise _error(error) from None
    if owed:
        g.record_fee(job, owed)
        _push(container, job.get("partner_user") or "", "రద్దు ఫీజు · Cancel fee",
              f"₹{owed} కస్టమర్ మీకు ఇవ్వాలి · The customer owes you ₹{owed}", f"dispatch:{job_id}:fee", talk_route(job))
    if body.why and job.get("partner_user"):
        g.cancelled_why(job, body.why, due)
        if body.why == "driver_asked":
            log.info("ASKODOX RIDE cancelled at the driver's wish job=%s", job_id)
    dispatcher(container).stop("network", job_id)
    trips(container).end(f"network:{job_id}")
    if job.get("partner_user"):
        _push(container, job["partner_user"], "ట్రిప్ రద్దు · Trip cancelled", "" if body.why else body.reason[:80], f"dispatch:{job_id}:cancel", talk_route(job))
    return job


class RateBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    stars: int = Field(ge=1, le=5)
    reason: str = Field(default="", pattern="^(|late|rude|unsafe|wrong_road|more_money|other)$")


@router.post("/trips/{job_id}/rate")
def rate(job_id: str, body: RateBody, request: Request) -> dict:
    """Stars after the trip: the dispatcher asks better-rated people first next time."""
    return rate_trip(request.app.state.container, _authenticated_app_user(request), job_id, body)


def rate_trip(container: Any, user: str, job_id: str, body: RateBody) -> Dict[str, Any]:
    job = _mine(container, user, job_id)
    if job["status"] not in (dj.DELIVERED, dj.CONFIRMED) or not job.get("partner_id"):
        raise HTTPException(status_code=409, detail={"code": "not_done", "message": "Rate after the trip."})
    if job["status"] == dj.DELIVERED:
        try:
            _delivery().jobs(container).confirm(job_id, requester=user)
        except DeliveryError:
            pass
    if body.reason == "unsafe" or body.stars == 1:
        log.info("ASKODOX RATING low partner job=%s reason=%s", job_id, body.reason)
    return dispatcher(container).rate("network", job_id, job["partner_id"], body.stars, user, body.reason)


@router.get("/trips/{job_id}/photo/{step}")
def photo(job_id: str, step: str, request: Request) -> Response:
    user = _authenticated_app_user(request)
    container = request.app.state.container
    _mine(container, user, job_id)
    got = trips(container).photo(f"network:{job_id}", step)
    if got is None:
        raise HTTPException(status_code=404, detail="No photo")
    return Response(content=got[0], media_type=got[1], headers={"Cache-Control": "private, no-store"})


# How soon Home asks /me again: an offer waits 20 s for its answer, so whoever can get one looks every 15 s. For everybody else
# (almost every open phone) nothing can happen that a push, a return to the app or their own tap does not bring at once.
AGAIN_SOON, AGAIN_LATER = 15, 300


def _carries_for_a_shop(conn: sqlite3.Connection, user: str) -> bool:
    """A shop's own delivery people get 20-second offers too, and have no partner record: their role is delivery, or they are
    green now (free for work; only green people are asked)."""
    from app.services.account_identity import phone_key
    from app.services.pos_delivery_jobs import GREY_AFTER

    try:
        if conn.execute("SELECT 1 FROM pos_members WHERE (app_user_id = ? OR phone_key = ?) AND active = 1 AND role = 'delivery'"
                        " LIMIT 1", (user, phone_key(user) or user)).fetchone():
            return True
        green = conn.execute("SELECT set_at FROM pos_work_status WHERE user_id = ? AND colour = 'free'", (user,)).fetchone()
        return bool(green) and datetime.now(timezone.utc) - datetime.fromisoformat(green[0]) < GREY_AFTER
    except (sqlite3.Error, ValueError):
        return False


def _nothing_going_on(container: Any, user: str) -> Optional[Dict[str, Any]]:
    """The answer for almost every open phone: no trip, no offer, no work, from one connection and a few short looks (full audit
    2026-12-28: 28 ms of the one processor per question, asked by every phone every 15 seconds = 500 phones filled the
    server). None = something of theirs may be going on: look properly."""
    from app.api.routes.platform import user_ref
    from app.database.reader import read_conn

    _delivery().jobs(container), trips(container), safety(container)  # their tables (made once)
    path = container.settings.database_path
    if getattr(_delivery()._resources(container).repo, "db_path", path) != path:
        return None
    open_jobs = (*sorted(OPEN), dj.NEEDS_PARTNER)
    conn = read_conn(path)
    try:
        if conn.execute(f"SELECT 1 FROM delivery_jobs WHERE requester = ? AND status IN ({','.join('?' * len(open_jobs))}) LIMIT 1",
                        (user, *open_jobs)).fetchone():
            return None
        if conn.execute("SELECT 1 FROM trip_ends WHERE customer = ? AND state IN ('open', 'in') AND asked_at >= ? LIMIT 1",
                        (user, (datetime.now(timezone.utc) - timedelta(hours=IN_HOURS)).isoformat())).fetchone():
            return None
        if conn.execute("SELECT 1 FROM pf_records WHERE resource = 'delivery_partners' AND archived = 0 AND"
                        " json_extract(data_json, '$.user_ref') IN (?, ?) LIMIT 1", (user_ref(user), user)).fetchone():
            return None
        if conn.execute("SELECT 1 FROM trip_cancel_fees WHERE partner_user = ? AND state = 'due' LIMIT 1", (user,)).fetchone():
            return None
        if conn.execute("SELECT 1 FROM sqlite_master WHERE name = 'pos_dlv_asks'").fetchone():
            if conn.execute("SELECT 1 FROM pos_dlv_jobs WHERE assignee_user = ? AND status IN ('given', 'picked') LIMIT 1",
                            (user,)).fetchone() or \
               conn.execute("SELECT 1 FROM pos_dlv_jobs j JOIN pos_dlv_asks a ON a.job_id = j.id AND a.user_id = ? WHERE"
                            " j.status = 'asking' LIMIT 1", (user,)).fetchone():
                return None
        return {"trip": None, "offers": [], "driving": [], "partner": None, "consent": TripLive.consent_in(conn, user),
                "fees_owed": [], "again_s": AGAIN_SOON if _carries_for_a_shop(conn, user) else AGAIN_LATER}
    except (sqlite3.Error, ValueError):  # a database without one of the tables yet
        log.exception("dispatch: the short look of /me failed")
        return None


@router.get("/me")
def me(request: Request, te: bool = True) -> dict:
    """Everything the Home strip shows: my live trip (pill + card), offers waiting for me (both engines, with the
    seconds left) and the trips I am driving. Every read advances the open loops. ``again_s`` = when to ask again."""
    user = _authenticated_app_user(request)
    container = request.app.state.container
    quiet = _nothing_going_on(container, user)
    if quiet is not None:
        return quiet
    delivery = _delivery()
    js = delivery.jobs(container)
    out: Dict[str, Any] = {"trip": None, "offers": [], "driving": [], "partner": None,
                           "consent": trips(container).consent(user),
                           "fees_owed": safety(container).fees_of(partner_user=user)[:5]}
    asked = js.for_requester(user, limit=5)
    waiting = safety(container).ends_waiting()
    # a ride whose passenger may still be in the vehicle stands before anything newer
    asked = [j for j in asked if f"network:{j['id']}" in waiting] + [j for j in asked if f"network:{j['id']}" not in waiting]
    for job in asked:
        if f"network:{job['id']}" in waiting or job["status"] in OPEN or (job["status"] == dj.NEEDS_PARTNER and _recent(job)):
            job = _tick(container, job)
            out["trip"] = card(container, job, user, te)
            break
    records = delivery._my_partner_records(container, user)
    if records:
        rec = records[0]
        out["partner"] = {"id": rec["id"], "status": rec["status"], "online": bool((rec.get("data") or {}).get("available")),
                          "docs_missing": delivery.docs_missing(rec), "pay_when": partner_pay_when(container, user)}
        if rec["status"] == "ACTIVE":
            remember_partner(container, rec["id"], user)
            d = dispatcher(container)
            for o in d.offers_for("network", [rec["id"]]):
                job = js.get(o["job_id"])
                if job:
                    job = _tick(container, job)
                    fresh = next((x for x in d.offers_for("network", [rec["id"]]) if x["job_id"] == job["id"]), None)
                    if fresh and job["status"] == dj.PARTNER_SEARCH:
                        out["offers"].append(_driver_offer(container, job, fresh["seconds_left"], te))
        rated = None
        for job in js.for_partner(user, limit=5):
            if job["status"] in LIVE:
                out["driving"].append(_driver_trip(container, job, te))
            elif job["status"] in (dj.DELIVERED, dj.CONFIRMED) and _recent(job, 120):
                rated = rated if rated is not None else _customer_rated(container, user)
                if job["id"] not in rated:
                    out.setdefault("rate_customers", []).append(
                        {"job_id": job["id"], "from": (job.get("pickup") or {}).get("label", ""),
                         "to": (job.get("drop") or {}).get("label", "")})
    try:
        shop = _shop_jobs(request).mine(user)
        d = dispatcher(container)
        timers = {o["job_id"]: o["seconds_left"] for o in d.offers_for("shop", [user])}
        for view in shop.get("offers") or []:
            if view["id"] in timers and view.get("my_answer") == "waiting":
                out["offers"].append(_shop_offer(view, timers[view["id"]], te))
        for view in shop.get("running") or []:
            out["driving"].append(_shop_driving(view, te))
    except Exception:
        log.exception("dispatch: shop side of /me failed")
    going = out["trip"] and (out["trip"].get("ended_ask") or out["trip"].get("status") not in (dj.DELIVERED, dj.CONFIRMED))  # a trip that is over waits for its stars
    waits = going or out["offers"] or out["driving"] or (out["partner"] or {}).get("status") == "ACTIVE"
    if not waits:
        from app.database.reader import read_conn

        waits = _carries_for_a_shop(read_conn(container.settings.database_path), user)
    out["again_s"] = AGAIN_SOON if waits else AGAIN_LATER
    return out


def _recent(job: Dict[str, Any], minutes: int = 30) -> bool:
    try:
        return (datetime.now(timezone.utc) - datetime.fromisoformat(job["updated_at"])).total_seconds() < minutes * 60
    except (KeyError, ValueError):
        return False


# ------------------------------------------------------------------ partner (both engines)
class AnswerBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    answer: str = Field(pattern="^(accept|quote|decline|now|10|20|30)$")
    amount: Optional[float] = Field(default=None, gt=0, le=1_000_000)
    reason: str = Field(default="", pattern="^(|too_far|price_low|break|busy)$")


@router.post("/offers/{engine}/{job_id}/answer")
def answer(engine: str, job_id: str, body: AnswerBody, request: Request, te: bool = True) -> dict:
    """accept = take it at ASKODOX's fair price (the first to accept wins); quote = my own rate (between the minimum
    and the 2x peak); decline = one tap with a reason. Shop people answer now / 10 / 20 / 30 / decline."""
    user = _authenticated_app_user(request)
    container = request.app.state.container
    if engine == "shop":
        mapped = {"accept": "now", "decline": "no"}.get(body.answer, body.answer)
        if mapped not in ("now", "10", "20", "30", "no"):
            raise HTTPException(status_code=422, detail="Answer now, 10, 20, 30 or decline.")
        from app.api.routes.pos import _call

        return _call(_shop_jobs(request).answer, user, job_id, mapped, body.reason)
    if engine != "network":
        raise HTTPException(status_code=404, detail="Unknown engine")
    job, state = answer_offer(container, user, job_id, body)
    if job.get("partner_user") == user and job["status"] in LIVE:
        return _driver_trip(container, job, te)
    return {"kind": "answered", "engine": "network", "job_id": job_id, "state": state}


def answer_offer(container: Any, user: str, job_id: str, body: AnswerBody) -> tuple:
    """What an asked person says to a network job -> (job, how the asking stands)."""
    delivery = _delivery()
    job = delivery.jobs(container).get(job_id)
    if job is None:
        raise HTTPException(status_code=404, detail="Trip not found")
    ids = [p for p in delivery._my_partner_ids(container, user) if p in {o["partner_id"] for o in job.get("offered") or []}]
    if not ids:
        raise HTTPException(status_code=403, detail="This trip was not offered to you")
    pid = ids[0]
    remember_partner(container, pid, user)
    d = dispatcher(container)
    prices = _prices(job)
    if body.answer in ("accept", "now", "quote") and _busy(container, pid, user, skip_job=job_id):
        raise HTTPException(status_code=409, detail={
            "code": "busy_trip", "message": "Finish your running trip first.",
            "message_te": "మీరు నడుపుతున్న ట్రిప్ ముందు పూర్తి చేయండి."})
    try:
        if body.answer in ("accept", "now"):
            trips(container).require(user)
            # Accept = ASKODOX's first number, always; any other amount is a quote the customer sees.
            amount = his_first_amount(container, job, user)
            got = d.answer("network", job_id, pid, "accept", amount=amount)
            if (got.get("run") or {}).get("state") == "quoting":  # his own rate is above what the customer agreed to
                _push(container, job["requester"], "కొత్త రేటు · New quote", f"₹{amount}", f"dispatch:{job_id}:quote:{pid}", talk_route(job))
        elif body.answer == "quote":
            trips(container).require(user)
            problem = fares.check_quote(body.amount or 0, prices)
            if problem:
                limits = f" (₹{prices['minimum']} – ₹{prices['max']})" if prices else ""
                raise HTTPException(status_code=422, detail={"code": problem, "message":
                                    "Your rate must be between the minimum and the peak price" + limits + "."})
            delivery.jobs(container).bid(job_id, by="partner", actor=user, partner_id=pid, amount=float(body.amount),
                                         note="dispatch quote")
            got = d.answer("network", job_id, pid, "quote", amount=float(body.amount))
            if not got.get("won"):
                _push(container, job["requester"], "కొత్త రేటు · New quote", f"₹{float(body.amount):g}",
                      f"dispatch:{job_id}:quote:{pid}", talk_route(job))
        else:
            got = d.answer("network", job_id, pid, "decline", reason=body.reason or "busy")
    except (DispatchError, TripError, DeliveryError) as error:
        raise _error(error) from None
    _apply(container, job_id, got)
    return delivery.jobs(container).get(job_id) or job, (got.get("run") or {}).get("state")


class LocationBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    latitude: float = Field(ge=-90, le=90)
    longitude: float = Field(ge=-180, le=180)
    mocked: bool = False  # the phone says the point came from a fake-GPS app: never kept (cancel fee, safety)


@router.post("/trips/{engine}/{job_id}/location")
def location(engine: str, job_id: str, body: LocationBody, request: Request) -> dict:
    """One point from the person ON this active trip (refused otherwise). Within 100 m of the next stop the trip is
    marked arrived by itself; just after pickup it moves to "on the way"."""
    user = _authenticated_app_user(request)
    container = request.app.state.container
    t = trips(container)
    if body.mocked:
        raise HTTPException(status_code=422, detail={
            "code": "mock_location", "message": "Turn off the fake-location app; trips need your real location.",
            "message_te": "నకిలీ లొకేషన్ యాప్ ఆపేయండి; ట్రిప్‌కి అసలు చోటు కావాలి."})
    if engine == "shop":
        state = _shop_jobs(request).on_trip(user, job_id)
        try:
            got = t.record(f"shop:{job_id}", user, body.latitude, body.longitude, on_trip=state["on_trip"],
                           heading_to=state["heading_to"])
        except TripError as error:
            raise _error(error) from None
        return {**got, "status": state.get("status")}
    if engine != "network":
        raise HTTPException(status_code=404, detail="Unknown engine")
    js = _delivery().jobs(container)
    job = js.get(job_id)
    if job is None:
        raise HTTPException(status_code=404, detail="Trip not found")
    on = job.get("partner_user") == user and job["status"] in LIVE
    try:
        got = t.record(f"network:{job_id}", user, body.latitude, body.longitude, on_trip=on,
                       heading_to=_heading(job["status"]))
        status = job["status"]
        if got["arrived"] and status in (dj.PARTNER_ACCEPTED, dj.EN_ROUTE_PICKUP):
            job = js.advance(job_id, partner_user=user, to=dj.ARRIVED_PICKUP)
            _push(container, job["requester"], "వచ్చారు · They have arrived" if job["kind"] == "home_service" else "డ్రైవర్ వచ్చారు · Your partner has arrived", "",
                  f"dispatch:{job_id}:arrived", talk_route(job))
        elif job["kind"] == "home_service" and status not in (dj.PARTNER_ACCEPTED, dj.EN_ROUTE_PICKUP):
            pass  # he works at that place: only his word or the customer's moves it on
        elif got["arrived"] and status in (dj.IN_TRANSIT,):
            job = js.advance(job_id, partner_user=user, to=dj.ARRIVED_DROP)
        elif status == dj.PICKED_UP and not got["arrived"]:
            job = js.advance(job_id, partner_user=user, to=dj.IN_TRANSIT)
        elif status == dj.PARTNER_ACCEPTED:
            job = js.advance(job_id, partner_user=user, to=dj.EN_ROUTE_PICKUP)
    except (TripError, DeliveryError) as error:
        raise _error(error) from None
    return {**got, "status": job["status"]}


class StepBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    to: str = Field(pattern="^(EN_ROUTE_PICKUP|ARRIVED_PICKUP|PICKED_UP|IN_TRANSIT|ARRIVED_DROP|DELIVERED|picked|done|"
                            "cancelled)$")
    money: str = Field(default="", pattern="^(|cash|upi|prepaid)$")
    code: str = Field(default="", max_length=8)  # shop engine: the customer's delivery code (#687)
    no_code: str = Field(default="", max_length=80)


@router.post("/trips/{engine}/{job_id}/step")
def step(engine: str, job_id: str, body: StepBody, request: Request, te: bool = True) -> dict:
    """The driver's next step. Network: pickup needs the pickup OTP / photo first; a hand-over (not a ride) needs the
    drop OTP / photo before "delivered". Shop: the shop's own picked / done (money cash / UPI / paid before)."""
    user = _authenticated_app_user(request)
    container = request.app.state.container
    if engine == "shop":
        from app.api.routes.pos import _call

        out = _call(_shop_jobs(request).step, user, job_id, body.to, body.money, body.code, body.no_code)
        # Owner 2026-12-22: the same as /api/me/delivery-jobs: the order moves and cash at the door closes its bill.
        from app.api.routes.pos_frontdesk import _desk
        from app.services.fast_order import rider_step
        from app.services.shop_changes import bump

        rider_step(_desk(request), out, body.to, body.money)
        bump(out.get("business_id"))
        return _shop_driving(out, te) if out.get("status") in ("given", "picked") else out
    return _driver_trip(container, take_step(container, user, job_id, body.to), te)


def proof_first(container: Any, job_id: str, to: str) -> None:
    """Boarding needs the customer's OTP (or a photo) through every door; the older one asks it for passenger rides."""
    proofs = trips(container).proofs(f"network:{job_id}")
    if to == dj.PICKED_UP and "pickup" in proofs and not proofs["pickup"]["done"]:
        raise HTTPException(status_code=409, detail={"code": "needs_proof", "message":
                            "Enter the customer's pickup OTP (or take a photo) first."})
    if to == dj.DELIVERED and "drop" in proofs and not proofs["drop"]["done"]:
        raise HTTPException(status_code=409, detail={"code": "needs_proof", "message":
                            "Enter the delivery OTP (or take a photo of the hand-over) first."})


def take_step(container: Any, user: str, job_id: str, to: str) -> Dict[str, Any]:
    js = _delivery().jobs(container)
    job = js.get(job_id)
    if job is None or job.get("partner_user") != user:
        raise HTTPException(status_code=404, detail="Trip not found")
    proof_first(container, job_id, to)
    try:
        job = js.advance(job_id, partner_user=user, to=to)
    except DeliveryError as error:
        raise _error(error) from None
    if job["status"] == dj.DELIVERED and end_ride(container, job):
        return job  # the passenger is asked, not told "done"
    text = {dj.PICKED_UP: "తీసుకున్నారు · Picked up", dj.DELIVERED: "అయింది · Done -- please rate",
            dj.ARRIVED_PICKUP: "డ్రైవర్ వచ్చారు · Arrived", dj.ARRIVED_DROP: "చేరుకున్నారు · Arrived at drop"}.get(job["status"])
    if text:
        _push(container, job["requester"], text, "", f"dispatch:{job_id}:{job['status']}", talk_route(job))
    return job


def end_ride(container: Any, job: Dict[str, Any]) -> bool:
    """The driver ended it: the live place stops. A passenger ride whose end nothing proves (his last point far from the drop, old or
    missing) is asked about: "did you get down?" True = asked. The ride itself stays ended."""
    key = f"network:{job['id']}"
    t = trips(container)
    asked = is_passenger(job["kind"]) and not end_is_proven(t.latest(key), job.get("drop") or {}, datetime.now(timezone.utc)) \
        and safety(container).ask_end(job["id"], job["requester"])
    t.end(key)
    if asked:
        _push(container, job["requester"], "మీరు దిగారా? · Did you get down?",
              "డ్రైవర్ రైడ్ ముగించారు. ఒకసారి చెప్పండి. · The driver ended the ride. Please tell us.",
              f"dispatch:{job['id']}:end")  # Home: the ride stands on top there with the question
    return asked


class ProofBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    step: str = Field(pattern="^(pickup|drop)$")
    otp: str = Field(default="", max_length=8)
    photo_b64: str = Field(default="", max_length=2_100_000)
    mime: str = Field(default="image/jpeg", pattern="^image/(jpeg|png|webp)$")


@router.post("/trips/{engine}/{job_id}/proof")
def proof(engine: str, job_id: str, body: ProofBody, request: Request, te: bool = True) -> dict:
    user = _authenticated_app_user(request)
    container = request.app.state.container
    if engine != "network":
        raise HTTPException(status_code=404, detail="Proof is for ASKODOX partner trips")
    job = _delivery().jobs(container).get(job_id)
    if job is None or job.get("partner_user") != user or job["status"] not in LIVE:
        raise HTTPException(status_code=404, detail="Trip not found")
    photo_bytes = None
    if body.photo_b64:
        try:
            photo_bytes = base64.b64decode(body.photo_b64, validate=True)
        except (binascii.Error, ValueError):
            raise HTTPException(status_code=400, detail="Photo could not be read") from None
    try:
        trips(container).prove(f"network:{job_id}", body.step, otp=body.otp, photo=photo_bytes, mime=body.mime)
    except TripError as error:
        raise _error(error) from None
    return _driver_trip(container, job, te)


# ------------------------------------------------------------------ consent, join, outside
@router.get("/consent")
def get_consent(request: Request) -> dict:
    return trips(request.app.state.container).consent(_authenticated_app_user(request))


@router.post("/consent")
def give_consent(request: Request) -> dict:
    return trips(request.app.state.container).agree(_authenticated_app_user(request))


@router.delete("/consent")
def withdraw_consent(request: Request) -> dict:
    """Withdrawing takes the person offline (no trips without it) and deletes their trip points at once."""
    user = _authenticated_app_user(request)
    container = request.app.state.container
    for rec in _delivery()._my_partner_records(container, user):
        data = dict(rec.get("data") or {})
        if data.get("available"):
            data["available"] = False
            _delivery()._resources(container).repo.update(rec["id"], actor=user, action="availability", data=data)
    running = [f"network:{j['id']}" for j in _delivery().jobs(container).for_partner(user, limit=50) if j["status"] in LIVE]
    return trips(container).withdraw(user, keep=running + safety(container).sos_trips() + safety(container).ends_waiting())


@router.get("/join-invite")
def join_invite(te: bool = True, after: bool = False) -> dict:
    return outside_apps.invite(te, after_handoff=after)


class TapBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    app: str = Field(min_length=1, max_length=20)
    kind: str = Field(default="", max_length=30)
    area: str = Field(default="unknown", max_length=30)


@router.post("/outside/tap")
def outside_tap(body: TapBody, request: Request) -> dict:
    """Counted for the Command Center (which app, which kind, ~10 km area); nothing about the person."""
    from app.services import rate_limit

    rate_limit.check(request, "dispatch_outside_tap", limit=30)
    demand(request.app.state.container).tapped(body.kind or "unknown", body.area, body.app)
    return {"counted": True}


@admin_router.get("/admin/cc/mobility/dispatch")
def admin_dispatch(request: Request, days: int = 30) -> dict:
    """Where ASKODOX needs its own partners: nobody-found counts by kind / area and which outside app people opened."""
    from app.api.routes.platform import _require

    _require(request, "analytics:view")
    container = request.app.state.container
    conn = sqlite3.connect(container.settings.database_path)
    try:
        open_runs = {r[0]: r[1] for r in conn.execute("SELECT engine, COUNT(*) FROM dispatch_runs WHERE state IN"
                                                       " ('running','quoting') GROUP BY engine")}
    except sqlite3.OperationalError:
        open_runs = {}
    finally:
        conn.close()
    return {"outside_demand": demand(container).summary(max(1, min(days, 120))), "open_loops": open_runs}


# ------------------------------------------------------------------ fair cancelling (owner 2026-12-22, rides-safety V2)
@router.post("/trips/network/{job_id}/release")
def release(job_id: str, body: ReasonBody, request: Request, te: bool = True) -> dict:
    """The partner backs out before pickup: no fee to anyone, the loop asks the others again."""
    job = release_trip(request.app.state.container, _authenticated_app_user(request), job_id, body.reason)
    return {"kind": "released", "job_id": job_id, "status": job["status"]}


def release_trip(container: Any, user: str, job_id: str, reason: str) -> Dict[str, Any]:
    js = _delivery().jobs(container)
    try:
        job = js.release(job_id, partner_user=user, reason=reason)
    except DeliveryError as error:
        raise _error(error) from None
    if job["status"] == dj.PARTNER_SEARCH:
        cands = [c for c in _candidates(container, job) if c["id"] not in set(job.get("declined") or [])]
        _apply(container, job_id, dispatcher(container).restart("network", job_id, cands))
    _push(container, job["requester"], "ఇంకొకరిని వెతుకుతున్నాం · Finding someone else",
          "మొదటి డ్రైవర్ రాలేకపోయారు · The first driver could not come", f"dispatch:{job_id}:released", talk_route(job))
    log.info("ASKODOX DISPATCH partner released job=%s", job_id)
    return js.get(job_id) or job


@router.post("/trips/network/{job_id}/no-show")
def no_show(job_id: str, request: Request) -> dict:
    """The partner waited at the pickup and the customer never came: the trip ends with the cancel fee."""
    from app.services.trip_safety import NO_SHOW_MINUTES

    user = _authenticated_app_user(request)
    container = request.app.state.container
    js = _delivery().jobs(container)
    job = js.get(job_id)
    if job is None or job.get("partner_user") != user:
        raise HTTPException(status_code=404, detail="Trip not found")
    arrived = next((h["at"] for h in reversed(job.get("history") or []) if h.get("status") == dj.ARRIVED_PICKUP), "")
    waited = (datetime.now(timezone.utc) - datetime.fromisoformat(arrived)).total_seconds() / 60 if arrived else 0
    if job["status"] != dj.ARRIVED_PICKUP or waited < NO_SHOW_MINUTES:
        raise HTTPException(status_code=409, detail={
            "code": "wait", "message": f"Wait {NO_SHOW_MINUTES} minutes at the pickup first.",
            "message_te": f"పికప్ దగ్గర {NO_SHOW_MINUTES} నిమిషాలు ఆగాక నొక్కండి."})
    p = _prices(job) or {}
    fee = fares.cancel_fee(str(p.get("vehicle") or ""))
    try:
        job = js.cancel_as(job_id, actor=user, note="customer did not come", allowed=(dj.ARRIVED_PICKUP,))
    except DeliveryError as error:
        raise _error(error) from None
    dispatcher(container).stop("network", job_id)
    trips(container).end(f"network:{job_id}")
    if fee:
        safety(container).record_fee(job, fee, why="no_show")
    _push(container, job["requester"], "డ్రైవర్ వెళ్ళిపోయారు · Driver left",
          f"మీరు రాలేదని చెప్పారు. ₹{fee} ఇవ్వాలి · You did not come: ₹{fee} to the driver" if fee else "",
          f"dispatch:{job_id}:no_show")
    return {"kind": "no_show", "job_id": job_id, "fee": fee}


class FeeBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    state: str = Field(pattern="^(paid|waived)$")


@router.get("/fees")
def my_fees(request: Request) -> dict:
    """Cancel fees: what I owe (customer) and what I am owed (partner). Records only; nobody holds money."""
    user = _authenticated_app_user(request)
    s = safety(request.app.state.container)
    return {"owe": s.fees_of(customer=user), "owed": s.fees_of(partner_user=user)}


@router.post("/fees/{fee_id}")
def settle_fee(fee_id: str, body: FeeBody, request: Request) -> dict:
    """The partner says the customer paid (అవును) or lets it go (సరిచెయ్యి = వదిలేయి)."""
    user = _authenticated_app_user(request)
    try:
        return safety(request.app.state.container).settle(fee_id, user, body.state)
    except LookupError:
        raise HTTPException(status_code=404, detail="Fee not found") from None


# ------------------------------------------------------------------ safety on the ride (owner 2026-12-22, PR2)
def _customer_rated(container: Any, partner_user: str) -> set:
    with dispatcher(container)._connect() as conn:
        return {r[0] for r in conn.execute("SELECT job_id FROM dispatch_ratings WHERE engine = 'customer' AND by_user = ?",
                                           (partner_user,))}


def _customer_stars(container: Any, customer: str) -> Optional[float]:
    d = dispatcher(container)
    return d.rating_of("customer", customer) if d.rating_count("customer", customer) >= 3 else None


def _ride_for(container: Any, user: str, job_id: str) -> Dict[str, Any]:
    job = _delivery().jobs(container).get(job_id)
    if job is None or user not in (job["requester"], job.get("partner_user")):
        raise HTTPException(status_code=404, detail="Trip not found")
    return job


def _ride_runs(container: Any, job: Dict[str, Any], user: str) -> bool:
    """A passenger ride that runs, or one the driver ended while its passenger has not said they got down."""
    return job["kind"] in dj.RIDE_KINDS and (job["status"] in LIVE or (
        job["requester"] == user and job["status"] in (dj.DELIVERED, dj.CONFIRMED)
        and safety(container).end_state(job["id"]) in ("open", "in")))


@router.post("/trips/network/{job_id}/sos")
def sos(job_id: str, request: Request) -> dict:
    """The red button on a passenger ride. The phone itself dials 112; here: one record, the ride's points kept 7 days,
    the share text for family, and an alert to ASKODOX staff -- never to the other person on the ride."""
    user = _authenticated_app_user(request)
    container = request.app.state.container
    job = _ride_for(container, user, job_id)
    if not _ride_runs(container, job, user):
        raise HTTPException(status_code=409, detail={"code": "not_live", "message": "SOS works only during a ride.",
                                                      "message_te": "SOS నడుస్తున్న రైడ్‌కి మాత్రమే."})
    side = "customer" if user == job["requester"] else "driver"
    g = safety(container)
    row, new = g.sos(job_id, user, side, trips(container).latest(f"network:{job_id}"))
    token = g.share(job_id, user)  # each side's own link: a driver's SOS never counts as the passenger's sharing
    link = f"https://askodox.com/r/{token}"
    if new:
        log.info("ASKODOX SOS job=%s side=%s", job_id, side)
        try:
            from app.services import owner_otp, ops_alerts

            owner = owner_otp.owner_app_user(container.settings.database_path)
            if owner and owner not in (job["requester"], job.get("partner_user")):
                _push(container, owner, "🔴 SOS", f"రైడ్ {job_id} లో SOS · SOS on a ride", f"dispatch:{job_id}:sos:{row['id']}")
            ops_alerts.run_soon(container)
        except Exception:
            log.exception("dispatch: SOS alert failed")
    return {"kind": "sos", "job_id": job_id, "link": link,
            "share_te": f"నేను ఇబ్బందిలో ఉన్నా. SOS నొక్కాను. వెంటనే నాకు కాల్ చేయండి. నా రైడ్ ఇక్కడ చూడండి: {link}",
            "share_en": f"I am in trouble and pressed SOS. Call me at once. See my ride here: {link}",
            "note_te": "112 పోలీస్, ఇంట్లో వాళ్ళే అసలు సహాయం. ASKODOX స్టాఫ్‌కి కూడా తెలుస్తుంది, కానీ మేము 24 గంటలూ చూడలేం.",
            "note_en": "112 and your family are the real help. ASKODOX staff are told too, but we do not watch 24x7."}


@router.post("/trips/network/{job_id}/share")
def share(job_id: str, request: Request) -> dict:
    """"ఇంట్లో వాళ్ళకి పంపు": a link family can open without the app (no numbers, no fare, no OTP)."""
    user = _authenticated_app_user(request)
    container = request.app.state.container
    job = _mine(container, user, job_id)
    if not _ride_runs(container, job, user):
        raise HTTPException(status_code=409, detail={"code": "not_live", "message": "You can share a ride only while it is running.",
                                                      "message_te": "నడుస్తున్న రైడ్ మాత్రమే పంపవచ్చు."})
    link = f"https://askodox.com/r/{safety(container).share(job_id, user)}"
    return {"link": link, "text_te": f"నా రైడ్ ఇక్కడ చూడండి: {link}", "text_en": f"Follow my ride here: {link}"}


@router.delete("/trips/network/{job_id}/share")
def stop_share(job_id: str, request: Request) -> dict:
    user = _authenticated_app_user(request)
    container = request.app.state.container
    _mine(container, user, job_id)
    return {"stopped": safety(container).stop_share(job_id, user)}


@router.post("/trips/network/{job_id}/share/no")
def no_share(job_id: str, request: Request, te: bool = True) -> dict:
    """"Not needed" under "send this ride home?": not asked again on this ride."""
    user = _authenticated_app_user(request)
    container = request.app.state.container
    job = _mine(container, user, job_id)
    safety(container).no_share(job_id, user)
    return card(container, job, user, te)


class EndedBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    answer: str = Field(pattern="^(out|in)$")


@router.post("/trips/network/{job_id}/ended")
def ended(job_id: str, body: EndedBody, request: Request, te: bool = True) -> dict:
    """"మీరు దిగారా?" out = over. in = the ride stays ended for the driver, SOS and the family link go on, staff are told at once."""
    user = _authenticated_app_user(request)
    container = request.app.state.container
    job = _mine(container, user, job_id)
    g = safety(container)
    if g.end_state(job_id) not in ("open", "in"):
        raise HTTPException(status_code=409, detail={"code": "not_asked", "message": "This ride is over. In danger call 112.",
                                                     "message_te": "ఈ రైడ్ అయిపోయింది. ప్రమాదం అయితే 112 కి కాల్ చేయండి."})
    g.answer_end(job_id, user, body.answer)
    if body.answer == "in":
        log.info("ASKODOX RIDE passenger still in the vehicle job=%s", job_id)
        try:
            from app.services import owner_otp, ops_alerts

            owner = owner_otp.owner_app_user(container.settings.database_path)
            if owner and owner not in (job["requester"], job.get("partner_user")):
                _push(container, owner, "🔴 ఇంకా బండిలోనే", f"రైడ్ {job_id}: డ్రైవర్ ముగించారు, కస్టమర్ దిగలేదు", f"dispatch:{job_id}:in")
            ops_alerts.run_soon(container)
        except Exception:
            log.exception("dispatch: the still-in alert failed")
    return card(container, _delivery().jobs(container).get(job_id) or job, user, te)


class CheckBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    answer: str = Field(pattern="^(yes|edit|no)$")


@router.post("/trips/network/{job_id}/check")
def answer_check(job_id: str, body: CheckBody, request: Request) -> dict:
    """"అంతా బాగుందా?" -- అవును = fine; సరిచెయ్యి = the app opens the share sheet; కాదు = the app opens the SOS sheet."""
    user = _authenticated_app_user(request)
    container = request.app.state.container
    _mine(container, user, job_id)
    return safety(container).answer_check(job_id, user, body.answer)


def _ride_checks(container: Any) -> int:
    """From dispatch_tick: passenger rides with an odd signal (off the line, stopped 5 min, no point 5 min) get ONE
    'అంతా బాగుందా?' (push + card) at most every 15 min. Unanswered -> an ops alert (check_trips)."""
    js = _delivery().jobs(container)
    g, t = safety(container), trips(container)
    asked = 0
    now = datetime.now(timezone.utc)
    with js._connect() as conn:
        rows = conn.execute("SELECT id FROM delivery_jobs WHERE status IN (?, ?, ?)",
                            (dj.PICKED_UP, dj.IN_TRANSIT, dj.ARRIVED_DROP)).fetchall()
    for r in rows:
        job = js.get(r["id"])
        if not job or job["kind"] not in dj.RIDE_KINDS:
            continue
        picked = next((h["at"] for h in reversed(job.get("history") or []) if h.get("status") == dj.PICKED_UP), "")
        if not picked:
            continue
        pick, drop = job.get("pickup") or {}, job.get("drop") or {}
        a = (float(pick["latitude"]), float(pick["longitude"])) if pick.get("latitude") is not None else None
        b = (float(drop["latitude"]), float(drop["longitude"])) if drop.get("latitude") is not None else None
        signal = g.ride_signal(t.points_since(f"network:{job['id']}", picked), a, b, job.get("distance_km"), now)
        if signal and (now - datetime.fromisoformat(picked)).total_seconds() >= 120 \
                and g.ask_check(job["id"], job["requester"], signal):
            asked += 1
            _push(container, job["requester"], "అంతా బాగుందా? · All okay?",
                  "రైడ్ కార్డ్‌లో అవును / కాదు నొక్కండి · Tap yes or no on the ride card",
                  f"dispatch:{job['id']}:check:{now.strftime('%H%M')}")
    if g.unanswered_checks():
        try:
            from app.services import ops_alerts

            ops_alerts.run_soon(container)
        except Exception:
            pass
    return asked


class RateCustomerBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    stars: int = Field(ge=1, le=5)
    reason: str = Field(default="", pattern="^(|late|rude|unsafe|not_paid|other)$")


@router.post("/trips/network/{job_id}/rate-customer")
def rate_customer(job_id: str, body: RateCustomerBody, request: Request) -> dict:
    """The partner's stars for the customer after the trip (shown to the next partner only after they accept)."""
    user = _authenticated_app_user(request)
    container = request.app.state.container
    job = _delivery().jobs(container).get(job_id)
    if job is None or job.get("partner_user") != user:
        raise HTTPException(status_code=404, detail="Trip not found")
    if job["status"] not in (dj.DELIVERED, dj.CONFIRMED):
        raise HTTPException(status_code=409, detail={"code": "not_done", "message": "Rate after the trip.",
                                                      "message_te": "ట్రిప్ అయ్యాక రేటింగ్ ఇవ్వండి."})
    got = dispatcher(container).rate("customer", job_id, job["requester"], body.stars, user, body.reason)
    if body.reason == "unsafe" or body.stars == 1:
        log.info("ASKODOX RATING low customer job=%s reason=%s", job_id, body.reason)
    return {"ok": True, "stars": body.stars} if got else {"ok": False}


# ------------------------------------------------------------------ share page (no sign-in)
page_router = APIRouter(tags=["dispatch-share"])


def _share_view(container: Any, job: Dict[str, Any], mine: bool = True) -> Optional[Dict[str, Any]]:
    """``mine`` = the passenger sent it. Theirs goes on for an hour after the end, to say HOW it ended."""
    status = job["status"]
    if status in (dj.NEEDS_PARTNER, dj.NEEDS_CONFIGURATION):
        return None
    how = ""
    if status in (dj.DELIVERED, dj.CONFIRMED, dj.CANCELLED):
        state = safety(container).end_state(job["id"]) if mine else ""
        if not mine or (state != "in" and not _recent(job, SHARE_AFTER_END)):
            return None
        # "they told us" only when they did: a star or a confirm says nothing about getting down
        how = state or ("cancelled" if status == dj.CANCELLED else "there")
    person = _person(container, job) or {}
    key = f"network:{job['id']}"
    t = trips(container)
    reached = status in (dj.ARRIVED_DROP,)
    eta = t.eta(key, _heading(status)) if status in LIVE else None
    point = None if reached or how in ("out", "there", "cancelled") else t.latest(key)
    return {"from": (job.get("pickup") or {}).get("label", ""), "to": (job.get("drop") or {}).get("label", ""),
            "step": {dj.PICKED_UP: 1, dj.IN_TRANSIT: 2, dj.ARRIVED_DROP: 3}.get(status, 0),
            "how": how, "driver": str(person.get("name") or "").split(" ")[0],
            "vehicle_number": person.get("vehicle_number") if person.get("verified") else "",
            "minutes": (eta or {}).get("minutes"), "point": point,
            "sos": safety(container).sos_of(job["id"])}


def _shared(container: Any, token: str) -> Optional[Dict[str, Any]]:
    job_id = safety(container).shared_job(token)
    job = _delivery().jobs(container).get(job_id) if job_id else None
    return _share_view(container, job, safety(container).share_owner(token) == job["requester"]) if job else None


@page_router.get("/r/{token}", include_in_schema=False)
def share_page(token: str, request: Request):
    from fastapi.responses import HTMLResponse

    from app.services.trip_share_page import render

    data = _shared(request.app.state.container, token)
    return HTMLResponse(render(data, token), status_code=200 if data else 404, headers={
        "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; script-src 'none'; form-action 'none'",
        "Cache-Control": "no-store", "Referrer-Policy": "no-referrer", "X-Robots-Tag": "noindex"})


@page_router.get("/r/{token}/live", include_in_schema=False)
def share_live(token: str, request: Request):
    """Where the ride is now, for its map page."""
    from fastapi.responses import JSONResponse

    from app.services import live_map, rate_limit
    from app.services.trip_share_page import _clock

    rate_limit.check(request, "ride-live", limit=600)  # many phones share one address at a phone company
    data = _shared(request.app.state.container, token)
    if not data or data["how"] or not live_map.on():
        raise HTTPException(status_code=404, detail="Not found")
    point = data.get("point")
    return JSONResponse(live_map.answer(data, point, data.get("minutes"), bool(point) and _clock(point.get("at"))[1]),
                        headers={"Cache-Control": "no-store"})


@page_router.get("/r/{token}/map", include_in_schema=False)
def share_map(token: str, request: Request):
    from fastapi.responses import HTMLResponse, RedirectResponse

    from app.services import live_map
    from app.services.trip_share_page import _has_place, render_map

    data = _shared(request.app.state.container, token)
    if not data or data["how"] or not _has_place(data) or not live_map.on():
        return RedirectResponse(f"/r/{token}", status_code=303)
    return HTMLResponse(render_map(data, token), headers={"Content-Security-Policy": live_map.CSP, "Cache-Control": "no-store",
                                                          "Referrer-Policy": "no-referrer", "X-Robots-Tag": "noindex"})
