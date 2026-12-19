import json
from tests.test_pos_frontdesk import OWNER, env  # noqa: F401  (fixture)

from app.services import pos_hub


def test_find_item_exact_contained_and_ambiguous():
    items = [{"id": "1", "name": "Chicken 65"}, {"id": "2", "name": "Chicken Biryani"}, {"id": "3", "name": "Mutton Biryani"}]
    assert pos_hub.find_item(items, "chicken 65")["id"] == "1"
    assert pos_hub.find_item(items, "mutton biryani")["id"] == "3"
    assert pos_hub.find_item(items, "biryani") is None  # two biryanis: ask, never guess
    assert pos_hub.find_item(items, "paneer") is None


def test_read_and_plan_keep_changes_behind_confirm():
    def model(prompt, max_tokens=0):
        return json.dumps({"action": "item_price", "item": "Chicken 65", "price": 220})
    intent = pos_hub.read("chicken 65 dhara 220", "menu", model)
    plan = pos_hub.plan(intent, [{"id": "1", "name": "Chicken 65", "price_paise": 20000}], {}, te=True)
    assert plan["confirm"] == {"action": "item_price", "product_id": "1", "price_paise": 22000,
                               "summary": plan["confirm"]["summary"]}
    assert "₹200" in plan["confirm"]["summary"] and "₹220" in plan["confirm"]["summary"]


def test_unknown_page_or_action_is_never_acted_on():
    intent = pos_hub.read("x", "hub", lambda p, max_tokens=0: json.dumps({"action": "open", "page": "admin.delete"}))
    assert intent["action"] == "unknown"
    intent = pos_hub.read("x", "hub", lambda p, max_tokens=0: json.dumps({"action": "drop_table"}))
    assert intent["action"] == "unknown"
    assert "confirm" not in pos_hub.plan(intent, [], {}, te=False)


def test_answer_uses_only_the_shops_numbers():
    numbers = {"sales": {"paise": 1845000, "bills": 41}, "split": {"cash_paise": 920000, "online_paise": 695000},
               "dues": {"paise": 230000, "people": 6}, "orders": {"new": 3, "cooking": 5}}
    text = pos_hub.answer_text(numbers, te=False)
    assert "₹18,450" in text and "41 bills" in text and "₹2,300" in text


def test_summary_and_confirmed_change_on_a_real_shop(env):  # noqa: F811
    from tests.test_pos_frontdesk import env as _env  # noqa: F401
    desk, store, rest, biz, table, biryani, fry, now, pushes = env
    with store._connect() as conn:
        numbers = pos_hub.summary(conn, biz)
    assert numbers["menu"]["items"] >= 2 and numbers["orders"]["new"] == 0
    pos_hub.run({"action": "item_off", "product_id": biryani}, store=store, desk=desk, business_id=biz, user=OWNER)
    menu = {m["id"]: m for m in desk.menu_admin(biz, OWNER)["items"]}
    assert menu[biryani]["available"] is False
    pos_hub.run({"action": "item_price", "product_id": fry, "price_paise": 12300}, store=store, desk=desk,
                business_id=biz, user=OWNER)
    assert desk.menu_admin(biz, OWNER)["items"] and any(m["price_paise"] == 12300 for m in desk.menu_admin(biz, OWNER)["items"])
    import pytest
    from app.services.pos_store import PosError
    with pytest.raises(PosError):
        pos_hub.run({"action": "delete_everything"}, store=store, desk=desk, business_id=biz, user=OWNER)


def test_spoken_expense_waits_for_confirm_then_lands_in_the_cashbook(env):  # noqa: F811
    desk, store, rest, biz, table, biryani, fry, now, pushes = env
    intent = pos_hub.read("kooragayalu 1200 karchu", "money", lambda p, max_tokens=0: json.dumps(
        {"action": "add_expense", "price": 1200, "category": "stock", "note": "vegetables"}))
    plan = pos_hub.plan(intent, [], {}, te=False)
    assert plan["confirm"]["amount_paise"] == 120000 and "vegetables" in plan["confirm"]["summary"]
    pos_hub.run(plan["confirm"], store=store, desk=desk, business_id=biz, user=OWNER)
    from app.services.pos_cashbook import PosCashbook
    assert PosCashbook(store).month(biz, OWNER)["expense_paise"] == 120000


