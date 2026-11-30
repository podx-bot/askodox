"""Standard measures told once, used for ever (owner 2026-11-30: "chef can change, the system shouldn't")."""

import os
import tempfile
import uuid

from app.services.chat_sop import ChatSop


def _u():
    return f"app-phone-94{uuid.uuid4().int % 10**8:08d}"


def test_save_once_then_scaled_for_any_count():
    c, u = ChatSop(os.path.join(tempfile.mkdtemp(), "s.db")), _u()
    saved = c.solve(u, "బిర్యానీ రెసిపీ 10 ప్లేట్లకి: చికెన్ 1.5 కేజీ, రైస్ 1 కేజీ, నూనె 200 ml. విధానం: మారినేట్ 2 గంటలు")
    assert saved["card"]["version"] == 1 and len(saved["card"]["lines"]) == 3
    assert saved["card"]["steps"].startswith("మారినేట్")
    out = c.solve(u, "బిర్యానీ 3 ప్లేట్లకి కొలతలు?")
    assert [l["qty"] for l in out["card"]["lines"]] == [0.45, 0.3, 60.0]
    assert c.solve(u, "biryani recipe for 10 plates: chicken 2 kg")["card"]["version"] == 1, "new name, new sheet"
    assert c.solve(u, "బిర్యానీ రెసిపీ 10 ప్లేట్లకి: చికెన్ 1.6 కేజీ")["card"]["version"] == 2


def test_only_the_persons_own_sheet_and_no_guessing():
    c, u = ChatSop(os.path.join(tempfile.mkdtemp(), "s.db")), _u()
    c.solve(u, "సాంబార్ కొలతలు 20 ప్లేట్లకి: పప్పు 1 కేజీ")
    assert c.solve(_u(), "సాంబార్ 5 ప్లేట్లకి కొలతలు") is None, "another person's sheet is never used"
    assert c.solve(u, "పులావ్ 5 ప్లేట్లకి కొలతలు") is None, "no sheet -> the chat answers normally"
    assert c.solve(u, "hello there") is None


def test_plate_cost_only_when_every_line_has_a_price(tmp_path):
    from app.services.chat_sop import ChatSop

    sop = ChatSop(str(tmp_path / "s.db"))
    saved = sop.solve("app-u1", "biryani recipe for 10 plates: chicken 1.5 kg ₹200, rice 1 kg ₹60", te=False)
    assert saved and "Cost" in saved["reply"]
    asked = sop.solve("app-u1", "biryani for 5 plates recipe", te=False)
    assert "each" in asked["reply"] and asked["card"]["lines"][0]["qty"] == 0.75
    sop.solve("app-u2", "dosa recipe for 10 plates: batter 1 kg ₹80, oil 100 ml", te=False)
    assert "Cost" not in sop.solve("app-u2", "dosa for 2 plates recipe", te=False)["reply"]
