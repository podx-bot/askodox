"""Business Kit ways of working 3-5 (owner 2026-11-24): bookings, job cards, monthly members. Identity from the bearer
token only; shop routes need the shop role (``PosStore._require``); customer routes act only on the caller's own rows."""
from __future__ import annotations

from typing import Any, Dict, List, Optional

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.api.routes.pos import _call, _store, _user
from app.services.pos_memberships import PosMemberships
from app.services.pos_school import PosSchool
from app.services.pos_work import PosBookings, PosJobs, PosMonthly

router = APIRouter(prefix="/api/pos", tags=["POS bookings, jobs, monthly"])


def _notify(request: Request):
    from app.services.push_service import push_service

    container: Any = request.app.state.container

    def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
        try:
            push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)
        except Exception:
            pass

    return notify


def _bookings(request: Request) -> PosBookings:
    return PosBookings(_store(request), notify=_notify(request))


def _jobs(request: Request) -> PosJobs:
    return PosJobs(_store(request), notify=_notify(request))


def _monthly(request: Request) -> PosMonthly:
    return PosMonthly(_store(request), notify=_notify(request))


class BookItemIn(BaseModel):
    id: str = Field(default="", max_length=40)
    name: str = Field(max_length=60)
    mode: str = Field(default="slot", pattern="^(slot|day)$")
    slot_minutes: int = Field(default=30, ge=5, le=1440)
    capacity: int = Field(default=1, ge=1, le=5000)
    price_paise: int = Field(default=0, ge=0)
    deposit_paise: int = Field(default=0, ge=0)
    note: str = Field(default="", max_length=200)
    active: bool = True


class BookingIn(BaseModel):
    item_id: str = Field(default="", max_length=40)
    at: str = Field(default="", max_length=40)  # slot things: the start (IST when no zone)
    from_date: str = Field(default="", max_length=10)  # day things: coming day
    to_date: str = Field(default="", max_length=10)  # day things: leaving day
    people: int = Field(default=1, ge=1, le=5000)
    name: str = Field(default="", max_length=60)
    phone: str = Field(default="", max_length=20)
    note: str = Field(default="", max_length=200)


class StatusIn(BaseModel):
    status: str = Field(max_length=20)


class JobIn(BaseModel):
    item: str = Field(max_length=80)
    details: str = Field(default="", max_length=600)
    name: str = Field(default="", max_length=60)
    phone: str = Field(default="", max_length=20)
    estimate_paise: int = Field(default=0, ge=0)
    advance_paise: int = Field(default=0, ge=0)
    ready_by: str = Field(default="", max_length=10)
    client_txn_id: str = Field(default="", max_length=64)


class JobUpdateIn(BaseModel):
    status: str = Field(default="", max_length=20)
    details: Optional[str] = Field(default=None, max_length=600)
    estimate_paise: Optional[int] = Field(default=None, ge=0)
    advance_paise: Optional[int] = Field(default=None, ge=0)
    ready_by: Optional[str] = Field(default=None, max_length=10)


class PlanIn(BaseModel):
    id: str = Field(default="", max_length=40)
    name: str = Field(max_length=60)
    amount_paise: int = Field(ge=1)
    note: str = Field(default="", max_length=200)
    active: bool = True


class MemberIn(BaseModel):
    plan_id: str = Field(max_length=40)
    name: str = Field(max_length=60)
    phone: str = Field(default="", max_length=20)
    due_day: int = Field(default=5, ge=1, le=28)
    start_month: str = Field(default="", max_length=7)
    note: str = Field(default="", max_length=200)
    client_txn_id: str = Field(default="", max_length=64)  # one id for one yes (said_once.py)


class PayIn(BaseModel):
    month: str = Field(default="", max_length=7)
    amount_paise: int = Field(default=0, ge=0)
    waive: bool = False
    client_txn_id: str = Field(default="", max_length=64)  # one id for one yes (said_once.py)


# ---- bookings: the shop
@router.get("/businesses/{business_id}/book-items")
def book_items(business_id: str, request: Request) -> Dict[str, Any]:
    return {"items": _call(_bookings(request).items, business_id, _user(request, "bookings", 240))}


