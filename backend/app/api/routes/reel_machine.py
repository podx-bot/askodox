"""Reel Machine routes (see ``app/services/reel_machine.py``). All signed in.

  GET    /api/me/reels/auto ......................... plans, recent reels, my shops, kinds
  POST   /api/me/reels/auto/switch .................. {on: true | false} the person's ONE ON / OFF switch
  POST   /api/me/reels/auto/plan/words .............. {text, shop, side, lang} -> the plan card (nothing saved)
  POST   /api/me/reels/auto/plans ................... save the card (= the yes); the first reel is made at once
  POST   /api/me/reels/auto/plans/{id}/status ....... {status: on | paused | stopped}
  POST   /api/me/reels/auto/plans/{id}/now .......... make one now (to see it)
  DELETE /api/me/reels/auto/plans/{id}
  POST   /api/me/reels/auto/plans/{id}/photos ....... {data: base64} (Me side, up to 6)
  DELETE /api/me/reels/auto/plans/{id}/photos/{pid}
  GET    /api/me/reels/auto/drafts/{id}
  POST   /api/me/reels/auto/drafts/{id}/answer ...... {answer: yes | no | stop}
  POST   /api/me/reels/auto/drafts/{id}/change ...... {words} -> a new reel with these words (add / leave out items)

The reel is made in the background (ONE at a time on the server). Each reel = one AI Credits ``image`` use, given back
when nothing came out. ASKODOX never posts on anyone's outside accounts: a yes sends the reel to ASKODOX Videos (normal
staff review, shop reels only) and returns the share text for the person's own share sheet.
"""
from __future__ import annotations

import base64
import binascii
import hashlib
import os
import threading
from typing import Any, Dict, Optional

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import rate_limit
from app.services.shared_memory import one_at_a_time
from app.services.reel_machine import ReelError, ReelMachine, push_text

router = APIRouter(prefix="/api/me/reels/auto", tags=["reel-machine"])

_RENDER = threading.Semaphore(1)  # ffmpeg reels run one at a time on the server (Monday 08:40 must not pile up)


def reels(container: Any) -> ReelMachine:
    found = getattr(container, "reel_machine", None)
    if found is None:
        ai = getattr(container, "universal_ai_assistant_service", None)

        def write_text(prompt: str) -> str:
            if ai is None or not hasattr(ai, "write_text"):
                return ""
            return ai.write_text(prompt, max_tokens=400) or ""

        found = ReelMachine(container.settings.database_path, write_text=write_text)
        container.reel_machine = found
    return found


def _user(request: Request, bucket: str, limit: int = 120) -> str:
    user = _authenticated_app_user(request)
    rate_limit.check(request, f"reels-{bucket}:{user}", limit=limit)
    return user


def _fail(error: ReelError) -> HTTPException:
    return HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message})


# ---------- making (background) ----------

def _make(container: Any, claim: Dict[str, Any]) -> None:
    """Render one claimed reel. Every way out leaves the draft finished and the credit given back when nothing came out."""
    from app.services import photo_video

    service = reels(container)
    draft_id, user = claim["draft_id"], claim["user"]
    ref = f"reel:{draft_id}"
    credits = None
    charged = False
    plan_shop = ""
    try:
        prepared = service.prepare(draft_id)
        if prepared.get("status") != "ok":
            service.finish(draft_id, status="empty", reason=prepared.get("reason") or "no_photos")
            return
        from app.api.routes.ai_credits import ai_credits
        from app.services.ai_credits import CreditsError

        credits = ai_credits(container)
        business_id = str((prepared.get("plan") or {}).get("business_id") or "") if prepared.get("side") != "me" else ""
        source = "off"
        if business_id:  # a shop's reel: its plan (reel + credits) or one whole try of its trial (owner 2026-12-16)
            from app.api.routes.shop_plans import shop_plans
            from app.services.shop_plans import PlanError

            try:
                source = shop_plans(container).allow(business_id, "auto_reel", draft_id)["source"]
            except PlanError:
                service.finish(draft_id, status="no_credits", reason="no_plan")
                return
            plan_shop = business_id
        try:
            if source != "trial":
                credits.reserve(user, "image", ref, business_id=business_id)
                charged = True
        except CreditsError as error:
            if plan_shop:
                shop_plans(container).give_back(plan_shop, "auto_reel", draft_id)
            service.finish(draft_id, status="no_credits" if error.code == "insufficient" else "failed",
                           reason="no_credits" if error.code == "insufficient" else "failed")
            return
        scenes, caption, mark = service.scenes_for(prepared)
        db = container.settings.database_path
        tokens = [photo_video.save_photo(db, _fit_vertical(p)) for p in prepared["photos"]]
        if not scenes or not all(tokens):
            raise RuntimeError("photos could not be saved")
        token = photo_video.save_job(db, {"photos": tokens, "scenes": scenes, "lang": prepared["lang"],
                                          "mark": mark, "kind": "reel_machine"})
        with _RENDER, one_at_a_time("video"):
            video = photo_video.make_video(container, db, token)
        if not video:
            raise RuntimeError("no video")
        service.finish(draft_id, status="ready", token=token, caption=caption,
                       item_ids=[i["id"] for i in prepared.get("items") or []], credit_ref=ref,
                       prices={i["id"]: [int(i.get("price_paise") or 0), bool(i.get("ask_price"))]
                               for i in prepared.get("items") or []})
        print(f"ASKODOX REEL MACHINE: ready draft={draft_id} scenes={len(scenes)}", flush=True)
    except Exception as error:  # noqa: BLE001 - every failure gives the credit back and tells the person once
        print(f"ASKODOX REEL MACHINE: failed draft={draft_id} {type(error).__name__}", flush=True)
        if charged and credits is not None:
            try:
                credits.release(user, ref)
            except Exception:
                pass
        if plan_shop:
            try:
                from app.api.routes.shop_plans import shop_plans

                shop_plans(container).give_back(plan_shop, "auto_reel", draft_id)
            except Exception:
                pass
        try:
            service.finish(draft_id, status="failed", reason="failed")
        except Exception:
            pass


