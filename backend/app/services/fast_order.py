"""A counter parcel / delivery / table order in ONE call (owner 2026-12-16: "only Cash is fast, parcel and delivery are
slow; all of them must be 5x faster than a person").

Before: place -> accept on another page -> bill -> choose a person -> link, each its own tap and its own wait. Now the
cashier's one tap carries the whole order and this module runs the steps the shop already has (``PosFrontDesk``,
``PosDeliveryJobs``); it keeps no data of its own.

* Sent again with the same ``client_txn_id`` (no answer came) = the same order: every step looks at what is already done.
* The order itself is what must not fail. A later step that is refused (no right to accept, nobody to ask) comes back in
  ``problems`` and the order stays in Live orders.
* Who goes: the shop's own free delivery people are asked by themselves; nobody has said "free" = its delivery people
  who are not off; nobody at all = ``riders`` "none" and the app offers the outside apps. Nothing is booked outside and
  nothing is sent to the customer by ASKODOX itself.
* No address: the customer marks their own place on the tracking link (``set_place``)."""
from __future__ import annotations

import logging
import re
from typing import Any, Dict, List, Optional

from app.services.pos_delivery_jobs import spot
from app.services.pos_store import PosError

logger = logging.getLogger(__name__)
PAY_WAYS = ("cash", "upi", "card")


def token_of(order: Dict[str, Any]) -> int:
    """The token of an order that is read again (it is written first in the note)."""
    found = re.match(r"Token (\d+)\.", str(order.get("notes") or ""))
    return int(order.get("token") or (found.group(1) if found else 0))


def who_to_ask(jobs: Any, business_id: str, user: str) -> Any:
    """"auto" = somebody is free (one by one, 20 s); a list = the shop's delivery people when nobody said "free"; "none"."""
    people = [p for p in jobs.people(business_id, user)["people"] if p["id"] != user]
    if any(p["colour"] == "free" for p in people):
        return "auto"
    own = [p["id"] for p in people if p["role"] == "delivery" and p["colour"] != "off"]
    return own or "none"


