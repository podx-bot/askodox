"""Real-model check of joining ASKODOX by a talk (owner 2026-12-25). ASKODOX and the owner of the business are both played by the model; the owner knows
his place from a short story and answers like a busy person. Prints whole talks for a person to read. Run through shopkeeper_check.py (talks "join...")."""
from __future__ import annotations

import base64
import io
import json
import re
import time
from pathlib import Path

from app.services import join_talk as jt
from app.services import shopkeeper_talk as st

OWNER = """You play the person below, in a phone talk in everyday spoken Telugu (Telugu script). The other side is an app's helper who registers your business.
Answer only what is asked, in one or two short sentences, like a busy real person; sometimes tell something extra, sometimes ask something yourself. Never tell more than your story holds:
when it holds no answer say you will tell it later. When you read [the final paper is on your screen], you see it clearly and it is right: answer exactly: అవును . When they invite you to see it as a patient or customer,
agree in a few words. No stage directions.
YOU: %s
LANGUAGE: Telugu"""

HOSPITAL = ("the manager (మేనేజ్‌మెంట్) of శ్రీ సాయి హాస్పిటల్, ఉయ్యూరు, main road near the bus stand, PIN 521165. Four doctors: Dr. రమేష్ (bones) mornings 9 to 1, evenings 5 to 8, fee 300; "
            "Dr. లక్ష్మి (women) mornings 10 to 1 only, fee 400; Dr. సురేష్ (general) all day 9 to 8, fee 200; Dr. అనిల్ (children) evenings 5 to 8, fee 300. All closed on Sunday except general. "
            "About 10 minutes a patient. Emergency 24 hours. Aarogyasri yes. Lab and medical shop inside, 20 beds. రాధ sits at the OP desk. Your trouble: crowd at the OP in the mornings, people phone "
            "all day asking whether the doctor has come. You want to know what it costs. You also wish that lab reports go to patients on the phone, and ask whether insurance claims can be done.")
# (name, who the owner is, what must be on the paper at the end)
TALKS = [
    ("join-hospital", HOSPITAL, ["సాయి", "రమేష్", "లక్ష్మి", "సురేష్", "అనిల్", "300", "400", "200"]),
    ("join-chicken", "owner of a chicken and mutton shop in ఉయ్యూరు, no board name, people call it మనోహర్ చికెన్ షాప్, near the market. Chicken 240 a kilo, mutton 800, eggs 6 each. Open 6 in the morning "
                     "to 9 at night. One helper, చింతయ్య. Dues are your trouble: people do not pay back. You send home nearby for 20 rupees.", ["మనోహర్", "240", "800"]),
    ("join-tuition", "a teacher, సునీత, who runs సునీత ట్యూషన్స్ at her home in విజయవాడ, పటమట. Classes 6 to 10, maths and science, evenings 5 to 8, 800 a month for each child, 35 children. She teaches maths, "
                     "her husband రవి science. She wants parents told when a child does not come.", ["సునీత", "800"]),
]


def board() -> str:
    """A doctors' board as a photo."""
    from PIL import Image, ImageDraw, ImageFont

    root = Path(st.__file__).resolve().parents[1] / "assets"
    font = ImageFont.truetype(str(next(root.rglob("*Telugu*.ttf"))), 34)
    picture = Image.new("RGB", (1000, 420), "white")
    pen = ImageDraw.Draw(picture)
    for i, line in enumerate(["శ్రీ సాయి హాస్పిటల్, ఉయ్యూరు", "Dr. రమేష్ - ఎముకలు   9-1, 5-8   ₹300", "Dr. లక్ష్మి - స్త్రీల వైద్యం   10-1   ₹400", "Dr. సురేష్ - జనరల్   9-8   ₹200", "Dr. అనిల్ - పిల్లలు   5-8   ₹300"]):
        pen.text((40, 30 + i * 72), line, fill="black", font=font)
    out = io.BytesIO()
    picture.save(out, "JPEG", quality=90)
    return base64.b64encode(out.getvalue()).decode()


