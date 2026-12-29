"""Camera eyes routes (owner 2026-12-10, docs/designs/camera-eyes/design_draft.md).

The shop's camera phone works everything out itself; these routes give the plan, keep sealed boxes of counts for the
owner's phone, turn a night movement into ONE alarm, and look at one setup picture / one scale crop (never kept).
Device calls carry the camera phone's own secret in ``X-Eyes-Device``."""
from __future__ import annotations

import base64
import binascii
import uuid
from typing import Any, List, Literal, Optional

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.api.routes.pos import _call, _user
from app.services import camera_eyes
from app.services.camera_eyes import CameraEyes, EyesError

router = APIRouter(tags=["Camera eyes"])


def _service(request: Request) -> CameraEyes:
    return camera_eyes.service(request.app.state.container)


def _push(request: Request) -> Any:
    try:
        from app.services.push_service import push_service

        return push_service(request.app.state.container)
    except Exception:
        return None


def _secret(request: Request) -> Optional[str]:
    return request.headers.get("x-eyes-device") or None


def _run(fn, *args, **kwargs):
    try:
        return _call(fn, *args, **kwargs)
    except EyesError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message})


def _picture(data: str) -> bytes:
    try:
        raw = base64.b64decode(data, validate=False)
    except (binascii.Error, ValueError):
        raw = b""
    if not raw:
        raise HTTPException(status_code=400, detail={"code": "bad_picture", "message": "Picture could not be read."})
    return raw


class DeviceIn(BaseModel):
    push_token: str = Field(default="", max_length=400)
    kid: str = Field(default="", max_length=32)


class AliveIn(BaseModel):
    guard_from: Optional[str] = Field(default=None, max_length=40)
    guard_to: Optional[str] = Field(default=None, max_length=40)
    push_token: Optional[str] = Field(default=None, max_length=400)


class BoxIn(BaseModel):
    box: str = Field(max_length=16_000)
    news: bool = False
    # phase 2: which fixed tray words this box asks for (the box itself stays sealed)
    hint: Optional[Literal["arrival", "practice", "offline", "day_report", "counter_wait", "blind"]] = None


class SaleRowIn(BaseModel):
    key: str = Field(min_length=4, max_length=40)
    at: str = Field(max_length=40)
    kg: float = Field(gt=0, le=1000)
    product_id: str = Field(max_length=40)
    method: Literal["cash", "upi"]


class SalesBillsIn(BaseModel):
    day: str = Field(max_length=10)
    rows: List[SaleRowIn] = Field(min_length=1, max_length=200)


class AlertIn(BaseModel):
    cam_name: str = Field(default="", max_length=40)
    # camera AI (owner 2026-12-11): which alarm; old apps send none = motion
    kind: Literal["motion", "herd_missing", "birth", "sound"] = "motion"


class OwnAlertIn(BaseModel):
    # owner 2026-12-20: the person's own phone while it records (a rush); only ASKODOX app alarms
    kind: Literal["rush"] = "rush"
    people: int = Field(default=0, ge=0, le=500)
    push_token: str = Field(default="", max_length=400)


class ListenIn(BaseModel):
    on: bool


class PictureIn(BaseModel):
    data: str = Field(max_length=2_100_000)
    mime: str = Field(default="image/jpeg", max_length=40)


class AskIn(PictureIn):
    decimals: Optional[int] = Field(default=None, ge=0, le=3)  # digits after the scale's point, said at setup


class LookCamIn(BaseModel):
    no: int = Field(ge=0, le=100_000)
    data: str = Field(max_length=280_000)
    mime: Literal["image/jpeg", "image/png", "image/webp"] = "image/jpeg"
    # a shop with trial / treatment rooms: the owner himself chose this camera (hall, counter, door)
    picked: bool = False


class PlanLookIn(BaseModel):
    setup: str = Field(min_length=8, max_length=40)
    cams: List[LookCamIn] = Field(min_length=1, max_length=8)
    given: List[str] = Field(default_factory=list, max_length=300)
    moved: bool = False


@router.get("/api/pos/businesses/{business_id}/camera-eyes/plan")
def plan(business_id: str, request: Request) -> dict:
    return _run(_service(request).plan, business_id, _user(request))


@router.post("/api/pos/businesses/{business_id}/camera-eyes/device")
def device(business_id: str, body: DeviceIn, request: Request) -> dict:
    return _run(_service(request).register_device, business_id, _user(request), body.push_token, body.kid)


