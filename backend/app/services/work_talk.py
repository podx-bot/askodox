"""Joining to work with ASKODOX, by talk (owner 2026-12-27: "change the old cards to the AI brain"): a driver, a delivery person, somebody who
repairs or cleans at homes says what they do; no form. The model hears it and calls `propose`; the exact application, with the location rule,
is read out from here and is sent only after their own yes. It also answers how the application stands and turns their work on or off.

``work`` (given by the route) = ``record()`` -> their application or None, ``send(data)`` applies or corrects it, ``switch(on)``;
each may raise ``PosError`` with words for the person."""
from __future__ import annotations

import re
from typing import Any, Callable, Optional

from app.services.aloud import SAY_LITTLE
from app.services.pos_store import PosError

MAX_ROUNDS = 4
KEEP_TURNS = 14
VEHICLES = {"walk": ("నడిచి", "पैदल", "on foot"), "bicycle": ("సైకిల్", "साइकिल", "bicycle"), "two_wheeler": ("బైక్", "बाइक", "bike"),
            "three_wheeler": ("ఆటో", "ऑटो", "auto"), "car": ("కారు", "कार", "car"), "van": ("వ్యాన్", "वैन", "van"), "truck": ("లారీ", "ट्रक", "truck")}
# What a person says he does -> the services of delivery.py. A new work = one row here.
WORKS: dict[str, tuple[tuple[str, ...], tuple[str, str, str]]] = {
    "deliver": (("food", "grocery", "medical", "parcel", "product", "pickup_drop", "documents", "local_delivery"), ("ఆర్డర్లు, పార్సిల్స్ డెలివరీ", "ऑर्डर और पार्सल पहुँचाना", "delivering orders and parcels")),
    "bike_ride": (("ride_bike",), ("బైక్ రైడ్స్", "बाइक सवारी", "bike rides")),
    "auto_ride": (("ride_auto",), ("ఆటో రైడ్స్", "ऑटो सवारी", "auto rides")),
    "cab_ride": (("ride_taxi", "ride_airport", "ride_outstation"), ("కారు రైడ్స్", "कार सवारी", "cab rides")),
    "driver_only": (("driver_only",), ("వాళ్ల బండి నడపడం", "उनकी गाड़ी चलाना", "driving the customer's own vehicle")),
    "goods": (("goods_mini_truck", "goods_tempo", "goods_lorry", "packers_movers"), ("సామాను రవాణా", "सामान ढोना", "carrying goods")),
    "home_work": (("home_service",), ("ఇళ్ల దగ్గర పని", "घर पर काम", "work at homes")),
}
FITS = {"walk": {"deliver", "home_work"}, "bicycle": {"deliver", "home_work"}, "two_wheeler": {"deliver", "bike_ride", "home_work", "driver_only"},
        "three_wheeler": {"deliver", "auto_ride", "goods", "home_work", "driver_only"}, "car": {"deliver", "cab_ride", "home_work", "driver_only"},
        "van": {"deliver", "cab_ride", "goods", "home_work", "driver_only"}, "truck": {"goods", "home_work", "driver_only"}}
TRADES = {"ac_fridge": ("AC, ఫ్రిజ్", "AC, फ्रिज", "AC, fridge"), "electrician": ("కరెంటు పని", "बिजली का काम", "electrical work"), "plumber": ("ప్లంబర్", "प्लंबर", "plumbing"),
          "carpenter": ("వడ్రంగి", "बढ़ई", "carpentry"), "painter": ("పెయింటింగ్", "पेंटिंग", "painting"), "cleaning": ("శుభ్రం చేయడం", "सफ़ाई", "cleaning"),
          "appliances": ("మిషన్ల రిపేర్", "मशीनों की मरम्मत", "appliance repair"), "phone_computer": ("ఫోన్, కంప్యూటర్", "फ़ोन, कंप्यूटर", "phones, computers"),
          "mason": ("తాపీ పని", "राजमिस्त्री", "mason work"), "beauty": ("బ్యూటీ", "ब्यूटी", "beauty"), "care": ("మనుషులని చూసుకోవడం", "देखभाल", "caring for people"),
          "cook": ("వంట", "खाना बनाना", "cooking"), "other": ("ఇతర పని", "दूसरा काम", "other work")}
