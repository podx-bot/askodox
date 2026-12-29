"""Camera Study (owner 2026-11-30): ASKODOX watches how a shop REALLY works -- a few short recordings -- and proposes
the shop's setup; the owner says OK and it is ready.

The owner's rules:

* never without the OWNER's OK: a study asked for by ASKODOX staff waits until the owner (signed in with his own
  number) says yes in the app; the owner can also start one himself;
* four ways to record: our staff's phone (Staff Workspace), a spare phone with the study's 6-digit code (no sign-in),
  the owner's own phone, or old CCTV clips copied from the DVR / pendrive -- all upload the same way;
* the video itself is NEVER kept: a few still frames are read and the file is deleted at once; only the notes stay;
* no face recognition and no person named or described by looks -- people are "worker 1", "the cashier" ...;
* what the picture cannot tell (prices, names, timings that are not on screen) is ASKED: 4-5 short questions;
* the setup is a PROPOSAL: nothing is changed until the owner taps OK, and then each part opens its setup page.
"""
from __future__ import annotations

import json
import os
import secrets
import sqlite3
import tempfile
import uuid
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Sequence, Tuple

from app.services import video_turns
from app.services.pos_store import PosError

MAX_CLIPS = 8
MAX_FRAMES = 10
MAX_BYTES = 120 * 1024 * 1024
CODE_DAYS = 3
STATUSES = ("waiting_owner", "open", "proposed", "applied", "declined")

# What each part of a proposal sets up -> the page where the owner finishes it (":id" = the shop).
SETUP_ROUTES = {
    "items": "/desk/{id}/menu", "recipes": "/pos/{id}/yield", "staff": "/biz/{id}/staff/today",
    "tables": "/desk/{id}/settings", "bookings": "/biz/{id}/bookings", "jobs": "/biz/{id}/jobs",
    "members": "/biz/{id}/members", "dues": "/pos/{id}/dues", "stock": "/pos/{id}/stock-setup",
    "bill": "/me/business/{id}/bill", "attendance": "/biz/{id}/staff/today", "payment_sound": "/payment-voice?shop={id}",
}

CLIP_PROMPT = (
    "You see still frames (in time order) from a short recording inside a small Indian business. Describe ONLY what "
    "is visible. NEVER identify, name or describe any person by face, body or looks: call people 'worker 1', "
    "'worker 2', 'customer', 'the cashier' by what they DO. Do not guess prices or names that are not written. "
    "Return JSON only: {\"kind_of_place\":string, \"items_seen\":[string], \"work_steps\":[string, in order], "
    "\"roles_seen\":[string], \"counts\":{\"workers\":int|null,\"customers\":int|null,\"tables\":int|null}, "
    "\"tools_seen\":[string], \"money_moments\":[string], \"cannot_tell\":[string]}"
)

PROPOSAL_PROMPT = (
    "You get NOTES from short recordings of ONE small Indian business (no people identified). Propose its ASKODOX "
    "setup. Use only the notes. Parts allowed (use only the ones the notes support): items, recipes, staff, tables, "
    "bookings, jobs, members, dues, stock, bill, attendance, payment_sound. Write 4 or 5 SHORT questions for the "
    "owner about what pictures cannot show (prices, item names, opening hours, who does which step...). "
    "Reply language: {lang}. Return JSON only: {{\"summary\":string, \"kind\":string, "
    "\"parts\":[{{\"key\":one of the parts, \"title\":string, \"why\":string, \"items\":[string]}}], "
    "\"steps\":[{{\"title\":string, \"lines\":[string]}}], \"questions\":[string]}}\nNOTES: {notes}"
)


def _now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _clean_list(value: Any, limit: int = 20, size: int = 120) -> List[str]:
    if not isinstance(value, list):
        return []
    return [str(v).strip()[:size] for v in value if str(v).strip()][:limit]


