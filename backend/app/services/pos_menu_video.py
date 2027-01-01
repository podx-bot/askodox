"""Shop VIDEO -> a PREVIEW of every product in it (owner 2026-12-04: a user signs in, drops one shop video in the chat
and says "ఇవన్నీ అమ్మాలి, మొత్తం పెట్టేయ్" -- ASKODOX reads the whole video and the catalogue is ready to confirm).

How it reads:

* the clip is cut into still frames on the server (1 every second or so, ffmpeg from imageio-ffmpeg), the frames go to
  Claude Haiku in time order (a long clip in parts, all at once) -- the same way ``cash_video`` reads a counting video;
* the SOUND is written down too (the shop's own voice service), because sellers often SAY the price ("V80 65 వేలు");
* every product comes back with its name, brand, variant (size / RAM-storage / colour), condition (new / open box /
  used N days), the price shown or said for THAT product, and its own photo cut out of the best frame;
* what the shop shows about itself (name, phone, area, EMI / courier / exchange offers) comes back as ``shop`` hints.

The owner's rules: a price that is not clearly shown or said stays EMPTY (``needs_price``) -- never guessed, and a
masked price ("₹8*000") is not a price; nothing is saved here (the owner checks the list, then the same
``import_menu`` saves it); the video and its frames are deleted as soon as they are read -- only each item's own
short reel (``cut_clips``, ~6 s) is kept, as a 3-hour draft until the owner says yes; no person is described.
Works for any shop video -- phones, sarees, furniture, used bikes, sweets -- not one trade.
"""
from __future__ import annotations

import os
import re
import tempfile
from concurrent.futures import ThreadPoolExecutor
from typing import Any, Callable, Dict, List, Optional, Sequence, Tuple

from app.services import video_turns
from app.services import cash_video
from app.services.ai_usage_meter import carry
from app.services.pos_menu_photo import _crop, _norm
from app.services.video_on_disk import Video, lying_at

MAX_SECONDS = 180          # a longer clip: only the first 3 minutes are read (the app says so)
MAX_FRAMES = 120
PART_FRAMES = 24           # frames per Haiku call
FRAME_WIDTH = 720
MAX_ITEMS = 80
MAX_SAID_CHARS = 3000
VIDEO_MIMES = cash_video.VIDEO_MIMES
MAX_RUPEES = 1_00_00_000   # a video can sell a phone, a sofa, a used car: up to 1 crore (menu photos stop at 1 lakh)

PROMPT = (
    "These pictures are still frames, in time order, from ONE video a seller made of the products they sell (a shop "
    "owner showing items to buyers: products held up or laid out, on-screen text banners with the model / size / "
    "price, price tags, boards). The frames are numbered 1, 2, 3 ... in the order given. {said}List every DIFFERENT "
    "product the video offers for sale. Return ONLY JSON: {{\"items\": [{{\"name\": string, \"brand\": string or null, "
    "\"variant\": string or null, \"code\": string or null, \"condition\": string or null, \"price\": number or null, "
    "\"about\": string or null, \"frame\": number, \"box\": [ymin, xmin, ymax, xmax] or null}}], \"shop\": {{\"name\": "
    "string or null, \"phone\": string or null, \"area\": string or null, \"offers\": [string], \"qa\": "
    "[{{\"question\": string, \"answer\": string}}]}}}}. Rules: name = the product / model as written on screen or on "
    "the product / box (e.g. 'X300 FE', 'Kanchi pattu saree', '3 seater sofa'), in the language shown; brand = the "
    "brand shown, else null; variant = size / weight / colour / RAM-storage shown for it (e.g. '12/256 GB', '1 kg', "
    "'Red'), else null; code = the product / design code or number shown for it (e.g. 'DB1', 'Art 204'), else null "
    "-- the SAME design in several colours keeps the same name and code and differs only in variant; condition = "
    "'new', 'open box', or 'used' with how long when shown or said (e.g. 'used 60 "
    "days'), else null; price = the rupees shown on screen for THAT product (a banner like 'Only at ₹55000', a tag) or "
    "clearly said for it, as a plain number (1.15 lakh = 115000), else null -- NEVER guess, and a price with hidden or "
    "masked digits (like ₹8*000) is null; about = one short line that helps a BUYER of THAT product, from what is said or plain to see of the thing itself, never where or how it hangs, lies or stands in the video (fabric, "
    "features, warranty, size range), in the words used, never the price, else null; frame = the frame number where that product is seen best; box = where the "
    "product is in that frame, as numbers 0-1000 of the frame height / width, else null. The same product shown in "
    "several frames is ONE entry. Skip things only seen far in the background with nothing readable, and never "
    "describe people. shop = what the video shows or says about the shop itself: its name, phone number, area / "
    "street, and short offers (EMI, courier, exchange, warranty); qa = up to 6 things the seller SAYS about the shop "
    "or its service that buyers usually ask (delivery places, warranty, returns, timings, cash on delivery), each "
    "as a short buyer question and the seller's own answer, in the language spoken; null / [] when not shown."
)
SAID = ("What the seller SAYS in the video (written down from its sound, may hold prices; may have small errors): "
        "\"{text}\". Use it only together with what the frames show. ")