@router.post("/businesses/{business_id}/book-items")
def save_book_item(business_id: str, body: BookItemIn, request: Request) -> Dict[str, Any]:
    return _call(_bookings(request).save_item, business_id, _user(request, "bookings", 120), body.model_dump())


@router.get("/businesses/{business_id}/bookings")
def shop_bookings(business_id: str, request: Request, day: str = "") -> Dict[str, Any]:
    return _call(_bookings(request).for_business, business_id, _user(request, "bookings", 240), day)


@router.post("/businesses/{business_id}/bookings")
def add_booking(business_id: str, body: BookingIn, request: Request) -> Dict[str, Any]:
    return _call(_bookings(request).add, business_id, _user(request, "bookings", 120), body.model_dump())


@router.post("/businesses/{business_id}/bookings/{booking_id}/status")
def booking_status(business_id: str, booking_id: str, body: StatusIn, request: Request) -> Dict[str, Any]:
    return _call(_bookings(request).set_status, business_id, _user(request, "bookings", 120), booking_id, body.status)


# ---- bookings: a customer
@router.get("/book/{business_id}/free")
def free_to_book(business_id: str, request: Request, at: str = "", from_date: str = "", to_date: str = "",
                 people: int = 1, mode: str = "") -> Dict[str, Any]:
    _user(request, "book-free", 120)
    return _call(_bookings(request).free, business_id, {"at": at, "from_date": from_date, "to_date": to_date,
                                                        "people": people, "mode": mode})


@router.post("/book/{business_id}")
def book(business_id: str, body: BookingIn, request: Request) -> Dict[str, Any]:
    return _call(_bookings(request).book, _user(request, "book", 20), business_id, body.model_dump())


@router.get("/me/bookings")
def my_bookings(request: Request) -> Dict[str, Any]:
    return {"bookings": _call(_bookings(request).mine, _user(request, "bookings-me", 120))}


@router.post("/me/bookings/{booking_id}/cancel")
def cancel_my_booking(booking_id: str, request: Request) -> Dict[str, Any]:
    return _call(_bookings(request).cancel_mine, _user(request, "bookings-me", 30), booking_id)


# ---- job cards
@router.get("/businesses/{business_id}/jobs")
def shop_jobs(business_id: str, request: Request, status: str = "open") -> Dict[str, Any]:
    return _call(_jobs(request).for_business, business_id, _user(request, "jobs", 240), status)


@router.post("/businesses/{business_id}/jobs")
def add_job(business_id: str, body: JobIn, request: Request) -> Dict[str, Any]:
    return _call(_jobs(request).create, business_id, _user(request, "jobs", 120), body.model_dump())


@router.patch("/businesses/{business_id}/jobs/{job_id}")
def update_job(business_id: str, job_id: str, body: JobUpdateIn, request: Request) -> Dict[str, Any]:
    data = {k: v for k, v in body.model_dump().items() if v is not None and v != ""}
    return _call(_jobs(request).update, business_id, _user(request, "jobs", 120), job_id, data)


@router.get("/me/jobs")
def my_jobs(request: Request) -> Dict[str, Any]:
    return {"jobs": _call(_jobs(request).mine, _user(request, "jobs-me", 120))}


# ---- monthly
@router.get("/businesses/{business_id}/monthly/plans")
def monthly_plans(business_id: str, request: Request) -> Dict[str, Any]:
    return {"plans": _call(_monthly(request).plans, business_id, _user(request, "monthly", 240))}


@router.post("/businesses/{business_id}/monthly/plans")
def save_monthly_plan(business_id: str, body: PlanIn, request: Request) -> Dict[str, Any]:
    return _call(_monthly(request).save_plan, business_id, _user(request, "monthly", 60), body.model_dump())


@router.get("/businesses/{business_id}/monthly")
def monthly(business_id: str, request: Request, month: str = "") -> Dict[str, Any]:
    return _call(_monthly(request).month, business_id, _user(request, "monthly", 240), month)


