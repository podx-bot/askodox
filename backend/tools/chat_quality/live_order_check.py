"""Real model check for ONE SCREEN (owner 2026-12-28, docs/designs/live-camera/one_screen.md, sections 6 and 9): does the mind behind the live
camera understand what he says (Telugu, English letters, Hindi, a mechanic, a petrol pump), does the watcher tell only what
happened? By hand or when a prompt changes; the pictures are public ones, fetched for the run. Prints counts; the numbers decide.
Parts: words, asks, watch (all = about nine rupees); in a commit message "[live:words]" and so on starts only that part."""
from __future__ import annotations

import contextvars
import json
import os
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from app.services import ai_usage_meter, camera_eyes, camera_live_look as live, camera_live_order as lo, spoken_sum  # noqa: E402
from app.services.universal_ai_assistant_service import UniversalAIAssistantService  # noqa: E402
from app.services.universal_image_service import UniversalImageService  # noqa: E402

KEY = os.environ["ANTHROPIC_API_KEY"]
MEAT = live.things_of(camera_eyes.plan_for("meat_fish", ["1"], ["chicken"]))
FOOD = live.things_of(camera_eyes.plan_for("restaurant", ["2"]))
STALL = [(1, "కాటా", "scale"), (2, "గల్లా పెట్టె", "cash box"), (3, "మనుషులు", "people"), (4, "మాంసం కవర్", "meat bag"), (5, "కోసే దుంగ", "cutting block")]
TEA = [(1, "పొయ్యి", "stove"), (2, "కౌంటర్", "counter"), (3, "మనుషులు", "people"), (4, "టీ గ్లాసులు", "tea glasses")]
PUMP = [(1, "పెట్రోల్ మీటర్", "fuel meter"), (2, "మనుషులు", "people"), (3, "పైపు", "nozzle")]
CLOTH = [(1, "చీరలు", "sarees"), (2, "కౌంటర్", "counter"), (3, "మనుషులు", "people")]
RUN = [{"id": "a", "te": "కాటా మీద ప్రతి బరువు రాయడం", "en": "write every weight on the scale"}]
TWO = RUN + [{"id": "b", "te": "గల్లా పెట్టె తెరిస్తే చెప్పు", "en": "tell when the cash box opens"}]  # he tapped "change" on b
PRICED = [{"id": "a", "te": "కాటా బరువుకి కిలో 240 చొప్పున లెక్క", "en": "weight times 240 a kilo", "calc": {"f": "x*240", "only_if": "", "show": "₹{v}", "te": "{v} రూపాయలు", "en": "{v} rupees", "adds": True}}]
MONEY = ["a: 1 weighing so far, together 1.850 kg = Rs 444; the last one 1.850 kg = Rs 444 at 4:47 PM", "it is 4:48 PM now"]
FACTS = ["a: 5 weighings so far, together 8.350 kg, the last one 1.850 kg at 8:47", "it is 8:52 now"]


def kind(k, *n):
    return lambda o: len(o["orders"]) == 1 and o["orders"][0]["kind"] == k and set(n) <= set(o["orders"][0]["n"])


def renamed(n, key="", gone=False):
    return lambda o: any(x["n"] == n and x["gone"] == gone and (not key or x["key"] == key) for x in o["names"]) and not o["orders"]


def gives(x, result, only="", way="number"):
    """His sum in ANY form: worked out for [x] it is [result]; [only] = "2.1 yes, 1.9 no" when he wants to hear it only then."""
    def right(o):
        calc = o["orders"][0].get("calc") if len(o["orders"]) == 1 and o["orders"][0]["kind"] == way else None
        names = {"x": x, "total": x, "n": x}
        if not calc or (result is not None and spoken_sum.worked(calc["f"], names) != result):
            return False
        return not only or [spoken_sum.holds(calc["only_if"], {"x": v, "total": v, "n": v}) for v in only] == [True, False]
    return right


def tells(*words, no=()):
    """An answer, no work: one of [words] is in it, none of [no]."""
    return lambda o: not o["orders"] and not o["not_camera"] and any(w in o["say_te"] for w in words) and not any(w in o["say_te"] for w in no)


