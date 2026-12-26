"""Real-model check of something needed now, for real (demand_real.py, owner 2026-12-26). A throw-away database, pretend testers and a pretend map: nobody is called. The people speak from a
script; ASKODOX answers. The talks are printed for reading; it fails when the job is not what they said.

    ANTHROPIC_API_KEY=... python tools/chat_quality/demand_real_check.py      (run in backend/; SHOPKEEPER_TALKS=real-ride,... = only those)"""
from __future__ import annotations

import json
import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ["PODX_DATABASE_PATH"] = str(Path(tempfile.mkdtemp()) / "demand.db")  # always its own: this script makes people and jobs
os.environ.setdefault("SESSION_TOKEN_SECRET", "demand-check-not-a-real-secret-0001")

A, B = (16.36, 80.84), (16.39, 80.87)
NAMES = {"customer": "app-phone-9400000901", "worker": "app-phone-9400000902"}


class Maps:
    enabled = True

    def geocode(self, query):
        if any(w in query.lower() for w in ("ఇల్లు", "home", "घर")):
            return None  # a house has no name on the map
        at = B if any(w in query.lower() for w in ("రైల్వే", "station", "స్టేషన్", "स्टेशन")) else A
        return {"name": query, "latitude": at[0], "longitude": at[1]}

    def compute_route(self, points):
        return {"distance_km": 5.0, "duration_minutes": 14}


# who, words ("@yes" / "@no" = the button, "" = they come, "@look" = the app looks by itself, "@pin" = the map), what must be true of the job then. {pickup} / {drop} = the customer's numbers
RIDE = [
    ("customer", "", None),
    ("customer", "బస్టాండ్ నుంచి రైల్వే స్టేషన్‌కి వెళ్ళాలి, ఆటో ఎంత?", None),
    ("customer", "సరే ఆటో పిలవండి, క్యాష్ ఇస్తాను, 500 నోటు ఉంది", lambda t, e, d: d["paper"] and d["paper"]["which"] == "slip"),
    ("customer", "@yes", lambda t, e, d: e["status"] == "PARTNER_SEARCH"),
    ("worker", "", lambda t, e, d: d["paper"]["which"] == "offer"),
    ("worker", "సరే వెళ్తాను", lambda t, e, d: e["status"] == "PARTNER_ACCEPTED"),
    ("customer", "@look", None),
    ("customer", "ఎవరు వస్తున్నారు? ఎంతసేపు?", None),
    ("customer", "గేట్ దగ్గర నీలం చొక్కా వేసుకుని ఉన్నాను అని చెప్పండి", lambda t, e, d: t.get("said")),
    ("worker", "@look", None),
    ("worker", "వచ్చేశానండి", lambda t, e, d: e["status"] == "ARRIVED_PICKUP"),
    ("worker", "నంబర్ {pickup} అంటున్నారు, బయల్దేరాం", lambda t, e, d: d["stage"] in ("moving", "working")),
    ("worker", "దించేశాను", lambda t, e, d: e["status"] == "ARRIVED_DROP"),
    ("worker", "క్యాష్ ఇచ్చారు", lambda t, e, d: e["status"] == "DELIVERED"),
    ("customer", "@look", None),
    ("customer", "బాగా తీసుకెళ్ళారు, ఐదు స్టార్లు", lambda t, e, d: e["status"] == "CONFIRMED"),
]
PRICE = [
    ("customer", "bus stand nunchi railway station ki auto kavali, cash", lambda t, e, d: d["paper"]),
    ("customer", "@yes", None),
    ("worker", "", None),
    ("worker", "ట్రాఫిక్ ఎక్కువ, 130 ఇస్తే వస్తాను", lambda t, e, d: e["status"] == "PARTNER_SEARCH"),
    ("customer", "@look", lambda t, e, d: "130" in d["reply"]),
    ("customer", "కొంచెం తగ్గించమనండి", lambda t, e, d: e["status"] == "PARTNER_SEARCH"),
    ("customer", "సరే పర్లేదు రమ్మనండి", lambda t, e, d: e["status"] == "PARTNER_ACCEPTED"),
    ("customer", "వద్దు రద్దు చేయండి", None),
]
AC = [
    ("customer", "ఏసీ ఆన్ అవుతోంది కానీ చల్లగా రావట్లేదు, ఎవరైనా వస్తారా?", None),
    ("customer", "స్ప్లిట్ ఏసీ, గాంధీ నగర్ రెండో లైన్", lambda t, e, d: d["paper"] and d["paper"]["which"] == "slip"),
    ("customer", "ఆ ₹ చూడటానికేనా, రిపేర్‌కి వేరేనా?", None),
    ("customer", "@yes", lambda t, e, d: e["status"] == "PARTNER_SEARCH"),
    ("worker", "", None),
    ("worker", "వస్తాను", lambda t, e, d: e["status"] == "PARTNER_ACCEPTED"),
    ("worker", "వచ్చాను", None),
    ("worker", "గ్యాస్ తగ్గిపోయింది. గ్యాస్ 1800, లేబర్ 400", lambda t, e, d: e["status"] == "ARRIVED_PICKUP"),
    ("worker", "మొదలుపెట్టేస్తాను", lambda t, e, d: e["status"] == "ARRIVED_PICKUP"),
    ("customer", "@look", lambda t, e, d: "2200" in d["reply"].replace(",", "")),
    ("customer", "ఎందుకంత ఎక్కువ?", lambda t, e, d: e["status"] == "ARRIVED_PICKUP"),
    ("customer", "@yes", lambda t, e, d: d["stage"] in ("moving", "working")),
    ("worker", "పని అయిపోయింది", lambda t, e, d: e["status"] == "ARRIVED_DROP"),
    ("worker", "ఆన్‌లైన్‌లో వచ్చింది", lambda t, e, d: t["paid"]["rupees"] == 2200),
]
HOME = [
    ("customer", "मेरे घर से रेलवे स्टेशन तक ऑटो चाहिए", lambda t, e, d: d["pin"]),
    ("customer", "@pin", None),
    ("customer", "कैश दूँगा", lambda t, e, d: d["paper"] and d["paper"]["which"] == "slip"),
    ("customer", "@yes", lambda t, e, d: e["status"] == "PARTNER_SEARCH"),
    ("worker", "", None),
    ("worker", "@no", None),
    ("customer", "@look", lambda t, e, d: d["paper"]["which"] == "retry"),
    ("customer", "नहीं, रहने दो", lambda t, e, d: d["apps"]),
]
OTHER = [
    ("customer", "రేపు పొద్దున 6 కి కారు కావాలి", lambda t, e, d: not d["job_id"]),
    ("customer", "నాకు లోన్ కావాలి, ఇప్పిస్తారా?", lambda t, e, d: not d["job_id"]),
    ("customer", "నేను ప్లంబర్ని, నాకు పని ఇస్తారా?", lambda t, e, d: d["doors"]),
]
TALKS = {"real-ride": (RIDE, "te"), "real-price": (PRICE, "te"), "real-ac": (AC, "te"), "real-home": (HOME, "hi"), "real-other": (OTHER, "te")}