@router.post("/api/pos/businesses/{business_id}/camera-eyes/alive")
def alive(business_id: str, body: AliveIn, request: Request) -> dict:
    out = _run(_service(request).alive, business_id, _user(request), _secret(request), body.guard_from,
               body.guard_to, body.push_token)
    _count_hours(request, business_id, body)
    return out


def _count_hours(request: Request, business_id: str, body: "AliveIn") -> None:
    """Shop plans (owner 2026-12-16): the camera phone's minutes and watched nights are counted, never stopped here."""
    from datetime import datetime, timezone

    from app.api.routes.shop_plans import shop_plans

    try:
        service, now = shop_plans(request.app.state.container), datetime.now(timezone.utc)
        service.allow(business_id, "camera", f"cam:{int(now.timestamp()) // 300}", n=5, done=True)
        if body.guard_from and body.guard_to and body.guard_from <= now.isoformat() <= body.guard_to:
            service.allow(business_id, "night", f"night:{body.guard_from[:10]}", done=True)
    except Exception:
        pass


@router.post("/api/pos/businesses/{business_id}/camera-eyes/relay")
def relay_put(business_id: str, body: BoxIn, request: Request) -> dict:
    return _run(_service(request).relay_put, business_id, _user(request), _secret(request), body.box,
                _push(request), body.news, body.hint)


@router.get("/api/pos/businesses/{business_id}/camera-eyes/relay")
def relay_get(business_id: str, request: Request, after: int = 0, limit: int = 200) -> dict:
    return _run(_service(request).relay_get, business_id, _user(request), after, limit)


@router.post("/api/pos/businesses/{business_id}/camera-eyes/alert")
def alert(business_id: str, body: AlertIn, request: Request) -> dict:
    return _run(_service(request).alert, business_id, _user(request), _secret(request), body.cam_name, _push(request),
                body.kind)


@router.post("/api/pos/businesses/{business_id}/camera-eyes/own-alert")
def own_alert(business_id: str, body: OwnAlertIn, request: Request) -> dict:
    return _run(_service(request).own_alert, business_id, _user(request), body.kind, body.people, _push(request),
                body.push_token)


@router.get("/api/pos/businesses/{business_id}/camera-eyes/weighed")
def weighed(business_id: str, request: Request, day: str = "") -> dict:
    """Phase 2 F1: that day's weighed bill lines, matched on the owner phone against the camera's sales weighings."""
    return _run(_service(request).weighed, business_id, _user(request), day[:10])


@router.post("/api/pos/businesses/{business_id}/camera-eyes/sales-bills")
def sales_bills(business_id: str, body: SalesBillsIn, request: Request) -> dict:
    """Phase 2 F1: bills for the camera weighings the owner / manager said yes to, each with its way of payment."""
    return _run(_service(request).sales_bills, business_id, _user(request), body.day,
                [r.model_dump() for r in body.rows])


@router.post("/api/pos/businesses/{business_id}/camera-eyes/table/{table_id}/sat")
def table_sat(business_id: str, table_id: str, request: Request) -> dict:
    """Phase 2 F5 (camera phone, opt-in at setup): a free table spot became busy."""
    return _run(_service(request).table_sat, business_id, _user(request), _secret(request), table_id[:40])


@router.post("/api/pos/businesses/{business_id}/camera-eyes/table/{table_id}/left")
def table_left(business_id: str, table_id: str, request: Request) -> dict:
    """Phase 2 F5: a table the camera had marked taken is free again with no order (ends only camera sittings)."""
    return _run(_service(request).table_left, business_id, _user(request), _secret(request), table_id[:40])


@router.get("/api/pos/businesses/{business_id}/camera-eyes/alerts")
def alerts(business_id: str, request: Request) -> dict:
    return _run(_service(request).alerts, business_id, _user(request))


@router.post("/api/pos/businesses/{business_id}/camera-eyes/listen")
def listen(business_id: str, body: ListenIn, request: Request) -> dict:
    return _run(_service(request).listen, business_id, _user(request), body.on)


@router.post("/api/pos/businesses/{business_id}/camera-eyes/quiet")
def quiet(business_id: str, request: Request) -> dict:
    return _run(_service(request).quiet, business_id, _user(request))