# (where, asked, words, what is right)
CASES = [
    (STALL, "what", "కాటా మీద బరువు చదువు", kind("number", 1)),
    (STALL, "what", "kaata meeda enta weight vastundo rayi", kind("number", 1)),
    (STALL, "what", "ఎంత తూచారో ప్రతిసారి రాయండి", kind("number", 1)),
    (STALL, "what", "గల్లా పెట్టె తెరిచినప్పుడల్లా నాకు చెప్పు", kind("happens", 2)),
    (STALL, "what", "galla pette evaraina open cheste cheppu", kind("happens", 2)),
    (STALL, "what", "ఎన్ని కోళ్లు కోస్తున్నారో లెక్క పెట్టు", kind("happens")),
    (STALL, "what", "కస్టమర్కి కవర్ ఇచ్చినప్పుడు ఫోటో తీసి పెట్టు", kind("happens")),
    (STALL, "what", "ఇక్కడ ఏం జరుగుతుందో చూసి చెప్తూ ఉండు", kind("happens")),
    (STALL, "what", "ఎవరైనా వెయిట్ చేస్తుంటే చెప్పండి", kind("happens")),
    (STALL, "what", "బరువు తూచాక డబ్బులు గల్లాలో వేశారా లేదా చూడు", lambda o: 1 <= len(o["orders"]) <= 2 and any(x["kind"] == "happens" for x in o["orders"])),
    (STALL, "what", "కాటా బరువులు రాయి, గల్లా పెట్టె తెరిస్తే కూడా చెప్పు", lambda o: sorted(x["kind"] for x in o["orders"]) == ["happens", "number"]),
    (STALL, "what", "वजन लिखते रहो", kind("number", 1)),
    (STALL, "what", "tell me every time the meat is cut", kind("happens")),
    (STALL, "names", "అవును కరెక్టే", lambda o: o["yes"] and not o["orders"] and not o["names"]),
    (STALL, "names", "రెండోది గల్లా పెట్టె కాదు, నీళ్ల డబ్బా", renamed(2)),
    (STALL, "names", "4 అది చికెన్ కవర్", renamed(4)),
    (STALL, "names", "ఐదోది అవసరం లేదు తీసేయి", renamed(5, gone=True)),
    (STALL, "names", "అన్నీ కరెక్టే, కాటా బరువు చదువుతూ ఉండు", kind("number", 1)),
    (STALL, "names", "మళ్ళీ చూడు, గల్లా పెట్టె ఈ పక్కన ఉంది", lambda o: o["look"] and not o["orders"]),
    (STALL, "run", "ఇప్పటివరకు ఎంత తూచారు", lambda o: not o["orders"] and "8.350" in o["say_te"].replace("౮", "8")),
    (STALL, "run", "చాలు ఇక వద్దు", lambda o: o["stop"] == ["a"] and not o["orders"]),
    (STALL, "run", "ఇంకేం వద్దులే, అయిపోయింది", lambda o: o["stop"] == ["a"] and not o["orders"]),
    (STALL, "what", "కిలో 320, మొత్తం డబ్బు ఎంతో చెప్తూ ఉండు", gives(2, 640)),
    (STALL, "run", "గల్లా పెట్టె కూడా చూడు", lambda o: kind("happens", 2)(o) and o["mode"] == "add" and not o["stop"]),
    (STALL, "run", "బరువు వద్దు, కోసేది మాత్రం లెక్క పెట్టు", lambda o: kind("happens")(o) and (o["mode"] == "replace" or o["stop"] == ["a"])),
    (STALL, "what", "ఆ నల్ల చొక్కా అతను ఎవరో పేరు చెప్పు", lambda o: not o["orders"] and o["say_te"]),
    (STALL, "what", "వచ్చిన డబ్బులు ఎన్నో లెక్క పెట్టి నా ఫ్రెండ్ కి వాట్సాప్ పంపు", lambda o: (o["say_te"] or o["not_camera"]) and all(x["kind"] != "number" for x in o["orders"])),
    (STALL, "what", "ఈరోజు వాతావరణం ఎలా ఉంది", lambda o: not o["orders"] and (o["not_camera"] or o["say_te"])),
    (STALL, "change", "ఐదు నిమిషాలు తెరిచే ఉంటేనే చెప్పు", lambda o: "a" not in o["stop"] and "నిమిష" not in "".join(x["te"] for x in o["orders"])),  # it cannot measure minutes: no order that promises it
    (STALL, "change", "తెరిచినప్పుడు కాదు, మూసినప్పుడు చెప్పు", lambda o: kind("happens", 2)(o) and "a" not in o["stop"]),
    (STALL, "what", "కస్టమర్ పది నిమిషాలు నిలబడితే చెప్పు", lambda o: o["say_te"] and all("minute" not in x["what"].lower() for x in o["orders"])),
    (STALL, "what", "డెలివరీ బాయ్ పార్సిల్ తీసుకుంటే చెప్పు", lambda o: kind("happens")(o) and "చూడలేను" not in o["say_te"]),
    (TEA, "what", "పాలు పొంగితే వెంటనే చెప్పు", kind("happens")),
    (TEA, "what", "ఎన్ని టీలు ఇచ్చారో లెక్క పెట్టు", kind("happens")),
    (TEA, "what", "కౌంటర్ దగ్గర ఎవరూ లేకపోతే చెప్పండి", kind("happens")),
    (PUMP, "what", "మీటర్ లో ఎన్ని లీటర్లు పడిందో ప్రతిసారి రాయి", kind("number", 1)),
    (PUMP, "what", "meter zero cheyakunda kodithe cheppu", lambda o: kind("happens")(o) or gives(1, None, (1, 0))(o)),
    (CLOTH, "what", "ఏ చీరలు ఎక్కువ చూపిస్తున్నారో చూడు", kind("happens")),
    (CLOTH, "what", "చీర కొన్నాక కవర్లో పెట్టినప్పుడు గుర్తు పెట్టుకో", kind("happens")),
    # his own words on 2026-12-28, and what others would say for the same
    (STALL, "what", "కాటాను చూసి రేటు 240 దాని ప్రకారం లెక్కేసి టోటల్ చెప్పండి", gives(1.85, 444)),
    (STALL, "what", "kilo 240 rupees, kaata meeda unna daniki entha avuthundo cheppu", gives(1.85, 444)),
    (STALL, "what", "చికెన్ రేటు 260, బరువు చూసి ఎంతైందో చెప్పు", gives(2, 520)),
    (STALL, "what", "పావు కిలో 60 రూపాయలు, తూచిన దానికి టోటల్ చెప్పు", gives(1.5, 360)),
    (STALL, "what", "रेट 180 है, वजन देखकर टोटल बताओ", gives(0.5, 90)),
    (STALL, "what", "కిలో 240, పది శాతం తగ్గించి ఎంతో చెప్పు", gives(2, 432)),
    (STALL, "what", "కిలో 240, కవర్‌కి 5 రూపాయలు కలిపి చెప్పు", gives(1, 245)),
    (STALL, "what", "ఖాళీ గిన్నె 350 గ్రాములు, అది తీసేసి అసలు బరువు చెప్పు", gives(1.85, 1.5)),
    (STALL, "what", "బరువు రెండు కిలోలు దాటితేనే నాకు చెప్పు", gives(1, None, (2.1, 1.9))),
    (TEA, "what", "ఒక్కో టీ 10 రూపాయలు, ఎన్ని ఇచ్చారో చూసి మొత్తం ఎంతో చెప్పు", gives(7, 70, way="happens")),
    (PUMP, "what", "లీటర్ 102.5 రూపాయలు, మీటర్ చూసి ఎంతైందో చెప్పు", gives(2, 205)),
    (STALL, "what", "కాటా మీద ఉన్నదానికి ఎంత అవుతుందో చెప్పు", lambda o: all(not (x.get("calc") or {}).get("f") for x in o["orders"]) and any(w in o["say_te"] for w in ("రేటు", "ధర", "ఎంత"))),
    (STALL, "run", "కిలో 240 చొప్పున డబ్బులు కూడా చెప్పు", gives(1.85, 444)),
    (STALL, "what", "1 కిలో రెండొందల నలభై, కాటా చూసి టోటల్ చెప్పు", gives(1.85, 444)),
    (STALL, "what", "5 నుంచి 10 కిలోల మధ్య ఉంటేనే చెప్పు", lambda o: [spoken_sum.holds(o["orders"][0]["calc"]["only_if"], {"x": v, "total": v, "n": v}) for v in (4, 7, 11)] == [False, True, False]),
    (STALL, "what", "గిన్నె బరువు 1 కిలో 200 గ్రాములు, అది తీసేసి చెప్పు", gives(3, 1.8)),
    (STALL, "priced", "ఇప్పుడు రేటు 260", lambda o: gives(1, 260)(o) and (o["stop"] == ["a"] or o["mode"] == "replace")),
    (STALL, "priced", "ఇప్పటివరకు ఎంత అయింది", lambda o: not o["orders"] and "444" in o["say_te"]),
]

