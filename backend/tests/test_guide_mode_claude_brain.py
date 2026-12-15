"""Owner 2026-11-10: ASKODOX must answer like Claude does in chat -- a
screenshot or a "how do I register / fill this" question gets a step-by-step
guide, never a seller search; Claude (when ANTHROPIC_API_KEY is set) is the
primary brain with Gemini / OpenAI as fallbacks. Universal: the cases span
government portals, app settings, banking, education and plain commerce."""
import json
from types import SimpleNamespace

import pytest

from app.services import universal_ai_assistant_service as svc


@pytest.fixture(autouse=True)
def _old_auto_strong_model(monkeypatch):
    """These tests cover the old automatic Sonnet choice (ASKODOX_AUTO_STRONG_MODEL=yes); the Haiku-only default
    (owner 2026-12-02) is covered in test_haiku_first.py."""
    monkeypatch.setenv("ASKODOX_AUTO_STRONG_MODEL", "yes")


# The exact text installed APKs send in place of words for a wordless attachment.
APP_ATTACHMENT_ASK = (
    "The customer sent this attachment without a question. Say what it is and help with the likely need "
    "(where to get it nearby or online, a service for it, or what the document means)."
)


def _decision(**over):
    base = {"reply": "Sure.", "domain": "SERVICE", "transactional": True, "action": "find_local",
            "confidence": 0.8, "entities": {"subject": "registration"},
            "state": {"goal": "", "facts": {}, "flexible": [], "unknown_critical": []},
            "search_ready": True, "search_subject": "registration", "next_question": None}
    base.update(over)
    return base


class _Gemini:
    def __init__(self, decision=None, text="GEMINI GUIDE"):
        self.prompts = []
        self.decision = decision or _decision()
        self.text = text

    def generate_content(self, *, model, contents, config):
        self.prompts.append(contents)
        if getattr(config, "response_mime_type", None) == "application/json":
            return SimpleNamespace(text=json.dumps(self.decision))
        return SimpleNamespace(text=self.text)


class _Resp:
    def __init__(self, payload, status=200):
        self.payload, self.status_code = payload, status

    def raise_for_status(self):
        if self.status_code >= 400:
            raise RuntimeError(f"HTTP {self.status_code}")

    def json(self):
        return self.payload


class _Http:
    """Fake Anthropic Messages API: JSON for routing calls, text for full answers."""

    def __init__(self, decision=None, answer="CLAUDE GUIDE", fail=False, steps=False):
        self.calls = []
        self.decision = decision or _decision()
        self.answer = answer
        self.fail = fail
        # The planner AI's own choice (owner 2026-12-11: never a word list) -- these tests say what it decided.
        self.plan = {"search": False, "query": "", "level": "simple", "steps": steps}

    def post(self, url, *, headers=None, json=None, timeout=None):
        prompt_text = svc.UniversalAIAssistantService.content_text((json or {}).get("messages", [{}])[0].get("content", ""))
        if "You plan ONE turn of ASKODOX" in prompt_text:
            # The planner (search? query? how hard?) is checked in its own tests; these count the answer calls.
            self.plans = getattr(self, "plans", 0) + 1
            if self.fail:
                return _Resp({}, 529)
            return _Resp({"content": [{"type": "text", "text": __import__("json").dumps(self.plan)}]})
        self.calls.append({"url": url, "model": (json or {}).get("model"), "prompt": prompt_text,
                           "max_tokens": (json or {}).get("max_tokens")})
        if self.fail:
            return _Resp({}, 529)
        prompt = self.calls[-1]["prompt"]
        text = __import__("json").dumps(self.decision) if "Return ONLY the JSON object" in prompt else self.answer
        return _Resp({"content": [{"type": "text", "text": text}]})


def _brain(*, claude=False, decision=None, http_fail=False, steps=False):
    gemini = _Gemini(decision)
    http = _Http(decision, fail=http_fail, steps=steps)
    brain = svc.UniversalAIAssistantService(
        None, api_key="g", model="m", client=SimpleNamespace(models=gemini), http_client=http,
        anthropic_api_key="sk-ant" if claude else "", anthropic_model="claude-haiku-5-5",
        anthropic_reasoning_model="claude-sonnet-5-5")
    return brain, gemini, http


