"""Shopkeeper talk API (services/shopkeeper_talk.py, owner 2026-12-24): a DEMO shop, Claude sells, the tester buys.

  POST /api/me/shopkeeper-talk        {talk_id?, text, language, place?, stars?, enter?} -> the seller's words, pictures, checkout (staff + testers)
  POST /api/me/join-talk              {talk_id?, text, language, enter?, yes?, photo?} -> a business joins by a talk (services/join_talk.py)
  POST /api/me/care-talk              {talk_id?, side, text, enter?, step?, yes?, photo?, from_join?} -> one patient until well (services/care_talk.py)
  POST /api/me/counter-talk           {talk_id?, code | desk, text, language, enter?, tick?, place?} -> a REAL shop's AI seller (services/counter_talk.py)
  GET  /api/me/kept-papers            the person's own OP slips, tickets, bills to show (services/kept_papers.py)
  GET  /admin/cc/shopkeeper-talks     the latest talks with their cost numbers (analytics:view)
  GET|PUT /api/me/advisor-desk        the invited seller's desk: name, licence line, papers, leads (services/advisor_desk.py)
  POST /api/me/advisor-desk/papers    {name, mime, data (base64)}; DELETE .../papers/{id}
  POST /api/me/advisor-desk/leads/{id}  {outcome}: the number is wiped, except when nobody answered"""
from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Any, Optional

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.services import advisor_desk, ai_usage_meter, care_talk, counter_after, counter_talk, demand_real, demand_talk, join_open, join_talk, kept_papers, online_plans, rate_limit
from app.services import shopkeeper_talk as st
from app.services.aloud import spoken

logger = logging.getLogger(__name__)
router = APIRouter(tags=["shopkeeper-talk"])


class Place(BaseModel):
    address: str = Field(default="", max_length=300)
    pin: str = Field(default="", max_length=10)
    lat: Optional[float] = Field(default=None, ge=-90, le=90)  # marked on the map
    lng: Optional[float] = Field(default=None, ge=-180, le=180)


class Buyer(BaseModel):
    name: str = Field(default="", max_length=60)
    phone: str = Field(default="", max_length=16)


class TalkBody(BaseModel):
    talk_id: str = Field(default="", max_length=40)
    text: str = Field(default="", max_length=1500)
    enter: bool = False  # the page just opened: the seller speaks first
    language: str = Field(default="te", max_length=8)
    place: Optional[Place] = None  # from the bill's own boxes
    buyer: Optional[Buyer] = None  # whose bill: from its boxes
    details: Optional[dict[str, str]] = Field(default=None, max_length=10)  # its other boxes, by their label (patient, age ...)
    stars: int = Field(default=0, ge=0, le=5)  # tapped after the order
    card: str = Field(default="", max_length=40)  # the lead card on the screen now
    yes: bool = False  # its Yes button
    from_join: str = Field(default="", max_length=40)  # come in as a customer of the place this join talk wrote down
    tick: bool = False  # nobody spoke: is there news of an order?


def store(request: Request) -> st.TalkStore:
    container: Any = request.app.state.container
    existing = getattr(container, "shopkeeper_talk_store", None)
    if existing is None or existing.db_path != container.settings.database_path:
        existing = st.TalkStore(container.settings.database_path)
        container.shopkeeper_talk_store = existing
    return existing


def _shopping(container: Any) -> Any:
    chain = getattr(container, "web_search_chain", None)
    return next((p.shopping for p in getattr(chain, "providers", []) if hasattr(p, "shopping")
                 and getattr(p, "configured", True)), None)


def desks(request: Request) -> advisor_desk.AdvisorDesks:
    container: Any = request.app.state.container
    existing = getattr(container, "advisor_desks", None)
    if existing is None or existing.db_path != container.settings.database_path:
        existing = advisor_desk.AdvisorDesks(container.settings.database_path)
        container.advisor_desks = existing
    return existing


def papers(request: Request) -> kept_papers.KeptPapers:
    container: Any = request.app.state.container
    existing = getattr(container, "kept_papers", None)
    if existing is None or existing.db_path != container.settings.database_path:
        existing = kept_papers.KeptPapers(container.settings.database_path)
        container.kept_papers = existing
    return existing


