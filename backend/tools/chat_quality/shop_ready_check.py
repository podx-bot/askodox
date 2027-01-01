"""Real-model check of the shop-ready agent (owner 2027-01-01). Six kinds of shops: every item gets a rate inside a wide, sane band
(no web search key here, so this is the model's own knowledge); then the chat is told to fill the shop in a few ways.

    ANTHROPIC_API_KEY=... python tools/chat_quality/shop_ready_check.py      (run in backend/)"""
from __future__ import annotations

import os
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ.setdefault("PODX_DATABASE_PATH", str(Path(tempfile.mkdtemp()) / "ready.db"))
os.environ.setdefault("SESSION_TOKEN_SECRET", "shop-ready-check-not-a-real-secret")
sys.path.insert(0, str(Path(__file__).resolve().parent))
from shop_talk_check import CAPS  # noqa: E402

# kind -> (word in the item's English name, unit, lowest, highest rupees) that must hold
SHOPS = {
    "chicken": [("skinless", "kg", 180, 420), ("boneless", "kg", 250, 600)],
    "kirana": [("sugar", "kg", 35, 70)],
    "tea_stall": [("tea", "", 7, 40)],
    "vegetables": [("onion", "kg", 15, 90), ("tomato", "kg", 10, 120)],
    "salon": [("cut", "", 50, 400)],
    "medical_shop": [],
}
SAY = [("నా షాప్ అంతా నింపు", True), ("naa shop antha nimpu", True), ("ఐటమ్ పేజీలో అన్నీ నువ్వే నింపు", True), ("మెను పేజీ ఓపెన్ చెయ్యి", False),
       ("మాది చికెన్ షాప్, ఐటమ్స్ రేట్లు అన్నీ నువ్వే పెట్టు", True), ("naa shop lo items anni nuvve nimpu, nenu okkokkati type cheyalenu", True),
       ("fill my whole shop with items and prices", True), ("ఖాళీగా ఉన్న రేట్లు వివరాలు అన్నీ నింపు", True),
       ("చికెన్ రేటు 240 పెట్టు", False), ("నా షాప్‌కి సేల్స్ పెరగాలంటే ఏం చెయ్యాలి?", False)]


def main() -> int:
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.api.routes import in_app_assistant, test_runs
    from app.services import business_kit, shop_ready
    from app.services.pos_store import PosStore
    from app.services.session_tokens import issue_token

    app = create_app()
    client, bad = TestClient(app), 0
    owner = "app-phone-9200009911"
    head = {"Authorization": f"Bearer {issue_token(owner, os.environ['SESSION_TOKEN_SECRET'])}"}
    for kind, bands in SHOPS.items():
        if not business_kit.sub(kind):
            print(f"SKIP no kind {kind}")
            bad += 1
            continue
        made = client.post("/api/pos/auto-setup/create", headers=head, json={"name": f"Test {kind}", "subcategory": kind, "state_code": "37"}).json()
        shop, began = made.get("id") or (made.get("business") or {}).get("id"), time.time()
        seen = {}
        while time.time() - began < 100:
            seen = client.get(f"/api/pos/auto-setup/ready/{shop}", headers=head).json()
            if seen.get("state") != "making":
                break
            time.sleep(2)
        items = seen.get("items") or []
        priced = [i for i in items if i["price_paise"]]
        print(f"\n== {kind}: {seen.get('state')} in {time.time() - began:.0f} s, {len(priced)} of {len(items)} with a rate")
        for i in items:
            print(f"   {i['name']} | {i['unit']} | {i['price_paise'] / 100:g} | {i['details']} | {i['about']}")
        if kind != "medical_shop" and sum(bool(i["about"]) for i in items) < len(items) * 0.8:
            bad += 1
            print("FAIL too few lines about the items")
        if kind == "medical_shop":
            bad += bool(priced)
        elif len(priced) < len(items) * 0.8:
            bad += 1
            print("FAIL too few rates")
        for word, unit, low, high in bands:
            hit = [i for i in priced if word in i["name"].lower() and (not unit or i["unit"] == unit)]
            if not hit or any(not low * 100 <= i["price_paise"] <= high * 100 for i in hit[:3]):
                bad += 1
                print(f"FAIL {word}: {[(i['name'], i['price_paise'] / 100) for i in hit[:3]]}")
    in_app_assistant._has_shop = lambda request, user: True
    test_runs.who_tests = lambda *_a: (None, True)  # as on the owner's own phone: the shop talk is on
    for words, want in SAY:  # the app asks the shop's own bar first when "my shop" stands in the words: it must hand these on
        if want:
            out = client.post(f"/api/pos/businesses/{shop}/ask", headers=head, json={"text": words, "page": "chat", "lang": "te"}).json()
            right = not out.get("open") and not out.get("reply")
            bad += not right
            print(f"{'ok  ' if right else 'FAIL'} [bar] {words} -> {out.get('intent')} / {out.get('open') or '-'}")
    for side in ("seller_mode", "buyer_mode"):
        for words, want in SAY:
            out = client.post("/api/in-app/assistant", headers=head, json={"message": words, "locale": "te", "history": [], "capabilities": [
                side if c == "seller_mode" else c for c in CAPS] + ["shop_ready", "open_by_id"]}).json()
            key = (out.get("app_action") or {}).get("key") or ""
            right = (key == "shop_ready") == want
            bad += not right
            print(f"{'ok  ' if right else 'FAIL'} [{side}] {words} -> {key or '-'} / {out.get('chat_card') or ''} | {str(out.get('reply') or '')[:110]!r}")
    for side in ("seller_mode", "buyer_mode"):  # a phone set to English, as the owner's was on 2027-01-01 when the items list opened instead
        for words, want in SAY:
            out = client.post("/api/in-app/assistant", headers=head, json={"message": words, "locale": "en", "history": [], "capabilities": [
                side if c == "seller_mode" else c for c in CAPS] + ["shop_ready", "open_by_id", "lang_lock"]}).json()
            key = (out.get("app_action") or {}).get("key") or ""
            right = (key == "shop_ready") == want
            bad += not right
            print(f"{'ok  ' if right else 'FAIL'} [en {side}] {words} -> {key or '-'} / {out.get('chat_card') or ''} | {str(out.get('reply') or '')[:110]!r}")
    print(f"{bad} wrong")
    return 1 if bad > 2 else 0


if __name__ == "__main__":
    sys.exit(main())