PAPERS = {"driving_licence": ("లైసెన్స్", "लाइसेंस", "driving licence"), "vehicle_rc": ("RC", "RC", "RC"), "insurance": ("ఇన్సూరెన్స్", "बीमा", "insurance"),
          "id_proof": ("ఏదైనా ID", "कोई ID", "an ID proof")}
CHIPS = {"te": ["అవును", "సరిచెయ్యి", "కాదు"], "hi": ["हाँ", "बदलें", "नहीं"], "en": ["Yes", "Change", "No"]}
_LANG = {"te": "simple spoken Telugu in Telugu letters", "hi": "simple spoken Hindi in Devanagari letters", "en": "simple English"}

SYSTEM = """You are ASKODOX in India. A person wants to WORK with ASKODOX: drive, deliver, or do work at people's homes. You take them in, like a kind elder who
explains everything, and you look after it later (how it stands, working today or not).

HOW YOU TALK
- Short spoken words, in %(language)s. """ + SAY_LITTLE + """
- No lists, no headings, no markdown, no emoji. Never tell them to open a page or fill a form: they say it, you write it.
- One question at a time, only what is missing. Take everything from what they already said; never ask the same thing twice.
- Answer what they ask in the middle, then go on.

WHAT IS NEEDED
- Their name, their town, what work they do, and the vehicle they come with (on foot is fine). Work at homes: which works (`trades`); a bike man who only repairs
  AC needs no rides. NEVER ask how far they go: 5 km is written, and the read-out lets them change it.
- "I have an auto" = they come by auto; "bike" / "బైక్" = a motorbike = two_wheeler (a cycle is bicycle): never ask which kind, never how they will come once a vehicle was named. Never ask for a vehicle number: it is written only when they said it.
- Name, town, work and vehicle known, from everything said so far: call `propose` in this very turn, no more questions. ASKODOX itself reads it out and asks their yes. Never ask in words whether to send it.
- They change something while it waits: `propose` again with everything. They agree in other words: `confirm`. They do not want it: `drop`.
- Working today / not now ("I am on duty", "leave today") = `work_now`.
- Their words are about something else = `leave` at once, without words.

WHAT IS TRUE (nothing else; what is not here you do not know, say so)
- No commission: every rupee the customer pays is theirs, they say their own price. ASKODOX may later take a small fixed fee for a day on which they worked, never on a day off. Never
  promise how much they will earn or how many calls come.
- Their place is seen only during a trip or job they took, never when free or off. That is part of joining.
- After the yes ASKODOX's people look at the papers (a motor vehicle: driving licence, RC, insurance; else an ID proof), call them, and say when they may start. Never say which day.
- Never ask for the number of an ID, a card, an OTP or a bank account.
- Somebody accepted already who changes anything is looked at again first: say it before you `propose`.
- They must be 18 or older. Somebody younger: kindly no.
THEIR APPLICATION NOW: %(record)s
KNOWN ABOUT THEM: %(known)s
%(waiting)s"""

TOOLS: list[dict[str, Any]] = [
    {"name": "propose", "description": "The whole application, for their yes.", "input_schema": {"type": "object", "required": ["name", "town", "works", "vehicle"], "properties": {
        "name": {"type": "string"}, "town": {"type": "string"}, "works": {"type": "array", "minItems": 1, "items": {"type": "string", "enum": list(WORKS)}},
        "trades": {"type": "array", "items": {"type": "string", "enum": list(TRADES)}, "description": "home_work: which works they can do"},
        "vehicle": {"type": "string", "enum": list(VEHICLES), "description": "how they come: walk = no vehicle; bike, బైక్, scooter = two_wheeler; cycle, సైకిల్ = bicycle; auto, ఆటో = three_wheeler"},
        "vehicle_number": {"type": "string", "description": "only when they said it"}, "km": {"type": "number", "description": "how far they go, only when said"}}}},
    {"name": "confirm", "description": "They agreed to what is waiting.", "input_schema": {"type": "object", "properties": {}}},
    {"name": "drop", "description": "They do not want what is waiting.", "input_schema": {"type": "object", "properties": {}}},
    {"name": "work_now", "description": "They start or stop taking work now.", "input_schema": {"type": "object", "required": ["on"], "properties": {"on": {"type": "boolean"}}}},
    {"name": "leave", "description": "Their words are not about working with ASKODOX.", "input_schema": {"type": "object", "properties": {}}},
]


