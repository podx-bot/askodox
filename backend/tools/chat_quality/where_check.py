"""Real-model check: "where is <page>?" for pages of every group, on Me and on My Business (owner 2026-12-30: "all of it has to change like this").

    ANTHROPIC_API_KEY=... python tools/chat_quality/where_check.py      (run in backend/, about 60 small calls)"""
from __future__ import annotations

import json
import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ.setdefault("PODX_DATABASE_PATH", str(Path(tempfile.mkdtemp()) / "where.db"))
os.environ.setdefault("SESSION_TOKEN_SECRET", "where-check-not-a-real-secret-0001")
sys.path.insert(0, str(Path(__file__).resolve().parent))
from shop_talk_check import CAPS  # noqa: E402

PER_SECTION = 2


def main() -> int:
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.api.routes import pos_frontdesk, test_runs
    from app.services import one_setup
    from app.services.session_tokens import issue_token

    app = create_app()
    client, bad, asked = TestClient(app), 0, 0
    test_runs.who_tests = lambda *_a: (None, True)

    class _Req:
        pass

    _Req.app = app
    pages = json.loads(one_setup.ASSET.read_text("utf-8"))
    for side in ("shop", "me"):
        who = f"app-phone-94000{int(side == 'shop')}0001"
        if side == "shop":
            pos_frontdesk._store(_Req).create_business(who, {"name": "Sai Stores", "registration_type": "unregistered", "state_code": "37"})
        head = {"Authorization": f"Bearer {issue_token(who, app.state.container.settings.session_token_secret)}"}
        caps = CAPS if side == "shop" else [{"seller_mode": "buyer_mode"}.get(c, c) for c in CAPS if c != "shopping_tools"]
        for group in pages[side]:
            for section in group["sections"]:
                for n, (page, names) in enumerate(list(section["pages"].items())[:PER_SECTION]):
                    words = [f"యాప్‌లో {names[0]} ఎక్కడ ఉంది?", f"{names[0]} పేజీకి ఎలా వెళ్ళాలి, ఎక్కడ నొక్కాలి?"][n % 2]
                    got = client.post("/api/in-app/assistant", headers=head, json={"message": words, "locale": "te", "capabilities": caps, "history": []}).json()
                    reply, asked = str(got.get("reply") or ""), asked + 1
                    right = one_setup.way(page, "te", caps) in reply and "మెనూ" not in reply.replace(names[0], "")
                    bad += not right
                    print(f"{'OK  ' if right else 'FAIL'} [{side}] {words}\n       {page} -> [{got.get('action')}] {reply[:300]}", flush=True)
    print(f"\nWHERE CHECK: {bad} wrong of {asked}", flush=True)
    return int(bad > 0)


if __name__ == "__main__":
    raise SystemExit(main())
