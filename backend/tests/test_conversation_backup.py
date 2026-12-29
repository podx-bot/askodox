"""Chat history survives reinstall: per-account backup, older copies never win, deleted with the account,
and the brain gets the user's own earlier requests (personal answers)."""
import json

from tests.test_decision_brain import _brain, _svc


def _client(monkeypatch):
    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    secret = container.settings.session_token_secret
    return TestClient(app), container, (lambda user: {"Authorization": f"Bearer {issue_token(user, secret)}"})


def _snap(cid, title, at):
    return {"id": cid, "title": title, "updatedAt": at, "status": "active", "data": {"turns": [{"text": title}]}}


def test_backup_restore_and_privacy(monkeypatch):
    client, _, auth = _client(monkeypatch)
    me, other = "app-phone-9440000701", "app-phone-9440000702"
    assert client.get("/api/me/conversations").status_code == 401
    assert client.put("/api/me/conversations/c1", headers=auth(me),
                      json={"snapshot": _snap("c1", "43 inch TV under 30k", "2026-10-20T10:00:00")}).json()["saved"]
    client.put("/api/me/conversations/c2", headers=auth(me), json={"snapshot": _snap("c2", "Chicken 1 kg", "2026-10-22T10:00:00")})
    older = client.put("/api/me/conversations/c2", headers=auth(me),
                       json={"snapshot": _snap("c2", "Chicken old", "2026-10-01T10:00:00")}).json()
    assert older == {"saved": False, "reason": "newer_copy_kept", "id": "c2"}
    assert client.put("/api/me/conversations/c3", headers=auth(me), json={"snapshot": _snap("cX", "x", "2026")}).status_code == 400
    restored = client.get("/api/me/conversations", headers=auth(me)).json()["conversations"]
    assert [c["title"] for c in restored] == ["Chicken 1 kg", "43 inch TV under 30k"], "a new phone gets it all back"
    assert client.get("/api/me/conversations", headers=auth(other)).json()["conversations"] == []
    big = _snap("c9", "big", "2026-10-23T00:00:00")
    big["data"] = {"x": "a" * 500_000}
    assert client.put("/api/me/conversations/c9", headers=auth(me), json={"snapshot": big}).status_code == 413
    assert client.delete("/api/me/conversations/c1", headers=auth(me)).json()["deleted"] == 1
    assert client.delete("/api/me?confirm=DELETE", headers=auth(other)).status_code == 200
    deleted = "app-phone-9440000703"
    client.put("/api/me/conversations/d1", headers=auth(deleted), json={"snapshot": _snap("d1", "t", "2026-10-23T00:00:00")})
    client.delete("/api/me?confirm=DELETE", headers=auth(deleted))
    from app.services import conversation_backup
    from server import container
    assert conversation_backup.list_all(container.settings.database_path, deleted) == []


def test_a_phone_asks_only_for_what_it_does_not_have(monkeypatch):
    """Full audit 2026-12-28: every start of the app brought all 50 chats again. Older apps still get them all."""
    client, _, auth = _client(monkeypatch)
    me, other = "app-phone-9440000721", "app-phone-9440000722"
    for n in range(3):
        client.put(f"/api/me/conversations/k{n}", headers=auth(me), json={"snapshot": _snap(f"k{n}", f"chat {n}", f"2026-10-2{n}T10:00:00")})
    assert client.get("/api/me/conversations?known=1").status_code == 401
    short = client.get("/api/me/conversations?known=1", headers=auth(me)).json()
    assert short == {"known": [{"id": f"k{n}", "updated_at": f"2026-10-2{n}T10:00:00"} for n in (2, 1, 0)]}
    some = client.get("/api/me/conversations?ids=k0,k2,nobody", headers=auth(me)).json()["conversations"]
    assert [c["title"] for c in some] == ["chat 2", "chat 0"]
    assert client.get("/api/me/conversations?ids=k0", headers=auth(other)).json()["conversations"] == [], "only one's own"
    assert len(client.get("/api/me/conversations", headers=auth(me)).json()["conversations"]) == 3


def test_the_brain_gets_this_users_earlier_requests(monkeypatch):
    client, container, auth = _client(monkeypatch)
    me = "app-phone-9440000711"
    client.put("/api/me/conversations/m1", headers=auth(me),
               json={"snapshot": _snap("m1", "Samsung 43 inch TV", "2026-10-21T10:00:00")})
    svc, fake = _svc(_brain("Last time you looked at a Samsung 43 inch TV.", False))
    monkeypatch.setattr(container, "universal_ai_assistant_service", svc, raising=False)
    client.post("/api/in-app/assistant", headers=auth(me), json={"message": "suggest a TV for me", "locale": "en"})
    prompt = fake.models.calls[0]
    assert "earlier requests" in prompt and "Samsung 43 inch TV" in prompt
    svc2, fake2 = _svc(_brain("ok", False))
    monkeypatch.setattr(container, "universal_ai_assistant_service", svc2, raising=False)
    client.post("/api/in-app/assistant", json={"message": "suggest a TV for me", "locale": "en"})
    assert "Samsung 43 inch TV" not in fake2.models.calls[0], "no token = nobody's history"


