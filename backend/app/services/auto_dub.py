"""AUTO DUB -- a creator who is shy (or short of time) films, and ASKODOX writes what they would say and says it in a
voice close to their own (owner 2026-12-04: "new creators will come").

Steps (one route each, see ``routes/auto_dub.py``):
1. VOICE (once): the person records a few seconds and ticks consent -> ElevenLabs Instant Voice Clone, kept as one row
   per person (``auto_dub_voices``); deleting it removes the row AND the clone at ElevenLabs; deleted with the account.
2. DRAFT: the video is cut into frames (same ffmpeg as the cash count), Claude Haiku reads them in time order and writes
   short spoken lines with the second each one starts -- only what is visible; a price / product that is not on screen
   stays a ``[..]`` blank the person fills. Free to the person (small cost, rate limited).
3. MAKE: lines are spoken one by one with the cloned voice (Flash class model), each placed at its second (a line that
   is longer than its slot is sped up to 1.25x, never cut), mixed over the video (original sound kept low) -> one MP4,
   kept 24 hours. The charge (AI Credits feature ``auto_dub``, paise PER VIDEO MINUTE, rate set by staff) is taken
   when the person taps Dub and given back when nothing came out. The cost is NEVER shown before the tap
   (owner: it makes people leave); it shows in the credits history only.

No lip-sync. The result carries the label "AI గొంతు" in the app. Nothing of the video is kept after 24 hours.
"""
from __future__ import annotations

import json
import math
import os
import re
import secrets
import sqlite3
import subprocess
import tempfile
import time
from contextlib import closing
from typing import Any, Callable, Dict, List, Optional

import httpx

from app.services import video_turns
from app.services import cash_video
from app.services.video_on_disk import Video, copy_to

MAX_SECONDS = 180
MAX_LINES = 24
MAX_LINE_CHARS = 220
SAMPLE_FRAMES = 24
KEEP_SECONDS = 24 * 3600
MAX_SPEEDUP = 1.25
ORIGINAL_VOLUME = 0.2
CLONE_URL = "https://api.elevenlabs.io/v1/voices/add"
CLONE_DELETE_URL = "https://api.elevenlabs.io/v1/voices/{voice_id}"
DUB_MODEL = os.environ.get("ELEVENLABS_DUB_MODEL", "").strip()  # blank = the app's reply model

DRAFT_PROMPT = (
    "These pictures are frames, in time order, from ONE short video a creator filmed WITHOUT speaking (they will not "
    "appear to talk). Frame times in seconds: {times}. Write what the creator would SAY about it in the first "
    "person, like a friendly local creator talking to followers, in {language}, simple spoken words. Rules: only what "
    "is visible -- never invent a price, a brand, a claim or a result; where a product name or price is needed but not "
    "visible, write a blank like [ప్రోడక్ట్] or [ధర]. Short lines, each fits its slot (about 10 characters per second "
    "until the next line starts). The video is {seconds} seconds long. Return ONLY JSON: {{\"lines\": [{{\"start\": "
    "seconds_number, \"text\": \"...\"}}], \"title\": \"short title\"}}. Maximum {max_lines} lines."
)

_BLANK = re.compile(r"\[[^\[\]]{0,40}\]")


def blanks_in(text: str) -> bool:
    """A ``[..]`` blank the person has not filled: such a line is not spoken."""
    return bool(_BLANK.search(str(text or "")))


def clean_lines(raw: Any, seconds: float) -> List[Dict[str, Any]]:
    """Model / app lines -> sorted, bounded lines [{start, text}]; never raises."""
    out: List[Dict[str, Any]] = []
    for item in raw if isinstance(raw, list) else []:
        if not isinstance(item, dict):
            continue
        text = " ".join(str(item.get("text") or "").split())[:MAX_LINE_CHARS]
        try:
            start = float(item.get("start") or 0)
        except (TypeError, ValueError):
            continue
        if not text or start < 0 or (seconds and start > seconds):
            continue
        out.append({"start": round(start, 1), "text": text})
    out.sort(key=lambda line: line["start"])
    return out[:MAX_LINES]


def minutes_of(seconds: float) -> int:
    """Whole video minutes charged (a started minute counts); at least 1."""
    return max(1, int(math.ceil(max(0.0, seconds) / 60.0)))


