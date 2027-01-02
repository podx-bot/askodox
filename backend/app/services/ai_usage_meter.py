"""ASKODOX AI usage metering -- what each AI feature REALLY uses, so AI Credit rates are set from evidence.

One hook on ``httpx.Client.send`` (every provider call in the backend goes through httpx: the google-genai SDK,
OpenAI, Sarvam, Brave) records, per day / feature / provider / model, the provider's OWN usage numbers:

* Gemini ``usageMetadata`` (prompt / candidates / thoughts tokens) and OpenAI ``usage`` (input / output tokens);
* Sarvam speech-to-text: audio seconds (WAV header or byte-size estimate -- labelled ``estimated_seconds``);
* Sarvam text-to-speech: characters sent;
* Brave: one search per call.

Nothing about the content is stored (no text) -- only counts. Recording never raises into the
caller and never reads a streamed body. Cost = counts x a staff-editable price table (``prices``) -> an ESTIMATE until
it is compared with the provider's bill; the suggested rate per use = cost x markup for the target net margin after
GST and gateway fee (owner target 25%).

PER-USER TRIAL METER (owner 2026-11-24, "show each user what it would cost; we see everything"): a request carrying a
valid ASKODOX session token binds its app_user_id for the length of the request (``bind_user``, an ASGI middleware in
app_factory). Every metered provider call made for that request -- including ones run on a worker thread the request
hands work to through ``carry(fn)`` -- also adds one row to
``ai_usage_user_daily`` (day / user / feature group / uses / estimated cost in paise). ``user_usage`` gives the user
their own VALUE (cost x markup = what it would cost at the target margin); ``users_report`` gives staff everything.
Nothing is charged by this: AI Credits charging is a separate switch.

THE COST BOOK (owner 2026-12-29, "rupees, not credits: what it cost, on what, when, where"; design docs/designs/users-and-cost):
``ai_cost_days`` = whose cost it was (``place`` + ``who``) and for which work, a day; ``ai_cost_hours`` = the same by the hour of the
day in India, with nobody in it. Written with the call itself, so a page reads them as they are now. Rupees at the price table of that moment.
"""
from __future__ import annotations

import contextvars
import json
import logging
import math
import sqlite3
import threading
import time
from contextlib import closing, contextmanager
from datetime import date, datetime, timedelta, timezone
from typing import Any, Dict, Iterator, List, Optional
from urllib.parse import urlparse

from app.database.columns import add_column

_log = logging.getLogger(__name__)

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS ai_usage_daily (day TEXT NOT NULL, feature TEXT NOT NULL, provider TEXT NOT NULL,"
    " model TEXT NOT NULL, calls INTEGER NOT NULL DEFAULT 0, errors INTEGER NOT NULL DEFAULT 0,"
    " input_tokens INTEGER NOT NULL DEFAULT 0, output_tokens INTEGER NOT NULL DEFAULT 0,"
    " chars INTEGER NOT NULL DEFAULT 0, seconds REAL NOT NULL DEFAULT 0, PRIMARY KEY (day, feature, provider, model))",
    "CREATE TABLE IF NOT EXISTS ai_usage_prices (id INTEGER PRIMARY KEY CHECK (id = 1), data TEXT NOT NULL,"
    " updated_by TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS ai_usage_user_daily (day TEXT NOT NULL, user_id TEXT NOT NULL, feature TEXT NOT NULL,"
    " uses INTEGER NOT NULL DEFAULT 0, calls INTEGER NOT NULL DEFAULT 0, cost_paise REAL NOT NULL DEFAULT 0,"
    " PRIMARY KEY (day, user_id, feature))",
    "CREATE INDEX IF NOT EXISTS idx_ai_usage_user_daily_user ON ai_usage_user_daily(user_id, day)",
    # What ONE talk (AI seller, joining, ride ...) really cost, voice and hearing included: no words, no person.
    "CREATE TABLE IF NOT EXISTS ai_talk_costs (talk_id TEXT PRIMARY KEY, kind TEXT NOT NULL DEFAULT '', business_id TEXT NOT NULL DEFAULT '',"
    " order_id TEXT NOT NULL DEFAULT '', day TEXT NOT NULL, turns INTEGER NOT NULL DEFAULT 0, calls INTEGER NOT NULL DEFAULT 0,"
    " chars INTEGER NOT NULL DEFAULT 0, seconds REAL NOT NULL DEFAULT 0, chat_paise REAL NOT NULL DEFAULT 0,"
    " voice_out_paise REAL NOT NULL DEFAULT 0, voice_in_paise REAL NOT NULL DEFAULT 0, other_paise REAL NOT NULL DEFAULT 0)",
    "CREATE INDEX IF NOT EXISTS idx_ai_talk_costs_day ON ai_talk_costs(day, kind)",
    # place: own (who = the person), shopchat (a shop's people in the chat, who = the person), shop (the shop's own pages, who = the shop),
    # customer (customers talking with that shop's AI, who = the shop), join (a shop joining by talk, who = the person), none (nobody signed in).
    "CREATE TABLE IF NOT EXISTS ai_cost_days (day TEXT NOT NULL, place TEXT NOT NULL, who TEXT NOT NULL DEFAULT '', work TEXT NOT NULL,"
    " uses INTEGER NOT NULL DEFAULT 0, calls INTEGER NOT NULL DEFAULT 0, cost_paise REAL NOT NULL DEFAULT 0,"
    " PRIMARY KEY (day, place, who, work))",
    "CREATE INDEX IF NOT EXISTS idx_ai_cost_days_who ON ai_cost_days(who, day)",
    "CREATE TABLE IF NOT EXISTS ai_cost_hours (day TEXT NOT NULL, hour INTEGER NOT NULL, place TEXT NOT NULL, work TEXT NOT NULL,"
    " uses INTEGER NOT NULL DEFAULT 0, calls INTEGER NOT NULL DEFAULT 0, cost_paise REAL NOT NULL DEFAULT 0,"
    " PRIMARY KEY (day, hour, place, work))",
]
# Cached tokens are paid too (read a tenth, kept a quarter more than a plain token): before 2026-12-26 they were not counted at all.
_ADDED = ("cache_read_tokens", "cache_write_tokens")
CACHE_READ, CACHE_WRITE = 0.1, 1.25
TALK_KEPT_S = 600  # the voice of an answer comes in its own request, a little after the talk's


