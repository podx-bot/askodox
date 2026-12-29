"""What a poster takes from the shop's OWN records, and the poster made a moment ago.

Owner phone test 2026-12-28: "put the shop name and everything on it" gave a poster with no name: the maker only ever
saw the person's words. Now the open shop's name, phone, address, link and items with their real prices go to it, and
code checks what comes back: a price, a number or a phone that is neither in the records nor in the person's own words
is never drawn. The last poster (its words, no picture) is kept a day per person, so "make it better" / "change the
colour" / "put the phone number" redoes THAT poster from talk."""
from __future__ import annotations

import json
import re
import sqlite3
import time
from contextlib import closing
from datetime import date, datetime, timedelta, timezone
from typing import Any

from app.services import poster_draw, poster_looks

IST = timezone(timedelta(hours=5, minutes=30))
KEEP_S = 24 * 3600
ITEMS = 60

# The chips under a poster. A tap is the person's own words, so each one is answered by code too, never only hoped for.
CHIPS = {
    "better": {"te": "ఇంకా బాగా చెయ్యి", "hi": "और अच्छा बनाओ", "en": "Make it better"},
    # An AI photo behind the same poster (owner 2026-12-29): the first two only ask, with the price; "photo_yes" makes it.
    "photo": {"te": "AI ఫోటోతో పోస్టర్ చెయ్యి", "hi": "AI फ़ोटो वाला पोस्टर बनाओ", "en": "Make it with an AI photo"},
    "photo_again": {"te": "ఇంకో AI ఫోటోతో పోస్టర్", "hi": "दूसरी AI फ़ोटो वाला पोस्टर", "en": "Poster with another AI photo"},
    "photo_yes": {"te": "అవును, AI ఫోటోతో చెయ్యి", "hi": "हाँ, AI फ़ोटो से बनाओ", "en": "Yes, make the AI photo poster"},
    "photo_no": {"te": "కాదు, ఇప్పటి పోస్టరే చాలు", "hi": "नहीं, यही पोस्टर ठीक है", "en": "No, keep this poster"},
    "post": {"te": "దీన్ని నా ఫాలోవర్లకి పోస్ట్ చెయ్యి", "hi": "इसे मेरे फ़ॉलोअर्स को पोस्ट करो", "en": "Post this to my followers"},
}


def chip(key: str, lang: str) -> str:
    return CHIPS[key].get(lang) or CHIPS[key]["en"]


def tapped(words: str) -> str:
    """The chip's key when the whole message IS that chip, else ""."""
    said = " ".join(str(words or "").split()).casefold()
    return next((key for key, texts in CHIPS.items() if said in (t.casefold() for t in texts.values())), "")


def _connect(db_path: str) -> sqlite3.Connection:
    conn = sqlite3.connect(db_path, timeout=10)
    conn.row_factory = sqlite3.Row
    return conn


def _table(conn: sqlite3.Connection, name: str) -> bool:
    return conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", (name,)).fetchone() is not None


# ---------------------------------------------------------------- the shop's records


def shop_of(db_path: str, user: str, in_view: str = "", lang: str = "te") -> dict[str, Any] | None:
    """The shop in view when the person works there, else their only shop. None = no shop, or several and none in view."""
    if not user:
        return None
    try:
        with closing(_connect(db_path)) as conn:
            if not _table(conn, "pos_members") or not _table(conn, "pos_businesses"):
                return None
            rows = conn.execute("SELECT b.*, m.role AS my_role FROM pos_members m JOIN pos_businesses b ON b.id = m.business_id"
                                " WHERE m.app_user_id = ? AND m.active = 1", (user,)).fetchall()
            row = next((r for r in rows if r["id"] == in_view), rows[0] if len(rows) == 1 else None)
            if row is None:
                return None
            return _facts(conn, row, lang)
    except sqlite3.Error:
        return None


