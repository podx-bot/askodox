"""Shop orders auto-accepted when in stock and inside the owner's own rules (owner 2026-12-01); rules said in chat."""
from datetime import datetime, timezone

from app.services.shop_order_rules import decide, describe, parse_said


def test_rules_are_heard_in_telugu_english_and_hinglish_and_nothing_is_guessed():
    assert parse_said("రాత్రి 10 తర్వాత ఆర్డర్లు వద్దు")["close_after"] == "22:00"
    assert parse_said("no orders after 10:30 pm")["close_after"] == "22:30"
    assert parse_said("no orders before 9 am")["open_from"] == "09:00"
    assert parse_said("raat 10 baje ke baad order nahi")["close_after"] == "22:00"
    assert parse_said("కనీసం 150 రూపాయలు")["min_order_paise"] == 15000
    assert parse_said("5 km దాటితే డెలివరీ వద్దు")["max_km"] == 5.0
    assert parse_said("delivery వద్దు")["no_delivery"] is True
    assert parse_said("auto accept off")["auto_accept"] is False
    assert parse_said("ఈ రోజు వాతావరణం బాగుంది")["found"] == []


def test_in_stock_and_rules_kept_is_accepted_otherwise_reason_alternative_refund():
    rules = {"auto_accept": True, "close_after": "22:00", "open_from": "", "min_order_paise": 20000, "max_km": 5,
             "no_delivery": False}
    order = {"kind": "delivery", "total_paise": 30000, "items": ["Biryani"]}
    noon = datetime(2026, 12, 1, 6, 30, tzinfo=timezone.utc)  # 12:00 IST
    assert decide(rules, order, noon, short=[], alternatives=[], km=2)["action"] == "accept"
    night = datetime(2026, 12, 1, 17, 0, tzinfo=timezone.utc)  # 22:30 IST
    late = decide(rules, order, night, short=[], alternatives=[], km=2)
    assert late["action"] == "reject" and late["code"] == "closed_time" and late["refund_te"] and late["alternative_en"]
    assert decide(rules, {**order, "total_paise": 15000}, noon, short=[], alternatives=[], km=1)["code"] == "below_minimum"
    assert decide(rules, order, noon, short=[], alternatives=[], km=9)["code"] == "too_far"
    gone = decide(rules, order, noon, short=["Biryani"], alternatives=["Veg Biryani"], km=1)
    assert gone["code"] == "out_of_stock" and "Veg Biryani" in gone["alternative_en"]
    assert decide(rules, {**order, "items": ["A", "B"]}, noon, short=["A"], alternatives=[])["action"] == "owner"
    assert decide({**rules, "auto_accept": False}, order, noon, short=[], alternatives=[])["action"] == "owner"
    assert "22:00" in describe(rules, True)


# ---- the front desk itself: auto-accept, auto-decline with reason + alternative + refund line, owner override
def _desk(tmp_path, now):
    from app.services.pos_frontdesk import PosFrontDesk
    from app.services.pos_restaurant import PosRestaurant
    from app.services.pos_store import PosStore

    store = PosStore(str(tmp_path / "rules.db"), clock=lambda: now[0])
    pushes = []
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda u, t, b, r, k: pushes.append((u, t, b, k)))
    biz = store.create_business("app-phone-9400000901", {"name": "Murali Hotel", "template": "restaurant",
                                                          "state_code": "37"})["id"]
    biryani = store.add_product(biz, "app-phone-9400000901", {"name": "Chicken Biryani", "unit": "plate",
                                                               "price_paise": 16000})["id"]
    return desk, biz, biryani, pushes


def test_customer_order_is_accepted_by_itself_and_declined_after_the_owners_hour(tmp_path):
    from datetime import timedelta

    from app.services.pos_frontdesk import QR_PREFIX

    owner, customer = "app-phone-9400000901", "app-phone-9876500001"
    now = [datetime(2026, 12, 1, 6, 30, tzinfo=timezone.utc)]  # 12:00 IST
    desk, biz, biryani, pushes = _desk(tmp_path, now)
    ok = desk.place(customer, f"{QR_PREFIX}{biz}", {"items": [{"product_id": biryani}], "kind": "takeaway",
                                                    "client_txn_id": "txn-auto-0001"})
    # Owner 2026-12-12: a NEW buyer's cash order is not accepted by itself -- the shop hears it and says yes / no.
    assert ok["stage"] == "placed" and "auto" not in ok
    assert any(p[0] == owner and "కొత్త కస్టమర్ క్యాష్" in p[1] for p in pushes), "the shop hears the new cash order"
    assert desk.confirm(biz, owner, ok["id"])["stage"] == "accepted", "the shop's one-tap yes"
    # The chat card shows what WOULD change first (owner 2026-12-11: saved only after the owner's yes).
    preview = desk.say_order_rules(biz, owner, "రాత్రి 10 తర్వాత ఆర్డర్లు వద్దు", dry_run=True)
    assert preview["dry_run"] is True and preview["would_change"] is True and preview["close_after"] == "22:00"
    assert desk.order_rules(biz, owner)["close_after"] == "", "a preview saves nothing"
    said = desk.say_order_rules(biz, owner, "రాత్రి 10 తర్వాత ఆర్డర్లు వద్దు")
    assert said["changed"] == ["close_after"] and "22:00" in said["reply"]
    assert desk.say_order_rules(biz, owner, "hello")["changed"] == []
    now[0] = datetime(2026, 12, 1, 17, 0, tzinfo=timezone.utc)  # 22:30 IST
    late = desk.place(customer, f"{QR_PREFIX}{biz}", {"items": [{"product_id": biryani}], "kind": "takeaway",
                                                      "client_txn_id": "txn-auto-0002"})
    assert late["stage"] == "rejected" and late["auto"]["code"] == "closed_time" and late["auto"]["refund_te"]
    assert any(p[0] == customer and "డబ్బులు తీసుకోలేదు" in p[2] for p in pushes), "reason + alternative + refund told"
    back = desk.override(biz, owner, late["id"], "accept")
    assert back["stage"] == "accepted", "the owner's one tap wins"
    now[0] += timedelta(minutes=1)
    assert desk.override(biz, owner, ok["id"], "reject", "kitchen closed")["stage"] == "rejected"
    off = desk.say_order_rules(biz, owner, "auto accept off")
    assert off["auto_accept"] is False
