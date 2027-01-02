"""Care for an order that went wrong (owner 2026-12-26, docs/designs/full-setup part D + its BINDING): one case until it is settled.

The truth stays in the rows that exist (the order, `pos_fair`, `pos_returns`, the refund on the order). A case keeps only what they do not
hold: who opened it, the words, the shop's answer where no other row has one, the clock and the ASKODOX person's step. The state is worked
out on every look, so an answer given on any old screen moves the case by itself.

ASKODOX never holds the money and never promises it: the SHOP gives back. The shop is asked at once, reminded once, and then an ASKODOX
person looks. Nobody is told who is right; one side never sees what staff see of the other. The model only talks (order_care_talk.py)."""
from __future__ import annotations

import base64
import json
import logging
import sqlite3
import uuid
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple

from app.services import care_ticket
from app.services.account_identity import link_customer
from app.services.pii_mask import mask_sensitive
from app.services.pos_store import PosError, _clean

logger = logging.getLogger(__name__)

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS care_cases (id TEXT PRIMARY KEY, order_id TEXT NOT NULL, business_id TEXT NOT NULL, kind TEXT NOT NULL,"
    " opened_by TEXT NOT NULL, words TEXT NOT NULL DEFAULT '', shop_answer TEXT NOT NULL DEFAULT '', shop_words TEXT NOT NULL DEFAULT '',"
    " state TEXT NOT NULL DEFAULT '', since TEXT NOT NULL, told INTEGER NOT NULL DEFAULT 0, act_at TEXT NOT NULL DEFAULT '',"
    " staff_at TEXT NOT NULL DEFAULT '', staff_why TEXT NOT NULL DEFAULT '', task_at TEXT NOT NULL DEFAULT '', missed INTEGER NOT NULL DEFAULT 0,"
    " outcome TEXT NOT NULL DEFAULT '', outcome_words TEXT NOT NULL DEFAULT '', outcome_paise INTEGER NOT NULL DEFAULT 0,"
    " outcome_by TEXT NOT NULL DEFAULT '', closed_at TEXT NOT NULL DEFAULT '', close_why TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL)",
    "CREATE UNIQUE INDEX IF NOT EXISTS care_one_open ON care_cases (order_id, kind) WHERE closed_at = ''",
    "CREATE INDEX IF NOT EXISTS care_by_shop ON care_cases (business_id, closed_at)",
    # A person's decision: not shown to new customers any more. Orders that run, and people with its code, go on.
    "CREATE TABLE IF NOT EXISTS care_hidden (business_id TEXT PRIMARY KEY, by_staff TEXT NOT NULL, at TEXT NOT NULL)",
)
ORDER_INDEXES = ("CREATE INDEX IF NOT EXISTS care_orders_refund ON pos_desk_orders (refund_state) WHERE refund_state != ''",
                 "CREATE INDEX IF NOT EXISTS care_orders_said ON pos_desk_orders (pay_said_at) WHERE pay_said_at IS NOT NULL")
SHOWN = "id NOT IN (SELECT business_id FROM care_hidden)"

GOODS = ("late", "leaned", "broken", "bad", "missing", "wrong")  # the kinds of fair_deal.py
WORDS: Dict[str, Tuple[str, str]] = {
    "late": ("ఆలస్యం", "late"), "leaned": ("వంగింది / చెదిరింది", "leaning or spilt"), "broken": ("పగిలింది", "broken"),
    "bad": ("బాగాలేదు", "not good"), "missing": ("ఒకటి రాలేదు", "something is missing"), "wrong": ("వేరేది వచ్చింది", "the wrong thing came"),
    "silent": ("షాపు జవాబు ఇవ్వలేదు", "the shop did not answer the order"), "not_came": ("ఆర్డర్ అందలేదు", "the order never came"),
    "paid": ("కట్టిన డబ్బు షాపు చూడలేదు", "paid, but the shop has not checked"), "cancel": ("ఆర్డర్ వద్దు అంటున్నారు", "they want to cancel"),
    "refund": ("డబ్బు తిరిగి రావాలి", "money has to come back"), "unsafe": ("ఆరోగ్యం / భద్రత", "health or safety"),
    "other": ("వేరే సమస్య", "something else")}
SAID = tuple(k for k in WORDS if k not in ("silent", "refund"))  # what a person may tell; those two come from the clock and the order
MONEY_KINDS = ("refund", "cancel", "paid", "silent", "late", "not_came", "other")  # one of these open = the money of the order is watched there
FOOD = ("restaurant", "bakery", "meat_fish", "vegetables")
ARRIVED = ("delivered", "handed", "served", "done")
OFF = ("rejected", "cancelled")
FAIR_OVER = ("declined", "paid", "cancelled")
OWED = ("owed", "claimed", "back", "back_ask")  # silence never closes these
SAY_DAYS, KEEP_DAYS, OPEN_FOR, GRACE = 30, 180, timedelta(days=2), timedelta(minutes=10)
MONEY_WAIT, GOODS_WAIT = timedelta(hours=24), timedelta(hours=72)
SILENT_AFTER = {True: timedelta(minutes=10), False: timedelta(minutes=30)}  # food / the rest
PAID_AFTER = {True: timedelta(minutes=10), False: timedelta(minutes=60)}
KIND_HI = {"late": "देर", "leaned": "टेढ़ा / बिखरा हुआ", "broken": "टूटा हुआ", "bad": "ठीक नहीं", "missing": "एक चीज़ नहीं आई", "wrong": "दूसरी चीज़ आई",
           "silent": "दुकान ने जवाब नहीं दिया", "not_came": "ऑर्डर नहीं मिला", "paid": "पैसे दिए, दुकान ने देखा नहीं", "cancel": "ऑर्डर नहीं चाहिए",
           "refund": "पैसे वापस आने हैं", "unsafe": "सेहत / सुरक्षा", "other": "दूसरी समस्या"}
OUTCOMES = ("shop_gives", "customer_wrong", "explained", "hide_shop", "show_shop")
EMERGENCY = ("ఆరోగ్యం బాగోకపోతే వెంటనే 108 కి, ప్రమాదం ఉంటే 112 కి కాల్ చేయండి.", "If somebody is unwell call 108 now; in danger call 112.",
             "तबीयत ख़राब हो तो अभी 108 पर, ख़तरा हो तो 112 पर कॉल करें।")


def ensure_schema(conn: sqlite3.Connection) -> None:
    for sql in SCHEMA:
        conn.execute(sql)
    care_ticket.ensure_schema(conn)
    for sql in ORDER_INDEXES:
        try:
            conn.execute(sql)
        except sqlite3.OperationalError:  # the order table is made first; the next start adds it
            pass


def rupees(paise: Any) -> str:
    p = int(paise or 0)
    return f"₹{p // 100}" if p % 100 == 0 else f"₹{p / 100:.2f}"


def _when(value: Any) -> Optional[datetime]:
    try:
        return datetime.fromisoformat(value) if value else None
    except (TypeError, ValueError):
        return None


def is_test(order: Dict[str, Any]) -> bool:
    """A shop's own test order (another part adds the column) is never a case."""
    return bool(order.get("is_test"))


def open_ways(kind: str, stage: str, billed: bool, *, less: bool = False, can_return: bool = False, fresh: bool = True) -> List[str]:
    """Stage x bill x kind -> what may be done, the first is tried first. "person" is always one, and sometimes the only one.
    less = the shop's price-off is still open for this bill; fresh = it came not long ago (or has not come)."""
    if kind == "unsafe":
        return ["person"]
    if stage in OFF:
        return ["money", "person"] if kind in ("refund", "paid") else ["ask_shop", "person"]
    if kind in GOODS:
        ways = (["less"] if billed and less else []) + (["take_back"] if billed and can_return and kind != "late" else [])
        return [*ways, *(["ask_shop"] if fresh else []), "person"]
    if kind == "cancel":
        return ["shop_cancels", "person"] if stage not in ARRIVED else ["person"]
    if kind == "not_came":
        return ["ask_shop", *(["shop_cancels"] if stage not in ARRIVED else []), "person"] if fresh else ["person"]
    if kind == "silent":
        return ["ask_shop", "cancel_self", "person"]
    return ["ask_shop", "person"] if fresh else ["person"]


# ------------------------------------------------------------------ the truth --
def _row(conn: sqlite3.Connection, sql: str, args: tuple) -> Optional[Dict[str, Any]]:
    try:
        row = conn.execute(sql, args).fetchone()
    except sqlite3.OperationalError:  # a table of a part nobody has used yet
        return None
    return dict(row) if row else None


def _is(state: str, who: str = "", paise: int = 0, reason: str = "", by: str = "") -> Dict[str, Any]:
    """by = the engine whose own messages tell the customer about this state ("" = the care tells)."""
    return {"state": state, "who": who, "paise": int(paise or 0), "reason": reason, "by": by}


def _return_truth(ret: Dict[str, Any]) -> Dict[str, Any]:
    status = ret["status"]
    if status == "asked":
        return _is("back_ask", "shop", by="return")
    if status in ("accepted", "pickup", "received"):
        return _is("back", "shop", by="return")
    if status == "declined":
        reason = str(ret.get("decide_reason") or "")
        return _is("no", "customer", reason="" if reason == "owner_no" or ":" in reason else reason, by="return")
    return _is("gave", "customer", ret.get("refund_paise") or 0, by="return")


