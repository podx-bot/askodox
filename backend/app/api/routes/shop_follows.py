"""Shop follow routes: any signed-in person (shop owners too). Identity from the bearer token only."""

from __future__ import annotations

import base64
import binascii
from typing import Any, Dict, Literal

from fastapi import APIRouter, HTTPException, Request, Response
from pydantic import BaseModel, Field

from app.api.routes.pos import _store, _user
from app.services.pos_store import PosError
from app.services import business_kit, small_picture
from app.services.shop_follows import ShopFollows, shop_categories

router = APIRouter(tags=["Shop follows"])


def _service(request: Request) -> ShopFollows:
    return ShopFollows(_store(request).db_path)


def _call(fn, *args) -> Dict[str, Any]:
    try:
        return fn(*args)
    except PosError as error:
        raise HTTPException(status_code=error.status,
                            detail={"code": error.code, "message": error.message})


@router.get("/api/shops/categories")
def categories(request: Request) -> Dict[str, Any]:
    """Ready-to-pick shop categories + sub-categories (registered BEFORE /api/shops/{business_id})."""
    _user(request, bucket="shop_follow", limit=240)
    _kit_source(request)
    return {"categories": shop_categories(), "flows": business_kit.flows_info()}


def _kit_source(request: Request) -> None:
    """Make sure the Command Center's Business Kit edits are read (platform() sets the source)."""
    try:
        from app.api.routes.platform import platform

        platform(request.app.state.container)
    except Exception:
        pass


@router.get("/api/shops/{business_id}")
def shop_state(business_id: str, request: Request) -> Dict[str, Any]:
    user = _user(request, bucket="shop_follow", limit=240)
    return _call(_service(request).get, business_id, user)


@router.post("/api/shops/{business_id}/follow")
def follow_shop(business_id: str, request: Request) -> Dict[str, Any]:
    user = _user(request, bucket="shop_follow", limit=120)
    return _call(_service(request).follow, business_id, user)


@router.delete("/api/shops/{business_id}/follow")
def unfollow_shop(business_id: str, request: Request) -> Dict[str, Any]:
    user = _user(request, bucket="shop_follow", limit=120)
    return _call(_service(request).unfollow, business_id, user)


@router.get("/api/me/follows")
def my_follows(request: Request) -> Dict[str, Any]:
    user = _user(request, bucket="shop_follow", limit=120)
    return {"follows": _service(request).my_follows(user)}


class ShopPostIn(BaseModel):
    caption: str = Field(default="", max_length=600)
    image_base64: str = Field(default="", max_length=2_700_000)


@router.post("/api/shops/{business_id}/posts")
def post_shop_picture(business_id: str, body: ShopPostIn, request: Request) -> Dict[str, Any]:
    """The owner's one picture a day for this shop (the phone draws the shop name and ASKODOX brand into it)."""
    user = _user(request, bucket="shop_post", limit=20)
    try:
        image = base64.b64decode(body.image_base64, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=400, detail={"code": "image", "message": "Picture is not valid base64."})
    return _call(_service(request).post, business_id, user, body.caption, image)


class PostDraftIn(BaseModel):
    say: str = Field(default="", max_length=600)
    lang: str = Field(default="te", max_length=8)
    again: bool = False  # "another design" for the picture on the card


@router.post("/api/shops/{business_id}/post-draft")
def draft_shop_post(business_id: str, body: PostDraftIn, request: Request) -> Dict[str, Any]:
    """Today's post, ready to look at (owner 2026-12-28: "why these empty boxes?"): the poster made a moment ago, or one
    from the owner's words, or -- nothing said -- a near day's wish / today's prices. Nothing is posted here."""
    from app.services import poster_file, poster_shop

    user = _user(request, bucket="shop_post", limit=20)
    container = request.app.state.container
    db, lang = container.settings.database_path, str(body.lang or "te")[:2].lower()
    shop = poster_shop.shop_of(db, user, business_id, lang)
    if shop is None or shop["id"] != business_id or not shop["owner"]:
        raise HTTPException(status_code=403, detail={"code": "not_owner", "message": "Only the shop owner can post for this shop."})
    said = "" if poster_shop.tapped(body.say) else " ".join(body.say.split())
    last = poster_shop.last(db, user, business_id)
    if body.again and last:
        poster = {**last, "look": poster_file.next_look(last)}
    elif said:
        ai = getattr(container, "universal_ai_assistant_service", None)
        writer = (lambda prompt: ai.write_text(prompt, max_tokens=4000)) if callable(getattr(ai, "write_text", None)) else None
        poster = poster_file.poster_from_model(writer, said, "", "", shop=shop, last=last, said=said)
        if poster is None:
            raise HTTPException(status_code=503, detail={"code": "not_made", "message": "The picture could not be made now. Try again."})
    else:
        # Only one made just now is "this one"; yesterday's is not today's post.
        fresh = poster_shop.last(db, user, business_id, within=1800)
        poster = {**fresh, "format": "square"} if fresh else poster_shop.ready_made(shop, lang)
    poster.pop("photo_wanted", None)  # a photo is asked for in the chat, where its price is told
    picture = poster_file.as_post(poster_file.build_png(poster, db))
    poster_shop.keep(db, user, poster, business_id)
    return {"caption": poster_shop.caption(poster), "image_base64": base64.b64encode(picture).decode(), "shop": shop["name"]}


