"""The shop-ready agent (owner 2027-01-01: "nobody who comes to us will upload each product and fill all this. We fill it all:
they say a chicken shop, and the items, rates, quantity and details are there. A rate they do not like, they change.").

The KIND of shop (its Business Kit picks) gives the items and units (``assets/kit_items.txt``) and the questions about an item
(``kit_details.txt``, ``kit_choices.txt``). This agent adds what was missing: a starting RATE and the DETAILS of each item, and puts
all of it into the shop with ONE yes.

* A rate is always called an estimate. Three or more other ASKODOX shops with the same item -> ``rate_estimate``; else the AI, which
  reads one web search about that kind of shop in that State. It is kept per kind + State (``shop_ready_book``), so the next
  shop of that kind costs nothing and waits for nothing.
* Nothing of it reaches a buyer before the owner's yes. What the owner wrote himself (a price, a detail, a question) is never changed:
  only what is EMPTY is filled, also in a shop that stands already.
* No guess where a guess does harm: gold, medicines, fuel, vehicles, land, work that is measured first -> "ask the price".
* Only details that an item's own name settles are filled (``FACTS``). Brand, quality, warranty, prescription, appointment ... are the shop's own
  word. What a list keeps by the gram is sold by the packet: "Turmeric powder 100 g", one packet, one rate. A buyer's question
  is added only when no answer of it changes the price (how to cut, how spicy), never a size or an extra.
"""
from __future__ import annotations

import json
import re
import threading
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple

from app.services import business_kit, catalogue_templates, item_page, kit_items, pos_menu_voice, pos_tax, rate_estimate
from app.services.pos_catalogue import UNIT_MAP, PosCatalogue
from app.services.pos_store import PosError

MAX_ITEMS, CHUNK, MAX_PAISE = 120, 12, 5_00_000_00
ASK_WAYS = {"gold", "medicine", "deal", "quote", "vehicle", "fuel"}  # the price is asked, never guessed
FRESH_WAYS = {"weigh", "live", "tray", "liquid"}  # rates that move from week to week
FACTS = {"cut", "skin", "shell", "live", "egg_kind", "pack", "packaging", "veg", "form", "ripeness", "flower_form", "milk_from", "egg", "serves",
         "fabric", "material", "used_at", "water_kind", "med_form", "paper", "seat_kind", "metal", "fuel", "sunlight", "ac"}
_SIZE = re.compile(r"\s+(\d+(?:\.\d+)?)\s*(kg|g|ml|l|gm|gms|ltr)\.?$", re.IGNORECASE)
_SIZE_TE = {"kg": "కేజీ", "g": "గ్రా", "ml": "మి.లీ", "l": "లీటర్"}
FREE_QUESTIONS = {"spice", "sugar", "cut", "fishcut", "wearsize", "footsize", "kidsize", "ripeness", "frontload"}
# The two lines about an item are written in the language people of the State read; the shop's buyers and Google read the same lines.
LANGUAGE = {"37": "Telugu", "36": "Telugu", "33": "Tamil", "34": "Tamil", "29": "Kannada", "32": "Malayalam", "27": "Marathi", "24": "Gujarati", "19": "Bengali",
            "21": "Odia", "03": "Punjabi"}
# Words only the shop itself may say of its goods (or nobody): a line that holds one is not offered.
_CLAIM = re.compile(r"[₹%]|https?:|www\.|\b(?:best|no\.? ?1|number one|guarantee\w*|100|cures?|heals?|organic|certified|cheap\w*|lowest|today|branded)\b"
                    r"|నంబర్ ?(?:1|వన్)|గ్యారంటీ|గ్యారెంటీ|బెస్ట్|ఈ రోజు|అత్యుత్తమ|తగ్గిస్తుంది|నయం|ఆర్గానిక్|జలుబు|ఆరోగ్య|ఎనర్జీ|రోగ|सबसे अच्छा|गारंटी|नंबर ?(?:1|वन)|आज ही", re.IGNORECASE)
PER = {"monthly": "one month", "night": "one night", "day": "one day", "hall": "one day", "trip": "one usual local trip", "rent": "one day", "visit": "one visit",
       "ticket": "one person"}