def _frame_times(count: int, seconds: float) -> List[float]:
    return [round(i * seconds / max(1, count), 1) for i in range(count)]


def draft(image_service: Any, data: Video, mime: str, language: str = "Telugu") -> Dict[str, Any]:
    """Video -> {ok, seconds, title, lines}. Haiku only; ``ok`` False = nothing could be written. Raises only
    ``video_turns.Busy``."""
    fail = {"ok": False, "seconds": 0.0, "title": "", "lines": []}
    if not data or image_service is None or not getattr(image_service, "anthropic_api_key", ""):
        return fail
    frames, seconds = cash_video.video_frames(data, mime)
    if not frames:
        return {**fail, "hint": "unreadable"}
    if seconds > MAX_SECONDS:
        return {**fail, "seconds": round(seconds, 1), "hint": "too_long"}
    if len(frames) > SAMPLE_FRAMES:
        step = len(frames) / SAMPLE_FRAMES
        frames = [frames[int(i * step)] for i in range(SAMPLE_FRAMES)]
    seconds = seconds or float(len(frames))
    times = ", ".join(f"{i + 1}={t}" for i, t in enumerate(_frame_times(len(frames), seconds)))
    prompt = DRAFT_PROMPT.format(times=times, language=language, seconds=round(seconds), max_lines=MAX_LINES)
    try:
        raw = image_service._analyze_claude_many(prompt, [(frame, "image/jpeg") for frame in frames])
    except Exception as error:
        print(f"ASKODOX AUTO DUB: draft status=failed error={type(error).__name__}", flush=True)
        return fail
    raw = raw if isinstance(raw, dict) else {}
    lines = clean_lines(raw.get("lines"), seconds)
    print(f"ASKODOX AUTO DUB: draft seconds={seconds:.1f} frames={len(frames)} lines={len(lines)}", flush=True)
    return {"ok": bool(lines), "seconds": round(seconds, 1), "title": str(raw.get("title") or "")[:80], "lines": lines}


def _ffmpeg() -> str:
    return cash_video._ffmpeg()


def has_audio(path: str) -> bool:
    try:
        run = subprocess.run([_ffmpeg(), "-hide_banner", "-i", path], capture_output=True, text=True, timeout=30)
    except Exception:
        return False
    return "Audio:" in (run.stderr or "")


def slot_seconds(lines: List[Dict[str, Any]], index: int, total: float) -> float:
    """How long line ``index`` may speak: until the next line starts (the last: until the video ends)."""
    end = lines[index + 1]["start"] if index + 1 < len(lines) else total
    return max(0.5, end - lines[index]["start"])


def speedup_for(spoken: float, slot: float) -> float:
    """1.0 when the line fits its slot, else the tempo that makes it fit, at most MAX_SPEEDUP (never cut)."""
    if spoken <= 0 or spoken <= slot:
        return 1.0
    return round(min(MAX_SPEEDUP, spoken / slot), 3)


def mix_command(video: str, clips: List[Dict[str, Any]], out: str, with_original: bool) -> List[str]:
    """ffmpeg arguments: each clip delayed to its second (and sped up when needed), mixed over the video."""
    cmd = [_ffmpeg(), "-hide_banner", "-loglevel", "error", "-y", "-i", video]
    for clip in clips:
        cmd += ["-i", clip["path"]]
    parts, labels = [], []
    for i, clip in enumerate(clips, start=1):
        delay = int(round(clip["start"] * 1000))
        tempo = f"atempo={clip['tempo']}," if clip["tempo"] > 1.0 else ""
        parts.append(f"[{i}:a]{tempo}adelay={delay}|{delay}[v{i}]")
        labels.append(f"[v{i}]")
    if with_original:
        parts.append(f"[0:a]volume={ORIGINAL_VOLUME}[orig]")
        labels.insert(0, "[orig]")
    parts.append(f"{''.join(labels)}amix=inputs={len(labels)}:duration=first:normalize=0[aout]")
    return cmd + ["-filter_complex", ";".join(parts), "-map", "0:v:0", "-map", "[aout]", "-c:v", "copy",
                  "-c:a", "aac", "-b:a", "128k", "-shortest", out]