def _schema(conn: sqlite3.Connection) -> None:
    for statement in SCHEMA:
        conn.execute(statement)
    have = {row[1] for row in conn.execute("PRAGMA table_info(ai_usage_daily)")}
    for column in _ADDED:
        if column not in have:
            add_column(conn, f"ALTER TABLE ai_usage_daily ADD COLUMN {column} INTEGER NOT NULL DEFAULT 0")

# What the user sees: four groups (the meter's own features fold into them).
USER_FEATURES = ("chat", "voice", "web_search", "image")
_GROUP = {"voice_in": "voice", "voice_out": "voice"}
# The cost book's own works, finer than the four groups above: a picture READ and a picture MADE cost very different money.
WORKS = ("chat", "reasoning", "voice_out", "voice_in", "photo", "picture", "video", "web_search")


def work_of(feature: str, model: str, deep: bool = False) -> str:
    """Which work of the cost book one provider call belongs to."""
    if "omni" in model or model.startswith("veo"):
        return "video"
    if model.startswith("gpt-image") or "-image" in model:
        return "picture"
    if feature == "image":
        return "photo"
    if feature == "chat":
        return "reasoning" if deep else "chat"
    return feature if feature in WORKS else "chat"


class _Bound:
    """The signed-in user of one request + the (user, group) uses already counted for it (shared with its threads)."""

    __slots__ = ("user", "counted", "worked", "side", "deep", "place", "shop", "talking")

    def __init__(self, user: str, place: str = "", shop: str = "") -> None:
        self.user = user
        self.counted: set = set()
        self.worked: set = set()  # the works of the cost book already counted as a use of this request
        self.talking = False      # this request is a turn of a talk itself (``in_talk``)
        self.deep = False         # the person said yes to "shall I do it fully?"
        self.place, self.shop = place, shop  # "shop" / "customer" + that shop, when the address of the request names one
        self.side = ""  # usage report: "business" = chat on the My Business side, "none" = only a look, not a use


_USER: contextvars.ContextVar[Optional[_Bound]] = contextvars.ContextVar("askodox_ai_usage_user", default=None)


def bind_user(user_id: str, place: str = "", shop: str = "") -> contextvars.Token:
    """Attribute provider calls in this request (and the threads it starts) to ``user_id``, and in the cost book to ``shop``."""
    clean = str(user_id or "")[:120]
    return _USER.set(_Bound(clean, place, str(shop or "")[:80]) if clean else None)


def note_deep() -> None:
    """This chat answer is the bigger job the person said yes to (its own rate)."""
    bound = _USER.get()
    if bound is not None:
        bound.deep = True


def note_side(side: str) -> None:
    """The route tells the usage report what the path cannot (see usage_report.classify)."""
    bound = _USER.get()
    if bound is not None:
        bound.side = side


def current_side() -> str:
    bound = _USER.get()
    return bound.side if bound is not None else ""


def reset_user(token: contextvars.Token) -> None:
    _USER.reset(token)


def current_user() -> str:
    bound = _USER.get()
    return bound.user if bound else ""


_TALKS: Dict[str, tuple] = {}  # user -> (talk, until, kind, business): in memory only


def in_talk(talk_id: str, kind: str, business_id: str = "") -> None:
    """This request's person is in this talk: its AI calls, and the voice and hearing of the next minutes, are this talk's cost."""
    bound, db = _USER.get(), _state.get("db")
    if bound is None or not db or not talk_id:
        return
    now = time.monotonic()
    if len(_TALKS) > 5000:
        for user in [u for u, talk in list(_TALKS.items()) if talk[1] < now]:
            _TALKS.pop(user, None)
    bound.talking = True
    _TALKS[bound.user] = (talk_id, now + TALK_KEPT_S, kind, business_id)
    _write_talk(db, "INSERT INTO ai_talk_costs(talk_id, kind, business_id, day) VALUES(?,?,?,?) ON CONFLICT(talk_id) DO UPDATE SET"
                    " business_id = CASE WHEN excluded.business_id = '' THEN business_id ELSE excluded.business_id END",
                (talk_id, kind, business_id, india_day()))


def talk_turn(talk_id: str, order_id: str = "") -> None:
    """One answer was given (and, once, the order it made)."""
    db = _state.get("db")
    if db and talk_id:
        _write_talk(db, "UPDATE ai_talk_costs SET turns = turns + 1, order_id = CASE WHEN ? = '' THEN order_id ELSE ? END WHERE talk_id = ?",
                    (order_id, order_id, talk_id))


def _write_talk(db: str, sql: str, values: tuple) -> None:
    try:
        with _state["lock"], closing(sqlite3.connect(db, timeout=5)) as conn:
            conn.execute(sql, values)
            conn.commit()
    except sqlite3.Error:  # metering never breaks a talk
        _log.debug("ai_usage_meter.talk row failed", exc_info=True)


