"""Hospital Kit (hospital_kit.py, owner 2026-12-01). Shop routes need the shop role (``PosStore._require``); the OP
suggestion is public per hospital (rate-limited, nothing stored); a token from the app is the caller's own phone."""
from __future__ import annotations

from typing import Any, Dict, List

from fastapi import APIRouter, Request
from pydantic import BaseModel, Field

from app.api.routes.followups import plans
from app.api.routes.pos import _call, _store, _user
from app.services import rate_limit
from app.services.hospital_kit import HospitalKit

router = APIRouter(prefix="/api", tags=["Hospital Kit"])


def kit(request: Request) -> HospitalKit:
    followups = plans(request)
    return HospitalKit(_store(request), followups, notify=followups.notify)


def _te(request: Request) -> bool:
    return not str(request.query_params.get("lang") or "te").startswith("en")


class DoctorIn(BaseModel):
    id: str = Field(default="", max_length=40)
    name: str = Field(max_length=60)
    department: str = Field(max_length=30)
    room: str = Field(default="", max_length=30)
    fee_paise: int = Field(default=0, ge=0, le=10_000_000)
    days: str = Field(default="", max_length=40)
    start: str = Field(default="09:00", max_length=5)
    until: str = Field(default="17:00", max_length=5)
    minutes: int = Field(default=10, ge=3, le=60)


class SuggestIn(BaseModel):
    text: str = Field(max_length=400)


class TokenIn(BaseModel):
    doctor_id: str = Field(max_length=40)
    name: str = Field(max_length=60)
    phone: str = Field(default="", max_length=20)
    complaint: str = Field(default="", max_length=300)
    client_txn_id: str = Field(default="", max_length=64)  # one id for one yes (said_once.py)


class StatusIn(BaseModel):
    status: str = Field(pattern="^(waiting|in|done|cancelled)$")


class AllergyIn(BaseModel):
    allergies: str = Field(default="", max_length=200)
    notes: str = Field(default="", max_length=300)


class LineIn(BaseModel):
    medicine: str = Field(max_length=80)
    dose: str = Field(default="", max_length=40)
    times: str = Field(default="", max_length=40)
    food: str = Field(default="any", pattern="^(before|after|any)$")
    days: int = Field(default=1, ge=1, le=365)
    when_needed: bool = False
    note: str = Field(default="", max_length=80)


class RxIn(BaseModel):
    lines: List[LineIn] = Field(min_length=1, max_length=15)
    tests: str = Field(default="", max_length=200)
    follow_up: str = Field(default="", max_length=10)
    confirm_allergy: bool = False


# ---- shop
@router.get("/pos/businesses/{business_id}/op/doctors")
def doctors(business_id: str, request: Request) -> Dict[str, Any]:
    return _call(kit(request).doctors, business_id, _user(request, "hospital", 240), _te(request))


@router.post("/pos/businesses/{business_id}/op/doctors")
def save_doctor(business_id: str, body: DoctorIn, request: Request) -> Dict[str, Any]:
    return _call(kit(request).save_doctor, business_id, _user(request, "hospital", 60), body.model_dump())


@router.delete("/pos/businesses/{business_id}/op/doctors/{doctor_id}")
def remove_doctor(business_id: str, doctor_id: str, request: Request) -> Dict[str, Any]:
    return _call(kit(request).remove_doctor, business_id, _user(request, "hospital", 60), doctor_id)


@router.get("/pos/businesses/{business_id}/op/queue")
def queue(business_id: str, request: Request, doctor: str = "") -> Dict[str, Any]:
    return _call(kit(request).queue, business_id, _user(request, "hospital", 600), doctor)


@router.post("/pos/businesses/{business_id}/op/tokens")
def desk_token(business_id: str, body: TokenIn, request: Request) -> Dict[str, Any]:
    """The entrance tab / reception: a token for a walk-in patient (phone optional)."""
    return _call(kit(request).take_token, business_id, _user(request, "hospital", 240), body.model_dump(), by_staff=True)


@router.post("/pos/businesses/{business_id}/op/tokens/{token_id}/status")
def token_status(business_id: str, token_id: str, body: StatusIn, request: Request) -> Dict[str, Any]:
    return _call(kit(request).set_token, business_id, _user(request, "hospital", 600), token_id, body.status)


@router.get("/pos/businesses/{business_id}/op/tokens/{token_id}/patient")
def patient(business_id: str, token_id: str, request: Request) -> Dict[str, Any]:
    return _call(kit(request).patient, business_id, _user(request, "hospital", 600), token_id)


@router.post("/pos/businesses/{business_id}/op/tokens/{token_id}/allergies")
def allergies(business_id: str, token_id: str, body: AllergyIn, request: Request) -> Dict[str, Any]:
    return _call(kit(request).set_allergies, business_id, _user(request, "hospital", 120), token_id, body.allergies,
                 body.notes)


@router.post("/pos/businesses/{business_id}/op/tokens/{token_id}/prescription")
def prescribe(business_id: str, token_id: str, body: RxIn, request: Request) -> Dict[str, Any]:
    data = body.model_dump()
    data["lines"] = [ln.model_dump() for ln in body.lines]
    return _call(kit(request).prescribe, business_id, _user(request, "hospital", 120), token_id, data, _te(request))


@router.get("/pos/businesses/{business_id}/op/pharmacy")
def pharmacy(business_id: str, request: Request) -> Dict[str, Any]:
    return _call(kit(request).pharmacy, business_id, _user(request, "hospital", 600))


# ---- patient
@router.post("/hospital/{business_id}/op/suggest")
def suggest(business_id: str, body: SuggestIn, request: Request) -> Dict[str, Any]:
    rate_limit.check(request, "hospital-suggest", limit=240)  # a fixed name first: made-up ids each opened a new count
    rate_limit.check(request, f"hospital-suggest:{business_id}", limit=120)
    return _call(kit(request).suggest, business_id, body.text, _te(request))


@router.post("/hospital/{business_id}/op/token")
def my_token(business_id: str, body: TokenIn, request: Request) -> Dict[str, Any]:
    return _call(kit(request).take_token, business_id, _user(request, "hospital-me", 20), body.model_dump())


@router.get("/me/health-history")
def history(request: Request) -> Dict[str, Any]:
    return _call(kit(request).history, _user(request, "hospital-me", 120))