class AutoDub:
    """Voices (one per person) + finished videos (24 h). ``tts`` = an ElevenLabsTTS; ``client`` for tests."""

    def __init__(self, db_path: str, *, work_dir: Optional[str] = None, client: Optional[httpx.Client] = None,
                 key: Optional[Callable[[], str]] = None) -> None:
        self.db_path = db_path
        self.work_dir = work_dir or os.path.join(tempfile.gettempdir(), "askodox_autodub")
        os.makedirs(self.work_dir, exist_ok=True)
        self._client = client
        self._key = key
        with closing(self._connect()) as conn:
            conn.execute("CREATE TABLE IF NOT EXISTS auto_dub_voices (user_id TEXT PRIMARY KEY, voice_id TEXT NOT NULL,"
                         " consent_at INTEGER NOT NULL)")
            conn.commit()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=10)
        conn.row_factory = sqlite3.Row
        return conn

    def api_key(self) -> str:
        if self._key is not None:
            return self._key()
        from app.services.elevenlabs_tts import api_key

        return api_key()

    # ---- voice ----
    def voice_of(self, user_id: str) -> str:
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT voice_id FROM auto_dub_voices WHERE user_id = ?", (user_id,)).fetchone()
        return str(row["voice_id"]) if row else ""

    def clone(self, user_id: str, audio: bytes, mime: str, consent: bool) -> Dict[str, Any]:
        """Instant Voice Clone from the person's OWN recording. Needs consent; replaces an older clone."""
        if consent is not True:
            return {"ok": False, "code": "consent_needed"}
        key = self.api_key()
        if not key:
            return {"ok": False, "code": "not_configured"}
        if len(audio) < 20_000:
            return {"ok": False, "code": "too_short"}
        client = self._client or httpx.Client()
        try:
            response = client.post(CLONE_URL, headers={"xi-api-key": key},
                                   data={"name": f"askodox-{secrets.token_hex(4)}", "remove_background_noise": "true"},
                                   files={"files": ("voice" + (".mp3" if "mpeg" in mime else ".m4a"), audio, mime)},
                                   timeout=60)
        except Exception as error:
            return {"ok": False, "code": "error", "error_type": type(error).__name__}
        finally:
            if self._client is None:
                client.close()
        status = int(getattr(response, "status_code", 0) or 0)
        if status != 200:
            return {"ok": False, "code": "quota" if status in (402, 429) else "refused", "status_code": status}
        try:
            voice_id = str(response.json().get("voice_id") or "")
        except Exception:
            voice_id = ""
        if not voice_id:
            return {"ok": False, "code": "refused"}
        old = self.voice_of(user_id)
        with closing(self._connect()) as conn:
            conn.execute("INSERT OR REPLACE INTO auto_dub_voices(user_id, voice_id, consent_at) VALUES (?,?,?)",
                         (user_id, voice_id, int(time.time())))
            conn.commit()
        if old and old != voice_id:
            self._delete_remote(old)
        return {"ok": True}

    def _delete_remote(self, voice_id: str) -> None:
        key = self.api_key()
        if not key or not voice_id:
            return
        client = self._client or httpx.Client()
        try:
            client.delete(CLONE_DELETE_URL.format(voice_id=voice_id), headers={"xi-api-key": key}, timeout=20)
        except Exception:
            pass
        finally:
            if self._client is None:
                client.close()

    def delete_voice(self, user_id: str) -> bool:
        """The person's clone is removed here AND at ElevenLabs (also called when the account is deleted)."""
        voice_id = self.voice_of(user_id)
        with closing(self._connect()) as conn:
            conn.execute("DELETE FROM auto_dub_voices WHERE user_id = ?", (user_id,))
            conn.commit()
        if voice_id:
            self._delete_remote(voice_id)
        return bool(voice_id)

    # ---- jobs (a video waiting / a finished one), kept 24 h ----
    def _path(self, job: str, ext: str) -> str:
        return os.path.join(self.work_dir, f"{job}.{ext}")

    def new_job(self, user_id: str, video: Video, seconds: float) -> str:
        self.purge()
        job = secrets.token_urlsafe(18)
        copy_to(video, self._path(job, "src"))
        with open(self._path(job, "json"), "w") as handle:
            json.dump({"user": user_id, "seconds": seconds, "at": int(time.time())}, handle)
        return job

    def job(self, job: str, user_id: str) -> Optional[Dict[str, Any]]:
        if not re.fullmatch(r"[A-Za-z0-9_-]{20,40}", job or ""):
            return None
        try:
            with open(self._path(job, "json")) as handle:
                meta = json.load(handle)
        except Exception:
            return None
        if meta.get("user") != user_id or time.time() - int(meta.get("at", 0)) > KEEP_SECONDS:
            return None
        return meta

    def result_path(self, job: str, user_id: str) -> str:
        if not self.job(job, user_id):
            return ""
        path = self._path(job, "mp4")
        return path if os.path.exists(path) else ""

    def purge(self) -> None:
        now = time.time()
        for name in os.listdir(self.work_dir):
            path = os.path.join(self.work_dir, name)
            try:
                if now - os.path.getmtime(path) > KEEP_SECONDS:
                    os.remove(path)
            except OSError:
                pass

    def delete_user_jobs(self, user_id: str) -> None:
        for name in os.listdir(self.work_dir):
            if not name.endswith(".json"):
                continue
            try:
                with open(os.path.join(self.work_dir, name)) as handle:
                    owner = json.load(handle).get("user")
            except Exception:
                continue
            if owner == user_id:
                for ext in ("src", "json", "mp4"):
                    try:
                        os.remove(os.path.join(self.work_dir, name[:-5] + "." + ext))
                    except OSError:
                        pass

    # ---- make ----
    def make(self, job: str, user_id: str, lines: List[Dict[str, Any]], tts: Any) -> Dict[str, Any]:
        """Speak each line in the person's cloned voice and mix it over their video. Never raises.
        Returns {ok, code, spoken, skipped}; ``ok`` False = nothing was made (the caller gives the charge back)."""
        meta = self.job(job, user_id)
        if not meta:
            return {"ok": False, "code": "no_job"}
        voice_id = self.voice_of(user_id)
        if not voice_id:
            return {"ok": False, "code": "no_voice"}
        seconds = float(meta.get("seconds") or 0)
        lines = clean_lines(lines, seconds)
        spoken_lines = [line for line in lines if not blanks_in(line["text"])]
        if not spoken_lines:
            return {"ok": False, "code": "no_lines"}
        clips: List[Dict[str, Any]] = []
        with tempfile.TemporaryDirectory(prefix="dub-") as work:
            for index, line in enumerate(spoken_lines):
                result = tts.synthesize(line["text"], locale="te", timeout_seconds=40, voice_id_override=voice_id)
                if not result.get("success"):
                    print(f"ASKODOX AUTO DUB: line={index} status={result.get('status')}", flush=True)
                    if result.get("status") in ("ELEVENLABS_QUOTA_EXHAUSTED", "ELEVENLABS_AUTH_FAILED"):
                        return {"ok": False, "code": "voice_unavailable"}
                    continue
                path = os.path.join(work, f"l{index}.mp3")
                with open(path, "wb") as handle:
                    handle.write(result["content"])
                length = cash_video.seconds_of(path)
                slot = slot_seconds(spoken_lines, index, seconds or 3600)
                clips.append({"path": path, "start": line["start"], "tempo": speedup_for(length, slot)})
            if not clips:
                return {"ok": False, "code": "voice_unavailable"}
            src = self._path(job, "src")
            out = self._path(job, "mp4")
            cmd = mix_command(src, clips, out, has_audio(src))
            try:
                run = video_turns.run(cmd, capture_output=True, timeout=240, check=False)
            except Exception:
                return {"ok": False, "code": "mix_failed"}
            if run.returncode != 0 or not os.path.exists(out):
                print(f"ASKODOX AUTO DUB: mix status=failed rc={run.returncode}", flush=True)
                return {"ok": False, "code": "mix_failed"}
        print(f"ASKODOX AUTO DUB: made seconds={seconds:.1f} clips={len(clips)} of={len(lines)}", flush=True)
        return {"ok": True, "spoken": len(clips), "skipped": len(lines) - len(clips)}