def truth(conn: sqlite3.Connection, case: Dict[str, Any], order: Optional[Dict[str, Any]]) -> Dict[str, Any]:
    """Where the trouble stands, from the rows that hold it. state: wait | offer | make_return | back_ask | back | owed | claimed | gave | no |
    says | ok | gone; who = whose turn it is (shop | customer | "")."""
    if order is None:
        return _is("gone")
    kind, stage, refund = case["kind"], order["stage"], order.get("refund_state") or ""
    if refund and kind in MONEY_KINDS:
        paise = order.get("refund_paise") or 0
        return {"owed": _is("owed", "shop", paise, by="desk"), "claimed": _is("claimed", "shop", paise, by="desk"),
                "denied": _is("no", "customer", paise, "డబ్బు రాలేదట", by="desk")}.get(refund) or _is("gave", "customer", paise, by="desk")
    if case["outcome"] == "gave":  # settled by an ASKODOX person, and the shop says it is done
        return _is("gave", "customer", case["outcome_paise"])
    if case["shop_answer"] in ("yes", "change") and not case["outcome"]:
        said = _is("says", "customer", reason=case["shop_words"])
    elif case["shop_answer"] == "no" and not case["outcome"]:
        said = _is("no", "customer", reason=case["shop_words"])
    else:
        said = _is("wait", "shop")
    if kind in GOODS:
        fair = _row(conn, "SELECT * FROM pos_fair WHERE order_id = ? AND kind = ?", (order["id"], kind))
        if fair and fair["status"] in FAIR_OVER and fair["updated_at"] < ((_when(case["created_at"]) or datetime.now(timezone.utc)) - timedelta(minutes=1)).isoformat():
            fair = None  # it ended before this was told: the shop's old answer is no answer to it
        ret = _row(conn, "SELECT * FROM pos_returns WHERE invoice_id = ? AND status != 'cancelled' AND (created_at >= ? OR ?) ORDER BY created_at DESC LIMIT 1",
                   (order.get("invoice_id") or "", case["created_at"], 1 if fair and fair["status"] == "take_back" else 0))
        if ret and (fair is None or fair["status"] in ("take_back", "declined", "cancelled")):
            return _return_truth(ret)
        if fair:
            status = fair["status"]
            if status == "asked":
                return _is("wait", "shop", fair["claim_paise"] or fair["offer_paise"], by="fair")
            if status == "offered":
                return _is("offer", "customer", fair["offer_paise"], by="fair")
            if status == "agreed":
                return _is("owed", "shop", fair["back_paise"], by="fair")
            if status == "paid":
                return _is("gave", "customer", fair["paid_paise"], by="fair")
            if status == "take_back":
                return _is("make_return", "customer", by="fair")
            if status == "declined":
                return _is("no", "customer", reason=fair["reason"], by="fair")
            return _is("ok", "customer", fair["less_paise"], by="fair")
        if kind == "late" and (stage in ARRIVED or stage in OFF):
            return _is("ok", "customer")
        return said
    if kind == "silent":
        return said if stage in ("placed", "accepting") else _is("ok", "customer", by="desk")
    if kind == "paid":
        from app.services import pay_when

        due = pay_when.due_paise(conn, order.get("invoice_id"))
        if due == 0:
            return _is("ok", "customer")
        if not order.get("pay_said_at"):
            return _is("no", "customer", due or 0, "డబ్బు రాలేదట", by="desk")
        return _is("wait", "shop", due or 0)
    if kind in ("cancel", "refund"):
        if stage in OFF or kind == "refund":
            return _is("ok", "customer", by="desk")
    return said


def _stand(case: Dict[str, Any], now_true: Dict[str, Any]) -> Dict[str, Any]:
    """The truth with the ASKODOX person's step laid over it."""
    if case["closed_at"]:
        return _is("closed")
    state = now_true["state"]
    if state == "gone":
        return now_true
    if case["outcome"] == "shop_gives" and state in ("wait", "no", "says", "ok") and case["outcome_paise"]:
        now_true = _is("owed", "shop", case["outcome_paise"])
    if case["staff_at"] and (now_true["who"] == "shop" or state in ("no", "says") or case["kind"] == "unsafe"):
        return {**_is("person", "staff", now_true["paise"]), "under": state}
    return now_true


_LINES: Dict[str, Tuple[str, str, str]] = {  # what the customer reads and hears: te, en, hi
    "wait": ("షాపుని అడిగాం, జవాబు కోసం చూస్తున్నాం.", "We asked the shop and are waiting for its answer.", "दुकान से पूछा है, जवाब का इंतज़ार है।"),
    "offer": ("షాపు {money} తగ్గిస్తానంటోంది, సరుకు మీ దగ్గరే ఉంటుంది. సరేనా?", "The shop offers {money} less and you keep the goods. Is that all right?",
              "दुकान {money} कम करने को तैयार है, सामान आपके पास रहेगा। ठीक है?"),
    "make_return": ("షాపు సరుకు తిరిగి తీసుకుంటుంది.", "The shop will take the goods back.", "दुकान सामान वापस लेगी।"),
    "back_ask": ("సరుకు తిరిగి తీసుకుంటారా అని షాపుని అడిగాం.", "We asked the shop if it will take the goods back.", "दुकान से पूछा है कि सामान वापस लेगी या नहीं।"),
    "back": ("షాపు సరుకు తిరిగి తీసుకుంటుంది. అది చేరాక షాపు డబ్బు ఇస్తుంది.", "The shop will take the goods back and return the money after that.",
             "दुकान सामान वापस लेगी, उसके बाद पैसे देगी।"),
    "owed": ("షాపు మీకు {money} తిరిగి ఇవ్వాలి. ఇచ్చిందా లేదా మేం చూస్తుంటాం.", "The shop has to return {money} to you. We will keep checking that it does.",
             "दुकान को आपको {money} लौटाने हैं। हम देखते रहेंगे।"),
    "claimed": ("మీరు కట్టిన {money} వచ్చిందా అని షాపుని అడిగాం.", "We asked the shop if it received the {money} you paid.", "आपके {money} पहुँचे या नहीं, दुकान से पूछा है।"),
    "gave": ("షాపు {money} తిరిగి ఇచ్చానంటోంది. మీకు వచ్చిందా?", "The shop says it returned {money}. Did you get it?", "दुकान कहती है {money} लौटा दिए। मिले क्या?"),
    "no": ("షాపు ఒప్పుకోలేదు{why}. ASKODOX మనిషి చూడాలా?", "The shop said no{why}. Should an ASKODOX person look at it?", "दुकान ने मना किया{why}। क्या ASKODOX से कोई इसे देखे?"),
    "says": ("షాపు చెప్పింది: {reason}. ఇది సరేనా?", "The shop says: {reason}. Is that all right?", "दुकान ने कहा: {reason}। ठीक है?"),
    "ok": ("ఇది సరిపోయిందా?", "Is it settled now?", "अब ठीक है?"),
    "person": ("ఇప్పుడు ASKODOX మనిషి దీన్ని చూస్తున్నారు. మీకు తిరిగి కాల్ చేస్తారు.", "An ASKODOX person is looking at it now and will call you back.",
               "अब ASKODOX का एक व्यक्ति इसे देख रहा है। वे आपको वापस कॉल करेंगे।"),
    "closed": ("ఇది ముగిసింది.", "This is closed.", "यह पूरा हो गया।"), "gone": ("", "", "")}
_CAN = {"offer": ["yes", "change", "no"], "gave": ["yes", "no"], "no": ["yes", "no"], "says": ["yes", "change", "no"], "ok": ["yes", "no"]}


def lines_of(stand: Dict[str, Any], case: Dict[str, Any]) -> Dict[str, str]:
    reason = _clean(stand.get("reason"), 160).rstrip(".")
    values = {"money": rupees(stand["paise"]) if stand["paise"] else "", "reason": reason, "why": f": {reason}" if reason else ""}
    te, en, hi = _LINES[stand["state"]]
    if stand["state"] == "closed" and case.get("outcome"):
        te, en, hi = (("{found}",) * 3 if case["outcome_words"] else
                      ("ఇద్దరినీ అడిగి చూశాం. షాపు చేసింది సరిగ్గానే ఉంది.", "We asked both sides. What the shop did was correct.", "हमने दोनों से पूछा। दुकान ने जो किया वह ठीक था।"))
        values["found"] = case["outcome_words"]
    if stand["state"] == "says" and not reason:
        te, en, hi = "షాపు సరే అంది. ఇది సరేనా?", "The shop agreed. Is that all right?", "दुकान मान गई। ठीक है?"
    if stand["state"] == "gave" and not stand["paise"]:
        te, en, hi = "షాపు డబ్బు తిరిగి ఇచ్చానంటోంది. మీకు వచ్చిందా?", "The shop says it returned the money. Did you get it?", "दुकान कहती है पैसे लौटा दिए। मिले क्या?"
    if stand["state"] == "person" and (case["kind"] == "unsafe" or case.get("staff_why", "").startswith("a medicine")):
        te, en, hi = (f"{extra} {line}" for extra, line in zip(EMERGENCY, (te, en, hi)))
    return {"te": " ".join(te.format(**values).split()), "en": " ".join(en.format(**values).split()), "hi": " ".join(hi.format(**values).split())}


