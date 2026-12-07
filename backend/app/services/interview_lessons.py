"""What one person's interview teaches the next one (owner 2026-12-07).

"If he says there is more, he tells it -- we prepare those questions and answers and keep them, so they help another
user." A need, a question or an "anything else" answer raised in the sign-up interview that OTHERS of the same kind of
business (or anyone, kind ``me``) would also need is written by the model as a GENERAL question + answer (+ the ASKODOX
page that solves it) and kept as an ``interview_lessons`` row (schema resource, Command Center -> Customers).

* one row per kind + question meaning (content words); the same thing raised again only counts one more person;
* never who said it: masked text, people as short hashes; blocked words / long numbers never kept;
* SHARED at once (the owner's "fully automatic" rule); staff Block anything wrong, and it is never used again;
* the next interview of that kind gets the shared rows in its prompt (most raised first) -- the model asks the ones
  that fit and answers from them.
"""
from __future__ import annotations

import hashlib
import re
import time
from typing import Any, Callable, Dict, List, Optional

from app.services import memory_facts
from app.services.answer_corrections import content_words
from app.services.pii_mask import mask_sensitive

RESOURCE = "interview_lessons"
MAX_PER_TURN = 3
MAX_SHOWN = 6
MAX_REFS = 60
_CACHE_SECONDS = 60
_LINK = re.compile(r"https?://\S+|www\.\S+", re.I)
_cache: Dict[str, Any] = {"at": 0.0, "db": None, "rows": []}


def _clean(text: Any, limit: int) -> str:
    line = _LINK.sub("", " ".join(str(text or "").split()))[:limit]
    return mask_sensitive(line).strip()


def _key(kind: str, question: str) -> str:
    return f"{kind}|" + " ".join(sorted(content_words(question)))[:300]


def _ref(user: str) -> str:
    return hashlib.sha256(f"interview-lesson:{user}".encode()).hexdigest()[:10]


def _rows(pf: Any) -> List[Dict[str, Any]]:
    db = getattr(getattr(pf, "repo", None), "db_path", None)
    now = time.monotonic()
    if _cache["db"] == db and now - _cache["at"] < _CACHE_SECONDS:
        return _cache["rows"]
    rows = []
    try:
        for row in pf.list(RESOURCE, limit=2000):
            if row.get("archived"):
                continue
            rows.append({"id": row["id"], "status": row.get("status"), **(row.get("data") or {})})
    except Exception:
        rows = []
    _cache.update(at=now, db=db, rows=rows)
    return rows


def clear_cache() -> None:
    _cache.update(at=0.0, db=None, rows=[])


def learn(pf: Any, user: str, raw: Any, *, kinds: List[str], language: str = "",
          page_ok: Optional[Callable[[str], bool]] = None) -> int:
    """The model's ``learn`` list from one answer -> rows (new, or one more person on an old one). Returns how many."""
    saved = 0
    for item in (raw if isinstance(raw, list) else [])[:MAX_PER_TURN]:
        if not isinstance(item, dict):
            continue
        kind = str(item.get("for") or "").strip().lower()
        if kind not in kinds and kind != "me":
            continue
        if memory_facts._blocked(str(item.get("question") or "")) or memory_facts._blocked(str(item.get("answer") or "")):
            continue  # a number / blocked word in the raw words: never kept, not even masked
        question = _clean(item.get("question"), 200)
        answer = _clean(item.get("answer"), 500)
        action = str(item.get("action") or "").strip().lower()
        if page_ok is not None and action and not page_ok(action):
            action = ""
        if len(question) < 8 or len(answer) < 4 or memory_facts._blocked(question) or memory_facts._blocked(answer):
            continue
        key = _key(kind, question)
        if key.endswith("|"):
            continue
        ref = _ref(user)
        hit = next((r for r in _rows(pf) if r.get("key") == key), None)
        try:
            if hit is None:
                pf.create(RESOURCE, {"summary": question[:90], "kind": kind, "question": question, "answer": answer,
                                     "action": action, "users": 1, "key": key, "user_refs": ref,
                                     "language": str(language or "")[:10]}, actor="agent:interview")
            else:
                refs = [r for r in str(hit.get("user_refs") or "").split(",") if r]
                if ref in refs:
                    continue
                refs = (refs + [ref])[-MAX_REFS:]
                pf.update(RESOURCE, hit["id"], {"users": int(hit.get("users") or 0) + 1, "user_refs": ",".join(refs)},
                          actor="agent:interview")
            saved += 1
        except Exception as error:  # a lesson is a bonus; the talk never fails for it
            print(f"ASKODOX INTERVIEW LESSON: save failed error={type(error).__name__}", flush=True)
        clear_cache()
    if saved:
        print(f"ASKODOX INTERVIEW LESSON: saved={saved}", flush=True)
    return saved


def for_kinds(pf: Any, kinds: List[str], *, limit: int = MAX_SHOWN) -> List[Dict[str, Any]]:
    """Shared lessons for these business kinds + the personal side, most raised first."""
    want = set(kinds) | {"me"}
    rows = [r for r in _rows(pf) if r.get("status") == "SHARED" and r.get("kind") in want]
    rows.sort(key=lambda r: -int(r.get("users") or 0))
    return rows[:limit]


def prompt_lines(rows: List[Dict[str, Any]]) -> str:
    if not rows:
        return "- (none yet)"
    return "\n".join(f"- [{r.get('kind')}] {r.get('question')} -> {r.get('answer')}"
                     + (f" (page: {r['action']})" if r.get("action") else "") for r in rows)