@router.post("/businesses/{business_id}/monthly/members")
def add_monthly_member(business_id: str, body: MemberIn, request: Request) -> Dict[str, Any]:
    return _call(_monthly(request).add_member, business_id, _user(request, "monthly", 120), body.model_dump())


@router.post("/businesses/{business_id}/monthly/members/{member_id}/pay")
def pay_monthly(business_id: str, member_id: str, body: PayIn, request: Request) -> Dict[str, Any]:
    return _call(_monthly(request).pay, business_id, _user(request, "monthly", 120), member_id, body.model_dump())


@router.post("/businesses/{business_id}/monthly/members/{member_id}/status")
def monthly_member_status(business_id: str, member_id: str, body: StatusIn, request: Request) -> Dict[str, Any]:
    return _call(_monthly(request).set_member, business_id, _user(request, "monthly", 120), member_id, body.status)


@router.get("/me/monthly")
def my_monthly(request: Request) -> Dict[str, Any]:
    return {"plans": _call(_monthly(request).mine, _user(request, "monthly-me", 120))}


# ---- term memberships + attendance (owner 2026-11-27)
def _terms(request: Request) -> PosMemberships:
    return PosMemberships(_store(request))


class TermMemberIn(BaseModel):
    name: str = Field(max_length=60)
    phone: str = Field(default="", max_length=20)
    months: int = Field(ge=1, le=36)
    fee_paise: int = Field(ge=1)
    start_date: str = Field(default="", max_length=10)
    paid: bool = False
    method: str = Field(default="cash", max_length=20)
    note: str = Field(default="", max_length=200)
    client_txn_id: str = Field(default="", max_length=64)  # one id for one yes (said_once.py)


class TermRenewIn(BaseModel):
    months: int = Field(default=0, ge=0, le=36)
    amount_paise: int = Field(default=0, ge=0)
    method: str = Field(default="cash", max_length=20)
    client_txn_id: str = Field(default="", max_length=64)  # one id for one yes (said_once.py)


class TermVisitIn(BaseModel):
    came: bool = True


class TermCheckInIn(BaseModel):
    code: str = Field(max_length=12)


@router.get("/businesses/{business_id}/memberships")
def term_members(business_id: str, request: Request) -> Dict[str, Any]:
    return _call(_terms(request).overview, business_id, _user(request, "members", 240))


@router.post("/businesses/{business_id}/memberships")
def add_term_member(business_id: str, body: TermMemberIn, request: Request) -> Dict[str, Any]:
    return _call(_terms(request).add, business_id, _user(request, "members", 120), body.model_dump())


@router.post("/businesses/{business_id}/memberships/{member_id}/renew")
def renew_term_member(business_id: str, member_id: str, body: TermRenewIn, request: Request) -> Dict[str, Any]:
    return _call(_terms(request).renew, business_id, _user(request, "members", 120), member_id, body.model_dump())


@router.post("/businesses/{business_id}/memberships/{member_id}/status")
def term_member_status(business_id: str, member_id: str, body: StatusIn, request: Request) -> Dict[str, Any]:
    return _call(_terms(request).set_status, business_id, _user(request, "members", 120), member_id, body.status)


@router.get("/businesses/{business_id}/memberships/attendance")
def term_attendance(business_id: str, request: Request) -> Dict[str, Any]:
    return _call(_terms(request).attendance, business_id, _user(request, "members", 240))


@router.post("/businesses/{business_id}/memberships/{member_id}/visit")
def term_visit(business_id: str, member_id: str, body: TermVisitIn, request: Request) -> Dict[str, Any]:
    return _call(_terms(request).mark, business_id, _user(request, "members", 600), member_id, body.came)


@router.get("/businesses/{business_id}/memberships/report")
def term_report(business_id: str, request: Request, month: str = "") -> Dict[str, Any]:
    return _call(_terms(request).report, business_id, _user(request, "members", 120), month)


@router.get("/me/memberships")
def my_memberships(request: Request) -> Dict[str, Any]:
    return {"memberships": _call(_terms(request).mine, _user(request, "members-me", 120))}


