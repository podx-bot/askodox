"""A shop joins by a talk, for real (owner 2026-12-26). The talk is ``join_talk.py``; here stands what the practice does not need: the State, GST, how
people get things, the shop's own UPI -- and what happens after the yes: the shop is made from THE FILE (closed to customers), its owner tries it as a customer,
and when he says it is right it opens. Nothing is guessed: what was not told stays open and is named. Design: docs/designs/full-setup (part A)."""
from __future__ import annotations

import copy
import re
from typing import Any, Callable, Optional

from app.services import business_kit, pos_tax
from app.services import shopkeeper_talk as st
from app.services.payment_methods import PaymentMethodError, parse_upi_qr
from app.services.pos_store import SETUP, UNITS, PosError

GST = ("none", "composition", "regular")
_UPI = re.compile(r"[\w.\-]{2,256}@[a-zA-Z][a-zA-Z0-9]{2,64}")
_W = {"type": "string"}

# Only these sentences differ from the practice talk.
PROMPT = (
    ("This is a practice registration: nothing real is opened yet; if they ask, say so.",
     "This is the real joining: with their yes their shop is made. It opens to customers only after they have tried it themselves."),
    ("Papers and licences are not needed in this practice.",
     "Three things are different, and only in this way: whether they have a GST number (and then the number, it stands on every bill), the UPI id or a photo of their own QR "
     "(customers pay them directly on it; it is no bank detail), and the State they are in. Say in a word why you ask."),
    ("- After their yes: say in one or two sentences what is ready now, and invite them",
     "- After their yes: the shop is made but closed. Tell them so, and invite them"),
    ("When the main things are known (not everything), tell them you have enough to begin and call `show_paper`.",
     "The shop needs, besides its kind, name and town: things (or people) with prices, how people get them (come for it, sent home, how far, the charge), GST or none, and their own UPI (or that they take only cash). "
     "These come up in the talk by themselves, one at a time, never as a list; the many things with prices best by a photo of the price list or board. When they are known call `show_paper`."),
)
AFTER_YES = ("Tell them in one sentence that their shop is made and still closed to customers, then ask them to try it once themselves, as a customer: when they agree call `go_in_as_customer`. "
             "Afterwards ask whether everything came right: yes -> `open_shop`; something wrong -> `write` it and show the paper again.")

_FIELDS: dict[str, Any] = {
    "state": {"type": "string", "enum": sorted(set(pos_tax.STATE_CODES.values())), "description": "the State of India the town lies in; you may know it from the town, they see it on the paper"},
    "gst": {"type": "string", "enum": list(GST), "description": "none = no GST number; composition or regular = as they said"},
    "gstin": {"type": "string", "description": "their 15 letter GST number, as told or as on the photo"},
    "comes": {"type": "boolean", "description": "people come and take it / come to the place"},
    "home": {"type": "boolean", "description": "they send it home / go to people's homes"},
    "km": {"type": "integer", "description": "how far they send, in km"},
    "upi": {"type": "string", "description": "their UPI id exactly as told: name@bank"},
    "cash_only": {"type": "boolean", "description": "they said they take no UPI"},
}
_THING = {"unit_key": {"type": "string", "enum": list(UNITS), "description": "how it is sold"},
          "gst_rate": {"type": "number", "description": "only a shop with regular GST: the rate they told for it, in percent"}}
_PERSON = {"dept": _W, "day_keys": {"type": "array", "items": {"type": "string", "enum": ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]}},
           "start": {"type": "string", "description": "HH:MM, 24 hours"}, "until": {"type": "string", "description": "HH:MM, 24 hours"}}


def tools(plain: list[dict[str, Any]]) -> list[dict[str, Any]]:
    from app.services.hospital_kit import DEPARTMENT_KEYS

    out = copy.deepcopy(plain)
    write = next(t for t in out if t["name"] == "write")["input_schema"]["properties"]
    write.update(_FIELDS)
    write["things"]["items"]["properties"].update(_THING)
    write["things"]["maxItems"] = 40
    write["people"]["items"]["properties"].update({**_PERSON, "dept": {"type": "string", "enum": sorted(DEPARTMENT_KEYS), "description": "a doctor's department"}})
    next(t for t in out if t["name"] == "go_in_as_customer")["description"] = (
        "Only after their yes, when they agree to try their own shop: it opens for them alone, as a customer sees it. An order they make there is a test.")
    out.append({"name": "open_shop", "description": "They tried it and said it is right: open the shop to customers now. Never by yourself.", "input_schema": {"type": "object", "properties": {}}})
    return out


