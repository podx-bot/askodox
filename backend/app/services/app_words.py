"""App words in every language (demo test 2026-12-22, design docs/designs/app-words-every-language/).

The app writes its lines as Telugu + English. Every other language gets the English side put into its own language
ONCE here, from a fixed allow-list (`assets/app_words_en.json`, made by `tool/app_words.py` from the app's code):
callers cannot send their own text, so the cost cannot be run up. One background thread per language, batches of
60 lines, each line kept only when its numbers / brand words survive.
"""
from __future__ import annotations

import functools
import hashlib
import json
import pathlib
import re
import sqlite3
import threading
from datetime import datetime, timezone
from typing import Any, Callable, Dict, List, Optional

ASSET = pathlib.Path(__file__).resolve().parent.parent / "assets" / "app_words_en.json"
LANGUAGES = {"hi": "Hindi", "ta": "Tamil", "kn": "Kannada", "ml": "Malayalam", "mr": "Marathi", "bn": "Bengali",
             "gu": "Gujarati", "pa": "Punjabi", "or": "Odia", "ur": "Urdu", "as": "Assamese", "ne": "Nepali",
             "kok": "Konkani", "mai": "Maithili", "sa": "Sanskrit", "sd": "Sindhi", "ks": "Kashmiri",
             "doi": "Dogri", "mni": "Manipuri (Meetei Mayek)", "sat": "Santali (Ol Chiki)", "brx": "Bodo"}
BATCH = 60
CHECKED = ASSET.parent / "app_words"  # hi.json ...: lines read one by one, they win over the model's (owner 2026-12-28)
KEEP = re.compile(r"\{\w+\}|\d+|[%₹]|\b(?:ASKODOX|UPI|GST|GSTIN|QR|OTP|SMS|PIN|WhatsApp|KOT|PDF|AI)\b")
_running: Dict[str, threading.Thread] = {}
_lock = threading.Lock()


def english() -> List[str]:
    try:
        return list(json.loads(ASSET.read_text(encoding="utf-8")))
    except Exception:
        return []


@functools.lru_cache(maxsize=None)
def checked(lang: str) -> Dict[str, str]:
    """{English: words} read and put right by hand for [lang]; {} when there is no such list yet."""
    try:
        return dict(json.loads((CHECKED / f"{lang}.json").read_text(encoding="utf-8")))
    except Exception:
        return {}


def _mark(words: Dict[str, str]) -> str:
    return hashlib.sha1(json.dumps(sorted(words.items()), ensure_ascii=False).encode("utf-8")).hexdigest()[:12]


def _key(text: str) -> str:
    return hashlib.sha1(text.encode("utf-8")).hexdigest()


def ok(en: str, out: str, lang: str = "") -> bool:
    """A line is kept only when every number, ₹, % and brand word of the English is still in it."""
    out = (out or "").strip()
    # A short word may be shorter still ("Yesterday" = "कल"); a long line that comes back short lost something.
    if not out or not ((0.3 * len(en) if len(en) > 14 else 1) <= len(out) <= 3 * len(en) + 12):
        return False
    if out == en.strip() or not re.search(r"[^\x00-\x7F₹]", out):  # untranslated English is not a translation
        return False
    need = sorted(KEEP.findall(en))
    have = KEEP.findall(out) + re.findall(r"\d+", _latin_digits(out))
    return all(have.count(x) >= need.count(x) for x in set(need))


def _latin_digits(text: str) -> str:
    """Native digits (०-९, ০-৯ ...) read as Latin, so a translation in native digits still keeps its numbers."""
    import unicodedata

    return "".join(str(unicodedata.digit(c)) if c.isdigit() and not c.isascii() else c for c in text)


