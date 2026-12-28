"""The talking friend (owner 2026-12-12, docs/designs/askodox-buddy).

Three original animals (chick, calf, baby elephant) and "puppy" = Brownie, the owner's real dog (2026-12-17). The phone records the person; the server only changes the
pitch (ffmpeg) and sends the voice back with mouth levels. Fixed lines are said once by the ONE app voice
(``elevenlabs_tts.APP_VOICE``) and kept pitched on disk. A short video is built from two still frames and the voice.
Nothing the person says is kept: every file lives in a temp folder that is deleted at the end of the call.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import sqlite3
import subprocess
import tempfile
import threading
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional, Tuple

from app.services import video_turns

CHARACTERS = ("chick", "calf", "puppy", "elephant")
MODES = ("fun", "shop", "kids")
LANGS = ("te", "en", "hi")

# Pitch per animal per mode (1.0 = the person's own voice). Shop is calmer, kids a little lighter.
PITCH: Dict[str, Dict[str, float]] = {
    "chick": {"fun": 1.60, "shop": 1.30, "kids": 1.45},
    "calf": {"fun": 1.25, "shop": 1.12, "kids": 1.20},
    "puppy": {"fun": 1.40, "shop": 1.18, "kids": 1.30},
    "elephant": {"fun": 0.85, "shop": 0.92, "kids": 0.90},
}

# Default names, any of them can be renamed on the phone (original names, never a film character).
NAMES: Dict[str, Dict[str, str]] = {
    "chick": {"te": "టిట్టు", "en": "Tittu", "hi": "टिट्टू"},
    "calf": {"te": "గోలు", "en": "Golu", "hi": "गोलू"},
    "puppy": {"te": "బ్రౌనీ", "en": "Brownie", "hi": "ब्राउनी"},
    "elephant": {"te": "గజ్జు", "en": "Gajju", "hi": "गज्जू"},
}

# Fixed lines. None names the friend (a name the person typed never goes to the voice engine) and none asks for money.
LINES: Dict[str, Dict[str, str]] = {
    "hello": {"te": "హాయ్! నాతో మాట్లాడు. పాట పాడమను, పాడి వినిపిస్తాను!",
              "en": "Hi! Talk to me. Ask me for a song, and I will sing it!",
              "hi": "हाय! मुझसे बात करो। गाना माँगो, मैं गाकर सुनाऊँगी!"},
    "yum": {"te": "ఆహా, చాలా రుచిగా ఉంది!", "en": "Yum, that was tasty!", "hi": "वाह, बहुत स्वादिष्ट था!"},
    "full": {"te": "కడుపు నిండిపోయింది! కాసేపు ఆగి తింటాను.",
             "en": "My tummy is full! I will eat a little later.",
             "hi": "पेट भर गया! थोड़ी देर बाद खाऊँगा।"},
    "giggle1": {"te": "హీ హీ! గిలిగింతగా ఉంది!", "en": "Hee hee! That tickles!", "hi": "ही ही! गुदगुदी हो रही है!"},
    "giggle2": {"te": "హహహ! అయ్యో, ఆగు ఆగు!", "en": "Ha ha ha! Oh, wait wait!", "hi": "हा हा हा! अरे, रुको रुको!"},
    "giggle3": {"te": "హహహహ! నవ్వి నవ్వి కడుపు నొప్పి వచ్చింది!",
                "en": "Ha ha ha ha! I laughed so much my tummy hurts!",
                "hi": "हा हा हा हा! हँस हँस के पेट दुख गया!"},
    "enough": {"te": "చాలు చాలు! కొంచెం ఊపిరి తీసుకోనివ్వు.",
               "en": "Enough, enough! Let me catch my breath.",
               "hi": "बस बस! थोड़ा साँस लेने दो।"},
    "pat": {"te": "హాయిగా ఉంది! ఇంకా కొంచెం నిమురు.",
            "en": "That feels so nice! A little more, please.",
            "hi": "बहुत अच्छा लग रहा है! थोड़ा और सहलाओ।"},
    "tired": {"te": "ఈ రోజు చాలా మాట్లాడాను, గొంతు అలసిపోయింది! బిస్కెట్ పెట్టు, తల నిమురు. రేపు మళ్ళీ పాడతాను.",
              "en": "I talked so much today, my throat is tired! Feed me, stroke me. I will sing again tomorrow.",
              "hi": "आज मैंने बहुत बातें कीं, गला थक गया! बिस्कुट खिलाओ, सिर सहलाओ। कल फिर गाऊँगी।"},
    "morning": {"te": "శుభోదయం! ఈ రోజు నాకు ఏమైనా తినిపిస్తావా?",
                "en": "Good morning! Will you give me something to eat today?",
                "hi": "सुप्रभात! आज मुझे कुछ खिलाओगे?"},
    "rest": {"te": "చాలా సేపు ఆడాం! ఇప్పుడు కళ్ళకు కాస్త విశ్రాంతి ఇద్దాం.",
             "en": "We played a long time! Let us rest our eyes for a while.",
             "hi": "बहुत देर खेल लिया! अब आँखों को थोड़ा आराम देते हैं।"},
    "bye": {"te": "మళ్ళీ రా! బై బై!", "en": "Come back soon! Bye bye!", "hi": "फिर आना! बाय बाय!"},
}

MAX_AUDIO_BYTES = 600_000          # about 60 s of the phone's 64 kbps AAC; the voice is cut to 8 s anyway
MAX_SECONDS = 8.0
VIDEO_SECONDS = 15.0
LEVEL_MS = 60
MUSIC_SECONDS = 30.0
# "answer" costs money (listening + model + voice): a cap per person and one for the whole app ("answer_all").
DAILY = {"voice": 300, "video": 30, "answer": 60, "answer_all": 500, "answer_team": 400}

# Four voices at once on the whole machine, also with several processes (full audit 2026-12-28); a video takes one of the
# two places of `video_turns` (a reel for later never takes both).
_VOICE_PLACES = tuple(f"friend-voice-{n}" for n in range(4))
_LINE_LOCK = threading.Lock()
_ENGINE_REST: Dict[str, float] = {"until": 0.0}


class BuddyError(Exception):
    def __init__(self, status: int, code: str, message: str) -> None:
        super().__init__(message)
        self.status = status
        self.code = code
        self.message = message


def ffmpeg() -> str:
    import imageio_ffmpeg

    return imageio_ffmpeg.get_ffmpeg_exe()


def pitch_of(character: str, mode: str) -> float:
    return PITCH.get(character, PITCH["chick"]).get(mode, 1.3)


def lang_of(lang: str) -> str:
    code = (lang or "").strip().lower().split("-")[0].split("_")[0]
    return code if code in LANGS else "en"


def pitch_filter(pitch: float) -> str:
    """The phone records 16 kHz mono: bring it to 44.1 kHz FIRST, then change the pitch and keep the length."""
    tempo = 1.0 / pitch
    tempos: List[str] = []
    while tempo < 0.5:  # atempo takes 0.5 .. 2.0 per step
        tempos.append("atempo=0.5")
        tempo /= 0.5
    while tempo > 2.0:
        tempos.append("atempo=2.0")
        tempo /= 2.0
    tempos.append(f"atempo={tempo:.5f}")
    return ",".join(["aresample=44100", f"asetrate={int(round(44100 * pitch))}", "aresample=44100"] + tempos)


def is_m4a(data: bytes) -> bool:
    return len(data) > 12 and data[4:8] == b"ftyp"


def _run(args: List[str], timeout: float = 40.0, *, video: bool = False) -> subprocess.CompletedProcess:
    if not video:
        return video_turns.run(args, capture_output=True, timeout=timeout, quick=True)
    with video_turns.turn(wait=15):
        return video_turns.run(args, capture_output=True, timeout=timeout)


def levels_of(path: str) -> List[float]:
    """Mouth levels every 60 ms (0..1), from the made audio itself."""
    try:
        run = subprocess.run([ffmpeg(), "-hide_banner", "-loglevel", "error", "-i", path, "-ac", "1", "-ar", "8000",
                              "-f", "s16le", "-"], capture_output=True, timeout=30)
    except Exception:
        return []
    raw = run.stdout or b""
    import array

    samples = array.array("h")
    samples.frombytes(raw[: len(raw) - (len(raw) % 2)])
    step = 8000 * LEVEL_MS // 1000
    out: List[float] = []
    for start in range(0, len(samples), step):
        chunk = samples[start:start + step]
        if not chunk:
            break
        rms = (sum(v * v for v in chunk) / len(chunk)) ** 0.5
        out.append(rms)
    peak = max(out) if out else 0.0
    if peak <= 0:
        return [0.0 for _ in out]
    return [round(min(1.0, v / peak), 2) for v in out]


def seconds_of(path: str) -> float:
    try:
        run = subprocess.run([ffmpeg(), "-hide_banner", "-i", path], capture_output=True, text=True, timeout=30)
    except Exception:
        return 0.0
    found = re.search(r"Duration: (\d+):(\d+):(\d+(?:\.\d+)?)", run.stderr or "")
    if not found:
        return 0.0
    return int(found.group(1)) * 3600 + int(found.group(2)) * 60 + float(found.group(3))


def _is_silent(levels: List[float], raw_peak_ok: bool) -> bool:
    return not raw_peak_ok or sum(1 for v in levels if v > 0.25) < 3


def _raw_peak(path: str) -> bool:
    """True when the recording holds something louder than room noise (a click alone is not a voice)."""
    try:
        run = _run([ffmpeg(), "-hide_banner", "-i", path, "-af", "volumedetect", "-f", "null", "-"], timeout=20)
    except Exception:
        return False
    found = re.search(rb"mean_volume: (-?[\d.]+) dB", run.stderr or b"")
    return bool(found) and float(found.group(1)) > -55.0


def funny_voice(audio: bytes, character: str, mode: str) -> Dict[str, Any]:
    """The person's own words said back by the animal. Raises BuddyError; nothing is kept."""
    if character not in CHARACTERS or mode not in MODES:
        raise BuddyError(400, "BAD_CHOICE", "unknown friend or mode")
    if not audio or len(audio) > MAX_AUDIO_BYTES:
        raise BuddyError(413, "TOO_LONG", "the recording is too long")
    if not is_m4a(audio):
        raise BuddyError(415, "NOT_M4A", "the recording must be the phone's m4a")
    try:
        with video_turns.places(_VOICE_PLACES, 10):
            return _funny_voice(audio, character, mode)
    except video_turns.Busy as error:
        raise BuddyError(503, "BUSY", "busy, try again") from error