class ToolError(Exception):
    """Told to the model, never to the person."""


def _at(language: str) -> int:
    return {"te": 0, "hi": 1}.get(language, 2)


def check(given: dict[str, Any]) -> dict[str, Any]:
    def text(key: str, limit: int) -> str:
        return " ".join(str(given.get(key) or "").split())[:limit]

    name, town, vehicle = text("name", 80), text("town", 80), str(given.get("vehicle") or "")
    works = [w for w in WORKS if w in (given.get("works") or [])]
    if len(name) < 2:
        raise ToolError("Ask their name.")
    if len(town) < 2:
        raise ToolError("Ask their town.")
    if not works or vehicle not in VEHICLES:
        raise ToolError("Ask what work they do and how they come (which vehicle, or on foot).")
    cannot = [w for w in works if w not in FITS[vehicle]]
    if cannot:
        raise ToolError(f"{', '.join(WORKS[w][1][2] for w in cannot)} does not go with coming by {VEHICLES[vehicle][2]}: ask them which one is right.")
    trades = [t for t in TRADES if t in (given.get("trades") or [])] if "home_work" in works else []
    if "home_work" in works and not trades:
        raise ToolError("Ask which works at homes they can do.")
    try:
        km = min(200.0, max(0.5, float(given.get("km") or 5)))
    except (TypeError, ValueError):
        km = 5.0
    number = re.sub(r"[^A-Za-z0-9]", "", str(given.get("vehicle_number") or "")).upper()[:20]
    return {"name": name, "town": town, "works": works, "trades": trades, "vehicle": vehicle, "vehicle_number": number, "km": km}


def body(c: dict[str, Any]) -> dict[str, Any]:
    """The application as ``delivery.PartnerBody`` takes it."""
    return {"name": c["name"], "services": list(dict.fromkeys(s for w in c["works"] for s in WORKS[w][0])), "trades": c["trades"], "vehicle": c["vehicle"],
            "vehicle_number": c["vehicle_number"], "town": c["town"], "radius_km": c["km"], "trip_location_consent": True}


def question(c: dict[str, Any], at: int) -> str:
    works = ", ".join(WORKS[w][1][at] for w in c["works"]) + (f" ({', '.join(TRADES[t][at] for t in c['trades'])})" if c["trades"] else "")
    ride = VEHICLES[c["vehicle"]][at] + (f" {c['vehicle_number']}" if c["vehicle_number"] else "")
    return (f"{c['name']}, {c['town']}. పని: {works}. వచ్చేది: {ride}. చుట్టూ {c['km']:g} కి.మీ. మీరు ఉన్న చోటు ట్రిప్ లేదా పని ఉన్నప్పుడే కనిపిస్తుంది. ఇలా పంపనా?",
            f"{c['name']}, {c['town']}। काम: {works}। आना: {ride}। आसपास {c['km']:g} किमी। आपकी जगह सिर्फ़ ट्रिप या काम के समय दिखेगी। ऐसे भेज दूँ?",
            f"{c['name']}, {c['town']}. Work: {works}. Comes by: {ride}. Within {c['km']:g} km. Your place is seen only during a trip or job. Shall I send it?")[at]