STEPS = _decision(transactional=False, action="explain_steps", domain="GENERAL", search_ready=False,
                 search_subject=None)  # the routing AI chose how-to steps (no Claude: no planner)


def _answer_calls(http):
    """The answer-writing calls (the routing call beside a guide only gives its FIELDS, design 2026-12-11 §3.2)."""
    return [c for c in http.calls if "Return ONLY the JSON object" not in c["prompt"]]


SCREENSHOT = (APP_ATTACHMENT_ASK + "\nAttachment facts: Shows: Udyam update form\nType: SCREEN\n"
              "Visible text: Update UDYAM Detail Along with Investment & Turnover for FY 2023-24; "
              "Do you have GSTIN? Yes No Exempted")


def test_wordless_screenshot_is_a_guide_not_a_shop_search():
    brain, gemini, _ = _brain(decision=STEPS)
    out = brain.decide(SCREENSHOT, locale="te")
    assert out["transactional"] is False
    assert out["action"] == "explain_steps"
    assert out["mode"] == "advice"  # installed APKs: reply only, no cards
    assert out["search_ready"] is False
    assert "షాపులు" not in out["reply"]
    assert out["reply"] == "GEMINI GUIDE"
    guide_prompt = gemini.prompts[-1]
    assert "Do you have GSTIN? Yes No Exempted" in guide_prompt  # it reads the screen
    assert "NOT a request for shops or sellers" in guide_prompt


def test_app_instruction_is_never_the_users_words():
    assert svc.UniversalAIAssistantService.own_words(SCREENSHOT) == ""
    assert svc.UniversalAIAssistantService.own_words("ela fill cheyali?\nAttachment facts: Type: SCREEN") == \
        "ela fill cheyali?"


@pytest.mark.parametrize("message", [
    "Udyam registration ela cheyali?",                      # government portal (production case)
    "ఉదయం రిజిస్ట్రేషన్ ఎలా చేయాలి",                           # Telugu
    "how to apply for a PAN card online",                     # identity document
    "how do I link Aadhaar to my bank account",               # banking
    "what should I fill in the GST registration form",        # tax form
    "steps to reset my phone's network settings",             # device settings
    "scholarship application process for B.Tech",             # education
    "पासपोर्ट के लिए कैसे अप्लाई करें",                         # Hindi
])
def test_know_how_questions_get_steps_across_domains(message):
    brain, _, _ = _brain(decision=STEPS)
    out = brain.decide(message, locale="en")
    assert out["transactional"] is False, message
    assert out["action"] == "explain_steps", message
    assert out["search_subject"] is None


def test_model_saying_explain_steps_is_respected():
    brain, _, _ = _brain(decision=_decision(transactional=False, action="explain_steps", domain="GENERAL"))
    out = brain.decide("my Razorpay KYC page asks for a utility bill, which one?", locale="en")
    assert out["action"] == "explain_steps"


@pytest.mark.parametrize("message", [
    "where can I buy a 1.5 ton AC",                 # commerce stays commerce
    "show me CA offices near me for GST filing",    # asked for a person / shop
    "need a plumber nearby today",
])
def test_buying_and_finding_people_still_search(message):
    brain, _, _ = _brain(decision=_decision(transactional=True, action="find_local", domain="SERVICE"))
    out = brain.decide(message, locale="en")
    assert out["action"] != "explain_steps", message
    assert out["transactional"] is True, message


def test_claude_is_primary_when_key_is_set():
    brain, gemini, http = _brain(claude=True, steps=True)
    out = brain.decide("Udyam registration ela cheyali?", locale="te")
    assert out["reply"] == "CLAUDE GUIDE"
    assert gemini.prompts == []  # Gemini never needed
    # A plain how-to: ONE answer call, the reasoning model writes the guide (owner 2026-11-10: quality compulsory,
    # and faster); the routing call beside it only gives its fields.
    assert [c["model"] for c in _answer_calls(http)] == ["claude-sonnet-5-5"]
    assert all(c["url"] == "https://api.anthropic.com/v1/messages" for c in http.calls)


