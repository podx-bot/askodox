"""Owner 2026-12-14: one clear ON / OFF per person for the shop's payment sound; the role never decides once used."""
from datetime import datetime, timedelta, timezone

import pytest

from app.services.pos_payment_alerts import PosPaymentAlerts
from app.services.pos_store import PosError, PosStore

OWNER = "app-phone-9400000501"
CASHIER = "app-phone-9400000502"     # cashier, no ticks yet (role list decides until a switch is used)
ATTENDANT = "app-phone-9400000503"   # attendant with ticks (no payment sound)
MANAGER = "app-phone-9400000504"
APP = "com.phonepe.app.business"


@pytest.fixture()
def env(tmp_path):
    clock = {"now": datetime(2026, 12, 14, 5, 0, tzinfo=timezone.utc)}
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: clock["now"])
    pushes = []
    alerts = PosPaymentAlerts(store, notify=lambda *a: pushes.append(a), feature_on=lambda: True)
    biz = store.create_business(OWNER, {"name": "Sound Kirana", "state_code": "37"})["id"]
    store.set_member(biz, OWNER, "9400000502", "cashier", label="Chintayya")
    store.set_member(biz, OWNER, "9400000503", "attendant", tools=["sale"])
    store.set_member(biz, OWNER, "9400000504", "manager")
    store.set_member(biz, OWNER, "9400000509", "cashier", label="Prasad")  # never signed in
    for u in (CASHIER, ATTENDANT, MANAGER):
        store.business(biz, u)
    alerts.update_settings(biz, OWNER, {"enabled": True})
    devs = {OWNER: alerts.register_device(biz, OWNER, {"device_key": "owner-phone-01", "listener_on": True})["device_id"]}
    for u, k in ((CASHIER, "cashier-phone-1"), (MANAGER, "manager-phone-1")):
        devs[u] = alerts.register_device(biz, u, {"device_key": k})["device_id"]
    return store, alerts, biz, devs, pushes, clock


def _row(view, key):
    return next(p for p in view["people"] if p["key"] == key)


def _fire(alerts, biz, devs, who, n):
    return alerts.report(biz, who, {"client_event_id": f"{APP}|s{n}|17299000{n}", "source_app": APP,
                                    "amount_paise": 20000 + int(n) * 100, "device_id": devs[who], "spoken": "announced"})


def test_owner_sees_everyone_with_the_true_state(env):
    _, alerts, biz, _, _, _ = env
    view = alerts.sound_people(biz, OWNER)
    assert view["can_edit"] and view["enabled"]
    assert [p["key"] for p in view["people"]][0] == "owner"
    cashier = _row(view, "0502")
    assert cashier["hears"] and cashier["hears_by"] == "role" and cashier["signed_in"]
    attendant = _row(view, "0503")
    assert not attendant["hears"] and attendant["hears_by"] == "tick"
    prasad = _row(view, "0509")
    assert not prasad["signed_in"] and prasad["phone"]["state"] == "none" and prasad["name"] == "Prasad"
    assert cashier["tells"] == "owner", "a staff phone's shop money goes to the owner only until they choose"
    assert cashier["last4"] == "0502" and cashier["ask"] == "can"
    assert _row(view, "owner")["tells"] == "all"


def test_staff_sees_only_the_owner_and_themselves(env):
    _, alerts, biz, _, _, _ = env
    view = alerts.sound_people(biz, CASHIER)
    assert {p["key"] for p in view["people"]} == {"owner", "0502"}
    assert not view["can_edit"]
    assert all(p["last4"] == "" for p in view["people"]), "staff never see last digits"
    assert _row(view, "0502")["me"]


def test_switch_off_then_on_keeps_every_other_permission(env):
    store, alerts, biz, devs, pushes, _ = env
    before = store.members(biz, OWNER)
    alerts.set_hears(biz, OWNER, "0502", False)
    cashier = next(m for m in store.members(biz, OWNER) if m["phone_last4"] == "0502")
    assert "payalerts" not in cashier["tools"] and not cashier["hears_payments"]
    assert set(cashier["tools"]) | {"payalerts"} == set(next(m for m in before if m["phone_last4"] == "0502")["role_tools"])
    pushes.clear()
    _fire(alerts, biz, devs, OWNER, "1")
    assert CASHIER not in {p[0] for p in pushes}, "OFF means OFF"
    view = alerts.set_hears(biz, OWNER, "0502", True)
    assert _row(view, "0502")["hears"] and _row(view, "0502")["hears_by"] == "tick"
    pushes.clear()
    _fire(alerts, biz, devs, OWNER, "2")
    assert CASHIER in {p[0] for p in pushes}, "ON means ON"


def test_attendant_switched_on_hears_whatever_the_role(env):
    store, alerts, biz, _, _, _ = env
    alerts.set_hears(biz, OWNER, "0503", True)
    att = next(m for m in store.members(biz, OWNER) if m["phone_last4"] == "0503")
    assert att["hears_payments"] and "sale" in att["tools"]