class AppWords:
    def __init__(self, path: str, *, write_text: Optional[Callable[[str], str]] = None) -> None:
        self.path = path
        self.write_text = write_text

    def _conn(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.path, timeout=10)
        conn.execute("CREATE TABLE IF NOT EXISTS app_words (lang TEXT NOT NULL, en_hash TEXT NOT NULL, text TEXT NOT"
                     " NULL, at TEXT NOT NULL, PRIMARY KEY (lang, en_hash))")
        conn.execute("CREATE TABLE IF NOT EXISTS app_words_failed (lang TEXT NOT NULL, en_hash TEXT NOT NULL, at TEXT"
                     " NOT NULL, PRIMARY KEY (lang, en_hash))")
        return conn

    def words(self, lang: str, *, start: bool = True, have: int = 0, mark: str = "") -> Dict[str, Any]:
        if lang not in LANGUAGES:
            raise KeyError(lang)
        all_en = english()
        by_hash = {_key(e): e for e in all_en}
        with self._conn() as conn:
            rows = conn.execute("SELECT en_hash, text FROM app_words WHERE lang=?", (lang,)).fetchall()
            failed = {r[0] for r in conn.execute("SELECT en_hash FROM app_words_failed WHERE lang=?", (lang,))}
        words = {by_hash[h]: t for h, t in rows if h in by_hash}
        words.update({e: t for e, t in checked(lang).items() if _key(e) in by_hash})
        settled = len(words) + len({h for h in failed if h in by_hash and by_hash[h] not in words})
        if start and settled < len(all_en) and self.write_text:
            self._start(lang)
        now = _mark(words)
        # The phone already has every line we have: send none again. A newer app sends the mark of its words, so a line
        # put right later reaches it; an older one sends only the count.
        if have and (mark == now if mark else have == len(words)):
            return {"lang": lang, "same": True, "mark": now, "count": len(words), "total": len(all_en), "done": settled}
        return {"lang": lang, "words": words, "mark": now, "count": len(words), "total": len(all_en), "done": settled}

    def _start(self, lang: str) -> None:
        with _lock:
            thread = _running.get(lang)
            if thread and thread.is_alive():
                return
            thread = threading.Thread(target=self.fill, args=(lang,), daemon=True, name=f"app-words-{lang}")
            _running[lang] = thread
            thread.start()

    def _claim(self, lang: str) -> bool:
        """One filler per language across workers / restarts: a claim younger than 30 min blocks a second one."""
        now = datetime.now(timezone.utc)
        with self._conn() as conn:
            conn.execute("CREATE TABLE IF NOT EXISTS app_words_claim (lang TEXT PRIMARY KEY, at TEXT NOT NULL)")
            row = conn.execute("SELECT at FROM app_words_claim WHERE lang=?", (lang,)).fetchone()
            if row:
                try:
                    if (now - datetime.fromisoformat(row[0])).total_seconds() < 1800:
                        return False
                except ValueError:
                    pass
            conn.execute("INSERT OR REPLACE INTO app_words_claim VALUES (?, ?)", (lang, now.isoformat()))
        return True

    def fill(self, lang: str) -> Dict[str, int]:
        """Puts every missing line into [lang]; safe to run again (only what is missing)."""
        if not self._claim(lang):
            return {"done": 0, "failed": 0}
        all_en = english()
        with self._conn() as conn:
            have = {r[0] for r in conn.execute("SELECT en_hash FROM app_words WHERE lang=? UNION SELECT en_hash FROM"
                                                " app_words_failed WHERE lang=?", (lang, lang))}
        ours = checked(lang)
        todo = [e for e in all_en if _key(e) not in have and e not in ours]
        done = failed = 0
        for i in range(0, len(todo), BATCH):
            batch = todo[i:i + BATCH]
            got = self._ask(lang, batch)
            if not got:  # the model gave nothing (down / out of credit): stop, mark nothing, try on a later ask
                break
            retry = [e for e in batch if not ok(e, got.get(e, ""))][:10]
            for e in retry:  # one more try, alone (10 at most a batch)
                one = self._ask(lang, [e]).get(e, "")
                if ok(e, one):
                    got[e] = one
            now = datetime.now(timezone.utc).isoformat()
            with self._conn() as conn:
                conn.execute("UPDATE app_words_claim SET at=? WHERE lang=?", (now, lang))  # still working
                for e in batch:
                    if ok(e, got.get(e, "")):
                        conn.execute("INSERT OR REPLACE INTO app_words VALUES (?, ?, ?, ?)",
                                     (lang, _key(e), got[e].strip(), now))
                        done += 1
                    else:
                        conn.execute("INSERT OR REPLACE INTO app_words_failed VALUES (?, ?, ?)", (lang, _key(e), now))
                        failed += 1
        print(f"ASKODOX APP WORDS lang={lang} done={done} failed={failed} total={len(all_en)}", flush=True)
        return {"done": done, "failed": failed}

    def _ask(self, lang: str, lines: List[str]) -> Dict[str, str]:
        if not self.write_text:
            return {}
        prompt = (f"Translate these short phone-app screen lines from English into {LANGUAGES[lang]}, in its own "
                  "script, in plain everyday words a shop owner uses. Keep every number, ₹, %, and the words ASKODOX, "
                  "UPI, GST, GSTIN, QR, OTP, SMS, PIN, WhatsApp, KOT, PDF, AI exactly, numbers in 0-9 digits. {0}, {1} ... "
                  "are places for a name, a number or an amount: keep each one as it is, where it belongs in the "
                  "sentence. Speak to the person with respect (the polite \"you\"), as a helpful shop assistant "
                  "would; buttons are short. Use the everyday word, not a bookish one (bill, stock, order, photo stay "
                  "as people say them). Keep it as short as the English. "
                  "Answer ONLY a JSON list of strings, same order, same count.\n" + json.dumps(lines, ensure_ascii=False))
        try:
            raw = self.write_text(prompt) or ""
            start, end = raw.find("["), raw.rfind("]")
            out = json.loads(raw[start:end + 1]) if start >= 0 and end > start else []
        except Exception:
            return {}
        if not isinstance(out, list) or len(out) != len(lines):
            return {}
        return {e: str(t) for e, t in zip(lines, out)}