def _facts(conn: sqlite3.Connection, row: sqlite3.Row, lang: str) -> dict[str, Any]:
    from app.services.poster_photo import kind_of
    from app.services.shop_links import PUBLIC_BASE, ten_digits

    profile: dict[str, Any] = {}
    if _table(conn, "shop_profiles"):
        kept = conn.execute("SELECT data FROM shop_profiles WHERE business_id = ?", (row["id"],)).fetchone()
        try:
            profile = json.loads(kept["data"]) if kept else {}
        except (ValueError, TypeError):
            profile = {}
    link, link_phone = "", ""
    if _table(conn, "shop_links"):
        made = conn.execute("SELECT * FROM shop_links WHERE business_id = ?", (row["id"],)).fetchone()
        if made is not None and ("enabled" not in made.keys() or made["enabled"]):
            link = re.sub(r"^https?://", "", PUBLIC_BASE + str(made["slug"]))
            try:
                link_phone = str(json.loads(made["settings"] or "{}").get("whatsapp") or "")
            except (ValueError, TypeError, IndexError):
                link_phone = ""
    # Only a number the shop itself shows to customers: never the owner's private sign-in number by itself.
    phone = next((p for p in (ten_digits(x) for x in (profile.get("whatsapp"), link_phone, row["phone"])) if p), "")
    kind = kind_of(profile, str(row["template"] or ""))
    return {"id": row["id"], "name": " ".join(str(row["name"] or "").split())[:60], "phone": phone,
            "address": " ".join(str(profile.get("address") or row["address"] or "").split())[:80],
            "hours": " ".join(str(profile.get("hours") or "").split())[:60], "link": link,
            "kind": kind["name"], "goods": kind["goods"], "owner": row["my_role"] == "owner", "items": _items(conn, row["id"], lang)}


def _items(conn: sqlite3.Connection, business_id: str, lang: str) -> list[dict[str, str]]:
    """What the shop sells today with the price a customer pays."""
    from app.services.notice_offers import _UNIT, NoticeOffers, rupees

    if not _table(conn, "pos_products"):
        return []
    today, out = datetime.now(IST).date().isoformat(), []
    units = _UNIT.get(lang) or _UNIT["en"]
    for r in conn.execute("SELECT * FROM pos_products WHERE business_id = ? AND active = 1 AND price_paise > 0"
                          " ORDER BY created_at LIMIT 400", (business_id,)):
        p = dict(r)
        if p.get("buy_only") or p.get("ask_price") or p.get("sold_out_on") == today or (p.get("only_on") and p["only_on"] != today):
            continue
        unit = units.get(p.get("unit") or "", "")
        name = str((p.get("name_te") if lang == "te" else "") or p["name"]).strip()[:40]
        out.append({"name": name, "also": str(p["name"]).strip()[:40],
                    "price": rupees(NoticeOffers._shown(p, p["price_paise"])) + (f" / {unit}" if unit else "")})
        if len(out) >= ITEMS:
            break
    return out


def shop_block(shop: dict[str, Any] | None) -> str:
    """The prompt lines about the shop; "" without one."""
    if not shop:
        return ""
    goods = "; ".join(f"{i['name']}{' (' + i['also'] + ')' if i['also'] != i['name'] else ''} = {i['price']}" for i in shop["items"])
    return (
        "\nTHE PERSON'S OWN SHOP (its records; facts you may use beside their words):\n"
        f"- name: {shop['name']}\n- open hours: {shop['hours'] or 'not written'}\n- items and prices: {goods or 'none written'}\n"
        "The poster is FOR THIS SHOP unless they plainly ask for something else (a family function, a school work, another "
        "shop): then \"for_shop\": false. For the shop: leave shop, footer and every phone / address / link EMPTY, the app "
        "itself writes the shop's name, phone, address and link on it from the records. Prices: when they ask for a price "
        "board, today's rates or their items, take the items that fit from the records with the price exactly as written; a "
        "price they say now wins. Never put prices on a wish they asked for without prices. \"leave_out\": any of name, phone, "
        "address, link they ask to take off or not to show, else [].\n")


# ---------------------------------------------------------------- the poster made a moment ago


def _ready(conn: sqlite3.Connection) -> None:
    conn.execute("CREATE TABLE IF NOT EXISTS poster_last (app_user_id TEXT PRIMARY KEY, shop TEXT NOT NULL DEFAULT '',"
                 " poster TEXT NOT NULL, at REAL NOT NULL)")


