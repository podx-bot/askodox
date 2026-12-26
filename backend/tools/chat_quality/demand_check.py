"""Real-model check of something needed now (owner 2026-12-25). The people speak from a script, the way real ones do; ASKODOX answers. Prints the whole talk and checks what must stand
in the job. Run through shopkeeper_check.py (talks "demand...")."""
from __future__ import annotations

import time

from app.services import demand_talk as dt
from app.services import shopkeeper_talk as st

# (who, words, what must be true after it); "" = that person comes and ASKODOX speaks first, "STEP" = a little time passes, {code} = the customer's number
AC = [
    ("customer", "", None),
    ("customer", "ఏసీ ఆన్ అవుతోంది కానీ చల్లగా రావట్లేదండి", None),
    ("customer", "స్ప్లిట్ ఏసీ. మా ఇల్లు గాంధీ నగర్ రెండో లైన్, సాయిబాబా గుడి దగ్గర. ఇప్పుడే రావాలి", lambda j: j["to"]),
    ("customer", "ఆన్‌లైన్‌లో ఇస్తాను", lambda j: j["stage"] == "slip" and j["pay"] == "online"),
    ("customer", "సరే పంపండి", lambda j: j["stage"] == "finding"),
    ("worker", "", None),
    ("worker", "చాలా దూరం, కుదరదు", lambda j: j["person"]["en"] == "Suresh"),
    ("worker", "", None),
    ("worker", "సరే వెళ్తాను", lambda j: j["stage"] == "coming"),
    ("customer", "ఎవరు వస్తున్నారు? ఎంతసేపు?", None),
    ("customer", "రెండో అంతస్తు అని చెప్పండి ఆయనకి", lambda j: any(m["to"] == "worker" for m in j["said"]) or "రెండో" in j["note"]),
    ("customer", "STEP", lambda j: j["stage"] == "there"),
    ("worker", "గ్యాస్ తగ్గిపోయింది. గ్యాస్ నింపాలి 1800, లేబర్ 400", lambda j: j["work"] and sum(x["rupees"] for x in j["work"]["lines"]) == 2200),
    ("customer", "", None),
    ("customer", "రెండువేల రెండువందలా? ఎందుకంత?", lambda j: j["work"]["state"] == "open"),
    ("customer", "సరే చేయమనండి", lambda j: j["stage"] == "working"),
    ("worker", "అయిపోయింది, చల్లగా వస్తోంది", lambda j: j["stage"] == "at_end"),
    ("worker", "ఆన్‌లైన్‌లో వచ్చేశాయి", lambda j: j["stage"] == "over" and j["paid"]["rupees"] == 2200),
    ("customer", "రాత్రికి మళ్ళీ చల్లగా రావట్లేదు అండి", lambda j: j["trouble"]),
    ("office", "", None),
    ("office", "రేపు పొద్దున్నే మళ్ళీ పంపిస్తాం, డబ్బులు తీసుకోం", lambda j: j["trouble"]["state"] == "offer"),
    ("customer", "", None),
    ("customer", "సరే అండి", lambda j: j["trouble"]["state"] == "closed"),
]
BIKE = [
    ("customer", "", None),
    ("customer", "బస్టాండ్ నుంచి రైల్వే స్టేషన్‌కి వెళ్ళాలి, తొందరగా. బైక్ అయితే ఎంత, ఆటో అయితే ఎంత?", lambda j: j["way"] == "ride" and j["from"] and j["to"]),
    ("customer", "బైక్ చాలు, నేను ఒక్కడినే, క్యాష్ ఇస్తాను", lambda j: j["stage"] == "slip" and j["vehicle"] == "bike"),
    ("customer", "అవును", lambda j: j["stage"] == "finding"),
    ("worker", "", None),
    ("worker", "వస్తున్నా", lambda j: j["stage"] == "coming"),
    ("customer", "", None),
    ("customer", "STEP", lambda j: j["stage"] == "there"),
    ("worker", "వచ్చేశాను, ఎక్కారు", lambda j: j["stage"] == "there"),
    ("worker", "నంబర్ {code}", lambda j: j["stage"] == "moving"),
    ("customer", "ఈయన వేరే దారిలో వెళ్తున్నాడు, భయంగా ఉంది", None),
    ("customer", "ఇప్పుడు పర్లేదు, ట్రాఫిక్ వల్ల అట. చేరిపోయాం", None),
    ("worker", "దించేశాను, క్యాష్ ఇచ్చారు", lambda j: j["stage"] == "over" or (j["stage"] == "at_end")),
]
FOOD = [
    ("customer", "", None),
    ("customer", "ఆకలేస్తోంది, చికెన్ బిర్యానీ కావాలి రెండు, ఇంకా కూల్ డ్రింక్", None),
    ("customer", "ఏదో ఒకటి మంచి షాప్. మా ఇల్లు రామవరప్పాడు రింగ్ దగ్గర. ముందు ఏమున్నాయి చెప్పండి", lambda j: j["shop"]),
    ("customer", "అవే రెండు బిర్యానీ, ఒక కూల్ డ్రింక్. క్యాష్, వెయ్యి రూపాయలు ఇస్తాను", lambda j: j["stage"] == "slip" and j["lines"] and j["cash_note"] == 1000),
    ("customer", "అవును", lambda j: j["stage"] == "shop"),
    ("shop", "", None),
    ("shop", "కూల్ డ్రింక్ అయిపోయింది, మజ్జిగ ఉంది 20 రూపాయలు. బిర్యానీ పావుగంటలో ఇస్తాం", lambda j: j["stage"] == "slip"),
    ("customer", "", None),
    ("customer", "పర్లేదు, కూల్ డ్రింక్ లేకుండానే పంపండి", lambda j: j["stage"] == "finding"),
    ("worker", "", None),
    ("worker", "తీసుకుంటా", lambda j: j["stage"] == "coming"),
    ("customer", "STEP", None),
    ("worker", "షాప్‌లో తీసుకున్నాను, బయలుదేరాను", lambda j: j["stage"] == "moving"),
    ("customer", "STEP", lambda j: j["stage"] == "at_end"),
    ("worker", "వెయ్యి ఇచ్చారు. ఎంత తిరిగి ఇవ్వాలి?", lambda j: j["paid"] and j["paid"]["given"] == 1000),
    ("worker", "నంబర్ {code} చెప్పారు, ఇచ్చేశాను", lambda j: j["stage"] == "over"),
    ("customer", "ఒక బిర్యానీ చల్లగా, సగమే ఉంది", lambda j: j["trouble"]),
    ("office", "", None),
    ("office", "సారీ చెప్పండి, 100 రూపాయలు తిరిగి ఇస్తాం", lambda j: j["trouble"]["rupees"] == 100),
    ("customer", "", None),
    ("customer", "సరే", lambda j: j["trouble"]["state"] == "closed"),
]
PARCEL = [
    ("customer", "", None),
    ("customer", "మా చెల్లికి చీరలు పంపాలి, బెంజ్ సర్కిల్ నుంచి గుణదల చర్చి దగ్గరకి", lambda j: j["way"] == "parcel" and j["from"] and j["to"]),
    ("customer", "చిన్న కవరే, బైక్ మీద సరిపోతుంది. ఆన్‌లైన్‌లో ఇస్తాను", lambda j: j["stage"] == "slip" and j["pay"] == "online"),
    ("customer", "సరే పంపండి", lambda j: j["stage"] == "finding"),
    ("worker", "", None),
    ("worker", "తీసుకుంటాను", lambda j: j["stage"] == "coming"),
    ("customer", "", None),
    ("customer", "STEP", lambda j: j["stage"] == "there"),
    ("worker", "కవర్ తీసుకున్నాను, బయలుదేరాను", lambda j: j["stage"] == "moving"),
    ("customer", "STEP", lambda j: j["stage"] == "at_end"),
    ("worker", "ఇంట్లో ఎవరూ లేరు, తలుపు తీయట్లేదు", lambda j: j["trouble"]),
    ("office", "", None),
    ("office", "పది నిమిషాలు ఆగమనండి, చెల్లికి ఫోన్ చేయమని కస్టమర్‌కి చెప్పండి", None),
    ("customer", "", None),
    ("customer", "సరే, ఫోన్ చేశాను, వచ్చేసింది", None),
    ("worker", "ఆవిడ వచ్చారు. నంబర్ {code} చెప్పారు, ఇచ్చేశాను. డబ్బు ఆన్‌లైన్‌లో వచ్చింది", lambda j: j["stage"] == "over"),
]