@router.post("/me/memberships/{business_id}/check-in")
def my_membership_check_in(business_id: str, body: TermCheckInIn, request: Request) -> Dict[str, Any]:
    return _call(_terms(request).check_in, _user(request, "members-checkin", 30), business_id, body.code)


class CollectForIn(BaseModel):
    kind: str = Field(pattern="^(job|booking|member|desk)$")
    ref_id: str = Field(max_length=60)
    month: str = Field(default="", max_length=7)


@router.post("/businesses/{business_id}/collect/for")
def collect_for(business_id: str, body: CollectForIn, request: Request) -> dict:
    """The OWNER's own UPI QR for a job card balance / booking price / monthly due; both sides hear when the money's
    notice arrives, and the owner's confirmation records it on the card (money never touches ASKODOX)."""
    from app.api.routes.pos import _payment_alerts, _with_share
    from app.services import pos_collect_refs

    return _with_share(request, _call(pos_collect_refs.ask, _store(request), _payment_alerts(request), business_id,
                                      _user(request), body.kind, body.ref_id, body.month))


class BranchesIn(BaseModel):
    name: str = Field(default="", max_length=60)
    business_ids: list = Field(min_length=2, max_length=30)


def _branches(request: Request):
    from app.services.pos_branches import PosBranches

    return PosBranches(_store(request))


@router.get("/me/branches")
def my_branches(request: Request) -> dict:
    """The owner's own shops + the groups he linked (shared delivery pool + all-branches view)."""
    return _call(_branches(request).mine, _user(request))


@router.put("/me/branches")
def save_branches(body: BranchesIn, request: Request) -> dict:
    return _call(_branches(request).save, _user(request), body.name, [str(b) for b in body.business_ids])


@router.delete("/me/branches/{business_id}")
def leave_branches(business_id: str, request: Request) -> dict:
    return _call(_branches(request).leave, _user(request), business_id)


@router.get("/me/branches/{group_id}/overview")
def branches_overview(group_id: str, request: Request, local_date: str = "") -> dict:
    from datetime import datetime, timedelta, timezone

    day = local_date or (datetime.now(timezone.utc) + timedelta(hours=5, minutes=30)).strftime("%Y-%m-%d")
    return _call(_branches(request).overview, _user(request), group_id, day)


# ---- school / tuition / college register (owner 2026-11-28)
def _school(request: Request) -> PosSchool:
    return PosSchool(_store(request))


class SchoolClassIn(BaseModel):
    name: str = Field(max_length=40)
    teacher: str = Field(default="", max_length=60)


class SchoolPickupIn(BaseModel):
    name: str = Field(max_length=60)
    relation: str = Field(default="", max_length=30)


class SchoolStudentIn(BaseModel):
    class_id: str = Field(max_length=60)
    name: str = Field(max_length=60)
    parent_name: str = Field(default="", max_length=60)
    parent_phone: str = Field(default="", max_length=20)
    hostel: bool = False
    pickups: list[SchoolPickupIn] = Field(default_factory=list, max_length=8)


class SchoolPickupsIn(BaseModel):
    pickups: list[SchoolPickupIn] = Field(default_factory=list, max_length=8)


class SchoolRegisterIn(BaseModel):
    absent: list[str] = Field(default_factory=list, max_length=400)
    day: str = Field(default="", max_length=10)


class SchoolGateIn(BaseModel):
    kind: str = Field(default="pickup", max_length=10)
    who_name: str = Field(max_length=60)
    relation: str = Field(default="", max_length=30)
    reason: str = Field(default="", max_length=120)


class SchoolSickIn(BaseModel):
    complaint: str = Field(max_length=160)
    action: str = Field(default="", max_length=160)
    outcome: str = Field(default="room", max_length=10)
    follow_up: str = Field(default="", max_length=10)


@router.get("/businesses/{business_id}/school")
def school_classes(business_id: str, request: Request) -> Dict[str, Any]:
    return _call(_school(request).classes, business_id, _user(request, "school", 240))


@router.get("/businesses/{business_id}/school/today")
def school_today(business_id: str, request: Request) -> Dict[str, Any]:
    return _call(_school(request).today, business_id, _user(request, "school", 240))


