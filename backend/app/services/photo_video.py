"""PHOTO VIDEO (owner 2026-12-05, phone test: two photos + "ఈ వీడియో క్రియేట్ చేయగలుగుతారా?" became a shop search).

Photos sent in the chat + words that ask for a video -> a short 9:16 video made from the person's OWN photos:

* ONE writer call (Haiku first, the chat's ``write_text``) writes the scenes: which photo, who speaks (male / female),
  the line in the person's language, a camera move (in / out / left / right / shake).
* Each line gets a voice (``product_video.synthesize``: ElevenLabs, then Sarvam), the photo gets a slow camera move,
  the line is written on the frame, and every frame carries the "AI video" mark.
* No face animation, no lip-sync, no voice copying: still photos + moves + a stock voice.
* Photos are stored ONLY when the words ask for a video (``save_photo`` from the attachment route), 24 h, under an
  unguessable token; the video is made in the background when the answer goes out and kept 24 h too.
"""
from __future__ import annotations

import io
import json
import os
import re
import secrets
import tempfile
import threading
import time
from typing import Any, Callable

from app.services import video_turns
from app.services import volume
from app.services.shared_memory import one_at_a_time

KEEP_SECONDS = 24 * 3600
MAX_PHOTOS = 6
MAX_SCENES = 8
MAX_LINE = 160
W, H, FPS = 720, 1280, 25
MOVES = ("in", "out", "left", "right", "shake")
_TOKEN = re.compile(r"^[0-9a-f]{32}$")
PHOTO_MARK = re.compile(r"\[\[photo:([0-9a-f]{32})\]\]")

# Asking ASKODOX to MAKE a video / reel. Making is never a video search; a "video call" is not making a video.
VIDEO_CREATE = re.compile(
    r"\b(create|make|generate|animate|produce|render)\b[^.?!\n]{0,40}\b(videos?|reels?|shorts|clips?|animation)\b"
    r"|\b(videos?|reels?|clips?)\b[^.?!\n]{0,30}\b(create|make|generate|animate|banao|banado|banaiye|cheyyi|cheyi|tayaru)\w*"
    r"|(వీడియో|విడియో|రీల్)[^.?!\n]{0,40}(క్రియేట్|తయారు|జనరేట్|ఎడిట్|చేసి ?ఇవ్వ|చేసివ్వ|చేయగల|చెయ్యగల|చేయండి|చెయ్యండి|చేసిపెట్ట|మేక్)"
    r"|(క్రియేట్|తయారు|జనరేట్)[^.?!\n]{0,40}(వీడియో|విడియో|రీల్)"
    r"|(वीडियो|रील)[^.?!\n]{0,30}(बना|तैयार|क्रिएट|जनरेट)|(बना|तैयार|क्रिएट|जनरेट)[^.?!\n]{0,30}(वीडियो|रील)",
    re.IGNORECASE)
VIDEO_CALL = re.compile(r"\bvideo\s*calls?\b|వీడియో\s*కాల్|विडियो\s*कॉल|वीडियो\s*कॉल", re.IGNORECASE)

