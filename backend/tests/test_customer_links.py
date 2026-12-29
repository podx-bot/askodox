"""Bill and payment links customers get: through askodox.com while it hands them on, else the server's own address."""
import pytest
from fastapi.testclient import TestClient

from app.services import customer_links

OWN = "https://own-address.example"
OURS = "<h3>This bill link is not valid · ఈ బిల్లు లింక్ సరైనది కాదు.</h3>"


@pytest.fixture(autouse=True)
def fresh(monkeypatch):
    monkeypatch.setattr(customer_links, "_open", False)
    monkeypatch.setenv("RAILWAY_ENVIRONMENT_NAME", "production")


def test_the_website_is_named_only_after_it_was_seen_to_work():
    assert customer_links.base(OWN) == OWN, "just started: not looked yet"
    assert customer_links.look(lambda url: (404, OURS)) == "askodox.com"
    assert customer_links.base(OWN) == "https://askodox.com"


@pytest.mark.parametrize("answer", [(404, "<h1>Page not found - ASKODOX</h1>"), (503, "one minute"), (0, "TimeoutError"), (200, OURS)])
def test_the_websites_own_not_found_page_or_a_website_that_is_away_brings_the_own_address_back(answer):
    customer_links.look(lambda url: (404, OURS))
    customer_links.look(lambda url: answer)
    assert customer_links.base(OWN) == OWN


@pytest.mark.parametrize("where", ["", "staging"])
def test_a_test_server_never_sends_people_to_the_live_website(monkeypatch, where):
    customer_links.look(lambda url: (404, OURS))
    monkeypatch.setenv("RAILWAY_ENVIRONMENT_NAME", where)
    assert customer_links.base(OWN) == OWN
    assert customer_links.look(lambda url: pytest.fail("no question to the live site")) == "not live"


def test_the_words_looked_for_are_the_pages_own(tmp_path, monkeypatch):
    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "links.db"))
    from app.api.app_factory import create_app

    got = TestClient(create_app()).get(customer_links.NO_SUCH_BILL)
    assert got.status_code == 404 and "bill link is not valid" in got.text


def test_the_routes_a_shop_uses_give_the_customers_address(monkeypatch):
    """The three places that make such a link ask customer_links, not the address the app happened to call."""
    import inspect

    from app.api.routes import pos, pos_frontdesk
    from app.services import pos_dues_followup

    for made in (pos._with_share, pos_frontdesk.bill_send, pos_frontdesk.dues_reminders):
        assert "customer_base(request)" in inspect.getsource(made), made.__name__
    assert "customer_links.base(" in inspect.getsource(pos_dues_followup.auto_whatsapp)
