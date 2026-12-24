"""Orders of several customers separated for one worker (owner 2026-12-24). Made-up shops only."""
import json
from datetime import datetime, timedelta

import pytest

from app.services import ai_choice, chat_calc, order_split, pos_hub
from app.services.order_split import OrderSplit, numbers_said
from app.services.pos_attendance import PosAttendance
from app.services.pos_store import IST, PosError
from tests.test_pos_frontdesk import CASHIER, COOK, OWNER, env  # noqa: F401  (fixture)

SAID = ("వంట మాస్టర్ కి ఇవ్వు. లోటస్ రెస్టారెంట్ బోన్‌లెస్ 5 కిలో, వింగ్స్ 3 కిలో. రివర్ కిచెన్ దమ్ 25 కిలో. "
        "గ్రీన్ హబ్ 8 కిలో, బోన్‌లెస్ నాలుగు కిలో")
ANSWER = {"orders": [
    {"who": "లోటస్ రెస్టారెంట్", "items": [["బోన్‌లెస్", 5, "కిలో"], ["వింగ్స్", 3, "కిలో"]]},
    {"who": "రివర్ కిచెన్", "items": [["దమ్", 25, "కిలో"]]},
    {"who": "గ్రీన్ హబ్", "items": [["", 8, "కిలో"], ["బోన్‌లెస్", 4, "కిలో"]]}], "worker": 1, "left": []}
ORDERS = [{"who": "Lotus", "items": [{"name": "Boneless", "qty": 5, "unit": "kg"}]},
          {"who": "River", "items": [{"name": "Dum", "qty": 25, "unit": "kg"}]}]


def _says(answer, seen=None):
    def write(prompt, max_tokens=0):
        if seen is not None:
            seen.append(prompt)
        return "```json\n" + json.dumps(answer, ensure_ascii=False) + "\n```"
    return write


@pytest.fixture
def split(env):  # noqa: F811
    store, biz = env[1], env[3]
    clock, pushes, rings = [datetime(2026, 12, 24, 7, 45, tzinfo=IST)], [], []
    att = PosAttendance(store, notify=lambda *a: pushes.append(a), clock=lambda: clock[0])
    return OrderSplit(att, ring=lambda *a: rings.append(a), reaches=lambda u: True), att, biz, clock, pushes, rings


def test_numbers_of_any_script_and_words():
    assert numbers_said("5 కిలో, ౩ కిలో, అర కిలో, नौ, 6+6") == {5, 3, .5, 9, 12}


def test_customers_apart_and_a_name_with_no_item_is_a_question():
    out = order_split.read(SAID, write_text=_says(ANSWER), workers=[{"ref": "0102", "name": "Cook"}])
    assert [o["who"] for o in out["orders"]] == ["లోటస్ రెస్టారెంట్", "రివర్ కిచెన్", "గ్రీన్ హబ్"]
    assert out["orders"][2]["items"][0] == {"name": "", "qty": 8.0, "unit": "కిలో"}  # the card asks which item
    assert out["orders"][2]["items"][1]["qty"] == 4 and out["ref"] == "0102" and out["left"] == []


def test_a_number_nobody_said_is_asked_and_a_said_number_not_placed_is_shown():
    out = order_split.read("Lotus boneless 5 kg, wings 3 kg", workers=[],
                           write_text=_says({"orders": [{"who": "Lotus", "items": [["Boneless", 5, "kg"], ["Wings", 9, "kg"]]}]}))
    assert out["orders"][0]["items"][1]["qty"] is None and out["left"] == ["3"]


def test_a_change_adds_to_what_is_on_the_card_and_yesterday_is_only_used_when_offered():
    two = [{"who": "Lotus", "items": [{"name": "Boneless", "qty": 5, "unit": "kg"}]}]
    seen = []
    said7 = _says({"orders": [{"who": "Lotus", "items": [["Boneless", 7, "kg"]]}]}, seen)
    assert order_split.read("2 more for Lotus", write_text=said7, workers=[], current=two)["orders"][0]["items"][0]["qty"] == 7
    assert "NOW ON THE CARD" in seen[0]
    assert order_split.read("2 more for Lotus", write_text=said7, workers=[], last=two)["orders"][0]["items"][0]["qty"] == 7
    assert order_split.read("Lotus boneless", write_text=said7, workers=[])["orders"][0]["items"][0]["qty"] is None