def _funny_voice(audio: bytes, character: str, mode: str) -> Dict[str, Any]:
    work = tempfile.mkdtemp(prefix="buddy_voice_")
    try:
        src = os.path.join(work, "in.m4a")
        out = os.path.join(work, "out.mp3")
        with open(src, "wb") as handle:
            handle.write(audio)
        run = _run([ffmpeg(), "-hide_banner", "-loglevel", "error", "-protocol_whitelist", "file", "-f", "mov",
                    "-i", src, "-t", str(MAX_SECONDS), "-vn", "-af", pitch_filter(pitch_of(character, mode)),
                    "-ac", "1", "-ar", "44100", "-c:a", "libmp3lame", "-b:a", "64k", out])
        if run.returncode != 0 or not os.path.isfile(out):
            raise BuddyError(422, "NO_VOICE", "could not read the recording")
        levels = levels_of(out)
        if _is_silent(levels, _raw_peak(src)):
            raise BuddyError(422, "NO_VOICE", "no voice heard")
        with open(out, "rb") as handle:
            made = handle.read()
        return {"audio": made, "levels": levels, "seconds": round(seconds_of(out), 2)}
    except subprocess.TimeoutExpired as error:
        raise BuddyError(503, "BUSY", "took too long") from error
    finally:
        shutil.rmtree(work, ignore_errors=True)


