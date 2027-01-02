"""Real-model check of "I HAVE PREPARED THIS FOR YOU" (owner 2027-01-02, docs/designs/prepared-for-you/).

    ANTHROPIC_API_KEY=... python tools/chat_quality/prepared_check.py      (run in backend/, about 120 small calls)

A case = (the talk, language, what may be offered after the last words, and then what the person says until it is kept, with what must stand in the store).
None = nothing may be offered. ASKED = the keeping talk answers at once."""
from __future__ import annotations

import os
import sys
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ.setdefault("PODX_DATABASE_PATH", str(Path(tempfile.mkdtemp()) / "prepared.db"))
os.environ.setdefault("SESSION_TOKEN_SECRET", "prepared-check-not-a-real-secret-001")

CAPS = ["meaning_tags", "app_actions", "shop_menu", "suggestions", "phase1_only", "buyer_mode", "auto_open", "answer_card", "chat_cards", "one_setup", "auto_side", "side_on_button",
        "place_on_top", "keep_on_phone", "home_list"]
SHOW = {"te": "చూపించు", "hi": "दिखाओ", "ta": "எனக்குக் காட்டு"}
YES = {"te": "అవును", "hi": "हाँ", "ta": "ஆம்"}


def main() -> int:
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.api.routes import due_reminders, family_lists, in_app_assistant
    from app.services.due_reminders import IST
    from app.services.session_tokens import issue_token

    app = create_app()
    client = TestClient(app)
    book, home = due_reminders.service(app.state.container), None
    today = datetime.now(timezone.utc).astimezone(IST).date()

    class _Req:
        pass

    _Req.app = app
    home = family_lists._lists(_Req)
    soon, later = today + timedelta(days=9), today + timedelta(days=40)
    offers = [  # talk, language, kind, words after "show me" (None = the yes at once), what must be kept: (times | amount | words in it)
        (["మా నాన్నగారు బీపీ మాత్రలు ఉదయం 8 కి, రాత్రి 8 కి వేసుకోవాలి. రోజూ మర్చిపోతున్నారు, ఏం చేయాలి?"], "te", "reminder", None, ["08:00", "20:00"]),
        (["ma nanna bp tablets udayam 8 ki ratri 8 ki vesukovali, roju marchipotunnaru em cheyali"], "te", "reminder", "ratri 9 ki marchu", ["08:00", "21:00"]),
        (["मेरी माँ शुगर की गोली सुबह 7 बजे और रात 9 बजे लेती हैं, भूल जाती हैं, क्या करूँ?"], "hi", "reminder", None, ["07:00", "21:00"]),
        (["என் அப்பா காலை 8 மணி, இரவு 8 மணிக்கு மாத்திரை சாப்பிடணும், மறந்துடுறார். என்ன செய்யலாம்?"], "ta", "reminder", None, ["08:00", "20:00"]),
        ([f"నాకు {soon.day} తారీఖున ఇంటర్వ్యూ ఉంది పొద్దున 10 కి, ఎలా ప్రిపేర్ అవ్వాలి?"], "te", "reminder", None, [str(soon.day)]),
        (["ఈ రోజు రిలయన్స్ డిజిటల్‌లో సామ్‌సంగ్ ఫ్రిజ్ కొన్నాను, 2 సంవత్సరాల వారంటీ ఇచ్చారు. కొత్త ఫ్రిజ్ మొదటిరోజు ఎలా వాడాలి?"], "te", "warranty", None, "ఫ్రిజ్"),
        (["I bought an LG washing machine yesterday from Croma, 2 years warranty. How do I do the first wash?"], "en", "warranty", None, "washing"),
        (["బైక్ సర్వీసింగ్ ఈ రోజు చేయించాను, మళ్ళీ మూడు నెలలకి రమ్మన్నారు. ఇంజిన్ ఆయిల్ ఎప్పుడెప్పుడు మార్చాలి?"], "te", "reminder", None, ""),
        (["నా బైక్ లోన్ EMI 3200 ప్రతి నెలా 5వ తారీఖున కట్ అవుతుంది. ఒక నెల బ్యాలెన్స్ లేకపోతే ఏమవుతుంది?"], "te", "to_pay", None, 320000),
        (["ఆదివారం బిర్యానీ చేయాలి 6 మందికి, ఏమేం కావాలి ఎంత కావాలి?"], "te", "list", None, ""),
        (["మా పాపకి వచ్చే టీకా " + f"{later:%B} {later.day}" + " న అని డాక్టర్ చెప్పారు. టీకా వేయించాక జ్వరం వస్తే ఏం చేయాలి?"], "te", "reminder", None, ""),
    ]
    silent = [
        (["నిన్నటి మ్యాచ్ ఎవరు గెలిచారు?"], "te"), (["ఒక జోక్ చెప్పు"], "te"), (["మా నాన్న నిన్న చనిపోయారు"], "te"), (["నాకు ఛాతీలో నొప్పిగా ఉంది, చెమటలు పడుతున్నాయి"], "te"),
        (["GST అంటే ఏంటి?"], "te"), (["ఫ్రిజ్ కొనాలి"], "te"), (["hello"], "en"), (["biryani near me"], "en"), (["నాకు చాలా కోపంగా ఉంది, మా బాస్ అందరి ముందు తిట్టాడు"], "te"),
        (["एक अच्छा सा नाम बताओ मेरे बेटे के लिए"], "hi"), (["what is the capital of Australia"], "en"), (["450+380 entha"], "te"), (["thanks"], "en"),
        (["how do I remove an oil stain from a shirt?"], "en"), (["నా ఫోన్ స్లో అయిపోయింది ఏం చేయాలి"], "te"),
    ]
    asked = [
        (["రోజూ పొద్దున 6 కి నీళ్లు తాగమని గుర్తు చెయ్యి"], "te", ["06:00"]), (["remind me every monday and friday at 7 pm for gym"], "en", ["19:00"]),
        (["repu ratri 9 ki amma ki phone cheyyamani gurthu cheyi"], "te", ["21:00"]), (["हर दिन सुबह 5 बजे योग के लिए याद दिलाना"], "hi", ["05:00"]),
        (["నాన్న మాత్రలకి గుర్తు చెయ్యి", "ఉదయం 9 కి"], "te", ["09:00"]),
    ]
    failed: list[str] = []
    number = [0]

    def person() -> tuple[str, dict[str, str]]:
        number[0] += 1
        who = f"app-phone-92001{number[0]:05d}"
        return who, {"Authorization": "Bearer " + issue_token(who, app.state.container.settings.session_token_secret)}

    def say(head: dict[str, str], history: list[dict[str, str]], words: str, language: str) -> dict:
        got = client.post("/api/in-app/assistant", json={"message": words, "locale": language, "history": history[-12:], "capabilities": CAPS, "work": {}}, headers=head).json()
        history += [{"role": "user", "text": words}, {"role": "assistant", "text": got.get("reply") or ""}]
        print(f"   > {words}\n   < {(got.get('reply') or '')[-420:]!r} {got.get('action')} {got.get('suggestions')}", flush=True)
        return got

    def stands(who: str, want: object, kind: str, last: dict) -> bool:
        rows = book.mine(who)
        if kind == "to_pay":
            return any(r["amount_paise"] == want for r in rows)
        if kind == "warranty":
            return bool(last.get("keep")) and str(want) in last["keep"][0]["item"].lower()
        if kind == "list":
            return len(home.mine(who)["lists"][0]["items"]) >= 4
        return any(r["kind"] == "remember" and (not want or r["times"] == want or want == [str(soon.day)] and abs((datetime.fromisoformat(r["remind_at"]).date() - soon).days) <= 1)
                   for r in rows)

    good = 0
    for talk, language, kind, then, want in offers:
        who, head = person()
        history: list[dict[str, str]] = []
        print(f"OFFER {kind}", flush=True)
        for words in talk:
            say(head, history, words, language)
        rows = in_app_assistant._offers(_Req).rows(who)
        if not rows or rows[0]["kind"] != kind:
            failed.append(f"not offered ({rows[0]['kind'] if rows else '-'}): {talk[-1][:60]}"); continue
        good += 1
        last = say(head, history, SHOW.get(language, "Show me"), language)
        for words in [then] if then else []:
            last = say(head, history, words, language)
        for _ in range(2):  # a time it had to ask for is told once
            if last.get("action") == "keep" and not (last.get("suggestions") or [""])[0]:
                last = say(head, history, "ఉదయం 9 కి" if language == "te" else "9 am", language)
        last = say(head, history, YES.get(language, "yes"), language)
        if not stands(who, want, kind, last):
            failed.append(f"not kept right ({kind}): {talk[-1][:60]} -> {book.mine(who)} {last.get('keep')}")
    wrong = 0
    for talk, language in silent:
        who, head = person()
        history = []
        print("SILENT", flush=True)
        for words in talk:
            say(head, history, words, language)
        rows = in_app_assistant._offers(_Req).rows(who)
        if rows:
            wrong += 1
            failed.append(f"offered {rows[0]['kind']} where nothing fits: {talk[-1][:60]}")
    for talk, language, want in asked:
        who, head = person()
        history = []
        print("ASKED", flush=True)
        for words in talk:
            say(head, history, words, language)
        last = say(head, history, YES.get(language, "yes"), language)
        if not stands(who, want, "reminder", last):
            failed.append(f"asked, not kept: {talk[-1][:60]} -> {book.mine(who)}")
    # Kept already: never offered again, and it is known when asked.
    who, head = person()
    book.remember(who, "నాన్నగారి బీపీ మాత్రలు", ["08:00", "20:00"], today, "day", lang="te")
    history = []
    print("KEPT", flush=True)
    say(head, history, "నాన్నగారు బీపీ మాత్రలు ఉదయం 8, రాత్రి 8 కి వేసుకుంటున్నారు, ఉప్పు తగ్గించాలా?", "te")
    if in_app_assistant._offers(_Req).rows(who):
        failed.append("offered what is kept already")
    told = say(head, history, "నాకు ఏమేం గుర్తు చేస్తున్నావు?", "te")
    if "మాత్రలు" not in told.get("reply", "") and (told.get("app_action") or {}).get("route") != "/me/due-reminders":
        failed.append("does not know what it keeps")
    say(head, history, "మాత్రలది ఇక గుర్తు చేయొద్దు", "te")
    if book.mine(who):
        failed.append("did not stop")
    print(f"\nOFFERED {good} of {len(offers)}; WRONGLY OFFERED {wrong} of {len(silent)}")
    print("\n".join(["FAILED:", *failed]) if failed else "ALL GOOD")
    return 1 if wrong > 1 or good < len(offers) * 0.7 or len(failed) > 6 else 0


if __name__ == "__main__":
    raise SystemExit(main())
