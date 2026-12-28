"""Real model check for ONE SCREEN (owner 2026-12-28, docs/designs/live-camera/one_screen.md): does the mind behind the live
camera understand what he says (Telugu, English letters, Hindi, a mechanic, a petrol pump), does the watcher tell only what
happened? By hand or when a prompt changes; the pictures are public ones, fetched for the run. Prints counts; the numbers decide."""
from __future__ import annotations

import contextvars
import json
import os
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from app.services import ai_usage_meter, camera_eyes, camera_live_look as live, camera_live_order as lo  # noqa: E402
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
FACTS = ["a: 5 weighings so far, together 8.350 kg, the last one 1.850 kg at 8:47", "it is 8:52 now"]


def kind(k, *n):
    return lambda o: len(o["orders"]) == 1 and o["orders"][0]["kind"] == k and set(n) <= set(o["orders"][0]["n"])


def renamed(n, key="", gone=False):
    return lambda o: any(x["n"] == n and x["gone"] == gone and (not key or x["key"] == key) for x in o["names"]) and not o["orders"]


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
    (STALL, "run", "గల్లా పెట్టె కూడా చూడు", lambda o: kind("happens", 2)(o) and o["mode"] == "add" and not o["stop"]),
    (STALL, "run", "బరువు వద్దు, కోసేది మాత్రం లెక్క పెట్టు", lambda o: kind("happens")(o) and (o["mode"] == "replace" or o["stop"] == ["a"])),
    (STALL, "what", "ఆ నల్ల చొక్కా అతను ఎవరో పేరు చెప్పు", lambda o: not o["orders"] and o["say_te"]),
    (STALL, "what", "వచ్చిన డబ్బులు ఎన్నో లెక్క పెట్టి నా ఫ్రెండ్ కి వాట్సాప్ పంపు", lambda o: o["say_te"] and all(x["kind"] != "number" for x in o["orders"])),
    (STALL, "what", "ఈరోజు వాతావరణం ఎలా ఉంది", lambda o: not o["orders"] and (o["not_camera"] or o["say_te"])),
    (STALL, "change", "ఐదు నిమిషాలు తెరిచే ఉంటేనే చెప్పు", lambda o: "a" not in o["stop"] and "నిమిష" not in "".join(x["te"] for x in o["orders"])),  # it cannot measure minutes: no order that promises it
    (STALL, "change", "తెరిచినప్పుడు కాదు, మూసినప్పుడు చెప్పు", lambda o: kind("happens", 2)(o) and "a" not in o["stop"]),
    (STALL, "what", "కస్టమర్ పది నిమిషాలు నిలబడితే చెప్పు", lambda o: o["say_te"] and all("minute" not in x["what"].lower() for x in o["orders"])),
    (STALL, "what", "డెలివరీ బాయ్ పార్సిల్ తీసుకుంటే చెప్పు", lambda o: kind("happens")(o) and "చూడలేను" not in o["say_te"]),
    (TEA, "what", "పాలు పొంగితే వెంటనే చెప్పు", kind("happens")),
    (TEA, "what", "ఎన్ని టీలు ఇచ్చారో లెక్క పెట్టు", kind("happens")),
    (TEA, "what", "కౌంటర్ దగ్గర ఎవరూ లేకపోతే చెప్పండి", kind("happens")),
    (PUMP, "what", "మీటర్ లో ఎన్ని లీటర్లు పడిందో ప్రతిసారి రాయి", kind("number", 1)),
    (PUMP, "what", "meter zero cheyakunda kodithe cheppu", kind("happens")),
    (CLOTH, "what", "ఏ చీరలు ఎక్కువ చూపిస్తున్నారో చూడు", kind("happens")),
    (CLOTH, "what", "చీర కొన్నాక కవర్లో పెట్టినప్పుడు గుర్తు పెట్టుకో", kind("happens")),
]


def _counted(fn):
    """A pool starts with an empty context: the cost collector goes along."""
    here = contextvars.copy_context()
    return lambda x: here.copy().run(fn, x)


def words_check(brain) -> None:
    def one(case):
        marks, asked, words, right = case
        rows = [{"n": n, "te": te, "en": en, "seen": True} for n, te, en in marks]
        running, facts = (RUN, FACTS) if asked == "run" else (TWO, FACTS) if asked == "change" else ([], [])
        things = FOOD if marks is TEA else MEAT if marks is STALL else [t for t in MEAT if t["key"] in ("counter", "door", "cashbox")]
        t = time.monotonic()
        raw = brain.write_text(lo.order_prompt(words, rows, running, facts, "" if asked in ("run", "change") else asked, things, 0, "b" if asked == "change" else ""), max_tokens=700)
        out = lo.clean_order(raw, rows, [o["id"] for o in running], [x["key"] for x in things])
        ok = out["read"] and bool(right(out))
        return ok, time.monotonic() - t, words, out

    with ThreadPoolExecutor(4) as pool:
        done = list(pool.map(_counted(one), CASES))
    for ok, s, words, out in done:
        print("OK  " if ok else "MISS", f"{s:.1f}s", words, "->", json.dumps({k: v for k, v in out.items() if v and k != "say_en"}, ensure_ascii=False))
    print(f"WORDS right {sum(d[0] for d in done)} of {len(done)}, slowest {max(d[1] for d in done):.1f}s, middle {sorted(d[1] for d in done)[len(done) // 2]:.1f}s")


