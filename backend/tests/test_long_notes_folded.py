"""Big notes stay folded (owner 2026-12-22: "the big notes: whoever wants them taps More"). A page may not gain a long
Telugu note written straight into a Text; use AskodoxMoreNote. The numbers may only go down (what is left = questions the
person answers, consent words, warnings)."""
import glob
import re
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LONG = 130
LEFT = {
    "camera_eyes_screen.dart": 1,
    "camera_study_screen.dart": 1,
    "creator_camera_screen.dart": 1,
    "eyes_camera_phone.dart": 1,
    "guide_sheet.dart": 1,
    "join_card.dart": 1,
    "money_home_screen.dart": 1,
    "my_business_screens.dart": 1,
    "my_deliveries_steps_screen.dart": 1,
    "my_phone_payments_screen.dart": 1,
    "phone_health_screen.dart": 1,
    "phone_os_screens.dart": 1,
    "pos_payment_alerts_screen.dart": 1,
    "pos_payment_alerts_setup.dart": 1,
    "pos_sale_screen.dart": 1,
    "service_shop_screen.dart": 1,
    "test_guide_screen.dart": 1,
    "yield_guide.dart": 1,
}


def _found():
    out = Counter()
    for f in glob.glob(str(ROOT / "lib/features/**/*.dart"), recursive=True):
        text = Path(f).read_text(encoding="utf-8")
        for m in re.finditer(r"\bText\(\s*askodoxWords\((?:te|_te),\s*((?:'(?:[^'\\]|\\.)*'\s*)+)", text):
            if len("".join(re.findall(r"'((?:[^'\\]|\\.)*)'", m.group(1)))) >= LONG:
                out[Path(f).name] += 1
    return out


def test_no_page_gains_a_long_open_note():
    more = {name: n for name, n in _found().items() if n > LEFT.get(name, 0)}
    assert not more, f"Fold the long note with AskodoxMoreNote: {more}"