def keep(db_path: str, user: str, poster: dict[str, Any], shop: str = "", *, asked: int | None = None) -> None:
    """``asked`` = the price (paise) of an AI photo just told and waiting for a yes; any other keep closes that question."""
    if not user:
        return
    poster = {k: v for k, v in poster.items() if k != "photo_asked"}
    if asked is not None:
        poster["photo_asked"] = [int(asked), int(time.time())]
    try:
        with closing(_connect(db_path)) as conn, conn:
            _ready(conn)
            conn.execute("DELETE FROM poster_last WHERE at < ?", (time.time() - KEEP_S,))
            conn.execute("INSERT INTO poster_last (app_user_id, shop, poster, at) VALUES (?, ?, ?, ?) ON CONFLICT(app_user_id) DO"
                         " UPDATE SET shop = excluded.shop, poster = excluded.poster, at = excluded.at",
                         (user, shop, json.dumps(poster, ensure_ascii=False), time.time()))
    except sqlite3.Error:
        pass


def last(db_path: str, user: str, shop: str = "", within: float = KEEP_S) -> dict[str, Any] | None:
    """The poster this person made; with ``shop`` only one made for that shop."""
    if not user:
        return None
    try:
        with closing(_connect(db_path)) as conn:
            if not _table(conn, "poster_last"):
                return None
            row = conn.execute("SELECT * FROM poster_last WHERE app_user_id = ? AND at >= ?", (user, time.time() - within)).fetchone()
        return json.loads(row["poster"]) if row and (not shop or row["shop"] == shop) else None
    except (sqlite3.Error, ValueError):
        return None


def shop_id_of_last(db_path: str, user: str) -> str:
    try:
        with closing(_connect(db_path)) as conn:
            row = conn.execute("SELECT shop FROM poster_last WHERE app_user_id = ?", (user,)).fetchone() if _table(conn, "poster_last") else None
        return str(row["shop"]) if row else ""
    except sqlite3.Error:
        return ""


def photo_asked(poster: dict[str, Any] | None) -> int | None:
    """The price (paise) that waits for their yes, None when no such question is open."""
    from app.services.poster_photo import WAIT_S

    asked = (poster or {}).get("photo_asked")
    return int(asked[0]) if isinstance(asked, list) and len(asked) == 2 and time.time() - asked[1] <= WAIT_S else None


def erase_in(conn: sqlite3.Connection, user: str) -> None:
    if _table(conn, "poster_last"):
        conn.execute("DELETE FROM poster_last WHERE app_user_id = ?", (user,))


_SHOWN = ("format", "look", "theme", "occasion", "art", "shop", "tagline", "headline", "items", "lines", "badge", "footer",
          "phone", "address", "link", "date")


def last_block(poster: dict[str, Any] | None) -> str:
    if not poster:
        return ""
    shown = {k: poster[k] for k in _SHOWN if poster.get(k)}
    if poster.get("photo"):
        shown["ai_photo"] = "an AI photo stands behind the words"
    return (
        "\nTHE POSTER YOU MADE JUST NOW: " + json.dumps(shown, ensure_ascii=False) + "\n"
        "When they ask to change it, add something, take something off, make it better / bigger / another design, or another "
        "size: \"same\": true, and write the WHOLE poster again, keeping every word and item they did not ask to change. "
        "\"look\": \"next\" when they want it better, nicer, richer or another design without saying how; \"gold\" for "
        "premium / black and gold; else \"\". The AI photo behind it stays by itself; \"photo\": \"off\" only when they want it "
        "gone. A new subject is a new poster: \"same\": false and nothing from the old one.\n")


# ---------------------------------------------------------------- nothing invented


def numbers(text: Any) -> set[str]:
    """Every number in the words, in plain digits ("₹1,250" and "౧౨౫౦" are both 1250)."""
    plain = "".join(str(int(ch)) if ch.isdigit() else ch for ch in str(text or ""))
    return {n.lstrip("0") or "0" for n in re.findall(r"\d+", re.sub(r"(?<=\d)[,\s](?=\d{2,3}\b)", "", plain))} | {
        n.lstrip("0") or "0" for n in re.findall(r"\d+", plain)}