def _price_paise(value):
    """Rupees (number / "65,000" / "₹1,15,000") -> paise, or None. Never a guess: 0, negative or absurd = None."""
    if value is None or isinstance(value, bool):
        return None
    text = str(value).lower().replace("rs.", "")
    if re.search(r"[*?x#_]|^\s*-", text):  # "₹8*000": hidden digits are not a price; nor is a minus
        return None
    scale = 10_000_000 if re.search(r"crore|cr\b", text) else 100_000 if re.search(r"lakh|lac|\bl\b", text) else 1
    try:
        rupees = float(re.sub(r"[^\d.]", "", text) or "x") * scale
    except (TypeError, ValueError):
        return None
    if rupees <= 0 or rupees > MAX_RUPEES:
        return None
    return int(round(rupees * 100))


def _phone(value):
    """A shown / said Indian mobile number in any spacing -> its 10 digits, else ''."""
    digits = re.sub(r"\D", "", str(value or ""))
    digits = digits[-10:] if len(digits) >= 10 else ""
    return digits if digits[:1] in ("6", "7", "8", "9") else ""


def _clean(value: Any, limit: int) -> str:
    text = re.sub(r"\s+", " ", str(value or "")).strip()
    return "" if text.casefold() in ("", "null", "none", "unknown", "n/a") else text[:limit]


def video_frames(data: Video, mime: str) -> Tuple[List[bytes], float, bytes]:
    """A video -> (JPEG frames in time order, seconds, 16 kHz mono WAV of its sound or b''). Empty when unreadable."""
    if not data:
        return [], 0.0, b""
    with tempfile.TemporaryDirectory(prefix="menuv-") as work:
        src = lying_at(data, os.path.join(work, "in" + cash_video._SUFFIX.get(mime, ".mp4")))
        seconds = cash_video.seconds_of(src)
        span = min(seconds, MAX_SECONDS) if seconds else MAX_SECONDS
        fps = max(0.5, min(1.0, MAX_FRAMES / span)) if span else 1.0
        ffmpeg = cash_video._ffmpeg()
        cmd = [ffmpeg, "-hide_banner", "-loglevel", "error", "-i", src, "-t", str(MAX_SECONDS),
               "-vf", f"fps={fps:.3f},scale={FRAME_WIDTH}:-2", "-q:v", "5",
               "-frames:v", str(MAX_FRAMES), os.path.join(work, "f_%04d.jpg")]
        sound = os.path.join(work, "sound.wav")
        try:
            with video_turns.turn():
                video_turns.run(cmd, capture_output=True, timeout=150, check=False)
                video_turns.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-i", src, "-t", str(MAX_SECONDS), "-vn",
                                 "-ac", "1", "-ar", "16000", sound], capture_output=True, timeout=90, check=False)
        except video_turns.Busy:  # nothing is wrong with the video: "try again", never "could not be read" (hands.py answers)
            raise
        except Exception:
            pass
        names = sorted(n for n in os.listdir(work) if n.startswith("f_") and n.endswith(".jpg"))
        frames = []
        for name in names:
            with open(os.path.join(work, name), "rb") as handle:
                frames.append(handle.read())
        wav = b""
        if os.path.exists(sound) and os.path.getsize(sound) > 8000:
            with open(sound, "rb") as handle:
                wav = handle.read()
        return frames, seconds, wav


