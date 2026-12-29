"""Cash count from a VIDEO and from a LIVE camera (owner 2026-12-02: "one note at a time is slower than counting by hand
-- I counted in a video, read the whole video and tell me roughly how much").

Video: the clip is cut into still frames on the server (ffmpeg from imageio-ffmpeg, already a dependency), the frames
go to Claude Haiku in time order (several parts in parallel for a long clip, each part told which frame repeats the
end of the part before it), and the answer is an APPROXIMATE total with an honest range -- never an exact claim.
Gemini is not used (owner 2026-12-02: run reads on Haiku).

Live: one small camera frame -> which single note / coin is held in the box (or none). The phone counts a note when it
appears after an empty frame or a different value, like a counting machine.

Nothing is stored: the video and the frames are deleted as soon as they are read.
"""
from __future__ import annotations

import os
import re
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from typing import Any, Dict, List, Optional, Tuple

from app.services import video_turns
from app.services import cash_count
from app.services.ai_usage_meter import carry
from app.services.video_on_disk import Video, lying_at

MAX_SECONDS = 180          # a longer clip: count in parts (the app says so)
PART_FRAMES = 30           # frames per Haiku call
MAX_PARTS = 12
FRAME_WIDTH = 720
VIDEO_MIMES = ("video/mp4", "video/quicktime", "video/3gpp", "video/webm", "video/x-matroska")
_SUFFIX = {"video/mp4": ".mp4", "video/quicktime": ".mov", "video/3gpp": ".3gp", "video/webm": ".webm",
           "video/x-matroska": ".mkv"}

VIDEO_PROMPT = (
    "These pictures are frames, in time order, from ONE phone video of a person counting Indian rupee notes (and maybe "
    "coins) by hand: notes are flipped, passed or thumbed one by one, or fanned. Count every PHYSICAL note that passes "
    "exactly once -- the same note seen in several frames is still ONE note. Read its value from the number, colour "
    "and size (2000, 500, 200, 100, 50, 20, 10, 5). {part}Return ONLY JSON: {{\"notes\": [{{\"value\": number, "
    "\"count\": number}}], \"coins\": [{{\"value\": number, \"count\": number}}], \"unclear\": number, "
    "\"likely_value\": number, \"confidence\": \"high\" or \"medium\" or \"low\", \"stacked\": true or false, "
    "\"not_money\": true or false}}. unclear = notes you saw pass but could not read the value of; likely_value = the "
    "value those unclear notes most probably are (from colour / size), 0 if none. confidence = how sure the total is "
    "(low when notes moved too fast or were hidden). stacked = notes stayed in a bundle that could not be counted. "
    "not_money = no rupee money in the video. NEVER invent notes you did not see pass."
)
FIRST_PART = ""
NEXT_PART = ("This is part {n} of a longer video: the FIRST frame repeats the last frame of the part before, so a note "
             "already in view in the first frame was counted before -- count only notes that appear after it. ")

ONE_PROMPT = (
    "Live cash counter. Look at the MIDDLE of this phone camera frame. Is ONE Indian rupee note or coin held there, "
    "clearly in view? Return ONLY JSON: {\"value\": number, \"kind\": \"note\" or \"coin\" or \"\", \"clear\": true or "
    "false}. value = the note value (2000, 500, 200, 100, 50, 20, 10, 5) or coin value (20, 10, 5, 2, 1); 0 and kind "
    "\"\" when the middle is empty or shows no money. clear = false when the value cannot be read (blurred, half out). "
    "Never guess a value you cannot read."
)

_DURATION = re.compile(r"Duration:\s*(\d+):(\d+):(\d+(?:\.\d+)?)")


def _ffmpeg() -> str:
    import imageio_ffmpeg

    return imageio_ffmpeg.get_ffmpeg_exe()


def seconds_of(path: str) -> float:
    """The clip's length from ffmpeg's header line; 0 when unknown."""
    try:
        run = subprocess.run([_ffmpeg(), "-hide_banner", "-i", path], capture_output=True, text=True, timeout=30)
    except Exception:
        return 0.0
    found = _DURATION.search(run.stderr or "")
    if not found:
        return 0.0
    h, m, s = found.groups()
    return int(h) * 3600 + int(m) * 60 + float(s)


