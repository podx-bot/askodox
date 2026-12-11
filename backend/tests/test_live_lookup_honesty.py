"""Owner report 2026-10-29: "Oppo Find X10" (launched days earlier) was called
fake / not released -- even after a photo and "check the official website" --
because the live check ran only for a fixed list of time words. These tests
pin the universal fix (live_lookup.py): any product / model name or explicit
lookup ask gets live evidence, leaks / "is it released" go deep, sources are
labelled, and an unbacked "fake" or "I searched" never reaches the user.
Cross-category: phones, bikes, laptops, GPUs, festivals, local commerce.
"""
import json
from datetime import datetime, timezone
from types import SimpleNamespace

import pytest

from app.services import live_lookup
from app.services.oasat_deep_research_service import OASATDeepResearchService
from app.services.universal_ai_assistant_service import UniversalAIAssistantService


class FakeModels:
    def __init__(self, reply):
        self.reply = reply
        self.prompts = []

    def generate_content(self, *, model, contents, config):
        self.prompts.append(contents)
        return SimpleNamespace(text=json.dumps({
            "reply": self.reply, "domain": "GENERAL", "transactional": False,
            "action": "answer", "confidence": 0.9, "entities": {},
        }))


class FakeResearch:
    def __init__(self, sources):
        self.sources = sources
        self.queries = []

    def research(self, query, **kwargs):
        self.queries.append(query)
        return {"sources": [dict(s) for s in self.sources], "source_count": len(self.sources)}


LAUNCH = [
    {"title": "OPPO Find X10 series launching in India on October 22", "url": "https://www.91mobiles.com/x10",
     "snippet": "Launch offers live.", "published_at": "2026-10-20T00:00:00+00:00", "domain": "www.91mobiles.com"},
    {"title": "OPPO Find X10", "url": "https://www.oppo.com/in/smartphones/find-x10/", "snippet": "Official page.",
     "domain": "www.oppo.com"},
    {"title": "Find X10 Ultra tipped to arrive later", "url": "https://leaks.example.com/x10u",
     "snippet": "A tipster claims the Ultra is expected to launch next year.", "domain": "leaks.example.com"},
]


def clock():
    return datetime(2026, 10, 29, 4, 0, tzinfo=timezone.utc)


def make(reply="ok", research=None, deep=None):
    models = FakeModels(reply)
    service = UniversalAIAssistantService(
        delegate=None, api_key="test", model="m", client=SimpleNamespace(models=models),
        research_service=research, deep_research_service=deep, clock=clock,
    )
    return service, models


@pytest.mark.parametrize("text, kind, phrase", [
    ("Oppo Find X10 గురించి చెప్పండి", "quick", "Oppo Find X10"),
    ("Oppo Find X10 కావాలి", "quick", "Oppo Find X10"),
    ("is Oppo Find X10 released", "deep", "Oppo Find X10"),
    ("Oppo Find X10 వచ్చిందా", "deep", "Oppo Find X10"),
    ("iPhone 17 Pro price", "quick", "iPhone 17 Pro"),
    ("Samsung Galaxy S26 Ultra leaks", "deep", "Samsung Galaxy S26 Ultra"),
    ("Activa 7 కొత్త model ఎప్పుడు వస్తుంది", "deep", "Activa 7"),
    ("RTX 5070 Ti laptop", "quick", "RTX 5070 Ti"),
    ("Royal Enfield Bullet 350 on road price", "quick", "Royal Enfield Bullet 350"),
    ("search the official website", "quick", ""),
    ("ఈ సంవత్సరం దీపావళి ఎప్పుడు?", "quick", ""),
    ("deep గా వెతుకు", "deep", ""),
    ("నాకు 5 కిలోల చికెన్ కావాలి", None, ""),
    ("5kg chicken kavali", None, ""),
    ("salary 800 estha", None, ""),
    ("10 members kavali repu 11 am", None, ""),
    ("2bhk flat rent", None, ""),
    ("washing machine under 20000", None, ""),
    ("Room 2 cleaning", None, ""),
])
def test_lookup_kind_and_model_phrase_any_category(text, kind, phrase):
    assert live_lookup.lookup_kind(text) == kind
    assert live_lookup.model_phrase(text) == phrase


def test_new_phone_gets_live_evidence_labelled_sources_and_no_fake_verdict():
    research = FakeResearch(LAUNCH)
    service, models = make(
        reply="Oppo Find X10 India లో October 22న launch అయింది [S1][S2]. Ultra తర్వాత రావచ్చని leak [S3].",
        research=research,
    )
    decision = service.decide("Oppo Find X10 గురించి చెప్పండి", locale="te")
    assert research.queries == ["Oppo Find X10"]
    assert "LIVE WEB EVIDENCE" in models.prompts[0]
    assert "(official) OPPO Find X10" in models.prompts[0]
    assert "Never call a product, model, event or claim fake" in models.prompts[0]
    labels = {s["url"]: s["label"] for s in decision["grounding"]["sources"]}
    assert labels["https://www.oppo.com/in/smartphones/find-x10/"] == "official"
    assert labels["https://www.91mobiles.com/x10"] == "news"
    assert labels["https://leaks.example.com/x10u"] == "rumor"
    # Owner 2026-11-19: no [S#] markers and no repeated links list in the reply (the pages are on the cards).
    assert "ఆధారాలు (Sources)" not in decision["reply"]
    assert "[S" not in decision["reply"]