def test_gemini_answers_when_claude_fails(monkeypatch):
    monkeypatch.setattr(svc.time, "sleep", lambda _s: None)  # busy retries without the real waits
    brain, gemini, http = _brain(claude=True, http_fail=True, decision=STEPS)
    out = brain.decide("Udyam registration ela cheyali?", locale="te")
    assert out["reply"] == "GEMINI GUIDE"
    assert gemini.prompts  # fell back
    assert http.calls  # Claude was tried first


def test_without_anthropic_key_nothing_calls_anthropic():
    brain, _, http = _brain(claude=False)
    brain.decide("where can I buy a laptop", locale="en")
    assert not any("anthropic" in c["url"] for c in http.calls)


def test_prompt_rule_is_universal():
    rule = svc.GUIDE_ANSWER_RULES
    for must in ("NOT a request for shops or sellers", "numbered steps", "official site", "Never invent what a screenshot"):
        assert must in rule, must


def test_model_explain_steps_wins_over_a_shop_mentioned_as_context():
    # Production probe 2026-11-10: "ఇప్పటికే చికెన్ షాప్ కి ఉదయం ఉంది" blocked the guide answer.
    brain, _, _ = _brain(decision=_decision(transactional=False, action="explain_steps", domain="GENERAL"))
    out = brain.decide("ఇప్పటికే చికెన్ షాప్ కి ఉదయం ఉంది, కొత్త GST బిజినెస్ add చేయాలి", locale="te")
    assert out["mode"] == "advice" and out["action"] == "explain_steps"


def test_claude_failure_logs_anthropics_reason_without_the_key(caplog):
    class _Bad(_Http):
        def post(self, url, *, headers=None, json=None, timeout=None):
            import httpx
            request = httpx.Request("POST", url)
            response = httpx.Response(400, request=request, json={"type": "error", "error": {
                "type": "invalid_request_error", "message": "Your credit balance is too low"}})
            return response
    brain, _, _ = _brain(claude=True)
    brain.http = _Bad()
    with caplog.at_level("WARNING"):
        assert brain._call_claude("hi") == ""
    line = " ".join(r.getMessage() for r in caplog.records)
    assert "status=400" in line and "invalid_request_error" in line and "credit balance" in line
    assert "sk-ant" not in line


def test_claude_request_never_sends_temperature():
    """Production 2026-11-10: Anthropic answered 400 "temperature is deprecated for this
    model" to every call, so Claude never answered and Gemini did. Never send it."""
    brain, _, http = _brain(claude=True)
    seen = []

    class _Spy(_Http):
        def post(self, url, *, headers=None, json=None, timeout=None):
            seen.append(dict(json or {}))
            return super().post(url, headers=headers, json=json, timeout=timeout)

    brain.http = _Spy()
    brain.decide("Udyam registration ela cheyali?", locale="te")
    assert seen, "Claude was never called"
    assert all("temperature" not in body for body in seen)


def test_decision_json_has_room_so_claude_is_not_cut_off():
    """Production 2026-11-10: "claude JSON unreadable" -- a routing JSON cut at max_tokens
    cannot be parsed, so the call fell back to Gemini. The routing budget is larger now."""
    brain, _, http = _brain(claude=True)
    brain.decide("where can I buy a 1.5 ton AC", locale="en")
    routing = [c for c in http.calls if "Return ONLY the JSON object" in c["prompt"]]
    assert routing, "no routing call recorded"
    assert all(c["max_tokens"] >= 4096 for c in routing)


def test_guide_answer_is_short_so_it_comes_back_fast():
    """Owner 2026-11-10: Udyam guide answers took ~28 s. The guide asks for a short answer."""
    assert "900 characters" in svc.GUIDE_ANSWER_RULES
    assert "at most 5 steps" in svc.GUIDE_ANSWER_RULES


def test_advice_keeps_the_reasoning_model():
    brain, _, http = _brain(claude=True, decision=_decision(transactional=False, action="advise", domain="GENERAL"))
    brain.decide("should I take a home loan or keep renting, I earn 80k", locale="en")
    models = [c["model"] for c in http.calls]
    assert "claude-sonnet-5-5" in models