def test_staff_advance_and_task_wait_for_confirm_then_run(env):  # noqa: F811
    desk, store, rest, biz, table, biryani, fry, now, pushes = env
    store.set_member(biz, OWNER, "9400000105", "cashier", label="Chintayya")
    people = [{"id": "0105", "name": "Chintayya"}, {"id": "0103", "name": "Prasad"}]
    intent = pos_hub.read("chintayya ki 500 advance", "chat",
                          lambda p, max_tokens=0: json.dumps({"action": "staff_advance", "person": "Chintayya", "price": 500}))
    plan = pos_hub.plan(intent, [], {}, te=True, people=people)
    assert plan["confirm"]["action"] == "staff_advance" and plan["confirm"]["ref"] == "0105"
    assert plan["confirm"]["amount_paise"] == 50000
    out = pos_hub.run(plan["confirm"], store=store, desk=desk, business_id=biz, user=OWNER)
    assert out
    task = pos_hub.plan({"action": "task_add", "person": "prasad", "note": "clean tables", "price": None}, [], {}, te=False,
                        people=people)
    assert task["confirm"] == {"action": "task_add", "ref": "0103", "note": "clean tables", "summary": task["confirm"]["summary"]}
    assert pos_hub.run(task["confirm"], store=store, desk=desk, business_id=biz, user=OWNER)["id"]
    missing = pos_hub.plan({"action": "task_add", "person": "ramu", "note": "x"}, [], {}, te=False, people=people)
    assert "confirm" not in missing and missing["open"] == "staff"


def test_report_and_check_in_and_chat_unknown():
    report = {"say_te": "ఈ రోజు బాగుంది.", "say_en": "Today went well.", "mood": "good"}
    assert pos_hub.plan({"action": "report"}, [], {}, te=True, report=report)["reply"] == "ఈ రోజు బాగుంది."
    assert pos_hub.plan({"action": "check_in"}, [], {}, te=False)["open"] == "staff.checkin"
    assert "chat" in pos_hub.PROMPT
    intent = pos_hub.read("best phone under 15000", "chat", lambda p, max_tokens=0: json.dumps({"action": "unknown"}))
    assert intent["action"] == "unknown"


def test_owner_marks_attendance_by_voice_after_confirm(env):  # noqa: F811
    desk, store, rest, biz, table, biryani, fry, now, pushes = env
    store.set_member(biz, OWNER, "9400000106", "waiter", label="Ravi")
    people = [{"id": "0106", "name": "Ravi"}]
    intent = pos_hub.read("ravi ee roju selavu", "chat",
                          lambda p, max_tokens=0: json.dumps({"action": "att_mark", "person": "Ravi", "status": "leave"}))
    plan = pos_hub.plan(intent, [], {}, te=True, people=people)
    assert plan["confirm"]["action"] == "att_mark" and plan["confirm"]["note"] == "leave" and "సెలవు" in plan["reply"]
    assert pos_hub.run(plan["confirm"], store=store, desk=desk, business_id=biz, user=OWNER)["ok"] is True
    ot = pos_hub.plan({"action": "att_mark", "person": "ravi", "status": "OT", "price": 2}, [], {}, te=False, people=people)
    assert ot["confirm"]["amount_paise"] == 120
    ask = pos_hub.plan({"action": "att_mark", "person": "ravi", "status": "OT", "price": None}, [], {}, te=False, people=people)
    assert "confirm" not in ask


def test_week_report_in_words():
    r = {"days": 7, "bills": 40, "total_paise": 2000000, "avg_day_paise": 285714, "best_day": {"date": "2026-11-16", "paise": 500000},
         "weekdays": [{"weekday": 6, "avg_paise": 500000}, {"weekday": 0, "avg_paise": 100}], "items_top": [{"name": "Dosa"}]}
    text = pos_hub.range_say(r, True)["say_te"]
    assert "₹20,000" in text and "Dosa" in text and "ఆది" in text



def test_month_sales_counts_this_month_by_day_and_last_month_apart():
    """Owner 2026-12-19 (today board): the month's mountain reads issued invoices only, by day."""
    import sqlite3
    conn = sqlite3.connect(":memory:")
    conn.row_factory = sqlite3.Row
    conn.execute("CREATE TABLE pos_invoices (id TEXT, business_id TEXT, doc_kind TEXT, local_date TEXT, status TEXT, totals TEXT)")
    for i, (day, paise, status, kind, biz) in enumerate([
            ("2026-12-02", 10000, "issued", "invoice", "b1"), ("2026-12-02", 5000, "issued", "invoice", "b1"),
            ("2026-12-10", 7000, "cancelled", "invoice", "b1"), ("2026-12-11", 3000, "issued", "credit_note", "b1"),
            ("2026-11-30", 40000, "issued", "invoice", "b1"), ("2026-10-31", 99000, "issued", "invoice", "b1"),
            ("2026-12-03", 55000, "issued", "invoice", "other")]):
        conn.execute("INSERT INTO pos_invoices VALUES (?,?,?,?,?,?)",
                     (f"m{i}", biz, kind, day, status, json.dumps({"grand_total_paise": paise})))
    out = pos_hub.month_sales(conn, "b1", today="2026-12-19")
    assert out["month"] == "2026-12" and out["paise"] == 15000
    assert out["days"] == [{"date": "2026-12-02", "paise": 15000}]
    assert out["last_month_paise"] == 40000
    assert pos_hub.month_sales(conn, "b1", today="2027-01-05")["last_month_paise"] == 15000