CLIP_SECONDS = 6          # owner 2026-12-04 ("అన్నీ"): each item gets its own short reel cut from the shop video
CLIP_BEFORE = 1.5
CLIP_MAX_BYTES = 1_500_000
MAX_CLIPS = 40


def cut_clips(data: Video, mime: str, at_seconds: Sequence[Optional[float]]) -> List[bytes]:
    """The shop video -> one short MP4 per item (480 px, ~6 s around where the item is seen best, its own sound kept:
    the seller often says the price). b'' for an item without a time, a clip too big, or ffmpeg trouble. The video is
    never kept; only the clips the owner then says yes to are saved."""
    out: List[bytes] = [b""] * len(at_seconds)
    wanted = [(i, float(t)) for i, t in enumerate(at_seconds) if t is not None][:MAX_CLIPS]
    if not data or not wanted:
        return out
    with tempfile.TemporaryDirectory(prefix="menuclip-") as work:
        src = lying_at(data, os.path.join(work, "in" + cash_video._SUFFIX.get(mime, ".mp4")))
        ffmpeg = cash_video._ffmpeg()

        def one(job: Tuple[int, float]) -> Tuple[int, bytes]:
            index, at = job
            dst = os.path.join(work, f"c_{index}.mp4")
            cmd = [ffmpeg, "-hide_banner", "-loglevel", "error", "-y", "-ss", f"{max(0.0, at - CLIP_BEFORE):.2f}",
                   "-i", src, "-t", str(CLIP_SECONDS), "-vf", "scale=480:-2", "-c:v", "libx264", "-preset",
                   "veryfast", "-crf", "30", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "64k",
                   "-movflags", "+faststart", dst]
            try:
                video_turns.run(cmd, capture_output=True, timeout=60, check=False, inside=True, cores=1)
                if os.path.exists(dst) and 2000 < os.path.getsize(dst) <= CLIP_MAX_BYTES:
                    with open(dst, "rb") as handle:
                        return index, handle.read()
            except Exception:
                pass
            return index, b""

        try:
            with video_turns.turn(), ThreadPoolExecutor(max_workers=video_turns.CORES) as pool:
                for index, clip in pool.map(one, wanted):
                    out[index] = clip
        except video_turns.Busy:
            pass  # the list of items is there; only the little reels are missing
    return out


def parts_of(frames: Sequence[bytes]) -> List[Tuple[int, List[bytes]]]:
    """(index of the part's first frame, frames) in parts of PART_FRAMES."""
    return [(start, list(frames[start:start + PART_FRAMES])) for start in range(0, len(frames), PART_FRAMES)]


def _ask(image_service: Any, part: List[bytes], said: str) -> Dict[str, Any]:
    prompt = PROMPT.format(said=SAID.format(text=said.replace('"', "'")) if said else "")
    try:
        out = image_service._analyze_claude_many(prompt, [(frame, "image/jpeg") for frame in part])
        return out if isinstance(out, dict) else {}
    except Exception as error:
        print(f"ASKODOX MENU VIDEO: part status=failed error={type(error).__name__}", flush=True)
        return {}