def _talk_of(bound: _Bound, feature: str) -> Optional[tuple]:
    """The talk this call belongs to: a turn of it, or its voice, which comes in a request of its own. Any other paid work of the
    person (their own chat, a photo) means they left the talk."""
    talk = _TALKS.get(bound.user)
    if talk is None or talk[1] <= time.monotonic():
        return None
    if not bound.talking and feature not in ("voice_out", "voice_in"):
        _TALKS.pop(bound.user, None)
        return None
    return talk


def _place_of(bound: Optional[_Bound], talk: Optional[tuple]) -> tuple:
    """(place, who) of the cost book for this request."""
    if bound is None:
        return "none", ""
    if bound.shop:
        return bound.place or "shop", bound.shop
    if talk:
        _, _, kind, business = talk
        if business:
            return "customer", business
        if kind == "join":
            return "join", bound.user
    return ("shopchat" if bound.side == "business" else "own"), bound.user


def talk_report(db_path: str, *, days: int = 30, kind: str = "", day: str = "") -> Dict[str, Any]:
    """MEASURED uses at the price table: what a talk cost, and what a talk that became an order cost. ``day`` = that India day alone."""
    since = india_day(max(1, days) - 1)
    with closing(sqlite3.connect(db_path)) as conn:
        _schema(conn)
        conn.row_factory = sqlite3.Row
        rows = [dict(r) for r in conn.execute(
            "SELECT kind, order_id != '' AS ordered, COUNT(*) AS talks, SUM(turns) AS turns, SUM(chars) AS letters, SUM(chat_paise) AS chat,"
            " SUM(voice_out_paise) AS voice_out, SUM(voice_in_paise) AS voice_in, SUM(other_paise) AS other FROM ai_talk_costs"
            " WHERE day >= ? AND day <= ? AND turns > 0 AND (? = '' OR kind = ?) GROUP BY kind, ordered ORDER BY kind, ordered", (day or since, day or "9999", kind, kind))]
    for row in rows:
        row["ordered"] = bool(row["ordered"])
        row["total"] = sum(row[k] or 0 for k in ("chat", "voice_out", "voice_in", "other"))
        row["per_talk_paise"] = round(row["total"] / row["talks"], 1)
        for k in ("chat", "voice_out", "voice_in", "other", "total"):
            row[k] = round(row[k] or 0, 1)
    return {"since": day or since, "days": 1 if day else days, "rows": rows}


_ROWS: contextvars.ContextVar[Optional[List[Dict[str, Any]]]] = contextvars.ContextVar("askodox_ai_usage_rows", default=None)


@contextmanager
def collect() -> Iterator[List[Dict[str, Any]]]:
    """The metered provider calls made inside this block (same thread), e.g. to know what ONE camera look cost."""
    rows: List[Dict[str, Any]] = []
    token = _ROWS.set(rows)
    try:
        yield rows
    finally:
        _ROWS.reset(token)


def carry(fn):  # type: ignore[no-untyped-def]
    """Wrap ``fn`` so a worker thread / pool task runs with this request's user (Python starts threads with an EMPTY
    context). Used where the AI path hands work to a thread; anything not wrapped is simply not attributed."""
    bound = _USER.get()
    if bound is None:
        return fn

    def carried(*args, **kwargs):  # type: ignore[no-untyped-def]
        token = _USER.set(bound)  # same _Bound object: uses counted once per request
        try:
            return fn(*args, **kwargs)
        finally:
            _USER.reset(token)

    return carried

# Published list prices (2026-10-27; third-party price pages + Sarvam's own page) -- staff correct them in the console.
DEFAULT_PRICES: Dict[str, Any] = {
    "usd_inr": 88.0,
    "tokens_usd_per_million": {  # model prefix -> [input, output]
        "gemini-3.6-flash": [0.75, 3.75],
        "gemini-3.5-flash": [0.75, 3.75],
        "gpt-5": [1.25, 10.0],
        "gpt-6.2-sol": [2.0, 10.0],  # OpenAI price page 2026-12-22
        "claude-haiku-5-5": [0.10, 0.50],
        "claude-sonnet-5-5": [2.0, 10.0],
        "claude-sonnet-5-6": [2.0, 10.0],  # Anthropic price page 2027-01-02
        "gpt-image": [8.0, 30.0],               # pictures made, OpenAI model page 2026-12-25 (words in 5, photos in 8)
        "gemini-3.1-flash-image": [0.5, 60.0],  # Google price page 2026-12-29
        "gemini-omni": [1.5, 12.0],             # a video of the pet: about 0.07 dollar a second (omni 1.2, read 2026-12-29)
        "default": [1.0, 5.0],
    },
    "stt_inr_per_minute": 0.49,
    "tts_inr_per_1000_chars": 3.0,
    "elevenlabs_usd_per_1000_chars": 0.04,  # v4 Turbo list price (read 2026-12-26)
    "elevenlabs_big_usd_per_1000_chars": 0.08,  # v4 / v3
    "elevenlabs_stt_usd_per_hour": 0.20,    # Scribe v2, elevenlabs.io/pricing/api read 2026-12-28
    "sms_usd_each": 0.07,                   # Google sign-in SMS to India; the first ten a day are free (Identity Platform prices)
    "sms_free_a_day": 10,
    "search_usd_per_1000": 5.0,
    "serper_usd_per_1000": 1.0,      # ESTIMATE -- Serper prepaid credits (set from the pack actually bought)
    "gst_on_imports_pct": 18.0,      # foreign AI services (reverse charge) -- input credit if GST-registered
    "sale_gst_pct": 18.0,            # credits sold to users, price includes GST
    "gateway_fee_pct": 2.36,         # ~2% + GST on the fee (Razorpay, card / UPI mix -- check the contract)
    "overhead_pct": 15.0,            # servers, support, refunds -- share of net revenue
    "target_margin_pct": 25.0,
}