def frames_per_second(seconds: float) -> float:
    """Short clips are sampled densely (fast hands), long ones less so, within the part budget."""
    if seconds <= 0:
        return 4.0
    budget = PART_FRAMES * MAX_PARTS / seconds
    return max(1.0, min(6.0, budget))


def video_frames(data: Video, mime: str) -> Tuple[List[bytes], float]:
    """A video (its bytes, or a file on the disk) -> (JPEG frames in time order, seconds). Empty list when ffmpeg could not read
    it."""
    if not data:
        return [], 0.0
    with tempfile.TemporaryDirectory(prefix="cashv-") as work:
        src = lying_at(data, os.path.join(work, "in" + _SUFFIX.get(mime, ".mp4")))
        seconds = seconds_of(src)
        fps = frames_per_second(min(seconds, MAX_SECONDS) if seconds else 0)
        cmd = [_ffmpeg(), "-hide_banner", "-loglevel", "error", "-i", src, "-t", str(MAX_SECONDS),
               "-vf", f"fps={fps:.3f},scale={FRAME_WIDTH}:-2", "-q:v", "6",
               "-frames:v", str(PART_FRAMES * MAX_PARTS), os.path.join(work, "f_%04d.jpg")]
        try:
            video_turns.run(cmd, capture_output=True, timeout=120, check=False)
        except video_turns.Busy:  # nothing is wrong with the video: "try again", never "could not be read" (hands.py answers)
            raise
        except Exception:
            return [], seconds
        names = sorted(n for n in os.listdir(work) if n.startswith("f_") and n.endswith(".jpg"))
        out = []
        for name in names:
            with open(os.path.join(work, name), "rb") as handle:
                out.append(handle.read())
        return out, seconds


def parts_of(frames: List[bytes]) -> List[List[bytes]]:
    """Frames in parts of PART_FRAMES; every part after the first starts with the previous part's last frame."""
    parts: List[List[bytes]] = []
    start = 0
    while start < len(frames) and len(parts) < MAX_PARTS:
        begin = start - 1 if parts else start
        end = begin + PART_FRAMES
        parts.append(frames[begin:end])
        start = end
    return [p for p in parts if p]


def _int(value: Any) -> int:
    try:
        number = int(float(str(value).replace(",", "").strip()))
    except (TypeError, ValueError):
        return 0
    return number if number > 0 else 0


_SLACK = {"high": 0.03, "medium": 0.08, "low": 0.15}


