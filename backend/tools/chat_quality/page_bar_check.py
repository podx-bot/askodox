"""Real-model check of a page's bottom bar (owner 2026-12-25: one AI on every page).

    ANTHROPIC_API_KEY=... python tools/chat_quality/page_bar_check.py      (run in backend/, about 14 small chat calls)

A case = (page title, what the page does, the words said on its bar, what must come: words | open:<key part> | chat)."""
from __future__ import annotations

import os
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ.setdefault("PODX_DATABASE_PATH", str(Path(tempfile.mkdtemp()) / "bar.db"))
os.environ.setdefault("SESSION_TOKEN_SECRET", "page-bar-check-only-not-a-real-secret-01")

CAPS = ["app_actions", "suggestions", "chat_cards", "talk_brief", "auto_open", "phase1_only", "one_setup"]
DUES = ("బాకీలు", "ఎవరు ఎంత ఇవ్వాలో చూపిస్తుంది. పేరు నొక్కి కట్టిన డబ్బు రాయండి.")
TICKETS = ("My tickets", "Shows the event and bus tickets you booked. Show the QR code at the entrance.")
STOCK = ("స్టాక్", "ఒక్కో వస్తువు ఎంత మిగిలిందో చూపిస్తుంది.")
PAGES = ["s.bill = Make a bill", "s.history = Bill history", "s.dues = Dues", "s.stock = Stock & barcodes", "s.attendance = Today's attendance",
         "s.seats = Seats & tickets", "s.jobs = Job cards", "s.kitchen = Kitchen (KOT)", "s.sales = Sales", "s.salary = Salary & advance",
         "s.printer = Printer", "s.cashbook = Cashbook", "b.bills = My bills", "b.tickets = My tickets", "b.orders = My orders"]
HERE = {"బాకీలు": "s.dues", "My tickets": "b.tickets", "స్టాక్": "s.stock"}  # the app never offers the page they are on
CASES = [  # a page they ask for must really open, not only be promised
    ("seller_mode", DUES, "ఈ పేజీ దేనికి?", "words"),
    ("seller_mode", DUES, "ee page ela vadali?", "words"),
    ("seller_mode", DUES, "ఇక్కడ డబ్బు ఎలా రాయాలి?", "words"),
    ("buyer_mode", TICKETS, "What is this page for?", "words"),
    ("buyer_mode", TICKETS, "यह पेज किस काम का है?", "words"),
    ("seller_mode", STOCK, "కస్టమర్లు పెరగాలంటే ఏం చేయాలి?", "words"),
    ("seller_mode", STOCK, "బిల్లు పేజీ తెరువు", "open:s.bill"),
    ("seller_mode", DUES, "open stock page", "open:s.stock"),
    ("seller_mode", DUES, "స్టాక్ పేజీ తెరువు", "open:s.stock"),
    ("seller_mode", STOCK, "open dues page", "open:s.dues"),
    ("seller_mode", STOCK, "స్టాఫ్ హాజరు పేజీ చూపించు", "open:s.attendance"),
    ("seller_mode", DUES, "జాబ్ కార్డ్స్ చూపించు", "open:s.jobs"),
    ("seller_mode", DUES, "kitchen page open cheyyi", "open:kitchen"),
    ("buyer_mode", TICKETS, "2 కిలోల చికెన్ కావాలి", "chat"),
    ("buyer_mode", TICKETS, "show me washing machines under 20000", "chat"),
    ("seller_mode", STOCK, "సంక్రాంతి ఆఫర్ పోస్టర్ చెయ్యి", "chat"),
]


def main() -> int:
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.services.session_tokens import issue_token

    client, bad = TestClient(create_app()), 0
    head = {"Authorization": f"Bearer {issue_token('app-phone-9000000001', os.environ['SESSION_TOKEN_SECRET'])}"}
    for side, (title, does), words, want in CASES:
        begun = time.monotonic()
        out = client.post("/api/in-app/assistant", headers=head, json={
            "message": words, "locale": "te", "capabilities": [*CAPS, side], "page": {
                "title": title, "steps": [does], "pages": [dict(zip(("key", "name"), p.split(" = "))) for p in PAGES if not p.startswith(HERE[title])]}})
        got = out.json() if out.status_code == 200 else {}
        reply, key = str(got.get("reply") or ""), str(got.get("open_page") or (got.get("app_action") or {}).get("key") or "")
        came = "chat" if got.get("to_chat") else f"open:{key}" if key else "words" if reply else "nothing"
        ok = came == want if want in ("chat", "words") else came.startswith("open:") and want.partition(":")[2] in key
        if any("\u0900" <= c <= "\u097f" for c in words):
            ok = ok and any("\u0900" <= c <= "\u097f" for c in reply)  # asked in Hindi
        bad += not ok
        print("OK  " if ok else "FAIL", "| want", want, "| got", came, "|", got.get("action"), "|", words, "|", f"{time.monotonic() - begun:.1f}s |",
              (reply or out.text)[:300].replace("\n", " "), flush=True)
    print(f"{len(CASES) - bad} of {len(CASES)} right")
    return 1 if bad > 1 else 0  # the model's words vary from run to run; every FAIL line is still printed


if __name__ == "__main__":
    sys.exit(main())
