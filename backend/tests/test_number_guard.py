"""Tester 2026-12-16: a customer-care number the model made up is how people lose money."""
import pytest

from app.services import number_guard as g

EV = ("[S1] (official) PhonePe help | https://www.phonepe.com/contact | published=None | call 080-1111-2222\n"
      "[S2] (official) care | https://phonepe-care.com/x | published=None | call 9876501234\n"
      "[S3] (web) Asha clinic | https://list.example/asha | published=None | phone 0866 2434567\n")


@pytest.mark.parametrize("reply", [
    "PhonePe హెల్ప్‌లైన్ 08012345678 కి కాల్ చేయండి.",
    "Call PhonePe customer care 1800 123 4567 now.",
    "PhonePe హెల్ప్‌లైన్ 9876501234",  # on a look-alike site only
    "SBI हेल्पलाइन 98765 43210 पर कॉल करें",
])
def test_a_number_nobody_gave_is_never_shown(reply):
    out = g.clean(reply, evidence=EV, words="phonepe wrong transfer")
    assert not g._NUMBER.search(out)
    assert any(text in out for text in g.INSTEAD.values())


@pytest.mark.parametrize("reply", [
    "PhonePe helpline 080-68727374", "Cyber fraud 1930, RBI 14448, consumer 1800-11-4000",
    "PhonePe helpline 080-1111-2222",  # the company's own page in the evidence
    "Asha clinic: 0866 2434567",  # not a help line: any source
    "UTR 123456789012, ₹2000, 16-12-2026, 10:30, 7×9=63, 2000-2500",
    "https://x.example/p/9876543210",
])
def test_checked_numbers_and_other_figures_stay(reply):
    assert g.clean(reply, evidence=EV, words="phonepe") == reply


def test_the_persons_own_number_stays():
    reply = "బిల్లు customer 98765 43210 కి పంపండి"
    assert g.clean(reply, known="my customer 9876543210") == reply
    assert g.clean(reply) != reply


def test_the_chat_brain_uses_the_guard():
    import inspect

    from app.services import universal_ai_assistant_service as svc
    assert "number_guard.clean(" in inspect.getsource(svc.UniversalAIAssistantService.decide)
    assert "NEVER write a customer-care" in svc.DRAFT_FIRST_RULES
