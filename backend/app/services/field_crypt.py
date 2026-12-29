"""Personal data encrypted inside the database (owner 2026-12-01, after the encryption video: "steal the file and it is
useless"). A stolen copy of the database shows chats, home addresses and extra phone numbers as unreadable text.

ONE helper for every such column:
  seal(text)  -> "enc:f1:<fernet token>"   (unchanged when no key is set -- the app keeps working, see `active`)
  open_(text) -> the plain text             (rows written before this change are plain and are returned as they are)
A long text (a whole chat) is packed small first: "enc:f1:z:<token>" (full audit 2026-12-28; a chat takes 5 times less room).

Key: env ASKODOX_FIELD_KEY, else ASKODOX_SECRETS_KEY (both live only in Railway, never in the database). Older keys for
a rotation: ASKODOX_FIELD_KEY_PREVIOUS (comma separated). `seal_existing` turns plain rows of the listed columns into
sealed ones a few hundred at a time (periodic job `field_seal`).

Only columns that are never searched by SQL are sealed (a WHERE / LIKE on a sealed column would stop matching).
"""
from __future__ import annotations

import os
import sqlite3
import threading
import zlib
from contextlib import closing
from typing import Any, Dict, List, Optional, Tuple

from cryptography.fernet import Fernet, InvalidToken, MultiFernet

from app.services.secret_box import _fernet_key, usable_secret

PREFIX = "enc:f1:"
SMALL = PREFIX + "z:"  # packed small, then sealed. A token never holds ":", so the two can never be mixed up.
PACK_FROM = 1000  # letters; below this packing gains nothing

# table -> (key columns that identify a row, columns to seal). Add a column here and every row gets sealed.
SEALED: Dict[str, Tuple[Tuple[str, ...], Tuple[str, ...]]] = {
    "conversation_backups": (("user_id", "conversation_id"), ("title", "snapshot")),
    "user_profiles": (("user_id",), ("address", "phones_json", "addresses_json")),
}

_lock = threading.Lock()
_box: Optional[MultiFernet] = None
_loaded = False


def _load() -> Optional[MultiFernet]:
    global _box, _loaded
    with _lock:
        if not _loaded:
            primary = os.getenv("ASKODOX_FIELD_KEY") or os.getenv("ASKODOX_SECRETS_KEY") or ""
            previous = [p for p in (os.getenv("ASKODOX_FIELD_KEY_PREVIOUS") or "").split(",") if p.strip()]
            keys = [k.strip() for k in [primary, *previous] if usable_secret(k)]
            _box = MultiFernet([Fernet(_fernet_key(k)) for k in keys]) if keys and usable_secret(primary) else None
            _loaded = True
        return _box


def reset_for_tests() -> None:
    global _box, _loaded
    with _lock:
        _box, _loaded = None, False


def active() -> bool:
    return _load() is not None


def seal(value: Any) -> Any:
    """Encrypt a text value; None / '' / already-sealed values and the no-key case are returned unchanged."""
    if not isinstance(value, str) or not value or value.startswith(PREFIX):
        return value
    box = _load()
    if box is None:
        return value
    data = value.encode("utf-8")
    if len(value) >= PACK_FROM:
        return SMALL + box.encrypt(zlib.compress(data, 6)).decode("ascii")
    return PREFIX + box.encrypt(data).decode("ascii")


def open_(value: Any) -> Any:
    """Plain text of a sealed value; plain values pass through; a value no known key opens becomes ''."""
    if not isinstance(value, str) or not value.startswith(PREFIX):
        return value
    box = _load()
    if box is None:
        return ""
    try:
        if value.startswith(SMALL):
            return zlib.decompress(box.decrypt(value[len(SMALL):].encode("ascii"))).decode("utf-8")
        return box.decrypt(value[len(PREFIX):].encode("ascii")).decode("utf-8")
    except (InvalidToken, ValueError, zlib.error):
        return ""


def open_any(value: Any) -> Any:
    """open_ applied through lists / dicts (data export)."""
    if isinstance(value, dict):
        return {k: open_any(v) for k, v in value.items()}
    if isinstance(value, list):
        return [open_any(v) for v in value]
    return open_(value)