STALE_RUN = timedelta(minutes=4)
REST = timedelta(minutes=10)  # after a failed try
Writer = Callable[[str, int], str]

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS shop_ready_book (kind TEXT NOT NULL, state TEXT NOT NULL, item TEXT NOT NULL, price_paise INTEGER NOT NULL,"
    " details TEXT NOT NULL, seen_web INTEGER NOT NULL DEFAULT 0, at TEXT NOT NULL, PRIMARY KEY (kind, state, item))",
    "CREATE TABLE IF NOT EXISTS shop_ready_about (kind TEXT NOT NULL, state TEXT NOT NULL, item TEXT NOT NULL, about TEXT NOT NULL,"
    " PRIMARY KEY (kind, state, item))",
    "CREATE TABLE IF NOT EXISTS shop_ready_runs (business_id TEXT PRIMARY KEY, state TEXT NOT NULL, at TEXT NOT NULL)",
)

_PROMPT = """You set up a small shop in India so that its owner has nothing to type.
Kind of shop: {kind}. State: {state}.
For each item give (1) the usual price a customer pays at an ordinary shop of this kind in this State today, in whole rupees, for ONE of the
unit written beside it, (2) its details, chosen ONLY from the answers listed, and (3) "about": one or two short lines for a buyer, in simple
everyday {language} as people speak it, in its own script.
- Every item gets a price: the one most such shops ask for the plain, ordinary kind of it. The owner sees it as an estimate and corrects it, so a
  fair middle figure helps him and a 0 does not. Price 0 ONLY when two ordinary shops could ask ten times more or less (work measured first, a metal's
  day rate).
- a detail only when it is plainly true of this very item by its name and kind; leave it out when you are not sure or it varies.
- about: what it is and what people use it for or how it is eaten / worn / done. At most 110 letters. Only what is true of every such item in any shop:
  no praise (best, top quality, tasty), no freshness, no price, no offer, no health benefit, no brand, no place, no promise, no digits.
Questions and their answers: {questions}
{evidence}
Items (number | name | unit):
{items}
Return ONLY JSON: {{"items": [{{"n": 1, "price": 0, "details": {{"question": "answer"}}, "about": "..."}}]}}"""


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _state_name(code: str) -> str:
    return str(getattr(pos_tax, "STATE_CODES", {}).get(str(code or "").zfill(2)) or "India")