LINES = {
    "te": {"making": "సరే, మీ ఫోటోలతో వీడియో తయారు చేస్తున్నాను. ఒక నిమిషంలో రెడీ అవుతుంది — కింద నొక్కి చూడండి.",
           "watch": "▶ వీడియో చూడండి",
           "need_photos": "వీడియో తయారు చేస్తాను. ఏ ఫోటోలతో చేయాలో ఆ ఫోటోలు పెట్టి, ఏం జరగాలో ఒక్క మాటలో చెప్పండి.",
           "sign_in": "వీడియో తయారు చేయడానికి ముందు Sign in చేయండి (Profile → Sign in).",
           "credits": "AI Credits సరిపోవడం లేదు. కొంచెం recharge చేస్తే వీడియో తయారవుతుంది.",
           "failed": "ఈసారి వీడియో తయారు కాలేదు. ఫోటోలు మళ్లీ పెట్టి ఒకసారి చెప్పండి."},
    "hi": {"making": "ठीक है, आपकी फोटो से वीडियो बना रहा हूँ। एक मिनट में तैयार — नीचे दबाकर देखें।",
           "watch": "▶ वीडियो देखें",
           "need_photos": "वीडियो बना दूँगा। जिन फोटो से बनाना है वे लगाइए और एक लाइन में बताइए क्या होना चाहिए।",
           "sign_in": "वीडियो बनाने के लिए पहले Sign in करें (Profile → Sign in)।",
           "credits": "AI Credits कम हैं। थोड़ा recharge करें तो वीडियो बन जाएगा।",
           "failed": "इस बार वीडियो नहीं बन पाया। फोटो फिर से लगाकर एक बार बताइए।"},
    "en": {"making": "Okay, making a video from your photos. Ready in about a minute — tap below to watch.",
           "watch": "▶ Watch the video",
           "need_photos": "I can make the video. Attach the photos to use and say in one line what should happen.",
           "sign_in": "Please sign in first to make a video (Profile → Sign in).",
           "credits": "Not enough AI Credits. A small recharge and the video will be made.",
           "failed": "The video could not be made this time. Attach the photos again and ask once more."},
}
MARK = {"te": "ASKODOX · AI వీడియో", "hi": "ASKODOX · AI वीडियो", "en": "ASKODOX · AI video"}


def asks_to_make(text: str) -> bool:
    return bool(VIDEO_CREATE.search(text or "")) and not VIDEO_CALL.search(text or "")


def lang_of(user_words: str, locale: str) -> str:
    if re.search(r"[ఀ-౿]", user_words or ""):
        return "te"
    if re.search(r"[ऀ-ॿ]", user_words or ""):
        return "hi"
    loc = str(locale or "").lower()
    return "te" if loc.startswith("te") else "hi" if loc.startswith("hi") else "en"


# ---------- storage ----------

def folder(database_path: str) -> str:
    base = os.path.join(os.path.dirname(os.path.abspath(str(database_path or "."))), "photo_videos")
    os.makedirs(base, exist_ok=True)
    return base


def _purge(base: str) -> None:
    now = time.time()
    for name in os.listdir(base):
        full = os.path.join(base, name)
        try:
            if os.path.isfile(full) and now - os.path.getmtime(full) > KEEP_SECONDS:
                os.remove(full)
        except OSError:
            pass


def _fresh(path: str) -> bool:
    try:
        return time.time() - os.path.getmtime(path) <= KEEP_SECONDS
    except OSError:
        return False


def save_photo(database_path: str, data: bytes) -> str | None:
    """The person's photo as a JPEG (upright, <= 1600 px) for 24 h; None when it is not a picture."""
    try:
        from PIL import Image, ImageOps

        image = ImageOps.exif_transpose(Image.open(io.BytesIO(data))).convert("RGB")
        image.thumbnail((1600, 1600))
        out = io.BytesIO()
        image.save(out, format="JPEG", quality=85)
    except Exception:
        return None
    base = folder(database_path)
    _purge(base)
    token = secrets.token_hex(16)
    with open(os.path.join(base, f"photo_{token}.jpg"), "wb") as handle:
        handle.write(out.getvalue())
    return token


def load_photo(database_path: str, token: str) -> bytes | None:
    if not _TOKEN.match(str(token or "")):
        return None
    path = os.path.join(folder(database_path), f"photo_{token}.jpg")
    if not _fresh(path):
        return None
    try:
        with open(path, "rb") as handle:
            return handle.read()
    except OSError:
        return None


def photo_tokens(*texts: str) -> list[str]:
    """[[photo:...]] marks in the order they appear (the attachment order), first text first, max 6."""
    found: list[str] = []
    for text in texts:
        for token in PHOTO_MARK.findall(str(text or "")):
            if token not in found:
                found.append(token)
    return found[:MAX_PHOTOS]


def save_job(database_path: str, job: dict[str, Any]) -> str:
    token = secrets.token_hex(16)
    with open(os.path.join(folder(database_path), f"job_{token}.json"), "w", encoding="utf-8") as handle:
        json.dump({**job, "at": time.time()}, handle, ensure_ascii=False)
    return token