@router.post("/businesses/{business_id}/school/classes")
def school_add_class(business_id: str, body: SchoolClassIn, request: Request) -> Dict[str, Any]:
    return _call(_school(request).add_class, business_id, _user(request, "school", 120), body.model_dump())


@router.post("/businesses/{business_id}/school/students")
def school_add_student(business_id: str, body: SchoolStudentIn, request: Request) -> Dict[str, Any]:
    return _call(_school(request).add_student, business_id, _user(request, "school", 240), body.model_dump())


@router.put("/businesses/{business_id}/school/students/{student_id}/pickups")
def school_set_pickups(business_id: str, student_id: str, body: SchoolPickupsIn, request: Request) -> Dict[str, Any]:
    return _call(_school(request).set_pickups, business_id, _user(request, "school", 120), student_id,
                 [p.model_dump() for p in body.pickups])


@router.post("/businesses/{business_id}/school/classes/{class_id}/register")
def school_register(business_id: str, class_id: str, body: SchoolRegisterIn, request: Request) -> Dict[str, Any]:
    return _call(_school(request).register, business_id, _user(request, "school", 240), class_id, body.absent, body.day)


@router.post("/businesses/{business_id}/school/students/{student_id}/gate")
def school_gate(business_id: str, student_id: str, body: SchoolGateIn, request: Request) -> Dict[str, Any]:
    return _call(_school(request).gate, business_id, _user(request, "school", 600), student_id, body.model_dump())


@router.post("/businesses/{business_id}/school/students/{student_id}/sick")
def school_sick(business_id: str, student_id: str, body: SchoolSickIn, request: Request) -> Dict[str, Any]:
    return _call(_school(request).sick, business_id, _user(request, "school", 240), student_id, body.model_dump())


@router.post("/businesses/{business_id}/school/health/{health_id}/recovered")
def school_recovered(business_id: str, health_id: str, request: Request) -> Dict[str, Any]:
    return _call(_school(request).recovered, business_id, _user(request, "school", 240), health_id)


@router.get("/businesses/{business_id}/school/report")
def school_report(business_id: str, request: Request, month: str = "") -> Dict[str, Any]:
    return _call(_school(request).report, business_id, _user(request, "school", 120), month)


# ---- way 8: seats / tickets (owner 2026-11-30: cinema screens, buses, event halls -- one engine)
def _seats(request: Request):
    from app.services.pos_seats import PosSeats

    return PosSeats(_store(request), notify=_notify(request))


class SeatUnitIn(BaseModel):
    id: str = Field(default="", max_length=40)
    name: str = Field(min_length=1, max_length=40)
    rows: int = Field(ge=1, le=40)
    per_row: int = Field(ge=1, le=60)
    classes: str = Field(default="", max_length=200)


class SeatShowIn(BaseModel):
    unit_id: str = Field(min_length=1, max_length=40)
    title: str = Field(min_length=1, max_length=80)
    starts_at: str = Field(min_length=10, max_length=40)
    prices: Dict[str, int] = Field(default_factory=dict)


class SeatPickIn(BaseModel):
    seats: list[str] = Field(min_length=1, max_length=10)
    name: str = Field(default="", max_length=60)
    phone: str = Field(default="", max_length=20)


class SeatStatusIn(BaseModel):
    status: str = Field(pattern="^(used|cancelled)$")


@router.get("/businesses/{business_id}/seat-units")
def seat_units(business_id: str, request: Request) -> Dict[str, Any]:
    return {"units": _call(_seats(request).units, business_id, _user(request, "seats", 240))}


@router.post("/businesses/{business_id}/seat-units")
def save_seat_unit(business_id: str, body: SeatUnitIn, request: Request) -> Dict[str, Any]:
    return _call(_seats(request).save_unit, business_id, _user(request, "seats", 120), body.model_dump())


@router.get("/businesses/{business_id}/shows")
def seat_shows(business_id: str, request: Request) -> Dict[str, Any]:
    return {"shows": _call(_seats(request).shows, business_id, _user(request, "seats", 240))}