def combine(answers: List[Dict[str, Any]], seconds: float = 0.0, frames: int = 0) -> Dict[str, Any]:
    """Each part's JSON -> one approximate count with a range. ``read`` False = nothing countable came back."""
    notes: Dict[int, int] = {}
    coins: Dict[int, int] = {}
    unclear, likely, worst = 0, 0, "high"
    stacked = False
    not_money = bool(answers)
    order = ("high", "medium", "low")
    likely_votes: Dict[int, int] = {}
    for raw in answers:
        data = raw if isinstance(raw, dict) else {}
        part = cash_count.clean(data)
        for line in part["lines"]:
            bucket = notes if line["kind"] == "note" else coins
            bucket[line["value"]] = min(cash_count.MAX_PIECES_PER_VALUE * 5, bucket.get(line["value"], 0) + line["count"])
        unclear += part["unclear"]
        value = _int(data.get("likely_value"))
        if value in cash_count.NOTE_VALUES and part["unclear"]:
            likely_votes[value] = likely_votes.get(value, 0) + part["unclear"]
        conf = str(data.get("confidence") or "medium").lower()
        conf = conf if conf in order else "medium"
        if order.index(conf) > order.index(worst):
            worst = conf
        stacked = stacked or data.get("stacked") is True
        not_money = not_money and data.get("not_money") is True and not part["lines"]
    if likely_votes:
        likely = max(likely_votes, key=lambda v: (likely_votes[v], v))
    elif notes:
        likely = max(notes, key=lambda v: (notes[v], v))
    lines: List[Dict[str, Any]] = []
    for kind, counts in (("note", notes), ("coin", coins)):
        for value in sorted(counts, reverse=True):
            lines.append({"kind": kind, "value": value, "count": counts[value], "amount_paise": value * counts[value] * 100})
    total = sum(line["amount_paise"] for line in lines)
    slack = int(total * _SLACK[worst])
    step = (likely or 100) * 100
    low = max(0, (total - slack) // step * step)
    high = -(-(total + slack + unclear * (likely or 0) * 100) // step) * step
    hints = []
    if not_money and not lines:
        hints.append("not_money")
    if stacked:
        hints.append("stacked")
    if unclear:
        hints.append("unclear")
    return {"read": bool(lines), "approx": True, "lines": lines, "pieces": sum(line["count"] for line in lines),
            "total_paise": total, "low_paise": low, "high_paise": max(high, total), "unclear": unclear,
            "likely_value": likely if unclear else 0, "confidence": worst, "hints": hints,
            "seconds": round(seconds, 1), "frames": frames}


def _ask(image_service: Any, part: List[bytes], index: int) -> Dict[str, Any]:
    prompt = VIDEO_PROMPT.format(part=FIRST_PART if index == 0 else NEXT_PART.format(n=index + 1))
    try:
        out = image_service._analyze_claude_many(prompt, [(frame, "image/jpeg") for frame in part])
        return out if isinstance(out, dict) else {}
    except Exception as error:
        print(f"ASKODOX CASH VIDEO: part={index + 1} status=failed error={type(error).__name__}", flush=True)
        return {}


def count_video(image_service: Any, data: Video, mime: str) -> Dict[str, Any]:
    """Video -> approximate count. Haiku only; raises only ``video_turns.Busy``."""
    if not data or image_service is None or not getattr(image_service, "anthropic_api_key", ""):
        return combine([])
    frames, seconds = video_frames(data, mime)
    if not frames:
        out = combine([], seconds)
        out["hints"] = ["unreadable"]
        return out
    parts = parts_of(frames)
    with ThreadPoolExecutor(max_workers=min(4, len(parts))) as pool:
        answers = list(pool.map(carry(lambda pair: _ask(image_service, pair[1], pair[0])), enumerate(parts)))
    answers = [a for a in answers if a]
    out = combine(answers, seconds, len(frames))
    if seconds > MAX_SECONDS:
        out["hints"].append("too_long")
    print(f"ASKODOX CASH VIDEO: seconds={seconds:.1f} frames={len(frames)} parts={len(parts)} "
          f"read={out['read']} pieces={out['pieces']} confidence={out['confidence']}", flush=True)
    return out


def read_one(image_service: Any, data: bytes, mime: str) -> Dict[str, Any]:
    """One live frame -> {value, kind, clear}; value 0 = nothing held. Never raises."""
    empty = {"value": 0, "kind": "", "clear": False}
    if not data or image_service is None or not getattr(image_service, "anthropic_api_key", ""):
        return empty
    try:
        raw = image_service._analyze_claude(ONE_PROMPT, data, mime)
    except Exception as error:
        print(f"ASKODOX CASH LIVE: status=failed error={type(error).__name__}", flush=True)
        return empty
    raw = raw if isinstance(raw, dict) else {}
    kind = str(raw.get("kind") or "").lower()
    value = _int(raw.get("value"))
    allowed: Optional[Tuple[int, ...]] = {"note": cash_count.NOTE_VALUES, "coin": cash_count.COIN_VALUES}.get(kind)
    if not allowed or value not in allowed:
        return empty
    return {"value": value, "kind": kind, "clear": raw.get("clear") is not False}


def video_study_frames(data: bytes, mime: str, count: int = 16) -> List[bytes]:
    """A few frames spread over a chat video, for reading it with Haiku when the video model gives nothing."""
    frames, _seconds = video_frames(data, mime)
    if len(frames) <= count:
        return frames
    step = len(frames) / count
    return [frames[int(i * step)] for i in range(count)]
