"""Money study, the live parts (owner 2026-12-07 "merge and continue"): the two things the library could not do alone.

1. ANY LANGUAGE -- a topic card in a language other than Telugu / English is the English card put into that language
   ONCE (one model call), checked for the same shape, and kept in `money_study_i18n` for everyone. No model = the
   English card, labelled not translated.

2. A COMPANY'S OWN NUMBERS (the reel's report card: claim settlement ratio, amount ratio, solvency, complaints ...) --
   looked up live: a web search, then ONE model call that may only copy numbers that really stand in the search
   snippets. Every figure carries its year, its source page and a quote; a figure whose quote is not in its snippet,
   or whose number is not in its quote, is dropped (same rule as finance items' quote-on-page). Kept 30 days in
   `insurer_numbers` for everyone. Never a verdict ("best", "avoid"): the numbers, the year and the source only.
"""
from __future__ import annotations

import json
import re
import sqlite3
import unicodedata
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional

from app.services import money_library

KEEP_DAYS = 30
MISS_DAYS = 1
MAX_NAME = 80
MAX_ROWS = 14
FIGURES: Dict[str, Dict[str, str]] = {
    "csr": {"en": "Claim settlement ratio (count)", "te": "క్లెయిమ్ సెటిల్మెంట్ రేషియో (సంఖ్య)"},
    "amount_ratio": {"en": "Amount settlement ratio (value)", "te": "అమౌంట్ సెటిల్మెంట్ రేషియో (విలువ)"},
    "solvency": {"en": "Solvency ratio (times)", "te": "సాల్వెన్సీ రేషియో (రెట్లు)"},
    "repudiation": {"en": "Claims rejected %", "te": "తిరస్కరించిన క్లెయిమ్స్ %"},
    "pending": {"en": "Claims pending %", "te": "పెండింగ్ క్లెయిమ్స్ %"},
    "incurred_claim_ratio": {"en": "Incurred claim ratio % (health)", "te": "ఇన్‌కర్డ్ క్లెయిమ్ రేషియో % (హెల్త్)"},
    "complaints_per_10k": {"en": "Complaints per 10,000 policies", "te": "10,000 పాలసీలకు ఫిర్యాదులు"},
}
NOTE = {
    "te": "ఈ నంబర్లు వెబ్‌లో వెతికితే దొరికిన పేజీల నుంచి, సంవత్సరంతో సహా. ఖచ్చితమైనవి IRDAI annual "
          "report / కంపెనీ 'public disclosures' లో చూడండి. ఇది సలహా కాదు, ఒక్క నంబర్‌తో నిర్ణయం వద్దు.",
    "en": "Numbers from pages found by a web search, with their year. Confirm in the IRDAI annual report / the "
          "company's 'public disclosures'. Not advice; never decide on one number.",
}
NOTHING = {
    "te": "ఈ కంపెనీ నంబర్లు ఇప్పుడు సరిగా దొరకలేదు. IRDAI annual report లో లేదా కంపెనీ వెబ్‌సైట్‌లోని "
          "'public disclosures' లో చూడండి.",
    "en": "Could not find this company's numbers reliably right now. See the IRDAI annual report or the "
          "company's 'public disclosures' page.",
}
SCHEMA = (
    "CREATE TABLE IF NOT EXISTS money_study_i18n (topic TEXT NOT NULL, lang TEXT NOT NULL, card TEXT NOT NULL,"
    " made_at TEXT NOT NULL, PRIMARY KEY (topic, lang))",
    "CREATE TABLE IF NOT EXISTS insurer_numbers (name_key TEXT PRIMARY KEY, body TEXT NOT NULL, found INTEGER NOT NULL,"
    " fetched_at TEXT NOT NULL)",
)
_LANG = re.compile(r"^[a-z]{2,3}$")


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _json(text: str) -> Any:
    """The first JSON object in a model reply (models sometimes add words around it)."""
    raw = str(text or "")
    start, end = raw.find("{"), raw.rfind("}")
    if start < 0 or end <= start:
        return None
    try:
        return json.loads(raw[start:end + 1])
    except ValueError:
        return None


def _norm(text: str) -> str:
    text = unicodedata.normalize("NFKC", str(text or "")).lower()
    text = text.replace(" ", " ").replace("\xa0", " ")
    return re.sub(r"\s+", " ", re.sub(r"[\"'`“”‘’]", "", text)).strip()