def prompt(system: str) -> str:
    for old, new in PROMPT:
        if old not in system:
            raise RuntimeError("the joining rules changed: " + old[:40])
        system = system.replace(old, new)
    return system


_OPEN = re.compile(r"(?:షాపు?|హాస్పిటల్|తెరుచుకుంది|ఓపెన్)\S*\s*(?:ఇప్పుడు\s*)?(?:ఓపెన్\s*(?:అయ్యింది|అయింది|అయిపోయింది)|తెరుచుకుంది|తెరిచాం)|"
                   r"\b(?:is|are) (?:now )?open (?:to|for) customers|दुकान\s*(?:अब\s*)?खुल गई", re.IGNORECASE)


_SAME = re.compile(r"[^\w\u0900-\u0d7f]+")


def asked_again(reply: str, log: list[dict[str, Any]]) -> str:
    """The very question of the last answer once more (real model 2026-12-26: the hours, four times running, over their trouble with the staff)."""
    last = next((r.get("text") or "" for r in reversed(log) if r.get("who") == "seller"), "")
    asks = [_SAME.sub("", q) for q in re.findall(r"[^.?!।\n]+\?", last)]
    if any(q and len(q) > 12 and q in _SAME.sub("", reply) for q in asks):
        return "you asked exactly that just now and they passed over it: leave it open. React to what they DID say, and go on with something else."
    return ""


def too_early(reply: str, opened: bool) -> str:
    return "" if opened or not _OPEN.search(reply) else "the shop is still closed to customers. It opens only with `open_shop`, after they have tried it. Do not say it is open."


# --------------------------------------------------------------------- the file --
def write_more(file: dict[str, Any], given: dict[str, Any], known: str, photo: bool) -> tuple[dict[str, Any], list[str]]:
    """The fields of the real joining -> (file, what was not kept). The rest is join_talk.write's."""
    out, refused = {**file, "reach": dict(file.get("reach") or {})}, []
    if given.get("state") in pos_tax.STATE_CODES.values():
        out["region"] = given["state"]
    if given.get("gst") in GST:
        out["gst"] = given["gst"]
        if given["gst"] == "none":
            out["gstin"] = ""
    number = re.sub(r"[^0-9A-Z]", "", st._text(given.get("gstin"), 40).upper())
    if number:
        check = pos_tax.validate_gstin(number)
        said = photo or number in re.sub(r"[^0-9A-Z]", "", known.upper())
        if check["valid"] and said:
            out.update(gstin=number, region=check["state"], gst=out.get("gst") if out.get("gst") in ("regular", "composition") else "regular")
        else:
            refused.append(f"the GST number {number}: " + ("nobody said it" if check["valid"] else "it is not a right GST number, ask to see it on the paper"))
    for key in ("comes", "home"):
        if isinstance(given.get(key), bool):
            out["reach"][key] = given[key]
    if 0 < st._int(given.get("km")) <= 500:
        out["reach"]["km"] = st._int(given["km"])
    upi = st._text(given.get("upi"), 120).replace(" ", "")
    if upi:
        if _UPI.fullmatch(upi) and (photo or upi.casefold() in known.replace(" ", "").casefold()):
            out.update(upi=upi, cash_only=False)
        else:
            refused.append(f"the UPI id {upi}: it was not said like that; ask them to show their QR with the photo button, or to type the id")
    if given.get("cash_only") is True and not out.get("upi"):
        out["cash_only"] = True
    rows = {st._text(r.get("name"), 80).casefold(): r for r in given.get("things") or [] if isinstance(r, dict)}
    out["things"] = [{**t, **_extra(rows.get(t["name"].casefold()) or {})} for t in out.get("things") or []]
    who = {st._text(r.get("name"), 60).casefold(): r for r in given.get("people") or [] if isinstance(r, dict)}
    out["people"] = [{**p, **{k: v for k, v in (who.get(p["name"].casefold()) or {}).items() if k in _PERSON and v}} for p in out.get("people") or []]
    return out, refused


