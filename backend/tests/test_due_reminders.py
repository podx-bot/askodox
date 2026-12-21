"""Owner 2026-12-11 (marketplace gap 5): a paper's due date -> reminders on the marked days; nothing saved before yes."""
from datetime import datetime, timezone

import pytest

from app.services import due_reminders
from app.services.due_reminders import DueError, DueReminders

USER = "app-phone-9876511111"


class _Eyes:
    anthropic_api_key = "k"

    def __init__(self, answer):
        self.answer = answer

    def _analyze_claude_many(self, prompt, photos):
        return self.answer


def test_read_keeps_only_printed_facts_and_last4():
    out = due_reminders.read_paper(_Eyes({"kind": "insurance", "title": "LIC policy 123456789",
                                          "number": "POL-987654321", "due_on": "2027-01-20", "amount": 12500.5,
                                          "every": "year"}), [(b"x", "image/jpeg")])
    assert out["read"] and out["last4"] == "4321" and "123456789" not in out["title"]
    assert out["marks"] == [30, 7, 1] and out["amount_paise"] == 1250050
    card = due_reminders.card(out)
    assert "అవును / సరిచెయ్యి / కాదు" in card["reply"] and "4321" in " ".join(card["keeps"])
    blank = due_reminders.card(due_reminders.read_paper(_Eyes({"kind": "electricity", "due_on": "soon"}), [(b"x", "image/png")]))
    assert blank["read"] is False and "తేదీ" in blank["reply"]


def test_reminders_fire_on_marks_once_and_paid_moves_on(tmp_path):
    now = [datetime(2026, 12, 21, 2, 0, tzinfo=timezone.utc)]  # 7:30 AM India: too early
    pushes = []
    svc = DueReminders(str(tmp_path / "d.db"), notify=lambda *a: pushes.append(a), clock=lambda: now[0])
    saved = svc.save(USER, {"kind": "insurance", "title": "LIC", "last4": "4321", "due_on": "2027-01-20", "every": "year"})
    with pytest.raises(DueError):
        svc.save(USER, {"kind": "insurance", "due_on": "20-13-2027"})
    assert svc.send_due() == {"sent": 0}
    now[0] = datetime(2026, 12, 21, 4, 0, tzinfo=timezone.utc)  # 9:30 AM India, 30 days before
    assert svc.send_due()["sent"] == 1 and "30 రోజుల్లో" in pushes[-1][1]
    assert svc.send_due()["sent"] == 0  # once per mark
    now[0] = datetime(2027, 1, 19, 5, 0, tzinfo=timezone.utc)  # 1 day before: 7 was missed while off -> one push
    assert svc.send_due()["sent"] == 1 and "రేపు" in pushes[-1][1]
    moved = svc.paid(USER, saved["id"])
    assert moved["due_on"] == "2028-01-20" and moved["status"] == "on"
    assert svc.stop(USER, saved["id"])["status"] == "stopped" and svc.mine(USER) == []
    with pytest.raises(DueError):
        svc.paid("someone-else", saved["id"])