def test_official_website_follow_up_takes_the_model_from_the_earlier_turn():
    research = FakeResearch(LAUNCH)
    service, _ = make(reply="Official page లో ఉంది [S2].", research=research)
    service.decide("Oppo official website లో వెతకండి", locale="te",
                   history=[{"role": "user", "text": "Oppo Find X10 గురించి చెప్పండి"},
                            {"role": "assistant", "text": "..."}])
    assert research.queries == ["Oppo Find X10 official"]


def test_is_it_released_runs_several_angles():
    live = FakeResearch(LAUNCH)
    deep = OASATDeepResearchService(live)
    service, models = make(reply="Launched [S1].", research=live, deep=deep)
    decision = service.decide("is Oppo Find X10 released")
    assert live.queries[:4] == ["Oppo Find X10", "Oppo Find X10 launch date price India",
                                "Oppo Find X10 leak rumor", "Oppo Find X10 official"]
    assert decision["grounding"]["mode"] == "deep"
    assert "DEEP LIVE WEB EVIDENCE" in models.prompts[0]


@pytest.mark.parametrize("reply, locale", [
    ("ఈ ఫోన్ ఫేక్ అయి ఉండొచ్చు. ఇంకా విడుదల కాలేదు. వేరే model చూడండి.", "te"),
    ("There is no such phone. It has not been released. Want another model?", "en"),
    ("I checked the official website and there is nothing about it.", "en"),
])
def test_without_evidence_a_fake_verdict_or_search_claim_never_reaches_the_user(reply, locale):
    service, _ = make(reply=reply, research=FakeResearch([]))
    decision = service.decide("Oppo Find X10 గురించి చెప్పండి", locale=locale)
    text = decision["reply"]
    for banned in ("ఫేక్", "విడుదల కాలేదు", "no such phone", "not been released", "I checked"):
        assert banned not in text
    assert decision["honesty"]
    assert decision["grounding"]["verified"] is False


def test_with_real_evidence_the_model_may_report_what_the_evidence_says():
    evidence = [{"title": "Fake Find X10 units seized", "url": "https://news.example.com/fake",
                 "snippet": "Police report counterfeit units.", "domain": "news.example.com"}]
    service, _ = make(reply="Reports say fake units were seized [S1].", research=FakeResearch(evidence))
    decision = service.decide("Oppo Find X10 fake units news")
    assert "fake units were seized" in decision["reply"]
    assert "honesty" not in decision


def test_local_commerce_and_shown_options_stay_without_lookup():
    research = FakeResearch(LAUNCH)
    service, _ = make(reply="Which cut?", research=research)
    service.decide("నాకు 5 కిలోల చికెన్ కావాలి")
    service.decide("which is cheapest?\n\nOptions already shown to the user: Oppo Find X10 at Shop A")
    assert research.queries == []


def test_attachment_facts_can_name_the_model():
    research = FakeResearch(LAUNCH)
    service, _ = make(reply="ok [S1]", research=research)
    service.decide("ఇది నిజమేనా?\n\nThe customer shared attachment: photo. Attachment facts: box reads OPPO Find X10")
    assert research.queries and "Find X10" in research.queries[0]


def test_unconfirmed_or_corrected_answers_become_knowledge_gaps_in_demand_intelligence(monkeypatch, tmp_path):
    import dataclasses

    from fastapi.testclient import TestClient
    from server import app, container

    from app.api.routes.platform import platform
    from app.services import demand_insights, rate_limit

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings,
                                                                   database_path=str(tmp_path / "kg.db")))
    monkeypatch.setattr(container, "platform", None, raising=False)

    class Brain:
        def decide(self, message, **kwargs):
            unconfirmed = "X10" in message
            return {"reply": "I could not confirm it yet.", "domain": "GENERAL", "transactional": False,
                    "action": "answer", "confidence": 0.8, "entities": {},
                    **({"grounding": {"required": True, "verified": False, "query": "Oppo Find X10", "mode": "quick",
                                      "sources": []}, "honesty": ["unbacked_nonexistence"]} if unconfirmed else {})}

    monkeypatch.setattr(container, "universal_ai_assistant_service", Brain())
    client = TestClient(app)
    first = client.post("/api/in-app/assistant", json={"message": "Oppo Find X10 గురించి చెప్పండి", "locale": "te"})
    assert first.status_code == 200 and first.json()["honesty"] == ["unbacked_nonexistence"]
    client.post("/api/in-app/assistant", json={
        "message": "అది తప్పు, రిలీజ్ అయింది", "locale": "te",
        "history": [{"role": "user", "text": "Oppo Find X10 గురించి చెప్పండి"}]})
    client.post("/api/in-app/assistant", json={"message": "hello", "locale": "en"})
    gaps = demand_insights.insights(platform(container).repo, days=1)["knowledge_gaps"]
    assert gaps == [{"subject": "Oppo Find X10", "count": 2,
                     "reasons": {"live_check_failed": 1, "guard_unbacked_nonexistence": 1, "user_correction": 1}}]
    events = platform(container).repo.events(event="knowledge_gap")
    assert all("message" not in e["detail"] and not e.get("user_ref") for e in events), "no text, no identity"