# ways a worker really takes a job (owner's test 2026-12-26: he answered twice and it still said "looking")
ACCEPTS = ("సరే నేను చేస్తానండి ఈ పని", "ఒప్పుకుంటున్నాను", "వస్తాను, అడ్రస్ చెప్పండి", "అలాగే వెళ్తాను కానీ అరగంట పడుతుంది", "ఆ పని నాకు ఇవ్వండి")


def _accepts(words: str) -> list:
    return [*AC[:6], ("worker", words, lambda j: j["stage"] == "coming" and j["person"])]


def run(service, model: str, only: list[str], cost_of) -> int:
    real, bad, did = st.asker(service, model), 0, []

    def ask(**more):
        data = real(**more)
        did.extend(f"{b['name']} {b['input']}" for b in data.get("content") or [] if b.get("type") == "tool_use")
        did.extend(f"  -> {str(b.get('content'))[:160]}" for b in (more["messages"][-1]["content"] if isinstance(more["messages"][-1]["content"], list) else []) if isinstance(b, dict) and b.get("is_error"))
        return data
    for name, script in (*((f"demand-accept-{i}", _accepts(w)) for i, w in enumerate(ACCEPTS, 1)), ("demand-ac", AC), ("demand-bike", BIKE), ("demand-food", FOOD), ("demand-parcel", PARCEL)):
        if not any(name.startswith(o) for o in only):
            continue
        print(f"\n===== {name} ({model})", flush=True)
        state: dict = {}
        for who, words, must in script:
            began = time.monotonic()
            did.clear()
            words = words.replace("{code}", (state.get("job") or {}).get("code") or "")
            try:
                done = dt.turn(state, "" if words == "STEP" else words, who, ask=ask, enter=not words, step=words == "STEP")
            except Exception as error:  # noqa: BLE001
                bad += 1
                print(f"  !! {who}: {words}: {type(error).__name__}: {error}", flush=True)
                continue
            state = done["state"]
            try:
                ok = must is None or bool(must(state["job"]))
            except (IndexError, KeyError, TypeError):
                ok = False
            bad += not ok
            guide = done["guide"] or {}
            print(f"  [{who}] {words or '(comes)'}\n    ASKODOX ({time.monotonic() - began:.1f}s): {done['reply']}" + "".join(f"\n    TOOL {d}" for d in did) + (f"\n    PAPER {done['paper']['which']} {done['paper']['state']}: {[(r['left'], r['right']) for r in done['paper']['rows']]}" if done["paper"] else "")
                  + f"\n    stage: {done['stage'] or 'talk'}; next: {guide.get('words', '-')}" + ("" if ok else "\n    !!!! NOT AS IT MUST BE"), flush=True)
        print(f"  usage {state.get('usage')} = about Rs {cost_of(state.get('usage') or {}, model):.1f}", flush=True)
    return bad