def seal_existing(db_path: str, *, limit: int = 500) -> Dict[str, int]:
    """Seal up to ``limit`` plain values per table (rows written before this change). Safe to run again and again."""
    done: Dict[str, int] = {}
    if not active():
        return {"skipped_no_key": 1}
    with closing(sqlite3.connect(db_path, timeout=10)) as conn:
        conn.row_factory = sqlite3.Row
        tables = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        for table, (keys, columns) in SEALED.items():
            if table not in tables:
                continue
            have = {r[1] for r in conn.execute(f'PRAGMA table_info("{table}")')}
            cols = [c for c in columns if c in have]
            if not cols:
                continue
            plain = " OR ".join(f'("{c}" IS NOT NULL AND "{c}" != \'\' AND "{c}" NOT LIKE \'{PREFIX}%\')' for c in cols)
            key_list = ", ".join(f'"{k}"' for k in keys)
            rows = conn.execute(f'SELECT {key_list}, {", ".join(chr(34) + c + chr(34) for c in cols)} FROM "{table}" '
                                f"WHERE {plain} LIMIT ?", (limit,)).fetchall()
            for row in rows:
                sets = ", ".join(f'"{c}" = ?' for c in cols)
                where = " AND ".join(f'"{k}" = ?' for k in keys)
                conn.execute(f'UPDATE "{table}" SET {sets} WHERE {where}',
                             [seal(row[c]) for c in cols] + [row[k] for k in keys])
            conn.commit()
            done[table] = len(rows)
    return done


def pack_existing(db_path: str, *, limit: int = 200) -> Dict[str, int]:
    """Long texts sealed before packing existed are sealed again, small, a few at a time (periodic job ``field_seal``). A
    text no key opens is left as it is: a key that comes back later must still find it."""
    done: Dict[str, int] = {}
    if not active():
        return done
    with closing(sqlite3.connect(db_path, timeout=10)) as conn:
        tables = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        for table, (_keys, columns) in SEALED.items():
            if table not in tables:
                continue
            have = {r[1] for r in conn.execute(f'PRAGMA table_info("{table}")')}
            for column in (c for c in columns if c in have):
                rows = conn.execute(f'SELECT rowid, "{column}" FROM "{table}" WHERE length("{column}") > ? AND "{column}" LIKE'
                                    f" '{PREFIX}%' AND \"{column}\" NOT LIKE '{SMALL}%' ORDER BY rowid DESC LIMIT ?",
                                    (PACK_FROM * 5, limit)).fetchall()
                small = [(seal(text), rowid, sealed) for rowid, sealed in rows for text in (open_(sealed),) if text]
                if small:  # worked out first, written together: the database is held only for a moment
                    done[f"{table}.{column}"] = conn.executemany(  # only where nobody wrote a newer one in between
                        f'UPDATE "{table}" SET "{column}" = ? WHERE rowid = ? AND "{column}" = ?', small).rowcount
                conn.commit()
    return done


def sealed_share(db_path: str) -> List[Dict[str, Any]]:
    """For the Command Center: per table, how many filled values are sealed (no contents)."""
    out: List[Dict[str, Any]] = []
    with closing(sqlite3.connect(db_path, timeout=10)) as conn:
        tables = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        for table, (_, columns) in SEALED.items():
            if table not in tables:
                continue
            have = {r[1] for r in conn.execute(f'PRAGMA table_info("{table}")')}
            for c in (c for c in columns if c in have):
                filled, sealed = conn.execute(
                    f'SELECT SUM("{c}" IS NOT NULL AND "{c}" != \'\'), SUM("{c}" LIKE \'{PREFIX}%\') FROM "{table}"').fetchone()
                out.append({"table": table, "column": c, "filled": int(filled or 0), "sealed": int(sealed or 0)})
    return out


# ------------------------------------------------------------------------------------------------ whole files --

FILE_MAGIC = b"ASKF1"


def _file_keys() -> List[bytes]:
    import hashlib

    primary = os.getenv("ASKODOX_FIELD_KEY") or os.getenv("ASKODOX_SECRETS_KEY") or ""
    previous = (os.getenv("ASKODOX_FIELD_KEY_PREVIOUS") or "").split(",")
    return [hashlib.sha256(b"askodox-file:" + k.strip().encode()).digest()
            for k in [primary, *previous] if usable_secret(k)] if usable_secret(primary) else []


def seal_bytes(data: bytes) -> bytes:
    """A file encrypted as it is (no base64 growth). Refuses without a key: a file is never kept in the open."""
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM

    keys = _file_keys()
    if not keys:
        raise RuntimeError("no encryption key")
    nonce = os.urandom(12)
    return FILE_MAGIC + nonce + AESGCM(keys[0]).encrypt(nonce, data, FILE_MAGIC)


def open_bytes(data: bytes) -> bytes:
    """The file back; b"" when no known key opens it."""
    from cryptography.exceptions import InvalidTag
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM

    data = bytes(data or b"")
    if not data.startswith(FILE_MAGIC):
        return b""
    start = len(FILE_MAGIC)
    for key in _file_keys():
        try:
            return AESGCM(key).decrypt(data[start:start + 12], data[start + 12:], FILE_MAGIC)
        except InvalidTag:
            continue
    return b""
