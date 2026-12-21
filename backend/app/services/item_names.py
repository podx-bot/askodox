"""Other names of an item: "2 ఛాయ్" finds Tea (owner 2026-12-20, design `docs/designs/item-other-names/` section 7).

Every region / language / state says a thing its own way (చాయ్ / ఛాయ్ / chai / चाय = Tea; ఉల్లిపాయలు / ఉల్లిగడ్డలు /
pyaz = Onion; ఆలు / బంగాళదుంపలు / aloo = Potato). Sound matching (``name_sound``) covers spelling and script; nothing
covered a DIFFERENT word for the same thing. No hand word table (rule ``pos-spoken-orders.md``): three layers instead.

* L1 ``maybe`` -- other names made ONCE per item name by the AI, shared by every shop with that name
  (``item_name_words``). Only OFFERED by the matchers ("ఛాయ్ — టీ నా?"), never added by themselves.
* L2 ``aliases`` -- words THIS shop taught by picking an item for them (``item_name_learned``): matched like the
  item's own name. The same word taught for the same item name by 3+ different owners joins that name's L1 words.
* L3 ``meaning`` -- a word nothing above places: the AI reads it against THIS shop's menu (ids from the menu only).

The shop core is free (rule ``shop-free-core.md``): no AI Credits; app-wide and per-shop daily caps instead.
"""

from __future__ import annotations

import json
import re
import threading
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, Iterable, List, Optional, Sequence

IST = timezone(timedelta(hours=5, minutes=30))

WORDS_PER_DAY = 400  # new item names given other names a day, app-wide (L1)
MEANING_PER_DAY = 3000  # meaning look-ups a day, app-wide (L3)
MEANING_PER_SHOP = 300  # ... and per shop
BATCH = 25
MAX_WORDS = 12
PROMOTE_OWNERS = 3
TRIES = 3
NO_AI_TEMPLATES = {"pharmacy"}  # medicines: a brand / strength is a different thing, only the shop teaches names

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS item_name_words (name_key TEXT PRIMARY KEY, words_json TEXT NOT NULL DEFAULT '[]',"
    " state TEXT NOT NULL DEFAULT 'working', tries INTEGER NOT NULL DEFAULT 0, made_on TEXT NOT NULL DEFAULT '',"
    " updated_at TEXT NOT NULL DEFAULT '')",
    "CREATE TABLE IF NOT EXISTS item_name_learned (business_id TEXT NOT NULL, said_key TEXT NOT NULL,"
    " product_id TEXT NOT NULL, name_key TEXT NOT NULL DEFAULT '', owner TEXT NOT NULL DEFAULT '',"
    " uses INTEGER NOT NULL DEFAULT 1, updated_at TEXT NOT NULL, PRIMARY KEY (business_id, said_key))",
    "CREATE INDEX IF NOT EXISTS idx_item_name_learned_name ON item_name_learned(name_key, said_key)",
    "CREATE TABLE IF NOT EXISTS item_name_calls (day TEXT NOT NULL, scope TEXT NOT NULL, n INTEGER NOT NULL DEFAULT 0,"
    " PRIMARY KEY (day, scope))",
    "CREATE TABLE IF NOT EXISTS item_name_meant (business_id TEXT NOT NULL, said_key TEXT NOT NULL,"
    " ids_json TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY (business_id, said_key))",
)

# Words that mean a count, a unit, an order word, a way of paying or "no": never another name of an item (the
# phone's parser has the same guard, `askodoxCleanItemNames`).
_NOT_NAMES = {
    "cash", "upi", "online", "gpay", "phonepe", "paytm", "due", "credit", "baaki", "baki", "udhar", "క్యాష్", "నగదు",
    "బాకీ", "అప్పు", "कैश", "नकद", "उधार", "no", "not", "stop", "wait", "cancel", "కాదు", "వద్దు", "ఆపు", "లేదు",  # heard-word: ఆపు said is never a name
    "नहीं", "total", "pay", "bill", "బిల్లు", "బిల్", "kg", "kilo", "g", "gram", "grams", "l", "litre", "ml", "pcs",
    "piece", "pieces", "plate", "plates", "pack", "packet", "dozen", "box", "కిలో", "కేజీ", "గ్రాములు", "లీటర్",
    "ప్లేట్", "ముక్క", "ముక్కలు", "ప్యాకెట్", "किलो", "ग्राम", "लीटर", "parcel", "పార్సెల్", "takeaway", "please",
    "add", "remove", "half", "quarter", "అర", "పావు", "one", "two", "three", "ఒక", "ఒకటి", "రెండు", "మూడు", "ek", "do",
    "teen", "char", "एक", "दो", "तीन", "चार", "and", "the", "of", "a", "an",
}
_PUNCT = re.compile(r"[,;:!?.।॥\"“”'’()\[\]{}/\\|]+")