def test_guide_answers_from_the_screen_help(monkeypatch):
    client, container, _ = _client(monkeypatch)

    class Writer:
        prompts = []

        def write_text(self, prompt, max_tokens=1024):
            self.prompts.append(prompt)
            return "Tap Different rates by quantity, then type 0.25 and the price."

    w = Writer()
    monkeypatch.setattr(container, "universal_ai_assistant_service", w, raising=False)
    out = client.post("/api/in-app/guide/ask", json={"question": "pav kilo rate ela pettali?", "screen": "Item details",
                                                     "steps": ["Set rates by quantity."], "guides": ["Upload a video"],
                                                     "locale": "te"}).json()
    assert out["source"] == "ai" and "0.25" in out["answer"]
    assert "Item details" in w.prompts[0] and "Telugu" in w.prompts[0] and "Never invent" in w.prompts[0]
    assert "never say you are not sure about this screen" in w.prompts[0], "a page question is answered from its help"

    class Silent:
        def write_text(self, prompt, max_tokens=1024):
            return ""

    monkeypatch.setattr(container, "universal_ai_assistant_service", Silent(), raising=False)
    assert client.post("/api/in-app/guide/ask", json={"question": "?"}).json() == {"answer": "", "source": "none"}


def test_the_bar_opens_the_page_the_person_asked_for(monkeypatch):
    """Owner phone 2026-12-16: "open my bill page" on the bar only talked (Profile, three lines) and opened nothing."""
    client, container, _ = _client(monkeypatch)

    class Writer:
        said = ""
        prompts = []

        def write_text(self, prompt, max_tokens=1024):
            self.prompts.append(prompt)
            return self.said

    w = Writer()
    monkeypatch.setattr(container, "universal_ai_assistant_service", w, raising=False)
    body = {"question": "నా బిల్ పేజ్ ఓపెన్ చేయి", "screen": "My Business", "locale": "te",
            "pages": [{"key": "s.bill", "name": "Make a bill / బిల్లు చేయి"}, {"key": "s.counter", "name": "Counter bill"}]}
    w.said = "బిల్లు చేయి పేజీ తెరుస్తున్నాను.\n[page:s.bill:open]"
    out = client.post("/api/in-app/guide/ask", json=body).json()
    assert out == {"answer": "బిల్లు చేయి పేజీ తెరుస్తున్నాను.", "source": "ai", "page": {"key": "s.bill", "open": True}}
    assert "s.bill = Make a bill" in w.prompts[0] and "three lines" in w.prompts[0]
    w.said = "Counter bill is for the counter. [page:s.counter:button]"
    assert client.post("/api/in-app/guide/ask", json=body).json()["page"] == {"key": "s.counter", "open": False}
    w.said = "Opening. [page:s.unknown:open]"
    out = client.post("/api/in-app/guide/ask", json=body).json()
    assert out == {"answer": "Opening.", "source": "ai"}, "a page the app did not offer is never opened, its tag never shown"
    w.said = "Tap Add."
    client.post("/api/in-app/guide/ask", json={"question": "how?", "screen": "Items"})
    assert "PAGES THE APP CAN OPEN" not in w.prompts[-1], "older apps: as before"
    both = {**body, "pages": body["pages"] + [{"key": "b.bills", "name": "My bills"}]}
    client.post("/api/in-app/guide/ask", json=both)
    shop, own = w.prompts[-1].split("Their PERSONAL pages")
    assert "s.bill = " in shop and "b.bills = " in own and "mean the SHOP'S page" in own, "a shop person's bill page = the shop's"


def test_clearing_personalization_stops_earlier_chats_and_a_resync_does_not_bring_them_back(monkeypatch):
    """Owner task 2026-10-27: consent / turn-off / clear personalization must really stop it."""
    client, container, auth = _client(monkeypatch)
    me = "app-phone-9440000721"
    client.put("/api/me/conversations/p1", headers=auth(me),
               json={"snapshot": _snap("p1", "Honda Activa second hand", "2026-10-21T10:00:00")})
    state = client.get("/api/me/memory", headers=auth(me)).json()
    assert state["enabled"] is True and state["chosen"] is False, "on by default and the person has not chosen yet"

    def prompt_for(message):
        svc, fake = _svc(_brain("ok", False))
        monkeypatch.setattr(container, "universal_ai_assistant_service", svc, raising=False)
        client.post("/api/in-app/assistant", headers=auth(me), json={"message": message, "locale": "en"})
        return fake.models.calls[0]

    assert "Honda Activa" in prompt_for("suggest a scooter")
    assert client.delete("/api/me/memory?confirm=DELETE", headers=auth(me)).status_code == 200
    assert client.get("/api/me/memory", headers=auth(me)).json()["cleared_at"]
    assert "Honda Activa" not in prompt_for("suggest a scooter"), "cleared = earlier chats no longer personalize"
    # the phone re-sends the same, unchanged chat: still not used
    client.put("/api/me/conversations/p1", headers=auth(me),
               json={"snapshot": _snap("p1", "Honda Activa second hand", "2026-10-21T10:00:00")})
    assert "Honda Activa" not in prompt_for("suggest a scooter")
    # the history itself is still there for the person
    titles = [c["title"] for c in client.get("/api/me/conversations", headers=auth(me)).json()["conversations"]]
    assert "Honda Activa second hand" in titles
    # a NEW chat after clearing personalizes again; switching memory off stops everything
    client.put("/api/me/conversations/p2", headers=auth(me),
               json={"snapshot": _snap("p2", "Rain coat for kids", "2026-10-27T10:00:00")})
    assert "Rain coat" in prompt_for("suggest something")
    assert client.put("/api/me/memory/settings", headers=auth(me), json={"enabled": False}).json() == {"enabled": False}
    after = client.get("/api/me/memory", headers=auth(me)).json()
    assert after["chosen"] is True and after["cleared_at"], "turning off keeps the clear time"
    assert "Rain coat" not in prompt_for("suggest something")