def _said_phone(said: str) -> str:
    plain = "".join(str(int(ch)) if ch.isdigit() else ch for ch in str(said or ""))
    hit = re.search(r"(?<!\d)(?:\+?91[\s-]?)?([6-9](?:[\s-]?\d){9})(?!\d)", plain)
    return re.sub(r"\D", "", hit.group(1)) if hit else ""


def _pretty(phone: str) -> str:
    return f"{phone[:5]} {phone[5:]}" if len(phone) == 10 else phone


def settle(poster: dict[str, Any], raw: dict[str, Any], said: str, shop: dict[str, Any] | None,
           before: dict[str, Any] | None = None) -> dict[str, Any]:
    """The poster with the shop's own facts on it and nothing made up. ``said`` = the person's words of this talk,
    ``raw`` = the model's own answer (for_shop / same / look / leave_out)."""
    from app.services.name_sound import same as same_sound, sounds
    from app.services.notice_offers import art_for

    before = before if raw.get("same") and before else None
    off = {str(x).strip().lower() for x in raw.get("leave_out") or []} if isinstance(raw.get("leave_out"), list) else set()
    mine = shop if shop and raw.get("for_shop") is not False else None
    known = numbers(said) | numbers(json.dumps(before or {}, ensure_ascii=False))
    today = date.today()
    known |= {str(today.year), str(today.year + 1)} | numbers(poster.get("date"))

    # prices: the record's own, or the person's words; a price from nowhere is not drawn
    listed = (shop or {}).get("items") or []
    for item in poster["items"]:
        spoken = {s for w in re.findall(r"[^\W\d_]+(?:[\u0900-\u0dff]+[^\W\d_]*)*", item["name"]) for s in sounds(w) if len(s) >= 3}
        name = item["name"].casefold()
        record = next((r for r in listed if name in (r["name"].casefold(), r["also"].casefold())), None) or next(
            (r for r in listed if spoken and len(r["name"].split()) == len(item["name"].split()) and all(
                any(same_sound(s, t) for t in spoken) for w in r["name"].split() for s in list(sounds(w))[:1])), None)
        cost = numbers(item["price"])
        if record and not (cost and cost <= known):
            item["price"] = record["price"]
        elif cost and not cost <= known | (numbers(record["price"]) if record else set()):
            item["price"] = ""
        if not item["art"]:
            item["art"] = art_for(f"{item['name']} {record['also'] if record else ''}")
    allowed = known | {n for r in listed for n in numbers(r["price"])} | (numbers(shop["hours"]) if shop else set())
    poster["lines"] = [x for x in poster["lines"] if numbers(x) <= allowed]
    for key in ("badge", "tagline", "footer"):
        if not numbers(poster[key]) <= allowed:
            poster[key] = ""

    # whose it is
    words = set(re.findall(r"\w+", said.casefold()))
    own_name = poster["shop"] and set(re.findall(r"\w+", poster["shop"].casefold())) <= words
    kept = before or {}
    if mine:
        poster["shop"] = "" if "name" in off else poster["shop"] if own_name else mine["name"]
        poster["phone"] = "" if "phone" in off else _pretty(_said_phone(said) or mine["phone"] or re.sub(r"\D", "", kept.get("phone") or ""))
        poster["address"] = "" if "address" in off else mine["address"]
        poster["link"] = "" if "link" in off else mine["link"] if not mine["address"] or not poster["phone"] else ""
        if _said_phone(poster["footer"]):
            poster["footer"] = ""
    else:
        poster["phone"] = "" if "phone" in off or (_said_phone(poster["footer"])) else _pretty(_said_phone(said)) if before and before.get("phone") else ""
        poster["address"] = poster["link"] = ""
        if poster["shop"] and not own_name and shop is None and before:
            poster["shop"] = before.get("shop") or poster["shop"]
    if poster["shop"] and poster["headline"].casefold() == poster["shop"].casefold():
        poster["headline"] = ""

    want = str(raw.get("photo") or "").strip().lower()
    if kept.get("photo") and want != "off":  # the same photo under the changed words: nothing is paid again
        poster["photo"] = kept["photo"]
    if want == "new":
        poster["photo_wanted"] = True

    look = str(raw.get("look") or "").strip().lower()
    poster["look"] = (poster_looks.after({**poster, "look": kept.get("look") or ""}) if look == "next" and before
                      else look if look in poster_looks.LOOKS else kept.get("look") or "")
    return poster


