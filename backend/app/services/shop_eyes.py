"""The part of the shop talk about the shop's cameras (owner 2026-12-27: "change the old cards to the AI brain"): what they saw today, the
work they found, who does it, and where a thing is kept. Setting a camera up stays its own page: it needs the picture on the whole screen.

``eyes`` = ``jobs`` (CameraJobs) and ``cameras`` (ShopCameras). Nothing is written before the person's own yes."""
from __future__ import annotations

import re
from typing import Any

from app.services.camera_jobs import JOBS, JobsError
from app.services.pos_store import PosError
from app.services.shop_cameras import CameraError

KINDS = ("camera_done", "camera_false", "camera_jobs")

SYSTEM = """
- THE SHOP'S CAMERAS ("what did the cameras see today", "any work from the camera?") = `cameras` first, then answer from what it gives. A count there = people
  seen at one time in pictures taken now and then, never "so many customers came". Work that is finished = camera_done with its id. An alarm that is not true
  ("that is not smoke") = camera_false. "Give the camera work to Ramu" = camera_jobs with the worker's id and ALL the jobs that person should have in `jobs`.
  Adding or turning a camera needs its picture: it is done from the Camera button of the shop.
- "WHERE is the 5 litre oil?" = `where_is`."""

CHANGE_FIELDS = {"jobs": {"type": "array", "items": {"type": "string", "enum": list(JOBS)}, "description": "camera_jobs: every camera job this worker should have; empty = none"}}

TOOLS: list[dict[str, Any]] = [
    {"name": "cameras", "description": "What the shop's cameras saw today, the work they found, and which worker has which camera job.",
     "input_schema": {"type": "object", "properties": {"id": {"type": "string", "description": "the id of the shop, left out = the shop in view"}}}},
    {"name": "where_is", "description": "On which rack an item of the shop is kept, and how much is left.",
     "input_schema": {"type": "object", "required": ["item"], "properties": {"id": {"type": "string", "description": "the id of the shop, left out = the shop in view"},
                                                                             "item": {"type": "string"}}}},
]


def _error() -> type[Exception]:
    from app.services.shop_talk import ToolError

    return ToolError


def cameras(desk: Any, ref: Any) -> str:
    from app.services.shop_reach import _shop

    shop = _shop(desk, ref)
    try:
        view = desk.eyes.jobs.view(shop["id"], desk.user)
    except JobsError as error:
        raise _error()(error.message) from None
    if not view["has_camera"]:
        return "No camera is set up in this shop yet. It is set up from the Camera button of the shop, with this phone, an old phone or the shop's own cameras."
    out = []
    try:
        t = desk.eyes.cameras.today(shop["id"], desk.user)
        if t["readings"]:
            out.append(f"Pictures looked at today: {t['readings']}. Most people seen at one time: {t['peak_people']}"
                       + (f", around {t['busy_hour']}:00" if t["busy_hour"] is not None else "") + f". Bills today: {t['bills']}.")
            empty = [r["name"] for r in t["racks"] if r["state"] == "empty"]
            out.append("Racks empty in the last picture: " + (", ".join(empty) or "none") + f". Nobody at the counter: {t['counter_unstaffed_times']} times.")
        else:
            out.append("No picture was looked at today yet.")
    except (PosError, CameraError):
        pass  # no reports for this role; the work below is theirs
    waiting = [i for i in view["items"] if i["status"] in ("open", "going")]
    out.append("Work waiting:" if waiting else "No work is waiting.")
    for i in waiting[:15]:
        desk.found[f"w{i['id']}"] = {**i, "shop": shop}
        out.append(f"- w{i['id']}: {i['en']}" + (f", {i['place']}" if i["place"] else "") + (" (ALARM)" if i["red"] else "") + f", since {desk._ago(i['opened_at'])}"
                   + (", somebody is on it" if i["status"] == "going" else ""))
    if view["totals"]["made"]:
        out.append(f"Today in all {view['totals']['made']}, finished {view['totals']['camera'] + view['totals']['hand']}.")
    if view["boss"]:
        out.append("Camera jobs that can be given: " + (", ".join(f"{k} ({JOBS[k]['en']})" for k in view["offered"]) or "none with the cameras there are") + ".")
        out += [f"- {p['label'] or '...' + p['last4']}: " + (", ".join(p["jobs"]) or "no camera job") for p in view["people"][:20]]
    return "\n".join(out)