def record_words(record: Optional[dict[str, Any]]) -> str:
    if not record:
        return "none yet"
    state = {"PENDING_REVIEW": "sent, ASKODOX's people are looking at it", "ACTIVE": "accepted, may work", "DRAFT": "sent back to be corrected", "REJECTED": "not accepted",
             "PAUSED": "paused by ASKODOX", "DISABLED": "closed by ASKODOX"}.get(record["status"], record["status"])
    papers = ", ".join(PAPERS.get(d, ("", "", d))[2] for d in record.get("docs_missing") or [])
    works = [w for w, (services, _) in WORKS.items() if set(services) & set(record.get("services") or [])]
    return (f"{state}. Name {record.get('name')}, town {record.get('town')}, works {', '.join(works)}" + (f" ({', '.join(record.get('trades') or [])})" if record.get("trades") else "")
            + f", vehicle {record.get('vehicle')}, {record.get('radius_km')} km. " + (f"Papers not seen yet: {papers}. " if papers else "Papers seen. ")
            + (f"What ASKODOX's people wrote: {record['review_note']}. " if record.get("review_note") else "") + ("Taking work now." if record.get("available") else "Not taking work now."))


_MONEY = re.compile(r"(?:₹|Rs\.?)\s*\d|\d[\d,]*\s*(?:రూపాయ|rupees|रुपय|వేల|हज़ार|thousand)", re.IGNORECASE)


def wrong(reply: str, said: str, language: str) -> str:
    if _MONEY.search(reply) and not _MONEY.search(said):
        return "never name an amount they may earn: nobody knows it."
    if re.search(r"(?:ఆధార్|ఆధార|aadhaar|OTP|ఓటీపీ|PIN|आधार)[^.?!]*(?:నంబర్|number|नंबर|చెప్ప|బతా|tell)", reply, re.IGNORECASE):
        return "never ask for the number of an ID or an OTP."
    if "?" in reply and re.search(r"(?:బండి|ఆటో|బైక్|కారు|vehicle|गाड़ी|bike|auto)[^.?!]*(?:నంబర్|number|नंबर|రకం|type|कौन)", reply, re.IGNORECASE):
        return "never ask for a vehicle number or its kind. Name, town, work and vehicle known = call `propose` now; else ask only for what is missing of these four."
    if language in ("te", "hi") and len(re.findall(r"[A-Za-z]", reply)) > 25 and not re.search(r"[\u0900-\u0d7f]", reply):
        return f"answer in {_LANG[language]}."
    return ""