def run(desk: Any, jobs: Any, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
    kind = str(data.get("kind") or "takeaway")
    pay = str(data.get("pay") or "")
    if pay and pay not in PAY_WAYS:
        raise PosError(400, "pay", "pay must be cash, upi or card.")
    problems: List[Dict[str, str]] = []

    def try_step(name: str, action: Any) -> Optional[Dict[str, Any]]:
        try:
            return action()
        except PosError as exc:
            problems.append({"step": name, "code": exc.code, "message": str(exc)})
        except Exception:
            logger.exception("fast order: %s failed", name)
            problems.append({"step": name, "code": "failed", "message": "This step was not done."})
        return None

    order = desk.place(user, None, {**data, "address_later": kind == "delivery"}, business_id=business_id, source="counter")
    token, oid = token_of(order), order["id"]
    if order["stage"] == "placed":
        order = try_step("accept", lambda: desk.confirm(business_id, user, oid, counter=True)) or order
    open_now = order["stage"] not in ("placed", "rejected", "cancelled")
    said_paid = bool(pay or data.get("payments"))
    if open_now and not order.get("invoice") and said_paid:
        order = try_step("bill", lambda: desk.bill(
            business_id, user, oid, payments=data.get("payments") or None, customer_id=data.get("customer_id") or None,
            pay_full={"method": pay} if pay and not data.get("payments") else None)) or order
    if open_now and data.get("ready_min") and order["stage"] in ("accepted", "preparing"):
        order = try_step("ready", lambda: desk.not_ready(business_id, user, oid, int(data["ready_min"]))) or order
    if kind == "delivery" and open_now:
        return ride(desk, jobs, business_id, user, oid, data.get("rider"), problems, paid=said_paid)
    return {"order": order, "token": token, "job": None, "riders": "", "place_known": True, "problems": problems}


def ride(desk: Any, jobs: Any, business_id: str, user: str, order_id: str, rider: Optional[str] = None,
         problems: Optional[List[Dict[str, str]]] = None, *, paid: bool = False) -> Dict[str, Any]:
    """The delivery of an order: who is asked + the tracking link. One delivery per order, however often it is asked; with
    nobody waiting on it, the same delivery asks again. ``rider``: None / "auto" = ASKODOX asks the shop's own people; a
    person id; "" = nobody now (only the link). ``paid`` = the cashier has the money: nothing is collected at the door,
    even when the bill itself could not be made."""
    problems = problems if problems is not None else []
    order = desk.order(business_id, user, order_id)
    if order["kind"] != "delivery":
        raise PosError(409, "kind", "Only a delivery order needs a delivery person.")
    chosen = bool(rider and rider != "auto")
    ask: Any = "none" if rider == "" else ([rider] if chosen else who_to_ask(jobs, business_id, user))
    job, riders = jobs.of_order(business_id, user, order_id), ""
    if job is None:
        collect = 0 if paid else int(order["due_paise"])
        body = {"to": (order.get("address") or order.get("customer_name") or "కస్టమర్ · Customer")[:80],
                "item": ", ".join(i["name"] for i in order["items"])[:80], "collect_paise": collect, "auto_first": True,
                "desk_order_id": order_id, "once": True}
        for who in ([ask, "none"] if ask != "none" else ["none"]):  # the link exists also when nobody could be asked
            try:
                job = jobs.create(business_id, user, {**body, "ask": who})
                break
            except PosError as exc:
                problems.append({"step": "rider", "code": exc.code, "message": str(exc)})
    elif job["status"] == "asking" and ask != "none" and (chosen or not waiting(job)):
        try:
            job = jobs.ask_again(business_id, user, job["id"], ask)
        except PosError as exc:
            problems.append({"step": "rider", "code": exc.code, "message": str(exc)})
    if job is not None:
        riders = "asked" if job["assignee_user"] or waiting(job) else "none"
    order = desk.order(business_id, user, order_id)
    return {"order": order, "token": token_of(order), "job": job, "riders": riders, "problems": problems,
            "place_known": order.get("lat") is not None or len(order.get("address") or "") >= 6}


def say_place(desk: Any, jobs: Any, business_id: str, user: str, order_id: str, text: str, phone: str = "", lat: Any = None,
              lng: Any = None) -> Dict[str, Any]:
    """The cashier said where it goes, or showed it on the map; the people asked / going are told."""
    order = desk.say_place(business_id, user, order_id, text, phone, lat, lng)
    job = jobs.of_order(business_id, user, order_id)
    if job and job["status"] in ("asking", "given", "picked") and (
            len(str(text or "").strip()) >= 2 or spot(lat, lng)):
        jobs.place_came(jobs.token_of(job["id"]), order, by_shop=True)
    return {"order_id": order_id, "place": order["address"] or "", "customer_phone": order["customer_phone"] or "",
            "place_marked": order["lat"] is not None}


def waiting(job: Dict[str, Any]) -> bool:
    """Somebody can still say yes."""
    return any(a["answer"] != "no" for a in job["asks"])


def rider_step(desk: Any, view: Dict[str, Any], step: str, money: str = "") -> None:
    """What the delivery person taps moves the order too (it used to need the same taps again in Live orders): picked =
    on the way, done = delivered, cash taken at the door = the bill is paid. UPI taken by the person is left for the
    shop to check. Never raises: the person's own step is already saved."""
    order_id, business_id = view.get("desk_order_id") or "", view.get("business_id") or ""
    if not order_id or step not in ("picked", "done", "cancelled"):
        return
    try:
        desk.rider_moved(business_id, order_id, step, view.get("assignee_user") or "", view.get("assignee_label") or "",
                         cash=step == "done" and money == "cash")
    except Exception:
        logger.exception("fast order: rider step not put on order %s", order_id)
