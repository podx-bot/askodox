"""Something needed now, FOR REAL (owner 2026-12-26, docs/designs/full-setup part F + BINDING F): the talk of demand_talk.py over the delivery engines, for staff and testers.

The person speaks as the CUSTOMER. A ride, a parcel or a work at home becomes a real job (delivery_jobs + the dispatcher): real people near by are asked, one after the other, and the
one who takes it speaks with ASKODOX on his own phone. Everything that counts is the engine's: the road, the amounts, the customer's number, the small amount for a late cancel, whose turn
it is. Kept here: how a job of the engine looks in the talk, the worker's offer (drawn by code, answered without a model), the ESTIMATE of a work at home (nothing is done before the
customer's yes) and the ten minutes of looking on. An order from a shop is made with that shop's own seller (counter_talk), so here the shop is only found.

Every job carries ``is_test``: only staff and testers are asked, and it is in no figure."""
from __future__ import annotations

import json
import re
import sqlite3
import time
import uuid
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Optional
from urllib.parse import quote

from fastapi import HTTPException

from app.services import delivery_jobs as dj
from app.services import demand_talk as dt
from app.services import fare_estimate as fares
from app.services import join_talk, outside_apps
from app.services import shopkeeper_talk as st
from app.services.demand_talk import JobError

KEEP_DAYS = 180  # estimates of works at home
FAR_KM = 150  # a place found further away than this is another place of the same name
WAYS = ("ride", "parcel", "visit")
_NO = {"కాదు", "వద్దు", "లేదు", "no", "not now", "నాకు వద్దు", "కుదరదు", "రాలేను", "नहीं", "नही"}
_FINE = {"సరే", "సరేనండి", "ఓకే", "ok", "okay", "ठीक है", "जी"}  # to "will you take it?"
_REFUSES = re.compile(r"రాను|రాలేను|రాలేం|వద్దు|కుదరదు|కాదు|నిమిష|గంట|\bno\b|\bnot\b|can't|minute|hour|नहीं|मिनट|घंट", re.IGNORECASE)  # then the model reads it
_ONLY_RUPEES = re.compile(r"\s*(?:₹|రూ\.?|rs\.?)?\s*(\d{2,5})\s*(?:/-|రూపాయ[\u0c00-\u0c7f]*|రూ\.?|rupees|rs\.?|रुपये|रु\.?)?\s*(?:కావాలి|ఇవ్వండి|ఇస్తే వస్తాను?|ఇస్తే చేస్తాను?|అయితే వస్తాను?|అయితే చేస్తాను?|ఇప్పించండి|चाहिए|please)?[\s.!।]*", re.IGNORECASE)