def test_the_orders_said_before_are_read_when_he_only_asks_to_separate():
    out = order_split.read("రెస్టారెంట్ వారీగా విడదీయి", write_text=_says(ANSWER), workers=[], before=[SAID])
    assert out["orders"][0]["items"][0]["qty"] == 5


def test_no_model_or_a_cut_answer_is_said_not_guessed():
    for write in (None, lambda p, max_tokens=0: "", lambda p, max_tokens=0: '{"orders":[{"who":"A","items":[["x",1'):
        assert order_split.read("A x 1", write_text=write, workers=[])["read"] is False


def test_send_once_one_ring_ready_comes_back_bill_and_cancel(split):
    s, att, biz, clock, pushes, rings = split
    with att.store._connect() as conn:  # the worker has opened the app
        conn.execute("UPDATE pos_members SET app_user_id = ? WHERE phone_key LIKE '%0102'", (COOK,))
    out = s.send(biz, OWNER, "txn-0001", ORDERS, "0102")
    assert [o["lines"] for o in out["orders"]] == [["Boneless 5 kg"], ["Dum 25 kg"]] and out["reached"] is True
    assert len(rings) == 1 and rings[0][0] == COOK
    assert len(s.send(biz, OWNER, "txn-0001", ORDERS, "0102")["orders"]) == 2 and len(rings) == 1  # broken network
    with pytest.raises(PosError) as err:
        s.send(biz, OWNER, "txn-0002", ORDERS, "0102")
    assert err.value.code == "sent_today"
    tasks = att.tasks(biz, COOK)["tasks"]
    assert sorted(t["who"] for t in tasks) == ["Lotus", "River"] and all(t["lines"] for t in tasks)
    lotus = next(t for t in tasks if t["who"] == "Lotus")
    att.task_done(biz, COOK, lotus["id"])
    assert [p[2] for p in pushes] == ["Lotus"] and pushes[0][0] == OWNER
    first, second = s.today(biz, OWNER)["orders"]
    assert (first["status"], second["status"]) == ("ready", "given")
    s.billed(biz, OWNER, first["id"])
    with pytest.raises(PosError):
        s.cancel(biz, OWNER, first["id"])
    s.cancel(biz, OWNER, second["id"])
    assert len(s.today(biz, OWNER)["orders"]) == 1 and s.today(biz, OWNER)["orders"][0]["billed"]
    assert [t["who"] for t in att.tasks(biz, COOK)["tasks"]] == ["Lotus"]
    assert not any("Boneless" in c["title"] for c in att.task_chips(biz, OWNER)["chips"])  # orders are not usual jobs
    clock[0] += timedelta(days=1)
    seen = []
    again = s.read(biz, OWNER, "same as yesterday", write_text=_says({"orders": [{"who": "Lotus", "items": [["Boneless", 5, "kg"]]}]}, seen))
    assert "LAST TIME" in seen[0] and again["orders"][0]["items"][0]["qty"] == 5 and again["ref"] == "0102"


def test_what_is_not_clear_is_never_sent_and_staff_cannot_send(split):
    s, _, biz, *_ = split
    for bad in ([{"who": "A", "items": [{"name": "x", "qty": None}]}], [{"who": "A", "items": [{"name": "", "qty": 8}]}]):
        with pytest.raises(PosError) as err:
            s.send(biz, OWNER, "txn-0009", bad, "0102")
        assert err.value.code == "qty"
    with pytest.raises(PosError):
        s.send(biz, CASHIER, "txn-0010", ORDERS, "0102")


