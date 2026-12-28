"""Follow a shop. Any signed-in person can follow a shop, shop owners included (they can follow other shops).

One row per (shop, person) in ``shop_follows``. Follower identities are never returned: a shop sees only a count.
A shop cannot be followed by its own owner. Following never sends anything by itself: the shop's posts reach the
people who follow it through the Updates feed (a later step).
"""

from __future__ import annotations

import base64
import json
import math
import sqlite3
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Tuple

from app.services import business_kit, small_picture
from app.services.pos_store import PosError

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS shop_follows (business_id TEXT NOT NULL, app_user_id TEXT NOT NULL,"
    " created_at TEXT NOT NULL, PRIMARY KEY (business_id, app_user_id))",
    "CREATE INDEX IF NOT EXISTS shop_follows_user ON shop_follows (app_user_id, created_at)",
    # One branded picture per shop per day (the owner's), kept on the server so followers can open it later.
    "CREATE TABLE IF NOT EXISTS shop_posts (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, caption TEXT NOT NULL,"
    " day TEXT NOT NULL, created_at TEXT NOT NULL, image BLOB NOT NULL)",
    "CREATE INDEX IF NOT EXISTS shop_posts_business ON shop_posts (business_id, created_at)",
    "CREATE TABLE IF NOT EXISTS shop_profiles (business_id TEXT PRIMARY KEY, data TEXT NOT NULL,"
    " updated_at TEXT NOT NULL, verified_at TEXT)",
    # What customers ask a shop (Business Kit questions + their own), and the owner's answer given once.
    "CREATE TABLE IF NOT EXISTS shop_qa (business_id TEXT NOT NULL, qkey TEXT NOT NULL, question TEXT NOT NULL,"
    " answer TEXT NOT NULL DEFAULT '', source TEXT NOT NULL, asked INTEGER NOT NULL DEFAULT 0, last_asked_at TEXT,"
    " told_owner_at TEXT, updated_at TEXT NOT NULL, PRIMARY KEY (business_id, qkey))",
)
# The shop's own details (owner 2026-11-14): shown before anything from Google. Text only, the owner's own words.
PROFILE_FIELDS = {  # field -> max length
    "category": 80, "subcategory": 80, "description": 600, "address": 200, "landmark": 120, "hours": 120, "website": 200,
    "facebook": 200, "instagram": 200, "youtube": 200, "whatsapp": 20, "offers": 300, "delivery": 120,
    "extra": 600, "reg_number": 40, "lat": 12, "lng": 12,  # map pin from the app's picker
    "more": 600,  # Business Kit: the other sub-categories of a mixed shop (keys, comma separated)
}
PROFILE_REQUIRED = ("category", "description", "address", "hours")

# Ready-to-pick shop categories (owner 2026-11-14 -> Business Kit 2026-11-24): ONE registry, editable in the Command
# Center (``business_kit``). Stored values are its keys (or "other:<their words>"); "more" = the extra picks of a
# mixed shop, comma separated.
def shop_categories() -> List[Dict[str, Any]]:
    return business_kit.picker()


def category_labels(category: str, subcategory: str) -> Dict[str, Dict[str, str]]:
    """Readable names for the stored keys ("other:<words>" shows the words as typed)."""
    return business_kit.labels(category, subcategory)


# Kept beside the fields and never shown (owner 2026-12-27, docs/designs/shop-place-auto/): ``place_by`` "work" = the pin was
# taken by itself where the bills are made and he has not answered yet; ``place_words`` = what the map calls that spot;
# ``place_off`` "1" = he took his shop off the map: never looked for again; ``place_ask`` "1" = found again it is asked about,
# never shown by itself; ``staff_pin`` = where his staff go on checking in after his own pin left the public map.
PLACE_KEYS = ("place_by", "place_words", "place_off", "place_ask", "staff_pin")
SAME_PLACE_M = 80
PROFILE_PRIVATE = ("reg_number",)  # GST / Udyam number: for ASKODOX's check only, never shown to others
MAX_IMAGE_BYTES = 2_000_000  # an AI-designed post picture (owner 2026-11-24) fits
PNG_MAGIC = b"\x89PNG\r\n\x1a\n"
MAX_CAPTION = 300
POSTS_KEPT = 10  # of one shop: the page never shows more than 10; older pictures only filled the disk and every backup
POST_SIDE = 1080
MAX_ANSWER = 300
MAX_QUESTION = 200


