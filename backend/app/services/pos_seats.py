"""Business Kit way 8 (owner 2026-11-30): SEATS / TICKETS -- one engine for every business that sells numbered seats
for a show or a trip: a cinema's screens, a bus operator's buses, a concert / event hall, a launch / ferry, a
sleeper coach. No per-category code: the kit decides which shop sees it.

* A UNIT is what has the seats (Screen 1, Bus AP 16 X 1234): a name, rows x seats per row, optional row classes
  (e.g. rows A-C "Silver", D-H "Gold"). One owner can have many units (4 screens, 100 buses).
* A SHOW is one run of a unit: a title (movie / route "Vijayawada → Hyderabad"), a start time and a price per class.
* A TICKET holds seats of one show. Two tickets never hold the same seat of the same show (checked in one tx).
  Customers book from the app (signed in, max 10 seats a ticket, max 3 open tickets per show); the counter sells
  walk-in tickets. A ticket moves booked -> used, or cancelled (seats free again).

ASKODOX never holds the money: the price is a RECORD; the customer pays the business (its own UPI QR / counter).

Owner 2026-12-11 (BookMyShow kind of booking, no partner needed):
* Every ticket carries a random ENTRY TOKEN; the customer's ticket shows the QR text ``ASKODOX-TICKET:<id>.<token>``.
  At the gate the venue's camera reads it: a preview says the title / seats / time and asks
  "లోపలికి పంపనా? అవును / సరిచెయ్యి / కాదు" (owner 2026-12-20: no ఆపు); only అవును marks it used. A used / cancelled / wrong / other-shop ticket is refused.
* Shows NEAR ME across every venue (map pin in the shop profile), with title words and a day.
* Repeat shows: "11:00, 14:00, 18:00, 21:00 for 7 days" in one go (existing ones skipped).
* Each venue sets its own cancel rule (hours before the show, default 1).
* Big chains / bus / rail inventory need partners: app/services/ticket_partners.py, flag ``tickets.partner_inventory`` (OFF).
"""
from __future__ import annotations

import hmac
import json
import re
import secrets
import sqlite3
import string
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional

from app.services.account_identity import account_of, indian_key
from app.services.pos_store import IST, PosError, tables_once

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS pos_seat_units (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, name TEXT NOT NULL,"
    " rows INTEGER NOT NULL, per_row INTEGER NOT NULL, classes TEXT NOT NULL DEFAULT '', active INTEGER NOT NULL"
    " DEFAULT 1, updated_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS pos_seat_shows (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, unit_id TEXT NOT NULL,"
    " title TEXT NOT NULL, starts_at TEXT NOT NULL, prices TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'open',"
    " created_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS pos_seat_tickets (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, show_id TEXT NOT NULL,"
    " seats TEXT NOT NULL, amount_paise INTEGER NOT NULL, customer_user TEXT NOT NULL DEFAULT '', name TEXT NOT NULL"
    " DEFAULT '', phone TEXT NOT NULL DEFAULT '', status TEXT NOT NULL DEFAULT 'booked', by_user TEXT NOT NULL,"
    " created_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS pos_seat_holds (show_id TEXT NOT NULL, seat TEXT NOT NULL, ticket_id TEXT NOT NULL,"
    " PRIMARY KEY (show_id, seat))",
    "CREATE TABLE IF NOT EXISTS pos_seat_rules (business_id TEXT PRIMARY KEY, cancel_hours INTEGER NOT NULL DEFAULT 1,"
    " updated_at TEXT NOT NULL)",
]
# Added after the first release: safe on an existing database (duplicate column = already there).
COLUMNS = [
    ("pos_seat_tickets", "entry_token", "TEXT NOT NULL DEFAULT ''"),
    ("pos_seat_tickets", "used_at", "TEXT NOT NULL DEFAULT ''"),
]
ENTRY_PREFIX = "ASKODOX-TICKET:"
DEFAULT_CANCEL_HOURS, MAX_CANCEL_HOURS = 1, 72
MAX_REPEAT_TIMES, MAX_REPEAT_DAYS = 8, 14
NEAR_KM, MAX_NEAR_KM, NEAR_LIMIT = 25.0, 60.0, 40
GATE_WARN_HOURS = 3
MAX_ROWS, MAX_PER_ROW = 40, 60
MAX_SEATS_PER_TICKET = 10
MAX_OPEN_PER_SHOW = 3
MAX_PAISE = 1_00_000_00
ROW_LETTERS = [c for c in string.ascii_uppercase] + [f"{a}{b}" for a in "AB" for b in string.ascii_uppercase]


def _id(prefix: str) -> str:
    return f"{prefix}_{uuid.uuid4().hex[:20]}"