def load_job(database_path: str, token: str) -> dict[str, Any] | None:
    if not _TOKEN.match(str(token or "")):
        return None
    path = os.path.join(folder(database_path), f"job_{token}.json")
    if not _fresh(path):
        return None
    try:
        with open(path, encoding="utf-8") as handle:
            data = json.load(handle)
    except (OSError, ValueError):
        return None
    return data if isinstance(data, dict) else None


def video_url(base_url: str, token: str) -> str:
    base = str(base_url or "").rstrip("/")
    if base.startswith("http://") and "localhost" not in base and "127.0.0.1" not in base:
        base = "https://" + base[len("http://"):]
    return f"{base}/api/in-app/photo-video/{token}/video"


# ---------- the scenes ----------

_SCRIPT = """You write a SHORT video made ONLY from the person's own photos (no new pictures are drawn). The photos are
numbered 1..{n} in the order given. The person's words say what should happen in the video.
Return ONLY one JSON object, no markdown fence:
{{"scenes":[{{"photo":1,"speaker":"male|female","line":"what is said","move":"in|out|left|right|shake"}}]}}
Rules:
- 3 to 8 scenes; all lines together about 15-40 seconds when spoken.
- Every line in {language}, in the same script the person typed (English letters if they typed English letters).
- A scene shows the photo of whoever speaks or is spoken to. speaker = the gender of the person speaking (from the
  photo notes; unknown -> female).
- move "shake" for anger / shock / scolding, "in" for a close look, "out" for a reveal, "left" / "right" to pan.
- Playful teasing and comic scolding are fine. No slurs, no caste / religion / body jokes, no sexual words, no threats,
  no abuse words, no phone numbers or links. Each line at most 140 characters.
Person's words: {words}
Photo notes: {notes}"""


def _json(raw: Any) -> dict[str, Any] | None:
    text = str(raw or "")
    start, end = text.find("{"), text.rfind("}")
    if start < 0 or end <= start:
        return None
    try:
        data = json.loads(text[start:end + 1])
    except ValueError:
        return None
    return data if isinstance(data, dict) else None


_LINKISH = re.compile(r"https?://\S+|www\.\S+|\+?\d[\d\s-]{8,}\d")


def clean_scenes(data: dict[str, Any] | None, photos: int) -> list[dict[str, Any]]:
    scenes = []
    for row in (data or {}).get("scenes") or []:
        if not isinstance(row, dict):
            continue
        try:
            photo = int(row.get("photo"))
        except (TypeError, ValueError):
            continue
        line = _LINKISH.sub("", re.sub(r"\s+", " ", str(row.get("line") or ""))).strip()[:MAX_LINE]
        if not 1 <= photo <= photos or not line:
            continue
        speaker = str(row.get("speaker") or "").lower()
        move = str(row.get("move") or "").lower()
        scenes.append({"photo": photo, "line": line,
                       "speaker": speaker if speaker in ("male", "female") else "female",
                       "move": move if move in MOVES else "in"})
        if len(scenes) >= MAX_SCENES:
            break
    return scenes


def write_scenes(writer: Callable[..., str] | None, words: str, notes: str, lang: str, photos: int
                 ) -> list[dict[str, Any]]:
    if writer is None or photos <= 0:
        return []
    language = {"te": "Telugu", "hi": "Hindi"}.get(lang, "the person's own language")
    prompt = _SCRIPT.format(n=photos, language=language, words=str(words or "")[:800],
                            notes=PHOTO_MARK.sub("", str(notes or ""))[:3000] or "(none)")
    try:
        raw = writer(prompt, max_tokens=1400)
    except TypeError:
        raw = writer(prompt)
    except Exception:
        return []
    return clean_scenes(_json(raw), photos)


# ---------- the video ----------

def _ffmpeg() -> str:
    try:
        import imageio_ffmpeg

        return imageio_ffmpeg.get_ffmpeg_exe()
    except Exception:
        import shutil

        return shutil.which("ffmpeg") or "ffmpeg"


def _font(size: int, text: str):
    from app.services import diagram_file

    return diagram_file._font(size, text)


