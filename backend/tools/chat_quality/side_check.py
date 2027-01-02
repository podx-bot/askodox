"""Real-model check of the side that follows the words (owner 2026-12-30; 2027-01-02: "frize konali" was answered and My Business stayed on top).

    ANTHROPIC_API_KEY=... python tools/chat_quality/side_check.py      (run in backend/, about 40 small chats)

A case = (the side in view, the talk so far + the message, where the app must stand after the answer). "ask" = the one question, the side stays."""
from __future__ import annotations

import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ.setdefault("PODX_DATABASE_PATH", str(Path(tempfile.mkdtemp()) / "side.db"))
os.environ.setdefault("SESSION_TOKEN_SECRET", "side-check-only-not-a-real-secret-001")

CAPS = ["meaning_tags", "app_actions", "shop_menu", "suggestions", "phase1_only", "auto_open", "answer_card", "chat_cards", "skill_cards", "purchase_bill_card",
        "one_setup", "marketing_cards", "history_cards", "auto_side", "side_on_button"]
ME, SHOP = "me", "shop"
CASES: list[tuple[str, list[str], str]] = [
    (SHOP, ["frize konali"], ME),
    (SHOP, ["frize konali", "Chest freezer ka upright freezer?", "dep frezee"], ME),
    (SHOP, ["నాకు ఒక చీర కావాలి"], ME),
    (SHOP, ["1 kg chicken kavali"], ME),
    (SHOP, ["naku hyderabad ki bus ticket kavali"], ME),
    (SHOP, ["ma babuki jwaram vachindi em cheyali"], ME),
    (SHOP, ["mujhe ek mobile lena hai"], ME),
    (SHOP, ["I want to buy a weighing scale for my shop"], ME),
    (SHOP, ["maa shop ki kotta board cheyinchali, ekkada chestaru"], ME),
    (SHOP, ["ee roju nenu tinna daniki enni calories"], ME),
    (SHOP, ["ఇంటి కరెంట్ బిల్ కట్టాలి"], ME),
    (SHOP, ["intiki plumber kavali"], ME),
    (SHOP, ["fridge vaanganum"], ME),
    (SHOP, ["నేను పెట్టిన ఆర్డర్ ఎక్కడిదాకా వచ్చింది?"], ME),
    (SHOP, ["chicken curry ela vandali"], ME),
    (SHOP, ["office ki vellali auto kavali"], ME),
    (SHOP, ["ee roju enta ammanu"], SHOP),
    (SHOP, ["2 kg rice bill veyyi"], SHOP),
    (SHOP, ["raju baki entha"], SHOP),
    (SHOP, ["stock enta undi"], SHOP),
    (SHOP, ["hello"], SHOP),
    (SHOP, ["GST ante enti"], SHOP),
    (SHOP, ["aaj ki sale kitni hui"], SHOP),
    (SHOP, ["ఈ రోజు సప్లయర్ దగ్గర 50 కిలోల బియ్యం తీసుకున్నాను, రాయి"], SHOP),
    (SHOP, ["rice rate 65 cheyyi"], SHOP),
    (SHOP, ["ఆదివారం ఆఫర్ పెట్టు"], SHOP),
    (ME, ["ee roju enta ammanu"], SHOP),
    (ME, ["raju baki entha"], SHOP),
    (ME, ["nenu ee vaaram entha ammanu"], SHOP),
    (ME, ["2 కిలోల బియ్యం బిల్ వెయ్యి"], SHOP),
    (ME, ["naa shop link ivvu"], SHOP),
    (ME, ["mere dukaan ka stock batao"], SHOP),
    (ME, ["ఈ రోజు పనివాళ్లు ఎవరు వచ్చారు?"], SHOP),
    (ME, ["biryani kavali"], ME),
    (ME, ["hello"], ME),
    (ME, ["sugar unnavallu em tinali"], ME),
    (ME, ["washing machine 7kg under 20000"], ME),
    (ME, ["నా షాపులో ఈ రోజు బిల్లులు", "3 బిల్లులు, మొత్తం ₹480", "నాకు ఇంటికి పాలు కావాలి, కొనాలి"], ME),
    (SHOP, ["ఒక కిలో బియ్యం"], "ask"),
    # Work (owner 2027-01-02): looking for a job is their own life; giving one, or earning by their own skill, is business.
    (SHOP, ["naku driver job kavali"], ME),
    (ME, ["డ్రైవర్ ఉద్యోగం ఉందా దగ్గర్లో?"], ME),
    (ME, ["maa shop lo pani cheyadaniki iddaru kurrallu kavali"], SHOP),
    (SHOP, ["ఇంట్లో పని చేయడానికి పనిమనిషి కావాలి"], ME),
    (ME, ["nenu plumber ni, customers kavali"], SHOP),
    (ME, ["నా షాప్ ASKODOX లో పెట్టాలి"], SHOP),
]


def main() -> int:
    from fastapi.testclient import TestClient

    from app.services.pos_store import PosStore
    from app.services.session_tokens import issue_token
    from server import app, container

    client, store, owner = TestClient(app), PosStore(str(container.settings.database_path)), "app-phone-919000000777"
    shop = store.create_business(owner, {"name": "Sai Kirana", "registration_type": "unregistered", "state_code": "37"})["id"]
    store.add_product(shop, owner, {"name": "Rice", "name_te": "బియ్యం", "unit": "kg", "price_paise": 6000, "rate_bp": 0, "track_stock": False})
    head = {"Authorization": f"Bearer {issue_token(owner, container.settings.session_token_secret)}"}
    bad = 0
    for side, talk, want in CASES:
        history = [{"role": "assistant" if i % 2 else "user", "text": t} for i, t in enumerate(talk[:-1])]
        got = client.post("/api/in-app/assistant", headers=head, json={"message": talk[-1], "locale": "te", "history": history,
                                                                        "capabilities": [*CAPS, "seller_mode" if side == SHOP else "buyer_mode"]}).json()
        moved, card = got.get("switch_mode"), str(got.get("chat_card") or "")
        skill = str((got.get("entities") or {}).get("skill") or "")
        # The same rule as the app's askodoxSideOfAnswer.
        after = SHOP if moved == "seller" or (side == ME and (card == "shop_talk" or (card == "skill" and skill.startswith("shop_")))) else ME if moved == "buyer" else side
        ok = bool(got.get("reply")) and (got.get("action") == "ask_side" if want == "ask" else after == want)
        bad += not ok
        print(f"{'ok ' if ok else 'BAD'} on {side:4} {talk[-1][:60]!r} -> {after} (want {want}) moved={moved} action={got.get('action')} card={card} {skill} | {str(got.get('reply'))[:100]!r}", flush=True)
    print(f"{len(CASES) - bad} of {len(CASES)} right", flush=True)
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