def _clean(value: Any, limit: int) -> str:
    return re.sub(r"\s+", " ", str(value or "")).strip()[:limit]


def seat_names(rows: int, per_row: int) -> List[str]:
    return [f"{ROW_LETTERS[r]}{n}" for r in range(rows) for n in range(1, per_row + 1)]


def parse_classes(text: str, rows: int) -> Dict[str, str]:
    """'A-C Silver, D-H Gold' -> {row letter: class}; rows not named = 'Normal'."""
    out = {ROW_LETTERS[r]: "Normal" for r in range(rows)}
    for part in re.split(r"[,;\n]", text or ""):
        m = re.match(r"\s*([A-Z]{1,2})\s*(?:-\s*([A-Z]{1,2}))?\s+(.+?)\s*$", part.strip(), re.IGNORECASE)
        if not m:
            continue
        first, last, name = m.group(1).upper(), (m.group(2) or m.group(1)).upper(), _clean(m.group(3), 20)
        if first not in ROW_LETTERS or last not in ROW_LETTERS:
            continue
        for r in range(ROW_LETTERS.index(first), ROW_LETTERS.index(last) + 1):
            if r < rows:
                out[ROW_LETTERS[r]] = name
    return out


def _token() -> str:
    return secrets.token_urlsafe(12)


def entry_code(ticket_id: str, token: str) -> str:
    """The text inside a ticket's QR (and printed under it)."""
    return f"{ENTRY_PREFIX}{ticket_id}.{token}"


def parse_entry(code: Any) -> Optional[tuple]:
    """'ASKODOX-TICKET:tk_x.token' -> (ticket_id, token); anything else -> None."""
    text = str(code or "").strip()
    if not text.upper().startswith(ENTRY_PREFIX):
        return None
    body = text[len(ENTRY_PREFIX):]
    ticket_id, _, token = body.partition(".")
    if not re.fullmatch(r"tk_[0-9a-f]{20}", ticket_id) or not re.fullmatch(r"[A-Za-z0-9_\-]{8,40}", token):
        return None
    return ticket_id, token


def _when(iso: str) -> str:
    return datetime.fromisoformat(iso).astimezone(IST).strftime("%d %b %I:%M %p")


def _prices(unit: sqlite3.Row, prices_in: Dict[str, Any]) -> Dict[str, int]:
    """One price (paise) per seat class of the unit; ``all`` covers every class not named."""
    classes = sorted(set(parse_classes(unit["classes"], unit["rows"]).values()))
    prices: Dict[str, int] = {}
    for cls in classes:
        try:
            p = int(prices_in.get(cls, prices_in.get("all", 0)) or 0)
        except (TypeError, ValueError):
            p = 0
        if not (0 < p <= MAX_PAISE):
            raise PosError(400, "prices", f"Give a ticket price for {cls}.")
        prices[cls] = p
    return prices


def _row_of(seat: str) -> str:
    return re.match(r"[A-Z]+", seat).group(0)