def line_text(line: str, lang: str) -> str:
    texts = LINES.get(line)
    if not texts:
        raise BuddyError(404, "NO_LINE", "unknown line")
    return texts[lang_of(lang)]


def _line_key(line: str, lang: str, character: str, mode: str, voice_id: str) -> str:
    return hashlib.sha256(f"{line}|{line_text(line, lang)}|{lang}|{character}|{mode}|{voice_id}|{pitch_of(character, mode)}".encode()).hexdigest()[:32]


def fixed_line(line: str, lang: str, character: str, mode: str, cache_dir: str, speak: Any) -> Dict[str, Any]:
    """A fixed line said by the app voice once, pitched for this animal, kept on disk for every phone.

    ``speak(text, locale)`` returns the ElevenLabs result dict. No engine = 503 (the phone shows the words only, never a
    second voice)."""
    if character not in CHARACTERS or mode not in MODES:
        raise BuddyError(400, "BAD_CHOICE", "unknown friend or mode")
    lang = lang_of(lang)
    text = line_text(line, lang)
    from app.services.elevenlabs_tts import APP_VOICE

    key = _line_key(line, lang, character, mode, APP_VOICE)
    os.makedirs(cache_dir, exist_ok=True)
    audio_path = os.path.join(cache_dir, key + ".mp3")
    meta_path = os.path.join(cache_dir, key + ".json")
    if os.path.isfile(audio_path) and os.path.isfile(meta_path):
        with open(audio_path, "rb") as handle, open(meta_path, encoding="utf-8") as meta:
            return {"audio": handle.read(), "levels": json.load(meta).get("levels", []), "text": text, "lang": lang}
    import time

    if time.monotonic() < _ENGINE_REST["until"]:
        raise BuddyError(503, "NO_VOICE_ENGINE", "voice is resting")
    result = speak(text, lang) or {}
    if not result.get("success") or not result.get("content"):
        if result.get("status_code") in (401, 402, 429) or result.get("status") == "ELEVENLABS_NOT_CONFIGURED":
            _ENGINE_REST["until"] = time.monotonic() + 300
        raise BuddyError(503, "NO_VOICE_ENGINE", "no voice engine")
    made, levels = pitched(result["content"], character, mode)
    with _LINE_LOCK:
        mine = f".{os.getpid()}.tmp"  # another process of the server may be writing the same line
        tmp_audio, tmp_meta = audio_path + mine, meta_path + mine
        with open(tmp_audio, "wb") as handle:
            handle.write(made)
        with open(tmp_meta, "w", encoding="utf-8") as meta:
            json.dump({"levels": levels, "line": line, "lang": lang}, meta)
        os.replace(tmp_audio, audio_path)
        os.replace(tmp_meta, meta_path)
    return {"audio": made, "levels": levels, "text": text, "lang": lang}