def test_owner_row_is_the_owners_own_mute(env):
    _, alerts, biz, devs, pushes, _ = env
    alerts.set_hears(biz, OWNER, "owner", False)
    assert not _row(alerts.sound_people(biz, OWNER), "owner")["hears"]
    pushes.clear()
    _fire(alerts, biz, devs, CASHIER, "3")
    assert OWNER not in {p[0] for p in pushes}
    alerts.set_hears(biz, OWNER, "owner", True)
    pushes.clear()
    _fire(alerts, biz, devs, CASHIER, "4")
    assert OWNER in {p[0] for p in pushes}


def test_only_the_owner_switches(env):
    _, alerts, biz, _, _, _ = env
    with pytest.raises(PosError) as e:
        alerts.set_hears(biz, MANAGER, "0502", False)
    assert e.value.status == 403


def test_ask_is_one_push_a_day_then_a_week_after_an_answer_and_never_after_two_noes(env):
    _, alerts, biz, _, pushes, clock = env
    pushes.clear()
    view = alerts.ask_tells(biz, OWNER, "0502")
    assert [p[0] for p in pushes] == [CASHIER]
    assert "9400000502" not in " ".join(str(x) for x in pushes[0][1:]), "no phone number in the push"
    assert _row(view, "0502")["ask"] == "asked"
    with pytest.raises(PosError) as e:
        alerts.ask_tells(biz, OWNER, "0502")
    assert e.value.status == 429
    alerts.set_share(biz, CASHIER, {"mode": "none"})          # no 1
    assert _row(alerts.sound_people(biz, OWNER), "0502")["ask"] == "wait"
    clock["now"] += timedelta(days=8)
    alerts.ask_tells(biz, OWNER, "0502")
    alerts.set_share(biz, CASHIER, {"mode": "some", "listeners": [alerts._ref(biz, OWNER)]})  # no 2
    clock["now"] += timedelta(days=8)
    assert _row(alerts.sound_people(biz, OWNER), "0502")["ask"] == "no_more"
    with pytest.raises(PosError) as e:
        alerts.ask_tells(biz, OWNER, "0502")
    assert e.value.status == 409
    with pytest.raises(PosError) as e:
        alerts.ask_tells(biz, OWNER, "0509")
    assert e.value.status == 409, "a person not signed in yet cannot be asked"


def test_staff_phone_never_gets_the_owners_phone_state_or_choices(env):
    _, alerts, biz, _, _, _ = env
    owner = _row(alerts.sound_people(biz, CASHIER), "owner")
    assert owner["tells"] == "" and owner["phone"]["state"] == ""
    manager_view = alerts.sound_people(biz, MANAGER)
    assert len(manager_view["people"]) == 5 and all(p["last4"] == "" for p in manager_view["people"])


def test_only_money_roles_can_tell_and_owner_money_line(env):
    _, alerts, biz, _, _, _ = env
    view = alerts.sound_people(biz, OWNER)
    assert _row(view, "0502")["can_tell"] and not _row(view, "0503")["can_tell"]
    assert _row(view, "0502")["gets_owner_money"]
    alerts.set_share(biz, OWNER, {"mode": "none"})
    assert not _row(alerts.sound_people(biz, OWNER), "0502")["gets_owner_money"]


def test_switched_off_person_still_answers_and_mutes_their_own_phone(env):
    _, alerts, biz, _, _, _ = env
    alerts.set_hears(biz, OWNER, "0503", False)
    out = alerts.set_listening(biz, ATTENDANT, {"source": "*", "muted": True})
    assert "people" in out, "a person the owner switched off gets the people list back, never a 403"
    assert _row(alerts.sound_people(biz, OWNER), "0503")["muted_self"]


def test_switching_on_a_person_without_a_phone_sends_one_open_push(env):
    _, alerts, biz, _, pushes, _ = env
    pushes.clear()
    alerts.set_hears(biz, OWNER, "0503", True)                 # attendant: signed in, no phone registered
    assert [p[0] for p in pushes] == [ATTENDANT]
    pushes.clear()
    alerts.set_hears(biz, OWNER, "0502", True)                 # cashier already has a phone
    assert pushes == []


def test_tells_owner_only_choice_reads_back(env):
    _, alerts, biz, _, _, _ = env
    owner_ref = alerts._ref(biz, OWNER)
    alerts.set_share(biz, CASHIER, {"mode": "some", "listeners": [owner_ref]})
    assert _row(alerts.sound_people(biz, OWNER), "0502")["tells"] == "owner"
    alerts.set_share(biz, CASHIER, {"mode": "none"})
    assert _row(alerts.sound_people(biz, OWNER), "0502")["tells"] == "none"


def test_members_list_shows_the_true_sound_state(env):
    store, _, biz, _, _, _ = env
    rows = {m["phone_last4"]: m for m in store.members(biz, OWNER)}
    assert rows["0502"]["hears_payments"]            # cashier, no ticks -> role list
    assert not rows["0503"]["hears_payments"]        # attendant ticked without payment sound
    assert rows["0504"]["hears_payments"]            # manager, role list