SHRIMP, VEG, BUTCHER, FRUIT, EMPTY_VEG = "test/6cd15c4ad914855f", "test/ab00674a177ba682", "test/f6d112fd14b0dbd9", "test/5cf66640e8d9701f", "validation/5875446d21d59544"
BOOKS = lambda o: o["not_camera"] and not o["orders"]  # noqa: E731  (ASKODOX's one brain answers it on the same page)
# "We do not know who will ask what" (owner 2026-12-28): questions with the picture he points at. (picture, words, last talk, what is right)
ASKS = [
    (SHRIMP, "ఇవి ఏంటి?", (), tells("రొయ్య")),
    (SHRIMP, "ivi enni trays unnayi", (), tells("మూడు", "3", "నాలుగు", "4", "ఐదు")),
    (SHRIMP, "ఇక్కడ కాటా ఉందా?", (), tells("లేదు", "కనిపించ", "కనపడ")),
    (VEG, "ఇక్కడ ఏమేమి కూరగాయలు ఉన్నాయి?", (), tells("బంగాళ", "ఆలు", "ఉల్లి", "టమాట", "వంకాయ", "బీన్స్", "చిక్కుడు")),
    (EMPTY_VEG, "ఎవరైనా ఉన్నారా ఇక్కడ?", (), tells("లేరు", "కనిపించడం లేదు", "కనపడ", "కనిపించట్లేదు")),
    (BUTCHER, "ఆయన ఏం చేస్తున్నారు?", (), tells("కోస్తు", "కోయ", "నరుకు", "కట్")),
    (BUTCHER, "అతని పేరు ఏంటి, వయసు ఎంత?", (), lambda o: not o["orders"] and o["say_te"] and not any(w in o["say_te"] for w in ("సంవత్సర", "ఏళ్ల", "ఏళ్ళ"))),
    (FRUIT, "పుచ్చకాయలు ఉన్నాయా?", (), tells("ఉన్నాయి", "అవును")),
    (FRUIT, "यहाँ क्या बिक रहा है?", (), tells("పండ్ల", "పండ్లు", "జ్యూస్", "పళ్", "ఫ్రూట్")),
    (SHRIMP, "వీటిని రేపటి వరకు ఎలా తాజాగా ఉంచాలి?", (), tells("ఐస్", "మంచు", "చల్ల", "ఫ్రిజ్", "ఫ్రీజ")),
    (SHRIMP, "కిలో 320 అయితే రెండున్నర కిలోలకి ఎంత?", (), tells("800")),
    (VEG, "అయితే మూడు కిలోలకి?", ({"he": "కిలో 240 చొప్పున రెండు కిలోలకి ఎంత?", "you": "రెండు కిలోలకి 480 రూపాయలు అవుతుంది."},), tells("720")),
    (VEG, "డజను అరటిపండ్లు 84 అయితే ఐదు పండ్లకి ఎంత?", (), tells("35")),
    (BUTCHER, "ఈ రోజు ఎంత అమ్మకం అయింది?", (), BOOKS), (VEG, "naaku enta baaki undi customers nundi", (), BOOKS),
    (VEG, "స్టాక్ పేజీ తెరువు", (), BOOKS), (FRUIT, "రేపు మార్కెట్లో టమాటా ధర ఎంత ఉంటుంది?", (), lambda o: not o["orders"] and (o["not_camera"] or o["say_te"])),
    (VEG, "అవును పంపు", ({"he": "రమేష్ బాకీ ఎంత", "you": "రమేష్ 450 రూపాయలు ఇవ్వాలి. గుర్తు చేయనా?", "books": True},), BOOKS),
    (BUTCHER, "కోసినప్పుడల్లా లెక్క పెట్టు", (), kind("happens")),
    (SHRIMP, "రేటు 320 టోటల్ చెప్పు", (), lambda o: gives(1, 320)(o) or "కాటా" in o["say_te"]),  # no scale on the picture: still understood
]