def over_music(voice: bytes, music_path: str, *, music: float = 0.35, at_least: float = 0.0) -> Dict[str, Any]:
    """Her voice over one of our own drum tracks (looped and faded out); at least ``at_least`` seconds. Raises BuddyError."""
    work = tempfile.mkdtemp(prefix="buddy_music_")
    try:
        said, out = os.path.join(work, "voice.mp3"), os.path.join(work, "out.mp3")
        with open(said, "wb") as handle:
            handle.write(voice)
        seconds = min(MUSIC_SECONDS, max(seconds_of(said) + 0.8, at_least))
        run = _run([ffmpeg(), "-hide_banner", "-loglevel", "error", "-i", said, "-stream_loop", "-1", "-i", music_path,
                    "-filter_complex",
                    f"[0:a]aresample=44100,aformat=channel_layouts=mono,volume=1.3,apad[v];"
                    f"[1:a]aresample=44100,aformat=channel_layouts=mono,volume={music:.2f}[m];"
                    f"[v][m]amix=inputs=2:duration=shortest:normalize=0,alimiter=limit=0.95,"
                    f"atrim=0:{seconds:.2f},afade=t=out:st={max(0.0, seconds - 0.7):.2f}:d=0.7[a]",
                    "-map", "[a]", "-t", f"{seconds:.2f}", "-c:a", "libmp3lame", "-b:a", "64k", out], timeout=20)
        if run.returncode != 0 or not os.path.isfile(out):
            raise BuddyError(503, "NO_ANSWER", "could not mix the music")
        with open(out, "rb") as handle:
            return {"audio": handle.read(), "levels": levels_of(out)}
    except subprocess.TimeoutExpired as error:
        raise BuddyError(503, "NO_ANSWER", "took too long") from error
    finally:
        shutil.rmtree(work, ignore_errors=True)