def _now() -> str:
    return datetime.now(timezone.utc).isoformat()


def shop_pin(lat: Any, lng: Any) -> Optional[Tuple[float, float]]:
    """The place on the map, or None: a half pin, 0,0 and numbers outside the world are no place."""
    try:
        la, ln = float(lat), float(lng)
    except (TypeError, ValueError):
        return None
    return (la, ln) if -90 <= la <= 90 and -180 <= ln <= 180 and (la, ln) != (0.0, 0.0) else None


def _apart_m(a: Tuple[float, float], b: Tuple[float, float]) -> float:
    up = math.radians(b[0] - a[0])
    along = math.radians(b[1] - a[1]) * math.cos(math.radians((a[0] + b[0]) / 2))
    return 6_371_000 * math.hypot(up, along)


def erase_in(conn: sqlite3.Connection, user: str) -> None:
    """Account deleted: where the person's shops stand (often a home) leaves the map, and the staff check-in's copy of it."""
    try:
        conn.execute("UPDATE pos_att_settings SET pin_lat = NULL, pin_lng = NULL"
                     " WHERE business_id IN (SELECT id FROM pos_businesses WHERE owner_user_id = ?)", (user,))
    except sqlite3.OperationalError:  # attendance never used here
        pass
    if conn.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='shop_profiles'").fetchone() is None:
        return
    for row in conn.execute("SELECT p.business_id, p.data FROM shop_profiles p JOIN pos_businesses b ON b.id = p.business_id"
                            " WHERE b.owner_user_id = ?", (user,)).fetchall():
        try:
            data = json.loads(row[1])
        except ValueError:
            continue
        kept = {k: v for k, v in data.items() if k not in ("lat", "lng", *PLACE_KEYS)}
        if kept != data:
            conn.execute("UPDATE shop_profiles SET data = ? WHERE business_id = ?",
                         (json.dumps(kept, ensure_ascii=False), row[0]))


def profile_place(conn: sqlite3.Connection, business_id: str) -> Tuple[str, Optional[Tuple[float, float]]]:
    """The shop's own address words and its place on the map (both public)."""
    fields = ShopFollows._fields(conn, business_id)
    return fields.get("address", ""), shop_pin(fields.get("lat"), fields.get("lng"))