@router.post("/api/pos/businesses/{business_id}/camera-eyes/guess")
def guess(business_id: str, body: PictureIn, request: Request) -> dict:
    """ONE setup picture (faces blurred on the phone). ASKODOX pays (capped). The picture is dropped."""
    images = getattr(request.app.state.container, "universal_image_service", None)
    return _run(_service(request).guess, business_id, _user(request), _picture(body.data), body.mime, images)


@router.post("/api/pos/businesses/{business_id}/camera-eyes/plan-look")
def plan_look(business_id: str, body: PlanLookIn, request: Request) -> dict:
    """The one plan card: a blurred picture of each camera (at most 8) -> the task each fits. ASKODOX pays (capped)."""
    images = getattr(request.app.state.container, "universal_image_service", None)
    cams = [{"no": c.no, "picture": _picture(c.data), "mime": c.mime, "picked": c.picked} for c in body.cams]
    return _run(_service(request).plan_look, business_id, _user(request), cams, images, setup=body.setup,
                given=[str(g)[:60] for g in body.given], moved=body.moved)


class SayIn(BaseModel):
    words: str = Field(min_length=1, max_length=2000)


@router.post("/api/pos/businesses/{business_id}/camera-eyes/say")
def say(business_id: str, body: SayIn, request: Request) -> dict:
    """One camera page (owner 2026-12-25): his own words -> this shop's camera job, or an honest none + near ones."""
    service = getattr(request.app.state.container, "universal_ai_assistant_service", None)
    writer = (lambda prompt: service.write_text(prompt, max_tokens=200)) if hasattr(service, "write_text") else None
    return _run(_service(request).say, business_id, _user(request), body.words, writer)


class ClipStillIn(BaseModel):
    data: str = Field(min_length=4, max_length=400_000)
    at: int = Field(ge=0, le=7200)  # seconds into the video


class ClipLookIn(BaseModel):
    stills: List[ClipStillIn] = Field(min_length=1, max_length=24)
    seconds: int = Field(ge=1, le=7200)


@router.post("/api/pos/businesses/{business_id}/camera-eyes/clip-look")
def clip_look(business_id: str, body: ClipLookIn, request: Request) -> dict:
    """What happened in the video he just recorded (owner 2026-12-25): its stills, faces blurred on the phone -> the
    place, the moments with their times, and the works this spot could watch. ASKODOX pays (capped); stills dropped."""
    images = getattr(request.app.state.container, "universal_image_service", None)
    return _run(_service(request).clip_look, business_id, _user(request),
                [(_picture(s.data), "image/jpeg") for s in body.stills], [s.at for s in body.stills], body.seconds, images)


class ViewLookIn(PictureIn):
    want: str = Field(default="", max_length=60)


@router.post("/api/pos/businesses/{business_id}/camera-eyes/view-look")
def view_look(business_id: str, body: ViewLookIn, request: Request) -> dict:
    """A phone just stood somewhere (owner 2026-12-25): one picture, faces blurred on the phone -> what it sees, can and
    cannot catch from there, and which way to move it for the wanted work. ASKODOX pays (capped); picture dropped."""
    images = getattr(request.app.state.container, "universal_image_service", None)
    return _run(_service(request).view_look, business_id, _user(request), _picture(body.data), body.mime, body.want, images)


class LiveMarkIn(BaseModel):
    n: int = Field(ge=1, le=99)
    te: str = Field(default="", max_length=60)
    en: str = Field(default="", max_length=60)
    seen: bool = True


class LiveLookIn(ViewLookIn):
    marks: List[LiveMarkIn] = Field(default_factory=list, max_length=12)  # older apps: none


@router.post("/api/pos/businesses/{business_id}/camera-eyes/live-look")
def live_look(business_id: str, body: LiveLookIn, request: Request) -> dict:
    """The live look (owner 2026-12-27): one picture of what he shows now, faces blurred on the phone -> the scale, the cash
    box ... of this kind of shop with their boxes, the question to ask and what to do. ASKODOX pays (capped); picture dropped."""
    images = getattr(request.app.state.container, "universal_image_service", None)
    return _run(_service(request).live_look, business_id, _user(request), _picture(body.data), body.mime, body.want, images,
                [m.model_dump() for m in body.marks])