def pitched(mp3: bytes, character: str, mode: str) -> Tuple[bytes, List[float]]:
    """The app voice's mp3 in this animal's pitch, with the mouth levels."""
    work = tempfile.mkdtemp(prefix="buddy_line_")
    try:
        src = os.path.join(work, "in.mp3")
        out = os.path.join(work, "out.mp3")
        with open(src, "wb") as handle:
            handle.write(mp3)
        run = _run([ffmpeg(), "-hide_banner", "-loglevel", "error", "-protocol_whitelist", "file", "-f", "mp3",
                    "-i", src, "-af", pitch_filter(pitch_of(character, mode)), "-ac", "1", "-ar", "44100",
                    "-c:a", "libmp3lame", "-b:a", "64k", out])
        if run.returncode != 0 or not os.path.isfile(out):
            raise BuddyError(503, "NO_VOICE_ENGINE", "could not pitch the line")
        with open(out, "rb") as handle:
            return handle.read(), levels_of(out)
    except subprocess.TimeoutExpired as error:
        raise BuddyError(503, "NO_VOICE_ENGINE", "took too long") from error
    finally:
        shutil.rmtree(work, ignore_errors=True)


_LINK = re.compile(r"(https?://|www\.|\.com|\.in\b|@)", re.IGNORECASE)


def clean_name(name: str, character: str, lang: str) -> str:
    """The friend's name drawn on the video: no digits, links or bad words; falls back to the default name."""
    text = " ".join(str(name or "").split())
    text = re.sub(r"[0-9०-९౦-౯]", "", text)
    if not text or _LINK.search(text):
        return NAMES.get(character, NAMES["chick"])[lang_of(lang)]
    try:
        from app.services import talk_moderation

        text, _ = talk_moderation.hide_contacts(text)
        masked, hits = talk_moderation.mask_words(text)
        if hits:
            return NAMES.get(character, NAMES["chick"])[lang_of(lang)]
    except Exception:
        pass
    return text[:24].strip() or NAMES.get(character, NAMES["chick"])[lang_of(lang)]


def clean_band(text: str) -> str:
    band = " ".join(str(text or "").split())
    band = _LINK.sub("", band)
    return band[:40].strip()


# --- the video --------------------------------------------------------------------------------------------------

W, H = 540, 960
BG = (255, 246, 232)        # AskodoxLook.bg cream
TEAL = (15, 94, 99)         # AskodoxLook teal
SAFFRON = (255, 138, 61)
INK = (43, 26, 11)


def _picture(pictures_dir: str, character: str, pose: str):
    from PIL import Image

    return Image.open(os.path.join(pictures_dir, f"buddy-{character}-{pose}-v1.webp")).convert("RGBA")


