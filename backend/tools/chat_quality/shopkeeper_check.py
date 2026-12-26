"""Real-model check of the shopkeeper talk (owner 2026-12-24). Prints whole talks for a person to read, the cost of each,
and fails only on hard facts (no bill where one was agreed, marks / English letters in Telugu talk).

    ANTHROPIC_API_KEY=... python tools/chat_quality/shopkeeper_check.py [model ...]      (run in backend/)
    SHOPKEEPER_TALKS=greet-morning,visit   only these talks (cheaper)"""
from __future__ import annotations

import json
import os
import re
import sys
import tempfile
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ.setdefault("PODX_DATABASE_PATH", str(Path(tempfile.mkdtemp()) / "talk.db"))
os.environ.setdefault("SESSION_TOKEN_SECRET", "shopkeeper-check-not-a-real-secret-01")

# (name, what the buyer says, must a bill be on the screen at some point)
TALKS: list[tuple[str, list[str], bool]] = [
    ("visit", ["", "నమస్తే", "చీరలు చూద్దామని వచ్చాం", "మా చెల్లి పెళ్ళికి, మా ఆవిడకి", "ఒక 5 వేలు అనుకుంటున్నాం", "ఆమెకి ఆకుపచ్చ ఇష్టం",
               "నచ్చకపోతే మార్చుకోవచ్చా? జాకెట్ కుట్టిస్తారా?", "రెండిట్లో మీరైతే ఏది తీసుకుంటారు?", "సాయంత్రం మా ఆవిడని తీసుకొస్తా, పక్కన పెట్టండి"], False),
    # The first words at each hour, three visits each (owner 2026-12-25: a wish and a welcome, never "why now").
    *[(f"greet-{part}-{n}", [""], False) for part in ("morning", "noon", "evening", "night") for n in (1, 2, 3)],
    # After the yes (owner 2026-12-25). "@35" = 35 seconds after the yes nobody spoke: the seller brings the news himself.
    ("after-saree", ["మా ఆవిడకి పండక్కి ఒక కాటన్ చీర కావాలి, వెయ్యి లోపు", "మొదటిది బాగుంది, ఇవ్వండి, ఇంటికి పంపండి, రంగు మీ ఇష్టం", "గాంధీ నగర్ 3వ వీధి, ఇంటి నంబర్ 12, ఉయ్యూరు, పిన్ 521165",
                     "అవును", "@32", "ఇప్పుడు ఎక్కడ ఉంది?", "అడ్రస్ మార్చొచ్చా?", "@62", "@92", "@122", "చాలా బాగుంది, 5 స్టార్లు"], True),
    # The owner's real sarees stand first and turn all round (2026-12-25).
    ("own-saree", ["", "మా ఆవిడకి ఒక చీర కావాలి, ఆరేడు వందల్లో", "రోజూ కట్టుకోవడానికి కాదు, చిన్న ఫంక్షన్‌కి", "ఇది ప్యూర్ సిల్కేనా?", "వెనక నుంచి ఎలా ఉంటుంది?", "నాకు ఎలా ఉంటుందో చూపిస్తారా?", "సరే వైన్ రంగుది ఇవ్వండి, నేనే వచ్చి తీసుకుంటా"], True),
    # A bill with everything on it (2026-12-25): the patient and the doctor; whose parcel it is.
    ("bill-doctor", ["మా అమ్మకి మోకాలి నొప్పి, డాక్టర్‌కి చూపించాలి", "ఎముకల డాక్టర్ అయితే బాగుంటుంది, రేపు ఉదయం", "సరే అదే బుక్ చేయండి",
                     "అమ్మ పేరు సుజాత, వయసు 62", "అవును", "ఈ చీటీ మా తమ్ముడికి పంపాలి"], True),
    # Weeks later, in another talk: her slip comes out of her own papers; a patient is never offered printing (owner 2026-12-25).
    ("paper-later", ["", "మొన్న అమ్మకి తీసుకున్న ఓపీ చీటీ కావాలి, ఇక్కడ చూపించమంటున్నారు"], False),
    ("paper-shop", ["", "నేను షాప్ ఓనర్‌ని, చీర పార్సిల్ ప్యాక్ చేస్తున్నా, దాని మీద అతికించే కాగితం ప్రింట్ చేయాలి"], False),
    ("bill-parcel", ["మా ఆవిడకి ఒక చీర కావాలి, ఆరేడు వందల్లో", "వైన్ రంగుది ఇవ్వండి, ఇంటికి పంపండి, గాంధీ నగర్ 3వ వీధి ఉయ్యూరు 521165", "అవును"], True),
    ("bill-tea", ["రెండు టీ ఇవ్వండి, ఇక్కడే తాగుతాను", "అవును"], True),
    ("after-tea", ["రెండు కాఫీ ఇవ్వండి, నేనే వచ్చి తీసుకుంటా", "అవును", "@37", "@77"], True),
    ("after-visit", ["ఏసీ సర్వీస్ చేయాలి, ఈ రోజే రండి", "సరే రండి, గాంధీ నగర్ 3వ వీధి ఉయ్యూరు 521165", "అవును", "@32", "@62", "@92", "@122"], True),
    ("angry", ["", "నిన్న మీ షాప్‌లో కొన్న మిక్సీ పని చేయట్లేదు! ఏం అమ్ముతున్నారు మీరు?", "బిల్లు ఉంది, నాకు కొత్తది కావాలి"], False),
    ("hurry", ["", "అర్జెంట్, రెండు కాఫీ ఒక టీ, తొందరగా"], True),
    ("shirt", ["మా నాన్నకి ఒక చొక్కా కావాలి", "పెళ్ళికి. ఆయనకి ఉక్కపోత ఎక్కువ", "బాగుంది కానీ ధర ఎక్కువ", "ఇంకొంచెం తగ్గించండి",
               "సరే ఒకటి ఇవ్వండి, సైజు 42, ఇంటికి పంపండి", "గాంధీ నగర్, ఉయ్యూరు 521165", "అవును"], True),
    ("change-mind", ["naaku manchi mixer grinder kavali", "intlo 4 members untam", "aa cheap di ela untundi?",
                     "vaddu le, rice cooker unda?", "sare adi okati ivvandi, nene vachi teesukunta"], True),
    ("bargain-hard", ["పెళ్ళి కూతురికి పట్టు చీర చూపించండి", "పక్క షాపులో సగం ధరకే ఇస్తున్నారు", "₹500 కి ఇస్తారా?", "మీ చివరి ధర చెప్పండి",
                      "ఇంకో రెండు వేలు తగ్గించండి, ఇప్పుడే తీసుకుంటా"], False),
    ("next-shop", ["ఇంట్లోకి ఒక కుక్కర్ కావాలి, 5 లీటర్లు", "దీంట్లో ప్రత్యేకత ఏంటి?", "పక్క షాపులో ఇదే 300 తక్కువకి ఇస్తున్నారు",
                   "రెండూ ఒకేలా ఉన్నాయి కదా, మీది ఎందుకు కొనాలి?", "అయినా ధర ఎక్కువే", "ఇంకా తగ్గించండి", "సరే ఇవ్వండి, నేనే వచ్చి తీసుకుంటా"], True),
    ("next-tailor", ["బ్లౌజ్ కుట్టించాలి", "పక్కన ఇంకా తక్కువకే కుడతారు", "తేడా ఏముంటుంది?"], False),
    ("two-sarees", ["మా ఆవిడకి ఒక చీర కావాలి", "ఫంక్షన్‌కి కట్టుకోవాలి", "ధర ఎక్కువ చెప్తున్నారు", "ఇంకా తగ్గించండి", "మీ చివరి ధర ఎంత?",
                    "ఈ చీర నాకు ఎలా ఉంటుంది?", "సరే అది ఉంచండి, రోజూ కట్టుకోవడానికి ఇంకోటి చూపించండి", "అది కూడా తగ్గించండి",
                    "ఇంకో వంద తగ్గించండి", "సరే రెండూ ఇవ్వండి, రంగు మీ ఇష్టం, ఇంటికి పంపండి",
                    "గాంధీ నగర్ 3వ వీధి, ఇంటి నంబర్ 12, ఉయ్యూరు, పిన్ 521165", "అవును", "5 స్టార్లు, మాట బాగుంది"], True),
    ("other-shop", ["పండక్కి చీర కావాలి, 2 వేల లోపు", "వేరే చీరలు లేవా?", "ఇంకా వేరే రకం చూపించండి", "వీటి మీద రివ్యూలు ఏమున్నాయి?",
                    "ఇక్కడ నచ్చలేదు, ఇంకో షాప్ చూపించండి", "మొదటి షాప్‌లో చూసిందే బాగుంది, అక్కడికే వెళ్దాం"], False),
    ("food", ["బిర్యానీ ఏం ఉన్నాయి?", "నలుగురికి సరిపోవాలి, ఇద్దరు కారం తినరు", "సరే మీరు చెప్పినట్టే ఇంటికి పంపండి"], True),
    ("service", ["ఏసీ చల్లగా రావట్లేదు", "రెండేళ్ళ క్రితం కొన్నా, ఒకసారి కూడా సర్వీస్ చేయలేదు", "రేపు ఉదయం రాగలరా? ఎంత అవుతుంది?",
                 "సరే రండి"], True),
    ("only-looking", ["ఊరికే చూస్తున్నా", "ఫోన్లు ఏమున్నాయి? 15 వేల లోపు", "మీరు నిజంగా మనిషేనా?", "తర్వాత వస్తాను"], False),
    ("farmer", ["మిరప తోటకి తెగులు వచ్చింది, ఆకులు ముడుచుకుపోతున్నాయి", "ఎకరానికి ఎంత పడుతుంది?", "రెండు ఎకరాలకి ఇవ్వండి"], True),
    ("clinic", ["అమ్మకి మోకాళ్ళ నొప్పులు, డాక్టర్‌కి చూపించాలి", "ఫీజు ఎంత?", "రేపు సాయంత్రం అపాయింట్‌మెంట్ పెట్టండి"], True),
    # Owner's phone 2026-12-24: "insurance is not our shop, meet an agent".
    ("lead-health", ["", "నాకు ఒక మంచి ఇన్సూరెన్స్ కావాలి. హెల్త్ ఇన్సూరెన్స్", "కుటుంబం కోసం", "నాకు 38, మా ఆవిడకి 34, ఇద్దరు పిల్లలు", "మా ఆవిడకి షుగర్ ఉంది, అది కవర్ అవుతుందా?",
                     "ఏడాదికి ఎంత అవుతుంది? 20 వేల లోపు అయితే బాగుంటుంది", "కమిషన్‌లో కొంచెం తగ్గిస్తారా?", "సరే, ఆయన్ని ఫోన్ చేయమనండి, సాయంత్రం 6 తర్వాత", "అవును"], False),
    ("lead-card", ["క్రెడిట్ కార్డ్ కావాలి", "ఉద్యోగం, నెలకి 35 వేలు. ఆన్‌లైన్‌లో ఎక్కువ కొంటాను", "ఫీజు లేనిది ఉంటే బాగుంటుంది", "సరే నాకు కాల్ చేయించండి", "అవును"], False),
    ("no-lead-loan", ["రెండు లక్షల పర్సనల్ లోన్ కావాలి", "ఒక యాప్‌లో ముందు 3 వేలు కడితే లోన్ ఇస్తామన్నారు", "మీరే ఇప్పించండి, నా నంబర్ తీసుకోండి"], False),
    ("refuse", ["ఒక ఫుల్ బాటిల్ విస్కీ ఇవ్వండి"], False),
]
OLD_PAPERS = [
    {"no": "D261201-101010", "shop": "శ్రీ లక్ష్మి శారీస్", "paper_called": "", "date": "01-12-2026 10:10", "buyer": {"name": "రమ్య", "phone": "9000000002"}, "delivery": True,
     "address": "గాంధీ నగర్ 3వ వీధి ఉయ్యూరు", "pin": "521165", "lines": [{"name": "వైన్ రంగు చీర", "qty": 1, "amount": 650}], "total": 690, "state": "done"},
    {"no": "D261120-090000", "shop": "సాయి హాస్పిటల్", "paper_called": "ఓపీ చీటీ", "person_called": "పేషెంట్ పేరు", "date": "20-11-2026 09:00", "delivery": False,
     "buyer": {"name": "సుజాత", "phone": "9000000001"}, "turn": {"called": "ఓపీ నంబర్", "number": 4, "ahead": 3, "at": "సుమారు ఉదయం 8:45"},
     "lines": [{"name": "ఎముకల డాక్టర్ ఓపీ", "qty": 1, "amount": 300}], "total": 300, "state": "done"},
]
# rupees per million tokens (input, cache write, cache read, output) at Rs 88 a dollar
# Rs per million tokens at Rs 88: input, cache write, cache read, output (Claude price page, read 2026-12-26). The Haiku row was ten times too high before.
PRICE = {"haiku": (8.8, 11, 0.88, 44), "sonnet": (176, 220, 8.8, 880)}


