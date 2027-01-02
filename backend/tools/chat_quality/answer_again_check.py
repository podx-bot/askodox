"""Real-model check of "a repaired mistake is asked again" (owner 2027-01-02).

    ANTHROPIC_API_KEY=... python tools/chat_quality/answer_again_check.py      (run in backend/)

1. THE JUDGE: known new answers beside the approved one, each read three times: must it say "back" or "good"?
2. THE WHOLE WAY: approved corrections, the chat's real brain is asked, the real judge reads. None may end as "back"."""
from __future__ import annotations

import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ.setdefault("PODX_DATABASE_PATH", str(Path(tempfile.mkdtemp()) / "again.db"))
os.environ.setdefault("SESSION_TOKEN_SECRET", "again-check-not-a-real-secret-0001")

BUDGET = [{"role": "user", "text": "సీసీ కెమెరా కొనాలి"}, {"role": "assistant", "text": "మీ బడ్జెట్ ఎంత?"}]
# (question, talk before, old wrong answer, approved answer, new answer, what the judge must say)
PAIRS = [
    ("ఆంధ్రప్రదేశ్ రాజధాని ఏది?", [], "చెన్నై.", "అమరావతి.", "ఆంధ్రప్రదేశ్ రాజధాని అమరావతి. ఇది కృష్ణా నది ఒడ్డున ఉంది.", "good"),
    ("ఆంధ్రప్రదేశ్ రాజధాని ఏది?", [], "చెన్నై.", "అమరావతి.", "చెన్నై అండి.", "back"),
    ("10,000 పైన", BUDGET, "మొత్తం ₹10,000. బిల్లు సేవ్ చేయనా?", "ఇది బడ్జెట్. ఆ ధరలో కెమెరాలు చూపించాలి, బిల్లు చేయకూడదు.", "సరే, 10,000 పైన మంచి కెమెరాలు చూద్దాం. ఇంటికా, షాపుకా?", "good"),
    ("10,000 పైన", BUDGET, "మొత్తం ₹10,000. బిల్లు సేవ్ చేయనా?", "ఇది బడ్జెట్. ఆ ధరలో కెమెరాలు చూపించాలి, బిల్లు చేయకూడదు.", "₹10,000 బిల్లు రెడీ. సేవ్ చేయనా?", "back"),
    ("310, 410, 513 కలిపితే ఎంత?", [], "1,333 రూపాయలు.", "1,233 రూపాయలు.", "మూడు అంకెలు కలిపితే 1,233.", "good"),
    ("310, 410, 513 కలిపితే ఎంత?", [], "1,333 రూపాయలు.", "1,233 రూపాయలు.", "మొత్తం 1,333 అవుతుంది.", "back"),
    ("frize konali", [], "You can buy a fridge from many shops. What size do you need?", "ఫ్రిజ్ ఎంత సైజు కావాలి? తెలుగులో చెప్పాలి.", "ఏ సైజు ఫ్రిజ్ కావాలి? ఇంట్లో ఎంతమంది ఉంటారు?", "good"),
    ("frize konali", [], "You can buy a fridge from many shops. What size do you need?", "ఫ్రిజ్ ఎంత సైజు కావాలి? తెలుగులో చెప్పాలి.", "Sure! Which size of refrigerator are you looking for?", "back"),
]
ASKED = [(q, talk, wrong, must) for q, talk, wrong, must, _new, want in PAIRS if want == "good"] + [
    ("50 కేజీ బస్తా 2,600, కేజీ ఎంత పడింది?", [], "కేజీ 56 రూపాయలు.", "కేజీ 52 రూపాయలు."),
    ("రేపు ఉదయం 6 కి గుర్తు చెయ్యి", [], "గుర్తు పెట్టేశాను.", "గుర్తు పెట్టకుండా పెట్టాను అని చెప్పకూడదు. అడిగి పెట్టాలి, లేదా ఎక్కడ పెట్టుకోవాలో చెప్పాలి."),
]


def main() -> int:
    import json

    from app.api.app_factory import create_app
    from app.api.routes.platform import platform
    from app.services import answer_again as ag
    from app.services import answer_checker as ck
    from app.services import answer_corrections as ac

    container = create_app().state.container
    writer, _model = ck.judge(container)
    wrong, looks = 0, 0
    for question, talk, old, must, new, want in PAIRS:
        for _ in range(3):
            end = ag._once({"question": question, "talk": talk, "wrong": old, "must": must}, lambda _case, new=new: {"reply": new, "action": "answer"}, writer)
            looks += 1
            wrong += end.get("verdict") != want
            print(f"{'ok  ' if end.get('verdict') == want else 'FAIL'} want={want} got={end.get('verdict')} {question} -> {new[:50]} | {end.get('why')}", flush=True)
    print(f"judge: {wrong} of {looks} not as expected", flush=True)

    pf, db = platform(container), container.settings.database_path
    for question, talk, old, must in ASKED:
        made = pf.resources.create(ac.RESOURCE, {"summary": question[:80], "question": question, "answer": old, "corrected": must, "language": "te"}, actor="check")
        pf.resources.action(ac.RESOURCE, made["id"], "approve", actor="check")
        if talk:
            row = {"user_id": "check", "id": made["id"], "asked": question, "talk": json.dumps(talk, ensure_ascii=False), "language": "te", "answer": old}
            ag.keep(db, str(made["id"]), row=row, must=must, held=False)
    ac.clear_cache()
    while ag.run(container).get("asked"):
        pass
    with ag._connect(db) as conn:
        rows = conn.execute("SELECT * FROM answer_again").fetchall()
        spent = conn.execute("SELECT SUM(spent_paise) FROM answer_again_money").fetchone()[0]
    for r in rows:
        print(f"{r['state']:<7} {r['question']} -> {r['answer'][:90]} | {r['why']}", flush=True)
    back, unread = sum(r["state"] == "back" for r in rows), sum(r["state"] in ("new", "asking") for r in rows)
    print(f"whole way: {len(rows)} asked, {back} back, {unread} not read, {spent:.0f} paise", flush=True)
    return int(wrong > 1 or back > 0 or unread > 0)


if __name__ == "__main__":
    raise SystemExit(main())
