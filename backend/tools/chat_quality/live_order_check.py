"""Real model check for ONE SCREEN (owner 2026-12-28, docs/designs/live-camera/one_screen.md): does the mind behind the live
camera understand what he says (Telugu, English letters, Hindi, a mechanic, a petrol pump), does the watcher tell only what
happened, are a display's digits copied? By hand or when a prompt changes. With LIVE_OWN_DIR set, the same looks over stills
of a real stall that are never in this repo (they come sealed, see the workflow). Prints words and counts only; the numbers decide."""
from __future__ import annotations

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
    (TEA, "what", "పాలు పొంగితే వెంటనే చెప్పు", kind("happens", 1)),
    (TEA, "what", "ఎన్ని టీలు ఇచ్చారో లెక్క పెట్టు", kind("happens")),
    (TEA, "what", "కౌంటర్ దగ్గర ఎవరూ లేకపోతే చెప్పండి", kind("happens")),
    (PUMP, "what", "మీటర్ లో ఎన్ని లీటర్లు పడిందో ప్రతిసారి రాయి", kind("number", 1)),
    (PUMP, "what", "meter zero cheyakunda kodithe cheppu", kind("happens")),
    (CLOTH, "what", "ఏ చీరలు ఎక్కువ చూపిస్తున్నారో చూడు", kind("happens")),
    (CLOTH, "what", "చీర కొన్నాక కవర్లో పెట్టినప్పుడు గుర్తు పెట్టుకో", kind("happens")),
]


def words_check(brain) -> None:
    def one(case):
        marks, asked, words, right = case
        rows = [{"n": n, "te": te, "en": en, "seen": True} for n, te, en in marks]
        running, facts = (RUN, FACTS) if asked == "run" else ([], [])
        things = FOOD if marks is TEA else MEAT if marks is STALL else [t for t in MEAT if t["key"] in ("counter", "door", "cashbox")]
        t = time.monotonic()
        raw = brain.write_text(lo.order_prompt(words, rows, running, facts, "" if asked == "run" else asked, things), max_tokens=700)
        out = lo.clean_order(raw, rows, [o["id"] for o in running], [x["key"] for x in things])
        ok = out["read"] and bool(right(out))
        return ok, time.monotonic() - t, words, out

    with ThreadPoolExecutor(4) as pool:
        done = list(pool.map(one, CASES))
    for ok, s, words, out in done:
        print("OK  " if ok else "MISS", f"{s:.1f}s", words, "->", json.dumps({k: v for k, v in out.items() if v and k != "say_en"}, ensure_ascii=False))
    print(f"WORDS right {sum(d[0] for d in done)} of {len(done)}, slowest {max(d[1] for d in done):.1f}s, middle {sorted(d[1] for d in done)[len(done) // 2]:.1f}s")


def own_check(eyes, folder: Path) -> None:
    """plan.json beside the stills: {"names": [file], "watch": [{"files": [...], "ago": [...], "orders": [...], "yes": ["a"], "told": []}], "read": [{"file", "value"}]}"""
    plan = json.loads((folder / "plan.json").read_text())
    pic = lambda f: ((folder / f).read_bytes(), "image/jpeg")  # noqa: E731
    marks = [{"n": n, "te": te, "en": en} for n, te, en in STALL]

    def ask(pictures, prompt):
        t = time.monotonic()
        payload, _ = eyes.analyze_with_prompt(pictures, prompt, max_models=1, allow_second_provider=False, fast=True, think=False)
        return payload, time.monotonic() - t

    for f in plan["names"]:
        for turn in range(2):
            raw, s = ask([pic(f)], live.prompt_for(MEAT))
            out = live.clean(raw, MEAT)
            print("NAMES", f, turn + 1, f"{s:.1f}s", [(p["te"], p["state"], p["sure"], p["box"]) for p in out["places"] if p["box"]],
                  [(o["te"], o["box"]) for o in out["things"]], "CAN", [c["te"] for c in out["can"]])
    good = total = 0
    for w in plan["watch"]:
        for _ in range(2):
            raw, s = ask([pic(f) for f in w["files"]], lo.watch_prompt(w["ago"], w["orders"], marks, w.get("told", [])))
            out = lo.clean_watch(raw, [o["id"] for o in w["orders"]])
            got = [e["id"] for e in out["events"] if e["sure"]]
            ok = out["read"] and got == w["yes"]
            good, total = good + ok, total + 1
            print("OK  " if ok else "MISS", "WATCH", w["files"][0], "..", w["files"][-1], f"{s:.1f}s", "now:", out["now_te"], "| wanted", w["yes"], "| got", [(e["id"], e["sure"], e["te"]) for e in out["events"]])
    print(f"WATCH right {good} of {total}")
    right = wrong = none = 0
    for r in plan["read"]:
        for _ in range(3):
            raw, s = ask([pic(r["file"])], lo.read_prompt("weighing scale"))
            shown = lo.clean_read(raw)
            right, wrong, none = right + (shown == r["value"]), wrong + bool(shown and shown != r["value"]), none + (not shown)
            print("READ", r["file"], f"{s:.1f}s", repr(shown), "want", r["value"])
    print(f"READ right {right}, nothing {none}, wrong {wrong}")


if __name__ == "__main__":
    ai_usage_meter.install("/tmp/live_order_meter.db")
    with ai_usage_meter.collect() as rows:
        if "words" in sys.argv or len(sys.argv) == 1:
            words_check(UniversalAIAssistantService(None, api_key="", model="", anthropic_api_key=KEY))
        own = os.environ.get("LIVE_OWN_DIR", "")
        if own:
            own_check(UniversalImageService("", "", None, None, client=None, anthropic_api_key=KEY), Path(own))
    table = ai_usage_meter.prices("/tmp/live_order_meter.db")
    print(f"calls {len(rows)}, about Rs {sum(ai_usage_meter.cost_inr(table, {**r, 'calls': 1}) for r in rows):.2f}")
