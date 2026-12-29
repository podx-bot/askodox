"""OFFER NOTIFICATIONS MADE BY ASKODOX (owner 2026-12-22 "Yes" on the picture; docs/designs/offer-notices/).

``notice_broadcast`` sends a paid notification; this file does the work before and after it, so the shop owner only says
yes / change / no:

* ``home``   -- ONE card for the shop's Home: the result of the last offer, an offer worth telling, or (nobody to tell)
                "send your shop link". Nothing else.
* ``draft``  -- the whole notification, ready: words, picture, who, how many, price. From the shop's OWN records (an offer
                the owner set, a price they lowered, a new item, what sells) or from the owner's own words. A discount, a
                "today only" or a count that is not in the records is never written.
* ``result`` -- reached / opened / orders placed by people who opened it.
* ``received`` -- the offers this person got (Updates page).

No category code: every shop with priced items works the same.
"""
from __future__ import annotations

import json
import re
import sqlite3
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple

from app.services.notice_broadcast import IST, MAX_BODY, MAX_TITLE, NoticeBroadcast, NoticeError, clean_text
from app.services.how_many import how_many

RADII = (3, 5, 10)
ENOUGH = 50            # people: stop widening the circle here
RESULT_HOURS = 3       # an offer's result is told this long after it went
RESULT_DAYS = 3        # orders are counted, and the card shown, for this long
KEEP_DAYS = 180
PICTURE_DAYS = 60  # the picture alone: people see the offers of the last 30 days (full audit 2026-12-28)
SAME_DAYS = 7          # the same item is not proposed again within a week of being sent
ANSWERS = ("yes", "edit", "no")
CARDS = ("offer", "result", "grow")
ORDER_PREFIX = "ASKODOX-ORDER:"
DEAD_ORDER = ("cancelled", "rejected", "declined", "awaiting_pay")

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS notice_asks (id INTEGER PRIMARY KEY AUTOINCREMENT, user_id TEXT NOT NULL,"
    " business_id TEXT NOT NULL, card TEXT NOT NULL, ref TEXT NOT NULL, answer TEXT NOT NULL, at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS notice_asks_shop ON notice_asks (business_id, card, at)",
)

_UNIT = {  # what a price is for, when it is not one piece
    "te": {"kg": "కిలో", "g": "గ్రాము", "l": "లీటర్", "ml": "ml", "m": "మీటర్", "dozen": "డజను", "box": "బాక్స్",
           "plate": "ప్లేట్", "hour": "గంట", "pack": "ప్యాక్"},
    "hi": {"kg": "किलो", "g": "ग्राम", "l": "लीटर", "ml": "ml", "m": "मीटर", "dozen": "दर्जन", "box": "बॉक्स",
           "plate": "प्लेट", "hour": "घंटा", "pack": "पैक"},
    "en": {"kg": "kg", "g": "g", "l": "litre", "ml": "ml", "m": "metre", "dozen": "dozen", "box": "box",
           "plate": "plate", "hour": "hour", "pack": "pack"},
}

_PROMPT = """A shop owner wants to send ONE offer notification to people near the shop. Write it from the owner's own words.
Shop: {shop}
The shop's items and prices:
{items}
The owner's words: "{words}"

Rules: write in the language and script of the owner's words. "title" = the offer itself, at most 45 letters. "body" = one
short line, at most 100 letters. Use ONLY facts in the owner's words or in the item list: never add a price, a
discount, a date, "today only", "limited" or a number that is not there. No links, no phone numbers.
"want" = what the words mean: "offer" (they say what to tell people), "send" (only: yes, send it), "no" (only: no, leave
it), "question" (they ask something, or it is not about an offer).
Answer with JSON only: {{"want": "offer", "title": "...", "body": "...", "item": "<the item's name exactly as in the list, or empty>"}}"""


def rupees(paise: int) -> str:
    whole, rest = divmod(int(paise), 100)
    return f"₹{whole:,}" + (f".{rest:02d}" if rest else "")


def _numbers(text: Any) -> set:
    return {d.replace(",", "") for d in re.findall(r"\d[\d,]*", str(text))}


def _percents(text: Any) -> set:
    return _numbers(" ".join(re.findall(r"\d[\d.,]*(?=\s*%)", str(text))))