class SeqModels:
    """Answers in order; records every prompt."""

    def __init__(self, replies, entities=None):
        self.replies, self.entities, self.prompts = list(replies), entities or {}, []
        self.action = "answer"

    def generate_content(self, *, model, contents, config):
        self.prompts.append(contents)
        reply = self.replies.pop(0) if self.replies else "ok"
        if getattr(config, "response_mime_type", None) != "application/json":
            return SimpleNamespace(text=reply)
        return SimpleNamespace(text=json.dumps({
            "reply": reply, "domain": "PRODUCT", "transactional": False, "action": self.action,
            "confidence": 0.9, "entities": self.entities}))


def test_telugu_script_voice_model_name_is_looked_up_from_the_entities_and_answered_again():
    """Owner test 2026-10-29: the voice turn transcribed the phone name in Telugu
    letters, so no lookup ran and the first answer said the model does not exist."""
    research = FakeResearch(LAUNCH)
    models = SeqModels(["ఆ మోడల్ లేదు.", "OPPO Find X10 అక్టోబర్ 22న launch అయింది [S1]."],
                       entities={"brand": "Oppo", "model": "Find X10", "subject": "Oppo Find X10 phone"})
    service = UniversalAIAssistantService(delegate=None, api_key="test", model="m",
                                          client=SimpleNamespace(models=models), research_service=research, clock=clock)
    decision = service.decide("ఒప్పో ఫైండ్ ఎక్స్ 10 గురించి చెప్పండి", locale="te")
    assert research.queries and "Find X10" in research.queries[0]
    assert len(models.prompts) == 2 and "LIVE WEB EVIDENCE" in models.prompts[1]
    assert "launch అయింది" in decision["reply"] and "మోడల్ లేదు" not in decision["reply"]
    assert decision["grounding"]["verified"] is True
    assert "standard Latin spelling" in models.prompts[0]


def test_advice_answers_get_the_evidence_and_the_honesty_rule():
    research = FakeResearch(LAUNCH)
    models = SeqModels(["first", "Should you buy it? It launched on 22 October [S1].\nADVICE_META: null"])
    models.action = "advise"  # the routing AI chose advice (owner 2026-12-11: never the advice words)
    service = UniversalAIAssistantService(delegate=None, api_key="test", model="m",
                                          client=SimpleNamespace(models=models), research_service=research, clock=clock)
    decision = service.decide("is it worth buying the Oppo Reno 15 now?", locale="en")
    advice_prompt = models.prompts[-1]
    assert "LIVE WEB EVIDENCE" in advice_prompt and "never call a product, model or event fake" in advice_prompt
    assert decision["mode"] == "advice"


def test_telugu_non_existence_phrases_are_guarded():
    text, reasons = live_lookup.guard_reply("ఆ మోడల్ లేదు. ఇది ఇంకా మార్కెట్‌లోకి రాలేదు. వేరేది చూడండి.",
                                            verified=False, telugu=True)
    assert "మోడల్ లేదు" not in text and "రాలేదు" not in text and reasons == ["unbacked_nonexistence"]


def test_sources_footer_lists_only_the_sources_the_reply_cites():
    sources = [
        {"label": "official", "url": "https://www.example-brand.com/find-x10", "title": "A"},
        {"label": "news", "url": "https://news.example.org/leak", "title": "B", "published_at": "2026-10-20"},
        {"label": "web", "url": "https://unrelated.example.net/page", "title": "C"},
    ]
    footer = live_lookup.sources_footer(sources, "en", False, cited=live_lookup.cited_source_ids("Launched [S1]."))
    assert "example-brand.com" in footer
    assert "news.example.org" not in footer
    assert "unrelated.example.net" not in footer


def test_sources_footer_is_empty_when_the_reply_cites_nothing():
    sources = [{"label": "official", "url": "https://www.example-brand.com/x", "title": "A"}]
    assert live_lookup.sources_footer(sources, "en", False, cited=live_lookup.cited_source_ids("No cite here")) == ""


def test_sources_footer_without_cited_keeps_the_old_listing():
    sources = [{"label": "web", "url": "https://www.example.com/a", "title": "A"}]
    assert "example.com" in live_lookup.sources_footer(sources, "en", False)


def test_strip_source_markers_removes_internal_numbers():
    out = live_lookup.strip_source_markers("ధర ₹27,999 వరకు ఉంది [S1][S2][S4]. కొన్ని పేజీల్లో EMI [S2].")
    assert "[S" not in out
    assert out == "ధర ₹27,999 వరకు ఉంది. కొన్ని పేజీల్లో EMI."
