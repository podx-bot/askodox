"""Agents Meeting (owner 2026-12-04, reference: a voice "team update meeting" where Lead / Accounts / Content agents
report and take orders; design canvas XihJBk8qG1vv3md6rwWirN).

Every person -- shop owner, staff, buyer -- gets a meeting of THEIR agents: each agent says in one or two lines what
happened and what is waiting, and asks ONE yes / no question for the next step ("ఐదుగురికి బాకీ reminder పంపనా?").

The owner's rules (skill askodox-auto-fill-yes-no):

* no setup: the agents come from what the person already does in ASKODOX (bills, baaki, stock, staff, desk, orders);
* the agent asks, the person only says yes / no; "yes" opens the page where that step is ready to approve -- nothing
  is sent, ordered or paid from the meeting itself (same rule as the morning brief, which this reads);
* nothing new is computed by AI (free for ever, no AI Credits); every number is a real count, a part the person may
  not see is simply absent, a part that cannot be read is left out (never shown as 0).
"""
from __future__ import annotations

import json
import sqlite3
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional

from app.services.morning_brief import IST, MorningBrief
from app.services.pos_store import PosError
from app.services.how_many import how_many

ALL = 20  # the meeting reads every task of the brief, not only its top three


def _rupees(paise: int) -> str:
    rupees = int(paise) // 100
    return f"₹{rupees:,}"


def _agent(agent_id: str, name: tuple, report: tuple, *, count: int = 0, ask: Optional[tuple] = None,
           route: str = "", busy: bool = True) -> Dict[str, Any]:
    out: Dict[str, Any] = {"id": agent_id, "name_en": name[0], "name_te": name[1], "report_en": report[0],
                           "report_te": report[1], "count": int(count), "busy": busy}
    if ask:
        out["ask_en"], out["ask_te"] = ask
        out["yes_route"] = route
    elif route:
        out["route"] = route
    return out