def run(service, model: str, only: list[str], cost_of) -> int:
    ask, bad = st.asker(service, model), 0
    picture = {"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": board()}}
    todo = [*TALKS, ("join-photo", "", ["రమేష్", "లక్ష్మి", "సురేష్", "అనిల్", "400"])]
    for name, story, must in todo:
        if not any(name.startswith(o) for o in only):
            continue
        print(f"\n===== {name} ({model})", flush=True)
        state, notes, talk, went = {}, [], [], False
        script = ["", "నేను హాస్పిటల్ మేనేజ్‌మెంట్ నుంచి వచ్చాను, మా హాస్పిటల్ జాయిన్ చేయాలి", "PHOTO", "ఉదయం ఓపీ దగ్గర బాగా రద్దీ ఉంటుంది", "ఇంకేం లేదు, పూర్తి చేయండి", "అవును"]
        words, asked = "", 0
        for n in range(26 if story else len(script)):
            if not story:
                words = script[n]
            started = time.monotonic()
            try:
                done = jt.turn(state, "" if words == "PHOTO" else words, ask=ask, enter=not n, photo=picture if words == "PHOTO" else None)
            except Exception as error:
                notes.append(f"turn failed: {type(error).__name__} {str(error)[:200]}")
                break
            state, reply, went = done["state"], done["reply"], went or done["go"]
            asked += "?" in reply
            print(f"OWNER  : {words}\nASKODOX: {reply}   [{time.monotonic() - started:.1f}s]", flush=True)
            if done["paper"]:
                print("  PAPER:", json.dumps(done["paper"], ensure_ascii=False))
            if re.search(r"\*\*|^#|^\s*(?:[-•]|\d+[.)])\s", reply, re.M):
                notes.append("looks like a form or list")
            if len(re.findall(r"[A-Za-z]{4,}", reply)) > 3:
                notes.append("English letters in Telugu talk")
            if not n and st.cold_welcome(reply):
                notes.append("a cold welcome")
            if went:
                break
            if story:
                talk.append({"role": "user", "content": reply + (" [the final paper is on your screen]" if (done["paper"] or {}).get("state") == "open" else "")})
                data = ask(system=OWNER % story, tools=[], messages=talk)
                words = " ".join(str(b.get("text") or "") for b in data.get("content") or [] if b.get("type") == "text").strip() or "సరే"
                talk.append({"role": "assistant", "content": words})
        file = state.get("file") or jt.new_file()
        print("  FILE :", json.dumps(file, ensure_ascii=False))
        text = json.dumps(file, ensure_ascii=False)
        if state.get("paper") != "done":
            notes.append("never registered")
        notes += [f"not in the file: {m}" for m in must if m not in text]
        starts = [r["text"].split()[0] for r in state.get("log") or [] if r.get("who") == "seller" and r.get("text")]
        if any(a == b == c for a, b, c in zip(starts, starts[1:], starts[2:])):
            notes.append(f"begins every answer alike: {starts}")
        if story and not file.get("troubles"):
            notes.append("never learned their trouble")
        if story and not went:
            notes.append("did not go in as a customer")
        if state.get("paper") == "done" and name in ("join-hospital", "join-photo"):
            inside: dict = {"shelf": jt.shelf_from(file)}
            for words in ("", "మా బాబుకి జ్వరం, పిల్లల డాక్టర్ ఉన్నారా?", "గుండె డాక్టర్ ఉన్నారా?", "సరే పిల్లల డాక్టర్‌కి ఓపీ ఇవ్వండి", "బాబు పేరు కిరణ్, 6 ఏళ్ళు", "అవును"):
                try:
                    got = st.turn(inside, words, ask=ask, enter=not words, me={"name": "మనోహర్", "phone": "9000000001"})
                except Exception as error:
                    notes.append(f"inside failed: {type(error).__name__} {str(error)[:200]}")
                    break
                inside = got["state"]
                print(f"PATIENT: {words}\nHOSPITAL: {got['reply']}", flush=True)
                if got["checkout"]:
                    print("  SLIP :", json.dumps({k: got["checkout"].get(k) for k in ("shop", "paper_called", "person_called", "buyer", "turn", "details", "total", "state")}, ensure_ascii=False))
            if (inside.get("checkout") or {}).get("state") != "done":
                notes.append("no OP slip in his own hospital")
            if (inside.get("shelf") or {}).get("name") != file["name"]:
                notes.append("left his own hospital")
        print(f"  ASKED: {asked} answers with a question; refused before they saw it: {(state.get('usage') or {}).get('checked', 0)}")
        print(f"  COST : Rs {cost_of(state.get('usage') or {}, model):.2f} (ASKODOX side only) {json.dumps(state.get('usage') or {})}")
        print("  " + ("OK" if not notes else "LOOK: " + "; ".join(notes)), flush=True)
        bad += bool(notes)
    return bad