def _now() -> datetime:
    return datetime.now(timezone.utc)


def key(text: Any) -> str:
    """The said words / an item name as one key: lower case, no sentence marks, one space."""
    return " ".join(_PUNCT.sub(" ", str(text or "").lower()).split())[:80]


def name_key(name: Any, name_te: Any = "") -> str:
    return f"{key(name)}|{key(name_te)}"


def clean_words(raw: Any, name: str = "", name_te: str = "") -> List[str]:
    """Usable other names: text with letters, 2-40 long, no digits, no count / unit / pay / "no" word, not the
    item's own name, no repeats."""
    if not isinstance(raw, (list, tuple)):
        return []
    own = {key(name), key(name_te)}
    out: List[str] = []
    for value in raw:
        w = key(value)
        if len(w) < 2 or len(w) > 40 or w in own or w in out or re.search(r"\d", w):
            continue
        parts = w.split()
        if len(parts) > 4 or any(p in _NOT_NAMES for p in parts):
            continue
        out.append(w)
    return out[:MAX_WORDS]


WORDS_PROMPT = """You help shops in India understand what customers call an item. For EACH numbered shop item below,
list the other names people in India commonly say for EXACTLY THE SAME THING: the same thing in other Indian
languages written in their own script (Telugu, Hindi, Tamil, Kannada, Malayalam, Marathi, Bengali, Gujarati, Punjabi,
Odia), the same words in English letters as people type them, regional / colloquial / village names, and the common
English name. Example: Tea -> ఛాయ్, చాయ్, chai, चाय, ಚಹಾ, சாயா, ചായ, চা; Onion -> ఉల్లిపాయలు, ఉల్లిగడ్డలు,
పెద్ద ఉల్లిపాయలు, pyaz, प्याज, vengayam, kanda.

Never give a different product, a brand, a size, a strength, a flavour, a dish made from it or a wider group ("tea"
is not "coffee", "biryani" is not "pulao", "milk" is not "curd"). If the item is a brand, a dish name or a made-up
shop name with no other common names, give []. No numbers. At most {most} names per item, each 1-4 words.

ITEMS:
{items}

Reply with ONE JSON object only: {{"1": ["...", "..."], "2": []}}"""

MEANING_PROMPT = """A person at ONE shop in India said item words (any language, any script, any region, any
spelling). Say which line(s) of THIS SHOP'S MENU each one means: the same thing in another language or a common /
regional name for it (chai / ఛాయ్ = Tea, ఉల్లిగడ్డలు = Onion, aloo = Potato). Never a different thing, never a
guess by letters alone. If it is not on the menu, give [].

MENU (id | name):
{menu}

SAID:
{said}

Reply with ONE JSON object only: {{"1": ["menu id", ...], "2": []}} -- at most 3 ids per line, ids only from the MENU."""


def _json_object(text: str) -> Optional[dict]:
    match = re.search(r"\{.*\}", str(text or ""), re.DOTALL)
    if not match:
        return None
    try:
        value = json.loads(match.group(0))
    except Exception:  # noqa: BLE001
        return None
    return value if isinstance(value, dict) else None