# These take no money for a call they refused (the letters or the search of it are not paid).
_FAILED_IS_FREE = ("elevenlabs", "sarvam", "brave", "serper")

# Prices their maker changes on a known day: model -> (from this India day, the price until then, the price from then on).
_FROM = {"gemini-3.6-flash": ("2027-01-01", [0.75, 3.75], [1.5, 7.5])}

IST = timezone(timedelta(hours=5, minutes=30))


def india_day(back: int = 0) -> str:
    """The India day of now, ``back`` days ago. Every day label of this file (rows before 2026-12-26 carry the UTC day)."""
    return (datetime.now(IST).date() - timedelta(days=back)).isoformat()


_HOSTS = {
    "generativelanguage.googleapis.com": "gemini",
    "api.openai.com": "openai",
    "api.anthropic.com": "anthropic",
    "api.sarvam.ai": "sarvam",
    "api.search.brave.com": "brave",
    "google.serper.dev": "serper",
    "api.elevenlabs.io": "elevenlabs",
}

_state: Dict[str, Any] = {"db": None, "lock": threading.Lock(), "installed": False}


def install(db_path: str) -> None:
    """Point the meter at ``db_path`` and hook httpx once (idempotent; safe in tests)."""
    import httpx

    with closing(sqlite3.connect(db_path)) as conn:
        _schema(conn)
        conn.commit()
    _state["db"] = db_path
    if _state["installed"]:
        return
    original = httpx.Client.send

    def send(self, request, *args, **kwargs):  # type: ignore[no-untyped-def]
        response = original(self, request, *args, **kwargs)
        try:
            provider = _HOSTS.get(request.url.host or "")
            if provider:
                observe(provider, request, response, streamed=bool(kwargs.get("stream")))
        except Exception:  # metering must never break a provider call
            _log.debug("ai_usage_meter.observe failed", exc_info=True)
        return response

    httpx.Client.send = send  # type: ignore[assignment]
    _state["installed"] = True


def _json(raw: bytes) -> Dict[str, Any]:
    try:
        out = json.loads(raw.decode("utf-8", "ignore") or "{}")
        return out if isinstance(out, dict) else {}
    except ValueError:
        return {}


def _request_bytes(request: Any) -> bytes:
    try:
        return bytes(request.content or b"")
    except Exception:  # streaming request body: not available
        return b""


def _wav_seconds(raw: bytes) -> Optional[float]:
    idx = raw.find(b"RIFF")
    if idx < 0 or raw[idx + 8: idx + 12] != b"WAVE":
        return None
    try:
        byte_rate = int.from_bytes(raw[idx + 28: idx + 32], "little")
        data_at = raw.find(b"data", idx + 12)
        size = int.from_bytes(raw[data_at + 4: data_at + 8], "little")
        return round(size / byte_rate, 2) if byte_rate > 0 else None
    except Exception:
        return None


def _cached(usage: Dict[str, Any]) -> Dict[str, int]:
    """Anthropic tells tokens read from / written to its cache apart from ``input_tokens``."""
    return {"cache_read_tokens": int(usage.get("cache_read_input_tokens") or 0),
            "cache_write_tokens": int(usage.get("cache_creation_input_tokens") or 0)}


def streamed(provider: str, model: str, usage: Dict[str, Any]) -> None:
    """The tokens of an answer that was streamed: known only at its end (the call itself was counted when it began)."""
    try:
        row = {"provider": provider, "model": model, "feature": "chat", "input_tokens": int(usage.get("input_tokens") or 0),
               "output_tokens": int(usage.get("output_tokens") or 0), "chars": 0, "seconds": 0.0, "ok": True, **_cached(usage)}
        record(**row, calls=0)
        rows = _ROWS.get()
        if rows is not None:
            rows.append(row)
    except Exception:  # metering must never break an answer
        _log.debug("ai_usage_meter.streamed failed", exc_info=True)