def _lang(lang: str) -> str:
    return lang if lang in ("te", "hi") else "en"


class NoticeOffers:
    def __init__(self, broadcast: NoticeBroadcast, *, writer: Optional[Callable[[str], str]] = None) -> None:
        self.cast = broadcast
        self.writer = writer
        with closing(broadcast._connect()) as conn:
            for sql in SCHEMA:
                conn.execute(sql)
            conn.commit()

    # ------------------------------------------------------------------ the shop's records --

    def _shop(self, conn: sqlite3.Connection, business_id: str, user: str) -> sqlite3.Row:
        row = conn.execute("SELECT * FROM pos_businesses WHERE id = ?", (business_id,)).fetchone() \
            if business_id and self.cast._table(conn, "pos_businesses") else None
        if row is None or row["owner_user_id"] != user:
            raise NoticeError(403, "not_owner", "Only the shop owner can notify the shop's followers.")
        return row

    @staticmethod
    def _open(shop: sqlite3.Row) -> bool:
        return (shop["status"] if "status" in shop.keys() else "") in ("", None, "open")

    def _items(self, conn: sqlite3.Connection, business_id: str) -> List[Dict[str, Any]]:
        """Items a customer can buy today at a known price: the same things the customer's menu shows."""
        if not self.cast._table(conn, "pos_products"):
            return []
        from app.services.pos_print import rate_product_ids
        from app.services.pos_quick_bill import AMOUNT_ONLY

        today, out, hidden = self.cast._day(), [], rate_product_ids(conn, business_id)
        for r in conn.execute("SELECT * FROM pos_products WHERE business_id = ? AND active = 1 AND price_paise > 0"
                              " ORDER BY created_at DESC LIMIT 800", (business_id,)):
            p = dict(r)
            if p["id"] in hidden or AMOUNT_ONLY.match(str(p["name"])):
                continue
            if p.get("buy_only") or p.get("ask_price") or p.get("sold_out_on") == today:
                continue
            if p.get("only_on") and p["only_on"] != today:
                continue
            p["price"] = self._shown(p, p["price_paise"])
            out.append(p)
        if any(p.get("track_stock") for p in out) and self.cast._table(conn, "pos_stock_moves"):
            stock = {r[0]: r[1] or 0 for r in conn.execute(
                "SELECT product_id, SUM(qty_milli) FROM pos_stock_moves WHERE business_id = ? GROUP BY product_id",
                (business_id,))}
            held = self._held(conn, business_id)
            out = [p for p in out if not p.get("track_stock") or stock.get(p["id"], 0) - held.get(p["id"], 0) > 0]
        return out

    def _held(self, conn: sqlite3.Connection, business_id: str) -> Dict[str, int]:
        """What running orders hold: the front desk's own rule."""
        from types import SimpleNamespace

        from app.services.pos_frontdesk import PosFrontDesk

        try:
            return PosFrontDesk._held(SimpleNamespace(_now=self.cast.clock), conn, business_id)  # type: ignore[arg-type]
        except sqlite3.Error:
            return {}

    @staticmethod
    def _shown(p: Dict[str, Any], paise: int) -> int:
        """What the customer pays: tax on top when the shop's price leaves it out."""
        if p.get("price_includes_tax", 1):
            return int(paise)
        return int(paise) + (int(paise) * (int(p.get("rate_bp") or 0) + int(p.get("cess_bp") or 0)) + 5000) // 10000

    def _candidates(self, conn: sqlite3.Connection, shop: sqlite3.Row, items: List[Dict[str, Any]],
                    lang: str) -> List[Dict[str, Any]]:
        """What is worth telling, best first. Every one stands on a record of this shop."""
        business_id, now = shop["id"], self.cast.clock()
        out: List[Dict[str, Any]] = []
        by_id = {p["id"]: p for p in items}
        for p in items:
            try:
                offer = json.loads(p.get("offer") or "null")
            except (TypeError, ValueError):
                offer = None
            if isinstance(offer, dict) and offer.get("kind") in ("percent", "bxgy"):
                out.append(self._words(shop, p, lang, offer=offer))
        since = (now - timedelta(days=3)).isoformat()
        if self.cast._table(conn, "pos_product_history"):
            first: Dict[str, int] = {}
            stood = {p["id"]: str(p.get("created_at") or "") for p in items}  # since when the present price stands
            for r in conn.execute("SELECT product_id, changes, at FROM pos_product_history WHERE business_id = ?"
                                  " ORDER BY id", (business_id,)):
                try:
                    changes = json.loads(r["changes"])
                    before = int((changes.get("before") or {}).get("price_paise") or 0)
                    after = int((changes.get("after") or {}).get("price_paise") or 0)
                    day_before = (datetime.fromisoformat(r["at"]) - timedelta(days=1)).isoformat()[:19]
                except (TypeError, ValueError, AttributeError):
                    continue
                if not before or before == after:
                    continue
                # A price that stood less than a day was a typing mistake, never a price customers knew.
                if r["at"] >= since and r["product_id"] not in first and stood.get(r["product_id"], "~")[:19] <= day_before:
                    first[r["product_id"]] = before
                stood[r["product_id"]] = str(r["at"])
            drops = [(self._shown(by_id[i], was) - by_id[i]["price"], i, was) for i, was in first.items() if i in by_id]
            for saved, pid, was in sorted(drops, reverse=True):
                was_shown = by_id[pid]["price"] + saved
                if saved >= 100 and saved * 2 <= was_shown:  # a rupee or more; over half off = a corrected mistake
                    out.append(self._words(shop, by_id[pid], lang, was=self._shown(by_id[pid], was)))
        week = (now - timedelta(days=7)).isoformat()
        old_shop = str(shop["created_at"] if "created_at" in shop.keys() else "") < week
        fresh = [p for p in items if str(p.get("created_at") or "") >= week]
        if old_shop and 0 < len(fresh) <= 10:  # a whole menu typed at once is not "new arrivals"
            out.append(self._words(shop, fresh[0], lang, new=True))
        best = self._best(conn, business_id, by_id)
        for p in ([best] if best else []) + [p for p in items if p.get("photo_at")] + items:
            out.append(self._words(shop, p, lang))
            if len(out) >= 40:
                break
        return out

    def _best(self, conn: sqlite3.Connection, business_id: str, by_id: Dict[str, Dict[str, Any]]) -> Optional[Dict[str, Any]]:
        if not self.cast._table(conn, "pos_invoice_lines"):
            return None
        since = (self.cast.clock() - timedelta(days=14)).isoformat()
        try:
            rows = conn.execute("SELECT l.product_id FROM pos_invoice_lines l JOIN pos_invoices i ON i.id = l.invoice_id"
                                " WHERE i.business_id = ? AND i.issued_at >= ? AND i.status = 'issued'"
                                " GROUP BY l.product_id ORDER BY COUNT(*) DESC LIMIT 5", (business_id, since)).fetchall()
        except sqlite3.Error:
            return None
        return next((by_id[r[0]] for r in rows if r[0] in by_id), None)

    @staticmethod
    def _words(shop: sqlite3.Row, p: Dict[str, Any], lang: str, *, offer: Optional[Dict[str, Any]] = None,
               was: int = 0, new: bool = False) -> Dict[str, Any]:
        lang = _lang(lang)
        name = (p.get("name_te") or p["name"]) if lang == "te" else p["name"]
        name = str(name).strip()[:34]
        unit = _UNIT[lang].get(p.get("unit") or "", "")
        per = f" / {unit}" if unit else ""
        now_, store = rupees(p["price"]), str(shop["name"]).strip()
        kind, price = "item", p["price"]
        if offer and offer["kind"] == "percent":
            kind, pct = "percent", f"{int(offer['bp']) / 100:g}%"
            price = p["price"] - (p["price"] * int(offer["bp"]) + 5000) // 10000
            title = {"te": f"{name}: {pct} తగ్గింపు", "hi": f"{name}: {pct} की छूट", "en": f"{name}: {pct} off"}[lang]
            body = f"{store}: {now_} → {rupees(price)}{per}"
        elif offer:
            kind, b, f = "bxgy", int(offer["buy"]), int(offer["free"])
            title = {"te": f"{name}: {b} కొంటే {f} ఉచితం", "hi": f"{name}: {b} लेने पर {f} मुफ़्त",
                     "en": f"{name}: buy {b}, get {f} free"}[lang]
            body = f"{store}: {now_}{per}"
        elif was:
            kind, less = "drop", rupees(was - p["price"])
            title = {"te": f"{name}: {less} తగ్గింది", "hi": f"{name}: दाम {less} कम हुआ", "en": f"{name}: {less} less now"}[lang]
            body = f"{store}: {rupees(was)} → {now_}{per}"
        elif new:
            kind = "new"
            title = {"te": f"కొత్తగా వచ్చింది: {name}", "hi": f"नया आया: {name}", "en": f"New: {name}"}[lang]
            body = f"{store}: {now_}{per}"
        else:
            title = f"{name}: {now_}{per}"
            body = {"te": f"{store} లో దొరుకుతుంది. ఆర్డర్ చేయండి.", "hi": f"{store} में मिलता है। ऑर्डर करें।",
                    "en": f"Available at {store}. Order now."}[lang]
        return {"kind": kind, "ref": p["id"], "title": title[:MAX_TITLE], "body": body[:MAX_BODY], "name": name,
                "price_paise": price, "item": p}

    # ------------------------------------------------------------------ who --

    def _who(self, user: str, business_id: str) -> Dict[str, Any]:
        """Followers + the smallest circle around the shop that holds enough people."""
        with closing(self.cast._connect()) as conn:
            pin = self.cast._shop_pin(conn, business_id)
        if not pin:  # no map pin = nobody knows what "near the shop" is: followers only, never around the owner
            people = len(self.cast.audience(user, audience="followers", business_id=business_id))
            return {"audience": "followers", "radius_km": 0, "people": people, "no_pin": True}
        last: Dict[str, Any] = {}
        for km in RADII:
            people = len(self.cast.audience(user, audience="both", business_id=business_id, radius_km=km))
            last = {"audience": "both", "radius_km": km, "people": people}
            if people >= ENOUGH:
                break
        return last

    # ------------------------------------------------------------------ the whole notification, ready --

    def draft(self, user: str, business_id: str, *, say: str = "", again: str = "", lang: str = "te",
              picture: bool = True) -> Dict[str, Any]:
        with closing(self.cast._connect()) as conn:
            shop = self._shop(conn, business_id, user)
            if not self._open(shop):
                raise NoticeError(409, "shop_closed", "The shop is closed on ASKODOX now. Open it, then send the offer.")
            items = self._items(conn, business_id)
            made: Optional[Dict[str, Any]] = None
            if again:
                old = conn.execute("SELECT * FROM notices WHERE id = ? AND sender = ? AND business_id = ?",
                                   (again, user, business_id)).fetchone()
                if old:
                    made = {"kind": "again", "ref": old["ref"], "title": old["title"], "body": old["body"], "item": None,
                            "image": bytes(old["image"]) if old["image"] is not None else b"", "mime": old["image_mime"]}
                    # The old words may name an offer that has ended: only a record that still says the same goes out again.
                    if old["ref"]:
                        lang = old["lang"] or lang
                        now_ = [c for c in self._candidates(conn, shop, items, lang) if c["ref"] == old["ref"]]
                        if old["auto"]:
                            still = any((c["title"], c["body"]) == (old["title"], old["body"]) for c in now_)
                            made["auto"] = True
                        else:  # changed by hand: every number must still be one the shop's records say
                            still = bool(now_) and _numbers(f"{old['title']} {old['body']}") <= _numbers(
                                " ".join(f"{c['title']} {c['body']}" for c in now_))
                        made = made if still else None
            words = " ".join(str(say or "").split())[:300]
            if made is None and words:
                made = self._from_words(shop, items, words)
                if made.get("want"):
                    return {"want": made["want"], "business_id": business_id}
            if made is None:
                made = self._pick(conn, shop, items, lang)
            if made is None:
                return {"empty": True, "business_id": business_id, "shop": shop["name"], **self._price(user, business_id)}
            image, mime = made.pop("image", b""), made.pop("mime", "")
            if picture and not image:
                image, mime = self._picture(conn, shop, made)
        item = made.pop("item", None)
        out = {"kind": made["kind"], "ref": made["ref"] or "", "title": made["title"], "body": made["body"], "image": image,
               "image_mime": mime, "business_id": business_id, "shop": shop["name"],
               "item": str(item["name"]) if item else "", "lang": _lang(lang), "auto": made.get("auto", made["kind"] not in ("words", "again"))}
        return {**out, **self._price(user, business_id)}

    def _price(self, user: str, business_id: str) -> Dict[str, Any]:
        who = self._who(user, business_id)
        rate = int(self.cast.setting("notices.rate_paise"))
        return {**who, "rate_paise": rate, "cost_paise": rate * who["people"], "quiet_now": self.cast.quiet_now(),
                "sent_today": self.cast._sent_today(user), "per_day": int(self.cast.setting("notices.per_day_sender"))}

    def _pick(self, conn: sqlite3.Connection, shop: sqlite3.Row, items: List[Dict[str, Any]],
              lang: str) -> Optional[Dict[str, Any]]:
        since = (self.cast.clock() - timedelta(days=SAME_DAYS)).isoformat()
        told = {r[0] for r in conn.execute("SELECT ref FROM notices WHERE business_id = ? AND created_at >= ? AND ref != ''",
                                           (shop["id"], since))}
        found = self._candidates(conn, shop, items, lang)
        return next((c for c in found if c["ref"] not in told), found[0] if found else None)

    def _from_words(self, shop: sqlite3.Row, items: List[Dict[str, Any]], words: str) -> Dict[str, Any]:
        """The owner's own words, tidied by the AI. {"want": ...} = not an offer: send / no / question, or "unclear" (no
        usable AI answer: the words may be a command, so they never become the offer by themselves)."""
        plain = clean_text(words, MAX_BODY)  # links / numbers refused with a clear reason
        if self.writer is None:
            return {"want": "unclear"}
        listed = [f"- {p['name']}{' / ' + p['name_te'] if p.get('name_te') else ''}: {rupees(p['price'])}" for p in items[:60]]
        prompt = _PROMPT.format(shop=str(shop["name"]), items="\n".join(listed) or "(none)", words=plain)
        for _ in range(2):  # an answer with a number of its own is asked once more, never sent
            try:
                raw = str(self.writer(prompt) or "")
                data = json.loads(raw[raw.index("{"): raw.rindex("}") + 1])
                if data.get("want") in ("send", "no", "question"):
                    return {"want": data["want"]}
                title, body = clean_text(data.get("title"), MAX_TITLE), clean_text(data.get("body"), MAX_BODY)
            except Exception:
                continue
            item = next((p for p in items if str(data.get("item") or "").strip() in (p["name"], p.get("name_te") or "-")), None)
            known = f"{plain} {shop['name']}" + (f" {item['name']} {item.get('name_te') or ''} {rupees(item['price'])}" if item else "")
            if title and _numbers(f"{title} {body}") <= _numbers(known) and _percents(f"{title} {body}") <= _numbers(plain):
                return {"kind": "words", "ref": item["id"] if item else "", "item": item, "title": title,
                        "body": body or str(shop["name"])}
        return {"want": "unclear"}

    def _picture(self, conn: sqlite3.Connection, shop: sqlite3.Row, made: Dict[str, Any]) -> Tuple[bytes, str]:
        """The item's own photo when the shop has one, else a drawn poster (no AI picture, no cost)."""
        item = made.get("item")
        if item and self.cast._table(conn, "pos_product_photos"):
            row = conn.execute("SELECT image, mime FROM pos_product_photos WHERE product_id = ? AND business_id = ?",
                               (item["id"], shop["id"])).fetchone()
            if row and row["mime"] in ("image/png", "image/jpeg", "image/webp"):
                return bytes(row["image"]), row["mime"]
        try:
            from app.services import poster_draw

            poster: Dict[str, Any] = {"format": "square", "theme": "", "occasion": "", "shop": str(shop["name"])[:60],
                                      "headline": made["title"], "lines": [], "footer": "", "art": []}
            key = art_for(f"{item['name']} {item.get('name_te') or ''}" if item else made["title"])
            if item and not key:
                key = art_for(self._other_names(conn, item))
            if made.get("price_paise") and item:  # no picture of it = the price alone, never a wrong thing
                poster["items"] = [{"name": made["name"], "price": rupees(made["price_paise"]), "art": key}]
            else:
                poster["art"] = [key or "megaphone"]
            return small_jpeg(poster_draw.build_png(poster)), "image/jpeg"
        except Exception:
            return b"", ""

    def picture_of(self, user: str, business_id: str, title: str, ref: str) -> Tuple[bytes, str]:
        """The picture of an offer said yes to in the talk (the talk keeps words, not pictures)."""
        with closing(self.cast._connect()) as conn:
            shop = self._shop(conn, business_id, user)
            item = next((p for p in self._items(conn, business_id) if p["id"] == str(ref).rsplit(":", 1)[-1]), None)
            return self._picture(conn, shop, {"title": title, "item": item})

    def _other_names(self, conn: sqlite3.Connection, item: Dict[str, Any]) -> str:
        """The item's other names already made for every shop (``item_names``): బిర్యానీ -> biryani. No AI call here."""
        from app.services.item_names import name_key

        if not self.cast._table(conn, "item_name_words"):
            return ""
        row = conn.execute("SELECT words_json FROM item_name_words WHERE name_key = ?",
                           (name_key(item["name"], item.get("name_te")),)).fetchone()
        try:
            return " ".join(str(w) for w in json.loads(row["words_json"])) if row else ""
        except (TypeError, ValueError):
            return ""

    # ------------------------------------------------------------------ Home card --

    def home(self, user: str, business_id: str, lang: str = "te") -> Dict[str, Any]:
        with closing(self.cast._connect()) as conn:
            is_open = self._open(self._shop(conn, business_id, user))
        card = self._result_card(user, business_id)
        if not is_open:
            return card
        if card or self.cast.quiet_now():
            return card or {}
        if self.cast._sent_today(user) or self._resting(business_id, "offer"):
            return {}
        d = self.draft(user, business_id, lang=lang, picture=False)
        if d["people"] <= 0:
            return {} if self._resting(business_id, "grow") else {"card": "grow", "ref": "grow"}
        if d.get("empty"):
            return {}
        return {"card": "offer", "ref": d["ref"], "title": d["title"], "people": d["people"], "cost_paise": d["cost_paise"]}

    def _resting(self, business_id: str, card: str) -> bool:
        """After కాదు: quiet till tomorrow; three in a row = a week. The shop-link card: once a week whatever the answer."""
        now = self.cast.clock()
        with closing(self.cast._connect()) as conn:
            rows = conn.execute("SELECT answer, at FROM notice_asks WHERE business_id = ? AND card = ? ORDER BY id DESC LIMIT 3",
                                (business_id, card)).fetchall()
        if not rows:
            return False
        last = datetime.fromisoformat(rows[0]["at"])
        if card == "grow":
            return now - last < timedelta(days=7)
        if rows[0]["answer"] != "no":
            return False
        if len(rows) == 3 and all(r["answer"] == "no" for r in rows):
            return now - last < timedelta(days=7)
        return last.astimezone(IST).date() == now.astimezone(IST).date()

    def answer(self, user: str, business_id: str, card: str, ref: str, answer: str) -> None:
        if card not in CARDS or answer not in ANSWERS:
            raise NoticeError(400, "answer", "Unknown answer.")
        with closing(self.cast._connect()) as conn:
            self._shop(conn, business_id, user)
            conn.execute("INSERT INTO notice_asks (user_id, business_id, card, ref, answer, at) VALUES (?,?,?,?,?,?)",
                         (user, business_id, card, str(ref or "")[:64], answer, self.cast.clock().isoformat()))
            conn.commit()

    # ------------------------------------------------------------------ result --

    def _result(self, conn: sqlite3.Connection, row: sqlite3.Row) -> Dict[str, Any]:
        """Orders = running / finished orders in this shop by people who opened the offer, after they opened it."""
        orders = 0
        if row["business_id"] and self.cast._table(conn, "pos_desk_orders"):
            until = (datetime.fromisoformat(row["created_at"]) + timedelta(days=RESULT_DAYS)).isoformat()
            marks = ",".join("?" for _ in DEAD_ORDER)
            orders = int(conn.execute(
                "SELECT COUNT(DISTINCT o.id) FROM pos_desk_orders o JOIN notice_deliveries d ON d.user_id = o.customer_user"
                " WHERE d.notice_id = ? AND o.business_id = ? AND d.opened_at IS NOT NULL AND o.placed_at >= d.opened_at"
                f" AND o.placed_at <= ? AND o.stage NOT IN ({marks})",
                (row["id"], row["business_id"], until, *DEAD_ORDER)).fetchone()[0])
        return {"id": row["id"], "title": row["title"], "reached": row["reached"], "opened": row["opened"],
                "orders": orders, "cost_paise": row["cost_paise"]}

    def result(self, notice_id: str, user: str) -> Dict[str, Any]:
        with closing(self.cast._connect()) as conn:
            row = conn.execute("SELECT * FROM notices WHERE id = ? AND sender = ?", (notice_id, user)).fetchone()
            if not row:
                raise NoticeError(404, "not_found", "Notification not found.")
            return self._result(conn, row)

    def _result_card(self, user: str, business_id: str) -> Dict[str, Any]:
        now = self.cast.clock()
        with closing(self.cast._connect()) as conn:
            row = conn.execute("SELECT * FROM notices WHERE business_id = ? AND sender = ? AND status = 'sent' AND created_at"
                               " BETWEEN ? AND ? ORDER BY created_at DESC LIMIT 1",
                               (business_id, user, (now - timedelta(days=RESULT_DAYS)).isoformat(),
                                (now - timedelta(hours=RESULT_HOURS)).isoformat())).fetchone()
            if not row or not row["reached"] or conn.execute(
                    "SELECT 1 FROM notice_asks WHERE business_id = ? AND card = 'result' AND ref = ?",
                    (business_id, row["id"])).fetchone():
                return {}
            day = datetime.fromisoformat(row["created_at"]).astimezone(IST).date()
            return {"card": "result", "ref": row["id"], **self._result(conn, row),
                    # the same people get one a day from this shop: asking again makes sense from tomorrow
                    "can_again": day != now.astimezone(IST).date() and not self.cast.quiet_now()}

    def tell_results(self, notify: Callable[..., Any]) -> int:
        """Periodic: the sender hears once how the offer did (08-21 IST)."""
        if self.cast.quiet_now():
            return 0
        now, told = self.cast.clock(), 0
        with closing(self.cast._connect()) as conn:
            rows = conn.execute("SELECT * FROM notices WHERE status = 'sent' AND reached > 0 AND result_told_at IS NULL AND"
                                " created_at BETWEEN ? AND ? LIMIT 200",
                                ((now - timedelta(days=2)).isoformat(), (now - timedelta(hours=RESULT_HOURS)).isoformat())).fetchall()
            for row in rows:
                r = self._result(conn, row)
                conn.execute("UPDATE notices SET result_told_at = ? WHERE id = ?", (now.isoformat(), row["id"]))
                conn.commit()
                te = _lang(row["lang"] or "te") == "te"
                body = (f"{r['reached']} మందికి చేరింది, {r['opened']} మంది చూశారు, {how_many(r['orders'], 'ఆర్డర్', 'ఆర్డర్లు')}." if te else
                        f"Reached {r['reached']}, opened by {r['opened']}, orders: {r['orders']}.")
                try:
                    notify(row["sender"], title="మీ ఆఫర్ ఫలితం" if te else "How your offer did", body=body,
                           route=f"/notice/{row['id']}", event_key=f"notice_result:{row['id']}")
                    told += 1
                except Exception:
                    pass
        return told

    def purge(self) -> int:
        old = (self.cast.clock() - timedelta(days=KEEP_DAYS)).isoformat()
        seen = (self.cast.clock() - timedelta(days=PICTURE_DAYS)).isoformat()
        with closing(self.cast._connect()) as conn:
            conn.execute("UPDATE notices SET image = NULL, image_mime = '' WHERE created_at < ? AND image IS NOT NULL", (seen,))
            conn.execute("DELETE FROM notice_deliveries WHERE day < ? OR notice_id IN (SELECT id FROM notices WHERE"
                         " created_at < ?)", (old[:10], old))
            gone = conn.execute("DELETE FROM notices WHERE created_at < ?", (old,)).rowcount
            conn.execute("DELETE FROM notice_asks WHERE at < ?", (old,))
            conn.commit()
        return gone

    # ------------------------------------------------------------------ the receiver --

    def received(self, user: str, limit: int = 30) -> List[Dict[str, Any]]:
        since = (self.cast.clock() - timedelta(days=30)).isoformat()
        with closing(self.cast._connect()) as conn:
            shops = self.cast._table(conn, "pos_businesses")
            rows = conn.execute("SELECT n.*, d.opened_at AS seen FROM notice_deliveries d JOIN notices n ON n.id = d.notice_id"
                                " WHERE d.user_id = ? AND n.created_at >= ? ORDER BY n.created_at DESC LIMIT ?",
                                (user, since, int(limit))).fetchall()
            out = []
            for r in rows:
                shop = conn.execute("SELECT name FROM pos_businesses WHERE id = ?", (r["business_id"],)).fetchone() \
                    if shops and r["business_id"] else None
                out.append({"id": r["id"], "title": r["title"], "body": r["body"], "from_shop": shop["name"] if shop else "",
                            "created_at": r["created_at"], "seen": r["seen"] is not None})
        return out

    def _link_switches(self, conn: sqlite3.Connection, business_id: str) -> Dict[str, Any]:
        """The owner's Call / Map switches of the shop link: off there = off here."""
        if not self.cast._table(conn, "shop_links"):
            return {}
        row = conn.execute("SELECT settings FROM shop_links WHERE business_id = ?", (business_id,)).fetchone()
        try:
            data = json.loads(row["settings"] or "{}") if row else {}
        except (TypeError, ValueError):
            data = {}
        return data if isinstance(data, dict) else {}

    def ways(self, business_id: Optional[str]) -> Dict[str, Any]:
        """What the receiver can do: order (open shop with items), call, directions. Only what the shop itself made public."""
        if not business_id:
            return {}
        with closing(self.cast._connect()) as conn:
            if not self.cast._table(conn, "pos_businesses"):
                return {}
            row = conn.execute("SELECT * FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
            if not row:
                return {}
            shop, out = dict(row), {}
            shown = self._link_switches(conn, business_id)
            if self._open(row) and self._items(conn, business_id):
                out["order_code"] = f"{ORDER_PREFIX}{business_id}"
            phone = re.sub(r"\D", "", str(shop.get("phone") or ""))[-10:]
            if len(phone) == 10 and shown.get("show_call", True):
                out["phone"] = phone
            pin = self.cast._shop_pin(conn, business_id)
            if pin and shown.get("show_map", True):
                out["lat"], out["lon"] = pin
        return out


# A shop's price never stands on a faith's or the nation's sign.
NOT_FOR_SALE = {"church", "mosque", "temple", "trident", "folded_hands", "christmas_tree", "santa", "moon", "flag_india", "cow", "music"}


def art_for(text: str) -> str:
    """The drawn picture whose name sounds like a word of [text], in any script (చికెన్ = chicken)."""
    from app.services.name_sound import latin as spelled, same, sounds
    from app.services.poster_draw import art_keys

    # English letters: the word itself ("Misc" is not a mosque, "curd" is not a card). Other scripts: by sound.
    latin = {w[:-1] if w.endswith("s") and len(w) > 3 else w for w in re.findall(r"[a-z]+", text.lower())}
    said = [s for w in re.findall(r"[^\sA-Za-z0-9.,:/()%-]+", text) for s in sounds(w) if len(s) >= 3]
    # దోశ and వడ are too short to match by sound: their whole spelling has to be the picture's name (dosha = dosa).
    whole = {spelled(w).replace("sh", "s") for w in re.findall(r"[^\sA-Za-z0-9.,:/()%-]+", text)}
    for key in art_keys():
        if key in NOT_FOR_SALE:
            continue
        first = key.split("_")[0]
        if first in latin or (len(first) >= 4 and first in whole) or any(same(k, s) for k in sounds(first) if len(k) >= 3 for s in said):
            return key
    return ""


def small_jpeg(png: bytes) -> bytes:
    import io

    from PIL import Image

    out = io.BytesIO()
    Image.open(io.BytesIO(png)).convert("RGB").resize((900, 900)).save(out, "JPEG", quality=86)
    return out.getvalue()