@pytest.mark.parametrize("message", [
    "Udyam registration ela cheyali?",
    "how do I link Aadhaar to my bank account",
    SCREENSHOT,
])
def test_clear_how_to_is_written_by_the_guide_writer(message):
    """Speed without losing quality: the planner said steps, so the guide writer answers at once; the routing call
    beside it is read only for its fields (make / length / cards / refusal), its reply is never used."""
    brain, _, http = _brain(claude=True, steps=True)
    out = brain.decide(message, locale="te")
    assert out["action"] == "explain_steps" and out["mode"] == "advice"
    assert out["reply"] == "CLAUDE GUIDE"
    assert [c["model"] for c in _answer_calls(http)] == ["claude-sonnet-5-5"]


def test_a_guide_keeps_the_routing_ais_fields():
    fields = _decision(make="pdf", asked_length="3", suggestions=["PDF?"])
    brain, _, http = _brain(claude=True, steps=True, decision=fields)
    out = brain.decide("how to apply for a PAN card online", locale="en")
    assert out["reply"] == "CLAUDE GUIDE" and out["action"] == "explain_steps"
    assert out["make"] == "pdf" and out["asked_length"] == "3" and out["transactional"] is False


def test_how_to_words_without_the_planners_steps_are_routed():
    """Owner 2026-12-11: 'ela cheyali' in the words never forces a guide; the AI's routing answer stands."""
    brain, _, http = _brain(claude=True, steps=False)
    out = brain.decide("Udyam registration ela cheyali?", locale="te")
    assert out["action"] == "find_local" and out["reply"] == "Sure."


def test_buying_still_goes_through_routing():
    brain, _, http = _brain(claude=True, decision=_decision(transactional=True, action="find_local"))
    out = brain.decide("where can I buy a 1.5 ton AC", locale="en")
    assert out["transactional"] is True
    assert any("Return ONLY the JSON object" in c["prompt"] for c in http.calls)


def test_fast_guide_falls_back_to_routing_when_no_answer():
    """Claude and Gemini both silent on the guide: the normal routed path still answers."""
    brain, gemini, http = _brain(claude=False)
    gemini.text = ""
    out = brain.decide("Udyam registration ela cheyali?", locale="te")
    assert out is not None and out["reply"]


TELUGU_UDYAM_WITH_SHOP = ("నాకు ఉదయం సర్టిఫికేట్ రిజిస్ట్రేషన్ ఎలా చేయాలి? ఇప్పటికే చికెన్ షాప్ కి ఉదయం ఉంది, "
                          "కొత్త GST బిజినెస్ add చేయాలి")


@pytest.mark.parametrize("message", [
    TELUGU_UDYAM_WITH_SHOP,                                   # production probe 2026-11-10 (27.5 s)
    "how do I add GST to my shop's Udyam certificate",
    "how to open a store on Meesho as a seller",
    "दुकान का GST रजिस्ट्रेशन कैसे करें",
])
def test_a_shop_named_as_context_is_still_a_how_to(message):
    brain, _, http = _brain(claude=True, steps=True)
    out = brain.decide(message, locale="te")
    assert out["action"] == "explain_steps", message
    assert [c["model"] for c in _answer_calls(http)] == ["claude-sonnet-5-5"], message  # one answer call


@pytest.mark.parametrize("message", [
    "how do I find a chicken shop near me",
    "show me AC shops nearby",
    "దగ్గరలో చికెన్ షాప్ ఎలా వెతకాలి",
])
def test_a_find_or_buy_action_is_never_a_guide(message):
    assert svc.UniversalAIAssistantService.wants_guide(message) is False, message


def test_timing_line_reaches_the_deploy_log(capsys):
    brain, _, _ = _brain(claude=True, steps=True)
    brain.decide("Udyam registration ela cheyali?", locale="te")
    line = capsys.readouterr().out
    assert "ASKODOX BRAIN TIMING: path=guide_fast" in line and "answer_ms=" in line


