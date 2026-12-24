"""Real-model check of separating several customers' orders (owner 2026-12-24). Made-up names; every case runs 3 times.

    ANTHROPIC_API_KEY=... python tools/chat_quality/order_split_check.py      (run in backend/)"""
from __future__ import annotations

import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ.setdefault("PODX_DATABASE_PATH", str(Path(tempfile.mkdtemp()) / "split.db"))
os.environ.setdefault("SESSION_TOKEN_SECRET", "cards-check-only-not-a-real-secret-0001")

WORKERS = [{"ref": "0101", "name": "కిరణ్"}, {"ref": "0102", "name": "రవి"}]
CARD = [{"who": "లోటస్ హోటల్", "items": [{"name": "బోన్‌లెస్", "qty": 5, "unit": "కిలో"}]},
        {"who": "రివర్ కిచెన్", "items": [{"name": "దమ్", "qty": 25, "unit": "కిలో"}]}]
TE = "Telugu letters"
LONG = ("కిరణ్ కి చికెన్ ఆర్డర్ ఇవ్వు. లోటస్ రెస్టారెంట్ దమ్ 6+6, బోన్‌లెస్ 5 కిలో, వింగ్స్ 3 కిలో, ఆఫ్ జాయింట్ 3 కిలో, బిర్యానీ చికెన్ 2 కిలో. "
        "స్పైస్ కిచెన్ చెస్ట్ బోన్‌లెస్ 1 కిలో, దమ్ 25 కిలో, ఫ్రై 10 కిలో. గ్రీన్ హబ్ 8 కిలో, బోన్‌లెస్ 4 కిలో, వింగ్స్ లాలీపాప్ 2 కిలో, ఫ్రైడ్ స్ట్రిప్స్")
# name, words, extra arguments, wanted: quantities customer by customer (None = must be asked), worker
CASES = [
    ("long chicken list", LONG, {}, [[None, 5, 3, 3, 2], [1, 25, 10], [8, 4, 2, None]], "0101"),
    ("only 'separate them'", "రెస్టారెంట్ వారీగా విడదీయి", {"before": [LONG]}, [[None, 5, 3, 3, 2], [1, 25, 10], [8, 4, 2, None]], None),
    ("milk, English letters", "Lotus hotel ki paalu 20 litre, River tea stall ki paalu 8 litre perugu 3 packet, Ravi ki cheppu", {}, [[20], [8, 3]], "0102"),
    ("vegetables, Hindi", "लोटस होटल को आलू 10 किलो प्याज 5 किलो, रिवर ढाबा को टमाटर ढाई किलो", {"letters": "Hindi (Devanagari) letters"}, [[10, 5], [2.5]], ""),
    ("bakery, English", "Lotus Cafe: 12 buns, 4 cakes. River School: 200 buns", {"letters": "English letters"}, [[12, 4], [200]], ""),
    ("a change", "లోటస్ కి 2 కిలో ఎక్కువ, రివర్ కిచెన్ వద్దు", {"current": CARD}, [[7]], None),
    ("same as yesterday", "నిన్నటిలాగే పంపు, రివర్ కి 30 కిలో", {"last": CARD}, [[5], [30]], None),
    ("not an order", "ఈ రోజు ఎండ బాగా ఉంది", {"last": CARD}, [], None),
]


def main() -> int:
    from app.api.app_factory import create_app
    from app.services import order_split

    service = create_app().state.container.universal_ai_assistant_service
    bad = 0
    for name, words, extra, want, worker in CASES:
        for turn in range(3):
            out = order_split.read(words, write_text=service.write_text, workers=WORKERS, **{"letters": TE, **extra})
            got = [[i["qty"] for i in o["items"]] for o in out["orders"]]
            # A quantity with no item keeps its place with an empty name: that is the question the card asks.
            ok = sorted(got, key=str) == sorted(want, key=str) and (worker is None or out["ref"] == worker)
            bad += not ok
            shown = " / ".join(f"{o['who'] or '-'}: " + ", ".join(f"{i['name'] or '??'} {i['qty']} {i['unit']}" for i in o["items"]) for o in out["orders"])
            print("OK  " if ok else "FAIL", "|", name, turn + 1, "| worker", out["ref"] or "-", "| left", out["left"], "|", shown, flush=True)
    print(f"{len(CASES) * 3 - bad} of {len(CASES) * 3} right")
    return 0  # every line is read by a person; the cards check decides


if __name__ == "__main__":
    sys.exit(main())