class ShopFollows:
    def __init__(self, db_path: str) -> None:
        self.db_path = db_path
        with self._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=15, isolation_level=None)
        conn.row_factory = sqlite3.Row
        return conn

    def _shop(self, conn: sqlite3.Connection, business_id: str) -> sqlite3.Row:
        row = conn.execute(
            "SELECT id, owner_user_id, name, address, template FROM pos_businesses WHERE id = ?",
            (business_id,)).fetchone()
        if row is None:
            raise PosError(404, "shop_not_found", "Shop not found.")
        return row

    def _state(self, conn: sqlite3.Connection, shop: sqlite3.Row, user: str) -> Dict[str, Any]:
        following = conn.execute(
            "SELECT 1 FROM shop_follows WHERE business_id = ? AND app_user_id = ?",
            (shop["id"], user)).fetchone() is not None
        followers = conn.execute(
            "SELECT COUNT(*) AS n FROM shop_follows WHERE business_id = ?", (shop["id"],)).fetchone()["n"]
        is_owner = shop["owner_user_id"] == user
        profile = self._profile(conn, shop["id"], private=is_owner)
        own: Dict[str, Any] = {}
        if is_owner:
            kept = self._fields(conn, shop["id"])
            own = {"take_place": self._take_place(conn, shop, kept), "place_by": kept.get("place_by", ""),
                   "place_words": kept.get("place_words", ""), "place_off": bool(kept.get("place_off"))}
        return {
            **own,
            "business_id": shop["id"],
            "name": shop["name"],
            "address": profile["fields"].get("address") or shop["address"],
            "category": (profile["labels"].get("category") or {}).get("en") or shop["template"],
            "followers": int(followers),
            "following": following,
            "is_owner": is_owner,
            # Said, not guessed: the app asks the owner "Where is your shop?" only on a plain "no" here.
            "has_pin": shop_pin(profile["fields"].get("lat"), profile["fields"].get("lng")) is not None,
            "profile": profile,
            "kit": self.kit(conn, shop["id"], shop["template"]),
        }

    def _take_place(self, conn: sqlite3.Connection, shop: sqlite3.Row, fields: Dict[str, str]) -> str:
        """May the owner's phone find where the shop stands? "save" = shown to customers by itself, "ask" = found, then one
        yes, "" = no: it has a place, he took it off the map, or the trade works at the customer's place."""
        if fields.get("place_off") or shop_pin(fields.get("lat"), fields.get("lng")) is not None:
            return ""
        kit = self.kit(conn, shop["id"], shop["template"])
        if kit["main"] in business_kit.VISIT_SUBS:
            return ""
        written = str(fields.get("address") or shop["address"] or "").strip()
        # Only what the owner PICKED himself, and every pick: a broad kind of the short setup, or a tailor beside it, may be a
        # home. A place he once said no to (``place_ask``) is asked about, never shown by itself.
        walk_in = kit["main"] and not kit["inferred"] and set(kit["subs"]) <= set(business_kit.WALK_IN_SUBS)
        return "save" if walk_in and not written and not fields.get("place_ask") else "ask"

    def _profile(self, conn: sqlite3.Connection, business_id: str, private: bool) -> Dict[str, Any]:
        row = conn.execute("SELECT data, verified_at FROM shop_profiles WHERE business_id = ?",
                           (business_id,)).fetchone()
        fields: Dict[str, str] = {}
        if row is not None:
            try:
                fields = {k: str(v) for k, v in json.loads(row["data"]).items() if k in PROFILE_FIELDS and v}
            except ValueError:
                fields = {}
        missing = [k for k in PROFILE_REQUIRED if not fields.get(k)]
        # "verified" only after ASKODOX staff check it (verified_at); filling the form never verifies by itself.
        status = "verified" if row is not None and row["verified_at"] and not missing else (
            "incomplete" if missing else "submitted")
        shown = fields if private else {k: v for k, v in fields.items() if k not in PROFILE_PRIVATE}
        return {"fields": shown, "missing": missing, "status": status,
                "labels": category_labels(fields.get("category", ""), fields.get("subcategory", "")),
                "more": [{"key": n["key"], "en": n["en"], "te": n["te"]} for n in business_kit.shop_kit(
                    "", "", fields.get("more", ""))["names"]]}

    def kit(self, conn: sqlite3.Connection, business_id: str, template: str = "") -> Dict[str, Any]:
        """The shop's Business Kit: its picks, ways of working and page family (see ``business_kit.shop_kit``)."""
        fields = self._fields(conn, business_id)
        return business_kit.shop_kit(fields.get("category", ""), fields.get("subcategory", ""), fields.get("more", ""),
                                     template)

    @staticmethod
    def _fields(conn: sqlite3.Connection, business_id: str) -> Dict[str, str]:
        try:
            row = conn.execute("SELECT data FROM shop_profiles WHERE business_id = ?", (business_id,)).fetchone()
            return {k: str(v) for k, v in json.loads(row["data"]).items() if v} if row else {}
        except (sqlite3.OperationalError, ValueError, TypeError):
            return {}

    def save_profile(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        """The owner's own details. Unknown fields are dropped; a changed profile needs a fresh check."""
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            shop = self._shop(conn, business_id)
            if shop["owner_user_id"] != user:
                raise PosError(403, "not_owner", "Only the shop owner can change these details.")
            before = self._fields(conn, business_id)
            fields = {}
            for key, limit in PROFILE_FIELDS.items():
                value = " ".join(str(data.get(key) or "").split())[:limit]
                if value:
                    fields[key] = value
            more = business_kit.parse_more(fields.pop("more", ""), fields.get("subcategory", ""))
            if more:
                fields["more"] = ",".join(more)
            now, old = shop_pin(fields.get("lat"), fields.get("lng")), shop_pin(before.get("lat"), before.get("lng"))
            if now is None:
                fields.pop("lat", None)
                fields.pop("lng", None)
            # A save from a page that never showed the taken place is no answer about it: only another pin is.
            taken = before.get("place_by") == "work" and old is not None
            if taken and now is None:
                fields["lat"], fields["lng"] = before["lat"], before["lng"]
            if now is None or (taken and _apart_m(now, old) < 1):
                fields.update({k: before[k] for k in PLACE_KEYS if before.get(k)})
            if now is None and old is not None and not taken:  # his own place goes: never back by itself
                fields.update({"place_ask": "1", **self._staff_pin(conn, shop, before)})
            self._follow_main_pick(conn, shop, before.get("subcategory", ""), fields.get("subcategory", ""))
            conn.execute(
                "INSERT INTO shop_profiles (business_id, data, updated_at, verified_at) VALUES (?, ?, ?, NULL)"
                " ON CONFLICT(business_id) DO UPDATE SET data = excluded.data, updated_at = excluded.updated_at,"
                " verified_at = NULL", (business_id, json.dumps(fields, ensure_ascii=False), _now()))
            return self._state(conn, shop, user)

    def save_pin(self, business_id: str, user: str, lat: Any, lng: Any, address: str = "", by: str = "") -> Dict[str, Any]:
        """Only the place on the map: every other detail and ASKODOX's check stay (``save_profile`` replaces them all).
        The words are taken only where the shop has no address yet, never over the owner's own. ``by`` "work" = the phone
        found it where the bills are made: written only while the shop may be shown by itself (``_take_place``), its words
        stay private until he says yes; ``taken`` says which."""
        pin = shop_pin(lat, lng)
        if pin is None:
            raise PosError(400, "pin", "The shop location is not valid.")
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            shop = self._shop(conn, business_id)
            if shop["owner_user_id"] != user:
                raise PosError(403, "not_owner", "Only the shop owner can change these details.")
            fields = self._fields(conn, business_id)
            words = " ".join(str(address or "").split())[:PROFILE_FIELDS["address"]]
            if by == "work" and (self._take_place(conn, shop, fields) != "save" or self._other_shop_at(conn, shop, pin)):
                return {**self._state(conn, shop, user), "taken": False}
            for key in PLACE_KEYS:
                fields.pop(key, None)
            fields["lat"], fields["lng"] = f"{pin[0]:.6f}", f"{pin[1]:.6f}"
            if by == "work":
                fields.update({"place_by": "work", **({"place_words": words} if words else {})})
            elif words and not fields.get("address") and not shop["address"]:
                fields["address"] = words
            self._keep(conn, business_id, fields)
            return {**self._state(conn, shop, user), "taken": True}

    def remove_pin(self, business_id: str, user: str) -> Dict[str, Any]:
        """The owner takes the shop off the map: at once, and never by itself again. The address in words is his own."""
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            shop = self._shop(conn, business_id)
            if shop["owner_user_id"] != user:
                raise PosError(403, "not_owner", "Only the shop owner can change these details.")
            before = self._fields(conn, business_id)
            fields = {k: v for k, v in before.items() if k not in ("lat", "lng", *PLACE_KEYS)}
            self._keep(conn, business_id, {**fields, **self._staff_pin(conn, shop, before), "place_off": "1"})
            return self._state(conn, shop, user)

    def ask_first(self, business_id: str, user: str) -> None:
        """He said "my shop is not here" while making it: a place found later is asked about, never shown by itself."""
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            shop = self._shop(conn, business_id)
            fields = self._fields(conn, business_id)
            if shop["owner_user_id"] == user and shop_pin(fields.get("lat"), fields.get("lng")) is None:
                self._keep(conn, business_id, {**fields, "place_ask": "1"})

    @staticmethod
    def _staff_pin(conn: sqlite3.Connection, shop: sqlite3.Row, before: Dict[str, str]) -> Dict[str, str]:
        """His own pin leaves the public map: his staff go on checking in there tomorrow. Kept only where there is staff, seen
        by the team alone, gone with the next place he marks. Never a place the phone took by itself."""
        pin = shop_pin(before.get("lat"), before.get("lng"))
        if pin is None or before.get("place_by") == "work":
            return {"staff_pin": before["staff_pin"]} if before.get("staff_pin") else {}
        team = conn.execute("SELECT 1 FROM pos_members WHERE business_id = ? AND active = 1 AND role != 'owner' LIMIT 1",
                            (shop["id"],)).fetchone()
        return {"staff_pin": f"{pin[0]:.6f},{pin[1]:.6f}"} if team else {}

    @staticmethod
    def _keep(conn: sqlite3.Connection, business_id: str, fields: Dict[str, str]) -> None:
        conn.execute(
            "INSERT INTO shop_profiles (business_id, data, updated_at, verified_at) VALUES (?, ?, ?, NULL)"
            " ON CONFLICT(business_id) DO UPDATE SET data = excluded.data, updated_at = excluded.updated_at",
            (business_id, json.dumps(fields, ensure_ascii=False), _now()))

    def _other_shop_at(self, conn: sqlite3.Connection, shop: sqlite3.Row, pin: Tuple[float, float]) -> bool:
        """The owner sits in one shop and bills for the other: that spot is the other shop's already."""
        for row in conn.execute("SELECT id FROM pos_businesses WHERE owner_user_id = ? AND id != ?",
                                (shop["owner_user_id"], shop["id"])).fetchall():
            fields = self._fields(conn, row["id"])
            other = shop_pin(fields.get("lat"), fields.get("lng"))
            if other is not None and _apart_m(other, pin) < SAME_PLACE_M:
                return True
        return False

    @staticmethod
    def _follow_main_pick(conn: sqlite3.Connection, shop: sqlite3.Row, old_main: str, new_main: str) -> None:
        """Owner rule (2026-11-24): the category is picked ONCE and the setup follows. When the MAIN pick changes (or
        a 'General' shop picks one), the shop's kind + ready catalogue follow it. Kinds are the POS kinds only."""
        found = business_kit.sub(new_main)
        if found is None or (new_main == old_main and shop["template"] != "general"):
            return
        from app.services.pos_store import TEMPLATES

        kind = found["kind"] if found["kind"] in TEMPLATES else "general"
        try:
            conn.execute("UPDATE pos_businesses SET template = ?, catalogue_template = ?, updated_at = ? WHERE id = ?",
                         (kind, found["catalogue"] or None, _now(), shop["id"]))
        except sqlite3.OperationalError:  # an older store without the catalogue column
            conn.execute("UPDATE pos_businesses SET template = ?, updated_at = ? WHERE id = ?", (kind, _now(), shop["id"]))

    # ---- what customers ask (owner 2026-11-24): Business Kit questions of the shop's picks + customers' own questions.

    def _qa_rows(self, conn: sqlite3.Connection, business_id: str) -> Dict[str, sqlite3.Row]:
        return {r["qkey"]: r for r in conn.execute("SELECT * FROM shop_qa WHERE business_id = ?", (business_id,))}

    def questions(self, business_id: str, user: str) -> Dict[str, Any]:
        """The owner's list: customers' own questions waiting for an answer first, then the usual questions of the
        shop's picks. Each answer is given once; customers then get it."""
        with self._connect() as conn:
            shop = self._shop(conn, business_id)
            if shop["owner_user_id"] != user:
                raise PosError(403, "not_owner", "Only the shop owner can answer for this shop.")
            kit = self.kit(conn, business_id, shop["template"])
            rows = self._qa_rows(conn, business_id)
        out: List[Dict[str, Any]] = []
        for key, r in sorted(rows.items(), key=lambda kv: kv[1]["last_asked_at"] or "", reverse=True):
            if r["source"] in ("customer", "video"):
                out.append({"key": key, "question": r["question"], "answer": r["answer"], "source": r["source"],
                            "asked": int(r["asked"] or 0)})
        for q in business_kit.questions(kit["subs"]):
            r = rows.get(q["key"])
            out.append({"key": q["key"], "question": q["question"], "answer": r["answer"] if r else "", "source": "kit",
                        "asked": int(r["asked"] or 0) if r else 0, "sub_en": q["sub_en"], "sub_te": q["sub_te"]})
        waiting = sum(1 for q in out if q["asked"] and not q["answer"])
        return {"questions": out, "waiting": waiting, "kit": kit}

    def save_answers(self, business_id: str, user: str, answers: Dict[str, Any]) -> Dict[str, Any]:
        with self._connect() as conn:
            shop = self._shop(conn, business_id)
            if shop["owner_user_id"] != user:
                raise PosError(403, "not_owner", "Only the shop owner can answer for this shop.")
            kit = {q["key"]: q for q in business_kit.questions(self.kit(conn, business_id, shop["template"])["subs"])}
            rows = self._qa_rows(conn, business_id)
            now = _now()
            for key, value in (answers or {}).items():
                key = str(key)[:40]
                text = " ".join(str(value or "").split())[:MAX_ANSWER]
                if key in rows:
                    conn.execute("UPDATE shop_qa SET answer = ?, updated_at = ? WHERE business_id = ? AND qkey = ?",
                                 (text, now, business_id, key))
                elif key in kit and text:
                    conn.execute("INSERT INTO shop_qa (business_id, qkey, question, answer, source, updated_at)"
                                 " VALUES (?, ?, ?, ?, 'kit', ?)", (business_id, key, kit[key]["question"], text, now))
        return self.questions(business_id, user)

    def add_said(self, business_id: str, user: str, pairs: List[Dict[str, Any]]) -> Dict[str, Any]:
        """Owner 2026-12-04: what the seller SAID in the shop video ("delivery all over AP", "6 months warranty"),
        turned into question + answer, saved after the owner's one yes -- customers then get these answers.
        The owner's own words only; a question already there gets the new answer."""
        import hashlib

        saved = 0
        with self._connect() as conn:
            shop = self._shop(conn, business_id)
            if shop["owner_user_id"] != user:
                raise PosError(403, "not_owner", "Only the shop owner can answer for this shop.")
            now = _now()
            for pair in (pairs or [])[:12]:
                if not isinstance(pair, dict):
                    continue
                question = " ".join(str(pair.get("question") or "").split())[:MAX_QUESTION]
                answer = " ".join(str(pair.get("answer") or "").split())[:MAX_ANSWER]
                if len(question) < 4 or len(answer) < 2:
                    continue
                norm = " ".join(business_kit.tokens(question)) or question.lower()
                key = "v:" + hashlib.sha1(norm.encode("utf-8")).hexdigest()[:12]
                if conn.execute("SELECT 1 FROM shop_qa WHERE business_id = ? AND qkey = ?", (business_id, key)).fetchone():
                    conn.execute("UPDATE shop_qa SET answer = ?, updated_at = ? WHERE business_id = ? AND qkey = ?",
                                 (answer, now, business_id, key))
                else:
                    conn.execute("INSERT INTO shop_qa (business_id, qkey, question, answer, source, updated_at)"
                                 " VALUES (?, ?, ?, ?, 'video', ?)", (business_id, key, question, answer, now))
                saved += 1
        return {"saved": saved}

    def asked(self, business_id: str, key: str, question: str, source: str) -> bool:
        """A customer asked (a Business Kit question with no answer yet, or their own). True when the owner should be
        told now: once per question per day."""
        now = datetime.now(timezone.utc)
        with self._connect() as conn:
            row = conn.execute("SELECT told_owner_at FROM shop_qa WHERE business_id = ? AND qkey = ?",
                               (business_id, key)).fetchone()
            if row is None:
                conn.execute("INSERT INTO shop_qa (business_id, qkey, question, source, asked, last_asked_at,"
                             " told_owner_at, updated_at) VALUES (?, ?, ?, ?, 1, ?, ?, ?)",
                             (business_id, key, question[:MAX_QUESTION], source, now.isoformat(), now.isoformat(),
                              now.isoformat()))
                return True
            tell = not row["told_owner_at"] or row["told_owner_at"][:10] != now.isoformat()[:10]
            conn.execute("UPDATE shop_qa SET asked = asked + 1, last_asked_at = ?" + (", told_owner_at = ?" if tell else "")
                         + " WHERE business_id = ? AND qkey = ?",
                         ((now.isoformat(), now.isoformat()) if tell else (now.isoformat(),)) + (business_id, key))
            return tell

    def known_answers(self, business_id: str) -> List[Dict[str, Any]]:
        """Every question this shop can be asked: kit questions of its picks + customers' own, with any answer."""
        with self._connect() as conn:
            row = conn.execute("SELECT template FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
            kit = self.kit(conn, business_id, row["template"] if row else "")
            rows = self._qa_rows(conn, business_id)
        out = [{"key": q["key"], "question": q["question"], "answer": rows[q["key"]]["answer"] if q["key"] in rows else "",
                "source": "kit"} for q in business_kit.questions(kit["subs"])]
        out += [{"key": k, "question": r["question"], "answer": r["answer"], "source": r["source"]}
                for k, r in rows.items() if r["source"] in ("customer", "video")]
        return out

    def get(self, business_id: str, user: str) -> Dict[str, Any]:
        with self._connect() as conn:
            return self._state(conn, self._shop(conn, business_id), user)

    def follow(self, business_id: str, user: str) -> Dict[str, Any]:
        with self._connect() as conn:
            shop = self._shop(conn, business_id)
            if shop["owner_user_id"] == user:
                raise PosError(409, "own_shop", "A shop cannot be followed by its own owner.")
            conn.execute(
                "INSERT OR IGNORE INTO shop_follows (business_id, app_user_id, created_at) VALUES (?, ?, ?)",
                (business_id, user, _now()))
            return self._state(conn, shop, user)

    def unfollow(self, business_id: str, user: str) -> Dict[str, Any]:
        with self._connect() as conn:
            shop = self._shop(conn, business_id)
            conn.execute("DELETE FROM shop_follows WHERE business_id = ? AND app_user_id = ?", (business_id, user))
            return self._state(conn, shop, user)

    def my_follows(self, user: str) -> List[Dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT b.id, b.name, b.address, b.template, f.created_at FROM shop_follows f"
                " JOIN pos_businesses b ON b.id = f.business_id WHERE f.app_user_id = ?"
                " ORDER BY f.created_at DESC LIMIT 200", (user,)).fetchall()
        return [{"business_id": r["id"], "name": r["name"], "address": r["address"],
                 "category": r["template"], "followed_at": r["created_at"]} for r in rows]

    # ---- the owner's daily picture (the picture is made on the phone, with the shop name and ASKODOX brand burned in)

    def post(self, business_id: str, user: str, caption: str, image: bytes) -> Dict[str, Any]:
        caption = (caption or "").strip()
        if not caption or len(caption) > MAX_CAPTION:
            raise PosError(400, "caption", "Caption is required (up to 300 characters).")
        if not image.startswith(PNG_MAGIC) or len(image) > MAX_IMAGE_BYTES:
            raise PosError(400, "image", "Send a PNG picture up to 900 KB.")
        # Kept as JPEG: ten PNG cards made one page open 2 to 27 MB (full audit 2026-12-28). Every app reads both.
        image = small_picture.small(image, side=POST_SIDE, quality=82)[0]
        with self._connect() as conn:
            shop = self._shop(conn, business_id)
            if shop["owner_user_id"] != user:
                raise PosError(403, "not_owner", "Only the shop owner can post for this shop.")
            now = datetime.now(timezone.utc)
            day = now.strftime("%Y-%m-%d")
            if conn.execute("SELECT 1 FROM shop_posts WHERE business_id = ? AND day = ?",
                            (business_id, day)).fetchone():
                raise PosError(409, "already_posted_today", "This shop already posted today. Try tomorrow.")
            post_id = f"spost_{uuid.uuid4().hex[:20]}"
            conn.execute("INSERT INTO shop_posts (id, business_id, caption, day, created_at, image)"
                         " VALUES (?, ?, ?, ?, ?, ?)", (post_id, business_id, caption, day, now.isoformat(),
                                                        sqlite3.Binary(image)))
            conn.execute("DELETE FROM shop_posts WHERE business_id = ? AND id NOT IN (SELECT id FROM shop_posts WHERE"
                         " business_id = ? ORDER BY created_at DESC LIMIT ?)", (business_id, business_id, POSTS_KEPT))
            return {"id": post_id, "business_id": business_id, "caption": caption, "day": day,
                    "created_at": now.isoformat()}

    def feed(self, user: str, limit: int = 10, *, pictures: bool = True) -> List[Dict[str, Any]]:
        """Pictures from the shops this person follows, newest first (never the followers themselves).
        The picture comes as base64 so the app needs no second request (at most 10 at a time); ``pictures=False`` = the
        app loads each one by its id when it comes into view."""
        picture = "p.image" if pictures else "x''"
        with self._connect() as conn:
            rows = conn.execute(
                f"SELECT p.id, p.caption, p.created_at, {picture} AS image,"
                " b.id AS business_id, b.name FROM shop_posts p"
                " JOIN shop_follows f ON f.business_id = p.business_id AND f.app_user_id = ?"
                " JOIN pos_businesses b ON b.id = p.business_id"
                " ORDER BY p.created_at DESC LIMIT ?", (user, max(1, min(int(limit), 10)))).fetchall()
        return [{"id": r["id"], "caption": r["caption"], "created_at": r["created_at"],
                 "business_id": r["business_id"], "shop_name": r["name"],
                 "credit": f"Created by {r['name']} · ASKODOX",
                 "image_base64": base64.b64encode(bytes(r["image"])).decode("ascii")} for r in rows]

    def image(self, post_id: str, user: str) -> bytes:
        """The picture. Only the owner and people who follow the shop can open it."""
        with self._connect() as conn:
            row = conn.execute(
                "SELECT p.image, p.business_id, b.owner_user_id FROM shop_posts p"
                " JOIN pos_businesses b ON b.id = p.business_id WHERE p.id = ?", (post_id,)).fetchone()
            if row is None:
                raise PosError(404, "post_not_found", "Post not found.")
            allowed = row["owner_user_id"] == user or conn.execute(
                "SELECT 1 FROM shop_follows WHERE business_id = ? AND app_user_id = ?",
                (row["business_id"], user)).fetchone() is not None
            if not allowed:
                raise PosError(403, "not_follower", "Follow this shop to open its picture.")
            return bytes(row["image"])