def test_busy_provider_is_asked_again_before_giving_up(monkeypatch):
    """Chat-quality run 2026-11-29: 458 of 1500 answers came back EMPTY because a 429 (rate limit) was never retried.
    A busy provider (429 / 503 / 529) gets a short wait and another try, so a spike does not become an empty reply."""
    monkeypatch.setattr(svc.time, "sleep", lambda _s: None)
    brain, _, _ = _brain(claude=True)
    answers = [429, 529, 200]
    seen = []

    class _Busy(_Http):
        def post(self, url, *, headers=None, json=None, timeout=None):
            code = answers.pop(0) if answers else 200
            seen.append(code)
            if code != 200:
                return _Resp({"error": {"type": "rate_limit_error", "message": "slow down"}}, status=code)
            return _Resp({"content": [{"type": "text", "text": "HELLO AGAIN"}], "stop_reason": "end_turn"})

    brain.http = _Busy()
    assert brain._call_claude("hi") == "HELLO AGAIN"
    assert seen == [429, 529, 200]


def test_busy_wait_follows_retry_after_but_is_capped():
    assert svc.UniversalAIAssistantService._busy_wait(SimpleNamespace(headers={"retry-after": "2"}), 0) == 2.0
    assert svc.UniversalAIAssistantService._busy_wait(SimpleNamespace(headers={"retry-after": "60"}), 0) == 6.0
    assert svc.UniversalAIAssistantService._busy_wait(SimpleNamespace(headers={}), 1) == 3.0


def test_reply_script_follows_the_script_the_person_typed():
    """Chat-quality run 2026-11-29: 57 of 59 Tenglish questions got Telugu-script answers because the language rule said
    'native script'. English-letter Telugu / Hindi gets an English-letter reply; real Telugu script keeps native script."""
    rule = svc._reply_language_rule
    assert "ENGLISH LETTERS" in rule("te", "shop link ante enti, ela share cheyali?")
    assert "ENGLISH LETTERS" in rule("hi", "mera paisa kab milega, kya karna hai")
    assert "native script" in rule("te", "షాప్ లింక్ అంటే ఏమిటి?")
    # the detector's word table cannot know every sentence: the rule itself tells the model to follow the letters typed
    assert "English letters" in rule("te", "money screen lo pages ni maarchocha, daachocha?")
    assert "native script" in rule("te", "ok")
    assert "ENGLISH LETTERS" not in rule("en", "how do I share my shop link")


def test_romanised_indian_language_gets_the_reasoning_model():
    from app.services.universal_ai_assistant_service import _needs_strong_model
    # Tenglish / Hinglish (even when the word table misses it, the Indian-language app locale decides)
    assert _needs_strong_model("money screen lo pages ni maarchocha, daachocha?", "te")
    assert _needs_strong_model("konu / ammu switch em chestundi?", "te")
    assert _needs_strong_model("mera paisa kahan jata hai", "hi")
    assert _needs_strong_model("anything here", "en", ("romanized_reply",))
    # plain English, native script, bare ok, short lines and English-locale users stay on the fast model
    assert not _needs_strong_model("how do I share my shop link with customers", "te")
    assert _needs_strong_model("shop link ela share cheyali", "en")
    assert not _needs_strong_model("ఈ షాప్ లింక్ ఎలా షేర్ చేయాలి", "te")
    assert not _needs_strong_model("ok", "te")
    assert not _needs_strong_model("hi there", "te")


@pytest.mark.parametrize("code,name", [("te", "Telugu"), ("hi", "Hindi"), ("ta", "Tamil")])
def test_a_photo_sent_without_words_is_answered_in_the_persons_language(code, name):
    """Phone test 2026-12-16: an oil packet photo on a Telugu phone was answered in English -- the app's own English
    instruction and the English label were read as the person's words."""
    service = svc.UniversalAIAssistantService
    wordless = ("The customer sent this attachment without a question. Explain what it is.\n"
                "Attachment facts: FIRST KLASS refined palm oil, 1 L, MRP Rs 175")
    assert service.own_words(wordless) == ""
    rule = svc._reply_language_rule(code, service.own_words(wordless))
    assert name in rule and "native script" in rule and "typed NO words" in rule
    assert "typed NO words" not in svc._reply_language_rule("en", "")
    # their own words still decide: English letters -> English letters, native script -> native script
    asked = svc._reply_language_rule("te", service.own_words("ఇది ఏమిటి? ధర ఎంత?\nAttachment facts: MRP Rs 175"))
    assert "even when a photo label" in asked and "typed NO words" not in asked