@router.get("/api/me/feed")
def my_feed(request: Request, pictures: int = 1) -> Dict[str, Any]:
    """Pictures from the shops this person follows (newest first). ``?pictures=0`` = the list alone, each picture is
    then opened by its own id below; the apps in use get the pictures inside, as before."""
    user = _user(request, bucket="shop_feed", limit=240)
    return {"posts": _service(request).feed(user, pictures=bool(pictures))}


@router.get("/api/shop-posts/{post_id}/image")
def shop_post_image(post_id: str, request: Request) -> Response:
    user = _user(request, bucket="shop_feed", limit=240)
    try:
        data = _service(request).image(post_id, user)
    except PosError as error:
        raise HTTPException(status_code=error.status,
                            detail={"code": error.code, "message": error.message})
    return Response(content=data, media_type=small_picture.mime_of(data), headers={"Cache-Control": "private, max-age=3600"})


class ShopProfileIn(BaseModel):
    """The shop's own details, in the owner's words. Every field is optional text; the server trims each one."""
    category: str = Field(default="", max_length=400)
    subcategory: str = Field(default="", max_length=400)
    description: str = Field(default="", max_length=2000)
    address: str = Field(default="", max_length=600)
    landmark: str = Field(default="", max_length=400)
    hours: str = Field(default="", max_length=400)
    website: str = Field(default="", max_length=600)
    facebook: str = Field(default="", max_length=600)
    instagram: str = Field(default="", max_length=600)
    youtube: str = Field(default="", max_length=600)
    whatsapp: str = Field(default="", max_length=60)
    offers: str = Field(default="", max_length=1000)
    delivery: str = Field(default="", max_length=400)
    extra: str = Field(default="", max_length=2000)
    reg_number: str = Field(default="", max_length=120)
    lat: str = Field(default="", max_length=20, pattern=r"^(-?\d{1,2}(\.\d{1,8})?)?$")
    lng: str = Field(default="", max_length=20, pattern=r"^(-?\d{1,3}(\.\d{1,8})?)?$")
    more: str = Field(default="", max_length=1200)  # Business Kit: the other sub-categories (keys, comma separated)


@router.put("/api/shops/{business_id}/profile")
def save_shop_profile(business_id: str, body: ShopProfileIn, request: Request) -> Dict[str, Any]:
    user = _user(request, bucket="shop_profile", limit=60)
    return _call(_service(request).save_profile, business_id, user, body.model_dump())


class ShopPinIn(BaseModel):
    lat: float
    lng: float
    address: str = Field(default="", max_length=600)
    by: Literal["", "work"] = ""  # "work" = the phone found it where the bills are made; the owner has not looked yet


@router.put("/api/shops/{business_id}/pin")
def save_shop_pin(business_id: str, body: ShopPinIn, request: Request) -> Dict[str, Any]:
    """Owner: where the shop stands on the map, and nothing else of its details."""
    user = _user(request, bucket="shop_profile", limit=60)
    return _call(_service(request).save_pin, business_id, user, body.lat, body.lng, body.address, body.by)


@router.delete("/api/shops/{business_id}/pin")
def remove_shop_pin(business_id: str, request: Request) -> Dict[str, Any]:
    """Owner: my shop leaves the map now, and is never put there by itself again."""
    user = _user(request, bucket="shop_profile", limit=60)
    return _call(_service(request).remove_pin, business_id, user)


class ShopAnswersIn(BaseModel):
    answers: Dict[str, str] = Field(default_factory=dict)


@router.get("/api/shops/{business_id}/questions")
def shop_questions(business_id: str, request: Request) -> Dict[str, Any]:
    """Owner: what customers ask this shop (its picks' usual questions + customers' own), with the answers given."""
    user = _user(request, bucket="shop_profile", limit=120)
    _kit_source(request)
    return _call(_service(request).questions, business_id, user)


@router.put("/api/shops/{business_id}/answers")
def save_shop_answers(business_id: str, body: ShopAnswersIn, request: Request) -> Dict[str, Any]:
    """Owner: answers given once; customers asking in the chat then get them."""
    if len(body.answers) > 200:
        raise HTTPException(status_code=400, detail={"code": "too_many", "message": "At most 200 answers at a time."})
    user = _user(request, bucket="shop_profile", limit=60)
    _kit_source(request)
    return _call(_service(request).save_answers, business_id, user, body.answers)