def _keep(request: Request, user: str, done: dict) -> None:
    """After the yes the paper is theirs; a cancelled one stays, marked. The talk never fails for it."""
    bill = done["state"].get("checkout") or {}
    if bill.get("state") != "done" or not bill.get("keep_paper") or done.get("quiet"):
        return
    try:
        order = next((o for o in done["state"].get("orders") or [] if o["id"] == bill.get("order")), None)
        papers(request).keep(user, {**bill, "shop": bill.get("shop") or done["shop"], "cancelled": bool(order and order["state"] == "cancelled")})
    except Exception:
        logger.exception("kept_papers: not kept")


def _kept_of(request: Request, user: str) -> list[dict]:
    """This person's kept bills of REAL shops, newest first; the talk goes on without them when they cannot be read."""
    try:
        return [p for p in papers(request).mine(user) if p.get("real") and p.get("order")]
    except Exception:
        logger.exception("kept_papers: not read")
        return []


def _me(request: Request, user: str) -> dict:
    """The signed-in person's own name and number, so the bill fills itself; they see both before the yes."""
    from app.services.account_identity import indian_key

    phone = indian_key(user)
    try:
        from app.database.reader import read_conn

        row = read_conn(request.app.state.container.settings.database_path).execute("SELECT name FROM user_profiles WHERE user_id=?", (user,)).fetchone()
        name = str((row or [""])[0] or "")
    except Exception:
        name = ""
    return {"name": name, "phone": phone}


def _own_goods(request: Request, names: str) -> list[dict]:
    from app.api.routes.cloth_view import base_of, views
    from app.services import cloth_view

    return cloth_view.own_goods(names, base_of(request), views(request).kept())


def _send_lead(request: Request, user: str, desk: dict, lead: dict) -> str:
    made = desks(request).send(user, desk, lead)
    if made:
        from app.services.push_service import push_service

        topic = advisor_desk.TOPICS[lead["topic"]]
        # No detail of the customer on the lock screen.
        push_service(request.app.state.container).notify_async(
            desk["id"], title=f"కొత్త లీడ్: {topic['te']} / New lead: {topic['en']}", body="వివరాలు చూసి ఫోన్ చేయండి. / See the details and call.",
            route="/me/advisor-desk", event_key=f"advisor_lead:{made}")
    print(f"ASKODOX ADVISOR LEAD: topic={lead['topic']} sent={bool(made)}", flush=True)
    return made


def _claim(request: Request, user: str, talk: str, *, kind: str = "") -> tuple[Any, str, dict[str, Any]]:
    """(the model's service, the talk's id, its state held for this turn)."""
    service = getattr(request.app.state.container, "universal_ai_assistant_service", None)
    if not getattr(service, "anthropic_api_key", ""):
        raise HTTPException(status_code=503, detail="The seller is not here now. Try again in a while")
    db = store(request)
    talk_id = talk or db.new(user)
    try:
        state = db.claim(user, talk_id)
    except KeyError:
        raise HTTPException(status_code=404, detail="That talk is over. Start a new one")
    if state is None:
        raise HTTPException(status_code=409, detail="The seller is still answering")
    if state["turns"] and ("join" if state.get("join") else "care" if state.get("care") else "demand" if state.get("demand") else "counter" if state.get("counter") else "order_care" if state.get("order_care") else "") != kind:
        db.save(talk_id, None)
        raise HTTPException(status_code=404, detail="That talk is over. Start a new one")
    if state["turns"] >= st.MAX_TURNS * (3 if kind in ("care", "demand", "join") else 1):  # several people speak in one case
        db.save(talk_id, None)
        raise HTTPException(status_code=409, detail="This talk is long enough. Start a new shop")
    ai_usage_meter.in_talk(talk_id, kind or "demo_shop")
    return service, talk_id, state