def public(case: Dict[str, Any], stand: Dict[str, Any]) -> Dict[str, Any]:
    """What the customer sees of a case: never a mark, never what staff wrote."""
    return {"id": case["id"], "order_id": case["order_id"], "kind": case["kind"], "kind_te": WORDS[case["kind"]][0], "kind_en": WORDS[case["kind"]][1],
            "state": stand["state"], "who": stand["who"], "by": stand["by"], "paise": stand["paise"], "can": list(_CAN.get(stand["state"], [])), "since": case["since"], **lines_of(stand, case)}


def _open_cases(conn: sqlite3.Connection, order_id: str) -> List[Dict[str, Any]]:
    try:
        return [dict(r) for r in conn.execute("SELECT * FROM care_cases WHERE order_id = ? AND closed_at = '' ORDER BY created_at", (order_id,))]
    except sqlite3.OperationalError:
        return []


def peek(store: Any, conn: sqlite3.Connection, order: Dict[str, Any]) -> List[Dict[str, Any]]:
    """The open cases of an order, for its page (no write, no new connection), and for three days what an ASKODOX person found."""
    out = [public(c, _stand(c, truth(conn, c, order))) for c in _open_cases(conn, order["id"])]
    try:
        ended = conn.execute("SELECT * FROM care_cases WHERE order_id = ? AND close_why IN ('explained', 'customer_wrong') AND closed_at > ? ORDER BY closed_at",
                             (order["id"], (store.clock() - timedelta(days=3)).isoformat())).fetchall()
    except sqlite3.OperationalError:
        ended = []
    return out + [public(dict(c), _is("closed")) for c in ended]