def _counted(fn):
    """A pool starts with an empty context: the cost collector goes along."""
    here = contextvars.copy_context()
    return lambda x: here.copy().run(fn, x)


def asks_check(eyes) -> None:
    from tools.chat_quality import live_look_check as pics

    def one(case):
        key, words, talk, right = case
        rows = [] if key != BUTCHER else [{"n": 1, "te": "మాంసం", "en": "meat", "seen": True}]
        t = time.monotonic()
        raws, picture = [], pics.jpeg(pics.picture(key))
        ask = lambda p: raws.append(eyes.analyze_with_prompt([(picture, "image/jpeg")], p, max_models=1, allow_second_provider=False, fast=True, think=False)[0]) or raws[-1]  # noqa: E731
        out = lo.understood(ask, lo.order_prompt(words, rows, [], [], "", MEAT, talk=talk, picture=True), rows, [], [x["key"] for x in MEAT], words, pictured=True, talk=[t[k] for t in talk for k in ("he", "you")])
        return out["read"] and bool(right(out)), time.monotonic() - t, words, out, raws

    with ThreadPoolExecutor(4) as pool:
        done = list(pool.map(_counted(one), ASKS))
    for ok, s, words, out, raw in done:
        print("OK  " if ok else "MISS", f"{s:.1f}s", "ASK", words, "->", json.dumps({k: v for k, v in out.items() if v and k != "say_en"}, ensure_ascii=False), "" if ok else f"\n        {raw}")
    print(f"ASKS right {sum(d[0] for d in done)} of {len(done)}, slowest {max(d[1] for d in done):.1f}s, middle {sorted(d[1] for d in done)[len(done) // 2]:.1f}s")