# ---------------------------------------------------------------- a post with nothing said

# Days that fall on the same date every year (a moon festival's date is never guessed): from, to, occasion.
_DAYS = (((12, 28), (1, 3), "new_year"), ((1, 11), (1, 16), "sankranti"), ((1, 24), (1, 26), "independence"),
         ((3, 6), (3, 8), "womens_day"), ((8, 13), (8, 15), "independence"), ((9, 3), (9, 5), "teachers_day"),
         ((12, 22), (12, 25), "christmas"))
_WISH = {
    "new_year": {"te": "నూతన సంవత్సర శుభాకాంక్షలు", "hi": "नए साल की शुभकामनाएँ", "en": "Happy New Year"},
    "sankranti": {"te": "సంక్రాంతి శుభాకాంక్షలు", "hi": "मकर संक्रांति की शुभकामनाएँ", "en": "Happy Sankranti"},
    "womens_day": {"te": "మహిళా దినోత్సవ శుభాకాంక్షలు", "hi": "महिला दिवस की शुभकामनाएँ", "en": "Happy Women's Day"},
    "teachers_day": {"te": "ఉపాధ్యాయ దినోత్సవ శుభాకాంక్షలు", "hi": "शिक्षक दिवस की शुभकामनाएँ", "en": "Happy Teachers' Day"},
    "christmas": {"te": "క్రిస్మస్ శుభాకాంక్షలు", "hi": "क्रिसमस की शुभकामनाएँ", "en": "Merry Christmas"},
}
_NATION = {1: {"te": "గణతంత్ర దినోత్సవ శుభాకాంక్షలు", "hi": "गणतंत्र दिवस की शुभकामनाएँ", "en": "Happy Republic Day"},
           8: {"te": "స్వాతంత్ర్య దినోత్సవ శుభాకాంక్షలు", "hi": "स्वतंत्रता दिवस की शुभकामनाएँ", "en": "Happy Independence Day"}}
_TODAY = {"te": "ఈ రోజు ధరలు", "hi": "आज के दाम", "en": "Today's Prices"}
_TO_ALL = {"te": "మా కస్టమర్లందరికీ", "hi": "हमारे सभी ग्राहकों को", "en": "To all our customers"}
_COME = {"te": "మా షాప్‌కి రండి", "hi": "हमारी दुकान पर आइए", "en": "Visit our shop"}


def occasion_on(day: date) -> str:
    now = (day.month, day.day)
    for start, end, name in _DAYS:
        if start <= now <= end if start <= end else now >= start or now <= end:
            return name
    return ""


def ready_made(shop: dict[str, Any], lang: str, day: date | None = None) -> dict[str, Any]:
    """Nothing said, no AI asked: the wish of a day that is near, else today's prices, else an invitation. Never empty."""
    from app.services import poster_file
    from app.services.notice_offers import art_for

    day = day or datetime.now(IST).date()
    pick = lambda row: row.get(lang) or row["en"]  # noqa: E731
    occasion = occasion_on(day)
    raw: dict[str, Any] = {"make": True, "occasion": occasion}
    if occasion:
        raw.update(headline=pick(_NATION[day.month] if occasion == "independence" else _WISH[occasion]), tagline=pick(_TO_ALL))
    elif shop["items"]:
        raw.update(headline=pick(_TODAY), show_date=True, items=[{"name": i["name"], "price": i["price"],
                                                                  "art": art_for(f"{i['name']} {i['also']}")} for i in shop["items"][:8]])
    else:
        raw.update(headline=pick(_COME), art=[art_for(shop["name"]) or "gift"])
    return settle(poster_file.clean(raw) or {}, raw, "", shop)


def caption(poster: dict[str, Any]) -> str:
    """The words that go with the picture in the followers' feed."""
    prices = ", ".join(f"{i['name']} {i['price']}".strip() for i in poster.get("items") or [])
    parts = [poster.get("headline") or poster.get("shop") or "", prices, *(poster.get("lines") or [])]
    return "\n".join(p for p in parts if p)[:300]


assert set(_WISH) | {"independence"} == {d[2] for d in _DAYS} and all(d[2] in poster_draw.OCCASIONS for d in _DAYS)