@router.post("/api/me/shopkeeper-talk")
def talk(body: TalkBody, request: Request) -> dict:
    from app.api.routes.in_app_deal import _authenticated_app_user
    from app.api.routes.test_runs import who_tests

    user = _authenticated_app_user(request)
    if not any(who_tests(request, user)):
        raise HTTPException(status_code=403, detail="Only ASKODOX staff and tester numbers can use the demo shop")
    rate_limit.check(request, "shopkeeper_talk", limit=20)
    if not body.text.strip() and not body.enter and not (body.tick and body.talk_id):
        raise HTTPException(status_code=422, detail="Say something")
    container = request.app.state.container
    db = store(request)
    start: dict[str, Any] = {}
    if body.from_join and not body.talk_id:
        joined = db.read(user, body.from_join)
        if joined.get("paper") != "done":
            raise HTTPException(status_code=404, detail="That place is not registered yet")
        start = {"shelf": join_talk.shelf_from(joined["file"])}
    service, talk_id, state = _claim(request, user, body.talk_id)
    state = {**state, **start}
    tick = body.tick and not body.text.strip()
    try:
        done = st.turn(state, body.text, ask=st.asker(service), language=body.language[:2].lower(),
                       shopping=_shopping(container), stars=body.stars, enter=body.enter and not state["turns"],
                       place=body.place.model_dump() if body.place else None,
                       desk_for=desks(request).desk_for, send_lead=lambda desk, lead: _send_lead(request, user, desk, lead), card=body.card, yes=body.yes, tick=tick, buyer=body.buyer.model_dump() if body.buyer else None, details=body.details, me=_me(request, user),
                       own=lambda names: _own_goods(request, names), papers=papers(request).mine(user, 12))
    except Exception:
        db.save(talk_id, None)
        logger.exception("shopkeeper_talk: turn failed")
        raise HTTPException(status_code=503, detail="The seller could not answer. Say it once more")
    db.save(talk_id, None if done.get("quiet") else done["state"])  # no news: nothing changed, no turn is counted
    _keep(request, user, done)
    use = done["state"].get("usage") or {}
    if not done.get("quiet"):
        ai_usage_meter.talk_turn(talk_id)
        print(f"ASKODOX SHOPKEEPER TALK: calls={use.get('calls', 0)} in={use.get('input_tokens', 0)} "
              f"out={use.get('output_tokens', 0)} goods={len(done['goods'])} bill={bool(done['checkout'])}", flush=True)
    return {"talk_id": talk_id, "aloud": spoken(done["reply"]), **{k: done[k] for k in ("reply", "goods", "checkout", "see", "shop", "lead", "orders")}, "paper": done.get("paper"), "cloth": bool(done.get("cloth")),
            "my_desk": advisor_desk.may_join(user), "real_desk": bool((done["state"].get("desk") or {}).get("id"))}


class JoinBody(BaseModel):
    talk_id: str = Field(default="", max_length=40)
    text: str = Field(default="", max_length=3000)
    enter: bool = False  # the page just opened: ASKODOX speaks first
    language: str = Field(default="te", max_length=8)
    yes: bool = False  # the paper's Yes button
    photo: str = Field(default="", max_length=12_000_000)  # base64: the doctors' board, a rate list
    real: bool = False  # the shop is really made (staff and testers for now), not the practice
    qr: str = Field(default="", max_length=600)  # the UPI QR the phone read on the photo


def _wishes_to_the_team(request: Request, user: str, file: dict) -> None:
    """What they asked for and ASKODOX has not yet: the paper they said yes to tells that the team hears it. Without a name."""
    import sqlite3

    from app.services.guide_session import FeatureRequests, GuideError

    for wish in file.get("wishes") or []:
        try:
            FeatureRequests(request.app.state.container.settings.database_path).submit(user, wish, consent=True)
        except (GuideError, OSError, sqlite3.Error):
            logger.exception("join_talk: a wish was not kept")


def _opener(request: Request, user: str) -> Any:
    """What a real joining needs: the same services the app's own pages use."""
    from app.api.routes.hospital import kit as hospital_kit
    from app.api.routes.payment_methods import payment_methods
    from app.api.routes.pos import _payment_alerts, _store
    from app.api.routes.pos_frontdesk import _desk as frontdesk
    from app.api.routes.shop_plans import shop_plans
    from app.services.shop_follows import ShopFollows

    pos, container = _store(request), request.app.state.container
    return join_open.Opener(user, store=pos, desk=frontdesk(request), follows=ShopFollows(pos.db_path), methods=payment_methods(container), alerts=_payment_alerts(request),
                            hospital=hospital_kit(request), trial=getattr(shop_plans(container), "start_trial", None), locate=lambda words: _locate(container, words))