def _cover(photo: bytes) -> bytes:
    """The photo filling a 1080x1920 frame (centre crop), as JPEG."""
    from PIL import Image

    image = Image.open(io.BytesIO(photo)).convert("RGB")
    tw, th = 1080, 1920
    scale = max(tw / image.width, th / image.height)
    image = image.resize((max(tw, int(image.width * scale + 0.5)), max(th, int(image.height * scale + 0.5))))
    left, top = (image.width - tw) // 2, (image.height - th) // 2
    out = io.BytesIO()
    image.crop((left, top, left + tw, top + th)).save(out, format="JPEG", quality=90)
    return out.getvalue()


def _overlay(line: str, mark: str) -> bytes:
    """Transparent 720x1280 layer: the AI mark on top, the line in a band at the bottom."""
    from PIL import Image, ImageDraw

    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    small = _font(26, mark)
    tw = draw.textlength(mark, font=small)
    draw.rounded_rectangle([20, 24, 20 + tw + 32, 72], radius=22, fill=(15, 94, 99, 220))
    draw.text((36, 32), mark, font=small, fill=(255, 255, 255, 255))
    font = _font(40, line)
    lines, current = [], ""
    for word in line.split():
        trial = (current + " " + word).strip()
        if draw.textlength(trial, font=font) <= W - 80 or not current:
            current = trial
        else:
            lines.append(current)
            current = word
    if current:
        lines.append(current)
    lines = lines[:5]
    height = 40 + 56 * len(lines)
    top = H - height - 60
    draw.rounded_rectangle([20, top, W - 20, top + height], radius=24, fill=(43, 26, 11, 200))
    y = top + 20
    for text in lines:
        draw.text((40, y), text, font=font, fill=(255, 255, 255, 255))
        y += 56
    out = io.BytesIO()
    layer.save(out, format="PNG")
    return out.getvalue()


def _zoompan(move: str) -> str:
    centre = "x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)'"
    if move == "out":
        return f"zoompan=z='max(1.3-0.0012*on,1.0)':{centre}"
    if move == "left":
        return "zoompan=z='1.18':x='(iw-iw/zoom)*(1-min(on/200,1))':y='ih/2-(ih/zoom/2)'"
    if move == "right":
        return "zoompan=z='1.18':x='(iw-iw/zoom)*min(on/200,1)':y='ih/2-(ih/zoom/2)'"
    if move == "shake":
        return ("zoompan=z='1.14':x='iw/2-(iw/zoom/2)+sin(on*1.9)*16':y='ih/2-(ih/zoom/2)+cos(on*2.6)*11'")
    return f"zoompan=z='min(1.0+0.0012*on,1.3)':{centre}"


def _scene_clip(work: str, index: int, photo: bytes, scene: dict[str, Any], mark: str, audio: bytes | None) -> str | None:
    bg = os.path.join(work, f"bg{index}.jpg")
    top = os.path.join(work, f"top{index}.png")
    with open(bg, "wb") as handle:
        handle.write(_cover(photo))
    with open(top, "wb") as handle:
        handle.write(_overlay(scene["line"], mark))
    out = os.path.join(work, f"s{index}.mp4")
    wav = os.path.join(work, f"v{index}.wav")
    seconds = 0.0
    if audio:
        # The voice decoded once (+0.5 s pause) so the scene lasts exactly as long as its line.
        voice = os.path.join(work, f"v{index}.mp3")
        with open(voice, "wb") as handle:
            handle.write(audio)
        try:
            done = video_turns.run([_ffmpeg(), "-y", "-loglevel", "error", "-i", voice, "-af", "apad=pad_dur=0.5",
                                    "-ar", "44100", "-ac", "1", wav], timeout=60, quick=True).returncode == 0
            if done:
                import wave

                with wave.open(wav, "rb") as handle:
                    seconds = handle.getnframes() / float(handle.getframerate() or 44100)
        except Exception:
            seconds = 0.0
    if seconds <= 0.3:
        seconds = 2.5 + len(scene["line"]) / 14
        try:
            if video_turns.run([_ffmpeg(), "-y", "-loglevel", "error", "-f", "lavfi", "-t", f"{seconds:.2f}", "-i",
                                "anullsrc=r=44100:cl=mono", wav], timeout=60, quick=True).returncode != 0:
                return None
        except Exception:
            return None
    seconds = min(seconds, 20.0)
    args = [_ffmpeg(), "-y", "-loglevel", "error", "-loop", "1", "-framerate", str(FPS), "-i", bg, "-i", top,
            "-i", wav]
    graph = f"[0:v]{_zoompan(scene['move'])}:d=1:s={W}x{H}:fps={FPS}[b];[b][1:v]overlay=0:0,format=yuv420p[v]"
    args += ["-filter_complex", graph, "-map", "[v]", "-map", "2:a", "-t", f"{seconds:.2f}",
             "-c:v", "libx264", "-preset", "veryfast", "-crf", "26", "-r", str(FPS),
             "-c:a", "aac", "-ar", "44100", "-ac", "1", "-b:a", "96k", out]
    try:
        if video_turns.run(args, timeout=180).returncode != 0:
            return None
    except Exception:
        return None
    return out if os.path.exists(out) else None