# ------------------------------------------------------- the estimate of a work --
class Visits:
    """What a work at home needs, as the worker said it, and the customer's yes or no to it. One row per estimate; more work = a new row."""

    def __init__(self, db_path: str) -> None:
        self.db_path = db_path
        with self._connect() as conn:
            conn.execute("""CREATE TABLE IF NOT EXISTS visit_estimates (
                id TEXT PRIMARY KEY, job_id TEXT NOT NULL, customer TEXT NOT NULL, worker TEXT NOT NULL, found TEXT NOT NULL, lines_json TEXT NOT NULL, total INTEGER NOT NULL,
                state TEXT NOT NULL, made_at TEXT NOT NULL, answered_at TEXT NOT NULL DEFAULT '')""")
            conn.execute("CREATE INDEX IF NOT EXISTS idx_visit_estimates ON visit_estimates(job_id, made_at)")

    @contextmanager
    def _connect(self):
        conn = sqlite3.connect(self.db_path, timeout=10)
        conn.row_factory = sqlite3.Row
        try:
            yield conn
            conn.commit()
        finally:
            conn.close()

    def of(self, job_id: str) -> list[dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute("SELECT * FROM visit_estimates WHERE job_id=? AND state != 'replaced' ORDER BY made_at, rowid", (job_id,)).fetchall()
        return [{**dict(r), "lines": json.loads(r["lines_json"])} for r in rows]

    def write(self, job: dict[str, Any], found: str, lines: list[dict[str, Any]]) -> str:
        """A new one takes the place of one that still waits: the customer always answers to the last."""
        made = "ve_" + uuid.uuid4().hex[:14]
        with self._connect() as conn:
            conn.execute("BEGIN IMMEDIATE")
            conn.execute("UPDATE visit_estimates SET state='replaced' WHERE job_id=? AND state='open'", (job["id"],))
            conn.execute("INSERT INTO visit_estimates(id, job_id, customer, worker, found, lines_json, total, state, made_at) VALUES(?,?,?,?,?,?,?,'open',?)",
                         (made, job["id"], job["requester"], job["partner_user"], found, json.dumps(lines, ensure_ascii=False), sum(x["rupees"] for x in lines), _iso()))
        return made

    def answer(self, estimate: str, customer: str, yes: bool) -> bool:
        with self._connect() as conn:
            return conn.execute("UPDATE visit_estimates SET state=?, answered_at=? WHERE id=? AND customer=? AND state='open'",
                                ("yes" if yes else "no", _iso(), estimate, customer)).rowcount == 1

    def purge(self) -> int:
        with self._connect() as conn:
            return conn.execute("DELETE FROM visit_estimates WHERE made_at < ?", ((datetime.now(timezone.utc) - timedelta(days=KEEP_DAYS)).isoformat(),)).rowcount


def _iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def visits(container: Any) -> Visits:
    return _dispatch()._one(container, "visit_estimates", Visits)


def erase_in(conn: sqlite3.Connection, user: str) -> None:
    """Account deletion (inside the caller's transaction)."""
    names = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
    if "visit_estimates" in names:
        conn.execute("DELETE FROM visit_estimates WHERE customer=? OR worker=?", (user, user))
    if "partner_visit_fee" in names:
        conn.execute("DELETE FROM partner_visit_fee WHERE user_id=?", (user,))
    if "delivery_jobs" in names and "is_test" in {r[1] for r in conn.execute("PRAGMA table_info(delivery_jobs)")}:
        # what the two told each other in a job that is over
        rows = conn.execute("SELECT id, details_json FROM delivery_jobs WHERE is_test=1 AND (requester=? OR partner_user=?)", (user, user)).fetchall()
        for row in rows:
            details = json.loads(row[1] or "{}")
            details["talk"] = {k: v for k, v in (details.get("talk") or {}).items() if k in ("way", "work_ok")}
            conn.execute("UPDATE delivery_jobs SET details_json=? WHERE id=?", (json.dumps(details), row[0]))


def _dispatch() -> Any:
    from app.api.routes import dispatch

    return dispatch


def _said(error: HTTPException) -> str:
    detail = error.detail
    return str(detail.get("message") or detail.get("code")) if isinstance(detail, dict) else str(detail)


# ------------------------------------------------------------- what the model hears --
_PRACTICE = """This is a
practice: one tester plays each person in turn, and you talk with whoever is there now (WHO IS TALKING)."""
_REAL = "This is\nREAL: after a yes real people near by are asked on their phones, and one of them comes."
_QR = """online money goes to
  the QR of the shop or the agency, cash to the person at the door."""
_QR_REAL = """online money goes
  straight to the one who comes, cash into his hand."""

_CUSTOMER = """The customer, on their own phone.
- Understand by meaning what they need and which WAY it is. Then only what somebody must know to do it well:
  a ride: from where to where, which vehicle. They do not know which: `prices`, tell the numbers of two or three in one sentence, let them choose.
  a parcel: from where, to where, what it is and how big when that decides the vehicle. Nothing forbidden (alcohol, weapons, animals, cash).
  a work at home: what is wrong or to be done, in their words, and where. One question about the trouble at most: the person who comes finds the rest. Never name a cause as sure.
- Things from a shop (food, groceries, medicines, anything): `find_shop`. Real shops with their own seller come as buttons on their screen: say that they open one and order there. None found: say so honestly.
- The place is where they are now ("here", "home" while they are there): from_here or to_here. A name of a place they said stands as it is: write it, never ask for a landmark or a floor on top of it.
  THE JOB says that a place was not found on the map: ask them to mark it with the map button on their screen.
- Only NOW can be asked for. For a later time or day: say honestly that you cannot book ahead yet and that they tell you when it is time.
- How they pay: cash or online at the end. Cash for a parcel: ask in the same breath which note they will give, so that change comes along.
- As soon as THE JOB has enough the slip lies before them by itself; `tell` tells you so. Then say the one amount as it stands there and that they say yes. Never more is taken without their own yes.
- After the yes: that you are asking the people near them. Nobody has taken it before THE JOB says so.
- Somebody asks another amount: tell it plainly, they decide.
- Nobody was free: the paper on their screen asks whether you go on looking for ten minutes; yes or no to it: `answer`. They want you to stop looking: `keep_looking` with on false. The buttons of other apps lie on
  their screen when you stop.
- The worker wrote what the work needs: tell what he found and the amount; nothing is done before their yes.
- "Where is he?": from THE JOB at once. Cancel, how they pay, a note: `change`. Another place or vehicle after the yes: that is cancelled and asked for anew, say so.
- Something is wrong (late, rude, asked for more, badly done, a thing is broken): first be sorry like a person, ask one thing if it is not clear, then `trouble`: somebody of ASKODOX looks at it. Promise no amount.
- It is over: ask once how it went, `stars`.
- They want to work as a driver, delivery person or worker themselves, or ask for insurance: `other_door`, a button for it comes on their screen; the papers are asked and checked there. A loan: explain in a few
  sentences how it works and what to look out for; ASKODOX gives none and passes nobody on."""
_WORKER = """The driver, delivery person or worker, often on the road: very short, one thing at a time.
- An offer waits: his yes takes the amount in it; he may name another one, or say no: `answer`. A no needs no reason and gets no reproach.
- On the way he tells where he stands: `moved`. A ride starts with the number the customer tells him; a parcel is picked up with the sender's number and handed over with the number of the one who receives it:
  `moved` with the number he says. He has no number: he asks the customer; you do not know it.
- A work at home: he looks first, then tells what he found, each part and his labour in rupees: `found`. The customer says yes first; until then he does nothing. More came out: `found` again, only the new
  parts. Finished: `moved`. It was nothing or he only looked: `moved` finished, only the coming is paid.
- Paid: `paid` at once, cash or online, never a question about the note first. "వెయ్యి ఇచ్చారు" is paid in cash with 1000 given, also when he asks in the same breath how much to give back: `paid` first, then the change. The amount is what THE JOB says.
- He cannot come any more: `gives_up`, no reproach, the next one is asked. Nobody at the door, the customer will not pay, something else is wrong: `trouble`.
- What he takes for coming and looking at a house from now on ("my visit is 250"): `my_rate`."""

_S = {"type": "string"}


def _tool(name: str) -> dict[str, Any]:
    return next(t for t in (*dt.TOOLS["customer"], *dt.TOOLS["worker"]) if t["name"] == name)


def _tell_tool() -> dict[str, Any]:
    kept = _tool("tell")["input_schema"]["properties"]
    fields = {k: kept[k] for k in ("what", "worker_called", "name", "from", "to", "pay", "cash_note", "note")}
    return {**_tool("tell"), "input_schema": {"type": "object", "required": ["way"], "properties": {
        "way": {"type": "string", "enum": list(WAYS), "description": "; ".join(f"{k} = {dt.WAYS[k]['en']}" for k in WAYS)}, **fields,
        "to": {"type": "string", "description": "where it ends; for a work: their place, as soon as they name one (a street, an area), also after the map button was asked for"},
        "from_here": {"type": "boolean", "description": "it starts where they are now"}, "to_here": {"type": "boolean", "description": "the work is where they are now"},
        "trade": {"type": "string", "enum": list(dj.TRADES), "description": "a work at home: who can do it. ac_fridge = AC, fridge, cooling; appliances = washing machine, mixer, TV; care = nurse, looking after somebody"},
        "vehicle": {"type": "string", "enum": [v for w in WAYS for v in dt.VEHICLES[w]]}}}}


_WORD = {"name": "pass_word", "description": "Tell the other person of this job something, in their words.",
         "input_schema": {"type": "object", "required": ["words"], "properties": {"words": _S}}}
_CHANGE = {"name": "change", "description": "After the yes: cancel it, or how they pay, or a note.", "input_schema": {"type": "object", "properties": {
    "cancel": {"type": "boolean"}, "why": {"type": "string", "enum": ["not_needed", "late", "driver_asked"], "description": "with cancel on a ride, only when they said it; driver_asked = the DRIVER told them to cancel"},
    "pay": {"type": "string", "enum": ["cash", "online"]}, "cash_note": {"type": "integer"}, "note": _S}}}
TOOLS = {
    "customer": [_tell_tool(), {"name": "prices", "description": "The amount of each vehicle for this road. Needs the way and both places in THE JOB.", "input_schema": {"type": "object", "properties": {}}},
                 {"name": "find_shop", "description": "Real shops on ASKODOX: by their name, or that have the thing now.", "input_schema": {"type": "object", "required": ["words"], "properties": {
                     "words": {"type": "string", "description": "the shop's name or the thing, as they said it"}}}},
                 _tool("lay_slip"), _CHANGE, dt.ANSWER, _WORD, dt.TROUBLE, _tool("stars"),
                 {"name": "keep_looking", "description": "Nobody was free: go on looking for ten minutes, or stop.", "input_schema": {"type": "object", "required": ["on"], "properties": {"on": {"type": "boolean"}}}},
                 {"name": "other_door", "description": "A button to another page of ASKODOX.", "input_schema": {"type": "object", "required": ["to"], "properties": {
                     "to": {"type": "string", "enum": ["join", "insurance"], "description": "join = they want to work as one who comes; insurance = the insurance advisor"}}}}],
    "worker": [dt.ANSWER, _tool("moved"), _tool("found"), _tool("paid"), _tool("gives_up"), _WORD, dt.TROUBLE,
               {"name": "my_rate", "description": "What he takes for coming and looking at a house from now on, as he said it.", "input_schema": {"type": "object", "required": ["rupees"], "properties": {"rupees": {"type": "integer"}}}}],
}


# ------------------------------------------------------------------ the job, live --
# A place that is wherever they stand: never looked up by its name.
_END = r"[\w\u0900-\u0d7f\u200c]*"
_MINE = re.compile(  # nobody else's map knows it: a stranger's business of that name would come
    r"(?:(?:మా|నా|మన|my|our|मेरा|मेरे|मेरी|हमारा|हमारे|हमारी|maa|naa|mana)\s+)?(?:ఇల్లు|ఇంటి" + _END + r"|ఇంట్లో|home|house|illu|inti|घर)(?:\s+(?:దగ్గర|నుంచి|నుండి|నుంచే|पर|से))?"
    r"|(?:మా|నా|మన|my|our|मेरा|मेरे|मेरी|हमारा|हमारे|हमारी|maa|naa|mana)\s+(?:office|shop|store|work|workplace|village|room|hostel|ఆఫీస" + _END + r"|ఆఫీసు" + _END + r"|షాప" + _END + r"|కొట్టు|దుకాణం|ఊరు|ఊరి" + _END
    + r"|గది|రూమ్|హాస్టల్|ऑफिस|दफ्तर|दुकान|गाँव|गांव)", re.I)
_HERE_SAID = re.compile(r"ఇక్కడ|ఉన్న చోట|\bhere\b|where i am|यहाँ|यहां|यहीं|\bikkad|\byahan", re.I)
_tokens = lambda text: set(re.findall(r"[\w\u0900-\u0d7f]+", str(text or "").casefold()))  # noqa: E731
_indic = lambda text: bool(re.search(r"[\u0900-\u0d7f]", str(text or "")))  # noqa: E731


def _own_words(words: str) -> bool:
    """"My home", "here": only they know where that is."""
    return bool(_MINE.fullmatch(words.strip())) or words in HERE.values() or len(_tokens(words)) <= 4 and bool(_HERE_SAID.search(words))


_WHOLE_TOWN = {"locality", "postal_code", "country", "colloquial_area", *(f"administrative_area_level_{n}" for n in range(1, 6))}
_PLUS_CODE = re.compile(r"^[2-9CFGHJMPQRVWX]{4,8}\+[2-9CFGHJMPQRVWX]{2,3}[,\s]*", re.I)
_FIRST_VEHICLE = {"ride": "auto", "parcel": "parcel_bike"}
HERE = {"te": "మీరు ఉన్న చోటు", "hi": "आप जहाँ हैं", "en": "where you are"}


class Real:
    """The names demand_talk.turn uses (SYSTEM, TOOLS, act, take_yes, papers ...) over a job of the engine."""

    SYSTEM = dt.SYSTEM.replace(_PRACTICE, _REAL).replace(_QR, _QR_REAL)
    SIDE_WORDS = {"customer": _CUSTOMER, "worker": _WORKER}
    TOOLS = TOOLS

    def __init__(self, container: Any, user: str, *, side: str, draft: dict[str, Any], language: str = "te", here: Optional[dict[str, Any]] = None,
                 shops: Optional[Callable[[str], list[dict[str, Any]]]] = None, exact: Optional[bool] = None) -> None:
        self.box, self.user, self.side, self.language = container, user, side, language
        self.here, self.shops, self.wrote, self.fee_now, self.unseen = here, shops or (lambda words: []), False, False, False
        self.stands = here if exact is not False else None  # where they really stand; a town picked by hand is only good to look near it
        self.exact, self.own, self.problem = exact is True, "", ""
        self.rd = _dispatch()
        self.jobs = self.rd._delivery().jobs(container)
        self.draft = dict(draft or {})
        self.job = self.load(self.draft.get("id") or "")

    # -------------------------------------------------------------- engine -> talk
    def engine(self) -> dict[str, Any]:
        job = self.jobs.get(self.job.get("id") or "")
        if job is None:
            raise JobError("Nothing is asked for yet.")
        return job

    def load(self, job_id: str) -> dict[str, Any]:
        raw = self.jobs.get(job_id) if job_id else None
        if raw is None or not raw.get("is_test") or (self.side == "customer" and raw["requester"] != self.user):
            return {**dt.new_job(), **{k: v for k, v in self.draft.items() if k != "id"}}
        return self.seen(self.rd._tick(self.box, raw))

    def again(self) -> dict[str, Any]:
        self.job = self.load(self.job.get("id") or self.draft.get("id") or "")
        return self.job

    def seen(self, e: dict[str, Any]) -> dict[str, Any]:
        """The engine's job as this person's talk knows it."""
        d, rd = e.get("details") or {}, self.rd
        t, status, mine = d.get("talk") or {}, e["status"], self.side == "customer"
        way = t.get("way") or ("visit" if e["kind"] == "home_service" else "ride" if e["kind"] in dj.RIDE_KINDS else "parcel")
        prices, limit = rd._prices(e) or {}, int((d.get("run") or {}).get("limit") or 0)
        job = {**dt.new_job(), "id": e["id"], "way": way, "what": d.get("item_description") or "", "worker_called": t.get("worker_called") or "", "from": (e.get("pickup") or {}).get("label", "") if way != "visit" else "",
               "to": (e.get("drop") or {}).get("label", ""), "km": float(e.get("distance_km") or 0) if way != "visit" else 0.0, "vehicle": d.get("fare_vehicle") or "", "fee": int(d.get("visit_fee") or 0),
               "pay": t.get("pay") or "", "cash_note": int(t.get("cash_note") or 0), "note": d.get("notes") or "", "said": list(t.get("said") or []), "paid": t.get("paid"), "old": self.draft.get("old") or [],
               "extra": [], "limit": limit, "troubles": list(t.get("troubles") or []), "fee_said": self.draft.get("fee_said") or 0}
        if prices:
            job["prices"] = {**prices, "p1": limit or prices["p1"], "p2": limit or prices["p1"], "p3": limit or prices["p1"]}
        assigned = e.get("partner_user") or ""
        if assigned and (mine or assigned == self.user):
            who = rd._person(self.box, e) or {}
            job["person"] = {**{k: who.get("name") or "ASKODOX" for k in ("te", "hi", "en")}, "stars": who.get("rating"), "km": self._km_of(e)}
            job["rupees"] = int(e.get("agreed_fare") or 0)
        if mine or assigned == self.user:
            job["name"] = t.get("name") or ""
        else:  # he was only asked, or gave it up: what was said and paid is between the customer and the one who comes
            job.update(said=[], troubles=[], paid=None)
        ended = {dj.PARTNER_ACCEPTED: "coming", dj.EN_ROUTE_PICKUP: "coming", dj.ARRIVED_PICKUP: "there", dj.ARRIVED_DROP: "at_end", dj.DELIVERED: "over", dj.CONFIRMED: "over",
                 dj.PICKED_UP: "working" if way == "visit" else "moving", dj.IN_TRANSIT: "working" if way == "visit" else "moving"}.get(status, "")
        if status == dj.CANCELLED:
            fee = next((f["amount"] for f in rd.safety(self.box).fees_of(customer=e["requester"]) if f["job_id"] == e["id"]), 0)
            job.update(stage="cancelled", cancelled={"by": "customer", "fee": int(fee)}, fee_due=bool(fee))
        elif ended:
            job["stage"] = ended
        self._searching(job, e, mine, assigned)
        self._estimates(job, e)
        if mine:
            self._for_the_customer(job, e)
        if (d.get("pay_when") or "") == "before" and way == "ride" and assigned and not job["paid"] and job["stage"] in ("coming", "there"):
            job["extra"].append("- this driver is paid when they get in")
        job["extra"] += [f"- trouble told by the {x['from']}: {x['words']}; somebody of ASKODOX looks at it" for x in job["troubles"][-2:] if x["from"] == self.side]
        return job

    def _km_of(self, e: dict[str, Any]) -> float:
        return float(next((o.get("distance_km") for o in e.get("offered") or [] if o["partner_id"] == e.get("partner_id")), 0) or 0)

    def _searching(self, job: dict[str, Any], e: dict[str, Any], mine: bool, assigned: str) -> None:
        run = self.rd.dispatcher(self.box).get("network", e["id"]) or {}
        asked = run.get("asked") or []
        if not mine:
            if assigned == self.user:
                return
            ids = set(self.rd._delivery()._my_partner_ids(self.box, self.user))
            entry = next((a for a in asked if a["id"] in ids), None) if e["status"] == dj.PARTNER_SEARCH else None
            job["stage"], job["fact"] = "", "this work is not open for him any more (his time was over, or somebody else has it)"
            if entry and entry["state"] == "waiting":
                first = self.rd.his_first_amount(self.box, e, self.user) or 0
                left = int((datetime.fromisoformat(entry["until"]) - self.rd.dispatcher(self.box).clock()).total_seconds())
                job.update(stage="finding", seconds=max(0, left), person={**{k: "" for k in ("te", "hi", "en")}, "stars": None, "km": float(entry.get("km") or 0)},
                           fact="it is offered to him now and waits for his answer")
                if job["prices"]:
                    job["prices"] = {**job["prices"], "p1": first, "p2": first, "p3": first}
            elif entry and entry["state"] == "quoted":
                job.update(stage="quoted", wants=int(entry["amount"] or 0), fact="the customer is being asked about his amount")
            return
        if e["status"] in (dj.REQUESTED, dj.PARTNER_SEARCH):
            quotes = sorted((a for a in asked if a["state"] == "quoted"), key=lambda a: float(a["amount"] or 0)) if run.get("state") == "quoting" else []
            if quotes:
                q = quotes[0]
                job.update(stage="quoted", wants=int(q["amount"]), who=q["id"], person={**{k: q.get("label") or "" for k in ("te", "hi", "en")}, "stars": q.get("rating"), "km": float(q.get("km") or 0)})
            else:
                job.update(stage="finding", fact=f"the people near by are being asked ({len(asked)} so far), nobody has taken it yet")
        elif e["status"] in (dj.NEEDS_PARTNER, dj.NEEDS_CONFIGURATION):
            if e.get("retry_until"):
                job.update(stage="finding", looking=True, fact="everybody near who is free was asked and nobody took it; you go on looking for some minutes and tell them at once")
            else:
                may = not ((e.get("details") or {}).get("talk") or {}).get("no_wait")
                job.update(stage="nobody", may_wait=may, fact="nobody near by is free or took it; " + (
                    "the paper on their screen asks whether you go on looking for ten minutes" if may else "you have stopped looking" + ("; buttons to open other apps are on their screen" if self.apps(job, e) else "")))

    def _estimates(self, job: dict[str, Any], e: dict[str, Any]) -> None:
        if job["way"] != "visit":
            return
        # an estimate that still waits counts only from the one who comes now, not from one who gave the work up
        near = self.side == "customer" or (e.get("partner_user") or "") == self.user
        rows = [r for r in visits(self.box).of(e["id"]) if near and (r["state"] != "open" or r["worker"] == (e.get("partner_user") or ""))]
        job["agreed"] = [x for r in rows if r["state"] == "yes" for x in r["lines"]]
        if rows:
            job["work"] = {"found": rows[-1]["found"], "lines": rows[-1]["lines"], "state": rows[-1]["state"], "id": rows[-1]["id"]}

    def _for_the_customer(self, job: dict[str, Any], e: dict[str, Any]) -> None:
        key = f"network:{e['id']}"
        for name, point in (("from", e.get("pickup") or {}), ("to", e.get("drop") or {})):  # asked for once more: the same points
            job[f"{name}_at"] = {"words": job[name], "label": "", "lat": point.get("latitude"), "lng": point.get("longitude")}
        if e["status"] in dj.CANCELLABLE:
            job["cancel_costs"] = self.rd.fee_for(self.box, e)
        if e["status"] not in self.rd.LIVE:
            return
        proofs = self.rd.trips(self.box).proofs(key)
        waiting = {s: p["otp"] for s, p in proofs.items() if not p["done"]}
        if job["way"] == "ride":
            job["code"] = waiting.get("pickup") or ""
        elif job["way"] == "parcel":
            job["code"], job["code_first"] = waiting.get("drop") or "", waiting.get("pickup") or ""
        if job["stage"] in ("coming", "moving"):
            eta = self.rd.trips(self.box).eta(key, self.rd._heading(e["status"]))
            job["minutes"] = max(1, round(eta["minutes"])) if eta and eta.get("minutes") is not None else 0

    # ------------------------------------------------------------- shown and told
    def sides(self, job: dict[str, Any], language: str) -> list[dict[str, str]]:
        return [{"id": self.side, "words": dt.worker_name(job, language) if self.side == "worker" else dt.SIDE_NAMES["customer"].get(language, "Customer")}]

    def guide(self, job: dict[str, Any], side: str, language: str) -> None:
        return None

    def waits(self, job: dict[str, Any], side: str) -> str:
        return dt.waits(job, side)

    def news(self, job: dict[str, Any], side: str, first: bool) -> str:
        return dt.news(job, side, first)

    def wrong_words(self, reply: str, job: dict[str, Any], side: str, known: str, language: str, danger: str) -> str:
        return dt.wrong_words(reply, job, side, known, language, danger)

    def job_words(self, job: dict[str, Any], side: str, language: str) -> str:
        out = [dt.job_words(job, side, language)]
        for which, name in (job.get("no_pin") or {}).items():
            out.append(f"- NOT found on the map: {which} ({name}). They mark it with the map button on their screen, or name the town with it")
        if side == "customer" and job.get("limit") and not job["rupees"]:
            out.append(f"- they said yes to ₹{job['limit']}; more is never taken without their own yes")
        if side == "customer" and job.get("code_first") and job["stage"] in ("coming", "there"):
            out.append(f"- the number THEY tell him when he picks it up: {job['code_first']}")
        return "\n".join([*out, *(job.get("extra") or [])])

    def papers(self, job: dict[str, Any], side: str, language: str) -> list[dict[str, Any]]:
        te, out = language == "te", dt.papers(job, side, language)
        word = lambda a, b: a if te else b  # noqa: E731
        for p in out:
            p["card"] = card_of(job, p["which"])
            if p["which"] == "offer":
                p["rows"] = [{**r, "right": f"₹{job['prices']['p1']}"} if " · ₹" in r["right"] else r for r in p["rows"]]
                p["note"] = word(f"అవును అంటే ₹{job['prices']['p1']}. వేరే రేటు కావాలంటే చెప్పండి (₹{job['prices']['minimum']} నుంచి ₹{job['prices']['max']}).", f"Yes = ₹{job['prices']['p1']}. Say it if you want another rate (₹{job['prices']['minimum']} to ₹{job['prices']['max']}).")
            if p["which"] == "slip":
                for key, a, b in (("from_at", "మ్యాప్‌లో (నుంచి)", "On the map (from)"), ("to_at", "మ్యాప్‌లో", "On the map")):
                    at = job.get(key) or {}
                    if at.get("label") and at["label"] != at.get("words"):
                        p["rows"].append({"left": word(a, b), "right": at["label"]})
                if side == "customer" and job.get("code_first") and job["stage"] in ("coming", "there"):
                    p["rows"].append({"left": word("తీసుకునేటప్పుడు మీరు చెప్పే నంబర్", "The number to tell at pick-up"), "right": job["code_first"]})
        if side == "customer" and (job.get("may_wait") or job.get("looking")):
            out.insert(0, {"which": "retry", "id": "retry", "card": card_of(job, "retry"), "place": "ASKODOX", "state": "open" if job.get("may_wait") and job["stage"] == "nobody" else "done", "rows": [],
                           "title": word("ఇంకో 10 నిమిషాలు వెతకమంటారా?", "Shall I look for 10 more minutes?") if job["stage"] == "nobody" else word("ఇంకా వెతుకుతున్నాను", "Still looking"),
                           "note": word("ఎవరైనా దొరకగానే వెంటనే చెప్తాను. ఎప్పుడైనా వద్దు అనొచ్చు.", "I will tell you as soon as somebody takes it. You can stop it any time.")})
        return out

    def apps(self, job: dict[str, Any], e: Optional[dict[str, Any]] = None) -> list[dict[str, Any]]:
        if job.get("may_wait") or job.get("looking") or not (e or job["stage"] == "nobody"):
            return []
        e = e or self.engine()
        return outside_apps.buttons(e["kind"], e.get("pickup") or {}, e.get("drop") or {})

    def pay(self, job: dict[str, Any]) -> Optional[dict[str, Any]]:
        """Online money goes straight to the one who came (his own UPI, when he saved it)."""
        if self.side != "customer" or not job.get("id") or job["paid"] or job["pay"] != "online" or job["stage"] != "at_end" or not dt.due(job):
            return None
        link = self.rd._direct_pay(self.box, self.engine().get("partner_user") or "", dt.due(job), "ASKODOX", job["id"]).get("upi_link")
        return {"rupees": dt.due(job), "upi_link": link} if link else None

    # ------------------------------------------------------------------- places, road
    def _look_up(self, words: str, anchor: Optional[tuple[float, float]]) -> Optional[dict[str, Any]]:
        """The place of these words: never a whole town that came for something in it (owner's phone 2026-12-27: "railway station" became the middle of the town)."""
        from app.api.routes.discover import geocode_text

        maps, near = getattr(self.box, "google_maps_service", None), str((self.here or {}).get("label") or "")

        def right(at: Optional[dict[str, Any]], ours: bool = False) -> bool:
            if not at or at.get("latitude") is None or at.get("longitude") is None or anchor and dj._km(*anchor, float(at["latitude"]), float(at["longitude"])) > FAR_KM:
                return False
            if not _WHOLE_TOWN & set(at.get("types") or []):
                return True
            called = f"{at.get('label') or ''} {at.get('name') or ''}"  # a town only when they named the town and nothing in it; another script: only a single word
            return not ours and (len(_tokens(words)) == 1 if _indic(words) != _indic(called) else _tokens(words) <= _tokens(called))

        if near and near.casefold() not in words.casefold() and right(hit := geocode_text(maps, f"{words}, {near}").get("point"), ours=True):
            return hit
        if anchor:
            found = maps.search_places(words, latitude=anchor[0], longitude=anchor[1], radius_m=30000, limit=3) if maps is not None and getattr(maps, "enabled", False) else []
            if place := next((p for p in found if right(p)), None):
                address = _PLUS_CODE.sub("", place.get("address") or "")
                return {**place, "label": address if address.casefold().startswith(place["name"].casefold()) else ", ".join(x for x in (place["name"], address) if x)}
        hit = geocode_text(maps, words).get("point")
        return hit if right(hit) else None

    def _place(self, job: dict[str, Any], key: str) -> dict[str, Any]:
        """The place they named becomes a point on the map, near where they are; not found = they mark it themselves."""
        words, at = job[key], job.get(f"{key}_at") or {}
        if not words or at.get("words") == words:
            return job
        lost = {k: v for k, v in (job.get("no_pin") or {}).items() if k != key}
        if at.get("hand"):  # they put it on the map themselves
            if _tokens(words) <= _tokens(f"{at['words']} {at.get('label')}") or _own_words(words) and _own_words(at["words"]):
                return {**job, f"{key}_at": {**at, "words": words}, "no_pin": lost}  # the same place, said shorter
            if self.own and not join_talk.told_of(words, self.own):
                return {**job, key: at["words"], "no_pin": lost}  # nobody named another place just now: the model wrote it another way
        if (job.get("no_pin") or {}).get(key) == words:
            return {**job, f"{key}_at": None}  # looked for already
        other = job.get("to_at" if key == "from" else "from_at") or {}
        anchor = (float(self.here["lat"]), float(self.here["lng"])) if self.here else (other["lat"], other["lng"]) if other else None
        point = None if _own_words(words) else self._look_up(words, anchor)
        if point is None:
            return {**job, f"{key}_at": None, "no_pin": {**lost, key: words}}
        label = _PLUS_CODE.sub("", str(point.get("label") or ""))[:120]
        return {**job, f"{key}_at": {"words": words, "label": label, "lat": float(point["latitude"]), "lng": float(point["longitude"])}, "no_pin": lost}

    def stand_here(self, job: dict[str, Any]) -> dict[str, Any]:
        """A trip starts where they are, when the phone knows it exactly and nothing else was said."""
        if job["from"] and (job["from"] not in HERE.values() or job.get("from_at")) or job["way"] == "visit" or not self.exact or not self.here:
            return job
        words = HERE.get(self.language, HERE["en"])
        return {**job, "no_pin": {k: v for k, v in (job.get("no_pin") or {}).items() if k != "from"}, "from": words, "from_at": {"words": words, "label": self.here.get("label") or "", "lat": self.here["lat"], "lng": self.here["lng"]}}

    def tap(self, *, mark: str = "", place: Optional[dict[str, Any]] = None, name: str = "", swap: bool = False, vehicle: str = "", pay: str = "", way: str = "") -> str:
        """Something set with a finger on the trip card -> what was done, for the talk's own memory. The old slip is gone first: a yes is never for new pins at an old amount."""
        job = self.job
        if job.get("id") or self.side != "customer" or job.get("looking"):
            return ""
        new = {**job, "stage": "", "prices": None, "amounts": [], "slip_note": ""}  # the km stay with their road (`_road`)
        trip = job["way"] != "visit" or way in _FIRST_VEHICLE
        if trip:
            if way in _FIRST_VEHICLE and way != job["way"]:
                new.update(way=way, vehicle="", what="", trade="", fee=0)
            new["way"] = new["way"] or "ride"
            if vehicle in dt.VEHICLES[new["way"]]:
                new["vehicle"] = vehicle
            new["vehicle"] = new["vehicle"] or _FIRST_VEHICLE[new["way"]]
            new["pay"] = pay if pay in ("cash", "online") else new["pay"] or "cash"
            if new["pay"] == "online":
                new["cash_note"] = 0
            new = self.stand_here(new)
        if mark in ("from", "to") and place:
            # What they called it ("my home") stays beside the pin; a place chosen anew on the map is called as the map calls it.
            called = name or (job[mark] if (job.get("no_pin") or {}).get(mark) or (not job.get(f"{mark}_at") and job[mark]) else "") or str(place.get("label") or "")[:120] or "మ్యాప్‌లో పెట్టిన చోటు"
            new.update({mark: called, f"{mark}_at": {"words": called, "label": str(place.get("label") or "")[:120], "lat": place["lat"], "lng": place["lng"], "hand": True},
                        "no_pin": {k: v for k, v in (new.get("no_pin") or {}).items() if k != mark}})
        if swap and trip:
            lost, turned = new.get("no_pin") or {}, {"from": "to", "to": "from"}
            new.update({"from": new["to"], "to": new["from"], "from_at": new.get("to_at"), "to_at": new.get("from_at"), "no_pin": {turned[k]: v for k, v in lost.items()}})
        self.job, self.problem = new, ""
        if not self.lacks(new):
            try:
                self.job, _, _ = self.lay(new)
            except (HTTPException, JobError):
                self.problem = _line("same_spot", self.language)
        now = self.job
        return "; ".join(f"{k}: {now[k]}" for k in ("from", "to", "vehicle", "pay") if now[k])

    def trip(self) -> Optional[dict[str, Any]]:
        """What the trip card on their screen draws: both ends, the road, the vehicles with their amounts. None = no trip, or it is asked for already."""
        job = self.job
        if self.side != "customer" or job.get("id") or job.get("looking") or job["stage"] not in ("", "slip") or job["way"] not in ("", "ride", "parcel"):
            return None
        way, te, rows = job["way"] or "ride", self.language == "te", []
        end = lambda k: {"words": job[k], "label": (job.get(f"{k}_at") or {}).get("label") or "", "lat": (job.get(f"{k}_at") or {}).get("lat"), "lng": (job.get(f"{k}_at") or {}).get("lng")}  # noqa: E731
        if job.get("from_at") and job.get("to_at") and not self.problem:
            try:
                job = self._road(job)
                for v in dt.VEHICLES[way]:
                    p, job = self._numbers({**job, "way": way}, v)
                    rows.append({"id": v, "name": fares.VEHICLES[v]["te" if te else "en"], "rupees": p["p1"]})
                self.job = {**job, "way": self.job["way"]}
            except (HTTPException, JobError):
                rows, self.problem = [], _line("same_spot", self.language)
        info, slip = job.get("way_info") or {}, self.job["stage"] == "slip" and not self.problem
        return {"way": job["way"], "from": end("from"), "to": end("to"), "what": job["what"] if way == "parcel" else "", "km": job["km"] if rows else 0, "minutes": info.get("minutes") if rows else None,
                "line": info.get("line") or "" if rows else "", "vehicles": rows or [{"id": v, "name": fares.VEHICLES[v]["te" if te else "en"], "rupees": 0} for v in dt.VEHICLES[way]],
                "vehicle": job["vehicle"], "pay": job["pay"], "rupees": self.job["prices"]["p1"] if slip else 0, "open": slip, "card": card_of(self.job, "slip") if slip else "", "problem": self.problem,
                "needs": [k for k in ("from", "to") if not job.get(f"{k}_at")] + (["what"] if way == "parcel" and not job["what"] else []) + ([] if job["vehicle"] else ["vehicle"])}

    def lacks(self, job: dict[str, Any]) -> list[str]:
        way = job["way"]
        places = [("from", "from where"), ("to", "to where")] if way in ("ride", "parcel") else [("to", "where")]
        out = [] if way else ["what they need"]
        if way in ("parcel", "visit") and not job["what"]:
            out.append("what it is" if way == "parcel" else "what is to be done")
        for key, words in places if way else []:
            if not job[key]:
                out.append(words)
            elif not job.get(f"{key}_at"):
                out.append(f"the place {job[key]} was not found on the map: they mark it with the map button on their screen, or say the town with it")
        if way in ("ride", "parcel") and not job["vehicle"]:
            out.append("which vehicle")
        return out

    def _kind(self, job: dict[str, Any], vehicle: str) -> str:
        return "home_service" if job["way"] == "visit" else fares.VEHICLE_KIND[vehicle]

    def _road(self, job: dict[str, Any]) -> dict[str, Any]:
        a, b = job["from_at"], job["to_at"]
        pair = [a["lat"], a["lng"], b["lat"], b["lng"]]
        if job.get("road") == pair:
            return job
        if dj._km(*pair) < 0.05:
            raise JobError("Both places are the same spot. Ask kindly where it goes.")
        maps, km, route = getattr(self.box, "google_maps_service", None), 0.0, None
        try:
            route = maps.compute_route([{"latitude": a["lat"], "longitude": a["lng"]}, {"latitude": b["lat"], "longitude": b["lng"]}]) if maps is not None else None
            km = float((route or {}).get("distance_km") or 0)
        except Exception:
            km = 0.0
        info = {"minutes": (route or {}).get("duration_minutes") or None, "line": str((route or {}).get("encoded_polyline") or "")} if km else {}
        if len(info.get("line") or "") > 12000:
            info["line"] = ""  # a very long road: the card draws the straight line
        km = km or dj._km(*pair) * 1.3  # no road from the map: the straight line and a little more
        return {**job, "km": round(max(0.5, km), 1), "road": pair, "way_info": info, "rush": {}}

    def _numbers(self, job: dict[str, Any], vehicle: str) -> tuple[dict[str, Any], dict[str, Any]]:
        """The amounts of this vehicle on this road now, and the rush they were worked out from (kept: a slip does not change by itself)."""
        kind, rush = self._kind(job, vehicle), dict(job.get("rush") or {})
        if kind not in rush:
            at, partners = job["from_at"], [p for p in self.rd._test_partners(self.box) if kind in ((p.get("data") or {}).get("services") or [])]
            rush[kind] = self.rd.rush_near(self.box, kind, {"latitude": at["lat"], "longitude": at["lng"]}, self.user, partners)
        return fares.suggest(kind, job["km"], vehicle=vehicle, heat=rush[kind]["level"]) or {}, {**job, "rush": rush}

    def _visit_fee(self, job: dict[str, Any]) -> int:
        """Of the nearest worker who said his own; else staff's table; else the setting."""
        from app.services import platform_settings
        from app.services.owner_os import match_delivery

        at, workers = job["to_at"], [p for p in self.rd._test_partners(self.box) if dj.can_do(p, job.get("trade") or "")]
        near = match_delivery(workers, service="home_service", latitude=at["lat"], longitude=at["lng"])["independent"]
        for w in sorted(near, key=lambda w: w["distance_km"]):
            if own := self.rd.partner_visit_fee(self.box, self.rd._partner_user(self.box, w["id"])):
                return own
        rule = self.rd._delivery()._service_rule(self.box, "home_service", job["to"]) or {}
        said = max((float(rule.get(k) or 0) for k in ("fixed_fare", "base_fare", "minimum_fare")), default=0)
        return int(min(fares.VISIT_HIGHEST, max(fares.VISIT_LOWEST, said or platform_settings.get("demand.visit_fee"))))

    def lay(self, job: dict[str, Any]) -> tuple[dict[str, Any], str, str]:
        way = job["way"]
        if way == "visit":
            fee = self._visit_fee(job)
            new, p = {**job, "fee": fee, "km": 0.0}, fares.visit_prices(fee)
        else:
            new = self._road(job)
            p, new = self._numbers(new, job["vehicle"])
        one = p["p1"]
        new.update(stage="slip", prices={**p, "p2": one, "p3": one}, slip_note="")
        return new, (f"The slip is on their screen: ₹{one} " + ("for coming and looking, not charged on top when the work is done" if way == "visit" else f"for about {new['km']:g} km")
                     + ". Say it in one sentence and that they look and say yes; nobody takes more than this without their own yes."
                     + ("" if job["pay"] else " How they pay is not written: if they told it just now write it with `tell`, else ask it in the same breath.")), "slip"

    # ----------------------------------------------------------------------- the yes
    def take_yes(self, job: dict[str, Any], side: str) -> tuple[dict[str, Any], str, str]:
        paper = self.waits(job, side)
        try:
            return self._yes(job, side, paper)
        except (HTTPException, JobError, dj.DeliveryError) as error:
            why = _said(error) if isinstance(error, HTTPException) else str(error)
            return self.again() if job.get("id") else job, f"That was their yes, but it could not be done: {why} Say it kindly and what they can do.", paper

    def _yes(self, job: dict[str, Any], side: str, paper: str) -> tuple[dict[str, Any], str, str]:
        rd, box = self.rd, self.box
        if paper == "slip" and job["stage"] == "quoted":
            from app.services.dispatch import DispatchError

            try:
                rd._apply(box, job["id"], rd.dispatcher(box).choose("network", job["id"], job["who"]))
            except DispatchError:
                raise JobError("he is not waiting any more; you go on asking the others.") from None
            self.wrote = True
            return self.again(), f"That was their yes to ₹{job['wants']}: he comes. Tell who, and the number to tell him if there is one.", "slip"
        if paper == "slip":
            return self._book(job)
        if paper == "retry":
            self.jobs.talk(job["id"], lambda t: t.pop("no_wait", None))
            rd.keep_looking(box, job["id"])
            self.wrote = True
            return self.again(), "That was their yes: you go on looking for ten minutes and tell them at once when somebody takes it. They can stop it any time.", "retry"
        if paper == "work":
            return self._work_yes(job)
        if paper == "offer":
            return self._takes("accept", None)
        raise JobError("No paper waits.")

    def _book(self, job: dict[str, Any]) -> tuple[dict[str, Any], str, str]:
        rd, way = self.rd, job["way"]
        start, end, one = job["to_at"] if way == "visit" else job["from_at"], job["to_at"], job["prices"]["p1"]
        kind = self._kind(job, job["vehicle"])
        point = lambda at, words: rd.Point(label=((at.get("label") or "మ్యాప్‌లో పెట్టిన చోటు") if words in HERE.values() else words)[:160], latitude=at["lat"], longitude=at["lng"])  # noqa: E731
        body = rd.RequestBody(kind=kind, vehicle=job["vehicle"], pickup=point(start, job["to"] if way == "visit" else job["from"]), drop=point(end, job["to"]), item=job["what"][:200], notes=job["note"][:300])
        run = {"limit": one, "offer_seconds": rd.OFFER_SECONDS_FOR.get(kind, 20), "quote_seconds": rd.CUSTOMER_SECONDS}
        kept: dict[str, Any] = {"run": run, "talk": {k: job[k] for k in ("way", "worker_called", "name", "pay", "cash_note") if job[k]}}
        if way == "visit":
            kept.update(visit_fee=one, trade=job.get("trade") or "")
        e = rd.open_request(self.box, self.user, body, matching=True, is_test=True, road_km=job["km"] or None, heat=(job.get("rush") or {}).get(kind), kept=kept, run=run)
        self.wrote, self.draft = True, {"id": e["id"], "old": job["old"]}
        self.job = self.load(e["id"])
        if self.job["stage"] == "nobody":
            return self.job, "That was their yes, but nobody near by is free now. Say it honestly and be sorry; the paper asks whether you go on looking for ten minutes.", "retry"
        return self.job, "That was their yes: the people near by are being asked now, nobody has taken it yet. Say so in a few words and that you tell them who comes.", "slip"

    def _work_yes(self, job: dict[str, Any]) -> tuple[dict[str, Any], str, str]:
        e, key = self.engine(), f"network:{job['id']}"
        if not visits(self.box).answer(job["work"]["id"], self.user, True):
            raise JobError("the worker has just changed it; they look at the new one.")
        self.wrote = True
        self.jobs.talk(e["id"], lambda t: t.update(work_ok=True))
        if e["status"] == dj.ARRIVED_PICKUP:
            trips = self.rd.trips(self.box)
            trips.prove(key, "pickup", otp=trips.proofs(key)["pickup"]["otp"])  # the customer's own yes stands for their number
            self.jobs.advance(e["id"], partner_user=e["partner_user"], to=dj.PICKED_UP)
        self._tell_other(e, "కస్టమర్ సరే అన్నారు · The customer said yes", "work_yes:" + job["work"]["id"])
        return self.again(), "That was their yes to the work: he starts. Say so in a few words.", "work"

    # ------------------------------------------------------------------------ the no
    def take_no(self, job: dict[str, Any], side: str) -> tuple[dict[str, Any], str]:
        paper, rd = self.waits(job, side), self.rd
        if paper == "slip" and job["stage"] == "slip":
            self.job = {**job, "stage": ""}
            return self.job, "They do not say yes to the slip. Ask kindly what to change, or let it be."
        if paper == "slip":
            from app.services.dispatch import DispatchError

            try:
                rd._apply(self.box, job["id"], rd.dispatcher(self.box).refuse("network", job["id"], job["who"]))
            except DispatchError:
                pass
            self.wrote = True
            return self.again(), "They do not want that amount: the others go on being asked. Say so in a few words."
        if paper == "retry":
            self.jobs.talk(job["id"], lambda t: t.update(no_wait=True))
            self.wrote = True
            return self.again(), "You do not go on looking. " + ("Buttons for other apps lie on their screen; the price there is theirs." if self.apps(self.job) else "They tell you when they need it again.")
        if paper == "work":
            e = self.engine()
            if not visits(self.box).answer(job["work"]["id"], self.user, False):
                raise JobError("The worker has just changed it: they look at the new one.")
            self.wrote = True
            if e["status"] == dj.ARRIVED_PICKUP:
                self.jobs.looked_only(e["id"], partner_user=e["partner_user"])
            self._tell_other(e, "కస్టమర్ వద్దన్నారు · The customer said no", "work_no:" + job["work"]["id"])
            new = self.again()
            return new, "They do not want the additional part: the work goes on without it." if new["agreed"] else f"They do not want the work: only the coming is paid, ₹{dt.due(new)}. No persuading."
        if paper == "offer":
            self._answer("decline", None)
            return self.again(), "He does not take it. Thank him without a reproach; somebody else is asked."
        raise JobError("No paper waits for their answer now.")

    def _answer(self, how: str, rupees: Optional[int]) -> str:
        body = self.rd.AnswerBody(answer=how, amount=rupees, reason="busy" if how == "decline" else "")
        try:
            _, state = self.rd.answer_offer(self.box, self.user, self.job["id"], body)
        except HTTPException as error:
            detail = error.detail if isinstance(error.detail, dict) else {}
            raise JobError({"not_asked": "his time for it was over, somebody else is asked now.", "taken": "somebody else has taken it already.",
                            "location_consent": "he must first agree, on the page where he goes online, that his place is shared during a trip."}.get(detail.get("code", ""), _said(error))) from None
        self.wrote = True
        return state

    def _takes(self, how: str, rupees: Optional[int]) -> tuple[dict[str, Any], str, str]:
        self._answer(how, rupees)
        new = self.again()
        if new["stage"] == "quoted":
            return new, f"₹{new['wants']} is more than the customer said yes to: they are asked now. Tell him to wait a moment.", ""
        if new["stage"] == "coming":
            return new, dt._go(new), "offer"
        raise JobError("somebody else has taken it already.")

    # --------------------------------------------------------------------- the tools
    def act(self, name: str, given: dict[str, Any], job: dict[str, Any], side: str, known: str, language: str, own: str, waited: str = "") -> tuple[dict[str, Any], str, str]:
        given = dt._without_blanks(given)
        self.job = job
        tool = getattr(self, f"_do_{name}", None)
        if tool is None or name not in {t["name"] for t in TOOLS[side]}:
            raise JobError("There is no such thing to do.")
        try:
            return tool(given, job, known, own, waited)
        except HTTPException as error:
            raise JobError(_said(error)) from None
        except dj.DeliveryError as error:
            raise JobError(str(error)) from None

    # --- the customer
    def _do_tell(self, given: dict[str, Any], job: dict[str, Any], known: str, own: str, waited: str) -> tuple[dict[str, Any], str, str]:
        if job.get("looking"):
            raise JobError("You are still looking for the last one. They want something else: first `keep_looking` with on false.")
        if given.get("way") not in WAYS:
            raise JobError("Things from a shop go with `find_shop`.")
        for key, flag in (("from", "from_here"), ("to", "to_here")):
            if given.get(key) and _own_words(str(given[key])) and (given.get(flag) is True or not _MINE.fullmatch(str(given[key]).strip())):
                given = {**{k: v for k, v in given.items() if k != key}, flag: True}  # "here" is no name of a place
        if job["way"] and not job.get("id") and "visit" in (job["way"], given["way"]) and job["way"] != given["way"]:
            job = {**job, "from": "", "to": "", "from_at": None, "to_at": None, "no_pin": {}, "road": None, "way_info": {}, "rush": {}}  # a repair is not where a ride was to go
        plain = {k: v for k, v in given.items() if k not in ("km", "visit_fee", "when", "from_here", "to_here", "trade")}
        clean = {**job, "km": 0.0, "fee": 0, "prices": None, **({"stage": ""} if job["stage"] == "slip" else {})}
        new, told, _ = dt.act("tell", plain, clean, "customer", known, self.language, own, "")
        if new["stage"] in ("over", "cancelled"):
            return job, told, ""
        self.own, fresh = own, job["stage"] in ("over", "cancelled", "nobody")
        keep = {k: job.get(k) for k in ("from_at", "to_at", *(() if fresh else ("no_pin", "road", "way_info", "rush")))}
        new = {**{k: v for k, v in new.items() if k in dt.new_job()}, **{k: v for k, v in keep.items() if v}, "stage": "", "fee": 0, "km": job["km"] if keep.get("road") else 0.0, "amounts": job.get("amounts") or []}
        if new["way"] == "visit":
            new["from"] = ""
            new["trade"] = given["trade"] if given.get("trade") in dj.TRADES else "" if fresh else job.get("trade") or ""
        for key, flag in (("from", "from_here"), ("to", "to_here")):
            put, said_here = (new.get(f"{key}_at") or {}).get("hand"), _HERE_SAID.search(own or "")
            if given.get(flag) is True and self.stands and (not put or said_here):
                words = HERE.get(self.language, HERE["en"])
                new.update({key: words, f"{key}_at": {"words": words, "label": self.stands.get("label") or "", "lat": self.stands["lat"], "lng": self.stands["lng"]}})
            elif given.get(flag) is True and not given.get(key) and not (new.get(f"{key}_at") or {}).get("hand") and (new["way"] != "visit" or key == "to"):  # their phone does not tell where they are: the map button comes
                new[key], new[f"{key}_at"] = HERE.get(self.language, HERE["en"]), None
        for key in ("from", "to") if new["way"] != "visit" else ("to",):
            new = self._place(new, key)
        self.draft = {"old": new["old"]} if fresh else self.draft
        if lacks := self.lacks(new):
            return new, f"Written. Before the slip it still needs: {lacks[0]}." + (" They asked a price or do not know the vehicle: `prices`." if lacks[0] == "which vehicle" else ""), ""
        new, told, paper = self.lay(new)
        return new, "Written. " + told, paper

    def _do_lay_slip(self, given: dict[str, Any], job: dict[str, Any], known: str, own: str, waited: str) -> tuple[dict[str, Any], str, str]:
        if job.get("id"):
            raise JobError("It is asked for already.")
        if waited == "slip" and job["stage"] == "slip":
            raise JobError("The slip lies there already. If they agree to it: `answer` with yes. If they want something changed: `tell`.")
        if lacks := self.lacks(job):
            raise JobError(f"THE JOB has not: {'; '.join(lacks)}.")
        return self.lay(job)

    def _do_prices(self, given: dict[str, Any], job: dict[str, Any], known: str, own: str, waited: str) -> tuple[dict[str, Any], str, str]:
        if job.get("id") and job["stage"] not in ("over", "cancelled", "nobody"):
            raise JobError("It is asked for already, at the amount in THE JOB.")
        missing = [x for x in self.lacks({**job, "vehicle": "x", "what": job["what"] or "x"})]
        if job["way"] not in ("ride", "parcel") or missing:
            raise JobError("First: " + (missing[0] if missing else "a ride or a parcel with its two places, with `tell`") + ".")
        new, out = self._road(job), []
        for v in dt.VEHICLES[new["way"]]:
            p, new = self._numbers(new, v)
            out.append((v, p["p1"]))
        words = "; ".join(f"{fares.VEHICLES[v]['te' if self.language == 'te' else 'en']}: ₹{n}" for v, n in out)
        return {**new, "amounts": [n for _, n in out]}, f"About {new['km']:g} km. {words}. Plain numbers: tell them and let them choose.", ""

    def _do_find_shop(self, given: dict[str, Any], job: dict[str, Any], known: str, own: str, waited: str) -> tuple[dict[str, Any], str, str]:
        words = st._text(given.get("words"), 120)
        found = self.shops(words) if len(words) > 1 else []
        if not found:
            return job, "No shop on ASKODOX has that or is called so now. Say it honestly; they may name another shop or thing.", ""
        doors = [{"id": s["code"], "words": s["name"], "route": "/shopkeeper-talk?code=" + quote(s["code"], safe="")} for s in found[:4]]
        return {**job, "doors": doors}, "On their screen as buttons now: " + "; ".join(s["name"] + (f" ({s['has']})" if s.get("has") else "") + (f", {s['where']}" if s.get("where") else "") for s in found[:4]) + ". They open one and order with that shop's own seller.", ""

    def _do_other_door(self, given: dict[str, Any], job: dict[str, Any], known: str, own: str, waited: str) -> tuple[dict[str, Any], str, str]:
        te = self.language == "te"
        door = {"join": {"id": "join", "words": "పనిలో చేరండి" if te else "Join to work", "route": "/me/join-partner"},
                "insurance": {"id": "insurance", "words": "ఇన్సూరెన్స్ సలహా" if te else "Insurance advice", "route": "/shopkeeper-talk"}}.get(str(given.get("to")))
        if door is None:
            raise JobError("There is no such page.")
        return {**job, "doors": [door]}, "The button is on their screen. " + ("The papers are asked there and checked by ASKODOX staff; until then no work comes." if given["to"] == "join" else "Say in a few words that they ask there."), ""

    def _do_change(self, given: dict[str, Any], job: dict[str, Any], known: str, own: str, waited: str) -> tuple[dict[str, Any], str, str]:
        if not job.get("id"):
            if given.get("cancel") is True:
                return {**job, "stage": ""}, "Nothing was asked for yet: it is simply left. Nothing is to be paid.", ""
            return self._do_tell({"way": job["way"], **{k: v for k, v in given.items() if k in ("pay", "cash_note", "note")}}, job, known, own, waited)
        if job["stage"] in ("over", "cancelled"):
            raise JobError("It is over already. Something is wrong with it: `trouble`. Something new: `tell`.")
        if given.get("cancel") is True:
            return self._cancel(job, given.get("why") if given.get("why") in ("not_needed", "late", "driver_asked") and job["way"] == "ride" else "")
        note, words = dt._noted(st._text(given.get("note"), 200), known), []
        keep: dict[str, Any] = {}
        if given.get("pay") in ("cash", "online") and not job["paid"]:
            keep["pay"] = given["pay"]
            words.append({"cash": "క్యాష్ ఇస్తారు / pays in cash", "online": "ఆన్‌లైన్‌లో ఇస్తారు / pays online"}[given["pay"]])
        if given.get("cash_note") and not job["paid"]:
            keep.update(cash_note=dt._amount(given["cash_note"], known, 20000), pay="cash")
            words.append(f"₹{keep['cash_note']}")
        if note:
            words.append(note)
        if not words:
            raise JobError("What changes? Another place or vehicle: it is cancelled and asked for anew.")
        self.jobs.talk(job["id"], lambda t: t.update(keep))
        if note:
            self.jobs.set_details(job["id"], notes="; ".join(x for x in (job["note"], note) if x)[:300])
        self._word("customer", "; ".join(words))
        return self.again(), "Changed; the one who comes sees it.", ""

    def _cancel(self, job: dict[str, Any], why: str = "") -> tuple[dict[str, Any], str, str]:
        if job["stage"] not in ("finding", "quoted", "nobody", "coming", "there"):
            raise JobError("It is on its way or being done already and cannot be called back. If something is wrong use `trouble`; on a ride they may tell the driver to stop and get out.")
        owed = self.rd.cancel_owed(self.box, self.engine(), why)
        if owed and (job.get("fee_said") != owed or self.fee_now):
            self.fee_now = True
            return {**job, "fee_said": owed}, f"NOT cancelled yet: he has started already, ₹{owed} is for him if they cancel now. Say that kindly and ask whether they still want to cancel; after their yes: `change` with cancel once more.", ""
        self.jobs.set_retry(job["id"], None)
        self.rd.cancel_trip(self.box, self.user, job["id"], self.rd.ReasonBody(reason="", accept_fee=True, why=why))
        self.wrote = True
        return self.again(), "Cancelled, the other one hears it. " + (f"₹{owed} is for him: they give it to him directly. Say it kindly." if owed else "Nothing is to be paid.") + (" The driver told them to cancel: say kindly that they must not get into that vehicle now, nobody at home could see it; in danger 112." if why == "driver_asked" else ""), ""

    def _do_answer(self, given: dict[str, Any], job: dict[str, Any], known: str, own: str, waited: str) -> tuple[dict[str, Any], str, str]:
        paper = self.waits(job, self.side)
        if not paper:
            raise JobError("No paper waits for their answer now.")
        rupees, p = st._int(given.get("rupees")), job.get("prices") or {}
        if paper == "offer" and paper == waited and p:
            if not (rupees > 0 and dt.said(rupees, known)):  # "130 and I come" is an amount, not a question (real model 2026-12-26)
                named = {n for n in (int(x) for x in re.findall(r"\d{2,5}", own.translate(st._DIGITS))) if p["minimum"] <= n <= p["max"] and n != p["p1"]}
                if len(named) == 1 and not getattr(self, "asked_amount", False):
                    self.asked_amount = True  # once: it may be something else he counted
                    raise JobError(f"They said {next(iter(named))}: if that is the amount they come for, `answer` again with rupees. If it is something else, `answer` again as before.")
            else:
                return self._takes("quote", rupees)
        if given.get("says") == "asks":
            return job, "Then answer them, or write what they told with the other tools. The paper still waits.", ""
        if given.get("says") == "no":
            new, told = self.take_no(job, self.side)
            return new, told, ""
        if paper != waited or self.unseen:
            raise JobError("They have not seen this paper yet when they spoke: show it, then wait for their word.")
        return self._yes(job, self.side, paper)

    def _do_keep_looking(self, given: dict[str, Any], job: dict[str, Any], known: str, own: str, waited: str) -> tuple[dict[str, Any], str, str]:
        if given.get("on") is True and job["stage"] == "nobody":
            return self._yes(job, "customer", "retry")
        if given.get("on") is False and job.get("id") and job["stage"] in ("finding", "quoted", "nobody"):
            if not job.get("looking") and job["stage"] != "nobody":
                return self._cancel(job)
            self.jobs.set_retry(job["id"], None)
            self.jobs.talk(job["id"], lambda t: t.update(no_wait=True))
            self.wrote = True
            return self.again(), "You have stopped looking." + (" Buttons for other apps lie on their screen; the price there is theirs." if self.apps(self.job) else ""), ""
        raise JobError("That does not fit where the job stands: " + dt.fact(job))

    def _do_stars(self, given: dict[str, Any], job: dict[str, Any], known: str, own: str, waited: str) -> tuple[dict[str, Any], str, str]:
        if job["stage"] != "over":
            raise JobError("It is not over yet.")
        stars = min(5, max(1, st._int(given.get("stars"), 5)))
        self.rd.rate_trip(self.box, self.user, job["id"], self.rd.RateBody(stars=stars))
        self.wrote = True
        return {**self.again(), "stars": stars}, "Written. Thank them in a few words; with few stars ask what went wrong.", ""

    # --- both
    def _do_pass_word(self, given: dict[str, Any], job: dict[str, Any], known: str, own: str, waited: str) -> tuple[dict[str, Any], str, str]:
        words = st._text(given.get("words"), 300)
        if not words:
            raise JobError("What shall be told?")
        if not (job.get("id") and job["rupees"]) or job["stage"] in ("over", "cancelled"):
            raise JobError("Nobody comes now who could hear it. Write it as a note with `tell`." if self.side == "customer" else "No work of his is open now.")
        plain = re.sub(r"\s", "", words.translate(st._DIGITS))
        if any(code and code in plain for code in (job["code"], job.get("code_first"))):
            raise JobError("Their number is told face to face only, never before. Tell them that kindly.")
        self._word(self.side, words)
        return self.again(), "It is told now. Say so in a few words.", ""

    def _do_trouble(self, given: dict[str, Any], job: dict[str, Any], known: str, own: str, waited: str) -> tuple[dict[str, Any], str, str]:
        words = st._text(given.get("words"), 300)
        if not words or not join_talk.told_of(words, known):
            raise JobError("Only what they told, in their words.")
        if not job.get("id") or not job["rupees"]:
            raise JobError("Nobody has come yet. What is the matter? A change goes with `change`.")
        want = st._text(given.get("want"), 200)
        self.jobs.report(subject_type="job", subject_id=job["id"], reporter=self.user, reason=words + (f" | wants: {want}" if want else ""))
        self.jobs.talk(job["id"], lambda t: t.update(troubles=[*(t.get("troubles") or []), {"from": self.side, "words": words}][-6:]))
        self.wrote = True
        return self.again(), "Written for a person of ASKODOX, who looks at it. Say that, promise no amount and no time.", ""

    # --- the one who comes
    def _do_moved(self, given: dict[str, Any], job: dict[str, Any], known: str, own: str, waited: str) -> tuple[dict[str, Any], str, str]:
        rd, now, way, stage = self.rd, given.get("now"), job["way"], job["stage"]
        code = re.sub(r"\D", "", str(given.get("code") or "").translate(st._DIGITS))
        told = code if code and re.search(rf"(?<!\d){code}(?!\d)", re.sub(r"(?<=\d)\s+(?=\d)", "", own.translate(st._DIGITS))) else ""

        def prove(step: str) -> None:
            if rd.trips(self.box).proved(f"network:{job['id']}", step):
                return
            if not told:
                raise JobError("He needs the number the customer has: he asks them and tells it to you.")
            from app.services.trip_live import TripError

            try:
                rd.trips(self.box).prove(f"network:{job['id']}", step, otp=told)
            except TripError:
                raise JobError("That is not the number. He asks the customer once more.") from None

        def step(to: str) -> None:
            rd.take_step(self.box, self.user, job["id"], to)
            self.wrote = True

        if now == "arrived" and stage == "coming":
            step(dj.ARRIVED_PICKUP)
            return self.again(), "Written, the customer hears it. " + {"ride": "The ride starts when he tells the customer's number.", "visit": "He looks at it and tells what it needs with the rupees.", "parcel": "The sender tells him a number when he takes it."}[way], ""
        if way == "visit" and now == "finished" and stage in ("there", "working"):
            if (job["work"] or {}).get("state") == "open":
                raise JobError("The customer has not answered yet what it costs. He waits for that.")
            if stage == "there":
                self.jobs.looked_only(job["id"], partner_user=self.user)
            else:
                self.jobs.advance(job["id"], partner_user=self.user, to=dj.IN_TRANSIT) if self.engine()["status"] == dj.PICKED_UP else None
                step(dj.ARRIVED_DROP)
            new = self.again()
            return new, f"₹{dt.due(new)} is to be paid now" + (" for the coming only." if not new["agreed"] else "."), ""
        if way == "visit":
            raise JobError("First he looks and tells what it needs (`found`), then the customer says yes, then he works." if stage == "there" else "That does not fit where the job stands: " + dt.fact(job))
        if now == "started" and stage in ("coming", "there"):
            prove("pickup")
            step(dj.PICKED_UP)
            step(dj.IN_TRANSIT)
            return self.again(), "Written. A good journey, in a few words." if way == "ride" else "Written: he has it and is on the way.", ""
        if now in ("at_the_door", "finished") and stage == "moving":
            step(dj.ARRIVED_DROP)
            job, stage = self.again(), "at_end"
        if stage == "at_end" and now == "at_the_door":
            return job, "Written." + ("" if job["paid"] else f" ₹{dt.due(job)} is to be paid now" + (f"; ₹{dt.change_back(job)} change for ₹{job['cash_note']}" if dt.change_back(job) else "") + "."), ""
        if stage == "at_end" and now == "finished":
            if way == "parcel":
                if told:
                    prove("drop")
                if not job["paid"]:
                    return self.again(), f"First the money, then it is handed over: ₹{dt.due(job)}. If he said just now that it came, write it with `paid` now; else ask him if it came, cash or online.", ""
                prove("drop")
            elif not job["paid"]:
                return job, f"Arrived. ₹{dt.due(job)} is to be paid now: did it come, cash or online?", ""
            step(dj.DELIVERED)
            return self.again(), "It is done. Thank him.", "bill"
        raise JobError("That does not fit where the job stands: " + dt.fact(job))

    def _do_found(self, given: dict[str, Any], job: dict[str, Any], known: str, own: str, waited: str) -> tuple[dict[str, Any], str, str]:
        if job["way"] != "visit" or job["stage"] not in ("there", "working"):
            raise JobError("That is written when the worker is there and has looked.")
        lines = [{"name": n, "rupees": dt._amount(x.get("rupees"), known)} for x in given.get("lines") or [] if isinstance(x, dict) and (n := st._text(x.get("name"), 80))][:8]
        if not lines or any(not x["rupees"] for x in lines):
            raise JobError("Each part or the labour with its rupees, as he said. Ask only for the one that is missing.")
        e = self.engine()
        made, total = visits(self.box).write(e, st._text(given.get("found"), 200), lines), sum(x["rupees"] for x in lines)
        self.wrote = True
        self._tell_other(e, f"పనికి ₹{total} · The work costs ₹{total}", "work:" + made, "అవును / కాదు చెప్పండి · Say yes or no")
        return self.again(), f"Together ₹{total}; the customer is asked now. Nothing is done before their yes: tell him to wait a moment.", "work"

    def _do_paid(self, given: dict[str, Any], job: dict[str, Any], known: str, own: str, waited: str) -> tuple[dict[str, Any], str, str]:
        by, way = "online" if given.get("by") == "online" else "cash", job["way"]
        if job["stage"] == "cancelled" and job.get("fee_due"):
            fee = next((f for f in self.rd.safety(self.box).fees_of(partner_user=self.user) if f["job_id"] == job["id"]), None)
            if fee is None:
                raise JobError("Nothing is open.")
            self.rd.safety(self.box).settle(fee["id"], self.user, "paid")
            return self.again(), f"The ₹{fee['amount']} is written. Thank him.", ""
        if job["paid"]:
            raise JobError("It is paid already.")
        if job["stage"] != "at_end" and not (way != "visit" and dt.after(job, "there")):
            raise JobError("Money comes at the end: not before the place is reached or the work is finished.")
        amount, cash = dt.due(job), st._int(given.get("given")) if by == "cash" else 0
        if not dt.said(cash, own):  # a note nobody named (the model takes it from the slip) never holds up "he gave cash"
            cash = 0
        if cash and cash < amount:
            raise JobError(f"₹{amount} is due, ₹{cash} is less. Tell him and ask how the rest comes.")
        e = self.engine()
        self.jobs.talk(job["id"], lambda t: t.update(paid={"by": by, "rupees": amount, "given": cash}, pay=by))
        self.wrote = True
        done = job["stage"] == "at_end" and (way != "parcel" or self.rd.trips(self.box).proved(f"network:{job['id']}", "drop"))
        if done:
            self.rd.take_step(self.box, self.user, job["id"], dj.DELIVERED)
        self._tell_other(e, f"₹{amount} ఇచ్చినట్టు రాశారు · Written as paid: ₹{amount}", "paid")
        new = self.again()
        back = dt.change_back(new)
        return new, f"Paid: ₹{amount}." + (f" He gives ₹{back} back." if back else "") + (" It is over: thank him." if done else " Now he asks the one who receives it for the number and hands it over." if way == "parcel" and job["stage"] == "at_end" else ""), "bill"

    def _do_gives_up(self, given: dict[str, Any], job: dict[str, Any], known: str, own: str, waited: str) -> tuple[dict[str, Any], str, str]:
        if not job["rupees"] or job["stage"] not in ("coming", "there"):
            raise JobError("He is at it already, or it is not his; if something is wrong use `trouble`.")
        self.rd.release_trip(self.box, self.user, job["id"], st._text(given.get("why"), 120))
        self.wrote = True
        return self.again(), "Somebody else is asked now; nobody pays for it. Thank him kindly.", ""

    def _do_my_rate(self, given: dict[str, Any], job: dict[str, Any], known: str, own: str, waited: str) -> tuple[dict[str, Any], str, str]:
        rupees = dt._amount(given.get("rupees"), known)
        if not fares.VISIT_LOWEST <= rupees <= fares.VISIT_HIGHEST:
            raise JobError(f"Between ₹{fares.VISIT_LOWEST} and ₹{fares.VISIT_HIGHEST} for coming and looking. Tell him kindly.")
        self.rd.keep_visit_fee(self.box, self.user, rupees)
        self.wrote = True
        return {**self.again(), "amounts": [rupees]}, f"Written: from the next work on he takes ₹{rupees} for coming and looking.", ""

    # ------------------------------------------------------------------ between the two
    def _word(self, side: str, words: str) -> None:
        other = "worker" if side == "customer" else "customer"
        self.jobs.talk(self.job["id"], lambda t: t.update(said=[*(t.get("said") or []), {"from": side, "to": other, "words": words, "told": False}][-12:]))
        self.wrote = True
        self._tell_other(self.engine(), "మీకు ఒక మాట చెప్పారు · A word for you", "word:" + uuid.uuid4().hex[:8])

    def _tell_other(self, e: dict[str, Any], title: str, key: str, body: str = "") -> None:
        other = e.get("partner_user") if self.side == "customer" else e["requester"]
        self.rd._push(self.box, other or "", title, body, f"dispatch:{e['id']}:{key}", self.rd.talk_route(e))

    def heard(self) -> None:
        if self.job.get("id") and any(m["to"] == self.side and not m["told"] for m in self.job["said"]):
            self.jobs.talk(self.job["id"], lambda t: t.update(said=[{**m, "told": True} if m["to"] == self.side else m for m in t.get("said") or []]))

    def kept(self) -> dict[str, Any]:
        """What the talk remembers: the engine's job stays in the engine (no place, number or amount of it is copied)."""
        job = self.job
        if job.get("id"):
            return {"id": job["id"], "old": job["old"], "fee_said": job.get("fee_said") or 0, **({"amounts": job["amounts"]} if job.get("amounts") else {})}
        return {k: v for k, v in job.items() if k != "doors"}


def card_of(job: dict[str, Any], which: str) -> str:
    """What exactly a yes would say yes to: another amount or another estimate is another card."""
    pins = "" if job.get("id") else "/".join(f"{at['lat']:.5f},{at['lng']:.5f}" for at in (job.get("from_at"), job.get("to_at")) if at) + f"/{job['km']:g}"
    return ":".join(str(x) for x in ("slip", job["stage"], job["way"], job["vehicle"], job["from"], job["to"], job["wants"] or (job["prices"] or {}).get("p1"), pins) if x) if which == "slip" else \
        f"work:{(job['work'] or {}).get('id')}" if which == "work" else f"offer:{(job['prices'] or {}).get('p1')}" if which == "offer" else which


# ---------------------------------------------------------------- lines without a model --
_LINES: dict[str, dict[str, str]] = {
    "said": {"te": "{who} చెప్పారు: {words}", "hi": "{who} ने कहा: {words}", "en": "{who} says: {words}"},
    "c_finding": {"te": "దగ్గర్లో ఉన్నవాళ్ళని అడుగుతున్నాను. ఎవరైనా ఒప్పుకోగానే చెప్తాను.", "hi": "पास के लोगों से पूछ रही हूँ। किसी के मानते ही बताऊँगी।", "en": "I am asking the people near you. I will tell you as soon as someone takes it."},
    "c_looking": {"te": "ఇంకా వెతుకుతున్నాను. ఎవరైనా ఒప్పుకోగానే చెప్తాను.", "hi": "अभी भी ढूँढ रही हूँ। किसी के मानते ही बताऊँगी।", "en": "I am still looking. I will tell you as soon as someone takes it."},
    "c_quoted": {"te": "{name} ₹{wants} అడుగుతున్నారు. సరేనా?", "hi": "{name} ₹{wants} माँग रहे हैं। ठीक है?", "en": "{name} asks for ₹{wants}. Is that all right?"},
    "c_retry": {"te": "ఇప్పుడు దగ్గర్లో ఎవరూ ఖాళీగా దొరకలేదండి. ఇంకో పది నిమిషాలు వెతుకుతూ ఉండమంటారా?", "hi": "अभी पास में कोई खाली नहीं मिला। दस मिनट और ढूँढूँ?", "en": "Nobody near you is free right now, sorry. Shall I keep looking for ten more minutes?"},
    "c_nobody": {"te": "ఇప్పుడు ఎవరూ దొరకలేదండి.{apps}", "hi": "अभी कोई नहीं मिला।{apps}", "en": "Nobody was free, sorry.{apps}"},
    "c_coming": {"te": "{name} వస్తున్నారు{minutes}.{number}", "hi": "{name} आ रहे हैं{minutes}।{number}", "en": "{name} is coming{minutes}.{number}"},
    "c_there": {"te": "{name} వచ్చారు.{number}", "hi": "{name} आ गए।{number}", "en": "{name} has arrived.{number}"},
    "c_work": {"te": "{found} దీనికి ₹{total} అవుతుంది. చేయమని చెప్పనా?", "hi": "{found} इसमें ₹{total} लगेंगे। करने को कहूँ?", "en": "{found} It costs ₹{total}. Shall I ask them to do it?"},
    "c_moving_ride": {"te": "బయలుదేరారు. ఏదైనా ఇబ్బంది అనిపిస్తే వెంటనే నాకు చెప్పండి.", "hi": "सफ़र शुरू हो गया। कुछ ठीक न लगे तो तुरंत बताइए।", "en": "You are on the way. If anything feels wrong, tell me at once."},
    "c_moving_parcel": {"te": "మీ పార్సిల్ బయలుదేరింది.{number}", "hi": "आपका पार्सल निकल गया।{number}", "en": "Your parcel is on the way.{number}"},
    "c_working": {"te": "పని మొదలైంది.", "hi": "काम शुरू हो गया।", "en": "The work has begun."},
    "c_end_ride": {"te": "చేరుకున్నారు. ₹{due} ఇవ్వాలి.", "hi": "आप पहुँच गए। ₹{due} देने हैं।", "en": "You have arrived. Please pay ₹{due}."},
    "c_end_parcel": {"te": "పార్సిల్ చేరింది. ₹{due} ఇవ్వాలి.{number}", "hi": "पार्सल पहुँच गया। ₹{due} देने हैं।{number}", "en": "The parcel has arrived. Please pay ₹{due}.{number}"},
    "c_end_visit": {"te": "అయిపోయింది. ₹{due} ఇవ్వాలి.", "hi": "हो गया। ₹{due} देने हैं।", "en": "It is finished. Please pay ₹{due}."},
    "c_over": {"te": "అంతా పూర్తయింది, ధన్యవాదాలండి. ఎలా జరిగింది?", "hi": "सब पूरा हुआ, धन्यवाद। कैसा रहा?", "en": "All done, thank you. How did it go?"},
    "c_cancelled": {"te": "ఇది రద్దయింది.{fee}", "hi": "यह रद्द हो गया।{fee}", "en": "This is cancelled.{fee}"},
    "w_offer_road": {"te": "కొత్త పని{what}: {from} నుంచి {to}, సుమారు {km} కి.మీ. ₹{p1}. వెళ్తారా?", "hi": "नया काम{what}: {from} से {to}, लगभग {km} कि.मी. ₹{p1}। जाएँगे?", "en": "New job{what}: {from} to {to}, about {km} km. ₹{p1}. Will you take it?"},
    "w_offer_visit": {"te": "కొత్త పని: {what}. {to}, మీ నుంచి {away} కి.మీ. వచ్చి చూడటానికి ₹{p1}. వెళ్తారా?", "hi": "नया काम: {what}. {to}, आपसे {away} कि.मी. दूर। जाकर देखने के ₹{p1}। जाएँगे?", "en": "New work: {what}. {to}, {away} km from you. ₹{p1} for the visit. Will you take it?"},
    "w_quoted": {"te": "₹{wants} అని కస్టమర్‌ని అడుగుతున్నాను, కొంచెం ఆగండి.", "hi": "ग्राहक से ₹{wants} के लिए पूछ रही हूँ, थोड़ा रुकिए।", "en": "I am asking the customer about ₹{wants}, please wait a moment."},
    "w_none": {"te": "ఈ పని ఇప్పుడు మీ దగ్గర లేదండి. కొత్తది రాగానే చెప్తాను.", "hi": "यह काम अब आपके पास नहीं है। नया आते ही बताऊँगी।", "en": "This work is not open for you any more. I will tell you when a new one comes."},
    "w_coming": {"te": "ఈ పని మీదే, ₹{rupees}. ముందు {first} కి వెళ్ళండి.{change}", "hi": "यह काम आपका है, ₹{rupees}। पहले {first} जाइए।{change}", "en": "The work is yours for ₹{rupees}. First go to {first}.{change}"},
    "w_there_visit": {"te": "చూసి, ఏం చేయాలో, ఎంత అవుతుందో చెప్పండి.", "hi": "देखकर बताइए क्या करना है और कितना लगेगा।", "en": "Have a look, then tell me what it needs and how much."},
    "w_there": {"te": "కస్టమర్‌ని నంబర్ అడిగి నాకు చెప్పండి.", "hi": "ग्राहक से नंबर पूछकर मुझे बताइए।", "en": "Ask the customer for the number and tell it to me."},
    "w_asking": {"te": "₹{total} అని కస్టమర్‌ని అడుగుతున్నాను. వాళ్ళు సరే అనే వరకు ఆగండి.", "hi": "ग्राहक से ₹{total} के लिए पूछ रही हूँ। उनके हाँ कहने तक रुकिए।", "en": "I am asking the customer about ₹{total}. Please wait for their yes."},
    "w_moving": {"te": "{to} కి వెళ్ళండి. చేరగానే చెప్పండి.", "hi": "{to} जाइए। पहुँचते ही बताइए।", "en": "Go to {to}. Tell me when you are there."},
    "w_working": {"te": "కస్టమర్ సరే అన్నారు, పని చేయండి. అవ్వగానే చెప్పండి.", "hi": "ग्राहक ने हाँ कहा, काम कीजिए। होते ही बताइए।", "en": "The customer said yes, please do the work. Tell me when it is done."},
    "w_end": {"te": "₹{due} తీసుకోవాలి. వచ్చాక చెప్పండి.{change}", "hi": "₹{due} लेने हैं। मिलते ही बताइए।{change}", "en": "₹{due} is to be paid to you. Tell me when you get it.{change}"},
    "w_over": {"te": "పూర్తయింది, ధన్యవాదాలండి.", "hi": "पूरा हुआ, धन्यवाद।", "en": "It is done, thank you."},
    "w_cancelled": {"te": "కస్టమర్ రద్దు చేశారండి.{fee}", "hi": "ग्राहक ने रद्द कर दिया।{fee}", "en": "The customer cancelled it.{fee}"},
    "hello": {"te": "నమస్కారం! ఎక్కడికి వెళ్ళాలో మ్యాప్‌లో చూపించండి. పార్సిల్, ఇంట్లో ఏదైనా పని అయినా ఇక్కడే చెప్పండి.", "hi": "नमस्ते! कहाँ जाना है, नक्शे पर दिखाइए। पार्सल या घर का कोई काम हो तो यहीं बताइए।", "en": "Hello! Show me on the map where you want to go. A parcel or some work at home? Just say it here."},
    "slip_lies": {"te": "సుమారు {km} కి.మీ., ₹{rupees}. బుక్ చేయమంటారా?", "hi": "लगभग {km} कि.मी., ₹{rupees}। बुक करूँ?", "en": "About {km} km, ₹{rupees}. Shall I book it?"},
    "set": {"te": "సరే, పెట్టాను.", "hi": "ठीक है, लगा दिया।", "en": "All right, it is set."},
    "same_spot": {"te": "రెండూ ఒకే చోటు లాగా ఉన్నాయి. ఒకదాన్ని మ్యాప్‌లో మార్చండి.", "hi": "दोनों एक ही जगह लगती हैं। एक को नक्शे पर बदलिए।", "en": "Both look like the same spot. Change one of them on the map."},
    "not_booked": {"te": "సరేనండి, బుక్ చేయలేదు. వేరే చోటు ఉంటే చూపించండి.", "hi": "ठीक है, बुक नहीं किया। कोई और जगह हो तो दिखाइए।", "en": "All right, nothing is booked. Show me another place if you like."},
    "no_thanks": {"te": "సరేనండి, పర్లేదు. కొత్తది రాగానే చెప్తాను.", "hi": "ठीक है, कोई बात नहीं। नया आते ही बताऊँगी।", "en": "All right, no problem. I will tell you when a new one comes."},
    "changed": {"te": "ఇది ఇప్పుడే మారిందండి, ఒకసారి చూడండి.", "hi": "यह अभी बदल गया, एक बार देख लीजिए।", "en": "This has just changed. Please look at it again."},
    "range": {"te": "₹{minimum} నుంచి ₹{max} లోపల చెప్పండి.", "hi": "₹{minimum} से ₹{max} के बीच बताइए।", "en": "Please say an amount between ₹{minimum} and ₹{max}."},
}
_BITS = {
    "minutes": {"te": ", సుమారు {n} నిమిషాల్లో", "hi": ", लगभग {n} मिनट में", "en": ", in about {n} minutes"},
    "ride": {"te": " ఎక్కేటప్పుడు ఈ నంబర్ చెప్పండి: {code}.", "hi": " बैठते समय यह नंबर बताइए: {code}।", "en": " Tell the driver this number when you get in: {code}."},
    "pick": {"te": " పార్సిల్ ఇచ్చేటప్పుడు ఈ నంబర్ చెప్పండి: {code}.", "hi": " पार्सल देते समय यह नंबर बताइए: {code}।", "en": " Tell the delivery person this number when you hand the parcel over: {code}."},
    "drop": {"te": " తీసుకునేవాళ్ళు చెప్పాల్సిన నంబర్: {code}. వాళ్ళకి పంపండి.", "hi": " लेने वाले यह नंबर बताएँगे: {code}। उन्हें भेज दीजिए।", "en": " The person who receives it must tell this number: {code}. Please send it to them."},
    "apps": {"te": " కింద ఉన్న యాప్‌లలో చూడొచ్చు, ధర వాళ్ళదే.", "hi": " नीचे दिए ऐप में देख सकते हैं, दाम उन्हीं का होगा।", "en": " You can look in the apps below; they set the price."},
    "fee_c": {"te": " బయలుదేరిన వాళ్ళకి ₹{n} ఇవ్వాలి.", "hi": " जो निकल चुके थे उन्हें ₹{n} देने हैं।", "en": " ₹{n} is for the person who had already started."},
    "fee_w": {"te": " మీకు ₹{n} వస్తుంది.", "hi": " आपको ₹{n} मिलेंगे।", "en": " ₹{n} is for you."},
    "change": {"te": " ₹{n} చిల్లర ఇవ్వాలి.", "hi": " ₹{n} छुट्टे देने हैं।", "en": " Give back ₹{n} change."},
}


def _line(key: str, language: str, **values: Any) -> str:
    row = (_LINES.get(key) or _BITS[key])
    return row.get(language, row["en"]).format(**values)


def line(real: Real, only_words: bool = False) -> str:
    """How it stands now, in one or two sentences, by code: no model, no cost. ``only_words`` = nothing moved, somebody only sent a word."""
    job, la, stage, way = real.job, real.language, real.job["stage"], real.job["way"]
    bit = lambda key, **v: _line(key, la, **v)  # noqa: E731
    out = [bit("said", who=dt.SIDE_NAMES["customer"].get(la, "The customer") if m["from"] == "customer" else (job["person"] or {}).get("en") or dt.worker_name(job, la), words=m["words"].rstrip(" .") + ".")
           for m in job["said"] if m["to"] == real.side and not m["told"]]
    if out and only_words:
        return " ".join(out)
    work, total = job["work"] or {}, sum(x["rupees"] for x in (job["work"] or {}).get("lines") or [])
    change = bit("change", n=dt.change_back(job)) if job["rupees"] and dt.change_back(job) else ""
    if real.side == "customer":
        name = (job["person"] or {}).get("en") or dt.worker_name(job, la)
        number = bit("ride", code=job["code"]) if way == "ride" and job["code"] else bit("pick", code=job["code_first"]) if way == "parcel" and job.get("code_first") else bit("drop", code=job["code"]) if job["code"] else ""
        if work.get("state") == "open" and stage in ("there", "working"):
            found = work["found"].rstrip(" .") + "." if work["found"] else ""
            out.append(bit("c_work", found=found, total=total).strip())
        else:
            key = {"finding": "c_looking" if job.get("looking") else "c_finding", "quoted": "c_quoted", "nobody": "c_retry" if job.get("may_wait") else "c_nobody", "coming": "c_coming", "there": "c_there",
                   "moving": f"c_moving_{way}", "working": "c_working", "at_end": f"c_end_{way}", "over": "c_over", "cancelled": "c_cancelled"}.get(stage)
            if key:
                out.append(bit(key, name=name, wants=job["wants"], minutes=bit("minutes", n=job["minutes"]) if job.get("minutes") else "", number=number, due=dt.due(job),
                               apps=bit("apps") if stage == "nobody" and real.apps(job) else "", fee=bit("fee_c", n=job["cancelled"]["fee"]) if job["cancelled"] and job["cancelled"]["fee"] else ""))
        return " ".join(out)
    if stage == "finding":
        p1 = (job["prices"] or {}).get("p1", 0)
        what = job["what"] if way == "visit" else f" ({job['what']})" if job["what"] else ""
        out.append(bit("w_offer_visit" if way == "visit" else "w_offer_road", what=what, to=job["to"], km=f"{job['km']:g}", away=f"{job['person']['km']:g}", p1=p1, **{"from": job["from"]}))
    elif work.get("state") == "open" and stage in ("there", "working"):
        out.append(bit("w_asking", total=total))
    else:
        out.append(bit({"": "w_none", "quoted": "w_quoted", "coming": "w_coming", "there": "w_there_visit" if way == "visit" else "w_there", "moving": "w_moving", "working": "w_working", "at_end": "w_end", "over": "w_over",
                        "cancelled": "w_cancelled"}.get(stage, "w_none"), wants=job["wants"], rupees=job["rupees"], first=job["from"] or job["to"], to=job["to"], due=dt.due(job), change=change,
                       fee=bit("fee_w", n=job["cancelled"]["fee"]) if job["cancelled"] and job["cancelled"]["fee"] else ""))
    return " ".join(out)


# --------------------------------------------------------------------------- one turn --
LIVE = ("finding", "quoted", "coming", "there", "moving", "working", "at_end")


def _sign(job: dict[str, Any], side: str) -> str:
    """What must be told when it changes."""
    return json.dumps([job.get("id"), job["stage"], job["wants"], (job["person"] or {}).get("en"), (job["work"] or {}).get("id"), (job["work"] or {}).get("state"), bool(job["paid"]), bool(job.get("looking")), bool(job.get("may_wait")),
                       sum(1 for m in job["said"] if m["to"] == side and not m["told"])], ensure_ascii=False)


def whose(container: Any, user: str, job_id: str) -> str:
    """Who this person is in that job; KeyError = it is not theirs to see."""
    rd = _dispatch()
    job = rd._delivery().jobs(container).get(job_id)
    if job and job.get("is_test"):
        if job["requester"] == user:
            return "customer"
        if job.get("partner_user") == user or set(rd._delivery()._my_partner_ids(container, user)) & {o["partner_id"] for o in job.get("offered") or []}:
            return "worker"
    raise KeyError(job_id)


def running(container: Any, user: str) -> str:
    """Their own job that is still going on: a talk opened anew goes on with it."""
    rd = _dispatch()
    for job in rd._delivery().jobs(container).for_requester(user, limit=5):
        if job.get("is_test") and (job["status"] in rd.LIVE | {dj.REQUESTED, dj.PARTNER_SEARCH} or (job["status"] == dj.NEEDS_PARTNER and job.get("retry_until"))):
            return job["id"]
    return ""


def is_news(container: Any, user: str, state: dict[str, Any]) -> bool:
    """A look without a word: has anything changed since they were told last?"""
    draft = state.get("job") or {}
    if not draft.get("id"):
        return False
    real = Real(container, user, side=state["side"], draft=draft)
    return _sign(real.job, real.side) != state.get("sign")


def turn(container: Any, user: str, state: dict[str, Any], words: str, *, ask: Callable[..., dict[str, Any]], language: str = "te", enter: bool = False, yes: bool = False, no: bool = False, tick: bool = False, card: str = "",
         job_id: str = "", here: Optional[dict[str, Any]] = None, mark: str = "", marked: Optional[dict[str, Any]] = None, shops: Optional[Callable[[str], list[dict[str, Any]]]] = None,
         exact: Optional[bool] = None, taps: Optional[dict[str, Any]] = None) -> dict[str, Any]:
    """One thing said, or a look at how it stands (``tick`` / ``enter`` with a running job: by code). ``card`` = the paper on their screen when they tapped, ``mark`` + ``marked`` = a place put on the map."""
    started, text = time.monotonic(), str(words or "").strip()[:2000]
    draft = dict(state.get("job") or {})
    if not state.get("side"):
        job_id = job_id or running(container, user)
        state = {**state, "side": whose(container, user, job_id) if job_id else "customer"}
        draft = {"id": job_id} if job_id else {}
    side = state["side"]
    real = Real(container, user, side=side, draft=draft, language=language, here=here, shops=shops, exact=exact)
    paper = real.waits(real.job, side)

    def out(done: dict[str, Any]) -> dict[str, Any]:
        """The talk's answer with what only the real one has."""
        trip = real.trip()
        job = real.job
        kept = {**done["state"], "real": True, "demand": True, "side": side, "job": real.kept(), "sign": _sign(job, side), "card": card_of(job, w) if (w := real.waits(job, side)) else ""}
        lost = next(iter(job.get("no_pin") or {}), "")
        return {**done, "state": kept, "real": True, "stage": job["stage"], "live": bool(job.get("id")) and (job["stage"] in LIVE or (side == "worker" and job["stage"] == "")), "seconds": job.get("seconds") or 0,
                "pin": {"which": lost, "words": job[lost]} if lost else None, "doors": job.get("doors") or [], "job_id": job.get("id") or "",
                "apps": real.apps(job) if side == "customer" and job.get("id") and job["stage"] == "nobody" else [], "pay": real.pay(job), "trip": trip}

    def by_code(reply: str, show: str = "", quiet: bool = False) -> dict[str, Any]:
        """Said without a model; the model's own memory of the talk goes on with it."""
        now, talks = real.papers(real.job, side, language), dict(state.get("talks") or {})
        log = list(state.get("log") or [])
        if not quiet:
            mine = talks.get(side) or {}
            messages = [*(mine.get("messages") or []), {"role": "user", "content": text or "(they look at how it stands)"}, {"role": "assistant", "content": [{"type": "text", "text": reply}]}]
            talks[side] = {**mine, "messages": messages}
            log += [*([{"who": side, "text": text}] if text else []), {"who": f"to:{side}", "text": reply, "ms": int((time.monotonic() - started) * 1000)}]
            told = {**real.job, "said": [{**m, "told": True} if m["to"] == side else m for m in real.job["said"]]} if not text else real.job
            if not text:
                real.heard()
            real.job = told
        return out({"reply": reply, "side": side, "sides": real.sides(real.job, language), "quiet": quiet, "paper": next((p for p in now if p["which"] == show), None), "papers": now, "guide": None, "stage": real.job["stage"],
                    "place": "ASKODOX", "state": {**state, "talks": talks, "log": log}})

    if tick:
        now, told = json.loads(_sign(real.job, side)), json.loads(state.get("sign") or "[]")
        return by_code("", quiet=True) if now == told else by_code(line(real, only_words=now[:-1] == told[:-1]), paper)
    if enter and real.job.get("id"):
        return by_code(line(real), paper)
    if enter and side == "customer" and not text and not state.get("log"):  # the card lies there at once; no model for a hello
        real.job = real.stand_here(real.job)
        return by_code(_line("hello", language))
    if mark and marked or any((taps or {}).values()):
        given = {**(taps or {}), **({"mark": mark, "place": marked, "name": "" if text.startswith("(") else text} if mark and marked else {})}
        done_so = real.tap(**given)
        text = done_so or text or "-"
        now = real.job
        return by_code(real.problem or (_line("slip_lies", language, km=f"{now['km']:g}", rupees=now["prices"]["p1"]) if now["stage"] == "slip" and now["way"] != "visit" else _line("set", language)),
                       "slip" if now["stage"] == "slip" else "")
    # What lay on their screen last: a yes, tapped or said, is only for that (review 2026-12-26: a typed yes agreed to a new amount nobody had seen).
    shown, bare = card or state.get("card") or "", re.sub(r"[.!,।\s]+", " ", text).strip().casefold()
    real.unseen = bool(paper) and bool(shown) and shown != card_of(real.job, paper)
    if (yes or no) and card and not paper or real.unseen and (yes or no or bare in st._YES or bare in _NO or bare in _FINE):
        return by_code(f"{_line('changed', language)} {line(real)}".strip() if real.job.get("id") else _line("changed", language), paper)
    said = re.sub(r"[.!,।\s]+", " ", text).strip().casefold()
    if side == "worker" and paper == "offer" and not dt.danger_in(text, side):  # his direct answer: at once, no model
        amount = _ONLY_RUPEES.fullmatch(text.translate(st._DIGITS)) if not (yes or no) else None
        if amount is None and not (yes or no) and not _REFUSES.search(text):
            # "Much traffic, for 130 I come": one figure he may take, and no refusal. The model read it as a no three times out of five (2026-12-26);
            # nothing is agreed by it: the customer is asked about his figure.
            p = real.job["prices"] or {}
            figures = [m for m in re.finditer(r"(?<!\d)(\d{2,5})(?!\d)", text.translate(st._DIGITS)) if p and p["minimum"] <= int(m.group(1)) <= p["max"]]
            amount = figures[0] if len(figures) == 1 and int(figures[0].group(1)) != p["p1"] and "?" not in text else None
        try:
            if no or said in _NO:
                real.take_no(real.job, side)
                return by_code(_line("no_thanks", language))
            if amount:
                real._takes("quote", int(amount.group(1)))
                return by_code(line(real), "offer")
            if yes or said in st._YES or said in _FINE or dt.takes_it(text):
                real._takes("accept", None)
                return by_code(line(real), "offer")
        except JobError as error:
            p = real.job["prices"] or {}
            if amount and p and not p["minimum"] <= int(amount.group(1)) <= p["max"]:
                return by_code(_line("range", language, **p), "offer")
            real.again()
            return by_code(line(real) if real.job["stage"] != "finding" else _consent(error, language), real.waits(real.job, side))
    before = ""
    if no and paper == "slip" and real.job["stage"] == "slip" and not real.job.get("id") and real.job["way"] in ("ride", "parcel"):
        real.job = {**real.job, "stage": "", "prices": None, "to": "", "to_at": None}
        return by_code(_line("not_booked", language))
    if no and paper:
        _, before = real.take_no(real.job, side)
    done = dt.turn({**state, "job": None}, text, side, ask=ask, language=language, enter=enter, yes=yes, real=real, before=before)
    real.job = done["state"]["job"]
    return out(done)


def _consent(error: JobError, language: str) -> str:
    """The one refusal he can put right himself."""
    if "place is shared" in str(error):
        return {"te": "ముందు ఆన్‌లైన్‌కి వచ్చే పేజీలో, ట్రిప్ సమయంలో మీ లొకేషన్ పంచుకోవడానికి సరే అనండి.", "hi": "पहले ऑनलाइन वाले पेज पर, ट्रिप के दौरान लोकेशन शेयर करने के लिए हाँ कहिए।"}.get(language, "First agree, on the page where you go online, that your place is shared during a trip.")
    return {"te": "ఇది ఇప్పుడు కుదరలేదండి. మీ దగ్గర ఇంకో పని నడుస్తుంటే అది పూర్తి చేయండి.", "hi": "यह अभी नहीं हो पाया। कोई काम चल रहा हो तो पहले वह पूरा कीजिए।"}.get(language, "That did not work now. If another work of yours is running, please finish that first.")