def where_is(desk: Any, given: dict[str, Any], language: str) -> str:
    from app.services.shop_reach import _shop

    shop = _shop(desk, given.get("id"))
    try:
        got = desk.eyes.jobs.where(shop["id"], desk.user, str(given.get("item") or ""))
    except JobsError as error:
        raise _error()(error.message) from None
    key = "te" if language == "te" else "en"
    return "\n".join(f[key] for f in got["found"]) or got[f"none_{key}"]


def check(desk: Any, kind: str, change: dict[str, Any]) -> dict[str, Any]:
    stop, ref = _error(), str(change.get("id") or "")
    if desk.eyes is None:
        raise stop("Unknown kind.")
    if kind == "camera_jobs":
        s = desk.staff.get(ref)
        if s is None:
            raise stop(f"{ref} is not in STAFF. Use the ids of STAFF.")
        view = desk.eyes.jobs.view(s["shop"]["id"], desk.user)
        if not view["boss"]:
            raise stop("Only the owner or a manager gives camera work.")
        person = next((p for p in view["people"] if p["last4"] == str(s["ref"])[-4:]), None)
        if person is None or not person["can_change"]:
            raise stop("This worker's camera work cannot be changed by them: tell them.")
        jobs = sorted({str(j) for j in change.get("jobs") or []})
        cannot = [j for j in jobs if j not in view["offered"]]
        if cannot:
            raise stop(f"The cameras there are cannot find work for: {', '.join(JOBS[j]['en'] for j in cannot if j in JOBS) or 'that'}. Can be given: "
                       f"{', '.join(view['offered']) or 'none'}. Tell them.")
        if jobs == person["jobs"]:
            raise stop("It is like that already.")
        return {"kind": kind, "business": s["shop"]["id"], "name": s["name"], "member": person["id"], "jobs": jobs}
    item = desk.found.get(ref) or _again(desk, ref)
    if item is None:
        raise stop("Unknown id. Look with `cameras` first and use the ids it gives.")
    if kind == "camera_false" and not item["red"]:
        raise stop("That is work, not an alarm. Finished = camera_done.")
    return {"kind": kind, "business": item["shop"]["id"], "name": item["place"] or "", "item": item["id"], "te": item["te"], "en": item["en"]}


def _again(desk: Any, ref: str) -> dict[str, Any] | None:
    """The id came from the words of an earlier turn: read once more, only this person's own shops."""
    found = re.fullmatch(r"w(\d+)", ref)
    for shop in desk.shops if found else ():
        try:
            row = next((i for i in desk.eyes.jobs.view(shop["id"], desk.user)["items"] if i["id"] == int(found[1]) and i["status"] in ("open", "going")), None)
        except JobsError:
            continue
        if row:
            return {**row, "shop": shop}
    return None


def write(desk: Any, c: dict[str, Any]) -> None:
    try:
        if c["kind"] == "camera_jobs":
            desk.eyes.jobs.assign(c["business"], desk.user, "yes", {c["member"]: c["jobs"]})
        elif c["kind"] == "camera_done":
            desk.eyes.jobs.mark(c["business"], desk.user, c["item"], "done")
        else:
            desk.eyes.jobs.red_answer(c["business"], desk.user, c["item"], "no")
    except JobsError as error:
        raise PosError(error.status, error.code, error.message) from None


def say(c: dict[str, Any], at: int) -> str:
    if c["kind"] == "camera_jobs":
        jobs = ", ".join(JOBS[j]["te" if at == 0 else "en"] for j in c["jobs"])
        if not jobs:
            return (f"{c['name']} కి కెమెరా పని ఏదీ ఉండదు", f"{c['name']} को कैमरे का कोई काम नहीं", f"No camera work for {c['name']}")[at]
        return (f"{c['name']} కి కెమెరా చూపే పని: {jobs}", f"{c['name']} को कैमरे का काम: {jobs}", f"Camera work for {c['name']}: {jobs}")[at]
    what = c["te" if at == 0 else "en"] + (f" ({c['name']})" if c["name"] else "")
    if c["kind"] == "camera_done":
        return (f"“{what}” పని అయ్యింది", f"“{what}” काम हो गया", f"“{what}” is finished")[at]
    return (f"“{what}” నిజం కాదు, ఆ కెమెరా ఈ హెచ్చరిక ఒక గంట ఇవ్వదు", f"“{what}” सच नहीं, वह कैमरा एक घंटा यह चेतावनी नहीं देगा",
            f"“{what}” is not true, that camera is quiet about it for an hour")[at]
