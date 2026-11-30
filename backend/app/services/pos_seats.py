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
"""
from __future__ import annotations

import re
import sqlite3
import string
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional

from app.services.account_identity import phone_key
from app.services.pos_store import IST, PosError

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
]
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


def _row_of(seat: str) -> str:
    return re.match(r"[A-Z]+", seat).group(0)


class PosSeats:
    def __init__(self, store: Any, *, notify: Optional[Callable[[str, str, str, str, str], Any]] = None,
                 clock: Optional[Callable[[], datetime]] = None) -> None:
        self.store = store
        self.notify = notify or (lambda user, title, body, route, key: None)
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        with store._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)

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
            if existing is not None and (rows, per_row) != (existing["rows"], existing["per_row"]):
                busy = conn.execute("SELECT COUNT(*) AS n FROM pos_seat_shows WHERE unit_id = ? AND status = 'open'",
                                    (unit_id,)).fetchone()["n"]
                if busy:
                    raise PosError(409, "has_shows", "This one has open shows; its seats cannot change now.")
            conn.execute(
                "INSERT INTO pos_seat_units(id, business_id, name, rows, per_row, classes, active, updated_at) "
                "VALUES (?,?,?,?,?,?,1,?) ON CONFLICT(id) DO UPDATE SET name = excluded.name, rows = excluded.rows, "
                "per_row = excluded.per_row, classes = excluded.classes, updated_at = excluded.updated_at",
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
            import json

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
            return self._show_view(conn, row, seat_map=True)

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
        conn.execute("INSERT INTO pos_seat_tickets(id, business_id, show_id, seats, amount_paise, customer_user, name,"
                     " phone, status, by_user, created_at) VALUES (?,?,?,?,?,?,?,?, 'booked', ?, ?)",
                     (ticket_id, business_id, show_id, ",".join(wanted), amount, customer_user, name, phone, by,
                      self._now()))
        for s in wanted:
            conn.execute("INSERT INTO pos_seat_holds(show_id, seat, ticket_id) VALUES (?,?,?)", (show_id, s, ticket_id))
        return {"id": ticket_id, "show_id": show_id, "title": show["title"], "unit": unit["name"], "seats": wanted,
                "amount_paise": amount, "status": "booked",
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
            key = phone_key(user)
            ticket = self._hold(conn, business_id, show_id, seats, by=user, customer_user=user, name="",
                                phone=key[-10:] if key else "")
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
                              customer_user=f"app-phone-{digits}" if len(digits) == 10 else "",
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
        with self.store._connect() as conn:
            rows = conn.execute("SELECT t.*, s.title, s.starts_at FROM pos_seat_tickets t JOIN pos_seat_shows s ON"
                                " s.id = t.show_id WHERE t.customer_user = ? ORDER BY s.starts_at DESC LIMIT 50",
                                (user,)).fetchall()
            return [{"id": r["id"], "business_id": r["business_id"], "title": r["title"], "seats": r["seats"].split(","),
                     "amount_paise": r["amount_paise"], "status": r["status"],
                     "when": datetime.fromisoformat(r["starts_at"]).astimezone(IST).strftime("%d %b %I:%M %p")}
                    for r in rows]

    def cancel_mine(self, user: str, ticket_id: str) -> Dict[str, Any]:
        with self.store._tx() as conn:
            row = conn.execute("SELECT t.*, s.starts_at FROM pos_seat_tickets t JOIN pos_seat_shows s ON s.id ="
                               " t.show_id WHERE t.id = ? AND t.customer_user = ?", (ticket_id, user)).fetchone()
            if row is None:
                raise PosError(404, "ticket", "Ticket not found.")
            if row["status"] != "booked":
                raise PosError(409, "done", "This ticket is already closed.")
            if datetime.fromisoformat(row["starts_at"]) < self.clock() + timedelta(hours=1):
                raise PosError(409, "too_late", "Less than an hour to the show: ask the business to cancel.")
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