@router.post("/api/me/join-talk")
def join(body: JoinBody, request: Request) -> dict:
    """A business joins by a talk. ``real`` = its yes makes the shop (join_open.py); else a practice, nothing is made."""
    import base64

    from app.api.routes.cloth_view import _bytes, _jpeg
    from app.api.routes.in_app_deal import _authenticated_app_user
    from app.api.routes.test_runs import who_tests

    user = _authenticated_app_user(request)
    if not any(who_tests(request, user)):
        raise HTTPException(status_code=403, detail="Only ASKODOX staff and tester numbers can use the demo")
    rate_limit.check(request, "shopkeeper_talk", limit=20)
    if not body.text.strip() and not body.enter and not body.photo and not body.qr:
        raise HTTPException(status_code=422, detail="Say something")
    photo = None
    if body.photo:
        data = base64.b64encode(_jpeg(_bytes(body.photo), 1568)).decode()
        photo = {"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": data}}
    service, talk_id, state = _claim(request, user, body.talk_id, kind="join")
    db = store(request)
    real = bool(state.get("real")) if state["turns"] else body.real  # a talk never changes its kind on the way
    try:
        done = join_talk.turn(state, body.text, opener=_opener(request, user) if real else None, qr=body.qr if real else "", ask=st.asker(service), language=body.language[:2].lower(), enter=body.enter and not state["turns"], yes=body.yes, photo=photo)
    except Exception:
        db.save(talk_id, None)
        logger.exception("join_talk: turn failed")
        raise HTTPException(status_code=503, detail="No answer came. Say it once more")
    db.save(talk_id, done["state"])
    if done["state"]["paper"] == "done" and state.get("paper") != "done":
        _wishes_to_the_team(request, user, done["state"]["file"])
    use = done["state"].get("usage") or {}
    ai_usage_meter.talk_turn(talk_id)
    print(f"ASKODOX JOIN TALK: calls={use.get('calls', 0)} in={use.get('input_tokens', 0)} out={use.get('output_tokens', 0)} "
          f"kind={done['state']['file']['kind']} paper={done['state']['paper'] or 'no'}", flush=True)
    return {"talk_id": talk_id, "aloud": spoken(done["reply"]), **{k: done[k] for k in ("reply", "paper", "file", "go")},
            "code": f"ASKODOX-ORDER:{done['state']['shop']}" if real and done["state"].get("shop") and join_open.by_order(done["state"]["file"]) else ""}


class CareBody(JoinBody):
    side: str = Field(default="patient", max_length=12)  # who speaks now
    step: bool = False  # time passes in the practice
    from_join: str = Field(default="", max_length=40)  # the place this join talk wrote down
    ask: str = Field(default="", max_length=20)  # the question in the box that this answers
    pick: str = Field(default="", pattern="^(yes|no|pass)?$")  # one tap in the box
    box: bool = False  # this app draws the box


@router.post("/api/me/care-talk")
def care(body: CareBody, request: Request) -> dict:
    """One patient from the first word until well: the tester speaks as each person in turn. A practice."""
    import base64

    from app.api.routes.cloth_view import _bytes, _jpeg
    from app.api.routes.in_app_deal import _authenticated_app_user
    from app.api.routes.test_runs import who_tests

    user = _authenticated_app_user(request)
    if not any(who_tests(request, user)):
        raise HTTPException(status_code=403, detail="Only ASKODOX staff and tester numbers can use the demo")
    rate_limit.check(request, "shopkeeper_talk", limit=20)
    if body.side not in care_talk.SIDES or not (body.text.strip() or body.photo or body.enter or (body.talk_id and (body.step or (body.ask and body.pick)))):
        raise HTTPException(status_code=422, detail="Say something")
    photo, file, db = None, care_talk.SAMPLE, store(request)
    if body.photo:
        data = base64.b64encode(_jpeg(_bytes(body.photo), 1568)).decode()
        photo = {"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": data}}
    if body.from_join and not body.talk_id:
        joined = db.read(user, body.from_join)
        if joined.get("paper") != "done" or not care_talk.is_care(joined["file"]):
            raise HTTPException(status_code=404, detail="That place is not registered yet")
        file = joined["file"] if joined["file"]["people"] else {**joined["file"], "people": care_talk.SAMPLE["people"]}
    service, talk_id, state = _claim(request, user, body.talk_id, kind="care")
    try:
        done = care_talk.turn({"file": file, **state}, body.text, body.side, ask=st.asker(service), language=body.language[:2].lower(), enter=body.enter, yes=body.yes, step=body.step, photo=photo,
                              aim=body.ask, pick=body.pick if body.ask else "", boxed=body.box)
    except Exception:
        db.save(talk_id, None)
        logger.exception("care_talk: turn failed")
        raise HTTPException(status_code=503, detail="No answer came. Say it once more")
    db.save(talk_id, None if done["quiet"] else done["state"])
    use = done["state"].get("usage") or {}
    ai_usage_meter.talk_turn(talk_id)
    print(f"ASKODOX CARE TALK: side={done['side']} calls={use.get('calls', 0)} in={use.get('input_tokens', 0)} out={use.get('output_tokens', 0)} stage={done['stage']}", flush=True)
    return {"talk_id": talk_id, "aloud": spoken(done["reply"]), **{k: done[k] for k in ("reply", "side", "quiet", "paper", "papers", "box", "guide", "stage", "place")}}