class ItemNames:
    def __init__(self, store: Any, writer: Optional[Callable[[str], str]] = None, *, background: bool = True,
                 clock: Callable[[], datetime] = _now) -> None:
        from app.services.pos_store import schema_once

        self.store = store
        self.writer = writer
        self.background = background
        self.clock = clock
        self._wanted: Dict[str, tuple] = {}  # name_key -> (name, name_te), names to give other names (in memory)
        self._wanted_lock = threading.Lock()
        self._fill_lock = threading.Lock()
        schema_once(store, "item_names", lambda conn: [conn.execute(sql) for sql in SCHEMA])

    # ------------------------------------------------------------------ helpers
    def _day(self) -> str:
        return self.clock().astimezone(IST).date().isoformat()

    def _count(self, conn: Any, scope: str) -> int:
        row = conn.execute("SELECT n FROM item_name_calls WHERE day = ? AND scope = ?", (self._day(), scope)).fetchone()
        return int(row["n"]) if row else 0

    def _spend(self, conn: Any, scope: str, n: int = 1) -> None:
        conn.execute("INSERT INTO item_name_calls (day, scope, n) VALUES (?, ?, ?) ON CONFLICT(day, scope) DO UPDATE"
                     " SET n = n + excluded.n", (self._day(), scope, n))

    @staticmethod
    def _template(conn: Any, business_id: str) -> str:
        try:
            row = conn.execute("SELECT template FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
        except Exception:  # noqa: BLE001
            return ""
        return str(row["template"] or "") if row else ""

    # ------------------------------------------------------------------ attach (read only, every list)
    def attach(self, business_id: str, rows: Sequence[Dict[str, Any]], conn: Any = None) -> Sequence[Dict[str, Any]]:
        """Adds ``aliases`` (this shop taught) and ``maybe`` (AI / other shops) to each item row, in place. Never
        writes: names still without other names are remembered in memory and made in the background."""
        if not rows:
            return rows
        own_conn = conn is None
        conn = conn or self.store._connect()
        try:
            no_ai = self._template(conn, business_id) in NO_AI_TEMPLATES
            taught: Dict[str, List[str]] = {}
            for r in conn.execute("SELECT said_key, product_id FROM item_name_learned WHERE business_id = ?"
                                  " ORDER BY uses DESC, updated_at DESC", (business_id,)):
                taught.setdefault(r["product_id"], []).append(r["said_key"])
            keys = {}
            for row in rows:
                name, te = str(row.get("name") or ""), str(row.get("name_te") or "")
                if not no_ai and not re.search(r"\d", f"{name} {te}") and key(name):
                    keys[name_key(name, te)] = (name, te)
            made: Dict[str, Optional[List[str]]] = {}
            names = list(keys)
            for i in range(0, len(names), 400):
                part = names[i:i + 400]
                for r in conn.execute(f"SELECT name_key, words_json, state FROM item_name_words WHERE name_key IN"
                                      f" ({','.join('?' * len(part))})", part):
                    try:
                        made[r["name_key"]] = json.loads(r["words_json"] or "[]") if r["state"] == "done" else []
                    except Exception:  # noqa: BLE001
                        made[r["name_key"]] = []
        finally:
            if own_conn:
                conn.close()
        missing = {k: v for k, v in keys.items() if k not in made}
        for row in rows:
            name, te = str(row.get("name") or ""), str(row.get("name_te") or "")
            row["aliases"] = clean_words(taught.get(str(row.get("id")), []), name, te)
            row["maybe"] = [w for w in clean_words(made.get(name_key(name, te)) or [], name, te)
                            if w not in row["aliases"]]
        if missing:
            with self._wanted_lock:
                for k, v in missing.items():
                    if len(self._wanted) < 2000:
                        self._wanted.setdefault(k, v)
            self.fill_soon()
        return rows

    # ------------------------------------------------------------------ L1: other names, made once per name
    def fill_soon(self) -> None:
        if self.writer is None:
            return
        if self.background:
            threading.Thread(target=self.fill, name="item-names", daemon=True).start()
        else:
            self.fill()

    def fill(self) -> int:
        """Gives the waiting names their other names, a batch at a time (one filler per process; each name claimed
        in the database first, so two processes never ask twice)."""
        if self.writer is None or not self._fill_lock.acquire(blocking=False):
            return 0
        done = 0
        try:
            while True:
                with self._wanted_lock:
                    batch = list(self._wanted.items())[:BATCH]
                    for k, _ in batch:
                        self._wanted.pop(k, None)
                if not batch:
                    break
                claimed = []
                with self.store._tx() as conn:
                    room = WORDS_PER_DAY - self._count(conn, "words")
                    if room <= 0:
                        break
                    now = self.clock().isoformat()
                    for k, v in batch[:room]:
                        row = conn.execute("SELECT state, tries, made_on FROM item_name_words WHERE name_key = ?",
                                           (k,)).fetchone()
                        if row is None:
                            conn.execute("INSERT OR IGNORE INTO item_name_words (name_key, state, tries, made_on,"
                                         " updated_at) VALUES (?, 'working', 1, ?, ?)", (k, self._day(), now))
                        elif row["state"] == "failed" and row["tries"] < TRIES and row["made_on"] != self._day():
                            conn.execute("UPDATE item_name_words SET state = 'working', tries = tries + 1, made_on = ?,"
                                         " updated_at = ? WHERE name_key = ? AND state = 'failed'", (self._day(), now, k))
                        else:
                            continue
                        claimed.append((k, v))
                    if claimed:
                        self._spend(conn, "words", len(claimed))
                if claimed:
                    done += self._make(claimed)
        finally:
            self._fill_lock.release()
        return done

    def _make(self, claimed: List[tuple]) -> int:
        items = "\n".join(f"{i + 1}. {name}" + (f" / {te}" if te else "") for i, (_, (name, te)) in enumerate(claimed))
        out: Optional[dict] = None
        try:
            out = _json_object(self.writer(WORDS_PROMPT.format(items=items, most=MAX_WORDS)) if self.writer else "")
        except Exception:  # noqa: BLE001 -- the names wait for another day
            out = None
        now = self.clock().isoformat()
        made = 0
        with self.store._tx() as conn:
            for i, (k, (name, te)) in enumerate(claimed):
                words = out.get(str(i + 1)) if out else None
                if words is None:
                    conn.execute("UPDATE item_name_words SET state = 'failed', updated_at = ? WHERE name_key = ?", (now, k))
                    continue
                kept = clean_words(words, name, te)
                conn.execute("UPDATE item_name_words SET words_json = ?, state = 'done', updated_at = ? WHERE name_key = ?",
                             (json.dumps(kept, ensure_ascii=False), now, k))
                made += 1
        print(f"ASKODOX ITEM NAMES: asked={len(claimed)} made={made}", flush=True)
        return made

    # ------------------------------------------------------------------ L2: the shop teaches
    def learn(self, business_id: str, said: str, product_id: str) -> Dict[str, Any]:
        """The person picked ``product_id`` for ``said`` (words the phone did not know). Only the item words are
        kept (1-4 words); the same word picked for another item later replaces it."""
        from app.services.pos_store import PosError

        with self.store._tx() as conn:
            row = conn.execute("SELECT p.name, p.name_te, b.owner_user_id AS owner FROM pos_products p JOIN pos_businesses b"
                               " ON b.id = p.business_id WHERE p.id = ? AND p.business_id = ?",
                               (product_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "product", "No such item in this shop.")
            words = clean_words([said], row["name"], row["name_te"] or "")
            if not words:
                return {"learned": False}
            said_key = words[0]
            nk = name_key(row["name"], row["name_te"] or "")
            now = self.clock().isoformat()
            conn.execute("INSERT INTO item_name_learned (business_id, said_key, product_id, name_key, owner, uses,"
                         " updated_at) VALUES (?, ?, ?, ?, ?, 1, ?) ON CONFLICT(business_id, said_key) DO UPDATE SET"
                         " uses = CASE WHEN product_id = excluded.product_id THEN uses + 1 ELSE 1 END,"
                         " product_id = excluded.product_id, name_key = excluded.name_key, updated_at = excluded.updated_at",
                         (business_id, said_key, product_id, nk, row["owner"] or "", now))
            conn.execute("DELETE FROM item_name_meant WHERE business_id = ? AND said_key = ?", (business_id, said_key))
            owners = conn.execute("SELECT COUNT(DISTINCT owner) AS n FROM item_name_learned WHERE name_key = ? AND"
                                  " said_key = ? AND owner != ''", (nk, said_key)).fetchone()["n"]
            promoted = False
            if owners >= PROMOTE_OWNERS and not re.search(r"\d", f"{row['name']} {row['name_te'] or ''}"):
                got = conn.execute("SELECT words_json FROM item_name_words WHERE name_key = ?", (nk,)).fetchone()
                words_now = json.loads(got["words_json"] or "[]") if got else []
                if said_key not in words_now:
                    words_now = clean_words([*words_now, said_key], row["name"], row["name_te"] or "")
                    if said_key in words_now:  # a full list keeps its first words
                        conn.execute("INSERT INTO item_name_words (name_key, words_json, state, made_on, updated_at)"
                                     " VALUES (?, ?, 'done', ?, ?) ON CONFLICT(name_key) DO UPDATE SET words_json ="
                                     " excluded.words_json, state = 'done', updated_at = excluded.updated_at",
                                     (nk, json.dumps(words_now, ensure_ascii=False), self._day(), now))
                        promoted = True
        return {"learned": True, "said": said_key, "product_id": product_id, "promoted": promoted}

    # ------------------------------------------------------------------ L3: meaning on the spot
    def meaning(self, business_id: str, phrases: Iterable[str], menu: Sequence[Dict[str, Any]]) -> List[Dict[str, Any]]:
        """Which of THIS shop's items each said phrase means ([] = none). A taught word answers at once; a phrase
        asked before is answered from the shop's cache for 7 days; else the AI, within the daily caps."""
        said = []
        for p in phrases:
            k = key(p)
            if k and k not in said:
                said.append(k)
        said = said[:6]
        ids = {str(m.get("id")) for m in menu}
        answer: Dict[str, List[str]] = {}
        ask: List[str] = []
        since = (self.clock() - timedelta(days=7)).isoformat()
        with self.store._connect() as conn:
            for k in said:
                row = conn.execute("SELECT product_id FROM item_name_learned WHERE business_id = ? AND said_key = ?",
                                   (business_id, k)).fetchone()
                if row and row["product_id"] in ids:
                    answer[k] = [row["product_id"]]
                    continue
                row = conn.execute("SELECT ids_json FROM item_name_meant WHERE business_id = ? AND said_key = ? AND at >= ?",
                                   (business_id, k, since)).fetchone()
                if row:
                    answer[k] = [i for i in json.loads(row["ids_json"] or "[]") if i in ids]
                    continue
                ask.append(k)
        if ask and menu and self.writer is not None:
            with self.store._tx() as conn:
                allowed = (self._count(conn, "meaning") < MEANING_PER_DAY
                           and self._count(conn, f"meaning:{business_id}") < MEANING_PER_SHOP)
                if allowed:
                    self._spend(conn, "meaning")
                    self._spend(conn, f"meaning:{business_id}")
            if allowed:
                lines = "\n".join(f"{m['id']} | {str(m.get('name') or '')[:60]}"
                                  + (f" / {m['name_te']}" if m.get("name_te") else "") for m in list(menu)[:200])
                out = None
                try:
                    out = _json_object(self.writer(MEANING_PROMPT.format(
                        menu=lines, said="\n".join(f"{i + 1}. {k}" for i, k in enumerate(ask)))))
                except Exception:  # noqa: BLE001 -- the card shows the shop's items instead
                    out = None
                if out is not None:
                    now = self.clock().isoformat()
                    with self.store._tx() as conn:
                        for i, k in enumerate(ask):
                            got = out.get(str(i + 1))
                            picked = [str(x) for x in got if str(x) in ids][:3] if isinstance(got, list) else []
                            answer[k] = picked
                            conn.execute("INSERT INTO item_name_meant (business_id, said_key, ids_json, at) VALUES"
                                         " (?, ?, ?, ?) ON CONFLICT(business_id, said_key) DO UPDATE SET ids_json ="
                                         " excluded.ids_json, at = excluded.at",
                                         (business_id, k, json.dumps(picked), now))
        return [{"said": k, "ids": answer.get(k, [])} for k in said]


_SERVICES: Dict[str, ItemNames] = {}
_SERVICES_LOCK = threading.Lock()


def service(store: Any, writer: Optional[Callable[[str], str]] = None) -> ItemNames:
    """One per database file (its in-memory wish list and its filler thread are shared)."""
    path = str(getattr(store, "db_path", "") or id(store))
    with _SERVICES_LOCK:
        found = _SERVICES.get(path)
        if found is None:
            found = _SERVICES[path] = ItemNames(store, writer)
        if found.writer is None and writer is not None:
            found.writer = writer
        return found


def writer_of(container: Any) -> Optional[Callable[[str], str]]:
    ai = getattr(container, "universal_ai_assistant_service", None)
    if ai is None or not hasattr(ai, "write_text"):
        return None
    return lambda prompt: ai.write_text(prompt, max_tokens=900)


def alias_words(item: Dict[str, Any]) -> List[str]:
    """The taught names of a menu row (for the server's word matcher)."""
    return [str(w) for w in item.get("aliases") or [] if str(w).strip()]


__all__ = ["ItemNames", "service", "writer_of", "key", "name_key", "clean_words", "alias_words"]
