"""Idea check (owner 2026-12-03, Founder-skill video): real local data first, AI panel, money sum, verdict, launch."""
from __future__ import annotations

import json
from types import SimpleNamespace

from app.api.routes import in_app_assistant as route
from app.services import document_file, idea_check

FACTS = {"idea": "బిర్యానీ పాయింట్", "kind": "biryani restaurant", "place": "Vuyyuru", "price": "120",
         "investment": "3 లక్షలు", "monthly_cost": "", "online": False}
RESULT = {"score": {"offer": [7, "ధర బాగుంది"], "edge": [4, "ఇప్పటికే 6 ఉన్నాయి"], "product": [8, "రుచి ముఖ్యం"]},
          "panel": {"bought": 38, "who_buys": "కాలేజీ పిల్లలు", "doubts": ["ఇంట్లో చేసుకుంటాం", "₹120 ఎక్కువ", "పార్కింగ్"]},
          "money": {"investment": "₹3,00,000", "monthly_cost": "₹60,000", "per_sale_profit": "₹35",
                    "breakeven": "రోజుకి 58 ప్లేట్లు", "payback": "10 నెలలు", "assumed": ["నెల ఖర్చు ₹60,000"]},
          "verdict": "change", "verdict_line": "డిమాండ్ ఉంది, పోటీ ఎక్కువ", "change_tip": "Family pack పెట్టండి",
          "launch": [{"day": 30, "do": "ఆదివారం stall"}, {"day": 14, "do": "WhatsApp ప్రచారం"},
                     {"day": 7, "do": "pre-order list"}, {"day": 0, "do": "launch"}]}


class _Writer:
    def __init__(self):
        self.calls = []

    def __call__(self, prompt):
        self.calls.append(prompt)
        return json.dumps(FACTS if len(self.calls) == 1 else RESULT, ensure_ascii=False)


class _Maps:
    enabled = True

    def __init__(self):
        self.asked = []

    def search_places(self, query, limit=8):
        self.asked.append(query)
        return [{"name": "Paradise", "rating": 4.2, "rating_count": 300}, {"name": "Bawarchi", "rating": 3.9}]


class _Repo:
    def events(self, event=None, since=None, until=None, limit=0):
        return [{"at": "2026-12-01T10:00:00+00:00", "detail": {"subject": "chicken biryani", "results": 2, "local": 0},
                 "location": "Vuyyuru", "category": "food"},
                {"at": "2026-12-01T11:00:00+00:00", "detail": {"subject": "tv", "results": 2, "local": 2},
                 "location": "Vuyyuru", "category": "electronics"}]


def test_wanted_words():
    for words in ("Vuyyuru lo biryani point pedadamanukuntunna", "నేను షాప్ పెట్టాలనుకుంటున్నా",
                  "I want to start a business", "is it profitable to open a tea shop", "दुकान खोलना है"):
        assert idea_check.wanted(words), words
    assert not idea_check.wanted("biryani ekkada dorukutundi")


def test_real_data_goes_into_the_analysis():
    writer, maps = _Writer(), _Maps()
    check = idea_check.run(writer, "Vuyyuru lo biryani point", "", "te", maps=maps, repo=_Repo())
    assert maps.asked == ["biryani restaurant in Vuyyuru"]
    assert check["demand"] == {"searched": 1, "missed": 1}
    assert "Paradise (4.2, 300 reviews)" in writer.calls[1] and "last 30 days: 1" in writer.calls[1]


def test_render_is_honest_and_uses_the_apps_pictures():
    check = idea_check.run(_Writer(), "biryani point", "", "te", maps=_Maps(), repo=_Repo())
    text = idea_check.render(check, "te")
    assert "%% కొంటాం: 38" in text and "%% వద్దు: 62" in text
    assert ">> రోజు 30: ఆదివారం stall -> రోజు 14" in text
    assert "[caution] **తీర్పు: మార్చి చేయండి**" in text
    assert "AI అంచనా" in text and "నిజమైన మనుషులతో" in text
    doc = document_file.clean(idea_check.pdf_doc(check, "te"))
    assert document_file.build_pdf(doc).startswith(b"%PDF")


def test_not_an_idea_means_nothing_runs():
    writer = lambda p: json.dumps({"idea": ""})  # noqa: E731
    assert idea_check.run(writer, "hello", "", "en") is None
    assert idea_check.run(None, "start a business", "", "en") is None


def test_route_replaces_the_reply_with_the_check_and_a_pdf(tmp_path):
    class _Brain:
        any_model = True

        def __init__(self):
            self.w = _Writer()

        def write_text(self, prompt, max_tokens=0):
            return self.w(prompt)

    container = SimpleNamespace(settings=SimpleNamespace(database_path=str(tmp_path / "x.db")),
                                google_maps_service=_Maps())
    request = SimpleNamespace(base_url="http://api.example.com/", headers={})
    payload = SimpleNamespace(history=[], message="")
    out = route._with_idea_check(request, container, _Brain(), {"reply": "generic", "make": "idea_check"},
                                 "Vuyyuru లో బిర్యానీ పాయింట్ పెట్టాలనుకుంటున్నా", "te", payload)
    assert out["reply"].startswith("## ఐడియా టెస్ట్") and "/api/in-app/files/pdf/" in out["reply"]
    assert out["suggestions"] == ["నిజమైన మనుషులతో టెస్ట్ ఎలా?"]
    same = route._with_idea_check(request, container, _Brain(), {"reply": "hi"}, "hello", "en", payload)
    assert same == {"reply": "hi"}
    # Owner 2026-12-11: business-start words alone never run the check; the AI's make = idea_check does.
    words = route._with_idea_check(request, container, _Brain(), {"reply": "generic"},
                                   "Vuyyuru లో బిర్యానీ పాయింట్ పెట్టాలనుకుంటున్నా", "te", payload)
    assert words == {"reply": "generic"}