def observe(provider: str, request: Any, response: Any, *, streamed: bool = False) -> Optional[Dict[str, Any]]:
    """Turns one provider round trip into counts (public for tests)."""
    path = urlparse(str(request.url)).path
    body = _request_bytes(request)
    ok = 200 <= int(getattr(response, "status_code", 0) or 0) < 300
    reply = {} if streamed else _json(getattr(response, "content", b"") or b"")
    row: Dict[str, Any] = {"provider": provider, "model": "", "feature": "chat", "input_tokens": 0,
                           "output_tokens": 0, "chars": 0, "seconds": 0.0, "ok": ok}
    lowered = body[:200_000].lower()
    media = b"inline_data" in lowered or b"inlinedata" in lowered or b"filedata" in lowered \
        or b"file_data" in lowered or b"input_image" in lowered
    if provider == "gemini":
        if path.endswith("/interactions"):  # the pet video: billed by the second, told as tokens
            usage = reply.get("usage") or {}
            row["model"] = str(_json(body).get("model") or "gemini-omni")
            row["feature"] = "image"
            row["input_tokens"] = int(usage.get("total_input_tokens") or 0)
            row["output_tokens"] = int(usage.get("total_output_tokens") or 0) or (VIDEO_TOKENS if ok else 0)
            return _seen(row)
        if "/upload/" in path or ":generate" not in path and ":stream" not in path:
            return None  # file uploads / model listing: not an AI answer
        row["model"] = path.split("/models/", 1)[-1].split(":", 1)[0]
        usage = reply.get("usageMetadata") or {}
        row["input_tokens"] = int(usage.get("promptTokenCount") or 0)
        row["output_tokens"] = int(usage.get("candidatesTokenCount") or 0) + int(usage.get("thoughtsTokenCount") or 0)
        if media:
            row["feature"] = "voice_in" if b"audio/" in lowered else "image"
        if work_of("", row["model"]) == "picture":  # a picture made: its thinking is billed at a tenth, the picture is the money
            row["feature"], row["output_tokens"] = "image", int(usage.get("candidatesTokenCount") or 0)
    elif provider in ("openai", "anthropic"):
        sent = _json(body)
        row["model"] = str(sent.get("model") or "")
        usage = reply.get("usage") or {}
        row["input_tokens"] = int(usage.get("input_tokens") or usage.get("prompt_tokens") or 0)
        row["output_tokens"] = int(usage.get("output_tokens") or usage.get("completion_tokens") or 0)
        row.update(_cached(usage))
        if media or b'"type": "image"' in lowered or b'"type":"image"' in lowered:
            row["feature"] = "image"
        if "/images/" in path:  # a picture made; one made from photos goes as a form, whose fields cannot be read here
            row["feature"], row["model"] = "image", row["model"] or "gpt-image"
    elif provider == "sarvam":
        if "speech-to-text" in path:
            row["feature"], row["model"] = "voice_in", "stt"
            seconds = _wav_seconds(body)
            row["seconds"] = seconds if seconds is not None else round(len(body) / 4000, 1)  # ~32 kbps estimate
        elif "text-to-speech" in path:
            sent = _json(body)
            text = sent.get("text") or sent.get("inputs") or ""
            row["feature"], row["model"] = "voice_out", str(sent.get("model") or "tts")
            row["chars"] = len("".join(text) if isinstance(text, list) else str(text))
        else:
            row["model"] = path.strip("/").split("/")[0] or "other"
            usage = reply.get("usage") or {}
            row["input_tokens"] = int(usage.get("prompt_tokens") or 0)
            row["output_tokens"] = int(usage.get("completion_tokens") or 0)
    elif provider == "elevenlabs" and "speech-to-text" in path:
        row["feature"], row["model"] = "voice_in", "scribe"
        row["seconds"] = _heard_seconds(request, reply) if ok else 0.0
    elif provider == "elevenlabs":
        if "text-to-speech" not in path:
            return None
        sent = _json(body)
        row["feature"], row["model"] = "voice_out", str(sent.get("model_id") or "tts")
        row["chars"] = len(str(sent.get("text") or ""))
    elif provider == "brave":
        row["feature"], row["model"] = "web_search", path.rsplit("/", 2)[-2] if path.count("/") >= 2 else "search"
    elif provider == "serper":
        row["feature"], row["model"] = "web_search", path.strip("/") or "search"
    return _seen(row)


VIDEO_TOKENS = 46_700  # eight seconds at 0.07 dollar, when the video company does not say how many


def _heard_seconds(request: Any, reply: Dict[str, Any]) -> float:
    """How long the recording was: the reader's own number, else the end of its last word, else from the size (the app records 64 kbit a second)."""
    try:
        told = float(reply.get("audio_duration_secs") or 0) or max((float(w.get("end") or 0) for w in reply.get("words") or []), default=0.0)
        return round(told if told > 0 else float(request.headers.get("content-length") or 0) / 8000, 2)
    except (TypeError, ValueError, AttributeError):
        return 0.0


def _seen(row: Dict[str, Any]) -> Dict[str, Any]:
    if not row["ok"] and row["provider"] in _FAILED_IS_FREE:
        row["chars"], row["seconds"] = 0, 0.0
    record(**row)
    rows = _ROWS.get()
    if rows is not None:
        rows.append(row)
    return row