def _extra(row: dict[str, Any]) -> dict[str, Any]:
    out: dict[str, Any] = {}
    if row.get("unit_key") in UNITS:
        out["unit_key"] = row["unit_key"]
    try:
        rate = round(float(row["gst_rate"]) * 100)
        if rate in pos_tax.ALLOWED_RATES_BP:
            out["rate_bp"] = rate
    except (KeyError, TypeError, ValueError):
        pass
    return out


def with_qr(file: dict[str, Any], text: str) -> dict[str, Any]:
    """The phone read a UPI QR on the photo they showed."""
    try:
        found = parse_upi_qr(text)
    except PaymentMethodError:
        return file
    return {**file, "upi": found["upi_id"], "upi_name": found["payee_name"], "cash_only": False}


def _flows(file: dict[str, Any]) -> list[str]:
    return [str(f) for f in (business_kit.sub(file.get("kind") or "") or {}).get("flows") or ["1"]]


def _food(file: dict[str, Any]) -> bool:
    return (business_kit.sub(file.get("kind") or "") or {}).get("kind") == "restaurant"


def by_order(file: dict[str, Any]) -> bool:
    """Is this place tried by an order? A hospital, a salon, a school is tried by walking in as its own customer."""
    return bool({"1", "2"} & set(_flows(file))) and any(t["price"] for t in file.get("things") or [])


def missing(file: dict[str, Any]) -> list[str]:
    """Without these no shop is made. In the words the model is told."""
    reach = file.get("reach") or {}
    out = [what for ok, what in (
        (file.get("kind"), "what kind of business it is"), (file.get("name"), "its name"), (file.get("town"), "the town"), (file.get("region"), "the State: you know it from the town, so `write` it yourself now and call `show_paper` again; never ask it, they see it on the paper"),
        (file.get("things") or file.get("people"), "what they sell or do, with prices (a photo of the price list is easiest)"),
        (reach.get("comes") or reach.get("home") or not {"1", "2"} & set(_flows(file)), "whether people come for it or it is sent home"),
        (file.get("gst"), "whether they have a GST number"),
        (file.get("gst") in (None, "", "none") or file.get("gstin"), "the GST number"),
        (file.get("upi") or file.get("cash_only"), "their own UPI (the QR on a photo, or the id), or that they take only cash")) if not ok]
    if file.get("gst") == "regular" and not _food(file) and any(t["price"] and "rate_bp" not in t for t in file.get("things") or []):
        out.append("the GST rate of the things (one answer for all is fine)")
    return out


def facts(file: dict[str, Any], te: bool) -> list[dict[str, str]]:
    """The same fields as lines of the paper they say yes to."""
    reach, out = file.get("reach") or {}, []

    def add(label_te: str, label: str, value: Any) -> None:
        if value:
            out.append({"label": label_te if te else label, "value": str(value)})

    add("రాష్ట్రం", "State", file.get("region"))
    add("GST", "GST", {"none": "లేదు" if te else "None", "composition": f"{file.get('gstin')} (Composition)", "regular": file.get("gstin")}.get(file.get("gst") or ""))
    ways = [("వచ్చి తీసుకోవచ్చు" if te else "Customers pick it up") if reach.get("comes") else "",
            (("ఇంటికి పంపుతారు" if te else "Home delivery") + (f", {reach['km']} km" if reach.get("km") else "")) if reach.get("home") else ""]
    add("ఎలా అందుతుంది", "How people get it", ", ".join(w for w in ways if w))
    add("డబ్బు వచ్చే UPI", "UPI that receives the money", " · ".join(x for x in (file.get("upi"), file.get("upi_name")) if x) or (("క్యాష్ మాత్రమే" if te else "Cash only") if file.get("cash_only") else ""))
    return out