class AgentsMeeting:
    def __init__(self, db_path: str, *, clock: Optional[Callable[[], datetime]] = None) -> None:
        self.db_path = db_path
        self.brief = MorningBrief(db_path, clock=clock, limit=ALL) if clock else MorningBrief(db_path, limit=ALL)
        self.clock = self.brief.clock

    def _today(self) -> str:
        return self.clock().astimezone(IST).date().isoformat()

    def _day_start_utc(self) -> str:
        start = self.clock().astimezone(IST).replace(hour=0, minute=0, second=0, microsecond=0)
        return start.astimezone(timezone.utc).isoformat()

    @staticmethod
    def _head(scope: str, agents: List[Dict[str, Any]], **extra: Any) -> Dict[str, Any]:
        busy = [a for a in agents if a["busy"]]
        asks = [a for a in agents if a.get("ask_te")]
        out = {"scope": scope, "agents": agents, "asks": len(asks), "approve_first": True,
               "speak_te": " ".join(f"{a['name_te']}: {a['report_te']}" for a in busy) or "ఈ రోజు అంతా బాగుంది, ఆగి ఉన్న పని లేదు.",
               "speak_en": " ".join(f"{a['name_en']}: {a['report_en']}" for a in busy) or "All good today, nothing waiting."}
        out.update(extra)
        return out

    # ------------------------------------------------------------------ shop --
    def shop(self, store: Any, dues: Any, autos: Any, business_id: str, user: str, terms: Any = None) -> Dict[str, Any]:
        """The shop's agents for a member of the shop (owner, manager, staff -- each sees only their own work)."""
        brief = self.brief.shop(store, dues, autos, business_id, user, terms)
        tasks = {t["key"]: t for t in brief["tasks"]}
        with store._connect() as conn:
            role = store.role_of(conn, business_id, user) or ""
        agents: List[Dict[str, Any]] = []

        # Accounts / baaki: money owed to the shop first (the owner's order of priority).
        dues_t, renew_t = tasks.get("dues"), tasks.get("renewals")
        handled = brief.get("handled") or {}
        if dues_t or renew_t or "payments" in handled:
            parts_en, parts_te = [], []
            if dues_t:
                parts_en.append(f"{dues_t['count']} customers have baaki due; reminders are ready.")
                parts_te.append(f"{dues_t['count']} మందికి బాకీ ఉంది; బాకీ గుర్తులు సిద్ధం.")
            if renew_t:
                parts_en.append(f"{renew_t['count']} memberships end soon.")
                parts_te.append(f"{renew_t['count']} మంది మెంబర్‌షిప్ త్వరలో అయిపోతుంది.")
            if "payments" in handled:
                parts_en.append(f"Yesterday {handled['payments']} payments came in.")
                parts_te.append(f"నిన్న {handled['payments']} పేమెంట్లు వచ్చాయి.")
            ask = route = None
            if dues_t:
                ask, route = (f"Send the baaki reminders ({dues_t['count']})?", f"{dues_t['count']} మందికి బాకీ గుర్తు పంపనా?"), dues_t["route"]
            elif renew_t:
                ask, route = ("Send the renewal reminders?", "Renewal reminder లు పంపనా?"), renew_t["route"]
            agents.append(_agent("accounts", ("Accounts agent", "బాకీ / Accounts agent"),
                                 (" ".join(parts_en), " ".join(parts_te)),
                                 count=(dues_t or {}).get("count", 0) + (renew_t or {}).get("count", 0),
                                 ask=ask, route=route or "", busy=bool(dues_t or renew_t)))

        stock_t = tasks.get("low_stock")
        if stock_t:
            agents.append(_agent(
                "stock", ("Stock agent", "Stock agent"),
                (f"{stock_t['name']} is running low. Items running low in all: {stock_t['count']}.",
                 f"{stock_t['name']} తో సహా {how_many(stock_t['count'], 'ఐటమ్ తక్కువగా ఉంది', 'ఐటమ్స్ తక్కువగా ఉన్నాయి')}."),
                count=stock_t["count"], ask=("Make the supplier order draft?", "Supplier order draft సిద్ధం చేయనా?"),
                route=stock_t["route"]))

        win_t = tasks.get("winback")
        if win_t:
            agents.append(_agent(
                "marketing", ("Marketing agent", "Marketing agent"),
                (f"Regular customers who have not come for {win_t['days']} days: {win_t['count']}.",
                 f"{win_t['count']} మంది రెగ్యులర్ కస్టమర్లు {win_t['days']} రోజులుగా రాలేదు."),
                count=win_t["count"], ask=("Send them a come-back message?", "వాళ్ళకి మళ్ళీ రండి అని మెసేజ్ పంపనా?"),
                route=win_t["route"]))

        yest = tasks.get("yesterday")
        desk = self._desk_today(store, business_id, user)
        if yest or desk:
            en, te = [], []
            if yest:
                en.append(f"Yesterday {yest['count']} bills, {_rupees(yest['amount_paise'])} in all.")
                te.append(f"నిన్న {how_many(yest['count'], 'బిల్లు', 'బిల్లులు')}, మొత్తం {_rupees(yest['amount_paise'])}.")
            if desk:
                en.append(f"Today {desk['orders']} orders so far, {desk['desk']} from the entrance desk, {desk['open']} still running.")
                te.append(f"ఈ రోజు ఇప్పటివరకు {how_many(desk['orders'], 'ఆర్డర్', 'ఆర్డర్లు')}, Desk నుంచి {desk['desk']}, ఇంకా {desk['open']} నడుస్తున్నాయి.")
            agents.append(_agent("orders", ("Orders agent", "Orders agent"), (" ".join(en), " ".join(te)),
                                 count=(desk or {}).get("open", 0),
                                 route=(yest or {}).get("route") or f"/desk/{business_id}", busy=True))

        staff = self._staff_today(store, business_id, user)
        if staff:
            agents.append(_agent(
                "staff", ("Staff agent", "Staff agent"),
                (f"{staff['present']} of {staff['members']} staff marked in today; open tasks: {staff['open_tasks']}.",
                 f"ఈ రోజు {staff['members']} మందిలో {staff['present']} హాజరు వేశారు; {how_many(staff['open_tasks'], 'పని', 'పనులు')} మిగిలాయి."),
                count=staff["open_tasks"], route=f"/biz/{business_id}/staff/today", busy=True))

        mine = self._my_work(store, business_id, user) if role and role != "owner" else None
        if mine:
            agents.append(_agent(
                "my_work", ("My work agent", "నా పని ఏజెంట్"),
                (f"You have {mine['open']} tasks today." + (" Attendance not marked yet." if not mine["marked"] else ""),
                 f"మీకు ఈ రోజు {how_many(mine['open'], 'పని ఉంది', 'పనులు ఉన్నాయి')}." + (" హాజరు ఇంకా వేయలేదు." if not mine["marked"] else "")),
                count=mine["open"],
                ask=None if mine["marked"] else ("Mark your attendance now?", "ఇప్పుడు హాజరు వేయనా?"),
                route=f"/biz/{business_id}/staff/checkin" if not mine["marked"] else f"/biz/{business_id}/staff/person/me"))

        cams = brief.get("cameras")
        if isinstance(cams, dict) and cams.get("busy_hour") is not None:
            agents.append(_agent(
                "cameras", ("Cameras agent", "Cameras agent"),
                (f"Yesterday the busiest hour was {cams['busy_hour']}:00.", f"నిన్న ఎక్కువ రద్దీ {cams['busy_hour']}:00 గంటకు."),
                route=f"/pos/{business_id}/cameras", busy=True))

        tip = brief.get("tip")
        if isinstance(tip, dict) and tip.get("te"):
            agents.append(_agent("advice", ("Advice agent", "సలహా agent"), (tip["en"], tip["te"]),
                                 ask=(f"{tip['button_en']}?", f"{tip['button_te']}?"), route=tip["route"], busy=False))
        cfo = self._cfo(store, dues, business_id, user)
        if cfo:
            agents.insert(0, cfo)
        ceo = self._ceo(store, business_id, user, agents)
        if ceo:
            agents.insert(0, ceo)
        return self._head("shop", agents, business_id=business_id, role=role, day=self._today())

    # Owner 2026-12-26: "join the CEO, CFO agents": two who look over the others, for those who may see the reports. Sums from the
    # shop's own books, no AI, nothing guessed; what cannot be read is left out.
    def _cfo(self, store: Any, dues: Any, business_id: str, user: str) -> Optional[Dict[str, Any]]:
        """Money: yesterday's sale, how it came in, the GST inside it, and all that customers still owe."""
        yesterday = (self.clock().astimezone(IST).date() - timedelta(days=1)).isoformat()
        try:
            with store._connect() as conn:
                store._require(conn, business_id, user, "reports")
                day = store._day(conn, business_id, yesterday)
                owed = 0
                for inv in conn.execute("SELECT * FROM pos_invoices WHERE business_id = ? AND status = 'issued' AND doc_kind = 'invoice'"
                                        " AND balance_paise > 0", (business_id,)).fetchall():
                    owed += max(0, int(dues.bills._due(conn, inv)))
        except PosError as error:
            if error.status == 404:
                raise
            return None
        except (sqlite3.OperationalError, AttributeError, KeyError):
            return None
        en, te = [], []
        if day["invoices"]:
            cash = day["payments"].get("cash", {}).get("net_paise", 0)
            other = sum(v["net_paise"] for k, v in day["payments"].items() if k != "cash")
            en.append(f"Yesterday's sales {_rupees(day['sales_paise'])}; came in: cash {_rupees(cash)}, UPI / card / bank {_rupees(other)}.")
            te.append(f"నిన్న అమ్మకం {_rupees(day['sales_paise'])}. వచ్చిన డబ్బు: క్యాష్ {_rupees(cash)}, UPI / కార్డ్ / బ్యాంక్ {_rupees(other)}.")
            if day["credit_notes_paise"]:
                en.append(f"Goods brought back: {_rupees(day['credit_notes_paise'])}.")
                te.append(f"వెనక్కి వచ్చిన సరుకు: {_rupees(day['credit_notes_paise'])}.")
            if day["tax_paise"]:
                en.append(f"GST on yesterday's bills {_rupees(day['tax_paise'])}: that is not profit, keep it aside.")
                te.append(f"నిన్నటి బిల్లుల్లో GST {_rupees(day['tax_paise'])}: అది లాభం కాదు, పక్కన ఉంచండి.")
        if owed:
            en.append(f"Customers still owe {_rupees(owed)} in all.")
            te.append(f"కస్టమర్ల దగ్గర నుంచి మొత్తం {_rupees(owed)} రావాలి.")
        if not te:
            return None
        return _agent("cfo", ("CFO · money", "CFO · డబ్బు లెక్కలు"), (" ".join(en), " ".join(te)),
                      route=f"/biz/{business_id}/reports/day?date={yesterday}" if day["invoices"] else f"/pos/{business_id}/dues")

    def _ceo(self, store: Any, business_id: str, user: str, agents: List[Dict[str, Any]]) -> Optional[Dict[str, Any]]:
        """The whole shop in a line: today's orders by the door they came in, and which agent's question to answer first."""
        doors: Dict[str, int] = {}
        try:
            with store._connect() as conn:
                store._require(conn, business_id, user, "reports")
                if MorningBrief._has(conn, "pos_desk_orders"):
                    for row in conn.execute("SELECT source, COUNT(*) AS n FROM pos_desk_orders WHERE business_id = ? AND placed_at >= ?"
                                            " AND stage NOT IN ('rejected', 'cancelled', 'awaiting_pay') GROUP BY source",
                                            (business_id, self._day_start_utc())):
                        door = {"desk_phone": "desk", "counter": "counter", "reception": "counter"}.get(row["source"], "phone")
                        doors[door] = doors.get(door, 0) + int(row["n"])
        except PosError as error:
            if error.status == 404:
                raise
            return None
        first = next((a for a in agents if a.get("ask_te") and a["id"] != "advice"), None)  # their order is the owner's own order of priority
        names = {"phone": ("customers' own phones", "కస్టమర్ల ఫోన్ల నుంచి"), "desk": ("the desk phone", "డెస్క్ ఫోన్ నుంచి"), "counter": ("the counter", "కౌంటర్ నుంచి")}
        en, te = [], []
        if doors:
            total = sum(doors.values())
            en.append(f"{total} orders today: " + ", ".join(f"{doors[d]} from {names[d][0]}" for d in names if d in doors) + ".")
            te.append(f"ఈ రోజు {how_many(total, 'ఆర్డర్', 'ఆర్డర్లు')}: " + ", ".join(f"{names[d][1]} {doors[d]}" for d in names if d in doors) + ".")
        if first:
            en.append(f"First thing to settle: {first['name_en']}. {first['ask_en']}")
            te.append(f"ముందు తేల్చాల్సింది: {first['name_te']}. {first['ask_te']}")
        if not te:
            return None
        return _agent("ceo", ("CEO · the whole shop", "CEO · మొత్తం షాపు"), (" ".join(en), " ".join(te)), count=sum(doors.values()),
                      route=first["yes_route"] if first else f"/desk/{business_id}")

    def _desk_today(self, store: Any, business_id: str, user: str) -> Optional[Dict[str, int]]:
        try:
            with store._connect() as conn:
                store._require(conn, business_id, user, "sell")
                if not MorningBrief._has(conn, "pos_desk_orders"):
                    return None
                row = conn.execute(
                    "SELECT COUNT(*) AS n, SUM(source = 'desk_phone') AS d, SUM(stage NOT IN ('done', 'rejected', 'cancelled'))"
                    " AS o FROM pos_desk_orders WHERE business_id = ? AND placed_at >= ?",
                    (business_id, self._day_start_utc())).fetchone()
        except PosError as error:
            if error.status == 404:
                raise
            return None
        if not row or not row["n"]:
            return None
        return {"orders": int(row["n"]), "desk": int(row["d"] or 0), "open": int(row["o"] or 0)}

    def _staff_today(self, store: Any, business_id: str, user: str) -> Optional[Dict[str, int]]:
        try:
            with store._connect() as conn:
                store._require(conn, business_id, user, "members")
                if not MorningBrief._has(conn, "pos_attendance"):
                    return None
                members = int(conn.execute("SELECT COUNT(*) FROM pos_members WHERE business_id = ? AND active = 1 AND role != 'owner'",
                                           (business_id,)).fetchone()[0])
                if not members:
                    return None
                present = int(conn.execute(
                    "SELECT COUNT(*) FROM pos_attendance WHERE business_id = ? AND local_date = ? AND status IN ('P', 'H')",
                    (business_id, self._today())).fetchone()[0])
                open_tasks = int(conn.execute("SELECT COUNT(*) FROM pos_tasks WHERE business_id = ? AND status = 'open'",
                                              (business_id,)).fetchone()[0]) if MorningBrief._has(conn, "pos_tasks") else 0
        except PosError as error:
            if error.status == 404:
                raise
            return None
        except sqlite3.OperationalError:
            return None
        return {"members": members, "present": present, "open_tasks": open_tasks}

    def _my_work(self, store: Any, business_id: str, user: str) -> Optional[Dict[str, Any]]:
        from app.services.account_identity import phone_key

        key = phone_key(user)
        if len(key) < 10:
            return None
        try:
            with store._connect() as conn:
                tasks = int(conn.execute("SELECT COUNT(*) FROM pos_tasks WHERE business_id = ? AND assignee = ? AND"
                                         " status = 'open'", (business_id, key)).fetchone()[0]) \
                    if MorningBrief._has(conn, "pos_tasks") else 0
                marked = conn.execute("SELECT 1 FROM pos_attendance WHERE business_id = ? AND phone_key = ? AND local_date = ?",
                                      (business_id, key, self._today())).fetchone() is not None \
                    if MorningBrief._has(conn, "pos_attendance") else False
        except sqlite3.OperationalError:
            return None
        return {"open": tasks, "marked": marked}

    # ---------------------------------------------------------------- person --
    def me(self, bills: Any, autos: Any, user: str) -> Dict[str, Any]:
        """A buyer's agents: own bills, own orders on the way, family list, "same again"."""
        brief = self.brief.me(bills, autos, user)
        tasks = {t["key"]: t for t in brief["tasks"]}
        agents: List[Dict[str, Any]] = []
        orders = self._my_orders(user)
        if orders:
            first = orders[0]
            agents.append(_agent(
                "my_orders", ("My orders agent", "నా ఆర్డర్లు ఏజెంట్"),
                (f"Orders running: {len(orders)}. {first['shop']}: {first['stage_en']}",
                 f"{how_many(len(orders), 'ఆర్డర్ నడుస్తోంది', 'ఆర్డర్లు నడుస్తున్నాయి')}. {first['shop']}: {first['stage_te']}"),
                count=len(orders), route=f"/order-desk/track/{first['id']}"))
        bills_t = tasks.get("my_bills")
        if bills_t:
            agents.append(_agent(
                "my_bills", ("My bills agent", "నా బిల్లులు ఏజెంట్"),
                (f"Unpaid bills: {bills_t['count']}, {_rupees(bills_t['amount_paise'])} in all.",
                 f"{how_many(bills_t['count'], 'బిల్లు కట్టాలి', 'బిల్లులు కట్టాలి')}, మొత్తం {_rupees(bills_t['amount_paise'])}."),
                count=bills_t["count"], ask=("Open them to pay or set a date?", "కట్టడానికి / తేదీ పెట్టడానికి తెరవనా?"),
                route=bills_t["route"]))
        fam = tasks.get("family")
        if fam:
            agents.append(_agent(
                "family", ("Family list agent", "ఫ్యామిలీ లిస్ట్ ఏజెంట్"),
                (f"Still to buy on the family list: {fam['count']}.", f"ఫ్యామిలీ లిస్ట్‌లో {fam['count']} కొనాల్సినవి ఉన్నాయి."),
                count=fam["count"], ask=("Find them nearby?", "దగ్గర్లో వెతకనా?"), route=fam["route"]))
        habit = tasks.get("habit")
        if habit:
            agents.append(_agent(
                "habit", ("Orders agent", "Orders agent"),
                (f"Time for your usual order from {habit['name']}.", f"{habit['name']} నుంచి మీ మామూలు ఆర్డర్ టైమ్ అయింది."),
                count=habit["count"], ask=("Order the same again?", "మళ్ళీ అదే ఆర్డర్ చేయనా?"), route=habit["route"]))
        return self._head("me", agents, day=self._today())

    def _my_orders(self, user: str) -> List[Dict[str, str]]:
        from app.services.pos_frontdesk import STAGE_TEXT

        try:
            with closing(sqlite3.connect(self.db_path, timeout=10)) as conn:
                conn.row_factory = sqlite3.Row
                if not MorningBrief._has(conn, "pos_desk_orders"):
                    return []
                rows = conn.execute(
                    "SELECT o.id, o.stage, b.name FROM pos_desk_orders o JOIN pos_businesses b ON b.id = o.business_id"
                    " WHERE o.customer_user = ? AND o.stage NOT IN ('done', 'rejected', 'cancelled') ORDER BY o.placed_at DESC"
                    " LIMIT 5", (user,)).fetchall()
        except sqlite3.OperationalError:
            return []
        out = []
        for r in rows:
            en, te = STAGE_TEXT.get(r["stage"], ("", ""))
            out.append({"id": r["id"], "shop": r["name"], "stage_en": en, "stage_te": te})
        return out