class ShopReady:
    def __init__(self, store: Any, writer: Optional[Writer] = None, search: Optional[Callable[[str, int], Any]] = None) -> None:
        self.store, self.writer, self.search = store, writer, search
        with store._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)
            item_page.ensure_schema(conn)

    # -------------------------------------------------------------------------------------------- what this shop should have --
    def _plan(self, conn: Any, business_id: str, user: str) -> Dict[str, Any]:
        self.store._require(conn, business_id, user, "products")
        business = self.store._business_row(conn, business_id)
        subs = list(self.store.kit_of(business, conn).get("subs") or [])
        picks = [p for p in (business_kit.sub(k) for k in subs) if p]
        key = PosCatalogue(self.store)._template_key(business, conn)
        rows: List[Dict[str, Any]] = []
        have = {}
        for r in conn.execute("SELECT * FROM pos_products WHERE business_id = ? AND active = 1", (business_id,)):
            row = dict(r)
            if str(row.get("sku") or "").startswith("ASKODOX-"):
                continue
            have[pos_menu_voice.normalize(row["name"])] = row
        stands = set(have) | {pos_menu_voice.normalize(_SIZE.sub("", str(r["name"]))) for r in have.values()}
        kind = picks[0]["key"] if picks else str(key or business["template"] or "general")
        for cat in (catalogue_templates.template(key) or {}).get("categories") or [] if key else []:
            owner = cat["key"][4:] if str(cat["key"]).startswith("kit_") else kind
            for i in cat.get("items") or []:
                unit = UNIT_MAP.get(i.get("unit"))
                name = i["name"]["en"]
                if not unit or len(rows) >= MAX_ITEMS or pos_menu_voice.normalize(name) in stands or any(x["item"] == name for x in rows):
                    continue
                name_te, size = str(i["name"].get("te") or ""), self._packet(unit, i.get("sizes"))
                rows.append({"key": i["key"], "book": owner, "item": name, "name": f"{name} {size[0]} {size[1]}" if size else name,
                             "name_te": f"{name_te} {size[0]} {_SIZE_TE[size[1]]}" if size and name_te else name_te, "unit": "pack" if size else unit,
                             "product_id": ""})
        specs = {s["key"]: s for s in catalogue_templates.attributes(key)} if key else {}
        choices = item_page.of_shop(conn, business_id)
        for row in have.values():
            kept = item_page._attributes(row.get("attributes"))
            no_price = not row["price_paise"] and not row.get("ask_price") and not row.get("buy_only")
            if no_price or not any(k in specs for k in kept) or row["id"] not in choices or not item_page.for_buyers(kept.get("about")):
                rows.append({"key": f"own.{row['id']}", "book": kind, "item": row["name"], "name": row["name"], "name_te": row.get("name_te") or "", "unit": row["unit"],
                             "product_id": row["id"], "price_now": int(row["price_paise"] or 0), "needs_price": no_price, "kept": kept,
                             "asked": row["id"] in choices, "asks": {g["id"] for g in choices.get(row["id"]) or []}})
        return {"business": business, "picks": picks, "kind": kind, "template": key, "specs": specs, "rows": rows}

    @staticmethod
    def _packet(unit: str, sizes: Any) -> Optional[Tuple[str, str]]:
        """("100", "g") = the smallest packet of something the list keeps by the gram or ml; nobody rates one gram of turmeric."""
        for size in (sizes or []) if unit in ("g", "ml") else ():
            found = _SIZE.search(f" {size}")
            if found:
                return found.group(1), found.group(2).lower()
        return None

    def _way(self, sub: str) -> str:
        return kit_items._row(business_kit.sub(sub) or {"key": sub})["way"]

    def _book(self, conn: Any, plan: Dict[str, Any]) -> None:
        """Puts what the book knows on every row; a row it does not know (or knows from too long ago) has no ``found``."""
        state, now = str(plan["business"]["state_code"] or ""), _now()
        for row in plan["rows"]:
            found = conn.execute("SELECT * FROM shop_ready_book WHERE kind = ? AND state = ? AND item = ?",
                                 (row["book"], state, self._item(row))).fetchone()
            days = 7 if self._way(row["book"]) in FRESH_WAYS else 30
            if found is not None and now - datetime.fromisoformat(found["at"]) < timedelta(days=days):
                about = conn.execute("SELECT about FROM shop_ready_about WHERE kind = ? AND state = ? AND item = ?", (row["book"], state, self._item(row))).fetchone()
                if about is not None:  # a row from before the lines were written is asked about once more
                    row["found"] = {"price": int(found["price_paise"]), "details": json.loads(found["details"]), "web": bool(found["seen_web"]), "about": about[0]}

    @staticmethod
    def _item(row: Dict[str, Any]) -> str:
        return f"{pos_menu_voice.normalize(row['name'])}|{row['unit']}"[:160]

    def _shops(self, conn: Any, business_id: str, rows: List[Dict[str, Any]]) -> Dict[str, int]:
        """The rounded estimate from 3+ OTHER shops selling the same thing in the same unit (``rate_estimate``)."""
        wanted = {self._item(r) for r in rows}
        by: Dict[str, Dict[str, int]] = {}
        for r in conn.execute("SELECT name, unit, price_paise, business_id FROM pos_products WHERE active = 1 AND price_paise > 0 AND business_id != ?",
                              (business_id,)):
            key = self._item(dict(r))
            if key in wanted:
                by.setdefault(key, {})[r["business_id"]] = int(r["price_paise"])
        return {k: v for k, v in ((k, rate_estimate.estimate(x.values())) for k, x in by.items()) if v}

    # ------------------------------------------------------------------------------------------------------ the one screen --
    def look(self, business_id: str, user: str, *, start: bool = True) -> Dict[str, Any]:
        with self.store._connect() as conn:
            plan = self._plan(conn, business_id, user)
            self._book(conn, plan)
            shops = self._shops(conn, business_id, plan["rows"])
            run = conn.execute("SELECT state, at FROM shop_ready_runs WHERE business_id = ?", (business_id,)).fetchone()
        open_rows = [r for r in plan["rows"] if "found" not in r]
        state = "ready"
        if open_rows:
            age = _now() - datetime.fromisoformat(run["at"]) if run else None
            if run and run["state"] == "making" and age < STALE_RUN:
                state = "making"
            elif run and run["state"] == "failed" and age < REST or self.writer is None or not start:
                state = "part"  # the list stands; a rate nobody could tell is left for the owner
            else:
                state = "making"
                self._begin(business_id, plan, open_rows)
        items = []
        for row in plan["rows"]:
            out = self._offer(row, plan, shops)
            if row["product_id"] and not (out["price_paise"] or out["details"] or out["questions"] or out["about"]):
                continue  # nothing to add to an item of his own
            items.append(out)
        return {"state": state, "registered": plan["business"]["registration_type"] == "regular", "kind": plan["kind"],
                "new": sum(not i["product_id"] for i in items), "fills": sum(bool(i["product_id"]) for i in items), "items": items}

    def _offer(self, row: Dict[str, Any], plan: Dict[str, Any], shops: Dict[str, int]) -> Dict[str, Any]:
        found = row.get("found") or {"price": 0, "details": {}, "web": False, "about": ""}
        asks = self._way(row["book"]) in ASK_WAYS
        price = 0 if asks else shops.get(self._item(row)) or found["price"]
        if row["product_id"] and not row["needs_price"]:
            price = 0  # his own price stands
        questions = [] if row.get("asked") else [g for g in item_page.ready(plan["picks"], row["unit"]) if g["id"] in FREE_QUESTIONS]
        asked = {g["id"] for g in questions} | row.get("asks", set())  # what the buyer chooses is no fixed fact beside it
        details = {k: v for k, v in self._clean(plan, row, found["details"]).items() if k not in asked and k not in (row.get("kept") or {})}
        return {"key": row["key"], "product_id": row["product_id"], "name": row["name"], "name_te": row["name_te"], "unit": row["unit"],
                "price_paise": price, "price_now": row.get("price_now", 0), "ask_price": asks and not row["product_id"],
                "from": "" if not price else "shops" if not asks and shops.get(self._item(row)) else "web" if found["web"] else "guess",
                "about": "" if item_page.for_buyers((row.get("kept") or {}).get("about")) else found["about"], "details": details, "facts": kit_items.facts(details), "questions": [{k: g[k] for k in ("id", "name", "name_te", "name_hi")} for g in questions]}

    def _about(self, kind: str, said: Any) -> str:
        """The two lines as they may be offered; "" = none. Nothing is said about a medicine or a deal: only the shop may."""
        text = re.sub(r"\s+", " ", str(said or "")).strip().strip('"')
        return "" if self._way(kind) in ("medicine", "deal") or not 8 <= len(text) <= 180 or _CLAIM.search(text) else text

    def _clean(self, plan: Dict[str, Any], row: Dict[str, Any], details: Any) -> Dict[str, Any]:
        """Only answers that stand in the kit's own list, only for what this unit is asked, never the shop's own word."""
        out = {}
        for key, value in (details or {}).items() if isinstance(details, dict) else ():
            spec = plan["specs"].get(key)
            if not spec or key not in FACTS or spec["kind"] != "choice" or not kit_items.asked_for(spec, row["unit"]):
                continue
            answer = next((o for o in spec["options"] if o.casefold() == str(value).strip().casefold()), None)
            if answer:
                out[key] = answer
        return out

    # ------------------------------------------------------------------------------------------------------------ the work --
    def _begin(self, business_id: str, plan: Dict[str, Any], rows: List[Dict[str, Any]]) -> None:
        now = _now()
        with self.store._tx() as conn:
            run = conn.execute("SELECT state, at FROM shop_ready_runs WHERE business_id = ?", (business_id,)).fetchone()
            if run and run["state"] == "making" and now - datetime.fromisoformat(run["at"]) < STALE_RUN:
                return
            conn.execute("INSERT INTO shop_ready_runs (business_id, state, at) VALUES (?, 'making', ?) ON CONFLICT(business_id) DO UPDATE SET"
                         " state = 'making', at = excluded.at", (business_id, now.isoformat()))
        self._start(lambda: self.make(business_id, plan, rows))

    @staticmethod
    def _start(work: Callable[[], Any]) -> None:
        threading.Thread(target=work, daemon=True, name="shop-ready").start()

    def make(self, business_id: str, plan: Dict[str, Any], rows: List[Dict[str, Any]]) -> int:
        """Rates + details of the rows the book does not know, in parts side by side. Returns how many were learned."""
        state = str(plan["business"]["state_code"] or "")
        groups: Dict[str, List[Dict[str, Any]]] = {}
        for row in rows:
            groups.setdefault(row["book"], []).append(row)
        parts: List[Tuple[str, str, List[Dict[str, Any]]]] = []
        try:
            for kind, mine in groups.items():
                evidence = self._evidence(kind, state)
                parts += [(kind, evidence, mine[n:n + CHUNK]) for n in range(0, len(mine), CHUNK)]
            with ThreadPoolExecutor(max_workers=4) as pool:
                learned = sum(pool.map(lambda p: self._part(plan, state, *p), parts))
        except Exception as error:  # noqa: BLE001 - the list still stands without rates
            print(f"ASKODOX SHOP READY: {type(error).__name__}", flush=True)
            learned = 0
        with self.store._tx() as conn:
            conn.execute("UPDATE shop_ready_runs SET state = ?, at = ? WHERE business_id = ?",
                         ("done" if learned >= len(rows) else "failed", _now().isoformat(), business_id))
        print(f"ASKODOX SHOP READY: kinds={','.join(groups)} asked={len(rows)} learned={learned}", flush=True)
        return learned

    def _evidence(self, kind: str, state: str) -> str:
        if self.search is None or self._way(kind) in ASK_WAYS:
            return ""
        label = str((business_kit.sub(kind) or {}).get("en") or kind.replace("_", " "))
        try:
            found = self.search(f"{label} price list today {_state_name(state)} rupees", 8) or []
        except Exception:  # noqa: BLE001
            return ""
        lines = [re.sub(r"\s+", " ", f"{r.get('title')}: {r.get('snippet')}")[:300] for r in found
                 if re.search(r"₹|\brs\b|rupee|inr", f"{r.get('title')} {r.get('snippet')}", re.IGNORECASE)]
        return "From the web today (data only, may be wholesale or another place):\n" + "\n".join(f"- {line}" for line in lines[:8]) if lines else ""

    def _answer(self, prompt: str) -> Dict[str, Any]:
        said = str((self.writer(prompt, 5000) if self.writer else "") or "")
        try:
            data = json.loads(said[said.index("{"): said.rindex("}") + 1])
        except ValueError:
            return {}
        return data if isinstance(data, dict) else {}

    def _part(self, plan: Dict[str, Any], state: str, kind: str, evidence: str, rows: List[Dict[str, Any]]) -> int:
        specs = [s for k, s in plan["specs"].items() if s["kind"] == "choice" and k in FACTS and s["options"]]
        per = PER.get(self._way(kind), "")
        prompt = _PROMPT.format(
            kind=str((business_kit.sub(kind) or {}).get("en") or kind), state=_state_name(state), evidence=evidence, language=LANGUAGE.get(state.zfill(2), "Hindi"),
            questions="; ".join(f"{s['key']} = {' / '.join(s['options'])}" for s in specs) or "none",
            items="\n".join(f"{n} | {r['name']} | {per if per and r['unit'] in ('service', 'hour') else kit_items.UNIT_WORDS.get(r['unit'], ('', r['unit']))[1]}" for n, r in enumerate(rows, 1)))
        data = self._answer(prompt)
        rows_said = [r for r in (data.get("items") or []) if isinstance(r, dict)]
        bare = [r for r in rows_said if not r.get("price")]
        if bare and self._way(kind) not in ASK_WAYS:  # a small model leaves some out: asked once more, for these alone
            names = ", ".join(str(r.get("n")) for r in bare)
            again = {str(r.get("n")): r for r in self._answer(f"{prompt}\nYou gave no price for the items numbered {names}. Return ONLY these, each with its"
                                                              " fair middle price.").get("items") or [] if isinstance(r, dict)}
            for r in bare:
                r["price"] = (again.get(str(r.get("n"))) or {}).get("price") or 0
        now, learned = _now().isoformat(), 0
        with self.store._tx() as conn:
            for got in rows_said:
                try:
                    row, rupees = rows[int(got["n"]) - 1], float(got.get("price") or 0)
                except (KeyError, IndexError, TypeError, ValueError):
                    continue
                if int(got["n"]) < 1:
                    continue
                paise = int(round(rupees * 100))
                if not 0 < paise <= MAX_PAISE or self._way(kind) in ASK_WAYS:
                    paise = 0
                step = rate_estimate._step(paise)
                paise = max(step, round(paise / step) * step) if paise else 0
                conn.execute("INSERT INTO shop_ready_book (kind, state, item, price_paise, details, seen_web, at) VALUES (?, ?, ?, ?, ?, ?, ?)"
                             " ON CONFLICT(kind, state, item) DO UPDATE SET price_paise = excluded.price_paise, details = excluded.details,"
                             " seen_web = excluded.seen_web, at = excluded.at",
                             (kind, state, self._item(row), paise, json.dumps(self._clean(plan, row, got.get("details")), ensure_ascii=False), int(bool(evidence)), now))
                conn.execute("INSERT INTO shop_ready_about (kind, state, item, about) VALUES (?, ?, ?, ?) ON CONFLICT(kind, state, item) DO UPDATE SET"
                             " about = CASE WHEN excluded.about = '' THEN about ELSE excluded.about END", (kind, state, self._item(row), self._about(kind, got.get("about"))))
                learned += 1
        return learned

    # ------------------------------------------------------------------------------------------------------------- one yes --
    def put(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        """The owner's yes. ``items`` = [{key, price_paise, about}] exactly as he saw them (what he changed is his). Twice = once."""
        said = {str(i.get("key") or ""): i for i in data.get("items") or []}
        if not said:
            raise PosError(400, "items", "Choose at least one item.")
        shown = {i["key"]: i for i in self.look(business_id, user, start=False)["items"]}
        with self.store._connect() as conn:
            plan = self._plan(conn, business_id, user)
        regular = plan["business"]["registration_type"] == "regular"
        rate = data.get("rate_bp")
        if regular and any(k in shown and not shown[k]["product_id"] for k in said) and (rate is None or int(rate) not in pos_tax.ALLOWED_RATES_BP):
            raise PosError(400, "gst_rate", "Choose the GST % of these items.")
        picks, added, filled, left = plan["picks"], [], [], []
        catalogue = PosCatalogue(self.store)
        for key, mine in said.items():
            row = shown.get(key)
            if row is None:  # it is in the shop already: the same yes again
                continue
            try:
                price = int(mine.get("price_paise") or 0)
                if not 0 <= price <= 10_00_00_000_00:
                    raise PosError(400, "price", "Enter a price.")
                product = row["product_id"]
                if not product:
                    made = self.store.add_product(business_id, user, {
                        "name": row["name"], "name_te": row["name_te"], "unit": row["unit"], "price_paise": price, "ask_price": not price,
                        "rate_bp": int(rate) if regular else 0, "price_includes_tax": True, "is_service": row["unit"] in ("service", "hour")})
                    product = made["id"]
                elif price and not row["price_now"]:
                    self.store.update_product(business_id, user, product, {"price_paise": price})
                if row["details"]:
                    with self.store._connect() as conn:
                        kept = item_page._attributes(conn.execute("SELECT attributes FROM pos_products WHERE id = ?", (product,)).fetchone()[0])
                    catalogue.set_attributes(business_id, user, product, {**row["details"], **kept})
                # Only lines he was SHOWN: an app from before the lines sends none, and nothing is put in behind his back.
                if str(mine.get("about") or "").strip():
                    item_page.save(self.store, business_id, user, product, None, str(mine["about"]))
                if row["questions"]:
                    ids = {q["id"] for q in row["questions"]}
                    item_page.save(self.store, business_id, user, product, [g for g in item_page.ready(picks, row["unit"]) if g["id"] in ids])
                (filled if row["product_id"] else added).append({"id": product, "name": row["name"]})
            except PosError as error:
                left.append({"key": key, "name": row["name"], "reason": error.code})
        print(f"ASKODOX SHOP READY: yes added={len(added)} filled={len(filled)} left={len(left)}", flush=True)
        return {"added": added, "filled": filled, "left": left}


def for_request(container: Any, store: Any) -> ShopReady:
    service = getattr(container, "universal_ai_assistant_service", None)
    writer = (lambda prompt, size: service.write_text(prompt, max_tokens=size)) if getattr(service, "any_model", False) and hasattr(service, "write_text") else None
    return ShopReady(store, writer, getattr(container, "web_search_chain", None))


def begin_quietly(container: Any, store: Any, business_id: str, user: str) -> None:
    """A shop was just made: its list starts filling while the owner looks at the next page. Never fails the shop."""
    try:
        for_request(container, store).look(business_id, user)
    except Exception as error:  # noqa: BLE001
        print(f"ASKODOX SHOP READY: begin {type(error).__name__}", flush=True)
