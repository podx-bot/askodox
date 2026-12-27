"""Owner 2026-12-27: joining to work with ASKODOX is a talk, not a form."""
import pytest

from app.api.routes.delivery import PARTNER_SERVICES, PartnerBody
from app.services import work_talk as wt
from app.services.delivery_jobs import TRADES
from test_shop_talk import Brain, say, use

RAVI = {"town": "Vuyyuru", "works": ["home_work"], "trades": ["ac_fridge"], "vehicle": "two_wheeler"}


def named(tool, **given):
    return {**use(tool), "input": given}


class Work:
    def __init__(self, **now):
        self.now, self.sent, self.switched = now or None, [], []

    def record(self):
        return self.now

    def send(self, data):
        self.sent.append(PartnerBody(**data))
        self.now = {"status": "PENDING_REVIEW", "docs_missing": ["driving_licence", "vehicle_rc"], **data}
        return self.now

    def switch(self, on):
        self.switched.append(on)


def test_he_says_what_he_does_and_the_yes_sends_it():
    work = Work()
    asked = wt.turn({}, "నా పేరు రవి, ఉయ్యూరు, AC బాగు చేస్తాను, బైక్ ఉంది", work, ask=Brain([named("propose", name="రవి", **RAVI)]))
    assert asked["reply"].startswith("రవి, Vuyyuru. పని: ఇళ్ల దగ్గర పని (AC, ఫ్రిజ్). వచ్చేది: బైక్.") and "ట్రిప్ లేదా పని ఉన్నప్పుడే" in asked["reply"]
    assert asked["chips"] == ["అవును", "సరిచెయ్యి", "కాదు"] and work.sent == []
    done = wt.turn(asked["state"], "అవును", work, ask=Brain())
    (sent,) = work.sent
    assert (sent.services, sent.trades, sent.vehicle, sent.trip_location_consent) == (["home_service"], ["ac_fridge"], "two_wheeler", True)
    assert "లైసెన్స్, RC" in done["reply"] and done["state"]["waiting"] is None
    assert wt.turn(asked["state"], "కాదు", work, ask=Brain())["wrote"] == 0 and len(work.sent) == 1


@pytest.mark.parametrize("given, told", [
    ({"works": ["auto_ride"], "vehicle": "two_wheeler"}, "does not go with"), ({"trades": []}, "which works at homes"), ({"town": ""}, "their town")])
def test_what_does_not_fit_is_asked_not_sent(given, told):
    brain = Brain([named("propose", name="Ravi", **{**RAVI, **given})], [say("ఇంకోసారి చెప్తారా?")])
    done = wt.turn({}, "...", Work(), ask=brain)
    assert told in brain.seen[1][1][-1]["content"][0]["content"] and done["chips"] == []


def test_no_earnings_are_promised_and_no_id_number_is_asked():
    brain = Brain([say("రోజుకి ₹1500 వస్తాయి.")], [say("మీ ఆధార్ నంబర్ చెప్పండి.")], [say("ఎంత వస్తుందో ముందే చెప్పలేను.")])
    assert wt.turn({}, "రోజుకి ఎంత వస్తుంది?", Work(), ask=brain)["reply"] == "ఎంత వస్తుందో ముందే చెప్పలేను."


def test_how_it_stands_working_today_and_other_words():
    work = Work(status="ACTIVE", name="Ravi", town="Vuyyuru", services=["ride_auto"], vehicle="three_wheeler", radius_km=5, available=False, docs_missing=[])
    brain = Brain([named("work_now", on=True)])
    assert "పని వస్తే అడుగుతాను" in wt.turn({}, "డ్యూటీ మొదలు", work, ask=brain)["reply"] and work.switched == [True]
    assert "accepted, may work" in brain.seen[0][0] and "auto_ride" in brain.seen[0][0]
    assert wt.turn({}, "2 కిలోల బియ్యం కావాలి", work, ask=Brain([named("leave")])) is None


def test_the_works_are_those_the_jobs_know():
    assert set(wt.TRADES) == set(TRADES) and {s for services, _ in wt.WORKS.values() for s in services} <= set(PARTNER_SERVICES)
    assert set(wt.FITS) == set(wt.VEHICLES)


def test_in_the_chat_the_talk_takes_the_card_and_goes_on(tmp_path, monkeypatch):
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.api.routes import test_runs
    from app.services import shopkeeper_talk
    from app.services.session_tokens import issue_token

    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "w.db"))
    app = create_app()
    service = app.state.container.universal_ai_assistant_service
    monkeypatch.setattr(service, "anthropic_api_key", "k", raising=False)
    monkeypatch.setattr(test_runs, "who_tests", lambda *_a: (None, True))
    brain = Brain([say("ఏ పని చేస్తారు?")], [named("propose", name="రవి", **RAVI)])
    monkeypatch.setattr(shopkeeper_talk, "asker", lambda _s: brain)
    monkeypatch.setattr(service, "decide", lambda *_a, **_k: {"reply": "ok", "domain": "GENERAL", "transactional": False, "action": "chat", "confidence": 0.9, "chat_card": "partner_join",
                                                              "entities": {}, "source": "universal_ai"})
    head = {"Authorization": f"Bearer {issue_token('app-phone-9400000055', app.state.container.settings.session_token_secret)}"}
    client, history = TestClient(app), []
    for words, reply in (("మీ దగ్గర పని చేయాలి", "ఏ పని చేస్తారు?"), ("AC బాగు చేస్తాను, రవి, ఉయ్యూరు, బైక్", "ఇలా పంపనా?"), ("అవును", "పంపాను")):
        got = client.post("/api/in-app/assistant", headers=head, json={"message": words, "locale": "te", "capabilities": ["chat_cards"], "history": history}).json()
        assert reply in got["reply"], got
        history += [{"role": "user", "text": words}, {"role": "assistant", "text": got["reply"]}]
    mine = client.get("/api/delivery/partners/me", headers=head)
    assert mine.json()["partner"]["status"] == "PENDING_REVIEW" and mine.json()["partner"]["trades"] == ["ac_fridge"]
