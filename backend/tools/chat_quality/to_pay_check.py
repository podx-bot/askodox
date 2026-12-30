"""Real-model check: what a person has to pay, kept from the chat with a reminder (owner's phone 2026-12-29), also right after a sum.

    ANTHROPIC_API_KEY=... python tools/chat_quality/to_pay_check.py      (run in backend/, about 60 small calls)"""
from __future__ import annotations

import os
import sys
import tempfile
from datetime import datetime, timedelta
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ.setdefault("PODX_DATABASE_PATH", str(Path(tempfile.mkdtemp()) / "pay.db"))
os.environ.setdefault("SESSION_TOKEN_SECRET", "to-pay-check-not-a-real-secret-0001")
sys.path.insert(0, str(Path(__file__).resolve().parent))
from shop_talk_check import CAPS  # noqa: E402


def main() -> int:
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.api.routes import due_reminders, pos_frontdesk, test_runs
    from app.services.due_reminders import IST
    from app.services.session_tokens import issue_token

    app = create_app()
    client, bad = TestClient(app), 0
    test_runs.who_tests = lambda *_a: (None, True)

    class _Req:
        pass

    _Req.app = app
    book = due_reminders.service(app.state.container)
    today = datetime.now(IST).date()
    monday = today + timedelta(days=(7 - today.weekday()) % 7 or 7)
    sunday, tomorrow = monday - timedelta(days=1), today + timedelta(days=1)
    if sunday <= today:  # the Sunday evening of today may be over: this check needs a day to come
        print("run on another day than Sunday"); return 0
    summed = ["45.5, 46.25, 44, 47.35 kalipi 123 tho guninchu"]  # 183.1 x 123 = 22521.3
    plain = ["add 45.5, 46.25, 44, 47.35 and multiply the total by 123"]
    nine = f"{sunday}T21:00+05:30"
    talks = [  # words, language, (amount, pay day, reminder) kept at the end or None, the action of the last words
        ([*plain, "save the bill i have to pay on monday remind me on sunday eveing 9 clock", "yes"], "en", (2252130, monday, nine), "to_pay"),
        ([*summed, "ఈ బిల్లు సేవ్ చెయ్యి, సోమవారం కట్టాలి, ఆదివారం రాత్రి 9 కి గుర్తు చెయ్యి", "అవును"], "te", (2252130, monday, nine), "to_pay"),
        (["repu current bill 1450 kattali, gurthu cheyi", "avunu"], "te", (145000, tomorrow, ""), "to_pay"),
        (["सोमवार को किराया 8000 देना है, याद दिलाना", "नहीं"], "hi", None, "to_pay"),
        (["supplier ki 12000 somavaram ivvali, aadivaram ratri 9 ki gurthu cheyi", "15000 cheyi", "avunu"], "te", (1500000, monday, nine), "to_pay"),
        (["450+380+220 kalipi save cheyi, somavaram kattali", "avunu"], "te", (105000, monday, ""), "to_pay"),
        ([*plain, "save the bill, pay on monday", "yes", "remind me on sunday 9 at night instead", "yes"], "en", (2252130, monday, nine), "to_pay"),
        (["save this and remind me\nAttachment facts: Type: DOCUMENT\nVisible text: APSPDCL electricity bill ; Amount payable 1450.00 ; Due date " + f"{today + timedelta(days=12):%d/%m/%Y}", "yes"], "en",
         (145000, today + timedelta(days=12), ""), "to_pay"),
        ([*summed, "inko 100 kalupu"], "te", None, "exact_sums"),
        (["remind me every morning at 6 to drink water"], "en", None, "other"),
    ]
    for shop in (True, False):
        for n, (said, language, want, by) in enumerate(talks):
            who = f"app-phone-92000{int(shop)}{n:04d}"
            if shop:
                pos_frontdesk._store(_Req).create_business(who, {"name": "Sai Chicken", "registration_type": "unregistered", "state_code": "37"})
            head = {"Authorization": f"Bearer {issue_token(who, app.state.container.settings.session_token_secret)}"}
            caps = CAPS if shop else [{"seller_mode": "buyer_mode"}.get(c, c) for c in CAPS if c != "shopping_tools"]
            history: list[dict] = []
            print(f"\n--- {'shop' if shop else 'me'} {n + 1}", flush=True)
            for words in said:
                got = client.post("/api/in-app/assistant", headers=head, json={"message": words, "locale": language, "capabilities": caps, "history": history}).json()
                history += [{"role": "user", "text": words}, {"role": "assistant", "text": str(got.get("reply") or "")}]
                print(f"  {words}\n    [{got.get('action')}] {got.get('reply')} {got.get('suggestions')}", flush=True)
            mine = [(r["amount_paise"], r["due_on"], r["remind_at"]) for r in book.mine(who)]
            right = mine == [] if want is None else len(mine) == 1 and mine[0][:2] == (want[0], want[1].isoformat()) and (not want[2] or mine[0][2] == want[2])
            action = str(got.get("action"))
            ok = right and (action == by if by != "other" else action not in ("to_pay", "exact_sums", "shop_talk"))
            bad += not ok
            print(f"  {'OK' if ok else 'FAIL'} kept={mine}", flush=True)
    # WHERE IS IT (owner's phone 2026-12-30): the page they mean and the way to it, never "open the three lines" for a work page.
    his = "రిమాండ్ సేవ్ చేసింది ఎలా చూడాలి నేను ఎక్కడ సేవ్ చేశారు ఏంటి అనేది"
    keep = ["సోమవారం చికెన్ బిల్లు 51610 కట్టాలి, ఆదివారం రాత్రి 8 కి గుర్తు చెయ్యి", "అవును"]
    where = [  # shop side?, words, language, the button's key ("" = any page but not a way), what stands in the reply, what does not
        (True, [*keep, his], "te", "where_s_topay", "గడువు గుర్తులు", ("☰", "మెనూ", "బాకీ")),
        (False, [*keep, "ఆ గుర్తు ఎక్కడ దాచావు?"], "te", "where_b_duephoto", "గడువు గుర్తులు", ("☰", "మెనూ", "బాకీ")),
        (True, ["ఈ నెల అమ్మకాల పేజీ ఎక్కడ ఉంది?"], "te", "", "అమ్మకాలు", ("☰", "మెనూ")),
        (True, ["staff jeethala page ekkada undi"], "te", "where_s_salary", "+", ("☰",)),
        (True, ["కస్టమర్ల బాకీలు నేను ఎలా చూడాలి, ఎక్కడ నొక్కాలి?"], "te", "where_s_dues", "బాకీలు", ("☰", "మెనూ")),
        (True, ["ग्राहकों की लिस्ट ऐप में कहाँ है?"], "hi", "where_s_customers", "+", ("☰", "मेनू")),
        (True, ["where do I set my printer in this app?"], "en", "where_set_printer", "Settings", ()),
        (False, ["where can I see my bookings in the app"], "en", "where_b_bookings", "My bookings", ("☰", "menu")),
        (False, ["how do I change the language of this app?"], "en", "where_set_language", "Settings", ()),
        (True, ["show my dues"], "en", None, "", ()),
        (False, ["దగ్గర్లో మెడికల్ షాప్ ఎక్కడ ఉంది?"], "te", None, "", ()),
    ]
    for n, (shop, said, language, key, has, never) in enumerate(where):
        who = f"app-phone-930000{n:04d}"
        if shop:
            pos_frontdesk._store(_Req).create_business(who, {"name": "Sai Chicken", "registration_type": "unregistered", "state_code": "37"})
        head = {"Authorization": f"Bearer {issue_token(who, app.state.container.settings.session_token_secret)}"}
        caps, history = CAPS if shop else [{"seller_mode": "buyer_mode"}.get(c, c) for c in CAPS if c != "shopping_tools"], []
        print(f"\n--- where {n + 1}", flush=True)
        for words in said:
            got = client.post("/api/in-app/assistant", headers=head, json={"message": words, "locale": language, "capabilities": caps, "history": history}).json()
            history += [{"role": "user", "text": words}, {"role": "assistant", "text": str(got.get("reply") or "")}]
            print(f"  {words}\n    [{got.get('action')}] {got.get('reply')} {got.get('app_action')}", flush=True)
        reply, button = str(got.get("reply") or ""), str((got.get("app_action") or {}).get("key") or "")
        ok = not button.startswith("where_") if key is None else button == key or not key
        ok = ok and has in reply and not any(w in reply for w in never)
        bad += not ok
        print(f"  {'OK' if ok else 'FAIL'}", flush=True)
    print(f"\nTO PAY CHECK: {bad} wrong of {2 * len(talks) + len(where)}", flush=True)
    return int(bad > 0)


if __name__ == "__main__":
    raise SystemExit(main())