def group_options(items: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    """Owner 2026-12-04 (saree video: "CODE DB1 PRICE 1400" in many colours): the SAME design (brand + name + code)
    shown in several variants at ONE price is ONE item with its choices; variants at different prices (a phone's
    8/128 and 12/256) stay separate items. Pure."""
    groups: Dict[str, List[Dict[str, Any]]] = {}
    order: List[str] = []
    for item in items:
        key = _norm(item.get("base") or item["name"])
        if key not in groups:
            order.append(key)
        groups.setdefault(key, []).append(item)
    out: List[Dict[str, Any]] = []
    for key in order:
        group = groups[key]
        prices = {i["price_paise"] for i in group if i["price_paise"]}
        variants = [i["variant"] for i in group if i["variant"]]
        if len(group) < 2 or len(prices) > 1 or len(variants) < 2:
            out.extend(group)
            continue
        first = dict(group[0])
        price = next(iter(prices)) if prices else 0
        seen: List[str] = []
        for v in variants:
            if v.lower() not in (x.lower() for x in seen):
                seen.append(v)
        first.update(name=(first.get("base") or first["name"])[:80], variant="", options=seen[:12],
                     price_paise=price, needs_price=not price, price_from="video" if price else "",
                     pack=first.get("condition") or "",
                     photo_b64=next((i["photo_b64"] for i in group if i["photo_b64"]), ""),
                     about=next((i["about"] for i in group if i.get("about")), ""),
                     at_second=min(i["at_second"] for i in group))
        out.append(first)
    return out


def combine(answers: Sequence[Tuple[int, Dict[str, Any]]], frames: Sequence[bytes], seconds: float = 0.0
            ) -> Dict[str, Any]:
    """Each part's JSON (with the index of its first frame) -> one item list + shop hints. Pure: no AI, no I/O."""
    items: List[Dict[str, Any]] = []
    by_key: Dict[str, Dict[str, Any]] = {}
    shop: Dict[str, Any] = {"name": "", "phone": "", "area": "", "offers": [], "qa": []}
    per_frame = (min(seconds, MAX_SECONDS) / len(frames)) if seconds and frames else 1.0
    for start, raw in answers:
        data = raw if isinstance(raw, dict) else {}
        for entry in data.get("items") or []:
            if not isinstance(entry, dict):
                continue
            name = _clean(entry.get("name"), 60)
            brand = _clean(entry.get("brand"), 40)
            variant = _clean(entry.get("variant"), 30)
            condition = _clean(entry.get("condition"), 30)
            code = _clean(entry.get("code"), 20)
            about = _clean(entry.get("about"), 200)
            if brand and name.lower().startswith(brand.lower()):
                name = name[len(brand):].strip(" -") or name
            if code and _norm(code) in _norm(name):
                code_shown = ""  # the name already carries the code
            else:
                code_shown = code
            base = " ".join(x for x in (brand, name, code_shown) if x)
            full = " ".join(x for x in (base, variant) if x)[:80]
            key = _norm(" ".join(x for x in (base, variant) if x))
            if len(_norm(name)) < 2:
                continue
            price = _price_paise(entry.get("price"))
            try:
                frame = start + max(1, int(float(entry.get("frame") or 1))) - 1
            except (TypeError, ValueError):
                frame = start
            frame = min(max(frame, 0), len(frames) - 1) if frames else 0
            box = entry.get("box")
            found = by_key.get(key)
            if found is not None:  # the same product again (another part): fill what was missing, never overwrite
                if not found["price_paise"] and price:
                    found.update(price_paise=price, needs_price=False, price_from="video")
                if not found["about"] and about:
                    found["about"] = about
                if not found["condition"] and condition:
                    found["condition"] = condition
                    found["pack"] = " · ".join(x for x in (variant, condition) if x)[:30]
                if not found["photo_b64"] and frames and isinstance(box, (list, tuple)) and len(box) >= 4:
                    found["photo_b64"] = _crop(frames[frame], box)
                continue
            if len(items) >= MAX_ITEMS:
                continue
            photo = ""
            if frames and isinstance(box, (list, tuple)) and len(box) >= 4:
                photo = _crop(frames[frame], box)
            item = {"name": full, "brand": brand, "pack": " · ".join(x for x in (variant, condition) if x)[:30],
                    "variant": variant, "condition": condition, "mrp_paise": None, "price_paise": price or 0,
                    "needs_price": price is None, "price_from": "video" if price else "", "unit": "pcs",
                    "today_only": False, "menu_group": brand[:40], "food_type": "", "photo_b64": photo,
                    "at_second": round(frame * per_frame, 1), "code": code, "about": about,
                    "base": base[:80], "options": []}
            by_key[key] = item
            items.append(item)
        about = data.get("shop") if isinstance(data.get("shop"), dict) else {}
        for field, limit in (("name", 60), ("area", 80)):
            if not shop[field]:
                shop[field] = _clean(about.get(field), limit)
        if not shop["phone"]:
            shop["phone"] = _phone(about.get("phone"))
        for offer in about.get("offers") or []:
            text = _clean(offer, 50)
            if text and text.lower() not in (o.lower() for o in shop["offers"]) and len(shop["offers"]) < 6:
                shop["offers"].append(text)
        for pair in about.get("qa") or []:
            if not isinstance(pair, dict):
                continue
            question, answer = _clean(pair.get("question"), 200), _clean(pair.get("answer"), 300)
            if (len(question) >= 4 and answer and len(shop["qa"]) < 6
                    and _norm(question) not in (_norm(q["question"]) for q in shop["qa"])):
                shop["qa"].append({"question": question, "answer": answer})
    items = group_options(items)
    for item in items:
        item["ask_price"] = item["needs_price"]  # no price shown or said: kept as "ask the price" unless the owner types one
    return {"items": items, "read": bool(items), "shop": shop, "seconds": round(seconds, 1), "frames": len(frames)}


def read_video(image_service: Any, data: Video, mime: str,
               transcribe: Optional[Callable[[bytes], str]] = None) -> Dict[str, Any]:
    """Video -> {"items": [...], "shop": {...}, "read", "seconds", "frames", "hints"}. Haiku only; raises only
    ``video_turns.Busy``."""
    empty = combine([], [])
    empty["hints"] = []
    if not data or image_service is None or not getattr(image_service, "anthropic_api_key", ""):
        return empty
    frames, seconds, wav = video_frames(data, mime)
    if not frames:
        empty["hints"] = ["unreadable"]
        empty["seconds"] = round(seconds, 1)
        return empty
    said = ""
    if wav and transcribe is not None:
        try:
            said = re.sub(r"\s+", " ", str(transcribe(wav) or "")).strip()[:MAX_SAID_CHARS]
        except Exception as error:
            print(f"ASKODOX MENU VIDEO: sound status=failed error={type(error).__name__}", flush=True)
    parts = parts_of(frames)
    with ThreadPoolExecutor(max_workers=min(5, len(parts))) as pool:
        answers = list(pool.map(carry(lambda part: (part[0], _ask(image_service, part[1], said))), parts))
    out = combine([a for a in answers if a[1]], frames, seconds)
    out["hints"] = (["too_long"] if seconds > MAX_SECONDS else []) + ([] if out["read"] else ["no_items"])
    print(f"ASKODOX MENU VIDEO: seconds={seconds:.1f} frames={len(frames)} parts={len(parts)} said={bool(said)} "
          f"items={len(out['items'])} priced={sum(1 for i in out['items'] if i['price_paise'])}", flush=True)
    return out


def voice_transcriber(container: Any) -> Optional[Callable[[bytes], str]]:
    """The shop's own speech-to-text (Sarvam first, long audio in parts) as wav bytes -> text; None when absent."""
    service = getattr(container, "voice_assistant_service", None)
    if service is None or not hasattr(service, "transcribe"):
        return None

    def run(wav: bytes) -> str:
        result = service.transcribe(audio_bytes=wav, mime_type="audio/wav") or {}
        return str(result.get("transcript") or result.get("text") or "")

    return run


__all__ = ["read_video", "cut_clips", "combine", "group_options", "parts_of", "video_frames", "voice_transcriber", "VIDEO_MIMES", "MAX_RUPEES"]