def name_key(name: str) -> str:
    words = re.findall(r"[a-z0-9]+", _norm(name))
    drop = {"insurance", "company", "co", "ltd", "limited", "the", "india", "of", "life", "general", "health"}
    kept = [w for w in words if w not in drop] or words
    return " ".join(kept)[:MAX_NAME]


class MoneyStudyLive:
    def __init__(self, db_path: str, *, write_text: Optional[Callable[..., str]] = None,
                 search: Optional[Callable[[str, int], List[dict]]] = None,
                 clock: Callable[[], datetime] = _now) -> None:
        self.db_path = db_path
        self.write_text = write_text
        self.search = search
        self.clock = clock
        with closing(sqlite3.connect(db_path)) as conn:
            for sql in SCHEMA:
                conn.execute(sql)
            conn.commit()

    # ------------------------------------------------------------------------------------------------ any language
    def card(self, topic: str, lang: str) -> Optional[Dict[str, Any]]:
        """The topic card in ``lang``: te / en from the library; any other language translated once and kept."""
        code = str(lang or "en").lower().split("-")[0].split("_")[0]
        if code in ("te", "en") or not _LANG.match(code):
            return money_library.card(topic, code)
        base = money_library.card(topic, "en")
        if base is None:
            return None
        with closing(sqlite3.connect(self.db_path)) as conn:
            row = conn.execute("SELECT card FROM money_study_i18n WHERE topic = ? AND lang = ?", (topic, code)).fetchone()
        if row:
            try:
                return {**json.loads(row[0]), "language": code, "translated": True}
            except ValueError:
                pass
        made = self._translate(base, code)
        if made is None:
            return {**base, "language": "en", "translated": False}
        with closing(sqlite3.connect(self.db_path)) as conn:
            conn.execute("INSERT OR REPLACE INTO money_study_i18n (topic, lang, card, made_at) VALUES (?,?,?,?)",
                         (topic, code, json.dumps(made, ensure_ascii=False), self.clock().isoformat()))
            conn.commit()
        return {**made, "language": code, "translated": True}

    def groups(self, lang: str, side: str = "") -> List[Dict[str, Any]]:
        """The group + topic titles in ``lang`` (translated once and kept, like a card); English when no model."""
        code = str(lang or "en").lower().split("-")[0].split("_")[0]
        base = money_library.groups("en" if code not in ("te", "en") else code, side)
        if code in ("te", "en") or not _LANG.match(code):
            return base
        every = money_library.groups("en")
        texts = [g["title"] for g in every] + [t["title"] for g in every for t in g["topics"]]
        key = "__groups__"
        with closing(sqlite3.connect(self.db_path)) as conn:
            row = conn.execute("SELECT card FROM money_study_i18n WHERE topic = ? AND lang = ?", (key, code)).fetchone()
        lines: Optional[List[str]] = None
        if row:
            try:
                got = json.loads(row[0])
                lines = got if isinstance(got, list) and len(got) == len(texts) else None
            except ValueError:
                lines = None
        if lines is None:
            lines = self._lines(texts, code)
            if lines is None:
                return base
            with closing(sqlite3.connect(self.db_path)) as conn:
                conn.execute("INSERT OR REPLACE INTO money_study_i18n (topic, lang, card, made_at) VALUES (?,?,?,?)",
                             (key, code, json.dumps(lines, ensure_ascii=False), self.clock().isoformat()))
                conn.commit()
        by = dict(zip(texts, lines))
        return [{**g, "title": by.get(g["title"], g["title"]),
                 "topics": [{**t, "title": by.get(t["title"], t["title"])} for t in g["topics"]]} for g in base]

    @staticmethod
    def _texts(card: Dict[str, Any]) -> List[str]:
        """Every shown text of a card, in a fixed order (the translation must give the same count back)."""
        out = [card["title"], card["note"]]
        for s in card["sections"]:
            out.append(s["title"])
            out.extend(p["text"] for p in s["points"])
        out.extend(p["caption"] for p in card["pictures"])
        out.extend(r["title"] for r in card["related"])
        out.extend(h["label"] for h in card["help"])
        return out

    @staticmethod
    def _put_back(card: Dict[str, Any], texts: List[str]) -> Dict[str, Any]:
        it = iter(texts)
        made = json.loads(json.dumps(card))
        made["title"], made["note"] = next(it), next(it)
        for s in made["sections"]:
            s["title"] = next(it)
            for p in s["points"]:
                p["text"] = next(it)
        for p in made["pictures"]:
            p["caption"] = next(it)
        for r in made["related"]:
            r["title"] = next(it)
        for h in made["help"]:
            h["label"] = next(it)
        return made

    def _translate(self, base: Dict[str, Any], code: str) -> Optional[Dict[str, Any]]:
        lines = self._lines(self._texts(base), code)
        return None if lines is None else self._put_back(base, lines)

    def _lines(self, texts: List[str], code: str) -> Optional[List[str]]:
        """``texts`` put into ``code`` by ONE model call: same count, no empty line, every number kept; else None."""
        if self.write_text is None:
            return None
        from app.api.routes.in_app_assistant import _guide_language

        prompt = ("Translate these lines of an Indian money-learning card into the language below. Simple everyday "
                  "words a shopkeeper understands; keep numbers, ₹ amounts, %, phone numbers, website names and words "
                  "like IRDAI, RBI, KFS, EMI, APR, CIBIL, UPI, OTP exactly. Same number of lines, same order, one "
                  "translation per line. Return ONLY JSON: {\"lines\": [string, ...]}.\n"
                  + _guide_language(code) + "LINES:\n" + json.dumps(texts, ensure_ascii=False))
        try:
            payload = _json(self.write_text(prompt, max_tokens=6000))
        except Exception:
            return None
        lines = payload.get("lines") if isinstance(payload, dict) else None
        if not isinstance(lines, list) or len(lines) != len(texts):
            return None
        lines = [str(x or "").strip() for x in lines]
        if any(not x for x in lines):
            return None
        # Numbers must survive the translation (a changed figure on a money card is worse than English).
        for old, new in zip(texts, lines):
            if sorted(re.findall(r"\d[\d,.]*", old)) != sorted(re.findall(r"\d[\d,.]*", new)):
                return None
        return lines

    # ------------------------------------------------------------------------------------------------ company numbers
    def insurer(self, name: str, lang: str = "en", *, fresh: bool = False) -> Dict[str, Any]:
        lg = "te" if str(lang or "").lower().startswith("te") else "en"
        clean = re.sub(r"\s+", " ", str(name or "")).strip()[:MAX_NAME]
        key = name_key(clean)
        if len(key) < 2:
            return {"found": False, "insurer": clean, "figures": [], "message": NOTHING[lg], "note": NOTE[lg]}
        if not fresh:
            with closing(sqlite3.connect(self.db_path)) as conn:
                row = conn.execute("SELECT body, fetched_at, found FROM insurer_numbers WHERE name_key = ?",
                                   (key,)).fetchone()
            if row:
                try:
                    age = self.clock() - datetime.fromisoformat(row[1])
                except ValueError:
                    age = timedelta(days=KEEP_DAYS + 1)
                # Found numbers are kept 30 days; "nothing found" only a day (the search may have been down).
                if age < (timedelta(days=KEEP_DAYS) if row[2] else timedelta(days=MISS_DAYS)):
                    return self._shown(json.loads(row[0]), lg, kept=True)
        body = self._look_up(clean)
        if body is None:  # nothing could be asked (no search / no model): never cached, never invented
            return {"found": False, "insurer": clean, "figures": [], "message": NOTHING[lg], "note": NOTE[lg]}
        with closing(sqlite3.connect(self.db_path)) as conn:
            conn.execute("INSERT OR REPLACE INTO insurer_numbers (name_key, body, found, fetched_at) VALUES (?,?,?,?)",
                         (key, json.dumps(body, ensure_ascii=False), 1 if body["figures"] else 0,
                          self.clock().isoformat()))
            conn.commit()
        return self._shown(body, lg, kept=False)

    def _look_up(self, name: str) -> Optional[Dict[str, Any]]:
        if self.search is None or self.write_text is None:
            return None
        rows: List[dict] = []
        seen = set()
        for query in (f"{name} claim settlement ratio IRDAI", f"{name} solvency ratio public disclosure",
                      f"{name} amount settlement ratio complaints"):
            try:
                got = self.search(query, 6) or []
            except Exception:
                got = []
            for r in got:
                url = str(r.get("url") or "")
                if url and url not in seen and str(r.get("snippet") or "").strip():
                    seen.add(url)
                    rows.append({"title": str(r.get("title") or "")[:160], "url": url[:400],
                                 "snippet": str(r.get("snippet") or "")[:600]})
        rows = rows[:MAX_ROWS]
        if not rows:
            return {"insurer": name, "kind": "unknown", "figures": [], "sources": []}
        block = "\n".join(f"[S{i}] {r['title']} -- {r['snippet']}" for i, r in enumerate(rows, start=1))
        prompt = (
            "From the search snippets below, copy the published numbers of ONE Indian insurance company. Use ONLY "
            "numbers written in a snippet; never from memory, never estimate, never combine. Return ONLY JSON: "
            "{\"insurer\": string, \"kind\": \"life\"|\"health\"|\"general\"|\"unknown\", \"figures\": [{\"key\": one of "
            + json.dumps(sorted(FIGURES)) + ", \"value\": number, \"year\": string (e.g. FY2024-25, \"\" if the snippet "
            "gives none), \"source\": int (the S number), \"quote\": 5 to 30 words copied EXACTLY from that snippet that "
            "contain the number}]}. Leave out any figure you are not sure belongs to THIS company. Solvency is in "
            "times (1.5 not 150) unless the snippet writes %.\n"
            f"COMPANY: {name}\nSNIPPETS:\n{block}")
        try:
            payload = _json(self.write_text(prompt, max_tokens=900))
        except Exception:
            payload = None
        if not isinstance(payload, dict):
            return None
        figures: List[Dict[str, Any]] = []
        for f in payload.get("figures") or []:
            fig = self._checked(f, rows)
            if fig and not any(g["key"] == fig["key"] and g["year"] == fig["year"] for g in figures):
                figures.append(fig)
        kind = str(payload.get("kind") or "unknown")
        kind = kind if kind in ("life", "health", "general") else "unknown"
        used = sorted({f["source"] for f in figures})
        return {"insurer": str(payload.get("insurer") or name)[:MAX_NAME], "kind": kind, "figures": figures,
                "sources": [{"n": n, "title": rows[n - 1]["title"], "url": rows[n - 1]["url"]} for n in used]}

    @staticmethod
    def _checked(f: Any, rows: List[dict]) -> Optional[Dict[str, Any]]:
        """Keep a figure only when its quote stands in its snippet and its number stands in its quote."""
        if not isinstance(f, dict) or f.get("key") not in FIGURES:
            return None
        try:
            n = int(f.get("source"))
            value = float(f.get("value"))
        except (TypeError, ValueError):
            return None
        if not 1 <= n <= len(rows) or value < 0 or value > 1000:
            return None
        quote = _norm(f.get("quote"))
        if len(quote) < 8 or quote not in _norm(rows[n - 1]["snippet"]):
            return None
        numbers = {float(x.replace(",", "")) for x in re.findall(r"\d+(?:[.,]\d+)?", quote.replace(",", ""))
                   if x.replace(",", "").replace(".", "", 1).isdigit()}
        if not any(abs(value - x) < 0.006 for x in numbers):
            return None
        year = re.sub(r"[^\w\- ]", "", str(f.get("year") or ""))[:12]
        return {"key": f["key"], "value": round(value, 2), "year": year, "source": n, "quote": str(f.get("quote"))[:240]}

    @staticmethod
    def _shown(body: Dict[str, Any], lg: str, *, kept: bool) -> Dict[str, Any]:
        by_n = {s["n"]: s for s in body.get("sources") or []}
        figures = []
        for f in body.get("figures") or []:
            src = by_n.get(f["source"], {})
            figures.append({**f, "label": FIGURES[f["key"]][lg], "source_title": src.get("title", ""),
                            "source_url": src.get("url", "")})
        pictures = []
        for f in figures:
            if f["key"] == "csr" and 0 < f["value"] <= 100:
                pictures.append(money_library.picture(
                    {"kind": "ratio", "num": int(round(f["value"])), "den": 100,
                     "te": f"{body['insurer']}: 100 క్లెయిమ్‌లలో సుమారు {int(round(f['value']))} చెల్లించారు ({f['year'] or 'సంవత్సరం తెలియదు'})",
                     "en": f"{body['insurer']}: about {int(round(f['value']))} of 100 claims paid ({f['year'] or 'year not given'})"},
                    lg))
                break
        found = bool(figures)
        return {"found": found, "insurer": body.get("insurer", ""), "kind": body.get("kind", "unknown"),
                "figures": figures, "pictures": pictures, "kept": kept,
                "message": "" if found else NOTHING[lg], "note": NOTE[lg]}


def service(container: Any) -> MoneyStudyLive:
    """One per process, on the container (search chain + the assistant's plain-text writer)."""
    live = getattr(container, "money_study_live", None)
    if live is not None:
        return live
    from app.api.routes.universal_deals import _web_search

    brain = getattr(container, "universal_ai_assistant_service", None)
    writer = getattr(brain, "write_text", None)
    live = MoneyStudyLive(container.settings.database_path, write_text=writer, search=_web_search(container))
    try:
        container.money_study_live = live
    except Exception:
        pass
    return live