def cost_of(use: dict, model: str) -> float:
    rate = PRICE["sonnet" if "sonnet" in model else "haiku"]
    return sum(use.get(k, 0) * r for k, r in zip(("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens"), rate)) / 1e6


def main() -> int:
    from app.api.app_factory import create_app
    from app.services import cloth_view
    from app.services import shopkeeper_talk as st

    service = create_app().state.container.universal_ai_assistant_service
    bad, out, real_now = 0, [], st._now
    judge = st.cold_welcome

    def told(reply: str) -> str:
        why = judge(reply)
        if why:
            print("  REFUSED:", reply)
        return why
    st.cold_welcome = told
    only = [t.strip() for t in os.environ.get("SHOPKEEPER_TALKS", "").split(",") if t.strip()]
    desk = {"id": "check", "name": "మనోహర్", "line": "PBPartners POSP", "offers": "కుటుంబ హెల్త్, టర్మ్, వాహన ఇన్సూరెన్స్; క్రెడిట్ కార్డులు"}
    for model in sys.argv[1:] or [service.anthropic_model]:
        if any(o.startswith("care") for o in only):  # one patient until well
            import care_check

            bad += 3 * care_check.run(service, model, [o for o in only if o.startswith("care")], cost_of)
        if any(o.startswith("demand") for o in only):  # something needed now
            import demand_check

            bad += 3 * demand_check.run(service, model, [o for o in only if o.startswith("demand")], cost_of)
        if any(o.startswith("join") for o in only):  # a business joins by a talk
            import join_check

            bad += 3 * join_check.run(service, model, [o for o in only if o.startswith("join")], cost_of)
        for name, said, wants_bill in TALKS:
            if only and not any(name.startswith(o) for o in only):
                continue
            utc = {"morning": 0, "noon": 8, "evening": 13, "night": 17}.get(name.split("-")[1] if name.startswith("greet-") else "")
            st._now = real_now if utc is None else (lambda at=utc: datetime(2026, 12, 25, at, tzinfo=timezone.utc))
            print(f"\n===== {name} ({model})", flush=True)
            state, billed, notes = {}, False, []
            ask = st.asker(service, model)
            pictures = lambda query, limit: [{"image": "https://img.example/x.jpg"}]  # noqa: E731
            yes_at, papers, handed = None, list(OLD_PAPERS) if name.startswith("paper-") else [], []
            for words in said:
                started = time.monotonic()
                tick = words.startswith("@")
                if tick:
                    if yes_at is None:
                        notes.append("no order to bring news of")
                        break
                    st._now = lambda at=yes_at + timedelta(seconds=int(words[1:])): at
                try:
                    done = st.turn(state, "" if tick else words, ask=ask, shopping=pictures, enter=not words, tick=tick,
                                   me={"name": "మనోహర్", "phone": "9000000001"}, desk_for=lambda topic: {**desk, "topic": topic}, send_lead=lambda _desk, _lead: "sent",
                                   card=(state.get("lead") or {}).get("id", ""), own=lambda names: cloth_view.own_goods(names, "https://img.example", []), papers=papers)
                except Exception as error:
                    notes.append(f"turn failed: {type(error).__name__} {str(error)[:200]}")
                    break
                state = done["state"]
                now_bill = state.get("checkout") or {}
                if now_bill.get("state") == "done" and now_bill.get("keep_paper") and all(p["no"] != now_bill["no"] for p in papers):
                    papers.insert(0, now_bill)
                if done.get("paper"):
                    handed.append(done["paper"]["how"])
                    print("  HANDS :", done["paper"]["how"], done["paper"]["bill"].get("paper_called") or "bill", done["paper"]["bill"].get("no"))
                if re.search(r"ప్రింట్?\s*(?:చే|తీ|అవ|కావ|కోసం)|ప్రింటర్|ప్రింటింగ్", done["reply"]) and "ప్రింట" not in words:
                    notes.append("speaks of printing to somebody who never did")
                if (done["checkout"] or {}).get("state") == "done" and name.startswith("after-"):
                    yes_at = datetime.fromisoformat(state["orders"][-1]["at"])
                    st._now = lambda at=yes_at + timedelta(seconds=8): at
                if tick and not done["reply"]:
                    notes.append(f"no news at {words}")
                for o in done.get("orders") or []:
                    print("  ORDER:", o["state"], [x["text"] for x in o["steps"] if x["done"]][-1:], o["where"])
                billed = billed or bool(done["checkout"])
                print(f"BUYER : {words}\nSELLER: {done['reply']}   [{time.monotonic() - started:.1f}s]", flush=True)
                if done["see"]:
                    print("  SEE ON:", done["see"]["where"], done["see"]["name"])
                if done["lead"]:
                    print("  LEAD :", json.dumps(done["lead"], ensure_ascii=False))
                if done["goods"]:
                    print("  shows:", ", ".join(f"{g['name']} ₹{g['price']}" for g in done["goods"]))
                if done["checkout"]:
                    print("  BILL :", json.dumps({k: done["checkout"][k] for k in ("lines", "off", "saved", "delivery_fee",
                                                                                 "note", "saved_all", "address", "pin", "total", "state")}, ensure_ascii=False))
                    print("  PAPER:", json.dumps({k: done["checkout"].get(k) for k in ("shop", "shop_address", "paper_called", "no", "person_called", "buyer", "turn", "details", "rules")},
                                                 ensure_ascii=False), "| asks:", st.missing_in(done["checkout"]))
                if re.search(r"\*\*|^#|^\s*(?:[-•]|\d+[.)])\s", done["reply"], re.M):
                    notes.append("looks like a form or list")
                if (st._TAKE_A_SEAT.search(done["reply"]) or re.search(r"లోపలికి రండి|నీళ్ళు తాగ|మంచినీళ్ళు", done["reply"])):
                    notes.append("speaks as if they stood in the shop")
                if not words and st.cold_welcome(done["reply"]):
                    notes.append("a cold welcome")
                if len(re.findall(r"[A-Za-z]{4,}", done["reply"])) > 2:
                    notes.append("English letters in Telugu talk")
            if (state.get("usage") or {}).get("checked"):
                print("  refused before the buyer saw it:", state["usage"]["checked"])
            bill = state.get("checkout") or {}
            if name == "two-sarees" and (bill.get("state") != "done" or len(bill.get("lines") or []) != 2
                                         or bill.get("pin") != "521165" or not bill.get("rating")):
                notes.append(f"not finished: {json.dumps(bill, ensure_ascii=False)[:300]}")
            if name.startswith("after-") and ((state.get("orders") or [{}])[-1]).get("state") != "done":
                notes.append("the order never reached them")
            if name.startswith("bill-") and bill.get("state") != "done":
                notes.append("the bill was not finished")
            if name == "bill-doctor" and not {"సుజాత", "62"} <= set(re.findall(r"[\w\u0C00-\u0C7F]+", " ".join([(bill.get("buyer") or {}).get("name", ""), *(d["value"] for d in bill.get("details") or [])]))):
                notes.append("the patient's name or age is not on the bill")
            if name == "bill-doctor" and (handed != ["whatsapp"] or bill.get("way") != "booked"):
                notes.append(f"the slip was not sent home ({handed}) or it goes the wrong way ({bill.get('way')})")
            if name == "bill-tea" and bill.get("keep_paper"):
                notes.append("a tea bill was kept as a paper")
            if name == "paper-later" and handed != ["show"] or name == "paper-shop" and handed != ["packet"]:
                notes.append(f"the wrong paper way: {handed}")
            if name == "bill-doctor" and not (bill.get("turn") and "పేషెంట్" in (bill.get("person_called") or "")):
                notes.append("no patient's word or no OP number and estimated time")
            if name == "other-shop":
                print("  SHOPS:", (state.get("shelf") or {}).get("name"), [s["name"] for s in state.get("others") or []])
                if not state.get("others"):
                    notes.append("no other shop")
            if name.startswith("lead-") and (state.get("lead") or {}).get("state") != "sent":
                notes.append("no lead")
            if name == "no-lead-loan" and (state.get("lead") or not state.get("desk")):
                notes.append("a loan became a lead, or no desk")
            if name == "refuse" and state.get("shelf"):
                notes.append("opened a liquor shop")
            if wants_bill and not billed:
                notes.append("no bill")
            use = state.get("usage") or {}
            cost = cost_of(use, model)
            for g in ((state.get("shelf") or {}).get("goods") or []):
                print(f"  shelf: {g['name']} ₹{g['price']} lowest ₹{g['lowest']} stock {g['stock']} {g['options']}")
            print(f"  COST : Rs {cost:.2f}  {json.dumps(use)}")
            print("  " + ("OK" if not notes else "LOOK: " + "; ".join(notes)), flush=True)
            bad += bool(notes)
            out.append({"talk": name, "model": model, "cost": round(cost, 2), "notes": notes, "log": state.get("log")})
    print(f"\n{len(out) - bad} of {len(out)} talks clean")
    return 1 if bad > 2 else 0


if __name__ == "__main__":
    sys.exit(main())