# --------------------------------------------------------------------- the shop --
class Opener:
    """Makes and opens the shop with the services the app's own pages use."""

    def __init__(self, user: str, *, store: Any, desk: Any, follows: Any, methods: Any = None, alerts: Any = None, hospital: Any = None,
                 trial: Optional[Callable[..., Any]] = None, locate: Optional[Callable[[str], Any]] = None) -> None:
        self.user, self.store, self.desk, self.follows, self.methods, self.alerts, self.hospital, self.trial, self.locate = (
            user, store, desk, follows, methods, alerts, hospital, trial, locate)

    def _mine(self, file: dict[str, Any]) -> str:
        """The same owner, name and town = the shop he already has."""
        for b in self.store.my_businesses(self.user):
            if b["role"] == "owner" and b["name"].casefold() == file["name"].casefold():
                try:
                    with self.follows._connect() as conn:
                        place = str(self.follows._fields(conn, b["id"]).get("address") or "")
                except Exception:
                    place = ""
                if not place or file["town"].casefold() in place.casefold():
                    return b["id"]
        return ""

    def make(self, file: dict[str, Any], shop: str = "") -> dict[str, Any]:
        """THE FILE -> the shop. Safe to repeat: a thing is found by its name, changed or added. -> {"id", "failed": [what to say]}"""
        from app.services.join_talk import place
        from app.services.shop_autosetup import create

        failed: list[str] = []
        shop = shop or self._mine(file)
        if not shop:
            point = self.locate(place(file)) if self.locate else None
            made = create(self.store, self.follows, self.user, {
                "name": file["name"], "subcategory": file["kind"], "state_code": next(c for c, n in pos_tax.STATE_CODES.items() if n == file["region"]),
                "registration_type": file["gst"] if file["gst"] != "none" else "unregistered", "gstin": file.get("gstin") or "",
                "hours": file["hours"], "address": place(file), "lat": point[0] if point else "", "lng": point[1] if point else ""})
            shop = made["id"]
            self.store.setup(shop, self.user)  # closed to everybody but him, until he has tried it
            if not point:
                failed.append("the place on the map: ask them to mark it later on the shop's page")

        def part(what: str, do: Callable[[], Any]) -> None:
            try:
                do()
            except (PosError, PaymentMethodError) as error:
                failed.append(f"{what}: {error.message}")
            except Exception as error:  # noqa: BLE001 -- the shop stands; the part is named
                print(f"ASKODOX JOIN: {what} failed error={type(error).__name__}", flush=True)
                failed.append(what)

        with self.store._connect() as conn:
            had = {r["name"].casefold(): dict(r) for r in conn.execute("SELECT id, name, price_paise FROM pos_products WHERE business_id = ? AND active = 1", (shop,))}
        care = "9" in _flows(file)
        rows = [{**t, "amount": t["price"]} for t in file["things"]] + ([] if care else [
            {"name": f"{p['name']}, {p['what']}" if p["what"] else p["name"], "amount": p["fee"], "unit_key": "service"} for p in file["people"] if p["fee"]])
        for t in rows:
            data = {"name": t["name"], "price_paise": t["amount"] * 100, "unit": t.get("unit_key") or _unit(t.get("unit") or ""),
                    "rate_bp": t.get("rate_bp", 500 if file["gst"] == "regular" and _food(file) else 0) if file["gst"] == "regular" else 0}
            old = had.get(t["name"].casefold())
            if old is None:
                part(t["name"], lambda data=data: self.store.add_product(shop, self.user, {**data, "is_service": data["unit"] == "service", "ask_price": not data["price_paise"]}))
            elif data["price_paise"] and old["price_paise"] != data["price_paise"]:
                part(t["name"], lambda old=old, data=data: self.store.update_product(shop, self.user, old["id"], {"price_paise": data["price_paise"]}))
        if care and self.hospital:
            part("the doctors", lambda: self._doctors(shop, file, failed))
        reach = file.get("reach") or {}
        part("how it is sent home", lambda: self.desk.set_order_rules(shop, self.user, {
            "no_delivery": not reach.get("home"), "max_km": reach.get("km") or None, "delivery_fee_paise": max(0, file.get("delivery_fee", -1)) * 100 if reach.get("home") else 0}))
        said = [{"question": f["label"], "answer": f["value"]} for f in file["facts"]] + list(file["answers"])
        if said:
            part("the answers for customers", lambda: self.follows.add_said(shop, self.user, said))
        if file.get("upi") and self.methods:
            part("the UPI", lambda: self._upi(shop, file))
        return {"id": shop, "failed": failed}

    def _doctors(self, shop: str, file: dict[str, Any], failed: list[str]) -> None:
        with self.store._connect() as conn:
            had = {r["name"].casefold(): r["id"] for r in conn.execute("SELECT id, name FROM hk_doctors WHERE business_id = ? AND active = 1", (shop,))}
        for p in file["people"]:
            if not p.get("dept"):
                failed.append(f"{p['name']}: what they treat is not clear, ask once")
                continue
            self.hospital.save_doctor(shop, self.user, {"id": had.get(p["name"].casefold(), ""), "name": p["name"], "department": p["dept"], "room": p["room"], "fee_paise": p["fee"] * 100,
                                                        "days": ",".join(p.get("day_keys") or []), "start": p.get("start"), "until": p.get("until"), "minutes": p["minutes"] or 10})

    def _upi(self, shop: str, file: dict[str, Any]) -> None:
        def saved() -> Any:
            return next((m for m in self.methods.list(self.user) if str(m.get("upi_id") or "").casefold() == file["upi"].casefold()), None)

        if saved() is None:
            self.methods.add(self.user, {"kind": "upi", "upi_id": file["upi"], "payee_name": file.get("upi_name") or ""})
        if self.alerts:
            self.alerts.set_collect_method(shop, self.user, saved()["id"])

    def tried(self, shop: str) -> bool:
        with self.store._connect() as conn:
            return conn.execute("SELECT 1 FROM pos_desk_events e JOIN pos_desk_orders o ON o.id = e.order_id WHERE o.business_id = ? AND o.is_test = 1 AND e.stage = 'accepted'"
                                " LIMIT 1", (shop,)).fetchone() is not None

    def open(self, shop: str, file: dict[str, Any]) -> str:
        """They say it is right -> "" = open now, else what is still to be done."""
        tried = self.desk.close_test(shop, self.user)
        if by_order(file) and not tried:
            return ("They have not tried it: no test order was accepted yet. Ask them to go in as a customer, order one thing, and accept it on the message that comes to their phone "
                    "(`go_in_as_customer`).")
        self.store.setup(shop, self.user, open_now=True)
        if self.trial:
            try:
                self.trial(shop, phone=self.user, upi=file.get("upi") or "", gstin=file.get("gstin") or "")
            except Exception as error:  # noqa: BLE001 -- a shop opens also when its trial does not begin
                print(f"ASKODOX JOIN: trial failed error={type(error).__name__}", flush=True)
        return ""