class DemandBody(BaseModel):
    talk_id: str = Field(default="", max_length=40)
    side: str = Field(default="customer", max_length=12)  # who speaks now
    text: str = Field(default="", max_length=2000)
    language: str = Field(default="te", max_length=8)
    enter: bool = False
    step: bool = False  # a little time passes in the practice
    yes: bool = False
    # for real (owner 2026-12-26, demand_real.py)
    real: bool = False
    no: bool = False  # the paper's No button
    card: str = Field(default="", max_length=600)  # which paper was on the screen at the tap
    tick: bool = False  # nobody spoke: is there news?
    job: str = Field(default="", max_length=40)  # opened from a push
    here: Optional[Place] = None  # where the phone is, when it tells
    mark: str = Field(default="", pattern="^(|from|to)$")  # a place put on the map ...
    marked: Optional[Place] = None  # ... and where
    here_exact: Optional[bool] = None  # `here` is where the phone stands now, not a town picked by hand (None = an older app)
    swap: bool = False  # the trip card (owner 2026-12-27): from and to change places ...
    vehicle: str = Field(default="", max_length=20)  # ... another vehicle ...
    pay: str = Field(default="", pattern="^(|cash|online)$")  # ... how they pay ...
    way: str = Field(default="", pattern="^(|ride|parcel)$")  # ... a person or a parcel


def _point(place: Optional[Place]) -> Optional[dict]:
    return {"lat": place.lat, "lng": place.lng, "label": place.address} if place and place.lat is not None and place.lng is not None else None


def _shops_for(request: Request, words: str, town: str) -> list[dict]:
    """Real shops by their name, or that have the thing today."""
    from app.api.routes.pos_frontdesk import _desk

    desk, out = _desk(request), []
    near = desk.find_items(words, 4, town.split(",")[0]) if town else []
    for row in [*near, *desk.search_shops(words, 3), *desk.find_shops(words, 3), *desk.find_items(words, 4)]:
        code, items = str(row.get("code") or ""), row.get("matched") or row.get("items")
        if code and row.get("open", True) and code not in {o["code"] for o in out}:
            has = [i.get("name") if isinstance(i, dict) else i for i in items[:3]] if isinstance(items, list) else []
            out.append({"code": code, "name": str(row.get("name") or ""), "has": ", ".join(str(h) for h in has), "where": str(row.get("address") or "")[:80]})
    return out[:4]


def _demand_for_real(body: DemandBody, request: Request, user: str) -> dict:
    """The person speaks as the customer; the one who takes it speaks on his own phone, in the same page, when he opens it from the push."""
    taps = {"swap": body.swap, "vehicle": body.vehicle, "pay": body.pay, "way": body.way}
    by_code = body.tick or bool(body.mark and body.marked) or any(taps.values())
    rate_limit.check(request, "demand_look" if by_code else "shopkeeper_talk", limit=40 if by_code else 20)
    if not (body.text.strip() or any(taps.values()) or body.enter or body.yes or body.no or (body.mark and body.marked) or (body.tick and body.talk_id)):
        raise HTTPException(status_code=422, detail="Say something")
    container, db = request.app.state.container, store(request)
    kept = db.read(user, body.talk_id) if body.talk_id else {}
    if body.talk_id and kept and not kept.get("real"):
        raise HTTPException(status_code=404, detail="That talk is over. Start a new one")
    if body.tick and not demand_real.is_news(container, user, kept):  # a look costs nothing and is no turn
        return {"talk_id": body.talk_id, "aloud": "", "reply": "", "quiet": True, "real": True, "live": True}
    service, talk_id, state = _claim(request, user, body.talk_id, kind="demand")
    here = _point(body.here)
    try:
        done = demand_real.turn(container, user, state, body.text, ask=st.asker(service), language=body.language[:2].lower(), enter=body.enter, yes=body.yes, no=body.no, tick=body.tick, card=body.card, job_id=body.job, here=here,
                                mark=body.mark, marked=_point(body.marked), exact=body.here_exact, taps=taps, shops=lambda words: _shops_for(request, words, (here or {}).get("label", "")))
    except KeyError:
        db.save(talk_id, None)
        raise HTTPException(status_code=404, detail="That work is not yours to see")
    except Exception:
        db.save(talk_id, None)
        logger.exception("demand_real: turn failed")
        raise HTTPException(status_code=503, detail="No answer came. Say it once more")
    db.save(talk_id, None if done["quiet"] else done["state"])
    use = done["state"].get("usage") or {}
    ai_usage_meter.talk_turn(talk_id)
    print(f"ASKODOX DEMAND REAL: side={done['side']} calls={use.get('calls', 0)} in={use.get('input_tokens', 0)} out={use.get('output_tokens', 0)} stage={done['stage'] or 'talk'} job={done['job_id'] or '-'}", flush=True)
    return {"talk_id": talk_id, "aloud": spoken(done["reply"]), **{k: done[k] for k in ("reply", "side", "sides", "quiet", "paper", "papers", "guide", "stage", "place", "real", "live", "seconds", "pin", "doors", "apps", "pay", "job_id", "trip")}}