@router.post("/businesses/{business_id}/shows")
def add_seat_show(business_id: str, body: SeatShowIn, request: Request) -> Dict[str, Any]:
    return _call(_seats(request).add_show, business_id, _user(request, "seats", 120), body.model_dump())


@router.get("/businesses/{business_id}/shows/{show_id}")
def seat_show(business_id: str, show_id: str, request: Request) -> Dict[str, Any]:
    _user(request, "seats", 600)
    return _call(_seats(request).show, business_id, show_id)


@router.get("/businesses/{business_id}/shows/{show_id}/tickets")
def show_tickets(business_id: str, show_id: str, request: Request) -> Dict[str, Any]:
    return {"tickets": _call(_seats(request).tickets, business_id, _user(request, "seats", 240), show_id)}


@router.post("/businesses/{business_id}/shows/{show_id}/sell")
def sell_seats(business_id: str, show_id: str, body: SeatPickIn, request: Request) -> Dict[str, Any]:
    return _call(_seats(request).sell, business_id, _user(request, "seats", 240), show_id, body.seats, body.name,
                 body.phone)


@router.post("/businesses/{business_id}/tickets/{ticket_id}/status")
def ticket_status(business_id: str, ticket_id: str, body: SeatStatusIn, request: Request) -> Dict[str, Any]:
    return _call(_seats(request).set_status, business_id, _user(request, "seats", 240), ticket_id, body.status)


@router.get("/shops/{business_id}/shows")
def public_shows(business_id: str, request: Request) -> Dict[str, Any]:
    """What a customer sees: the business's open shows / trips with free seats (signed in)."""
    _user(request, "seats-public", 300)
    return {"shows": _call(_seats(request).shows, business_id, public=True)}


@router.post("/shops/{business_id}/shows/{show_id}/book")
def book_seats(business_id: str, show_id: str, body: SeatPickIn, request: Request) -> Dict[str, Any]:
    return _call(_seats(request).book, _user(request, "seats-book", 30), business_id, show_id, body.seats)


@router.get("/me/tickets")
def my_tickets(request: Request) -> Dict[str, Any]:
    return {"tickets": _call(_seats(request).mine, _user(request, "seats", 240))}


@router.post("/me/tickets/{ticket_id}/cancel")
def cancel_my_ticket(ticket_id: str, request: Request) -> Dict[str, Any]:
    return _call(_seats(request).cancel_mine, _user(request, "seats", 60), ticket_id)


# ---- Owner 2026-12-11 (BookMyShow kind of booking, no partner): gate QR check, shows near me, repeat shows,
# the venue's cancel rule; partner inventory (chains / bus / rail) behind flag tickets.partner_inventory (OFF).
class GateCodeIn(BaseModel):
    code: str = Field(min_length=10, max_length=120)


class GateConfirmIn(GateCodeIn):
    answer: str = Field(pattern="^(yes|no|stop)$")


class RepeatShowsIn(BaseModel):
    unit_id: str = Field(min_length=1, max_length=40)
    title: str = Field(min_length=1, max_length=80)
    times: list[str] = Field(min_length=1, max_length=8)
    start_date: str = Field(min_length=10, max_length=10)
    days: int = Field(default=1, ge=1, le=14)
    prices: Dict[str, int] = Field(default_factory=dict)


class SeatRulesIn(BaseModel):
    cancel_hours: int = Field(ge=0, le=72)


@router.post("/businesses/{business_id}/gate/preview")
def gate_preview(business_id: str, body: GateCodeIn, request: Request) -> Dict[str, Any]:
    """The venue's camera read a ticket QR: who / which seats / when, then 'లోపలికి పంపనా? అవును / సరిచెయ్యి / కాదు'."""
    return _call(_seats(request).entry_preview, business_id, _user(request, "seats-gate", 600), body.code)


@router.post("/businesses/{business_id}/gate/confirm")
def gate_confirm(business_id: str, body: GateConfirmIn, request: Request) -> Dict[str, Any]:
    return _call(_seats(request).entry_confirm, business_id, _user(request, "seats-gate", 600), body.code,
                 body.answer)