def record(*, provider: str, model: str, feature: str, input_tokens: int = 0, output_tokens: int = 0,
           chars: int = 0, seconds: float = 0.0, ok: bool = True, day: Optional[str] = None,
           cache_read_tokens: int = 0, cache_write_tokens: int = 0, calls: int = 1) -> None:
    db = _state.get("db")
    if not db:
        return
    day, hour = day or india_day(), datetime.now(IST).hour
    bound = _USER.get()
    talk = _talk_of(bound, feature) if bound is not None else None
    unpaid = not ok and provider in _FAILED_IS_FREE
    paise, group, priced = 0.0, "", False
    try:  # priced BEFORE the write: prices() opens its own connection
        one = {"provider": provider, "model": model or "-", "feature": feature, "calls": calls,
               "cache_read_tokens": int(cache_read_tokens), "cache_write_tokens": int(cache_write_tokens),
               "input_tokens": int(input_tokens), "output_tokens": int(output_tokens), "chars": int(chars),
               "seconds": float(seconds)}
        paise = 0.0 if unpaid else cost_inr(_cached_prices(db), one) * 100
        group = _GROUP.get(feature, feature if feature in USER_FEATURES else "chat")
        priced = True
    except Exception:
        _log.debug("ai_usage_meter.user price failed", exc_info=True)
        bound = None
    with _state["lock"], closing(sqlite3.connect(db, timeout=5)) as conn:
        conn.execute(
            "INSERT INTO ai_usage_daily(day, feature, provider, model, errors, input_tokens, output_tokens,"
            " chars, seconds, cache_read_tokens, cache_write_tokens, calls) VALUES(?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(day, feature, provider, model) DO UPDATE SET"
            " cache_read_tokens = cache_read_tokens + excluded.cache_read_tokens, cache_write_tokens = cache_write_tokens + excluded.cache_write_tokens,"
            " calls = calls + excluded.calls, errors = errors + excluded.errors, input_tokens = input_tokens + excluded.input_tokens,"
            " output_tokens = output_tokens + excluded.output_tokens, chars = chars + excluded.chars,"
            " seconds = seconds + excluded.seconds",
            (day, feature, provider, (model or "-")[:60], 0 if ok else 1, int(input_tokens), int(output_tokens),
             int(chars), float(seconds), int(cache_read_tokens), int(cache_write_tokens), int(calls)))
        if bound is not None:
            try:
                # One "use" per request and group: the several provider calls behind one answer are one use.
                first = group not in bound.counted
                bound.counted.add(group)
                conn.execute(
                    "INSERT INTO ai_usage_user_daily(day, user_id, feature, uses, calls, cost_paise) VALUES(?,?,?,?,?,?)"
                    " ON CONFLICT(day, user_id, feature) DO UPDATE SET calls = calls + excluded.calls, uses = uses + excluded.uses,"
                    " cost_paise = cost_paise + excluded.cost_paise", (day, bound.user, group, 1 if first else 0, int(calls), paise))
                if talk:
                    column = {"chat": "chat_paise", "voice_out": "voice_out_paise", "voice_in": "voice_in_paise"}.get(feature, "other_paise")
                    conn.execute(f"UPDATE ai_talk_costs SET calls = calls + ?, chars = chars + ?, seconds = seconds + ?, {column} = {column} + ?"
                                 " WHERE talk_id = ?", (int(calls), int(chars), float(seconds), paise, talk[0]))
            except Exception:  # the per-user row must never break metering
                _log.debug("ai_usage_meter.user row failed", exc_info=True)
        if priced:
            try:
                _book(conn, bound, talk, day, hour, work_of(feature, model or "", bool(bound and bound.deep)), ok, int(calls), paise)
            except Exception:  # nor must the cost book
                _log.debug("ai_usage_meter.cost book failed", exc_info=True)
        conn.commit()


def _book(conn: sqlite3.Connection, bound: Optional[_Bound], talk: Optional[tuple], day: str, hour: int, work: str, ok: bool, calls: int, paise: float) -> None:
    """One provider call into the cost book. A USE = one request in which this work came to something, however many calls it took."""
    place, who = _place_of(bound, talk)
    if bound is None:
        uses = 1 if ok and calls else 0
    else:
        uses = 1 if ok and work not in bound.worked else 0
        if ok:
            bound.worked.add(work)
    conn.execute("INSERT INTO ai_cost_days(day, place, who, work, uses, calls, cost_paise) VALUES(?,?,?,?,?,?,?) ON CONFLICT(day, place, who, work)"
                 " DO UPDATE SET uses = uses + excluded.uses, calls = calls + excluded.calls, cost_paise = cost_paise + excluded.cost_paise",
                 (day, place, who, work, uses, calls, paise))
    conn.execute("INSERT INTO ai_cost_hours(day, hour, place, work, uses, calls, cost_paise) VALUES(?,?,?,?,?,?,?) ON CONFLICT(day, hour, place, work)"
                 " DO UPDATE SET uses = uses + excluded.uses, calls = calls + excluded.calls, cost_paise = cost_paise + excluded.cost_paise",
                 (day, hour, place, work, uses, calls, paise))


def erase_in(conn: sqlite3.Connection, user_id: str) -> None:
    """Delete account: this person's lines of the cost book go. The sums without anybody (hours, shops) stay."""
    try:
        conn.execute("DELETE FROM ai_cost_days WHERE who = ? AND place IN ('own', 'shopchat', 'join')", (user_id,))
    except sqlite3.OperationalError:
        pass


_PRICE_CACHE: Dict[str, Any] = {"at": 0.0, "db": None, "data": None}


def _cached_prices(db: str) -> Dict[str, Any]:
    import time

    if _PRICE_CACHE["data"] is None or _PRICE_CACHE["db"] != db or time.monotonic() - _PRICE_CACHE["at"] > 60:
        _PRICE_CACHE.update(data=prices(db), db=db, at=time.monotonic())
    return _PRICE_CACHE["data"]


# ------------------------------------------------------------------ prices / report --
def prices(db_path: str) -> Dict[str, Any]:
    with closing(sqlite3.connect(db_path)) as conn:
        _schema(conn)
        row = conn.execute("SELECT data, updated_by, updated_at FROM ai_usage_prices WHERE id = 1").fetchone()
    data = json.loads(row[0]) if row else {}
    out = json.loads(json.dumps(DEFAULT_PRICES))
    for key, value in data.items():
        if key == "tokens_usd_per_million":  # a model added after staff saved their table keeps its own price
            out[key].update(value)
        elif key in out:
            out[key] = value
    for model, (since, before, after) in _FROM.items():
        if out["tokens_usd_per_million"].get(model) == before and india_day() >= since:
            out["tokens_usd_per_million"][model] = list(after)
    out["updated_by"], out["updated_at"] = (row[1], row[2]) if row else ("", "")
    return out