def frames_from_video(path: str, ffmpeg: Optional[str], *, every_s: int = 4, max_frames: int = MAX_FRAMES
                      ) -> List[Tuple[bytes, str]]:
    """A few small JPEG frames from a video file (never raises; no ffmpeg = nothing)."""
    if not ffmpeg:
        return []
    with tempfile.TemporaryDirectory() as tmp:
        pattern = os.path.join(tmp, "f%03d.jpg")
        try:
            video_turns.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-i", path, "-vf",
                             f"fps=1/{every_s},scale=640:-2", "-frames:v", str(max_frames), "-q:v", "6", pattern],
                            capture_output=True, timeout=120)
        except Exception:
            return []
        out = []
        for name in sorted(os.listdir(tmp)):
            with open(os.path.join(tmp, name), "rb") as handle:
                out.append((handle.read(), "image/jpeg"))
        return out[:max_frames]


def _ffmpeg() -> Optional[str]:
    try:
        from app.services.video_watermark import ffmpeg_exe

        return ffmpeg_exe()
    except Exception:
        return None


class CameraStudy:
    def __init__(self, db_path: str, store: Any, *, notify: Optional[Callable[..., None]] = None,
                 ffmpeg: Callable[[], Optional[str]] = _ffmpeg) -> None:
        self.db_path = db_path
        self.store = store
        self.notify = notify or (lambda *a, **k: None)
        self.ffmpeg = ffmpeg
        with closing(self._connect()) as conn, conn:
            conn.execute(
                "CREATE TABLE IF NOT EXISTS camera_studies (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, "
                "asked_by TEXT NOT NULL, asked_as TEXT NOT NULL, status TEXT NOT NULL, code TEXT, code_until TEXT, "
                "owner_ok_at TEXT, notes TEXT NOT NULL DEFAULT '[]', proposal TEXT, answers TEXT NOT NULL DEFAULT '{}', "
                "created_at TEXT NOT NULL, updated_at TEXT NOT NULL)")
            conn.execute("CREATE INDEX IF NOT EXISTS camera_studies_shop ON camera_studies(business_id, created_at)")
            conn.execute("CREATE UNIQUE INDEX IF NOT EXISTS camera_studies_code ON camera_studies(code)")

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=10)
        conn.row_factory = sqlite3.Row
        return conn

    # --------------------------------------------------------------- reading --
    @staticmethod
    def _view(row: sqlite3.Row, *, with_code: bool) -> Dict[str, Any]:
        notes = json.loads(row["notes"] or "[]")
        out = {"id": row["id"], "business_id": row["business_id"], "status": row["status"],
               "asked_as": row["asked_as"], "clips": len(notes), "max_clips": MAX_CLIPS,
               "proposal": json.loads(row["proposal"]) if row["proposal"] else None,
               "answers": json.loads(row["answers"] or "{}"), "created_at": row["created_at"]}
        if with_code and row["status"] == "open":
            out["code"], out["code_until"] = row["code"], row["code_until"]
        return out

    def _row(self, conn: sqlite3.Connection, study_id: str) -> sqlite3.Row:
        row = conn.execute("SELECT * FROM camera_studies WHERE id = ?", (study_id,)).fetchone()
        if row is None:
            raise PosError(404, "not_found", "No such study.")
        return row

    def _owner(self, business_id: str, user: str) -> None:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "view")
            if self.store.role_of(conn, business_id, user) != "owner":
                raise PosError(403, "owner_only", "Only the owner can allow a camera study.")

    def for_shop(self, business_id: str, user: str) -> Dict[str, Any]:
        self._owner(business_id, user)
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT * FROM camera_studies WHERE business_id = ? ORDER BY created_at DESC LIMIT 5",
                                (business_id,)).fetchall()
        return {"studies": [self._view(r, with_code=True) for r in rows]}

    def for_staff(self, study_id: str) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            return self._view(self._row(conn, study_id), with_code=True)

    # ---------------------------------------------------------------- asking --
    def _new(self, business_id: str, asked_by: str, asked_as: str, status: str) -> Dict[str, Any]:
        now = _now()
        study_id = "cs_" + uuid.uuid4().hex[:16]
        code, until = None, None
        if status == "open":
            code, until = self._code()
        with closing(self._connect()) as conn, conn:
            conn.execute("INSERT INTO camera_studies (id, business_id, asked_by, asked_as, status, code, code_until, "
                         "owner_ok_at, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                         (study_id, business_id, asked_by, asked_as, status, code, until,
                          now if status == "open" else None, now, now))
            return self._view(self._row(conn, study_id), with_code=True)

    def _code(self) -> Tuple[str, str]:
        return f"{secrets.randbelow(900000) + 100000}", (datetime.now(timezone.utc) + timedelta(days=CODE_DAYS)).isoformat()

    def owner_start(self, business_id: str, user: str) -> Dict[str, Any]:
        self._owner(business_id, user)
        return self._new(business_id, user, "owner", "open")

    def staff_ask(self, business_id: str, staff_id: str) -> Dict[str, Any]:
        """ASKODOX staff ask; nothing can be recorded until the owner says yes in the app."""
        with self.store._connect() as conn:
            row = conn.execute("SELECT app_user_id AS user_id FROM pos_members WHERE business_id = ? AND role = 'owner' "
                               "AND active = 1 AND app_user_id IS NOT NULL", (business_id,)).fetchone()
        if row is None:
            raise PosError(404, "not_found", "No such shop.")
        study = self._new(business_id, f"staff:{staff_id}", "staff", "waiting_owner")
        self.notify(row["user_id"], "ASKODOX camera study", "ASKODOX wants to watch your shop's work once to set up "
                    "your app. Nothing happens until you say yes.", f"/pos/{business_id}/camera-study",
                    f"camera_study:{study['id']}")
        study.pop("code", None)
        return study

    def owner_decide(self, business_id: str, user: str, study_id: str, yes: bool) -> Dict[str, Any]:
        self._owner(business_id, user)
        with closing(self._connect()) as conn, conn:
            row = self._row(conn, study_id)
            if row["business_id"] != business_id:
                raise PosError(404, "not_found", "No such study.")
            if row["status"] != "waiting_owner":
                raise PosError(409, "already_decided", "Already decided.")
            if yes:
                code, until = self._code()
                conn.execute("UPDATE camera_studies SET status = 'open', code = ?, code_until = ?, owner_ok_at = ?, "
                             "updated_at = ? WHERE id = ?", (code, until, _now(), _now(), study_id))
            else:
                conn.execute("UPDATE camera_studies SET status = 'declined', updated_at = ? WHERE id = ?",
                             (_now(), study_id))
            return self._view(self._row(conn, study_id), with_code=True)

    # ------------------------------------------------------------- recording --
    def by_code(self, code: str) -> str:
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT id, code_until, status FROM camera_studies WHERE code = ?",
                               (str(code or "").strip(),)).fetchone()
        if row is None or row["status"] != "open" or (row["code_until"] or "") < _now():
            raise PosError(404, "bad_code", "This code is not valid now.")
        return row["id"]

    def add_clip(self, study_id: str, video_path: str, image_service: Any) -> Dict[str, Any]:
        """Read a few frames of one recording, keep the notes, DELETE the file (always)."""
        try:
            with closing(self._connect()) as conn:
                row = self._row(conn, study_id)
            if row["status"] != "open":
                raise PosError(409, "not_open", "This study is not open for recordings.")
            notes = json.loads(row["notes"] or "[]")
            if len(notes) >= MAX_CLIPS:
                raise PosError(409, "enough_clips", "Enough recordings for this study.")
            if os.path.getsize(video_path) > MAX_BYTES:
                raise PosError(413, "too_big", "This recording is too big. Send a shorter one.")
            frames = frames_from_video(video_path, self.ffmpeg())
        finally:
            try:
                os.remove(video_path)
            except OSError:
                pass
        if not frames:
            raise PosError(422, "no_frames", "Could not read this recording. Try another one.")
        note = self._read(frames, image_service)
        if not note:
            raise PosError(503, "reader_busy", "Could not study this now. Please try again.")
        with closing(self._connect()) as conn, conn:
            row = self._row(conn, study_id)
            notes = json.loads(row["notes"] or "[]") + [note]
            conn.execute("UPDATE camera_studies SET notes = ?, updated_at = ? WHERE id = ?",
                         (json.dumps(notes, ensure_ascii=False), _now(), study_id))
        return {"clips": len(notes), "note": note}

    @staticmethod
    def _read(frames: Sequence[Tuple[bytes, str]], image_service: Any) -> Optional[Dict[str, Any]]:
        if image_service is None or not hasattr(image_service, "analyze_with_prompt"):
            return None
        try:
            payload, _ = image_service.analyze_with_prompt(list(frames), CLIP_PROMPT, max_models=2,
                                                           allow_second_provider=True)
        except Exception:
            return None
        if not isinstance(payload, dict):
            return None
        counts = payload.get("counts") if isinstance(payload.get("counts"), dict) else {}
        return {"kind_of_place": str(payload.get("kind_of_place") or "")[:80],
                "items_seen": _clean_list(payload.get("items_seen"), 30, 60),
                "work_steps": _clean_list(payload.get("work_steps"), 20),
                "roles_seen": _clean_list(payload.get("roles_seen"), 10, 40),
                "counts": {k: counts.get(k) if isinstance(counts.get(k), int) else None
                           for k in ("workers", "customers", "tables")},
                "tools_seen": _clean_list(payload.get("tools_seen"), 15, 60),
                "money_moments": _clean_list(payload.get("money_moments"), 10),
                "cannot_tell": _clean_list(payload.get("cannot_tell"), 10)}

    # -------------------------------------------------------------- proposal --
    def propose(self, study_id: str, writer: Callable[[str], str], lang: str = "te") -> Dict[str, Any]:
        """One text call over the notes -> the proposed setup + the owner's questions."""
        with closing(self._connect()) as conn:
            row = self._row(conn, study_id)
        notes = json.loads(row["notes"] or "[]")
        if row["status"] not in ("open", "proposed") or not notes:
            raise PosError(409, "no_notes", "Record at least one clip first.")
        language = {"te": "Telugu", "hi": "Hindi"}.get(lang, "English")
        try:
            raw = writer(PROPOSAL_PROMPT.format(lang=language, notes=json.dumps(notes, ensure_ascii=False)[:20000]))
            data = json.loads(raw[raw.find("{"): raw.rfind("}") + 1])
        except Exception:
            raise PosError(503, "writer_busy", "Could not prepare the setup now. Please try again.")
        parts = []
        for part in data.get("parts") or []:
            if isinstance(part, dict) and part.get("key") in SETUP_ROUTES:
                parts.append({"key": part["key"], "title": str(part.get("title") or "")[:80],
                              "why": str(part.get("why") or "")[:200], "items": _clean_list(part.get("items"), 30, 60),
                              "route": SETUP_ROUTES[part["key"]].replace("{id}", row["business_id"])})
        steps = [{"title": str(s.get("title") or "")[:80], "lines": _clean_list(s.get("lines"), 15)}
                 for s in data.get("steps") or [] if isinstance(s, dict)][:6]
        proposal = {"summary": str(data.get("summary") or "")[:500], "kind": str(data.get("kind") or "")[:60],
                    "parts": parts[:8], "steps": steps, "questions": _clean_list(data.get("questions"), 5, 160)}
        with closing(self._connect()) as conn, conn:
            conn.execute("UPDATE camera_studies SET status = 'proposed', proposal = ?, updated_at = ? WHERE id = ?",
                         (json.dumps(proposal, ensure_ascii=False), _now(), study_id))
        return proposal

    def owner_apply(self, business_id: str, user: str, study_id: str, answers: Dict[str, str]) -> Dict[str, Any]:
        """The owner's OK: answers kept with the study, the code closed; each part's page opens from the app."""
        self._owner(business_id, user)
        clean = {str(k)[:4]: str(v).strip()[:300] for k, v in (answers or {}).items() if str(v).strip()}
        with closing(self._connect()) as conn, conn:
            row = self._row(conn, study_id)
            if row["business_id"] != business_id or row["status"] != "proposed":
                raise PosError(409, "not_ready", "There is no setup to approve yet.")
            conn.execute("UPDATE camera_studies SET status = 'applied', answers = ?, code = NULL, updated_at = ? "
                         "WHERE id = ?", (json.dumps(clean, ensure_ascii=False), _now(), study_id))
            return self._view(self._row(conn, study_id), with_code=False)