def test_paid_and_affiliate_results_always_carry_a_label():
    """Owner 2026-12-15: a staff product card carries the flag ``affiliate``, which the app shows as the one word
    "Affiliate"; the longer text lives in the Terms (askodox.com/affiliate-disclosure). Partner campaigns and Sponsored keep their label."""
    from app.services.affiliate_catalog import result_row

    base = {"id": 7, "title": "Kettle", "platform": "amazon", "platform_name": "Amazon.in",
            "eligibility": {"routing": "affiliate", "destination_url": "https://x.example/k", "last_checked": None}}
    affiliate = result_row(base)
    assert affiliate["affiliate"] is True and affiliate["disclosure"] == ""
    finance = result_row({**base, "item_type": "financial_offer"})
    assert "commission" in finance["disclosure"] and "financial advice" in finance["disclosure"]
    organic = result_row({**base, "eligibility": {**base["eligibility"], "routing": "organic"}})
    assert organic["affiliate"] is False and organic["disclosure"] == ""
    sponsored = result_row({**base, "sponsored": True, "eligibility": {**base["eligibility"], "routing": "organic"}})
    assert sponsored["sponsored"] is True  # the app shows its Sponsored badge from this flag


def test_guide_speaks_every_language_and_keeps_the_page_line(monkeypatch):
    """Owner 2026-12-07 (eye on every page): the page guide answers in the person's own language, and the one-line
    "what is this page" is made once per page + language and kept."""
    from app.api.routes import in_app_assistant as route

    client, container, _ = _client(monkeypatch)
    route._GUIDE_PAGE_LINES.clear()

    class Writer:
        prompts = []

        def write_text(self, prompt, max_tokens=1024):
            self.prompts.append(prompt)
            return "இந்த பக்கம் பில் போட. முதலில் பொருளைத் தொடுங்கள்."

    w = Writer()
    monkeypatch.setattr(container, "universal_ai_assistant_service", w, raising=False)
    body = {"question": "page", "screen": "Make a bill", "steps": ["Tap items, then Bill."], "locale": "ta", "mode": "page"}
    first = client.post("/api/in-app/guide/ask", json=body).json()
    assert first["source"] == "ai" and "Tamil" in w.prompts[0] and "ONE short spoken sentence" in w.prompts[0]
    again = client.post("/api/in-app/guide/ask", json=body).json()
    assert again == {"answer": first["answer"], "source": "kept"} and len(w.prompts) == 1
    client.post("/api/in-app/guide/ask", json={**body, "locale": "hi"})
    assert "Hindi" in w.prompts[1], "another language = its own line"
    client.post("/api/in-app/guide/ask", json={"question": "how?", "screen": "Make a bill", "locale": "en"})
    assert "simple English" in w.prompts[2]


def test_eye_lines_reach_every_language(monkeypatch):
    """Owner 2026-12-07: "why only Telugu and English?" -- an eye line (refused action, empty box) is put into the
    person's language once and kept."""
    from app.api.routes import in_app_assistant as route

    client, container, _ = _client(monkeypatch)
    route._GUIDE_PAGE_LINES.clear()

    class Writer:
        prompts = []

        def write_text(self, prompt, max_tokens=1024):
            self.prompts.append(prompt)
            return "वह नहीं हुआ। कीमत नहीं है।"

    w = Writer()
    monkeypatch.setattr(container, "universal_ai_assistant_service", w, raising=False)
    body = {"question": "That did not go through. Price is missing.", "locale": "hi", "mode": "say"}
    out = client.post("/api/in-app/guide/ask", json=body).json()
    assert out["source"] == "ai" and "Hindi" in w.prompts[0] and "Price is missing." in w.prompts[0]
    assert client.post("/api/in-app/guide/ask", json=body).json()["source"] == "kept" and len(w.prompts) == 1