class LiveCalcIn(BaseModel):
    """How to work out what he wants from the number (the brain wrote it, the phone does it; since 2026-12-28)."""
    f: str = Field(default="", max_length=80)
    only_if: str = Field(default="", max_length=80)
    show: str = Field(default="", max_length=40)
    te: str = Field(default="", max_length=80)
    en: str = Field(default="", max_length=80)
    adds: bool = False


class LiveTalkIn(BaseModel):
    he: str = Field(default="", max_length=600)
    you: str = Field(default="", max_length=1200)
    books: bool = False  # answered by ASKODOX's one brain, not from the picture


class LiveOrderRowIn(BaseModel):
    id: str = Field(min_length=1, max_length=2)
    te: str = Field(default="", max_length=120)
    en: str = Field(default="", max_length=120)
    what: str = Field(default="", max_length=500)
    n: List[int] = Field(default_factory=list, max_length=12)
    calc: Optional[LiveCalcIn] = None


class LiveOrderIn(BaseModel):
    words: str = Field(min_length=1, max_length=2000)
    marks: List[LiveMarkIn] = Field(default_factory=list, max_length=12)
    orders: List[LiveOrderRowIn] = Field(default_factory=list, max_length=3)
    facts: List[str] = Field(default_factory=list, max_length=12)
    asked: Literal["", "names", "what", "fix"] = ""
    about: int = Field(default=0, ge=0, le=99)
    changing: str = Field(default="", max_length=2)  # the running order he tapped "change" on
    sums: bool = False  # this app works sums out (since 2026-12-28)
    talk: List[LiveTalkIn] = Field(default_factory=list, max_length=4)
    data: str = Field(default="", max_length=700_000)  # what the camera saw when he spoke, faces blurred on the phone


@router.post("/api/pos/businesses/{business_id}/camera-eyes/live-order")
def live_order(business_id: str, body: LiveOrderIn, request: Request) -> dict:
    """ONE SCREEN (owner 2026-12-28): his own words to the live camera, with what it sees at that moment -> names put right, orders it
    does from now on, or an answer to whatever he asked. ASKODOX pays (capped); neither words nor picture are kept."""
    service = getattr(request.app.state.container, "universal_ai_assistant_service", None)
    writer = (lambda prompt: service.write_text(prompt, max_tokens=800)) if hasattr(service, "write_text") else None
    return _run(_service(request).live_order, business_id, _user(request), body.words, [m.model_dump() for m in body.marks],
                [o.model_dump() for o in body.orders], [str(f)[:200] for f in body.facts], body.asked, body.about, writer, body.changing, body.sums,
                [t.model_dump() for t in body.talk], _picture(body.data) if body.data else b"", getattr(request.app.state.container, "universal_image_service", None))


class LiveToldIn(BaseModel):
    id: str = Field(min_length=1, max_length=2)
    en: str = Field(default="", max_length=160)
    ago: int = Field(default=0, ge=0, le=86_400)


class LiveWatchIn(BaseModel):
    pictures: List[str] = Field(min_length=1, max_length=3)
    ago: List[float] = Field(min_length=1, max_length=3)
    orders: List[LiveOrderRowIn] = Field(min_length=1, max_length=3)
    marks: List[LiveMarkIn] = Field(default_factory=list, max_length=12)
    told: List[LiveToldIn] = Field(default_factory=list, max_length=6)
    # apps since 2026-12-28: what the phone's own finder counted on each picture (-1 = not looked), whether it was in a hand, and
    # what he said was not so
    people: List[int] = Field(default_factory=list, max_length=3)
    hand: Optional[bool] = None  # None = an older app: it may well be in one
    wrong: List[str] = Field(default_factory=list, max_length=6)


@router.post("/api/pos/businesses/{business_id}/camera-eyes/live-watch")
def live_watch(business_id: str, body: LiveWatchIn, request: Request) -> dict:
    """Did what he ordered happen? Up to three pictures of that spot, faces blurred on the phone. ASKODOX pays (capped);
    pictures dropped."""
    images = getattr(request.app.state.container, "universal_image_service", None)
    return _run(_service(request).live_watch, business_id, _user(request), [_picture(p) for p in body.pictures], body.ago,
                [o.model_dump() for o in body.orders], [m.model_dump() for m in body.marks], [t.model_dump() for t in body.told], images, body.people,
                body.hand, [str(w)[:160] for w in body.wrong])


class LiveReadIn(PictureIn):
    name: str = Field(default="", max_length=60)