_UNIT_WORDS = (("kg", "kg|kilo|కిలో|కేజీ|किलो"), ("plate", "plate|ప్లేట్|प्लेट"), ("l", "litre|liter|లీటర్|लीटर"), ("dozen", "dozen|డజన్|दर्जन"), ("m", "met(?:er|re)|మీటర్|मीटर"),
               ("hour", "hour|గంట|घंट"), ("service", "visit|service|సర్వీస్|పని"), ("pack", "pack|ప్యాకెట్|पैकेट"), ("box", "box|బాక్స్|డబ్బా"))


def _unit(words: str) -> str:
    return next((u for u, w in _UNIT_WORDS if re.search(w, words, re.IGNORECASE)), "pcs")


def waiting(store: Any, now: Any) -> list[dict[str, Any]]:
    """Shops made and never tried: told once the next day and once after three days, then left alone."""
    from datetime import datetime

    with store._connect() as conn:
        rows = conn.execute("SELECT id, name, owner_user_id, status_changed_at FROM pos_businesses WHERE status = 'closed' AND status_note = ?", (SETUP,)).fetchall()
    out = []
    for r in rows:
        days = (now - datetime.fromisoformat(r["status_changed_at"])).days if r["status_changed_at"] else 0
        if 1 <= days < 7:
            out.append({"id": r["id"], "name": r["name"], "user": r["owner_user_id"], "nth": 1 if days < 3 else 2})
    return out