def turn(state: dict[str, Any], words: str, work: Any, *, ask: Callable[..., dict[str, Any]], language: str = "te", known: str = "",
         before: Optional[list[dict[str, Any]]] = None) -> Optional[dict[str, Any]]:
    """One thing they said -> {"reply", "chips", "state", "wrote"}; None = not for this talk."""
    from app.services.shop_talk import _EDIT, _NO, _YES, _own_language

    words, at = str(words or "").strip()[:1500], _at(language)
    said = re.sub(r"[.!,।\s]+", " ", words).strip().casefold()
    waiting, asked = state.get("waiting"), bool(state.get("waiting") and state.get("asked"))
    talk = list(state.get("talk") or []) or [{"role": "assistant" if t.get("role") == "assistant" else "user", "text": str(t.get("text") or "")[:600]}
                                             for t in (before or [])[-6:] if str(t.get("text") or "").strip()]
    calls = 0

    def done(reply: str, *, waits: Any = None, asks: bool = False, wrote: int = 0) -> dict[str, Any]:
        kept = [*talk, {"role": "user", "text": words}, {"role": "assistant", "text": reply}][-KEEP_TURNS:]
        return {"reply": reply, "chips": list(CHIPS.get(language, CHIPS["en"])) if asks else [], "wrote": wrote, "calls": calls,
                "state": {"talk": kept, "waiting": waits, "asked": asks, "last": reply}}

    def send() -> dict[str, Any]:
        try:
            record = work.send(body(waiting))
        except PosError as error:
            from app.services.error_words import telugu

            return done((telugu(error.message) or error.message) if at == 0 else error.message, waits=waiting)
        papers = ", ".join(PAPERS.get(d, (d, d, d))[at] for d in record.get("docs_missing") or [])
        return done((f"పంపాను. మా వాళ్లు ఫోన్ చేసి మీ పత్రాలు ({papers}) చూస్తారు, సిద్ధంగా పెట్టుకోండి. ఓకే అయ్యాక మీకు చెప్తాను, అప్పటి నుంచి పని తీసుకోవచ్చు.",
                     f"भेज दिया। हमारे लोग फ़ोन करके आपके काग़ज़ ({papers}) देखेंगे, तैयार रखिए। मंज़ूर होते ही बताऊँगा, तब से काम ले सकते हैं।",
                     f"Sent. Our people will call you and look at your papers ({papers}), so keep them ready. I will tell you when it is accepted; from then you can take work.")[at], wrote=1)

    if asked and said in _YES:
        return send()
    if waiting and said in _YES:
        return done(question(waiting, at), waits=waiting, asks=True)
    if waiting and said in _NO:
        return done(("సరే, పంపలేదు. ఎప్పుడైనా చెప్పండి.", "ठीक है, नहीं भेजा। जब चाहें बताइए।", "Okay, not sent. Tell me any time.")[at])
    if waiting and said in _EDIT:
        return done(("ఏం మార్చాలో చెప్పండి.", "क्या बदलना है, बताइए।", "Tell me what to change.")[at], waits=waiting)

    held = (("WAITING FOR THEIR YES: " if asked else "NOT AGREED YET: ") + question(waiting, 2)) if waiting else "Nothing waits for their yes."
    system = SYSTEM % {"language": _LANG.get(language, "the language they write in"), "record": record_words(work.record()), "known": known or "nothing", "waiting": held}
    messages: list[dict[str, Any]] = []
    for t in [*talk, {"role": "user", "text": words}]:
        if messages and messages[-1]["role"] == t["role"]:
            messages[-1]["content"] += "\n" + t["text"]
        elif messages or t["role"] == "user":
            messages.append({"role": t["role"], "content": t["text"]})
    note, checked, everything = "", 0, words + " ".join(t["text"] for t in talk)
    for _round in range(MAX_ROUNDS):
        data = ask(system=system + note, tools=TOOLS, messages=messages)
        calls += 1
        blocks = [b for b in (data.get("content") or []) if isinstance(b, dict)]
        uses = [b for b in blocks if b.get("type") == "tool_use"]
        reply = _own_language(" ".join(re.sub(r"[*_#`]+", "", str(b.get("text") or "")).strip() for b in blocks if b.get("type") == "text").strip(), language)
        if not uses:
            why = wrong(reply, everything, language) if reply else "say something to them."
            if not why:
                return done(reply, waits=waiting)
            if checked >= 2:
                break
            checked, note = checked + 1, f"\n\nBEFORE YOU ANSWER THIS TIME: {why}"
            continue
        answers = []
        for use in uses:
            given, name = use.get("input") if isinstance(use.get("input"), dict) else {}, use.get("name")
            try:
                if name == "leave":
                    return None
                if name == "propose":
                    c = check(given)
                    record = work.record()
                    if record and record["status"] in ("PAUSED", "DISABLED"):
                        raise ToolError("ASKODOX's people closed their work: only they can open it again. Say so kindly.")
                    return done(question(c, at), waits=c, asks=True)
                if name == "confirm":
                    if not asked:
                        raise ToolError("Nothing waits for a yes: use `propose` first.")
                    return send()
                if name == "drop":
                    return done(("సరే, పంపలేదు.", "ठीक है, नहीं भेजा।", "Okay, not sent.")[at])
                if name == "work_now":
                    if work.record() is None:
                        raise ToolError("They have not joined yet: take them in first.")
                    work.switch(bool(given.get("on")))
                    return done((("సరే, ఇప్పటి నుంచి పని వస్తే అడుగుతాను.", "ठीक है, अब काम आएगा तो पूछूँगा।", "Okay, from now I ask you when work comes.") if given.get("on") else
                                 ("సరే, మళ్లీ చెప్పే వరకు పని అడగను.", "ठीक है, जब तक न कहें काम नहीं पूछूँगा।", "Okay, I ask for no work until you say so."))[at], waits=waiting, wrote=1)
                raise ToolError("No such tool.")
            except ToolError as error:
                told = str(error)
            except PosError as error:
                told = error.message
            answers.append({"type": "tool_result", "tool_use_id": use.get("id"), "content": told, "is_error": True})
        messages += [{"role": "assistant", "content": blocks}, {"role": "user", "content": answers}]
    raise RuntimeError("the model gave no usable words")