def _fit_vertical(photo: bytes) -> bytes:
    """A square / wide item photo shown WHOLE on a blurred copy of itself (9:16), never cropped hard."""
    try:
        import io

        from PIL import Image, ImageFilter, ImageOps

        image = ImageOps.exif_transpose(Image.open(io.BytesIO(photo))).convert("RGB")
        tw, th = 1080, 1920
        scale = max(tw / image.width, th / image.height)
        back = image.resize((int(image.width * scale) + 1, int(image.height * scale) + 1)).filter(
            ImageFilter.GaussianBlur(28))
        left, top = (back.width - tw) // 2, (back.height - th) // 2
        canvas = back.crop((left, top, left + tw, top + th))
        fit = min(tw / image.width, (th * 0.62) / image.height)
        front = image.resize((max(1, int(image.width * fit)), max(1, int(image.height * fit))))
        canvas.paste(front, ((tw - front.width) // 2, int(th * 0.16)))
        out = io.BytesIO()
        canvas.save(out, format="JPEG", quality=88)
        return out.getvalue()
    except Exception:
        return photo


def _start(container: Any, claim: Dict[str, Any]) -> None:
    threading.Thread(target=_make, args=(container, claim), name="reel-machine", daemon=True).start()


def tick(container: Any) -> Dict[str, int]:
    """Periodic job (60 s): give back stuck reels, start due ones (threads only -- the job runner stays quick), send
    the pushes that are due (ready at their time, or one way-out message)."""
    from app.services.push_service import push_service

    service = reels(container)
    credits = None
    for stuck in service.fail_stale():
        try:
            if credits is None:
                from app.api.routes.ai_credits import ai_credits

                credits = ai_credits(container)
            if stuck.get("credit_ref"):
                credits.release(stuck["user_id"], stuck["credit_ref"])
        except Exception:
            pass
    claims = service.claim_due(limit=3)
    for claim in claims:
        _start(container, claim)
    push = push_service(container)
    sent = 0
    for row in service.due_pushes():
        text = push_text(row)
        try:
            sent += bool(push.notify(row["user_id"], title=text["title"], body=text["body"], route=text["route"],
                                     event_key=text["key"]))
        except Exception:
            pass
        service.mark_pushed(row["id"])
    return {"started": len(claims), "pushed": sent}


# ---------- routes ----------

class WordsBody(BaseModel):
    text: str = Field(default="", max_length=600)
    shop: str = Field(default="", max_length=80)
    side: str = Field(default="shop", max_length=8)
    lang: str = Field(default="te", max_length=8)


class PlanBody(BaseModel):
    id: str = Field(default="", max_length=60)
    side: str = Field(default="shop", max_length=8)
    business_id: str = Field(default="", max_length=80)
    kind: str = Field(max_length=30)
    schedule: Dict[str, Any] = Field(default_factory=dict)
    lang: str = Field(default="te", max_length=8)
    words: str = Field(default="", max_length=600)
    make_now: bool = True


class SwitchBody(BaseModel):
    on: bool


class StatusBody(BaseModel):
    status: str = Field(max_length=10)


class PhotoBody(BaseModel):
    data: str = Field(max_length=5_000_000)


class AnswerBody(BaseModel):
    answer: str = Field(max_length=6)


@router.get("")
def overview(request: Request) -> Dict[str, Any]:
    user = _user(request, "read")
    return reels(request.app.state.container).overview(user)


@router.post("/switch")
def switch(body: SwitchBody, request: Request) -> Dict[str, Any]:
    """The person's ONE ON / OFF switch for the whole Reel Machine (plans are kept; OFF = nothing made or pushed)."""
    user = _user(request, "switch", limit=30)
    return reels(request.app.state.container).set_on(user, body.on)


@router.post("/plan/words")
def plan_from_words(body: WordsBody, request: Request) -> Dict[str, Any]:
    from app.services import reel_machine

    user = _user(request, "words", limit=20)  # one model call each: kept small
    service = reels(request.app.state.container)
    side = "me" if body.side == "me" else "shop"
    shop_name = ""
    if side == "shop" and body.shop:
        shops = {s["id"]: s["name"] for s in service.owned_shops(user)}
        if body.shop not in shops:
            raise HTTPException(status_code=403, detail={"code": "not_owner",
                                                         "message": "Only the shop owner can make this shop's reels."})
        shop_name = shops[body.shop]
    card = reel_machine.plan_from_words(service.write_text, body.text, side, body.lang)
    card["business_id"] = body.shop if side == "shop" else ""
    card["card"] = reel_machine.card_lines(card["kind"], card["schedule"], card["lang"], card["wish"], shop_name,
                                           now=card.get("now", False), side=side)
    if side == "shop" and body.shop:
        # The concept before the yes: the first items with their own photo and price (tester 2026-12-11).
        card["preview"] = service.preview(body.shop, card["kind"], card["words"], card["lang"])
    return card


@router.post("/plans")
def save_plan(body: PlanBody, request: Request) -> Dict[str, Any]:
    user = _user(request, "save", limit=30)
    container = request.app.state.container
    service = reels(container)
    try:
        plan = service.save_plan(user, body.model_dump())
    except ReelError as error:
        raise _fail(error) from None
    if body.make_now and plan["side"] == "shop":  # the first reel at once: see it before any schedule runs
        try:
            _start(container, service.claim_now(user, plan["id"]))
            plan["making_now"] = True
        except ReelError:
            plan["making_now"] = False
    return plan


@router.post("/plans/{plan_id}/status")
def set_status(plan_id: str, body: StatusBody, request: Request) -> Dict[str, Any]:
    user = _user(request, "save", limit=30)
    try:
        return reels(request.app.state.container).set_status(user, plan_id, body.status.strip().lower())
    except ReelError as error:
        raise _fail(error) from None


@router.post("/plans/{plan_id}/now")
def make_now(plan_id: str, request: Request) -> Dict[str, Any]:
    user = _user(request, "now", limit=10)
    container = request.app.state.container
    try:
        claim = reels(container).claim_now(user, plan_id)
    except ReelError as error:
        raise _fail(error) from None
    _start(container, claim)
    return {"draft_id": claim["draft_id"], "status": "making"}


@router.delete("/plans/{plan_id}")
def delete_plan(plan_id: str, request: Request) -> Dict[str, Any]:
    user = _user(request, "save", limit=30)
    return {"removed": reels(request.app.state.container).delete_plan(user, plan_id)}


@router.post("/plans/{plan_id}/photos")
def add_photo(plan_id: str, body: PhotoBody, request: Request) -> Dict[str, Any]:
    user = _user(request, "photo", limit=40)
    raw = body.data.split(",", 1)[-1]
    try:
        data = base64.b64decode(raw, validate=False)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=400, detail={"code": "photo", "message": "That is not a photo."}) from None
    try:
        return reels(request.app.state.container).add_photo(user, plan_id, data)
    except ReelError as error:
        raise _fail(error) from None


@router.delete("/plans/{plan_id}/photos/{photo_id}")
def remove_photo(plan_id: str, photo_id: str, request: Request) -> Dict[str, Any]:
    user = _user(request, "photo", limit=40)
    return {"removed": reels(request.app.state.container).remove_photo(user, plan_id, photo_id)}


@router.get("/drafts/{draft_id}")
def draft(draft_id: str, request: Request) -> Dict[str, Any]:
    user = _user(request, "read")
    try:
        return reels(request.app.state.container).draft(user, draft_id)
    except ReelError as error:
        raise _fail(error) from None


@router.post("/drafts/{draft_id}/answer")
def answer(draft_id: str, body: AnswerBody, request: Request) -> Dict[str, Any]:
    from app.services import photo_video

    user = _user(request, "answer", limit=30)
    container = request.app.state.container
    service = reels(container)
    choice = body.answer.strip().lower()
    db = container.settings.database_path
    if choice == "yes":
        try:
            current = service.draft(user, draft_id)
        except ReelError as error:
            raise _fail(error) from None
        token = current.get("video_path", "").rsplit("/", 2)[-2] if current.get("video_path") else ""
        if current.get("status") == "ready" and not (token and os.path.exists(
                os.path.join(photo_video.folder(db), f"video_{token}.mp4"))):
            raise HTTPException(status_code=410, detail={"code": "expired",
                                                         "message": "This reel is older than a day. Make it again."})
    try:
        out = service.answer(user, draft_id, choice)
    except ReelError as error:
        raise _fail(error) from None
    token = out.pop("token", "")
    if choice != "yes":
        return out
    out["share_text"] = _share_text(container, out, service)
    out["published"] = _publish(request, service, user, out, token)
    out["video_path"] = f"/api/in-app/photo-video/{token}/video" if token else ""
    return out


class ChangeBody(BaseModel):
    words: str = Field(default="", max_length=400)


@router.post("/drafts/{draft_id}/change")
def change(draft_id: str, body: ChangeBody, request: Request) -> Dict[str, Any]:
    """'Change it' by words (typed or spoken): a new reel of the same plan made with these words for this reel only.
    Empty words = the same reel again with today's prices (the answer after a price_changed)."""
    user = _user(request, "change", limit=12)
    container = request.app.state.container
    try:
        claim = reels(container).remake(user, draft_id, body.words)
    except ReelError as error:
        raise _fail(error) from None
    _start(container, claim)
    return {"draft_id": claim["draft_id"], "status": "making"}


def _share_text(container: Any, draft_view: Dict[str, Any], service: ReelMachine) -> str:
    """Caption + the shop's own ASKODOX link (when it has one). Never a phone number."""
    text = draft_view.get("caption") or ""
    biz = draft_view.get("business_id") or ""
    if biz:
        import sqlite3
        from contextlib import closing

        try:
            with closing(sqlite3.connect(container.settings.database_path)) as conn:
                row = conn.execute("SELECT slug FROM shop_links WHERE business_id = ?", (biz,)).fetchone()
            if row and row[0]:
                text = f"{text}\nhttps://askodox.com/s/{row[0]}"
        except sqlite3.Error:
            pass
    return text[:1000]


def _publish(request: Request, service: ReelMachine, user: str, draft_view: Dict[str, Any], token: str) -> bool:
    """A shop reel goes to ASKODOX Videos like a phone upload: same switch, blocked-account check, masked text, staff
    review. No second watermark (the reel already carries its label). Me-side reels are shared only, never public."""
    if not draft_view.get("business_id") or not token:
        return False
    try:
        from app.api.routes.command_center import feature_enabled
        from app.api.routes.native_video import _base, _folder, _pf
        from app.api.routes.platform import user_ref
        from app.services import photo_video, pii_mask

        container = request.app.state.container
        if not feature_enabled(container, "videos.upload"):
            return False
        pf = _pf(request)
        if pf.repo.account_state("user", user_ref(user))["blocked"]:
            return False
        data = photo_video.make_video(container, container.settings.database_path, token)
        if not data:
            return False
        name = hashlib.sha256(data).hexdigest()[:32] + ".mp4"
        folder = _folder(request)
        os.makedirs(folder, exist_ok=True)
        path = os.path.join(folder, name)
        if not os.path.exists(path):
            with open(path, "wb") as handle:
                handle.write(data)
        caption = draft_view.get("caption") or ""
        title = (caption.split("\n", 1)[0] or "Reel")[:140]
        record = pf.resources.create("videos", {
            "title": pii_mask.mask_sensitive(title) or "Reel", "platform": "askodox",
            "url": f"{_base(request)}/media/videos/{name}", "thumbnail_url": None,
            "description": pii_mask.mask_sensitive(caption)[:2000], "categories": [], "products": [],
            "keywords": [], "language": "", "video_type": "demo", "relationship": "merchant",
            "merchant_ref": user_ref(user), "ai_made": True, "source": "reel_machine",
        }, actor=f"user:{user_ref(user)}", owner_ref=user, status="PENDING_REVIEW")
        service.set_video_id(draft_view["id"], str(record.get("id") or ""))
        return True
    except Exception as error:  # noqa: BLE001 - publishing never blocks the share
        print(f"ASKODOX REEL MACHINE: publish skipped {type(error).__name__}", flush=True)
        return False