def _voice(container: Any, line: str, speaker: str) -> bytes | None:
    try:
        from app.services.product_video import synthesize

        audio, _path = synthesize(container, line, speaker)
        return audio
    except Exception:
        return None


_LOCKS: dict[str, threading.Lock] = {}


def make_video(container: Any, database_path: str, token: str) -> bytes | None:
    """The MP4 for a job (made once, cached 24 h); None when it cannot be made. A tap while the background maker runs
    waits for the same file."""
    lock = _LOCKS.setdefault(token, threading.Lock())
    with lock, one_at_a_time("photo-video-" + token[:1]):  # also in another process of the server
        try:
            return _make(container, database_path, token)
        finally:
            if len(_LOCKS) > 200:
                _LOCKS.pop(next(iter(_LOCKS)), None)


def _make(container: Any, database_path: str, token: str) -> bytes | None:
    job = load_job(database_path, token)
    if job is None:
        return None
    cached = os.path.join(folder(database_path), f"video_{token}.mp4")
    if _fresh(cached):
        with open(cached, "rb") as handle:
            return handle.read()
    photos = [load_photo(database_path, t) for t in job.get("photos") or []]
    scenes = [s for s in job.get("scenes") or [] if isinstance(s, dict)]
    if not scenes or not any(photos):
        return None
    # A caller may give its own honest top label (Reel Machine: "<shop> · shop photos · AI voice").
    mark = str(job.get("mark") or "").strip()[:60] or MARK.get(str(job.get("lang") or "en"), MARK["en"])
    work = tempfile.mkdtemp(prefix="photovideo_")
    try:
        pieces = []
        for index, scene in enumerate(scenes):
            photo = photos[scene["photo"] - 1] if 0 < scene["photo"] <= len(photos) else None
            if photo is None:
                continue
            clip = _scene_clip(work, index, photo, scene, mark, _voice(container, scene["line"], scene["speaker"]))
            if clip:
                pieces.append(clip)
        if not pieces:
            return None
        listing = os.path.join(work, "list.txt")
        with open(listing, "w") as handle:
            handle.write("".join(f"file '{p}'\n" for p in pieces))
        out = os.path.join(work, "video.mp4")
        if video_turns.run([_ffmpeg(), "-y", "-loglevel", "error", "-f", "concat", "-safe", "0", "-i", listing,
                            "-c", "copy", "-movflags", "+faststart", out], timeout=120, quick=True).returncode != 0:
            return None
        with open(out, "rb") as handle:
            data = handle.read()
        volume.save_whole(cached, data)
        return data
    except Exception:
        return None
    finally:
        for name in os.listdir(work):
            try:
                os.remove(os.path.join(work, name))
            except OSError:
                pass
        try:
            os.rmdir(work)
        except OSError:
            pass


def make_soon(container: Any, database_path: str, token: str, on_done: Callable[[bool], None] | None = None) -> None:
    """Start making the video when the answer goes out, so the tap plays at once. on_done(False) = nothing came out
    (the caller gives the AI Credits use back)."""
    def run() -> None:
        made = False
        try:
            made = make_video(container, database_path, token) is not None
        except Exception:
            made = False
        print(f"ASKODOX PHOTO VIDEO: made={made}", flush=True)
        if on_done is not None:
            try:
                on_done(made)
            except Exception:
                pass

    threading.Thread(target=run, name="photo-video", daemon=True).start()