@router.post("/api/me/demand-talk")
def demand(body: DemandBody, request: Request) -> dict:
    """Something needed now (ride, parcel, order, a work at home): the tester speaks as each person in turn. A practice, nobody is sent."""
    from app.api.routes.in_app_deal import _authenticated_app_user
    from app.api.routes.test_runs import who_tests

    user = _authenticated_app_user(request)
    if not any(who_tests(request, user)):
        raise HTTPException(status_code=403, detail="Only ASKODOX staff and tester numbers can use the demo")
    if body.real:
        return _demand_for_real(body, request, user)
    rate_limit.check(request, "shopkeeper_talk", limit=20)
    if body.side not in demand_talk.SIDES or not (body.text.strip() or body.enter or (body.talk_id and body.step)):
        raise HTTPException(status_code=422, detail="Say something")
    db = store(request)
    service, talk_id, state = _claim(request, user, body.talk_id, kind="demand")
    try:
        done = demand_talk.turn(state, body.text, body.side, ask=st.asker(service), language=body.language[:2].lower(), enter=body.enter, yes=body.yes, step=body.step)
    except Exception:
        db.save(talk_id, None)
        logger.exception("demand_talk: turn failed")
        raise HTTPException(status_code=503, detail="No answer came. Say it once more")
    db.save(talk_id, None if done["quiet"] else done["state"])
    use = done["state"].get("usage") or {}
    ai_usage_meter.talk_turn(talk_id)
    print(f"ASKODOX DEMAND TALK: way={done['state']['job']['way'] or 'no'} side={done['side']} calls={use.get('calls', 0)} in={use.get('input_tokens', 0)} out={use.get('output_tokens', 0)} stage={done['stage'] or 'talk'}", flush=True)
    return {"talk_id": talk_id, "aloud": spoken(done["reply"]), **{k: done[k] for k in ("reply", "side", "sides", "quiet", "paper", "papers", "guide", "stage", "place")}}


class CounterBody(BaseModel):
    talk_id: str = Field(default="", max_length=40)
    code: str = Field(default="", max_length=120)  # the customer's phone: the shop's (or its table's) order code
    desk: str = Field(default="", max_length=60)  # the shop's own entrance phone: its business id
    text: str = Field(default="", max_length=1500)
    language: str = Field(default="te", max_length=8)
    enter: bool = False
    tick: bool = False  # nobody spoke: did the shop move the order on?
    place: Optional[Place] = None
    spoken: Optional[bool] = None  # did they speak (so the answer is said)? None = an older app: taken as spoken
    can: list[str] = Field(default_factory=list, max_length=10)  # what this app draws besides the bill: see, turn, paper (an older app says nothing)


class _TalkOver(Exception):
    """This shopper's free answers of the day are used up."""


