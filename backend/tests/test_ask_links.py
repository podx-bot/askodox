"""AI ask links: the sender's facts only, ready replies, owner told, no links / secrets, public page + voice."""
from fastapi.testclient import TestClient

from app.services.ask_links import ASK_OWNER_TAG, AskLinkError, AskLinks


def _links(tmp_path, answer=None):
    told = []
    links = AskLinks(str(tmp_path / "a.db"), answer=answer,
                     notify=lambda user, title, body, route, key: told.append((user, title, route)))
    return links, told


def test_ready_reply_reaches_owner_without_ai(tmp_path):
    calls = []
    links, told = _links(tmp_path, answer=lambda p: calls.append(p) or "x")
    link = links.create("app-phone-9876543210", owner_label="Ram Bike Service", to_name="Ravi",
                        ask="Servicing tomorrow 10 am. Will you come?", choices=["అవును", "టైం మార్చాలి", "వద్దు"])
    out = links.say(link["token"], "అవును")
    assert "Ram Bike Service" in out["reply"] and not calls
    assert told and told[0][0] == "app-phone-9876543210" and told[0][2] == f"/ask-links?open={link['token']}"
    assert [t["who"] for t in links.view(link["token"])["turns"]] == ["person", "ai"]


def test_ai_answers_from_facts_and_hands_unknowns_to_owner(tmp_path):
    seen = []

    def answer(prompt):
        seen.append(prompt)
        return "ఆ విషయం అడిగి చెబుతాను. " + ASK_OWNER_TAG if "discount" in prompt else "ఉదయం 10 కి రండి."

    links, told = _links(tmp_path, answer=answer)
    link = links.create("u1", owner_label="Shop", ask="Order of 5 kg confirm?", facts="Delivery 8 am. Total Rs 1100.")
    first = links.say(link["token"], "time enti?")
    assert first == {"reply": "ఉదయం 10 కి రండి.", "needs_owner": False}
    assert "Delivery 8 am" in seen[0] and "ONLY facts" in seen[0]
    second = links.say(link["token"], "discount istara?")
    assert second["needs_owner"] and ASK_OWNER_TAG not in second["reply"]
    mine = links.owner_say("u1", link["token"], "5% ఇస్తాను")
    assert mine["turns"][-1] == {**mine["turns"][-1], "who": "owner", "text": "5% ఇస్తాను"}
    assert links.view(link["token"])["turns"][-1]["who"] == "owner"


def test_no_ai_or_no_credits_still_tells_owner(tmp_path):
    links, told = _links(tmp_path, answer=lambda p: "never")
    link = links.create("u1", owner_label="Shop", ask="Fees due on 5th. Ok?", lang="en")
    out = links.say(link["token"], "can I pay on 10th?", charge=lambda owner: False)
    assert out["needs_owner"] and "Shop" in out["reply"] and told


def test_refuses_links_secrets_and_closed(tmp_path):
    links, _ = _links(tmp_path)
    for bad in ({"ask": "pay at www.bad-site.xyz"}, {"ask": "send OTP please"}, {"ask": "ok", "choices": ["https://x.in"]}):
        try:
            links.create("u1", owner_label="S", **{"ask": "x", **bad})
            raise AssertionError(bad)
        except AskLinkError as error:
            assert error.code in ("no_links", "no_secrets", "ask_needed")
    link = links.create("u1", owner_label="S", ask="Coming today?")
    links.close("u1", link["token"])
    try:
        links.say(link["token"], "yes")
        raise AssertionError("closed")
    except AskLinkError as error:
        assert error.code == "closed"
    try:
        links.close("u2", link["token"])
        raise AssertionError("other owner")
    except AskLinkError as error:
        assert error.status == 404
    assert links.view("not-a-token") is None
    assert links.forget("u1") == 1 and links.view(link["token"]) is None


def test_routes_and_page(tmp_path, monkeypatch):
    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "r.db"))
    from app.api.app_factory import create_app
    from app.services.session_tokens import issue_token

    app = create_app()
    client = TestClient(app)
    assert client.get("/api/me/ask-links").status_code == 401
    token = issue_token("app-phone-9876543210", app.state.container.settings.session_token_secret)
    head = {"Authorization": f"Bearer {token}"}
    made = client.post("/api/me/ask-links", headers=head, json={"owner_label": "Ram", "to_name": "Ravi",
                       "ask": "Bike servicing tomorrow 10 am?", "choices": ["Yes", "No"], "lang": "en"})
    assert made.status_code == 200, made.text
    link = made.json()["link"]
    page = client.get(link["path"])
    assert page.status_code == 200 and "Bike servicing tomorrow" in page.text and "script-src 'self'" in \
        page.headers["content-security-policy"]
    assert client.get("/c/static/ask.js").status_code == 200
    sent = client.post(f"{link['path']}/say", data={"text": "Yes"}, follow_redirects=False)
    assert sent.status_code == 303
    mine = client.get("/api/me/ask-links", headers=head).json()["links"][0]
    assert mine["new"] and [t["who"] for t in mine["turns"]] == ["person", "ai"]
    assert client.get("/c/" + "0" * 32).status_code == 404