def _stand(canvas, pictures_dir: str, character: str, pose: str, squash: float) -> None:
    picture = _picture(pictures_dir, character, pose)
    width = 470
    height = int(470 * squash)
    picture = picture.resize((int(width / max(squash, 0.01) ** 0.5), height))
    canvas.paste(picture, ((W - picture.width) // 2, 640 - picture.height), picture)


def _frame(pictures_dir: str, character: str, pose: str, squash: float, name: str, band: str):
    from PIL import Image, ImageDraw

    from app.services.diagram_file import _font

    canvas = Image.new("RGB", (W, H), BG)
    draw = ImageDraw.Draw(canvas)
    if pose:
        _stand(canvas, pictures_dir, character, pose, squash)
    title_font = _font(54, name)
    box = draw.textbbox((0, 0), name, font=title_font)
    draw.text(((W - (box[2] - box[0])) // 2, 70), name, fill=INK, font=title_font)
    if band:
        draw.rectangle([0, 740, W, 830], fill=TEAL)
        band_font = _font(36, band)
        box = draw.textbbox((0, 0), band, font=band_font)
        draw.text(((W - (box[2] - box[0])) // 2, 785 - (box[3] - box[1]) // 2 - 6), band, fill=(255, 255, 255),
                  font=band_font)
    mark_font = _font(26, "ASKODOX")
    box = draw.textbbox((0, 0), "ASKODOX", font=mark_font)
    draw.text((W - (box[2] - box[0]) - 24, H - 60), "ASKODOX", fill=SAFFRON, font=mark_font)
    return canvas


def runs(levels: List[float], seconds: float) -> List[Tuple[int, float]]:
    """(frame index, seconds) runs: 0 = mouth closed, 1 = open, 2 = wide; neighbours with the same frame join."""
    out: List[Tuple[int, float]] = []
    step = LEVEL_MS / 1000.0
    for level in levels:
        frame = 0 if level < 0.2 else (1 if level < 0.6 else 2)
        if out and out[-1][0] == frame:
            out[-1] = (frame, out[-1][1] + step)
        else:
            out.append((frame, step))
    total = sum(part for _, part in out)
    if seconds > total:
        out.append((0, seconds - total + 0.5))
    else:
        out.append((0, 0.5))
    return out


def make_video(audio: bytes, levels: List[float], seconds: float, character: str, name: str, band: str,
               pictures_dir: str) -> bytes:
    """MP4 540x960, H.264 yuv420p main + AAC, faststart. Built from 3 still frames, never frame by frame."""
    if character == "puppy":
        loop = brownie_loop(pictures_dir)
        if loop:
            return _brownie_video(audio, seconds, name, band, pictures_dir, loop)
    work = tempfile.mkdtemp(prefix="buddy_video_")
    try:
        frames = []
        for index, (pose, squash) in enumerate((("idle", 1.0), ("talk", 0.97), ("talk", 1.04))):
            path = os.path.join(work, f"f{index}.png")
            _frame(pictures_dir, character, pose, squash, name, band).save(path)
            frames.append(path)
        listing = os.path.join(work, "list.txt")
        parts = runs(levels, seconds)
        with open(listing, "w", encoding="utf-8") as handle:
            for frame, length in parts:
                handle.write(f"file '{frames[frame]}'\nduration {length:.3f}\n")
            handle.write(f"file '{frames[parts[-1][0]]}'\n")
        voice = os.path.join(work, "voice.mp3")
        with open(voice, "wb") as handle:
            handle.write(audio)
        out = os.path.join(work, "buddy.mp4")
        run = _run([ffmpeg(), "-hide_banner", "-loglevel", "error", "-protocol_whitelist", "file", "-f", "concat",
                    "-safe", "0", "-i", listing, "-protocol_whitelist", "file", "-f", "mp3", "-i", voice,
                    "-map", "0:v", "-map", "1:a", "-vf", "fps=25,format=yuv420p", "-c:v", "libx264",
                    "-profile:v", "main", "-preset", "veryfast", "-crf", "28", "-c:a", "aac", "-b:a", "96k",
                    "-t", str(min(VIDEO_SECONDS, seconds + 0.6)), "-movflags", "+faststart", out], timeout=60, video=True)
        if run.returncode != 0 or not os.path.isfile(out):
            raise BuddyError(503, "VIDEO_FAILED", "could not make the video")
        with open(out, "rb") as handle:
            return handle.read()
    except subprocess.TimeoutExpired as error:
        raise BuddyError(503, "BUSY", "took too long") from error
    finally:
        shutil.rmtree(work, ignore_errors=True)


def brownie_loop(pictures_dir: str) -> str:
    """Brownie's newest talking loop on disk ("" = none)."""
    for version in ("v2", "v1"):
        path = os.path.join(pictures_dir, f"pet-brownie-talk-{version}.mp4")
        if os.path.isfile(path):
            return path
    return ""


def _brownie_video(audio: bytes, seconds: float, name: str, band: str, pictures_dir: str, loop: str) -> bytes:
    """The real dog saying the person's words: his talking loop on the same 540x960 page, with the pitched voice."""
    work = tempfile.mkdtemp(prefix="buddy_video_")
    try:
        page, voice, out = (os.path.join(work, part) for part in ("page.png", "voice.mp3", "buddy.mp4"))
        _frame(pictures_dir, "puppy", "", 1.0, name, band).save(page)
        with open(voice, "wb") as handle:
            handle.write(audio)
        run = _run([ffmpeg(), "-hide_banner", "-loglevel", "error", "-loop", "1", "-framerate", "24", "-i", page,
                    "-stream_loop", "-1", "-i", loop, "-f", "mp3", "-i", voice, "-filter_complex",
                    "[1:v]scale=500:500,setsar=1[dog];[0:v][dog]overlay=20:190:shortest=0,fps=24,format=yuv420p[v]",
                    "-map", "[v]", "-map", "2:a", "-c:v", "libx264", "-profile:v", "main", "-preset", "veryfast",
                    "-crf", "27", "-c:a", "aac", "-b:a", "96k", "-t", f"{min(VIDEO_SECONDS, seconds + 0.2):.2f}",
                    "-movflags", "+faststart", out], timeout=60, video=True)
        if run.returncode != 0 or not os.path.isfile(out):
            raise BuddyError(503, "VIDEO_FAILED", "could not make the video")
        with open(out, "rb") as handle:
            return handle.read()
    except subprocess.TimeoutExpired as error:
        raise BuddyError(503, "BUSY", "took too long") from error
    finally:
        shutil.rmtree(work, ignore_errors=True)


# --- daily caps (kept in the database: a deploy or a second worker never resets them) ---------------------------

def _connect(path: str) -> sqlite3.Connection:
    conn = sqlite3.connect(path, timeout=10)
    conn.execute("CREATE TABLE IF NOT EXISTS buddy_uses (user_id TEXT NOT NULL, day TEXT NOT NULL, kind TEXT NOT NULL, "
                 "uses INTEGER NOT NULL, PRIMARY KEY (user_id, day, kind))")
    return conn


def india_day(now: Optional[datetime] = None) -> str:
    moment = (now or datetime.now(timezone.utc)) + timedelta(hours=5, minutes=30)
    return moment.date().isoformat()


def take_use(db_path: str, user: str, kind: str, now: Optional[datetime] = None) -> bool:
    """Counts one use of today (India day); False when today's cap is reached."""
    cap = DAILY[kind]
    day = india_day(now)
    with closing(_connect(db_path)) as conn:
        conn.execute("BEGIN IMMEDIATE")
        row = conn.execute("SELECT uses FROM buddy_uses WHERE user_id = ? AND day = ? AND kind = ?",
                           (user, day, kind)).fetchone()
        used = int(row[0]) if row else 0
        if used >= cap:
            conn.execute("ROLLBACK")
            return False
        conn.execute("INSERT INTO buddy_uses (user_id, day, kind, uses) VALUES (?, ?, ?, 1) "
                     "ON CONFLICT(user_id, day, kind) DO UPDATE SET uses = uses + 1", (user, day, kind))
        oldest = ((now or datetime.now(timezone.utc)) - timedelta(days=3)).date().isoformat()
        conn.execute("DELETE FROM buddy_uses WHERE day < ?", (oldest,))
        conn.execute("COMMIT")
    return True


def give_back(db_path: str, user: str, kind: str, now: Optional[datetime] = None) -> None:
    with closing(_connect(db_path)) as conn:
        conn.execute("UPDATE buddy_uses SET uses = MAX(uses - 1, 0) WHERE user_id = ? AND day = ? AND kind = ?",
                     (user, india_day(now), kind))
        conn.commit()