class _Bargain:
    """The shop's own price talk for this customer (services/pos_bargain.py): the owner's rule, or the owner."""

    def __init__(self, request: Request, user: str, business_id: str) -> None:
        from app.api.routes.pos_bargain import _bargain

        self.talk, self.user, self.business_id = _bargain(request), user, business_id

    def offer(self, product_id: str, qty: float, rupees: int) -> dict:
        return self.talk.offer(self.user, self.business_id, {"product_id": product_id, "qty": qty, "price_paise": rupees * 100})

    def take(self, bid: str) -> dict:
        return self.talk.answer_counter(self.user, bid, True)

    def give_back(self, order_id: str) -> None:
        self.talk.give_back(self.user, order_id)

    def mine(self, bid: str) -> dict:
        from app.services.pos_store import PosError

        try:
            return self.talk.mine_one(self.user, bid)
        except PosError:
            return {}


def _locate(container: Any, words: str) -> Optional[list[float]]:
    from app.api.routes.discover import geocode_text

    try:
        point = geocode_text(getattr(container, "google_maps_service", None), words).get("point")
    except Exception:
        logger.exception("counter_talk: place not found")
        return None
    return [point["latitude"], point["longitude"]] if point else None


@router.post("/api/me/counter-talk")
def counter(body: CounterBody, request: Request) -> dict:
    """A REAL shop's AI seller: its own menu, and a real order after the yes (staff and tester numbers for now)."""
    from app.api.routes.change_money import engine as change_engine
    from app.api.routes.cloth_view import base_of
    from app.api.routes.fair_deal import engine as fair_engine
    from app.api.routes.in_app_deal import _authenticated_app_user
    from app.api.routes.order_care import engine as care_engine
    from app.api.routes.pos_frontdesk import _desk as frontdesk
    from app.api.routes.test_runs import who_tests
    from app.services.pos_store import PosError

    user = _authenticated_app_user(request)
    if not any(who_tests(request, user)):
        raise HTTPException(status_code=403, detail="Only ASKODOX staff and tester numbers can use this now")
    rate_limit.check(request, "shopkeeper_talk", limit=30)
    if not (body.text.strip() or body.enter or (body.tick and body.talk_id)) or not (body.talk_id or bool(body.code) != bool(body.desk)):
        raise HTTPException(status_code=422, detail="Say something")
    orders, base, db = frontdesk(request), base_of(request), store(request)

    def shop_of(where: dict, running: bool = False) -> dict:
        try:
            return counter_talk.shop_now(orders, user, door=where["door"], code=where["code"], business_id=where["desk"], running=running,
                                         photo=lambda biz, item: f"{base}/api/pos/shops/{biz}/photo/product/{item}")
        except PosError as error:
            raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message}) from None

    where = {"door": "desk" if body.desk else "phone", "code": body.code, "desk": body.desk}
    if not body.talk_id:
        shop_of(where)  # no talk is begun with a shop that is not there
    service, talk_id, state = _claim(request, user, body.talk_id, kind="counter")
    try:
        # The shop of a talk never changes on the way, whatever is sent later.
        state["counter"] = where = state.get("counter") or where
        shop = shop_of(where, running=bool(state.get("order")))
        ai_usage_meter.in_talk(talk_id, "counter", shop["id"])
        ask, shopper = st.asker(service), where["door"] == "phone"
        left = online_plans.talk_left(db.db_path, user, datetime.now(timezone.utc)) if shopper else {"answers": True, "voice": True}

        def within(**more: Any) -> dict:  # the limit is on the AI's answers: a yes to the bill and the shop's news still work
            if not left["answers"]:
                raise _TalkOver()
            return ask(**more)

        done = counter_talk.turn(state, body.text, ask=within, desk=orders, shop=shop, user=user, talk=talk_id, language=body.language[:2].lower(),
                                 me=_me(request, user), place_=body.place.model_dump() if body.place else None, enter=body.enter and not state["turns"],
                                 tick=body.tick and not body.text.strip(), bargain=_Bargain(request, user, shop["id"]),
                                 after=counter_after.After(orders, change_engine(request), fair_engine(request), user, care_engine(request)),
                                 locate=lambda words: _locate(request.app.state.container, words), can=body.can, papers=_kept_of(request, user) if "paper" in body.can else [])
    except _TalkOver:
        db.save(talk_id, None)
        return {"talk_id": talk_id, **counter_talk.over_for_today(shop, body.language[:2].lower())}
    except HTTPException:
        db.save(talk_id, None)
        raise
    except Exception:
        db.save(talk_id, None)
        logger.exception("counter_talk: turn failed")
        raise HTTPException(status_code=503, detail="No answer came. Say it once more") from None
    db.save(talk_id, None if done.get("quiet") else done["state"])
    if done.get("keep") and "paper" in body.can:
        try:
            papers(request).keep(user, done["keep"], demo=False)
        except Exception:
            logger.exception("kept_papers: not kept")
    use = done["state"].get("usage") or {}
    if not done.get("quiet"):
        if shopper:
            online_plans.talked(db.db_path, user, datetime.now(timezone.utc), spoken=body.spoken is not False and not body.enter and left["voice"])
        ai_usage_meter.talk_turn(talk_id, str((done["state"].get("order") or {}).get("id") or ""))
        print(f"ASKODOX COUNTER TALK: door={where['door']} calls={use.get('calls', 0)} in={use.get('input_tokens', 0)} cached={use.get('cache_read_input_tokens', 0)} "
              f"out={use.get('output_tokens', 0)} bill={bool(done['checkout'])} order={bool(done['state'].get('order'))}", flush=True)
    return {"talk_id": talk_id, "aloud": spoken(done["reply"]), "voice": left["voice"],
            **{k: done[k] for k in ("reply", "goods", "checkout", "see", "paper", "shop", "lead", "orders", "placed", "real")}}