@router.post("/businesses/{business_id}/shows/repeat")
def repeat_seat_shows(business_id: str, body: RepeatShowsIn, request: Request) -> Dict[str, Any]:
    return _call(_seats(request).add_shows_repeat, business_id, _user(request, "seats", 60), body.model_dump())


@router.get("/businesses/{business_id}/seat-rules")
def seat_rules(business_id: str, request: Request) -> Dict[str, Any]:
    return _call(_seats(request).rules, business_id, _user(request, "seats", 240))


@router.post("/businesses/{business_id}/seat-rules")
def save_seat_rules(business_id: str, body: SeatRulesIn, request: Request) -> Dict[str, Any]:
    return _call(_seats(request).set_cancel_hours, business_id, _user(request, "seats", 60), body.cancel_hours)


def _partner_shows(request: Request, user: str, lat: float, lng: float, q: str, date: str) -> list:
    """Partner (chain / bus / rail) shows only with the flag ON and for a tester; today only the sandbox exists."""
    from app.api.routes.command_center import feature_enabled
    from app.api.routes.test_runs import who_tests
    from app.services import ticket_partners

    container: Any = request.app.state.container
    try:
        if not feature_enabled(container, ticket_partners.FLAG):
            return []
        staff, is_tester = who_tests(request, user)
        if not (staff or is_tester):
            return []
    except Exception:
        return []
    return ticket_partners.partner_shows(ticket_partners.providers(), lat, lng, q, date)


@router.get("/shows/near")
def shows_near(request: Request, lat: float, lng: float, q: str = "", date: str = "",
               radius_km: float = 25.0) -> Dict[str, Any]:
    """Open shows / trips with free seats at venues near a place, soonest first (signed in)."""
    user = _user(request, "seats-near", 120)
    partner = _partner_shows(request, user, lat, lng, q[:60], date[:10])
    return _call(_seats(request).near, lat, lng, q=q[:60], date=date[:10], radius_km=radius_km,
                 partner_shows=partner)


# ---- Recipe stock (owner 2026-12-01): a sellable item's ingredients come out of stock with every bill.
class RecipeLineIn(BaseModel):
    product_id: str = Field(max_length=80)
    qty_milli: int = Field(ge=1, le=10_000_000)


class RecipeIn(BaseModel):
    batch_milli: int = Field(ge=1, le=10_000_000)
    lines: List[RecipeLineIn] = Field(default_factory=list, max_length=40)


def _recipes(request: Request):
    from app.services.pos_recipes import PosRecipes

    return PosRecipes(_store(request))


@router.get("/businesses/{business_id}/recipes/{product_id}")
def recipe_get(business_id: str, product_id: str, request: Request) -> dict:
    return _call(_recipes(request).get, business_id, _user(request), product_id)


@router.put("/businesses/{business_id}/recipes/{product_id}")
def recipe_put(business_id: str, product_id: str, body: RecipeIn, request: Request) -> dict:
    return _call(_recipes(request).save, business_id, _user(request), product_id, body.batch_milli,
                 [line.model_dump() for line in body.lines])


class RecipeFromChatIn(BaseModel):
    name: str = Field(min_length=1, max_length=60)


@router.post("/recipes/from-chat")
def recipe_from_chat(body: RecipeFromChatIn, request: Request) -> dict:
    """The person's saved chat SOP -> the recipe of the same-named item in each shop they may manage stock in."""
    from app.services.chat_sop import ChatSop
    from app.services.pos_store import PosError

    user = _user(request)
    container: Any = request.app.state.container
    sop = ChatSop(container.settings.database_path).find(user, body.name)
    if sop is None:
        raise HTTPException(status_code=404, detail={"code": "no_sop", "message": "No saved measures by that name."})
    store = _store(request)
    shops = []
    for shop in store.my_businesses(user):
        try:
            shops.append({"business_id": shop["id"], "shop": shop.get("name", ""),
                          **_recipes(request).from_sop(shop["id"], user, sop)})
        except PosError:
            continue
    return {"shops": shops}