def waiting(db_path: str) -> List[Dict[str, Any]]:
    """For the company's page of the day: every open case, the longest wait first. No person, no words."""
    now, out = datetime.now(timezone.utc), []
    try:
        with closing(sqlite3.connect(db_path, timeout=10)) as conn:
            conn.row_factory = sqlite3.Row
            for case in [dict(r) for r in conn.execute("SELECT * FROM care_cases WHERE closed_at = '' ORDER BY since LIMIT 500")]:
                order = _row(conn, "SELECT * FROM pos_desk_orders WHERE id = ?", (case["order_id"],))
                stand = _stand(case, truth(conn, case, order))
                if stand["state"] == "gone" or (order and is_test(order)):
                    continue
                began = _when(case["staff_at"] or case["since"]) or now
                shop = _row(conn, "SELECT name FROM pos_businesses WHERE id = ?", (case["business_id"],))
                out.append({"id": case["id"], "kind": case["kind"], "kind_te": WORDS[case["kind"]][0], "state": stand["state"], "who": stand["who"],
                            "since": began.isoformat(), "minutes": max(0, int((now - began).total_seconds() // 60)), "shop": shop["name"] if shop else ""})
            known = care_ticket.numbers(conn, [c["id"] for c in out], now)
            out = [{**c, **known.get(c["id"], {"ticket": "", "left": None})} for c in out]
    except sqlite3.OperationalError:  # nobody has needed it yet
        return []
    return sorted(out, key=lambda c: (c["who"] != "staff", -c["minutes"]))


def erase_in(conn: sqlite3.Connection, user: str) -> None:
    """The account is deleted: what they said goes, an open case ends (nobody is left to tell)."""
    try:
        link = link_customer(user)  # the same number on a shop's link page
        mine = [r[0] for r in conn.execute("SELECT id FROM care_cases WHERE order_id IN (SELECT id FROM pos_desk_orders WHERE customer_user IN (?, ?))", (user, link))]
        conn.execute("UPDATE care_cases SET words = '', closed_at = CASE closed_at WHEN '' THEN ? ELSE closed_at END, close_why = CASE close_why WHEN '' THEN"
                     " 'account deleted' ELSE close_why END WHERE order_id IN (SELECT id FROM pos_desk_orders WHERE customer_user IN (?, ?))",
                     (datetime.now(timezone.utc).isoformat(), user, link))
        care_ticket.forget(conn, mine, number_too=False)
    except sqlite3.OperationalError:
        pass


_BACK_REASON = {"leaned": "damaged", "broken": "damaged", "bad": "quality", "wrong": "wrong_item"}


class OrderCare:
    """The cases of the shops' orders: the customer, the shop, the clock, an ASKODOX person."""

    def __init__(self, desk: Any, fair: Any, returns: Any = None, *, push: Optional[Callable[[str, str, str, str, str], None]] = None,
                 to_person: Optional[Callable[[str], bool]] = None, done_with: Optional[Callable[[str], None]] = None,
                 allow: Optional[Callable[[str], bool]] = None, number: Optional[Callable[[str, float], float]] = None,
                 warn: Optional[Callable[[str, str, str], None]] = None) -> None:
        """allow = whom the care is open for now (staff + testers); to_person / done_with = the staff task of a case; number = the settings;
        warn = our own people are told that a complaint comes near its last day."""
        self.desk, self.store, self.fair, self.returns = desk, desk.store, fair, returns
        self._push, self.to_person, self.done_with = push or (lambda *a: None), to_person, done_with
        self.allow, self._number = allow or (lambda user: True), number or (lambda key, usual: usual)
        self.warn = warn or (lambda title, body, key: None)

    # ------------------------------------------------------------------ helpers
    def _now(self) -> datetime:
        return self.store.clock()

    @staticmethod
    def _order(conn: sqlite3.Connection, order_id: str, customer: Optional[str] = None) -> Dict[str, Any]:
        row = _row(conn, "SELECT * FROM pos_desk_orders WHERE id = ?", (order_id or "",))
        if row is None or (customer is not None and (not customer or row["customer_user"] != customer)):
            raise PosError(404, "order", "Order not found.")
        return row

    @staticmethod
    def _case(conn: sqlite3.Connection, case_id: str) -> Dict[str, Any]:
        row = _row(conn, "SELECT * FROM care_cases WHERE id = ?", (case_id or "",))
        if row is None:
            raise PosError(404, "care", "Not found.")
        return row

    def _food(self, conn: sqlite3.Connection, business_id: str) -> bool:
        row = _row(conn, "SELECT template FROM pos_businesses WHERE id = ?", (business_id,))
        return bool(row) and row["template"] in FOOD

    def limit(self, state: str, food: bool) -> timedelta:
        """How long the shop has: to answer 30 minutes for food and 24 hours otherwise, money a day, goods on their way back three."""
        if state == "owed":
            return MONEY_WAIT
        if state == "back":
            return GOODS_WAIT
        return timedelta(minutes=self._number("care.food_minutes", 30)) if food else timedelta(hours=self._number("care.other_hours", 24))

    def _set(self, conn: sqlite3.Connection, case_id: str, **fields: Any) -> None:
        conn.execute(f"UPDATE care_cases SET {', '.join(k + ' = ?' for k in fields)} WHERE id = ?", (*fields.values(), case_id))

    def _insert(self, conn: sqlite3.Connection, order: Dict[str, Any], kind: str, by: str, words: str = "", staff_why: str = "", *, said: Optional[str] = None,
                photos: int = 0, received: str = "") -> Tuple[str, bool, str]:
        """-> (case, made now, the number of its ticket when that is new). by = customer (a complaint) | told (they said it, no complaint) | clock.
        said = the customer's own words where `words` are the model's or ours (None: `words` are their own)."""
        now = self._now().isoformat()
        cid = f"care_{uuid.uuid4().hex[:16]}"
        new = conn.execute("INSERT OR IGNORE INTO care_cases (id, order_id, business_id, kind, opened_by, words, since, staff_at, staff_why, created_at)"
                           " VALUES (?,?,?,?,?,?,?,?,?,?)", (cid, order["id"], order["business_id"], kind, by, _clean(words, 400), now, now if staff_why else "", staff_why, now)).rowcount
        if not new and staff_why:
            conn.execute("UPDATE care_cases SET staff_at = ?, staff_why = ? WHERE order_id = ? AND kind = ? AND closed_at = '' AND staff_at = ''", (now, staff_why, order["id"], kind))
        if not new:
            cid = conn.execute("SELECT id FROM care_cases WHERE order_id = ? AND kind = ? AND closed_at = ''", (order["id"], kind)).fetchone()["id"]
            if _clean(words, 400):
                conn.execute("UPDATE care_cases SET words = substr(words || CASE words WHEN '' THEN '' ELSE ' | ' END || ?, 1, 800) WHERE id = ? AND instr(words, ?) = 0",
                             (_clean(words, 400), cid, _clean(words, 400)))
        number = care_ticket.give(conn, self._case(conn, cid), words if said is None else said, self._now(), photos=photos, received=received or None) if by == "customer" else ""
        return cid, bool(new), number

    def _copy_ready(self, order: Dict[str, Any], case_id: str, number: str) -> None:
        """The law: "it came" and the copy, at once. The page they are on shows it too; this stays among their messages."""
        if number:
            self._tell(order, f"మీ ఫిర్యాదు రాసుకున్నాం · {number}", "తేదీ, టైమ్, మీ మాటలతో కాపీ ఆర్డర్ పేజీలో ఉంది · Your copy is on the order page", f"{case_id}:ticket")

    # ------------------------------------------------------------------ the customer
    def view(self, order_id: str, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            order = self._order(conn, order_id, user)
            return {"cases": peek(self.store, conn, order), "kinds": self.kinds(order), "tickets": care_ticket.short(conn, order_id)}

    def tickets(self, order_id: str) -> List[Dict[str, Any]]:
        """The complaints of an order, also the closed ones: their copies stay open to the customer."""
        with self.store._connect() as conn:
            return care_ticket.short(conn, order_id)

    def copy(self, token: str) -> Dict[str, Any]:
        """One complaint as it was recorded and where it stands, for whoever holds its link. Read only, nothing of it can be answered there."""
        with self.store._connect() as conn:
            cid = care_ticket.case_of(conn, token)
            if not cid:
                return {}
            case = self._case(conn, cid)
            order = _row(conn, "SELECT * FROM pos_desk_orders WHERE id = ?", (case["order_id"],)) or {}
            shop = _row(conn, "SELECT name, address, phone FROM pos_businesses WHERE id = ?", (case["business_id"],)) or {}
            bill = _row(conn, "SELECT number, totals FROM pos_invoices WHERE id = ?", (order.get("invoice_id") or "",)) or {}
            stand = _stand(case, truth(conn, case, order or None))
            got, hidden = care_ticket.record(conn, cid), _row(conn, "SELECT settings FROM shop_links WHERE business_id = ?", (case["business_id"],))
        if hidden and not json.loads(hidden["settings"] or "{}").get("show_call", True):  # the owner took the number off the shop's page
            shop["phone"] = ""
        te, en = WORDS[case["kind"]]
        asks = not case["closed_at"] and stand["who"] == "customer" and bool(_CAN.get(stand["state"]))
        now_line = care_ticket.ended(case) if case["closed_at"] else {k: mask_sensitive(v) for k, v in lines_of(stand, case).items()}
        return {**{k: got[k] for k in ("no", "received_at", "told_at", "seen_at", "our_day", "law_day", "said", "steps")}, "kind": {"te": te, "en": en, "hi": KIND_HI[case["kind"]]},
                "closed_at": case["closed_at"], "now": now_line, "asks": asks, "silence_ends_it": asks and stand["state"] != "no", "close_days": int(self._number("care.close_days", 3)),
                "shop": {"name": shop.get("name") or "", "address": shop.get("address") or "", "phone": shop.get("phone") or ""},
                "order": {"no": case["order_id"][-5:], "placed_at": order.get("placed_at") or "", "bill": bill.get("number") or "",
                          "total_paise": int(json.loads(bill.get("totals") or "{}").get("grand_total_paise") or order.get("bill_paise") or 0),
                          "items": [f"{i['name']} ×{i['qty_milli'] / 1000:g}" for i in json.loads(order.get("items_json") or "[]")]}}

    def seen(self, token: str) -> None:
        """The copy was opened (the first time is kept). Nobody waits for that: when somebody else is saving, the next look writes it."""
        try:
            with self.store._tx(wait=False) as conn:
                conn.execute("UPDATE care_tickets SET seen_at = ? WHERE token = ? AND seen_at = ''", (self._now().isoformat(), token))
        except self.store.SomebodySaves:
            pass

    @staticmethod
    def kinds(order: Dict[str, Any]) -> List[str]:
        """What can be told about this order as it stands (for a page with choices)."""
        stage = order["stage"]
        if stage in OFF:
            return ["paid", "other"]
        if stage in ARRIVED:
            return ["bad", "broken", "leaned", "missing", "wrong", "not_came", "unsafe", "other"]
        return ["late", "paid", "cancel", "not_came", "other"]

    def mine(self, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            rows = [dict(r) for r in conn.execute("SELECT o.* FROM pos_desk_orders o WHERE o.customer_user = ? AND o.id IN (SELECT order_id FROM care_cases"
                                                  " WHERE closed_at = '') ORDER BY o.placed_at DESC LIMIT 20", (user,))]
            return {"cases": [c for o in rows for c in peek(self.store, conn, o)]}

    def report(self, order_id: str, kind: str, user: str, *, words: str = "", products: Any = None, photos: Any = None, person: bool = False,
               said: Optional[str] = None, complaint: bool = True) -> Dict[str, Any]:
        """The customer tells what went wrong -> the case, with the first open way already taken. said = their own words of this turn of a talk;
        complaint = False: they only told something ("I paid"). Asking to cancel is no complaint either, until the shop's no does not satisfy them."""
        from app.services import crisis_support, pay_when

        if kind not in SAID:
            raise PosError(400, "fair_kind", "Say what happened.")
        if not self.allow(user):
            raise PosError(403, "care_off", "This is not open for everybody yet. Call the shop.")
        if set(crisis_support.crises_in(f"{words} {said or ''}")) - {"money_lost"}:  # somebody is in danger: that comes before the goods
            kind = "unsafe"
        view = self.desk.view_mine(user, order_id)
        now = self._now()
        with self.store._connect() as conn:
            order = self._order(conn, order_id, user)
            if is_test(order):
                raise PosError(409, "care_test", "This is the shop's own test order.")
            if now - (_when(order["placed_at"]) or now) > timedelta(days=SAY_DAYS) and _row(
                    conn, "SELECT 1 AS x FROM care_cases WHERE order_id = ? AND closed_at > ?", (order_id, (now - timedelta(days=SAY_DAYS)).isoformat())) is None:
                raise PosError(409, "care_old", "This order is too old to change now. Call the shop.")
            came = (_when(order.get("delivered_at")) or _when(order["updated_at"])) if order["stage"] in ARRIVED else None
            open_fair = self.fair._view(conn, order) if order.get("invoice_id") else {"kinds": []}
            lines = [r["line_no"] for r in conn.execute("SELECT line_no, product_id FROM pos_invoice_lines WHERE invoice_id = ?", (order.get("invoice_id") or "",))
                     if r["product_id"] in (products or [])]
            due = pay_when.due_paise(conn, order.get("invoice_id"))
            medicine = kind in ("bad", "wrong") and (_row(conn, "SELECT template FROM pos_businesses WHERE id = ?", (order["business_id"],)) or {}).get("template") == "pharmacy"
        ways = open_ways(kind, order["stage"], bool(order.get("invoice_id")), less=kind in open_fair["kinds"], can_return=bool(view.get("can_return")),
                         fresh=came is None or now - came <= OPEN_FOR)
        if kind == "cancel" and view.get("can_cancel"):  # still theirs to cancel: done, no case is needed
            self.desk.cancel_mine(user, order_id)
            return {"case": None, "cancelled": True, "ways": ways, **self.view(order_id, user)}
        if kind == "cancel" and order["stage"] in (*OFF, *ARRIVED):
            raise PosError(409, "stage", "This order is closed.")
        why = "health or safety" if kind == "unsafe" else "a medicine is wrong or not good" if medicine else "they asked for a person" if person else "no other way is open" if ways[0] == "person" else ""
        if ways[0] == "less" and not why:
            try:
                self.fair.report(order_id, kind, lines=lines, note=words, photos=photos, customer=user)
            except PosError as error:
                if error.code not in ("fair_closed", "fair_return"):
                    raise
        elif kind == "paid" and order["stage"] not in OFF:
            if due != 0 and not order.get("pay_said_at"):
                self._said_paid(order, user)
        with self.store._tx() as conn:
            order = self._order(conn, order_id, user)
            if kind == "paid" and order["stage"] in OFF and not order.get("refund_state"):  # told only after it was turned down
                amount = int(due if due else order.get("bill_paise") or 0)
                if amount:
                    conn.execute("UPDATE pos_desk_orders SET refund_state = 'claimed', refund_paise = ? WHERE id = ?", (amount, order_id))
                else:
                    why = why or "no other way is open"
            cid, _new, number = self._insert(conn, order, kind, "customer" if complaint and kind != "cancel" else "told", words, why, said=said, photos=len(photos or []))
        self._copy_ready(order, cid, number)
        self.step(cid)
        out = self.view(order_id, user)
        return {**out, "case": next((c for c in out["cases"] if c["id"] == cid), None), "cancelled": False, "ways": ways}

    def _said_paid(self, order: Dict[str, Any], user: str) -> None:
        """"I paid" also for an order that is paid on arrival (its UPI button was on their screen)."""
        try:
            self.desk.said_paid(user, order["id"])
            return
        except PosError as error:
            if error.code != "stage":
                raise
        from app.services import pay_when

        with self.store._tx() as conn:
            conn.execute("UPDATE pos_desk_orders SET pay_said_at = COALESCE(pay_said_at, ?) WHERE id = ?", (self._now().isoformat(), order["id"]))
            due = pay_when.due_paise(conn, order.get("invoice_id"))
            people = self.desk._targets(conn, order["business_id"], "new")
        for person in people:
            self._push(person, f"{rupees(due)} వచ్చిందా? · Did it come?" if due else "డబ్బు వచ్చిందా? · Did the money come?",
                       f"#{order['id'][-5:]} కస్టమర్ కట్టానన్నారు. బ్యాంక్‌లో చూసి చెప్పండి", f"/desk/{order['business_id']}", f"care:{order['id']}:said:{person}")

    def came(self, order_id: str, user: str) -> None:
        """They have it in hand: a wait for it is over."""
        with self.store._tx() as conn:
            self._order(conn, order_id, user)
            for case in _open_cases(conn, order_id):
                if case["kind"] in ("not_came", "silent") or (case["kind"] == "late" and case["opened_by"] == "clock"):
                    self._close(conn, case, "it came")

    def take_back(self, order_id: str, user: str, kind: str = "", words: str = "", products: Any = None, said: Optional[str] = None) -> Dict[str, Any]:
        """"Take it back", with no offer to refuse: the return is made here, by the shop's own return rules."""
        view, said, named = self.desk.view_mine(user, order_id), words if said is None else said, kind in GOODS
        with self.store._connect() as conn:
            running = _open_cases(conn, order_id)
            numbered = next((c for c in running if care_ticket.of_case(conn, c["id"])), None)
        if not named:  # they only said "take it back": of what they already told
            kind = next((c["kind"] for c in running if c["kind"] in GOODS), "bad")
        if not view.get("can_return") or not self.allow(user):
            return self.report(order_id, kind, user, words=words or "తిరిగి ఇవ్వాలి (wants to give it back)", products=products, person=True, said=said)
        with self.store._connect() as conn:
            asked = _row(conn, "SELECT * FROM pos_fair WHERE order_id = ? AND status IN ('asked','offered') ORDER BY created_at DESC LIMIT 1", (order_id,))
        if asked:  # the shop is on it already: refusing its offer asks for the goods to go back
            if asked["status"] == "offered":
                self.fair.answer(order_id, asked["id"], "no", asked["offer_paise"], 0, user)
            if numbered and said:
                with self.store._tx() as conn:
                    care_ticket.give(conn, numbered, said, self._now())
            return {**self.view(order_id, user), "case": None, "cancelled": False, "ways": ["take_back", "person"]}
        with self.store._tx() as conn:
            order = self._order(conn, order_id, user)
            one = not named and numbered is not None and numbered["kind"] != kind  # one complaint keeps one number
            cid, _new, number = self._insert(conn, order, kind, "told" if one else "customer", words, said=said)
            if one:
                care_ticket.give(conn, numbered, said, self._now())
            case = self._case(conn, cid)
        self._copy_ready(order, cid, number)
        self._make_return(case, order, products)
        self.step(cid)
        out = self.view(order_id, user)
        return {**out, "case": next((c for c in out["cases"] if c["id"] == cid), None), "cancelled": False, "ways": ["take_back", "person"]}

    def _make_return(self, case: Dict[str, Any], order: Dict[str, Any], products: Any = None) -> bool:
        """The shop said yes to taking it back (or its rules do): the return is written, nobody has to fill a form."""
        if self.returns is None or not order.get("invoice_id"):
            return False
        with self.store._connect() as conn:
            fair = _row(conn, "SELECT lines FROM pos_fair WHERE order_id = ? AND kind = ?", (order["id"], case["kind"])) or {}
            chosen = set(json.loads(fair.get("lines") or "[]"))
            rows = [dict(r) for r in conn.execute("SELECT line_no, product_id FROM pos_invoice_lines WHERE invoice_id = ?", (order["invoice_id"],))]
        lines = [r["line_no"] for r in rows if (r["line_no"] in chosen if chosen else not products or r["product_id"] in products)]
        address = str(order.get("address") or "")
        try:
            self.returns.ask(order["customer_user"], {"invoice_id": order["invoice_id"], "lines": [{"line_no": n} for n in lines], "note": case["words"][:200],
                                                      "reason": _BACK_REASON.get(case["kind"], "other"), "when": "now", "address": address, "bring_self": len(address) < 6})
            return True
        except PosError as error:
            if error.code == "open":
                return True
            logger.warning("order_care: no return for %s (%s)", case["id"], error.code)
            return False

    def answer(self, case_id: str, user: str, answer: str, *, amount_paise: int = 0, words: str = "", said: Optional[str] = None) -> Dict[str, Any]:
        """The customer's yes / change / no to what the case says now."""
        if answer not in ("yes", "change", "no"):
            raise PosError(400, "answer", "Say yes, change or no.")
        with self.store._connect() as conn:
            case = self._case(conn, case_id)
            order = self._order(conn, case["order_id"], user)
            stand = _stand(case, truth(conn, case, order))
            fair = _row(conn, "SELECT * FROM pos_fair WHERE order_id = ? AND kind = ?", (order["id"], case["kind"])) or {}
        state, by = stand["state"], stand["by"]
        if answer not in _CAN.get(state, []):
            raise PosError(409, "changed", "This changed. Look once more.")
        person = ""
        if state == "offer":
            self.fair.answer(order["id"], fair["id"], answer, fair["offer_paise"], amount_paise, user)
        elif state == "gave" and by == "fair":
            self.fair.got(order["id"], fair["id"], answer, fair["paid_paise"], amount_paise, user)
        elif state == "gave" and answer == "no":
            person = "the shop says it returned the money, the customer did not get it"
        elif state == "no":
            person = "the shop said no, the customer does not agree" if answer == "yes" else ""
        elif answer != "yes":
            person = "the shop's answer did not help"
        said = words if said is None else said
        opened, number = bool(said or person) and self.allow(user), ""
        with self.store._tx() as conn:
            case = self._case(conn, case_id)
            # They are not content, or have more to say: that is a complaint too, also about a trouble the clock had found.
            if opened and (person or answer != "yes" and care_ticket.of_case(conn, case_id)):
                number = care_ticket.give(conn, case, said, self._now())
            if person:
                note = _clean(words, 300)
                self._set(conn, case_id, staff_at=self._now().isoformat(), staff_why=person, words=(case["words"] + (f" | {note}" if note else ""))[:800],
                          **({"outcome": "shop_gives"} if case["outcome"] == "gave" else {}))
            elif (state in ("says", "ok", "gave") and answer == "yes" and by != "fair") or (state == "no" and answer == "no") \
                    or (answer == "yes" and truth(conn, case, self._order(conn, case["order_id"]))["state"] == "ok"):
                self._close(conn, case, "the customer says it is all right" if state != "no" else "the customer leaves it")
        self._copy_ready(order, case_id, number)
        self.step(case_id)
        return self.view(order["id"], user)

    def person(self, order_id: str, user: str, words: str = "", said: Optional[str] = None) -> Dict[str, Any]:
        """They ask for a person: at once when the shop has had its say or is asked nothing, else when its time is over (told so)."""
        out = self.view(order_id, user)
        if all(c["state"] == "closed" for c in out["cases"]):
            return self.report(order_id, "other", user, words=words, person=True, said=said)
        opened, given, number = self.allow(user), None, ""
        with self.store._tx() as conn:
            order, running = self._order(conn, order_id, user), _open_cases(conn, order_id)
            if opened and running:  # one call for a person = one complaint: the one that has its number, else the first
                given = next((c for c in running if care_ticket.of_case(conn, c["id"])), running[0])
                number = care_ticket.give(conn, given, words if said is None else said, self._now())
            for case in running:
                stand = _stand(case, truth(conn, case, self._order(conn, order_id, user)))
                if not case["staff_at"] and stand["who"] == "customer" and stand["state"] != "offer":
                    self._set(conn, case["id"], staff_at=self._now().isoformat(), staff_why="they asked for a person", words=(case["words"] + (f" | {_clean(words, 300)}" if words else ""))[:800])
        if given:
            self._copy_ready(order, given["id"], number)
        for case in out["cases"]:
            self.step(case["id"])
        return self.view(order_id, user)

    # ------------------------------------------------------------------ the shop
    def shop_view(self, business_id: str, user: str) -> Dict[str, Any]:
        """What waits for the shop's yes / change / no."""
        with self.store._connect() as conn:
            self.desk._floor(conn, business_id, user)
            food, out = self._food(conn, business_id), []
            for case in [dict(r) for r in conn.execute("SELECT * FROM care_cases WHERE business_id = ? AND closed_at = '' ORDER BY since LIMIT 60", (business_id,))]:
                order = _row(conn, "SELECT * FROM pos_desk_orders WHERE id = ?", (case["order_id"],))
                now_true = truth(conn, case, order)
                stand = _stand(case, now_true)
                if order is None or stand["who"] not in ("shop", "staff") or now_true["who"] != "shop" and stand["state"] != "person":
                    continue
                state = stand.get("under") or stand["state"]
                if state in ("no", "says"):
                    continue
                items = ", ".join(f"{i['name']} ×{i['qty_milli'] / 1000:g}" for i in json.loads(order["items_json"]))[:160]
                te, en = self._shop_ask(case, state, stand["paise"])
                until = (_when(case["since"]) or self._now()) + self.limit(state, food)
                out.append({"id": case["id"], "ticket": care_ticket.numbers(conn, [case["id"]], self._now()).get(case["id"], {}).get("ticket", ""), "order_id": order["id"], "order_no": order["id"][-5:], "kind": case["kind"], "kind_te": WORDS[case["kind"]][0],
                            "kind_en": WORDS[case["kind"]][1], "state": state, "customer": order["customer_name"], "items": items, "words": case["words"],
                            "paise": stand["paise"], "te": te, "en": en, "until": until.isoformat(), "by": stand["by"], "with_person": bool(case["staff_at"]),
                            "asks": "how" if state in ("owed", "back") else "words" if self._own_answer(case, state) else "", "can": ["yes", "change", "no"]})
            return {"cases": out}

    @staticmethod
    def _own_answer(case: Dict[str, Any], state: str) -> bool:
        """No other row holds the shop's answer: it is kept on the case, in words."""
        return state == "wait" and case["kind"] in ("late", "not_came", "other", "cancel", "silent", "bad", "broken", "leaned", "missing", "wrong", "unsafe")

    @staticmethod
    def _shop_ask(case: Dict[str, Any], state: str, paise: int) -> Tuple[str, str]:
        money = rupees(paise)
        if state == "owed":
            return f"కస్టమర్‌కి {money} తిరిగి ఇచ్చారా?", f"Did you return {money} to the customer?"
        if state == "claimed":
            return f"కస్టమర్ కట్టానన్న {money} మీకు వచ్చిందా?", f"Did you receive the {money} the customer paid?"
        if state == "back_ask":
            return "సరుకు తిరిగి తీసుకుంటారా?", "Will you take the goods back?"
        if state == "back":
            return "సరుకు వచ్చి, డబ్బు తిరిగి ఇచ్చారా?", "Are the goods back and the money returned?"
        return {"silent": ("ఈ ఆర్డర్ తీసుకుంటారా?", "Will you take this order?"), "paid": (f"{money} వచ్చిందా?" if paise else "డబ్బు వచ్చిందా?", f"Did {money} come?" if paise else "Did the money come?"),
                "cancel": ("ఈ ఆర్డర్ రద్దు చేస్తారా?", "Will you cancel this order?"),
                "late": ("ఆలస్యం అయింది. ఇప్పుడు వస్తోందా, ఎంతసేపట్లో?", "It is late. Is it coming, and how soon?"),
                "not_came": ("అందలేదంటున్నారు. మీరు పంపారా, ఇప్పుడు పంపుతారా?", "They say it never came. Did you send it, or will you send it now?")}.get(
            case["kind"], ("దీనికి ఏం చేస్తారు?", "What will you do about it?"))

    def shop_answer(self, business_id: str, user: str, case_id: str, answer: str, *, seen_paise: int = 0, amount_paise: int = 0, words: str = "",
                    how: str = "") -> Dict[str, Any]:
        """The shop's yes / change / no, written by the engine that owns that part."""
        if answer not in ("yes", "change", "no"):
            raise PosError(400, "answer", "Say yes, change or no.")
        words = _clean(words, 160)
        with self.store._connect() as conn:
            self.desk._floor(conn, business_id, user)
            case = self._case(conn, case_id)
            if case["business_id"] != business_id or case["closed_at"]:
                raise PosError(404, "care", "Not found.")
            order = self._order(conn, case["order_id"])
            stand = _stand({**case, "staff_at": ""}, truth(conn, case, order))
            fair = _row(conn, "SELECT * FROM pos_fair WHERE order_id = ? AND kind = ?", (order["id"], case["kind"])) or {}
            ret = _row(conn, "SELECT id FROM pos_returns WHERE invoice_id = ? AND status IN ('asked','accepted','pickup','received') ORDER BY created_at DESC LIMIT 1", (order.get("invoice_id") or "",)) or {}
            if stand["who"] != "shop":
                raise PosError(409, "changed", "This changed. Look once more.")
            if stand["paise"] and int(seen_paise or 0) != stand["paise"]:
                raise PosError(409, "changed", "This changed. Look once more.")
        state, by, oid, kind = stand["state"], stand["by"], order["id"], case["kind"]
        fields: Dict[str, Any] = {}
        if by == "fair" and state == "wait":
            self.fair.decide(business_id, user, fair["id"], answer, stand["paise"], amount_paise, words)
        elif state in ("owed", "back") and answer == "change":  # a part was given, or it stands otherwise: a person sorts that out with both
            if not words:
                raise PosError(400, "reason", "Say why, in a few words.")
            fields = {"staff_at": self._now().isoformat(), "staff_why": f"the shop says: {words}"}
        elif state == "owed":
            if answer == "yes" and by == "fair":
                self.fair.shop_paid(business_id, user, fair["id"], how, stand["paise"])
            elif answer == "yes" and by == "desk":
                self.desk.pay_answer(business_id, user, oid, "returned")
            elif answer == "yes":  # what an ASKODOX person settled with the shop
                self._need(business_id, user, "collect")
                fields = {"outcome": "gave", "shop_answer": "yes", "shop_words": f"{rupees(stand['paise'])} తిరిగి ఇచ్చాం"}
            else:
                fields = {"staff_at": self._now().isoformat(), "staff_why": "the shop does not return the money"}
        elif state == "claimed":
            self._need(business_id, user, "collect")
            self.desk.claim_answer(business_id, oid, answer != "no", amount_paise if answer == "change" else 0, user)
        elif state == "back_ask":
            self.returns.decide_owner(business_id, user, ret.get("id", ""), answer != "no", words)
        elif state == "back":
            if answer != "yes":
                fields = {"staff_at": self._now().isoformat(), "staff_why": "the goods did not come back or the shop does not return the money"}
            else:
                self.returns.received(business_id, user, ret.get("id", ""), how or "cash")
        elif kind == "paid":
            self._paid_answer(business_id, user, order, answer, amount_paise, stand["paise"])
        elif kind == "silent" and answer == "yes":
            self.desk.confirm(business_id, user, oid)
        elif kind in ("silent", "cancel") and answer == ("no" if kind == "silent" else "yes"):
            self.desk.reject(business_id, user, oid, words or ("the shop cannot take it now" if kind == "silent" else "cancelled for the customer"))
        else:
            self._need(business_id, user, "sell")
            if answer != "yes" and len(words) < 2:
                raise PosError(400, "reason", "Say why, in a few words.")
            fields = {"shop_answer": answer, "shop_words": words, "outcome": ""}
        if fields:
            with self.store._tx() as conn:
                self._set(conn, case_id, **fields)
        elif case["staff_at"]:  # it answered after all: the case goes on by itself, the person sees that
            with self.store._tx() as conn:
                self._set(conn, case_id, staff_at="", staff_why="")
        self.step(case_id)
        return self.shop_view(business_id, user)

    def _need(self, business_id: str, user: str, permission: str) -> None:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, permission)

    def _paid_answer(self, business_id: str, user: str, order: Dict[str, Any], answer: str, amount: int, due: int) -> None:
        from app.services import pay_when

        self._need(business_id, user, "collect")
        if pay_when.is_first(order) and answer != "change":
            self.desk.pay_answer(business_id, user, order["id"], answer)
            return
        if answer == "change" and not 0 < amount < due:
            raise PosError(400, "fair_amount", "The amount cannot be more than these goods.")
        if answer != "no":
            self.desk.money_came(business_id, order["id"], amount if answer == "change" else due, f"careyes-{order['id']}-{due}"[:64], user)
        if answer != "yes":
            with self.store._tx() as conn:
                conn.execute("UPDATE pos_desk_orders SET pay_said_at = NULL WHERE id = ?", (order["id"],))
            self._tell(order, "షాప్‌కి డబ్బు పూర్తిగా రాలేదు · Not all of it came" if answer == "change" else "షాప్‌కి డబ్బు ఇంకా రాలేదు · Not received",
                       "మీ UPI యాప్‌లో చూడండి. కట్టి ఉంటే మాకు చెప్పండి.", f"{order['id']}:paid:{answer}")

    # ------------------------------------------------------------------ one step of a case
    def _tell(self, order: Dict[str, Any], title: str, body: str, key: str) -> None:
        user = order.get("customer_user") or ""
        if user and not user.startswith("weblink-"):  # a customer of the shop's link reads it on the order page
            self._push(user, title[:120], body[:200], f"/order-desk/track/{order['id']}", f"care:{key}")

    def _close(self, conn: sqlite3.Connection, case: Dict[str, Any], why: str) -> None:
        self._set(conn, case["id"], closed_at=self._now().isoformat(), close_why=why, act_at="")

    def step(self, case_id: str) -> str:
        """Bring one case up to now: a new state starts a new wait, each side is told once, the shop's time ends with a person. -> its state."""
        now = self._now()
        iso, tell, person, make, finished = now.isoformat(), [], False, None, False
        with self.store._tx() as conn:
            case = self._case(conn, case_id)
            if case["closed_at"]:
                finished = bool(case["task_at"])
                stand, order = _is("closed"), None
            else:
                order = _row(conn, "SELECT * FROM pos_desk_orders WHERE id = ?", (case["order_id"],))
                stand = _stand(case, truth(conn, case, order))
                state = stand["state"]
                key = f"{state}:{stand['paise']}:{case['shop_answer']}:{case['outcome']}"
                fresh = key != case["state"]
                food = self._food(conn, case["business_id"])
                limit = self.limit(state, food)
                people = self.desk._targets(conn, case["business_id"], "new") if stand["who"] == "shop" or state == "person" else []
                shop_route = f"/desk/{case['business_id']}"
                if state == "gone" or (order and is_test(order)):
                    self._close(conn, case, "the order is gone")
                elif state == "make_return":
                    make = (case, order)
                elif state == "ok" and case["opened_by"] == "clock" and case["outcome"] == "":
                    self._close(conn, case, "settled by itself")  # nobody told us of a trouble: nothing to ask
                    finished = bool(case["task_at"])
                elif fresh:
                    self._set(conn, case_id, state=key, since=iso, told=1, act_at=(now + limit / 2).isoformat() if stand["who"] == "shop" else "")
                    case.update(state=key, since=iso, told=1)
                    care_ticket.step(conn, case, iso, state, lines_of(stand, case))
                    first = not stand["by"] or (case["opened_by"] == "clock" and state == "wait" and case["kind"] != "paid")
                    if stand["who"] == "shop" and not stand["by"] and case["kind"] not in ("silent", "paid"):  # those two were already told by the desk
                        te, en = self._shop_ask(case, state, stand["paise"])
                        tell += [(p, f"{te} · {en}"[:120], f"#{case['order_id'][-5:]} · {WORDS[case['kind']][0]}", shop_route, f"care:{case_id}:{key}:{p}") for p in people]
                    if first and (state != "wait" or case["opened_by"] == "clock"):  # what they told themselves they need not be told
                        lines = lines_of(stand, case)
                        tell.append((None, f"{WORDS[case['kind']][0]}: {lines['te']}", lines["en"], "", f"{case_id}:{key}"))
                elif stand["who"] == "shop" and case["act_at"] and now >= (_when(case["act_at"]) or now):
                    if case["told"] <= 1:
                        self._set(conn, case_id, told=2, act_at=((_when(case["since"]) or now) + limit).isoformat())
                        te, en = self._shop_ask(case, state, stand["paise"])
                        tell += [(p, "కస్టమర్ మీ జవాబు కోసం చూస్తున్నారు · A customer is waiting", f"#{case['order_id'][-5:]} · {te} · {en}"[:200], shop_route, f"care:{case_id}:again:{case['since']}:{p}") for p in people]
                    else:
                        self._set(conn, case_id, staff_at=iso, staff_why=f"the shop did not answer ({state})", missed=case["missed"] + 1, act_at="")
                        case["staff_at"] = iso
                        tell += [(p, "ఇప్పుడు ASKODOX మనిషి ఈ ఆర్డర్ చూస్తారు · A person of ASKODOX looks at it now", f"#{case['order_id'][-5:]} · {WORDS[case['kind']][0]}", shop_route, f"care:{case_id}:person:{p}") for p in people]
                elif state == "no" and now - (_when(case["since"]) or now) >= timedelta(days=self._number("care.close_days", 3)) and care_ticket.of_case(conn, case_id):
                    self._set(conn, case_id, staff_at=iso, staff_why="the shop said no to a complaint, the customer is silent", act_at="")  # silence does not settle it
                    case["staff_at"] = iso
                elif stand["who"] == "customer" and state not in OWED and now - (_when(case["since"]) or now) >= timedelta(days=self._number("care.close_days", 3)):
                    self._close(conn, case, "no word for days after an answer")
                    finished = bool(case["task_at"])
                person = bool(case["staff_at"]) and not case["task_at"] and _stand(case, truth(conn, case, order))["state"] == "person"
        for who, title, body, route, push_key in tell:
            if who is None:
                self._tell(order, title, body, push_key)
            else:
                self._push(who, title, body, route, push_key)
        if make:
            if not self._make_return(*make):
                with self.store._tx() as conn:
                    self._set(conn, case_id, staff_at=iso, staff_why="the return could not be written", state="", shop_answer="no", shop_words="")
                person = True
            else:
                return self.step(case_id)
        if person and self._to_person(case_id):
            with self.store._tx() as conn:
                self._set(conn, case_id, task_at=iso)
            if not case["state"].startswith("person"):
                return self.step(case_id)  # the customer is told that a person looks
        if finished and self.done_with is not None:
            try:
                self.done_with(case_id)
                with self.store._tx() as conn:
                    self._set(conn, case_id, task_at="")
            except Exception:
                logger.exception("order_care: the task of %s stays", case_id)
        return stand["state"]

    def _to_person(self, case_id: str) -> bool:
        if self.to_person is None:
            return True
        try:
            return self.to_person(case_id) is not False
        except Exception:  # the next look tries again
            logger.exception("order_care: no staff task for %s", case_id)
            return False

    # ------------------------------------------------------------------ the clock
    def tick(self) -> Dict[str, int]:
        """Every minute: troubles nobody told are found, open cases go one step on, old ones are deleted."""
        now = self._now()
        opened, moved = 0, 0
        with self.store._connect() as conn:
            if _row(conn, "SELECT 1 AS x FROM sqlite_master WHERE name = 'pos_desk_orders'", ()) is None:
                return {"opened": 0, "moved": 0}
            found = self._troubles(conn, now)
        for order, kind, fair in found:
            with self.store._tx() as conn:  # fair = told on an old screen: its own words, photos and time
                by = "clock" if not fair else "told" if care_ticket.told_before(conn, order["id"], kind) else "customer"
                cid, new, number = self._insert(conn, order, kind, by, said=fair.get("note") or "", photos=fair.get("photos") or 0, received=fair.get("created_at") or "")
            self._copy_ready(order, cid, number)
            if new:
                opened += 1
                self.step(cid)
        with self.store._connect() as conn:
            ids = [r["id"] for r in conn.execute("SELECT id FROM care_cases WHERE closed_at = '' OR task_at != '' ORDER BY since LIMIT 1000")]
        for cid in ids:
            try:
                self.step(cid)
                moved += 1
            except Exception:
                logger.exception("order_care: %s could not go on", cid)
        self._two_clocks(now)
        with self.store._tx() as conn:
            old = (now - timedelta(days=KEEP_DAYS)).isoformat()
            care_ticket.forget(conn, [r["id"] for r in conn.execute("SELECT id FROM care_cases WHERE closed_at != '' AND closed_at < ?", (old,))], number_too=True)
            conn.execute("DELETE FROM care_cases WHERE closed_at != '' AND closed_at < ?", (old,))
        return {"opened": opened, "moved": moved}

    def _two_clocks(self, now: datetime) -> None:
        """No complaint stays without its number and copy; one that comes near its last day is with a person, and our people know."""
        with self.store._connect() as conn:
            bare, near = care_ticket.without_number(conn), care_ticket.near_end(conn, now)
        for case in bare:
            with self.store._tx() as conn:
                number = care_ticket.give(conn, case, case["words"], now, received=case["created_at"])
                order = _row(conn, "SELECT * FROM pos_desk_orders WHERE id = ?", (case["order_id"],))
            if order:
                self._copy_ready(order, case["id"], number)
        for ticket in near:
            with self.store._tx() as conn:
                conn.execute("UPDATE care_tickets SET warned = ? WHERE no = ?", (ticket["level"], ticket["no"]))
                conn.execute("UPDATE care_cases SET staff_at = ?, staff_why = ? WHERE id = ? AND staff_at = '' AND closed_at = ''",
                             (now.isoformat(), "its last day is near", ticket["case_id"]))
            self.warn(*care_ticket.warning(ticket), f"care_ticket:{ticket['no']}:{ticket['level']}")
            self.step(ticket["case_id"])

    def _troubles(self, conn: sqlite3.Connection, now: datetime) -> List[Tuple[Dict[str, Any], str, Dict[str, Any]]]:
        since, food, out = (now - OPEN_FOR).isoformat(), {}, []

        def rows(sql: str, *args: Any) -> List[Dict[str, Any]]:
            return [dict(r) for r in conn.execute(f"SELECT o.* FROM pos_desk_orders o WHERE {sql} LIMIT 300", args)]

        def is_food(order: Dict[str, Any]) -> bool:
            return food.setdefault(order["business_id"], self._food(conn, order["business_id"]))

        none_open = " AND NOT EXISTS (SELECT 1 FROM care_cases c WHERE c.order_id = o.id AND c.closed_at = '')"
        for o in rows("o.stage = 'placed' AND o.customer_user != '' AND o.placed_at > ? AND o.placed_at < ?" + none_open + " AND NOT EXISTS (SELECT 1 FROM care_cases c WHERE c.order_id = o.id AND c.kind = 'silent')",
                      since, (now - SILENT_AFTER[True]).isoformat()):
            if now - (_when(o["placed_at"]) or now) >= SILENT_AFTER[is_food(o)]:
                out.append((o, "silent"))
        for o in rows("o.kind = 'delivery' AND o.customer_user != '' AND o.stage IN ('accepted','preparing','ready','packed','out_for_delivery') AND o.placed_at > ? AND"
                      " o.promise_how = 'delivery' AND o.promise_by IS NOT NULL" + none_open + " AND NOT EXISTS (SELECT 1 FROM care_cases c WHERE c.order_id = o.id AND c.kind = 'late')",
                      since):
            if now > (_when(o["promise_by"]) or now) + GRACE:
                out.append((o, "late"))
        for o in rows("o.pay_said_at IS NOT NULL AND o.pay_said_at > ? AND o.pay_said_at < ? AND o.stage NOT IN ('rejected','cancelled')"
                      " AND NOT EXISTS (SELECT 1 FROM care_cases c WHERE c.order_id = o.id AND c.kind = 'paid' AND c.closed_at = '')", since, (now - PAID_AFTER[True]).isoformat()):
            from app.services import pay_when

            if now - (_when(o["pay_said_at"]) or now) >= PAID_AFTER[is_food(o)] and pay_when.due_paise(conn, o["invoice_id"]):
                out.append((o, "paid"))
        kinds = ",".join(f"'{k}'" for k in MONEY_KINDS)
        money = rows(f"o.refund_state IN ('owed','claimed') AND NOT EXISTS (SELECT 1 FROM care_cases c WHERE c.order_id = o.id AND c.kind IN ({kinds}) AND c.closed_at = '')")
        told = []
        for f in conn.execute("SELECT f.order_id, f.kind, f.note, f.created_at, (SELECT COUNT(*) FROM pos_fair_photos p WHERE p.fair_id = f.id) AS photos FROM pos_fair f WHERE (f.status IN ('asked','offered') OR (f.status = 'agreed' AND f.back_paise > 0)) AND NOT EXISTS"
                              " (SELECT 1 FROM care_cases c WHERE c.order_id = f.order_id AND c.kind = f.kind AND (c.closed_at = '' OR c.closed_at >= f.updated_at)) AND f.updated_at > ? LIMIT 300",
                              ((now - timedelta(days=SAY_DAYS)).isoformat(),)).fetchall():
            order = _row(conn, "SELECT * FROM pos_desk_orders WHERE id = ?", (f["order_id"],))
            if order:
                told.append((order, f["kind"], dict(f)))
        # Money a customer paid is watched for everybody; the rest is for whom the care is open.
        out = [t for t in [*((o, k, {}) for o, k in out), *told] if self.allow(t[0]["customer_user"])] + [(o, "refund", {}) for o in money]
        return [t for t in out if not is_test(t[0])]

    # ------------------------------------------------------------------ an ASKODOX person
    def staff_list(self) -> Dict[str, Any]:
        """What waits for a person, and shops that leave customers without an answer (30 days). Hiding a shop stays a person's decision."""
        since = (self._now() - timedelta(days=30)).isoformat()
        rows = waiting(self.store.db_path)
        with self.store._connect() as conn:
            shops = [{"business_id": r["business_id"], "shop": r["name"], "missed": r["n"], "hidden": bool(r["hidden"])} for r in conn.execute(
                "SELECT c.business_id, b.name, SUM(c.missed) AS n, (SELECT 1 FROM care_hidden h WHERE h.business_id = c.business_id) AS hidden FROM care_cases c"
                " JOIN pos_businesses b ON b.id = c.business_id WHERE c.created_at > ? GROUP BY c.business_id HAVING n > 0 OR hidden ORDER BY n DESC LIMIT 50", (since,))]
        return {"waiting": [r for r in rows if r["who"] == "staff"], "with_shop": [r for r in rows if r["who"] == "shop"], "shops": shops}

    def staff_case(self, case_id: str) -> Dict[str, Any]:
        """Everything of one case on one page. Numbers of people masked; the shop's public counter number is there to call."""
        with self.store._connect() as conn:
            case = self._case(conn, case_id)
            order = _row(conn, "SELECT * FROM pos_desk_orders WHERE id = ?", (case["order_id"],))
            stand = _stand(case, truth(conn, case, order))
            shop = _row(conn, "SELECT name, phone, status FROM pos_businesses WHERE id = ?", (case["business_id"],)) or {}
            out: Dict[str, Any] = {"id": case["id"], "kind": case["kind"], "kind_te": WORDS[case["kind"]][0], "state": stand["state"], "under": stand.get("under") or "", "opened_by": case["opened_by"],
                                   "words": mask_sensitive(case["words"]), "why": mask_sensitive(case["staff_why"]), "shop_answer": case["shop_answer"], "shop_words": mask_sensitive(case["shop_words"]),
                                   "outcome": case["outcome"], "closed": bool(case["closed_at"]), "close_why": case["close_why"], "created_at": case["created_at"], "paise": stand["paise"],
                                   "shop": {"id": case["business_id"], "name": shop.get("name") or "", "phone": shop.get("phone") or "",
                                            "hidden": _row(conn, "SELECT 1 AS x FROM care_hidden WHERE business_id = ?", (case["business_id"],)) is not None}, "order": None, "fair": [], "photos": [], "ticket": None}
            ticket = care_ticket.record(conn, case_id)
            if ticket:
                out["ticket"] = {**{k: ticket[k] for k in ("no", "received_at", "told_at", "seen_at", "our_day", "law_day")}, "left": care_ticket.days_left(ticket["received_at"], self._now()),
                                 "said": [{**w, "words": mask_sensitive(w["words"])} for w in ticket["said"]], "steps": [{"at": x["at"], "told": mask_sensitive(x["te"])} for x in ticket["steps"]]}
            if order:
                bill = _row(conn, "SELECT number, totals FROM pos_invoices WHERE id = ?", (order.get("invoice_id") or "",)) or {}
                out["order"] = {"no": order["id"][-5:], "kind": order["kind"], "stage": order["stage"], "placed_at": order["placed_at"], "promise_by": order.get("promise_by") or "",
                                "delivered_at": order.get("delivered_at") or "", "customer": f"…{(order['customer_phone'] or order['customer_user'])[-4:]}",
                                "items": [f"{i['name']} ×{i['qty_milli'] / 1000:g}" for i in json.loads(order["items_json"])], "bill": bill.get("number") or "",
                                "total_paise": int(json.loads(bill.get("totals") or "{}").get("grand_total_paise") or order.get("bill_paise") or 0),
                                "said_paid_at": order.get("pay_said_at") or "", "pay_choice": order.get("pay_choice") or "", "refund": order.get("refund_state") or "",
                                "refund_paise": order.get("refund_paise") or 0, "reason": mask_sensitive(order["reason"]),
                                "steps": [{"stage": e["stage"], "at": e["at"], "note": mask_sensitive(e["note"])} for e in conn.execute(
                                    "SELECT stage, at, note FROM pos_desk_events WHERE order_id = ? ORDER BY id", (order["id"],))]}
                for f in [dict(r) for r in conn.execute("SELECT * FROM pos_fair WHERE order_id = ? ORDER BY created_at", (order["id"],))]:
                    out["fair"].append({"kind": f["kind"], "status": f["status"], "offer_paise": f["offer_paise"], "claim_paise": f["claim_paise"], "seen": f["photo_te"] or f["photo_en"],
                                        "again": f["mark"], "note": mask_sensitive(f["note"]), "reason": mask_sensitive(f["reason"])})
                    out["photos"] += [f"data:{p['mime']};base64,{base64.b64encode(bytes(p['data'])).decode('ascii')}" for p in conn.execute(
                        "SELECT data, mime FROM pos_fair_photos WHERE fair_id = ? ORDER BY created_at LIMIT 3", (f["id"],))]
        return out

    def staff_outcome(self, case_id: str, staff: str, outcome: str, *, amount_paise: int = 0, words: str = "") -> Dict[str, Any]:
        """shop_gives (they talked: the shop returns this much) | customer_wrong | explained (words for the customer) | hide_shop | show_shop."""
        words = _clean(words, 300)
        if outcome not in OUTCOMES:
            raise PosError(400, "outcome", "Choose what was decided.")
        with self.store._connect() as conn:
            case = self._case(conn, case_id)
            order = _row(conn, "SELECT * FROM pos_desk_orders WHERE id = ?", (case["order_id"],))
            if case["closed_at"] and outcome not in ("hide_shop", "show_shop"):
                raise PosError(409, "changed", "This changed. Look once more.")
            now_true = truth(conn, case, order)
        now, fields = self._now().isoformat(), {"outcome": outcome, "outcome_words": words, "outcome_by": staff[:60]}
        if outcome in ("hide_shop", "show_shop"):
            with self.store._tx() as conn:
                if outcome == "hide_shop":
                    conn.execute("INSERT OR REPLACE INTO care_hidden (business_id, by_staff, at) VALUES (?,?,?)", (case["business_id"], staff[:60], now))
                else:
                    conn.execute("DELETE FROM care_hidden WHERE business_id = ?", (case["business_id"],))
                self.store._audit(conn, case["business_id"], staff, f"care.{outcome}", case_id, {}, now)
            if outcome == "hide_shop" and order and not case["closed_at"]:
                self._tell(order, "ఈ షాపుని కొత్త కస్టమర్లకు ఇక చూపించం · New customers no longer see this shop", "మీ సమస్య ఇంకా చూస్తున్నాం · We still look at your trouble", f"{case_id}:hide")
            return self.staff_case(case_id)
        if order is None:
            raise PosError(404, "order", "Order not found.")
        if outcome == "shop_gives":
            if int(amount_paise or 0) <= 0:
                raise PosError(400, "amount", "Write how much the shop gives back.")
            if order.get("refund_state") in ("claimed", "denied"):
                self.desk.claim_answer(case["business_id"], order["id"], True, amount_paise, staff)
                fields = {**fields, "outcome": "", "outcome_paise": 0}
            elif now_true["by"] == "fair" and now_true["state"] in ("wait", "offer", "no"):
                self.fair.staff_offer(order["id"], case["kind"], amount_paise, staff)
                fields = {**fields, "outcome": "", "outcome_paise": 0}
            else:  # no row of an engine holds it: the case itself waits for the money
                with self.store._connect() as conn:
                    bill = _row(conn, "SELECT totals FROM pos_invoices WHERE id = ?", (order.get("invoice_id") or "",)) or {}
                top = int(json.loads(bill.get("totals") or "{}").get("grand_total_paise") or order.get("bill_paise") or 0)
                if top and amount_paise > top:
                    raise PosError(400, "fair_amount", "The amount cannot be more than these goods.")
                fields["outcome_paise"] = int(amount_paise)
            fields.update(staff_at="", staff_why="", state="", shop_answer="", shop_words="")
        else:
            if outcome == "explained" and len(words) < 5:
                raise PosError(400, "reason", "Say why, in a few words.")
            if order.get("refund_state") == "claimed":
                self.desk.claim_answer(case["business_id"], order["id"], False, 0, staff)
            fields.update(closed_at=now, close_why=outcome, act_at="")
            self._tell(order, "మీ సమస్య చూశాం · We looked at it", words or "షాపు చేసింది సరిగ్గానే ఉంది · What the shop did was in order", f"{case_id}:{outcome}")
        with self.store._tx() as conn:
            self._set(conn, case_id, **fields)
            self.store._audit(conn, case["business_id"], staff, f"care.{outcome}", case_id, {"paise": int(amount_paise or 0)}, now)
        if outcome == "shop_gives" and self.done_with is not None and case["task_at"]:
            try:
                self.done_with(case_id)
            except Exception:
                logger.exception("order_care: the task of %s stays", case_id)
            with self.store._tx() as conn:
                self._set(conn, case_id, task_at="")
        self.step(case_id)
        return self.staff_case(case_id)