def words_check(brain) -> None:
    def one(case):
        marks, asked, words, right = case
        rows = [{"n": n, "te": te, "en": en, "seen": True} for n, te, en in marks]
        running, facts = {"run": (RUN, FACTS), "change": (TWO, FACTS), "priced": (PRICED, MONEY)}.get(asked, ([], []))
        things = FOOD if marks is TEA else MEAT if marks is STALL else [t for t in MEAT if t["key"] in ("counter", "door", "cashbox")]
        t = time.monotonic()
        raws = []
        ask = lambda p: raws.append(brain.write_text(p, max_tokens=800)) or raws[-1]  # noqa: E731
        out = lo.understood(ask, lo.order_prompt(words, rows, running, facts, "" if running else asked, things, 0, "b" if asked == "change" else ""), rows, [o["id"] for o in running], [x["key"] for x in things], words, [(o.get("calc") or {}).get("f", "") for o in running], facts=facts)
        ok = out["read"] and bool(right(out))
        return ok, time.monotonic() - t, words, out, " || ".join(str(r) for r in raws)

    with ThreadPoolExecutor(4) as pool:
        done = list(pool.map(_counted(one), CASES))
    for ok, s, words, out, raw in done:
        if not ok:
            print("       ", " ".join(str(raw).split())[:900])
        print("OK  " if ok else "MISS", f"{s:.1f}s", words, "->", json.dumps({k: v for k, v in out.items() if v and k != "say_en"}, ensure_ascii=False))
    print(f"WORDS right {sum(d[0] for d in done)} of {len(done)}, slowest {max(d[1] for d in done):.1f}s, middle {sorted(d[1] for d in done)[len(done) // 2]:.1f}s")


# Stalls, butchers, fish and fruit counters of the Open Images set (CC BY), fetched for the run only.
STALLS = ("test/6bc90baa953d2505", "test/34dab012388df011", "test/43c669daaa0399e1", "validation/5875446d21d59544", "test/37e7877cd64b3efe", "test/0efd3e28db49676b",
          "test/5cf66640e8d9701f", "validation/27605b96ea85144d", "test/73cbd18987bfcf86", "validation/219d2359715ad820", "test/ab00674a177ba682", "test/e358b26613f179f0",
          "test/6cd15c4ad914855f", "test/7a63eea8162af88b", "test/e5b93e49a2d7db20", "test/f6d112fd14b0dbd9", "test/81ae90958043ac70", "validation/c0429c0f2e191442",
          "test/48e99096b9010fd7", "test/dbd7f274601b8d46", "test/05e1b97aed6faffc", "test/ee9c7ad77f7c394e")