class PosSeats:
    def __init__(self, store: Any, *, notify: Optional[Callable[[str, str, str, str, str], Any]] = None,
                 clock: Optional[Callable[[], datetime]] = None) -> None:
        self.store = store
        self.notify = notify or (lambda user, title, body, route, key: None)
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        tables_once(store, "pos_seats", SCHEMA, COLUMNS)

    def _now(self) -> str:
        return self.clock().isoformat()

    # ---------------------------------------------------------------- units (the shop)
    def units(self, business_id: str, user: str) -> List[Dict[str, Any]]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "settings")
            rows = conn.execute("SELECT * FROM pos_seat_units WHERE business_id = ? AND active = 1 ORDER BY name",
                                (business_id,)).fetchall()
            return [self._unit_view(r) for r in rows]

    @staticmethod
    def _unit_view(row: sqlite3.Row) -> Dict[str, Any]:
        classes = parse_classes(row["classes"], row["rows"])
        return {"id": row["id"], "name": row["name"], "rows": row["rows"], "per_row": row["per_row"],
                "seats": row["rows"] * row["per_row"], "classes_text": row["classes"],
                "classes": sorted(set(classes.values()))}

    def save_unit(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        name = _clean(data.get("name"), 40)
        try:
            rows, per_row = int(data.get("rows") or 0), int(data.get("per_row") or 0)
        except (TypeError, ValueError):
            raise PosError(400, "size", "Rows and seats per row must be numbers.")
        if not name:
            raise PosError(400, "name", "Give the screen / bus a name.")
        if not (1 <= rows <= MAX_ROWS and 1 <= per_row <= MAX_PER_ROW):
            raise PosError(400, "size", f"Rows 1-{MAX_ROWS}, seats per row 1-{MAX_PER_ROW}.")
        unit_id = str(data.get("id") or "") or _id("su")
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "settings")
            existing = conn.execute("SELECT * FROM pos_seat_units WHERE id = ? AND business_id = ?",
                                    (unit_id, business_id)).fetchone()
            if data.get("id") and existing is None:  # an id of another shop: the public shows page names them (full audit 2026-12-28)
                raise PosError(404, "unit", "Pick a screen / bus first.")
            if existing is not None and (rows, per_row) != (existing["rows"], existing["per_row"]):
                busy = conn.execute("SELECT COUNT(*) AS n FROM pos_seat_shows WHERE unit_id = ? AND status = 'open'",
                                    (unit_id,)).fetchone()["n"]
                if busy:
                    raise PosError(409, "has_shows", "This one has open shows; its seats cannot change now.")
            conn.execute(
                "INSERT INTO pos_seat_units(id, business_id, name, rows, per_row, classes, active, updated_at) "
                "VALUES (?,?,?,?,?,?,1,?) ON CONFLICT(id) DO UPDATE SET name = excluded.name, rows = excluded.rows, "
                "per_row = excluded.per_row, classes = excluded.classes, updated_at = excluded.updated_at "
                "WHERE pos_seat_units.business_id = excluded.business_id",
                (unit_id, business_id, name, rows, per_row, _clean(data.get("classes"), 200), self._now()))
            row = conn.execute("SELECT * FROM pos_seat_units WHERE id = ?", (unit_id,)).fetchone()
            return self._unit_view(row)

    # ---------------------------------------------------------------- shows
    def add_show(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        title = _clean(data.get("title"), 80)
        try:
            starts = datetime.fromisoformat(str(data.get("starts_at") or ""))
        except ValueError:
            raise PosError(400, "starts_at", "Start time must be like 2026-12-05T18:30.")
        if starts.tzinfo is None:
            starts = starts.replace(tzinfo=IST)
        if not title:
            raise PosError(400, "title", "Say the movie / route / event name.")
        if starts < self.clock() - timedelta(hours=1) or starts > self.clock() + timedelta(days=120):
            raise PosError(400, "starts_at", "The show must be today or within 120 days.")
        prices_in = data.get("prices") or {}
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "settings")
            unit = conn.execute("SELECT * FROM pos_seat_units WHERE id = ? AND business_id = ? AND active = 1",
                                (str(data.get("unit_id") or ""), business_id)).fetchone()
            if unit is None:
                raise PosError(404, "unit", "Pick a screen / bus first.")
            prices = _prices(unit, prices_in)
            show_id = _id("sh")
            conn.execute("INSERT INTO pos_seat_shows(id, business_id, unit_id, title, starts_at, prices, status,"
                         " created_at) VALUES (?,?,?,?,?,?, 'open', ?)",
                         (show_id, business_id, unit["id"], title, starts.astimezone(timezone.utc).isoformat(),
                          json.dumps(prices), self._now()))
            return self._show_view(conn, conn.execute("SELECT * FROM pos_seat_shows WHERE id = ?",
                                                      (show_id,)).fetchone())

    def _show_view(self, conn: sqlite3.Connection, show: sqlite3.Row, *, seat_map: bool = False) -> Dict[str, Any]:
        import json

        unit = conn.execute("SELECT * FROM pos_seat_units WHERE id = ?", (show["unit_id"],)).fetchone()
        taken = {r["seat"] for r in conn.execute("SELECT seat FROM pos_seat_holds WHERE show_id = ?", (show["id"],))}
        total = unit["rows"] * unit["per_row"]
        view = {"id": show["id"], "unit_id": unit["id"], "unit": unit["name"], "title": show["title"],
                "starts_at": show["starts_at"], "status": show["status"], "prices": json.loads(show["prices"]),
                "seats": total, "free": total - len(taken),
                "when": datetime.fromisoformat(show["starts_at"]).astimezone(IST).strftime("%d %b %I:%M %p")}
        if seat_map:
            classes = parse_classes(unit["classes"], unit["rows"])
            view["map"] = [[{"seat": f"{ROW_LETTERS[r]}{n}", "class": classes[ROW_LETTERS[r]],
                             "taken": f"{ROW_LETTERS[r]}{n}" in taken} for n in range(1, unit["per_row"] + 1)]
                           for r in range(unit["rows"])]
        return view

    def shows(self, business_id: str, user: Optional[str] = None, *, public: bool = False) -> List[Dict[str, Any]]:
        """Open shows from one hour ago on. ``public`` = what customers see (no permission needed)."""
        since = (self.clock() - timedelta(hours=1)).isoformat()
        with self.store._connect() as conn:
            if not public:
                self.store._require(conn, business_id, user, "customers")
            rows = conn.execute("SELECT * FROM pos_seat_shows WHERE business_id = ? AND status = 'open' AND starts_at"
                                " >= ? ORDER BY starts_at LIMIT 200", (business_id, since)).fetchall()
            return [self._show_view(conn, r) for r in rows]

    def show(self, business_id: str, show_id: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            row = conn.execute("SELECT * FROM pos_seat_shows WHERE id = ? AND business_id = ?",
                               (show_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "show", "Show not found.")
            view = self._show_view(conn, row, seat_map=True)
            view["cancel_hours"] = self._cancel_hours(conn, business_id)
            return view

    # ---------------------------------------------------------------- tickets
    def _hold(self, conn: sqlite3.Connection, business_id: str, show_id: str, seats: List[str], *, by: str,
              customer_user: str, name: str, phone: str) -> Dict[str, Any]:
        import json

        show = conn.execute("SELECT * FROM pos_seat_shows WHERE id = ? AND business_id = ?",
                            (show_id, business_id)).fetchone()
        if show is None or show["status"] != "open":
            raise PosError(404, "show", "This show is not open for tickets.")
        if datetime.fromisoformat(show["starts_at"]) < self.clock() - timedelta(minutes=30):
            raise PosError(409, "started", "This show has already started.")
        unit = conn.execute("SELECT * FROM pos_seat_units WHERE id = ?", (show["unit_id"],)).fetchone()
        wanted = list(dict.fromkeys(s.strip().upper() for s in seats if str(s).strip()))
        if not wanted or len(wanted) > MAX_SEATS_PER_TICKET:
            raise PosError(400, "seats", f"Pick 1 to {MAX_SEATS_PER_TICKET} seats.")
        valid = set(seat_names(unit["rows"], unit["per_row"]))
        bad = [s for s in wanted if s not in valid]
        if bad:
            raise PosError(400, "seats", f"No such seat: {', '.join(bad)}.")
        taken = [s for s in wanted if conn.execute("SELECT 1 FROM pos_seat_holds WHERE show_id = ? AND seat = ?",
                                                   (show_id, s)).fetchone()]
        if taken:
            raise PosError(409, "taken", f"Already booked: {', '.join(taken)}. Pick other seats.", taken=taken)
        classes = parse_classes(unit["classes"], unit["rows"])
        prices = json.loads(show["prices"])
        amount = sum(int(prices.get(classes[_row_of(s)], 0)) for s in wanted)
        ticket_id = _id("tk")
        token = _token()
        conn.execute("INSERT INTO pos_seat_tickets(id, business_id, show_id, seats, amount_paise, customer_user, name,"
                     " phone, status, by_user, created_at, entry_token) VALUES (?,?,?,?,?,?,?,?, 'booked', ?, ?, ?)",
                     (ticket_id, business_id, show_id, ",".join(wanted), amount, customer_user, name, phone, by,
                      self._now(), token))
        for s in wanted:
            conn.execute("INSERT INTO pos_seat_holds(show_id, seat, ticket_id) VALUES (?,?,?)", (show_id, s, ticket_id))
        return {"id": ticket_id, "show_id": show_id, "title": show["title"], "unit": unit["name"], "seats": wanted,
                "amount_paise": amount, "status": "booked", "qr": entry_code(ticket_id, token),
                "when": datetime.fromisoformat(show["starts_at"]).astimezone(IST).strftime("%d %b %I:%M %p")}

    def book(self, user: str, business_id: str, show_id: str, seats: List[str]) -> Dict[str, Any]:
        """A signed-in customer books seats; the owner is told."""
        with self.store._tx() as conn:
            shop = self.store._business_row(conn, business_id)
            if (shop["status"] or "open") != "open":
                raise PosError(409, "closed", "This business is not taking bookings now.")
            open_n = conn.execute("SELECT COUNT(*) AS n FROM pos_seat_tickets WHERE customer_user = ? AND show_id = ?"
                                  " AND status = 'booked'", (user, show_id)).fetchone()["n"]
            if open_n >= MAX_OPEN_PER_SHOW:
                raise PosError(409, "too_many", "You already have tickets for this show.")
            ticket = self._hold(conn, business_id, show_id, seats, by=user, customer_user=user, name="",
                                phone=indian_key(user))
            owner = shop["owner_user_id"]
        self.notify(owner, f"టికెట్ బుక్ / Ticket booked: {ticket['title']}",
                    f"{', '.join(ticket['seats'])} · {ticket['when']}", f"/biz/{business_id}/seats", f"ticket:{ticket['id']}")
        return ticket

    def sell(self, business_id: str, user: str, show_id: str, seats: List[str], name: str = "",
             phone: str = "") -> Dict[str, Any]:
        """The counter sells walk-in seats."""
        digits = re.sub(r"\D", "", phone or "")[-10:]
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "sell")
            return self._hold(conn, business_id, show_id, seats, by=user,
                              customer_user=account_of(conn, digits),
                              name=_clean(name, 60), phone=digits if len(digits) == 10 else "")

    def _set(self, conn: sqlite3.Connection, ticket: sqlite3.Row, status: str) -> None:
        conn.execute("UPDATE pos_seat_tickets SET status = ? WHERE id = ?", (status, ticket["id"]))
        if status == "cancelled":
            conn.execute("DELETE FROM pos_seat_holds WHERE ticket_id = ?", (ticket["id"],))

    def set_status(self, business_id: str, user: str, ticket_id: str, status: str) -> Dict[str, Any]:
        if status not in ("used", "cancelled"):
            raise PosError(400, "status", "Status must be used or cancelled.")
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "customers")
            row = conn.execute("SELECT * FROM pos_seat_tickets WHERE id = ? AND business_id = ?",
                               (ticket_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "ticket", "Ticket not found.")
            if row["status"] != "booked":
                raise PosError(409, "done", "This ticket is already closed.")
            self._set(conn, row, status)
            return {"id": ticket_id, "status": status}

    def mine(self, user: str) -> List[Dict[str, Any]]:
        """The customer's tickets; a booked one carries its gate QR text (old tickets get a token on first look).
        Each says where to go: the venue's name, address and place on the map."""
        from app.services.shop_follows import profile_place

        with self.store._connect() as conn:
            rows = conn.execute("SELECT t.*, s.title, s.starts_at, b.name AS venue, b.address AS venue_address FROM"
                                " pos_seat_tickets t JOIN pos_seat_shows s ON s.id = t.show_id LEFT JOIN pos_businesses b"
                                " ON b.id = t.business_id WHERE t.customer_user = ? OR (? != '' AND t.phone = ?) ORDER BY"
                                " s.starts_at DESC LIMIT 50", (user, indian_key(user), indian_key(user))).fetchall()
            places = {b: profile_place(conn, b) for b in {r["business_id"] for r in rows}}
            out = []
            for r in rows:
                words, pin = places[r["business_id"]]
                item = {"id": r["id"], "business_id": r["business_id"], "title": r["title"],
                        "seats": r["seats"].split(","), "amount_paise": r["amount_paise"], "status": r["status"],
                        "when": _when(r["starts_at"]), "venue": r["venue"] or "",
                        "address": words or r["venue_address"] or "",
                        "lat": pin[0] if pin else None, "lng": pin[1] if pin else None}
                if r["status"] == "booked":
                    token = r["entry_token"]
                    if not token:
                        token = _token()
                        if not conn.execute("UPDATE pos_seat_tickets SET entry_token = ? WHERE id = ? AND entry_token = ''",
                                            (token, r["id"])).rowcount:  # another look at the same moment gave it one
                            token = conn.execute("SELECT entry_token FROM pos_seat_tickets WHERE id = ?", (r["id"],)).fetchone()[0]
                    item["qr"] = entry_code(r["id"], token)
                out.append(item)
            return out

    def cancel_mine(self, user: str, ticket_id: str) -> Dict[str, Any]:
        with self.store._tx() as conn:
            row = conn.execute("SELECT t.*, s.starts_at FROM pos_seat_tickets t JOIN pos_seat_shows s ON s.id ="
                               " t.show_id WHERE t.id = ? AND (t.customer_user = ? OR (? != '' AND t.phone = ?))",
                               (ticket_id, user, indian_key(user), indian_key(user))).fetchone()
            if row is None:
                raise PosError(404, "ticket", "Ticket not found.")
            if row["status"] != "booked":
                raise PosError(409, "done", "This ticket is already closed.")
            hours = self._cancel_hours(conn, row["business_id"])
            if datetime.fromisoformat(row["starts_at"]) < self.clock() + timedelta(hours=hours):
                raise PosError(409, "too_late",
                               f"Online cancel closes {hours} hour(s) before the show: ask the business to cancel.",
                               te=f"షోకి {hours} గంట(ల) ముందు వరకే ఆన్‌లైన్‌లో రద్దు. షాప్‌ని అడగండి.", hours=hours)
            self._set(conn, row, "cancelled")
            return {"id": ticket_id, "status": "cancelled"}

    def tickets(self, business_id: str, user: str, show_id: str) -> List[Dict[str, Any]]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "customers")
            rows = conn.execute("SELECT * FROM pos_seat_tickets WHERE business_id = ? AND show_id = ? ORDER BY"
                                " created_at", (business_id, show_id)).fetchall()
            return [{"id": r["id"], "seats": r["seats"].split(","), "amount_paise": r["amount_paise"], "name": r["name"],
                     "phone_last4": r["phone"][-4:] if r["phone"] else "", "status": r["status"],
                     "app_customer": bool(r["customer_user"])} for r in rows]

    # ---------------------------------------------------------------- venue cancel rule (owner 2026-12-11)
    @staticmethod
    def _cancel_hours(conn: sqlite3.Connection, business_id: str) -> int:
        row = conn.execute("SELECT cancel_hours FROM pos_seat_rules WHERE business_id = ?", (business_id,)).fetchone()
        return int(row["cancel_hours"]) if row is not None else DEFAULT_CANCEL_HOURS

    def rules(self, business_id: str, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "settings")
            return {"cancel_hours": self._cancel_hours(conn, business_id), "max_cancel_hours": MAX_CANCEL_HOURS}

    def set_cancel_hours(self, business_id: str, user: str, hours: Any) -> Dict[str, Any]:
        try:
            value = int(hours)
        except (TypeError, ValueError):
            raise PosError(400, "cancel_hours", f"Hours must be 0 to {MAX_CANCEL_HOURS}.")
        if not 0 <= value <= MAX_CANCEL_HOURS:
            raise PosError(400, "cancel_hours", f"Hours must be 0 to {MAX_CANCEL_HOURS}.")
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "settings")
            conn.execute("INSERT INTO pos_seat_rules(business_id, cancel_hours, updated_at) VALUES (?,?,?) ON CONFLICT"
                         "(business_id) DO UPDATE SET cancel_hours = excluded.cancel_hours, updated_at ="
                         " excluded.updated_at", (business_id, value, self._now()))
        return {"cancel_hours": value,
                "reply": f"సరే: షోకి {value} గంట(ల) ముందు వరకు కస్టమర్లు ఆన్‌లైన్‌లో రద్దు చేయవచ్చు."}

    # ---------------------------------------------------------------- repeat shows (owner 2026-12-11)
    def add_shows_repeat(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        """Same title at the same times for N days: '11:00, 14:00, 18:00, 21:00' x 7 days in one go. A show that
        already exists for that unit at that start is skipped; past / too far ones are skipped too."""
        title = _clean(data.get("title"), 80)
        if not title:
            raise PosError(400, "title", "Say the movie / route / event name.")
        raw_times = data.get("times") or []
        if isinstance(raw_times, str):
            raw_times = re.split(r"[,\s]+", raw_times)
        times = []
        for t in raw_times:
            m = re.fullmatch(r"([01]?\d|2[0-3])[:.]([0-5]\d)", str(t).strip())
            if m:
                hm = (int(m.group(1)), int(m.group(2)))
                if hm not in times:
                    times.append(hm)
            elif str(t).strip():
                raise PosError(400, "times", f"Time must be like 18:30, not {str(t)[:10]}.")
        if not 1 <= len(times) <= MAX_REPEAT_TIMES:
            raise PosError(400, "times", f"Give 1 to {MAX_REPEAT_TIMES} show times a day.")
        try:
            days = int(data.get("days") or 1)
        except (TypeError, ValueError):
            days = 0
        if not 1 <= days <= MAX_REPEAT_DAYS:
            raise PosError(400, "days", f"Days must be 1 to {MAX_REPEAT_DAYS}.")
        try:
            first = datetime.fromisoformat(str(data.get("start_date") or "")[:10]).date()
        except ValueError:
            raise PosError(400, "start_date", "Start date must be like 2026-12-12.")
        now = self.clock()
        made, skipped, shows = 0, 0, []
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "settings")
            unit = conn.execute("SELECT * FROM pos_seat_units WHERE id = ? AND business_id = ? AND active = 1",
                                (str(data.get("unit_id") or ""), business_id)).fetchone()
            if unit is None:
                raise PosError(404, "unit", "Pick a screen / bus first.")
            prices = _prices(unit, data.get("prices") or {})
            for d in range(days):
                day = first + timedelta(days=d)
                for hh, mm in sorted(times):
                    starts = datetime(day.year, day.month, day.day, hh, mm, tzinfo=IST)
                    if starts < now - timedelta(hours=1) or starts > now + timedelta(days=120):
                        skipped += 1
                        continue
                    at = starts.astimezone(timezone.utc).isoformat()
                    if conn.execute("SELECT 1 FROM pos_seat_shows WHERE unit_id = ? AND starts_at = ? AND status ="
                                    " 'open'", (unit["id"], at)).fetchone():
                        skipped += 1
                        continue
                    show_id = _id("sh")
                    conn.execute("INSERT INTO pos_seat_shows(id, business_id, unit_id, title, starts_at, prices,"
                                 " status, created_at) VALUES (?,?,?,?,?,?, 'open', ?)",
                                 (show_id, business_id, unit["id"], title, at, json.dumps(prices), self._now()))
                    made += 1
                    if len(shows) < 6:
                        shows.append({"id": show_id, "title": title, "when": _when(at)})
        return {"made": made, "skipped": skipped, "shows": shows,
                "reply": f"{made} షోలు పెట్టాను" + (f"; {skipped} ఇప్పటికే ఉన్నవి / గడిచినవి వదిలేశాను." if skipped else ".")}

    # ---------------------------------------------------------------- shows near me (owner 2026-12-11)
    def _pins(self, conn: sqlite3.Connection, ids: List[str]) -> Dict[str, tuple]:
        if not ids:
            return {}
        pins: Dict[str, tuple] = {}
        try:
            marks = ",".join("?" for _ in ids)
            for r in conn.execute(f"SELECT business_id, data FROM shop_profiles WHERE business_id IN ({marks})", ids):
                try:
                    data = json.loads(r["data"] or "{}")
                    lat, lng = float(data.get("lat")), float(data.get("lng"))
                except (TypeError, ValueError):
                    continue
                if -90 <= lat <= 90 and -180 <= lng <= 180 and (lat, lng) != (0.0, 0.0):
                    pins[r["business_id"]] = (lat, lng)
        except sqlite3.OperationalError:
            return {}
        return pins

    def near(self, lat: Any, lng: Any, *, q: str = "", date: str = "", radius_km: Any = NEAR_KM,
             partner_shows: Optional[List[Dict[str, Any]]] = None) -> Dict[str, Any]:
        """Open shows with free seats at venues near a place (their shop-profile map pin), soonest first.
        ``date`` = one day (IST); none = from now to 7 days. ``q`` = title words. Partner shows (TEST) are merged
        only when the caller passes them (flag + tester checked by the route)."""
        from app.services.pos_frontdesk import PosFrontDesk

        try:
            here = (float(lat), float(lng))
        except (TypeError, ValueError):
            raise PosError(400, "place", "Share your place to see shows near you.")
        if not (-90 <= here[0] <= 90 and -180 <= here[1] <= 180):
            raise PosError(400, "place", "Share your place to see shows near you.")
        try:
            radius = max(1.0, min(MAX_NEAR_KM, float(radius_km)))
        except (TypeError, ValueError):
            radius = NEAR_KM
        now = self.clock()
        if date:
            try:
                day = datetime.fromisoformat(str(date)[:10]).date()
            except ValueError:
                raise PosError(400, "date", "Date must be like 2026-12-12.")
            start = datetime(day.year, day.month, day.day, tzinfo=IST)
            since, until = max(start, now - timedelta(minutes=30)), start + timedelta(days=1)
        else:
            since, until = now - timedelta(minutes=30), now + timedelta(days=7)
        words = [w for w in re.split(r"\s+", _clean(q, 60).lower()) if w]
        out: List[Dict[str, Any]] = []
        with self.store._connect() as conn:
            rows = conn.execute(
                "SELECT s.*, b.name AS venue FROM pos_seat_shows s JOIN pos_businesses b ON b.id = s.business_id"
                " WHERE s.status = 'open' AND s.starts_at >= ? AND s.starts_at < ? AND COALESCE(b.status, 'open') ="
                " 'open' ORDER BY s.starts_at LIMIT 500",
                (since.astimezone(timezone.utc).isoformat(), until.astimezone(timezone.utc).isoformat())).fetchall()
            rows = [r for r in rows if all(w in r["title"].lower() for w in words)]
            pins = self._pins(conn, sorted({r["business_id"] for r in rows}))
            for r in rows:
                pin = pins.get(r["business_id"])
                if pin is None:
                    continue
                km = PosFrontDesk._km(here, pin)
                if km > radius:
                    continue
                view = self._show_view(conn, r)
                if view["free"] <= 0:
                    continue
                view.update({"business_id": r["business_id"], "venue": r["venue"], "distance_km": round(km, 1),
                             "partner": False})
                out.append(view)
                if len(out) >= NEAR_LIMIT:
                    break
        for p in partner_shows or []:
            if len(out) >= NEAR_LIMIT + 10:
                break
            out.append({**p, "partner": True})
        out.sort(key=lambda v: (v.get("starts_at") or "", v.get("distance_km") or 0))
        reply = (f"మీ దగ్గర {len(out)} షోలు ఉన్నాయి." if out else "మీ దగ్గర ఇప్పుడు ఖాళీ సీట్లు ఉన్న షోలు లేవు.")
        return {"shows": out, "radius_km": radius, "reply": reply}

    # ---------------------------------------------------------------- gate entry check (owner 2026-12-11)
    def _gate_staff(self, conn: sqlite3.Connection, business_id: str, user: str) -> None:
        try:
            self.store._require(conn, business_id, user, "customers")
        except PosError as first:
            if first.code != "permission":
                raise
            self.store._require(conn, business_id, user, "sell")

    def _gate_ticket(self, conn: sqlite3.Connection, business_id: str, code: Any) -> sqlite3.Row:
        parsed = parse_entry(code)
        if parsed is None:
            raise PosError(400, "not_ticket", "That is not an ASKODOX ticket QR.",
                           te="ఇది ASKODOX టికెట్ QR కాదు. కస్టమర్ ఫోన్‌లోని టికెట్ QR చూపమనండి.")
        ticket_id, token = parsed
        row = conn.execute("SELECT t.*, s.title, s.starts_at, u.name AS unit FROM pos_seat_tickets t JOIN"
                           " pos_seat_shows s ON s.id = t.show_id JOIN pos_seat_units u ON u.id = s.unit_id"
                           " WHERE t.id = ?", (ticket_id,)).fetchone()
        # Another venue's ticket answers like a missing one: never reveal what another shop sold.
        if row is None or row["business_id"] != business_id:
            raise PosError(404, "ticket", "This ticket is not for this venue.",
                           te="ఈ టికెట్ ఇక్కడిది కాదు. లోపలికి పంపవద్దు.")
        if not row["entry_token"] or not hmac.compare_digest(row["entry_token"], token):
            raise PosError(403, "bad_code", "This QR does not match the ticket.",
                           te="ఈ QR టికెట్‌తో సరిపోలలేదు (కాపీ కావచ్చు). లోపలికి పంపవద్దు.")
        if row["status"] == "used":
            at = _when(row["used_at"]) if row["used_at"] else ""
            raise PosError(409, "used", "This ticket was already used.",
                           te=f"ఈ టికెట్ ఇప్పటికే వాడేశారు{(' (' + at + ')') if at else ''}. మళ్ళీ పంపవద్దు.")
        if row["status"] == "cancelled":
            raise PosError(409, "cancelled", "This ticket was cancelled.",
                           te="ఈ టికెట్ రద్దు అయింది. లోపలికి పంపవద్దు.")
        return row

    def _gate_view(self, row: sqlite3.Row) -> Dict[str, Any]:
        starts = datetime.fromisoformat(row["starts_at"])
        now = self.clock()
        warn = ""
        if starts > now + timedelta(hours=GATE_WARN_HOURS):
            warn = f"జాగ్రత్త: ఈ షో {_when(row['starts_at'])} కి, ఇంకా చాలా సమయం ఉంది."
        elif starts < now - timedelta(hours=GATE_WARN_HOURS):
            warn = f"జాగ్రత్త: ఈ షో {_when(row['starts_at'])} కి, అయిపోయి ఉండవచ్చు."
        seats = row["seats"].split(",")
        reply = (f"{row['title']} · {row['unit']} · {_when(row['starts_at'])} · seats {', '.join(seats)}."
                 + (f" {warn}" if warn else "") + " లోపలికి పంపనా? అవును / సరిచెయ్యి / కాదు")
        return {"ticket_id": row["id"], "title": row["title"], "unit": row["unit"], "seats": seats,
                "when": _when(row["starts_at"]), "status": row["status"], "amount_paise": row["amount_paise"],
                "warn": warn, "reply": reply}

    def entry_preview(self, business_id: str, user: str, code: Any) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self._gate_staff(conn, business_id, user)
            return self._gate_view(self._gate_ticket(conn, business_id, code))

    def entry_confirm(self, business_id: str, user: str, code: Any, answer: str) -> Dict[str, Any]:
        """Only అవును (yes) lets the ticket in (marks it used, once). కాదు (no, or the old "stop") changes nothing."""
        if answer not in ("yes", "no", "stop"):
            raise PosError(400, "answer", "Answer yes, no or stop.")
        with self.store._tx() as conn:
            self._gate_staff(conn, business_id, user)
            row = self._gate_ticket(conn, business_id, code)
            view = self._gate_view(row)
            if answer != "yes":
                view.update({"status": row["status"], "let_in": False,
                             "reply": "సరే, లోపలికి పంపలేదు." if answer == "no" else "సరే, ఏమీ మార్చలేదు. టికెట్ అలాగే ఉంది."})
                return view
            changed = conn.execute("UPDATE pos_seat_tickets SET status = 'used', used_at = ? WHERE id = ? AND"
                                   " status = 'booked'", (self._now(), row["id"])).rowcount
            if changed != 1:
                raise PosError(409, "used", "This ticket was already used.", te="ఈ టికెట్ ఇప్పటికే వాడేశారు.")
        view.update({"status": "used", "let_in": True,
                     "reply": f"లోపలికి పంపండి: సీట్లు {', '.join(view['seats'])}."})
        return view