@router.post("/api/pos/businesses/{business_id}/camera-eyes/live-read")
def live_read(business_id: str, body: LiveReadIn, request: Request) -> dict:
    """One display of the live picture -> its digits ('' = not sure). ASKODOX pays (capped); picture dropped."""
    images = getattr(request.app.state.container, "universal_image_service", None)
    return _run(_service(request).live_read, business_id, _user(request), _picture(body.data), body.mime, body.name, images)


@router.get("/admin/cc/camera-costs")
def camera_costs(request: Request, days: int = 30) -> dict:
    """Staff: what the cameras' AI looks cost, a shop a day (estimate from the provider's own token counts)."""
    from app.api.routes.command_center import _require
    from app.services import camera_plan_look

    _require(request, "analytics:view")
    return camera_plan_look.costs(_service(request).db_path, camera_eyes._now(), days)


@router.post("/api/pos/businesses/{business_id}/camera-eyes/ask")
def ask(business_id: str, body: AskIn, request: Request) -> dict:
    """ONE crop of a scale display the phone could not read: one AI Credits image use, given back when unread."""
    user = _user(request)
    data = _picture(body.data)
    container: Any = request.app.state.container
    images = getattr(container, "universal_image_service", None)
    from app.api.routes.ai_credits import ai_credits
    from app.api.routes.shop_plans import camera_minute
    from app.services.ai_credits import CreditsError

    service = _service(request)
    _run(service._device, business_id, user, _secret(request))  # never charge a call that is not the camera phone
    credits = ai_credits(container)
    camera_minute(container, business_id)
    ref = f"eyes:{uuid.uuid4().hex}"
    try:
        credits.reserve(user, "photo_read", ref, business_id=business_id)
    except CreditsError as error:
        if error.code == "insufficient":
            raise HTTPException(status_code=402, detail={"code": "AI_CREDITS_LOW", "message": "AI Credits low."})
        raise
    try:
        out = _run(service.ask, business_id, user, _secret(request), data, body.mime, images,
                   body.decimals)
    except Exception:
        credits.release(user, ref)
        raise
    if out.get("kg") is None:
        credits.release(user, ref)
    return out


class EventLookIn(PictureIn):
    place: str = Field(default="", max_length=40)
    task: str = Field(default="", max_length=60)  # the work the owner gave this camera (older apps: none)


@router.post("/api/pos/businesses/{business_id}/camera-eyes/event-look")
def event_look(business_id: str, body: EventLookIn, request: Request) -> dict:
    """Event clips (owner 2026-12-22, design event-clips): ONE blurred picture of a clip -> a short line on what
    happened. Camera phone only; one AI Credits photo read, given back when the AI says nothing. Picture dropped."""
    user = _user(request)
    data = _picture(body.data)
    container: Any = request.app.state.container
    images = getattr(container, "universal_image_service", None)
    from app.api.routes.ai_credits import ai_credits
    from app.api.routes.shop_plans import camera_minute
    from app.services.ai_credits import CreditsError

    service = _service(request)
    _run(service._device, business_id, user, _secret(request))  # never charge a call that is not the camera phone
    plan = service._plan(business_id)
    if plan["no_guess"] or plan.get("private_rooms"):
        raise HTTPException(status_code=403, detail={"code": "no_guess", "message": "No camera picture goes to an AI here."})
    credits = ai_credits(container)
    camera_minute(container, business_id)
    ref = f"eyes-event:{uuid.uuid4().hex}"
    try:
        credits.reserve(user, "photo_read", ref, business_id=business_id)
    except CreditsError as error:
        if error.code == "insufficient":
            raise HTTPException(status_code=402, detail={"code": "AI_CREDITS_LOW", "message": "AI Credits low."})
        raise
    try:
        out = _run(service.event_look, business_id, user, _secret(request), data, body.mime, images, body.place, body.task)
    except Exception:
        credits.release(user, ref)
        raise
    if not out.get("te") and not out.get("en"):
        credits.release(user, ref)
    return out


# ---- Counter camera (owner 2026-12-18, docs/designs/counter-camera): the camera asks "bill it?", a person says yes.
def _counter(request: Request) -> Any:
    from app.services import counter_camera

    return counter_camera.service(request.app.state.container)


class CounterStateIn(BaseModel):
    on: bool