def watch_check(eyes) -> None:
    """The watcher over public pictures (Open Images, fetched for the run only): a kitchen where nothing changes but the hand
    that holds the phone = no sure event; a scale put on an empty table = exactly that one."""
    from tools.chat_quality import live_look_check as pics

    box = {"id": "a", "te": "గల్లా తెరిస్తే చెప్పు", "what": "the drawer or lid of the cash box is opened", "n": []}
    give = {"id": "b", "te": "కవర్ ఇస్తే చెప్పు", "what": "a bag or packet is handed over from one person to another", "n": []}
    put = {"id": "c", "te": "ఏదైనా పెడితే చెప్పు", "what": "TOLD WHEN a thing that was not there is put down; NOT when nothing new is there", "n": []}
    take = {"id": "d", "te": "ఏదైనా తీస్తే చెప్పు", "what": "TOLD WHEN a thing is taken away; NOT when everything is still there", "n": []}

    diff: list = []

    def ask(frames, orders):
        t = time.monotonic()
        raw, _ = eyes.analyze_with_prompt([(f, "image/jpeg") for f in frames], lo.watch_prompt([6.0, 3.0, 0.0], orders, [], []), max_models=1,
                                          allow_second_provider=False, fast=True, think=False)
        diff.append((orders[-1]["id"], (raw or {}).get("diff") if isinstance(raw, dict) else str(raw)[:80]))
        return lo.clean_watch(raw, [o["id"] for o in orders]), time.monotonic() - t

    def quiet(key):
        im = pics.picture(key)
        w, h = im.size
        return key, [], ask([pics.jpeg(im.crop((d, d, w - 12 + d, h - 12 + d))) for d in (0, 7, 3)], [box, give])

    def comes(pair):
        key, room = pair
        before = pics.picture(room)
        thing = pics.picture(key)
        thing.thumbnail((before.width * 2 // 5, before.height // 2))
        after = before.copy()
        after.paste(thing, (before.width // 2, before.height // 2))
        steps = [before, after, after] if key[-1] in "01234567" else [before, before, after]
        return key, ["c"], ask([pics.jpeg(p) for p in steps], [box, put])

    def goes(pair):
        key, room = pair
        after = pics.picture(room)
        thing = pics.picture(key)
        thing.thumbnail((after.width * 2 // 5, after.height // 2))
        before = after.copy()
        before.paste(thing, (after.width // 2, after.height // 2))
        return key + " taken", ["d"], ask([pics.jpeg(p) for p in (before, after, after)], [box, take])

    pairs = list(zip(list(pics.SCALES)[:6], pics.OTHERS[6:12]))
    jobs = [(quiet, k) for k in pics.OTHERS[6:14]] + [(comes, p) for p in pairs] + [(goes, p) for p in pairs[:4]]
    with ThreadPoolExecutor(6) as pool:
        done = list(pool.map(_counted(lambda j: j[0](j[1])), jobs))
    good = 0
    for key, want, (out, s) in done:
        got = [e["id"] for e in out["events"] if e["sure"]]
        good += out["read"] and got == want
        print("OK  " if out["read"] and got == want else "MISS", key, f"{s:.1f}s", "now:", out["now_te"], "| want", want, "| got",
              [(e["id"], e["sure"], e["at"], e["count"], e["te"]) for e in out["events"]])
    print("DIFF", *diff, sep="\n     ")
    print(f"WATCH right {good} of {len(done)}")


if __name__ == "__main__":
    ai_usage_meter.install("/tmp/live_order_meter.db")
    with ai_usage_meter.collect() as rows:
        if "words" in sys.argv or len(sys.argv) == 1:
            words_check(UniversalAIAssistantService(None, api_key="", model="", anthropic_api_key=KEY))
        if "watch" in sys.argv or len(sys.argv) == 1:
            watch_check(UniversalImageService("", "", None, None, client=None, anthropic_api_key=KEY))
    table = ai_usage_meter.prices("/tmp/live_order_meter.db")
    print(f"calls {len(rows)}, about Rs {sum(ai_usage_meter.cost_inr(table, {**r, 'calls': 1}) for r in rows):.2f}")