def save_prices(db_path: str, data: Dict[str, Any], *, actor: str) -> Dict[str, Any]:
    current = {k: v for k, v in prices(db_path).items() if k in DEFAULT_PRICES}
    for key, value in data.items():
        if key not in DEFAULT_PRICES:
            raise ValueError(f"unknown price key {key}")
        if isinstance(DEFAULT_PRICES[key], (int, float)):
            number = float(value)
            if number < 0 or number > 100_000:
                raise ValueError(f"{key} out of range")
            current[key] = number
        elif key == "tokens_usd_per_million":
            table = {}
            for model, pair in dict(value).items():
                a, b = (float(pair[0]), float(pair[1]))
                if a < 0 or b < 0 or a > 1000 or b > 1000:
                    raise ValueError(f"price for {model} out of range")
                table[str(model)[:60]] = [a, b]
            table.setdefault("default", DEFAULT_PRICES[key]["default"])
            current[key] = table
    with closing(sqlite3.connect(db_path)) as conn:
        conn.execute("INSERT INTO ai_usage_prices(id, data, updated_by, updated_at) VALUES(1, ?, ?, ?) ON CONFLICT(id)"
                     " DO UPDATE SET data = excluded.data, updated_by = excluded.updated_by,"
                     " updated_at = excluded.updated_at",
                     (json.dumps(current), actor, datetime.now(timezone.utc).isoformat()))
        conn.commit()
    return prices(db_path)


def _token_price(table: Dict[str, List[float]], model: str) -> List[float]:
    best = ""
    for prefix in table:
        if prefix != "default" and model.startswith(prefix) and len(prefix) > len(best):
            best = prefix
    return table[best] if best else table.get("default", [1.0, 5.0])


def cost_inr(p: Dict[str, Any], row: Dict[str, Any]) -> float:
    """Estimated rupees for an aggregate row, including GST on imported AI services."""
    fx = float(p["usd_inr"])
    if row["provider"] == "sarvam" and row["feature"] == "voice_in":
        base = row["seconds"] / 60.0 * float(p["stt_inr_per_minute"])
    elif row["provider"] == "sarvam" and row["feature"] == "voice_out":
        base = row["chars"] / 1000.0 * float(p["tts_inr_per_1000_chars"])
    elif row["provider"] == "elevenlabs" and row["feature"] == "voice_in":
        base = row["seconds"] / 3600.0 * float(p.get("elevenlabs_stt_usd_per_hour", 0.20)) * fx
    elif row["provider"] == "elevenlabs":
        model = str(row.get("model") or "")
        big = model.startswith("eleven") and "turbo" not in model and "flash" not in model
        base = row["chars"] / 1000.0 * float(p.get("elevenlabs_big_usd_per_1000_chars" if big else "elevenlabs_usd_per_1000_chars", 0.08)) * fx
    elif row["provider"] == "brave":
        base = row["calls"] / 1000.0 * float(p["search_usd_per_1000"]) * fx
    elif row["provider"] == "serper":
        base = row["calls"] / 1000.0 * float(p.get("serper_usd_per_1000", 1.0)) * fx
    else:
        price_in, price_out = _token_price(p["tokens_usd_per_million"], row["model"])
        for model, (since, before, after) in _FROM.items():  # a day before the change keeps the price of that day
            if str(row["model"]).startswith(model) and [price_in, price_out] == after and str(row.get("day") or since) < since:
                price_in, price_out = before
        read = row["input_tokens"] + CACHE_READ * (row.get("cache_read_tokens") or 0) + CACHE_WRITE * (row.get("cache_write_tokens") or 0)
        base = (read * price_in + row["output_tokens"] * price_out) / 1e6 * fx
    imported = row["provider"] in ("gemini", "openai", "anthropic", "brave", "serper", "elevenlabs")
    return base * (1 + float(p["gst_on_imports_pct"]) / 100.0 if imported else 1)


def markup(p: Dict[str, Any]) -> float:
    """User price / our AI cost so that the target margin is left after sale GST, gateway fee and overheads."""
    net = 1 / (1 + float(p["sale_gst_pct"]) / 100.0)                       # of every rupee the user pays
    after_fee = net - float(p["gateway_fee_pct"]) / 100.0
    ai_share = after_fee - net * (float(p["target_margin_pct"]) + float(p["overhead_pct"])) / 100.0
    return round(1 / ai_share, 2) if ai_share > 0 else float("inf")


def _cost_by_kind(conn: sqlite3.Connection, p: Dict[str, Any], since: str, before: str = "9999") -> Dict[tuple, float]:
    """(feature, provider, model) -> rupees, each day at the price of that day."""
    names = ("day", "feature", "provider", "model", "calls", "input_tokens", "output_tokens", "chars", "seconds", *_ADDED)
    out: Dict[tuple, float] = {}
    for values in conn.execute(f"SELECT {', '.join(names)} FROM ai_usage_daily WHERE day >= ? AND day < ?", (since, before)):
        row = dict(zip(names, tuple(values)))
        key = (row["feature"], row["provider"], row["model"])
        out[key] = out.get(key, 0.0) + cost_inr(p, row)
    return out