def test_a_long_order_says_there_is_more_on_an_older_app(split):
    s, att, biz, *_ = split
    s.send(biz, OWNER, "txn-0011", [{"who": "Lotus", "items": [{"name": f"Item number {i}", "qty": 2, "unit": "kg"} for i in range(20)]}], "0102")
    task = att.tasks(biz, COOK)["tasks"][0]
    assert "20" in task["title"] and len(task["lines"]) == 20


def test_the_calculator_leaves_orders_alone_and_still_makes_bills():
    for words in ("లోటస్ హోటల్ 10 కేజీ చికెన్, రివర్ కిచెన్ 8 కేజీ చికెన్, 2 కేజీ మటన్", "Lotus 10 kg chicken, River 8 kg chicken",
                  "लोटस को 10 किलो आलू, रिवर को 8 किलो आलू"):
        assert chat_calc.parse_items(words) is None
    assert chat_calc.parse_items("రాము కి: చికెన్ 2 కేజీ, మటన్ 1 కేజీ 800")["customer"] == "రాము"


def test_the_card_reaches_only_apps_that_draw_it_and_never_comes_with_a_pdf():
    old = ai_choice.allowed_cards(["chat_cards", "skill_cards", "seller_mode"], signed_in=True)
    new = ai_choice.allowed_cards(["chat_cards", "skill_cards", "split_card", "seller_mode"], signed_in=True)
    assert "shop_order_split" not in ai_choice.cards_block(old) and "shop_order_split" in ai_choice.cards_block(new)
    data = {"chat_card": "skill", "make": "pdf", "entities": {"skill": "shop_order_split"}}
    for cards, want in ((old, ("", "pdf")), (new, ("skill", ""))):
        chose, entities = ai_choice.read(data, cards), {"skill": "shop_order_split"}
        ai_choice.settle_skill(chose, data, entities, cards)
        assert (chose["chat_card"], chose["make"]) == want
    assert "staff.split" in pos_hub.PAGES


def test_the_ai_own_name_for_the_job_opens_the_card():
    new = ai_choice.allowed_cards(["chat_cards", "skill_cards", "split_card", "seller_mode"], signed_in=True)
    names = {"order_split": 1, "make_order_form": 1, "clarify_order_split": 1, "split_order_by_restaurant": 1, "order_form": 1,
             "send_order_to_worker": 1, "place_order": 0, "order": 0, "track_order": 0, "orders": 0, "clarify_intent": 0, "send_order": 0}
    for name, opens in names.items():
        data, entities = {"action": name}, {}
        chose = ai_choice.read(data, new)
        ai_choice.settle_skill(chose, data, entities, new)
        assert (entities.get("skill") == "shop_order_split") is bool(opens), name


def test_a_size_like_6_plus_6_is_never_taken_as_the_quantity():
    def said(name, qty, text):
        out = order_split.read(text, workers=[], write_text=lambda *a, **k: json.dumps(
            {"orders": [{"who": "Lotus", "items": [{"name": name, "qty": qty, "unit": ""}]}], "worker": 0, "left": []}))
        return out["orders"][0]["items"][0]["qty"]
    assert said("dum 6+6", 6, "Lotus dum 6+6") is None  # what the real model answered once, 2026-12-24
    assert said("dum 6+6", 12, "Lotus dum 6+6") is None
    assert said("dum", 6, "Lotus dum 6+6") is None
    assert said("dum", 12, "Lotus dum 6+6") == 12
    assert said("dum 6+6", 6, "Lotus dum 6+6, 6 kilo") == 6


def test_the_chat_never_refuses_an_app_with_many_cards():
    from app.api.routes import in_app_assistant as route
    field = next(m.model_fields["capabilities"] for m in vars(route).values() if hasattr(m, "model_fields") and "capabilities" in m.model_fields)
    limit = next(x.max_length for x in field.metadata if hasattr(x, "max_length"))
    assert limit >= 60  # the app sent 19 of 20 on 2026-12-24: two more cards and EVERY chat turn would have been a 422