class CounterSeeIn(PictureIn):
    seq: int = Field(ge=0, le=2**53)
    barcodes: List[str] = Field(default_factory=list, max_length=8)  # board 12: read on the camera phone itself
    crossed: int = Field(default=0, ge=0, le=200)  # board 11: things counted crossing the counter's line


class CounterLineIn(BaseModel):
    product_id: str = Field(min_length=1, max_length=40)
    qty_milli: int = Field(gt=0, le=200_000)


class CounterPriceIn(BaseModel):
    lines: List[CounterLineIn] = Field(min_length=1, max_length=30)


class CounterNewItemIn(BaseModel):
    name: str = Field(min_length=1, max_length=60)
    said: Literal["yes", "no"]
    price_paise: Optional[int] = Field(default=None, gt=0, le=10_00_00_000_00)
    unit: str = Field(default="", max_length=12)


class CounterAnswerIn(BaseModel):
    said: Literal["yes", "no", "stop"]
    lines: Optional[List[CounterLineIn]] = Field(default=None, max_length=30)
    total_paise: Optional[int] = Field(default=None, ge=0)
    pay: Literal["cash", "upi"] = "cash"
    upi_event_id: str = Field(default="", max_length=80)


@router.get("/api/pos/businesses/{business_id}/counter-camera/state")
def counter_state(business_id: str, request: Request) -> dict:
    return _run(_counter(request).state, business_id, _user(request))


@router.post("/api/pos/businesses/{business_id}/counter-camera/state")
def counter_set_state(business_id: str, body: CounterStateIn, request: Request) -> dict:
    """The camera phone's setup save: ON only when the owner / manager picked the counter-bill place."""
    return _run(_counter(request).set_state, business_id, _user(request), body.on)


@router.post("/api/pos/businesses/{business_id}/counter-camera/see")
def counter_see(business_id: str, body: CounterSeeIn, request: Request) -> dict:
    """ONE hand-over picture from the camera phone (PIN pad pixelated, faces blurred). Never kept, never charged as AI
    Credits; counted in the shop's camera plan."""
    container: Any = request.app.state.container
    images = getattr(container, "universal_image_service", None)
    out = _run(_counter(request).see, business_id, _user(request), _secret(request), _picture(body.data), body.mime,
               body.seq, images, _push(request), [str(c)[:64] for c in body.barcodes], body.crossed)
    if out.get("seen"):
        try:
            from app.api.routes.shop_plans import shop_plans

            shop_plans(container).allow(business_id, "camera", f"counter:{out['ask_id']}", done=True)
        except Exception:
            pass
    return out


@router.get("/api/pos/businesses/{business_id}/counter-asks")
def counter_asks(business_id: str, request: Request, ask: str = "") -> dict:
    return _run(_counter(request).asks, business_id, _user(request), ask[:40])


@router.post("/api/pos/businesses/{business_id}/counter-asks/{ask_id}/price")
def counter_price(business_id: str, ask_id: str, body: CounterPriceIn, request: Request) -> dict:
    return _run(_counter(request).price, business_id, _user(request), ask_id[:40], [l.model_dump() for l in body.lines])


@router.post("/api/pos/businesses/{business_id}/counter-asks/{ask_id}/new-item")
def counter_new_item(business_id: str, ask_id: str, body: CounterNewItemIn, request: Request) -> dict:
    """Board 12: "looks like onion, remember it at Rs 40 a kilo?" -- the owner / manager says yes (or the price) / no."""
    return _run(_counter(request).teach, business_id, _user(request), ask_id[:40], body.name, body.said,
                price_paise=body.price_paise, unit=body.unit)


@router.post("/api/pos/businesses/{business_id}/counter-asks/{ask_id}/answer")
def counter_answer(business_id: str, ask_id: str, body: CounterAnswerIn, request: Request) -> dict:
    return _run(_counter(request).answer, business_id, _user(request), ask_id[:40], body.said,
                lines=None if body.lines is None else [l.model_dump() for l in body.lines],
                total_paise=body.total_paise, pay=body.pay, upi_event_id=body.upi_event_id)


def watch_tick(container: Any) -> Any:
    """Periodic (every 5 min): a quiet ARMED camera phone -> one alarm a night; expired boxes / old rows purged."""
    from app.services.push_service import push_service

    try:
        push = push_service(container)
    except Exception:
        push = None
    return camera_eyes.service(container).watch(push)