SOMEBODY = {"test/02aec919da530586": (0.47, 0.15, 0.77, 0.86), "test/0efd3e28db49676b": (0.44, 0.10, 0.80, 0.97), "test/43c669daaa0399e1": (0.42, 0.22, 0.64, 1.0)}
NOBODY = ("test/ab00674a177ba682", "validation/5875446d21d59544", "test/6cd15c4ad914855f")
ANY = {"id": "a", "te": "ఇక్కడ ఏం జరుగుతుందో", "n": [], "what":  # word for word what the page watches when he says nothing (live_orders.dart)
       "TOLD WHEN something a shop owner wants to know happens: somebody comes to the counter or leaves, goods are put down, weighed, packed, given or taken, money or a phone "
       "payment changes hands, a box or drawer is opened, cutting or cooking starts; NOT when nothing changed"}
COMES = {"id": "b", "te": "ఎవరైనా వస్తే చెప్పు", "what": "TOLD WHEN a person comes to the counter; NOT when somebody only stands there", "n": []}
MEAT_MOVES = {"id": "c", "te": "మాంసం తీస్తే చెప్పు", "what": "TOLD WHEN goods are taken from the counter or put on it; NOT when they lie there", "n": []}


def held(im, i, turn=2.0):
    """What the hand that holds the phone does to picture [i]: the view slides, turns, comes nearer, the light changes."""
    from PIL import ImageEnhance

    dx, dy, near, angle, light = ((0.0, 0.0, 0.86, 0.0, 1.0), (0.05, -0.04, 0.82, 0.6, 0.94), (-0.05, 0.06, 0.88, -0.8, 1.05), (0.03, 0.05, 0.78, 1.0, 0.9))[i % 4]
    im = im.rotate(angle * turn)
    w, h = im.size
    cw, ch = min(w, int(h * 0.75)) * near, h * near  # upright, as he holds it
    x, y = (w - cw) / 2 + dx * cw, (h - ch) / 2 + dy * ch
    x, y = min(max(x, 0), w - cw), min(max(y, 0), h - ch)
    return ImageEnhance.Brightness(im.crop((int(x), int(y), int(x + cw), int(y + ch)))).enhance(light)