@router.get("/api/me/kept-papers")
def my_papers(request: Request) -> dict:
    from app.api.routes.in_app_deal import _authenticated_app_user

    user, out = _authenticated_app_user(request), []
    for n, paper in enumerate(papers(request).mine(user)):
        if paper.get("real") and paper.get("order") and n < 20:  # what is paid and due is looked up now, never told from the day of the order
            from app.api.routes.pos_frontdesk import _desk as frontdesk

            try:
                paper = {**paper, **counter_talk.paper_facts(frontdesk(request).view_mine(user, paper["order"]))}
            except Exception:
                logger.warning("kept_papers: the order of a paper is not there any more")
        out.append(paper)
    return {"papers": out}


@router.get("/admin/cc/shopkeeper-talks")
def talks(request: Request, limit: int = 20) -> dict:
    from app.api.routes.command_center import _require

    _require(request, "analytics:view")
    return {"items": store(request).recent(limit)}


# ------------------------------------------------------------- the invited seller --
class DeskBody(BaseModel):
    name: str = Field(max_length=100)
    line: str = Field(default="", max_length=200)
    topics: list[str] = Field(max_length=5)
    offers: str = Field(default="", max_length=3000)
    open: bool = True


class PaperBody(BaseModel):
    name: str = Field(default="", max_length=200)
    mime: str = Field(max_length=40)
    data: str = Field(max_length=9_000_000)


class LeadBody(BaseModel):
    outcome: str = Field(max_length=20)


def _seller(request: Request) -> str:
    from app.api.routes.in_app_deal import _authenticated_app_user

    user = _authenticated_app_user(request)
    if not advisor_desk.may_join(user):
        raise HTTPException(status_code=403, detail="This desk is by invitation only.")
    rate_limit.check(request, "advisor_desk", limit=60)
    return user


def _desk(call: Any, *args: Any) -> dict:
    try:
        return call(*args)
    except advisor_desk.DeskError as error:
        raise HTTPException(status_code=error.status, detail=str(error)) from None


@router.get("/api/me/advisor-desk")
def my_desk(request: Request) -> dict:
    return desks(request).mine(_seller(request))


@router.put("/api/me/advisor-desk")
def save_desk(body: DeskBody, request: Request) -> dict:
    return _desk(desks(request).join, _seller(request), body.model_dump())


@router.post("/api/me/advisor-desk/papers")
def add_paper(body: PaperBody, request: Request) -> dict:
    import base64
    import binascii

    user = _seller(request)
    try:
        data = base64.b64decode(body.data, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=400, detail="Send a PDF or a photo, up to 6 MB.") from None
    return _desk(desks(request).add_paper, user, body.name, body.mime, data)


@router.get("/api/me/advisor-desk/papers/{paper}")
def see_paper(paper: str, request: Request) -> dict:
    return _desk(desks(request).paper, _seller(request), paper)


@router.delete("/api/me/advisor-desk/papers/{paper}")
def remove_paper(paper: str, request: Request) -> dict:
    return _desk(desks(request).remove_paper, _seller(request), paper)


@router.post("/api/me/advisor-desk/leads/{lead}")
def close_lead(lead: str, body: LeadBody, request: Request) -> dict:
    return _desk(desks(request).close_lead, _seller(request), lead, body.outcome)