def report(db_path: str, *, days: int = 7, before: str = "") -> Dict[str, Any]:
    """The last ``days`` India days with today; with ``before`` (an India date) the ``days`` whole days before it: "yesterday" is not
    the few hours of today since midnight."""
    p = prices(db_path)
    since = (date.fromisoformat(before) - timedelta(days=max(1, days))).isoformat() if before else india_day(max(1, days) - 1)
    with closing(sqlite3.connect(db_path)) as conn:
        _schema(conn)
        conn.row_factory = sqlite3.Row
        rows = [dict(r) for r in conn.execute(
            "SELECT feature, provider, model, SUM(calls) AS calls, SUM(errors) AS errors, SUM(input_tokens) AS"
            " input_tokens, SUM(output_tokens) AS output_tokens, SUM(cache_read_tokens) AS cache_read_tokens,"
            " SUM(cache_write_tokens) AS cache_write_tokens, SUM(chars) AS chars, SUM(seconds) AS seconds FROM"
            " ai_usage_daily WHERE day >= ? AND day < ? GROUP BY feature, provider, model ORDER BY feature, calls DESC",
            (since, before or "9999")).fetchall()]
        cost = _cost_by_kind(conn, p, since, before or "9999")
    factor = markup(p)
    by_feature: Dict[str, Dict[str, Any]] = {}
    for r in rows:
        r["cost_inr"] = round(cost.get((r["feature"], r["provider"], r["model"]), 0.0), 2)
        f = by_feature.setdefault(r["feature"], {"feature": r["feature"], "calls": 0, "cost_inr": 0.0})
        f["calls"] += r["calls"]
        f["cost_inr"] += r["cost_inr"]
    for f in by_feature.values():
        per = f["cost_inr"] / f["calls"] if f["calls"] else 0.0
        f["cost_inr"] = round(f["cost_inr"], 2)
        f["cost_per_use_paise"] = round(per * 100, 2)
        f["suggested_rate_paise"] = int(math.ceil(per * 100 * factor)) if per > 0 and factor != float("inf") else 0
    return {"since": since, "days": days, "rows": rows, "features": sorted(by_feature.values(), key=lambda x: x["feature"]),
            "markup": factor, "prices": p,
            "basis": "ESTIMATE: provider-reported usage x the price table below; compare with the provider's bill."}


# ------------------------------------------------------------------ per-user trial meter --
def _month_start(today: datetime) -> str:
    return today.date().replace(day=1).isoformat()


def user_usage(db_path: str, user_id: str) -> Dict[str, Any]:
    """The user's OWN usage: uses and VALUE (estimated cost x markup = what it would cost at the target margin)."""
    p = prices(db_path)
    factor = markup(p)
    now = datetime.now(IST)
    today, month = india_day(), _month_start(now)
    with closing(sqlite3.connect(db_path)) as conn:
        _schema(conn)
        rows = conn.execute("SELECT day, feature, uses, cost_paise FROM ai_usage_user_daily WHERE user_id = ? AND"
                            " day >= ?", (str(user_id), min(month, today))).fetchall()

    def block(days: set) -> Dict[str, Any]:
        feats = {f: {"uses": 0, "value_paise": 0} for f in USER_FEATURES}
        for day, feature, uses, cost in rows:
            if day in days:
                f = feats.setdefault(feature, {"uses": 0, "value_paise": 0})
                f["uses"] += int(uses or 0)
                f["value_paise"] += float(cost or 0) * factor
        for f in feats.values():
            f["value_paise"] = int(math.ceil(f["value_paise"])) if f["value_paise"] > 0 else 0
        return {"value_paise": sum(f["value_paise"] for f in feats.values()),
                "uses": sum(f["uses"] for f in feats.values()), "by_feature": feats}

    month_days = {r[0] for r in rows if r[0] >= month}
    return {"today": block({today}), "month": block(month_days), "since": month, "estimate": True}


def users_report(db_path: str, *, days: int = 7, limit: int = 200) -> Dict[str, Any]:
    """Staff view: per user uses, our estimated cost, the value shown to them (cost x markup), and totals."""
    p = prices(db_path)
    factor = markup(p)
    since = india_day(max(1, days) - 1)
    with closing(sqlite3.connect(db_path)) as conn:
        _schema(conn)
        rows = conn.execute("SELECT user_id, feature, SUM(uses), SUM(calls), SUM(cost_paise), COUNT(DISTINCT day)"
                            " FROM ai_usage_user_daily WHERE day >= ? GROUP BY user_id, feature",
                            (since,)).fetchall()
        total_cost = sum(_cost_by_kind(conn, p, since).values())
    users: Dict[str, Dict[str, Any]] = {}
    for user, feature, uses, calls, cost, active in rows:
        u = users.setdefault(user, {"user": user, "uses": 0, "calls": 0, "cost_inr": 0.0, "active_days": 0,
                                    "by_feature": {}})
        u["uses"] += int(uses or 0)
        u["calls"] += int(calls or 0)
        u["cost_inr"] += float(cost or 0) / 100
        u["active_days"] = max(u["active_days"], int(active or 0))
        u["by_feature"][feature] = {"uses": int(uses or 0), "cost_inr": round(float(cost or 0) / 100, 2)}
    out = []
    for u in users.values():
        u["cost_inr"] = round(u["cost_inr"], 2)
        u["value_inr"] = round(u["cost_inr"] * factor, 2)
        u["per_day_cost_inr"] = round(u["cost_inr"] / max(1, u["active_days"]), 2)
        out.append(u)
    out.sort(key=lambda x: x["cost_inr"], reverse=True)
    attributed = sum(u["cost_inr"] for u in out)
    n = len(out)
    return {"since": since, "days": days, "markup": factor, "users": out[:max(1, limit)], "user_count": n,
            "totals": {"cost_inr": round(attributed, 2), "value_inr": round(attributed * factor, 2),
                       "avg_cost_per_user_inr": round(attributed / n, 2) if n else 0.0,
                       "avg_value_per_user_inr": round(attributed * factor / n, 2) if n else 0.0,
                       "all_ai_cost_inr": round(total_cost, 2),
                       "unattributed_cost_inr": round(max(0.0, total_cost - attributed), 2)},
            "basis": "ESTIMATE: provider-reported usage x the price table; value = cost x markup. Unattributed ="
                     " calls with no signed-in user (staff tools, background jobs, signed-out chat)."}
