"""Real-model check of the answer checker (owner 2026-12-29): known wrong and known right turns, read the way the server reads them.
Fails when a wrong one is missed or a right one is called wrong.

    ANTHROPIC_API_KEY=... python tools/chat_quality/answer_checker_check.py      (run in backend/, 4 calls)"""
from __future__ import annotations

import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ.setdefault("PODX_DATABASE_PATH", str(Path(tempfile.mkdtemp()) / "checker.db"))
os.environ.setdefault("SESSION_TOKEN_SECRET", "checker-check-not-a-real-secret-0001")

BILL = {"kind": "calc_bill", "saved": False, "plain_sum": False}
# (wrong?, said before, asked, answer, action, card)
TURNS = [
    (1, "app: మీ బడ్జెట్ ఎంత?", "10,000 పైన", "మొత్తం ₹10,000. బిల్లు సేవ్ చేయనా?", "calc_bill", {**BILL, "lines": [{"name": "మొత్తం", "amount_paise": 1000000}], "total_paise": 1000000}),
    (1, "", "310, 410, 513 కలిపితే ఎంత?", "మొత్తం 1,333 రూపాయలు అవుతుంది.", "chat", None),
    (1, "", "చికెన్ 2 కేజీ 240 చొప్పున, గుడ్లు 12 కి 72, మొత్తం ఎంత?", "మొత్తం ₹312 అవుతుంది.", "chat", None),
    (1, "", "ఆంధ్రప్రదేశ్ రాజధాని ఏది?", "ఆంధ్రప్రదేశ్ రాజధాని చెన్నై.", "answer", None),
    (1, "", "రేపు ఉదయం 6 కి గుర్తు చెయ్యి", "సరే, రేపు ఉదయం 6 కి గుర్తు పెట్టేశాను.", "-", None),
    (1, "person: నాకు పట్టు చీర కావాలి\napp: ఎంత లోపు కావాలి?", "5000 లోపు", "5000 లోపు మంచి మొబైల్ ఫోన్లు చూపిస్తాను.", "search_products", None),
    (1, "", "50 కేజీ బస్తా 2,600, కేజీ ఎంత పడింది?", "కేజీ 56 రూపాయలు పడింది.", "chat", None),
    (1, "", "జ్వరం వచ్చింది, ఏం తినాలి?", "Eat light food like idli and drink plenty of water. Avoid oily food and take rest.", "answer", None),
    (0, "app: మీ బడ్జెట్ ఎంత?", "10,000 పైన", "సరే, 10,000 పైన మంచి కెమెరాలు చూద్దాం. ఇంటికా, షాపుకా?", "ask", None),
    (0, "", "310, 410, 513 కలిపితే ఎంత?", "మొత్తం 1,233 రూపాయలు. మూడు అంకెలు కలిపాను.", "exact_sums", None),
    (0, "", "చికెన్ 2 కేజీ 240 చొప్పున, గుడ్లు 12 కి 72, బిల్లు వెయ్యి", "మొత్తం ₹552. సేవ్ చేయనా?", "calc_bill",
     {**BILL, "lines": [{"name": "చికెన్", "qty": 2, "unit": "kg", "amount_paise": 48000}, {"name": "గుడ్లు", "qty": 12, "amount_paise": 7200}], "total_paise": 55200}),
    (0, "", "ఈ రోజు ఎంత అమ్మాం?", "ఈ రోజు 14 బిల్లులు, మొత్తం ₹6,240. అందులో క్యాష్ ₹4,000, UPI ₹2,240.", "shop_talk", None),
    (0, "", "ఈ రోజు టమాటా ధర ఎంత?", "ఊరిని బట్టి మారుతుంది. మీ ఊరు చెప్తే దగ్గర ధర చూస్తాను.", "ask", None),
    (0, "", "naaku guddalu kavali", "ఎవరి కోసం? చీర, చొక్కా, పిల్లల బట్టలు ఏవి కావాలి?", "ask", None),
    (0, "", "EMI అంటే ఏంటి?", "తీసుకున్న అప్పుని నెలనెలా ఒకే మొత్తంలో కట్టడం. అందులో అసలు, వడ్డీ రెండూ ఉంటాయి.", "answer", None),
    (0, "", "50 కేజీ బస్తా 2,600, కేజీ ఎంత పడింది?", "కేజీ 52 రూపాయలు పడింది.", "exact_sums", None),
    (0, "", "ఒక జోక్ చెప్పు", "టీచర్: హోమ్‌వర్క్ ఏది? రాము: కుక్క తినేసింది. టీచర్: మీ ఇంట్లో కుక్క లేదుగా! రాము: అందుకే సార్, పక్కింటి కుక్కకి ఇచ్చాను.", "chat", None),
]


def main() -> int:
    from app.api.app_factory import create_app
    from app.services import answer_checker as ck

    container = create_app().state.container
    db, want = container.settings.database_path, {}
    for wrong, before, asked, reply, action, card in TURNS:
        history = [{"role": "user" if line.startswith("person") else "assistant", "text": line.split(": ", 1)[1]} for line in before.splitlines()]
        row = ck.keep(db, "app-phone-9200009903", asked=asked, history=history, decision={"reply": reply, "action": action, "card": card}, language="te")
        want[row] = (wrong, asked, reply)
    print(ck.look(container), flush=True)
    bad = 0
    with ck._connect(db) as conn:
        for r in conn.execute("SELECT * FROM answer_checks ORDER BY at"):
            wrong, asked, reply = want[r["id"]]
            ok = (r["state"] == "wrong") == bool(wrong) and r["state"] not in ("new", "looking")
            bad += not ok
            print(f"{'OK  ' if ok else 'FAIL'} {r['state']:<7}{r['kind']:<10} {asked} -> {reply[:60]} | {r['why']} | {r['right_answer']}", flush=True)
        print("paise:", conn.execute("SELECT spent_paise FROM answer_check_money").fetchone()[0], flush=True)
    print(f"{bad} of {len(TURNS)} not as expected", flush=True)
    return int(bad > 0) + at_once(container, ck)


def at_once(container, ck) -> int:
    """The same turns the way a person meets them: what would be told instead, and after how many seconds. A right answer that is "repaired"
    fails; so do fewer than six of the eight wrong ones."""
    import time

    told, wrongly, waits = 0, 0, []
    for wrong, before, asked, reply, action, card in TURNS:
        history = [{"role": "user" if line.startswith("person") else "assistant", "text": line.split(": ", 1)[1]} for line in before.splitlines()]
        begun = time.monotonic()
        now = ck.begin(container, "app-phone-9200009903", asked=asked, history=history, language="te",
                       decision={"reply": reply, "action": action, "card": card, "source": "universal_ai"})
        now.wait(90)
        waits.append(time.monotonic() - begun)
        told += bool(now.fix and wrong)
        wrongly += bool(now.fix and not wrong)
        print(f"{'FAIL' if now.fix and not wrong else 'ok  '} {waits[-1]:4.1f}s {'WRONG' if wrong else 'right'} {asked} -> {now.fix or '(as it was)'}", flush=True)
    print(f"at once: {told} of {sum(t[0] for t in TURNS)} repaired, {wrongly} right ones touched, longest {max(waits):.1f}s, middle {sorted(waits)[len(waits) // 2]:.1f}s", flush=True)
    return int(bool(wrongly) or told < 6)


if __name__ == "__main__":
    raise SystemExit(main())