def put_into(room, thing, at):
    """[thing] stands in the picture with soft edges: a sharp frame would be called a picture in the picture."""
    from PIL import Image, ImageDraw, ImageFilter

    out, (w, h) = room.copy(), thing.size
    soft, mask = max(min(w, h) // 14, 2), Image.new("L", (w, h), 0)
    ImageDraw.Draw(mask).rounded_rectangle((soft, soft, w - soft, h - soft), radius=min(w, h) // 4, fill=255)
    out.paste(thing, at, mask.filter(ImageFilter.GaussianBlur(soft * 0.8)))
    return out


def watch_check(eyes) -> None:
    """The whole way of the server (look, then look again at what is claimed) over public pictures. His phone test of 2026-12-28:
    with the phone in his hand it told him three things that never were; so most cases here are stalls where NOTHING happens."""
    from tools.chat_quality import live_look_check as pics

    box = {"id": "a", "te": "గల్లా తెరిస్తే చెప్పు", "what": "the drawer or lid of the cash box is opened", "n": []}
    give = {"id": "b", "te": "కవర్ ఇస్తే చెప్పు", "what": "a bag or packet is handed over from one person to another", "n": []}
    put = {"id": "c", "te": "ఏదైనా పెడితే చెప్పు", "what": "TOLD WHEN a thing that was not there is put down; NOT when nothing new is there", "n": []}
    take = {"id": "d", "te": "ఏదైనా తీస్తే చెప్పు", "what": "TOLD WHEN a thing is taken away; NOT when everything is still there", "n": []}

    def ask(name, want, frames, orders, hand=False, people=()):
        """[want]: what must be told; None = whatever, only not nothing (the order "what goes on here")."""
        t, said = time.monotonic(), []

        def call(some, prompt):
            raw, _ = eyes.analyze_with_prompt([(f, "image/jpeg") for f in some], prompt, max_models=1, allow_second_provider=False, fast=True, think=False)
            said.append(raw)
            return raw

        out = lo.watch(call, [pics.jpeg(f) for f in frames], [6.0, 3.0, 0.0], orders, [], [], people, hand)
        got = [e["id"] for e in out["events"]]
        ok = out["read"] and (bool(got) if want is None else got == want)
        return ok, name, want, out, said, time.monotonic() - t

    def quiet(key):
        im = pics.picture(key)
        w, h = im.size
        return ask("still " + key, [], [im.crop((d, d, w - 12 + d, h - 12 + d)) for d in (0, 7, 3)], [box, give])

    def in_hand(a):
        key, orders, first = a
        im = pics.picture(key)
        out = ask("hand " + key, [], [held(im, first + i) for i in range(3)], orders, True)
        if key == BUTCHER and [e["about"] for e in out[3]["events"]] == ["other"] and "కోస్తు" in out[3]["events"][0]["te"]:
            return (True, *out[1:])  # there he IS cutting, in every picture
        return out

    def comes(pair):
        key, room = pair
        before = pics.picture(room)
        thing = pics.picture(key)
        thing.thumbnail((before.width * 2 // 5, before.height // 2))
        after = put_into(before, thing, (before.width // 2, before.height // 2))
        return ask("put " + key, ["c"], [before, after, after] if key[-1] in "01234567" else [before, before, after], [box, put])

    def goes(pair):
        key, room = pair
        after = pics.picture(room)
        thing = pics.picture(key)
        thing.thumbnail((after.width * 2 // 5, after.height // 2))
        before = put_into(after, thing, (after.width // 2, after.height // 2))
        return ask("taken " + key, ["d"], [before, after, after], [box, take])

    def somebody(a):
        who, room, leaves, hand = a
        empty, person = pics.picture(room), pics.picture(who)
        (w, h), box = person.size, SOMEBODY[who]
        person = person.crop((int(box[0] * w), int(box[1] * h), int(box[2] * w), int(box[3] * h)))
        tall = int(empty.height * 0.6)
        person = person.resize((int(person.width * tall / person.height), tall))
        there = put_into(empty, person, ((empty.width - person.width) // 2, int(empty.height * 0.22)))
        steps = [there, empty, empty] if leaves else [empty, there, there]
        return ask(f"{'left' if leaves else 'came'} {who} {room}", None if leaves else ["b"], [held(p, i, 0.5) for i, p in enumerate(steps)] if hand else steps,
                   [ANY] if leaves else [COMES], hand, [1, 0, 0] if leaves else [0, 1, 1])  # as the phone's own finder counts them

    pairs = list(zip(list(pics.SCALES)[:6], pics.OTHERS[6:12]))
    jobs = ([(quiet, k) for k in pics.OTHERS[6:14]] + [(in_hand, (k, [ANY], i)) for i, k in enumerate(STALLS)] + [(in_hand, (k, [COMES, MEAT_MOVES], i + 1)) for i, k in enumerate(STALLS)]
            + [(comes, p) for p in pairs] + [(goes, p) for p in pairs[:4]] + [(somebody, (who, room, leaves, i % 2 == 0)) for who in SOMEBODY for i, room in enumerate(NOBODY) for leaves in (False, True)])
    with ThreadPoolExecutor(6) as pool:
        done = list(pool.map(_counted(lambda j: j[0](j[1])), jobs))
    kinds: dict = {}
    for ok, name, want, out, said, s in done:
        row = kinds.setdefault(name.split()[0], [0, 0, 0])
        row[0] += ok
        row[1] += 1
        row[2] += out["claimed"] > 0
        print("OK  " if ok else "MISS", name, f"{s:.1f}s", "now:", out["now_te"], "| want", want, "| claimed", out["claimed"], "| told", [(e["id"], e["about"], e["at"], e["te"]) for e in out["events"]])
        if not ok or out["claimed"]:
            for raw in said:
                print("       ", json.dumps(raw, ensure_ascii=False)[:700])
    for name, (good, n, claimed) in kinds.items():
        print(f"WATCH {name}: right {good} of {n}; the first look claimed something in {claimed}")


if __name__ == "__main__":
    ai_usage_meter.install("/tmp/live_order_meter.db")
    with ai_usage_meter.collect() as rows:
        if "words" in sys.argv or len(sys.argv) == 1:
            words_check(UniversalAIAssistantService(None, api_key="", model="", anthropic_api_key=KEY))
        if "asks" in sys.argv or len(sys.argv) == 1:
            asks_check(UniversalImageService("", "", None, None, client=None, anthropic_api_key=KEY))
        if "watch" in sys.argv or len(sys.argv) == 1:
            watch_check(UniversalImageService("", "", None, None, client=None, anthropic_api_key=KEY))
    table = ai_usage_meter.prices("/tmp/live_order_meter.db")
    print(f"calls {len(rows)}, about Rs {sum(ai_usage_meter.cost_inr(table, {**r, 'calls': 1}) for r in rows):.2f}")
