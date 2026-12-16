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
        order = try_step("accept", lambda: desk.confirm(business_id, user, oid)) or order
    open_now = order["stage"] not in ("placed", "rejected", "cancelled")
    if open_now and not order.get("invoice") and (pay or data.get("payments")):
        order = try_step("bill", lambda: desk.bill(
            business_id, user, oid, payments=data.get("payments") or None, customer_id=data.get("customer_id") or None,
            pay_full={"method": pay} if pay and not data.get("payments") else None)) or order
    if open_now and data.get("ready_min") and order["stage"] in ("accepted", "preparing"):
        order = try_step("ready", lambda: desk.not_ready(business_id, user, oid, int(data["ready_min"]))) or order
    if kind == "delivery" and order["stage"] not in ("rejected", "cancelled"):
        return ride(desk, jobs, business_id, user, oid, data.get("rider"), str(data.get("rider_label") or ""), problems)
    return {"order": order, "token": token, "job": None, "riders": "", "problems": problems}


def ride(desk: Any, jobs: Any, business_id: str, user: str, order_id: str, rider: Optional[str] = None, label: str = "",
         problems: Optional[List[Dict[str, str]]] = None) -> Dict[str, Any]:
    """The delivery of an order: who is asked + the tracking link. One delivery per order, however often it is asked.
    ``rider``: None / "auto" = ASKODOX asks the shop's own people; a person id; "" = nobody now (only the link)."""
    problems = problems if problems is not None else []
    order = desk.order(business_id, user, order_id)
    if order["kind"] != "delivery":
        raise PosError(409, "kind", "Only a delivery order needs a delivery person.")
    job, riders = jobs.of_order(business_id, user, order_id), ""
    if job is not None:
        riders = "asked" if job["asks"] or job["assignee_user"] else "none"
    else:
        ask: Any = "none" if rider == "" else ([rider] if rider and rider != "auto" else who_to_ask(jobs, business_id, user))
        bill = order.get("invoice") or {}
        collect = int(bill["balance_paise"]) if bill else int(order.get("estimate_paise") or 0)
        body = {"to": (order.get("address") or order.get("customer_name") or order.get("customer_phone") or "-")[:80],
                "item": ", ".join(i["name"] for i in order["items"])[:80], "collect_paise": collect, "auto_first": True,
                "desk_order_id": order_id}
        for who in ([ask, "none"] if ask != "none" else ["none"]):  # the link exists also when nobody could be asked
            try:
                job = jobs.create(business_id, user, {**body, "ask": who})
                riders = "auto" if who == "auto" else ("none" if who == "none" else "asked")
                break
            except PosError as exc:
                problems.append({"step": "rider", "code": exc.code, "message": str(exc)})
        if isinstance(ask, list) and rider and label:  # the chosen person's name is on the order at once
            for person in (rider, ""):
                try:
                    desk.assign(business_id, user, order_id, label, person)
                    break
                except PosError:
                    continue
    order = desk.order(business_id, user, order_id)
    return {"order": order, "token": token_of(order), "job": job, "riders": riders, "problems": problems,
            "place_known": order.get("lat") is not None or len(order.get("address") or "") >= 6}


def rider_step(desk: Any, view: Dict[str, Any], step: str, money: str = "") -> None:
    """What the delivery person taps moves the order too (it used to need the same taps again in Live orders): picked =
    on the way, done = delivered, cash taken at the door = the bill is paid. UPI taken by the person is left for the
    shop to check. Never raises: the person's own step is already saved."""
    order_id, business_id = view.get("desk_order_id") or "", view.get("business_id") or ""
    if not order_id or step not in ("picked", "done"):
        return
    try:
        desk.rider_moved(business_id, order_id, step, view.get("assignee_user") or "", view.get("assignee_label") or "",
                         cash=step == "done" and money == "cash")
    except Exception:
        logger.exception("fast order: rider step not put on order %s", order_id)