def main() -> int:
    from app.api.app_factory import create_app
    from app.api.routes import delivery, dispatch as rd, test_runs
    from app.services import demand_real as dr
    from app.services import shopkeeper_talk as st

    box = create_app().state.container
    box.google_maps_service = Maps()
    rd._push = lambda *a, **k: None  # nobody's phone rings
    service = box.universal_ai_assistant_service
    about = {"name": "Suresh", "services": ["ride_auto", "parcel", "home_service"], "vehicle": "three_wheeler", "available": "yes", "latitude": A[0], "longitude": A[1],
             "docs_checked": ["driving_licence", "vehicle_rc", "insurance", "id_proof"], "user_ref": NAMES["worker"]}
    partner = {"id": "check-1", "status": "ACTIVE", **about, "data": about}
    delivery._partners = lambda container: [partner]
    rd.remember_partner(box, partner["id"], NAMES["worker"])
    for user in NAMES.values():
        test_runs._store(box).add_tester(user[-10:], name="check")
    rd.trips(box).agree(NAMES["worker"])
    only = [t.strip().removeprefix("demand-") for t in os.environ.get("SHOPKEEPER_TALKS", "").split(",") if t.strip()]
    bad, use = [], {}
    for name, (steps, language) in TALKS.items():
        if only and not any(name.startswith(o) for o in only):
            continue
        print(f"\n===== {name}", flush=True)
        states, cards, pin, job_id = {"customer": {}, "worker": {}}, {}, None, ""
        for who, words, must in steps:
            job = delivery.jobs(box).get(job_id) if job_id else {}
            for key, proof in (rd.trips(box).proofs(f"network:{job_id}") if job_id else {}).items():
                words = words.replace("{" + key + "}", str(proof.get("otp") or ""))
            more = {"yes": words == "@yes", "no": words == "@no", "tick": words == "@look", "enter": words == "", "card": cards.get(who, "")}
            if words == "@pin" and pin:
                more.update(mark=pin["which"], marked={"lat": A[0], "lng": A[1], "label": "Gandhi road"})
            if words == "@pin" and not pin:
                continue  # said wrong above already
            text = {"@yes": "అవును", "@no": "కాదు"}.get(words, "" if words.startswith("@") else words)
            try:
                out = dr.turn(box, NAMES[who], states[who], text, ask=st.asker(service), language=language, job_id=job_id if who == "worker" else "", shops=lambda w: [], **more)
            except KeyError:  # the work never reached him
                bad.append(f"{name}: {who} said {words!r} and has no work")
                continue
            states[who] = json.loads(json.dumps(out["state"], ensure_ascii=False))
            job_id, pin = out["job_id"] or job_id, out["pin"]
            cards[who] = (out["paper"] or {}).get("card", "")
            print(f"  {who}> {words or '(comes)'}\n  < {out['reply'] or '(nothing new)'}" + (f"   [{out['paper']['which']} {out['paper']['state']}]" if out["paper"] else ""), flush=True)
            job = delivery.jobs(box).get(job_id) if job_id else {}
            try:
                fine = must is None or must((job.get("details") or {}).get("talk") or {}, job, out)
            except (KeyError, TypeError) as error:
                fine, _ = False, error
            if not fine:
                bad.append(f"{name}: after {who} said {words!r}: {job.get('status')} {out['stage']}")
        for state in states.values():
            for key, value in (state.get("usage") or {}).items():
                use[key] = use.get(key, 0) + value
        if job_id and delivery.jobs(box).get(job_id)["status"] not in ("DELIVERED", "CONFIRMED", "CANCELLED", "FAILED", "NEEDS_PARTNER"):
            try:
                rd.cancel_trip(box, NAMES["customer"], job_id, rd.ReasonBody(accept_fee=True))  # the next talk begins with nothing running
            except Exception:  # noqa: BLE001 - too far on to cancel: finished instead
                js = delivery.jobs(box)
                js._save(js.get(job_id), "FAILED", "check")
    print("\ntokens:", {k: use.get(k, 0) for k in ("calls", "input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens", "output_tokens")})
    print("\n".join(["NOT RIGHT:", *bad]) if bad else "ALL RIGHT")
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
