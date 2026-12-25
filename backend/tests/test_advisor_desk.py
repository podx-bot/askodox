"""Advisor desk (owner 2026-12-24): insurance / cards by talk; the lead goes to the ONE invited seller, only after yes on the card."""
from __future__ import annotations

import base64
import sqlite3

import pytest
from cryptography.fernet import Fernet

from app.services import advisor_desk as ad
from app.services import field_crypt, listing_quality
from app.services import shopkeeper_talk as st
from tests.test_shopkeeper_talk import SHOP, Brain, say, use

OWNER, BUYER = "app-phone-9000000001", "app-phone-9000000002"
JOIN = {"name": "మనోహర్", "line": "PBPartners POSP, IP175969", "topics": ["insurance", "loan"], "offers": "కుటుంబ హెల్త్ పాలసీలు"}


@pytest.fixture
def desks(tmp_path, monkeypatch):
    monkeypatch.setenv("ASKODOX_OWNER_PHONE", "9000000001")
    monkeypatch.delenv("ASKODOX_ADVISOR_SELLERS", raising=False)
    monkeypatch.setenv("ASKODOX_FIELD_KEY", Fernet.generate_key().decode())
    field_crypt.reset_for_tests()
    yield ad.AdvisorDesks(str(tmp_path / "d.db"))
    field_crypt.reset_for_tests()


def talk(state, words, brain, desks, user=BUYER, card=None, yes=False):
    """The app sends the id of the card it shows now (``card`` None = the newest one)."""
    seen = (state.get("lead") or {}).get("id", "") if card is None else card
    return st.turn(state, words, ask=brain, desk_for=desks.desk_for, send_lead=lambda d, l: desks.send(user, d, l), card=seen, yes=yes)


def asked(desks):
    """A talk that stands at the card."""
    brain = Brain([use("open_desk", {"topic": "insurance"})], [say("ఎవరెవరికి కావాలి, వయసులు ఎంత?")])
    done = talk({}, "కుటుంబానికి హెల్త్ ఇన్సూరెన్స్ కావాలి", brain, desks)
    assert "THE DESK: Insurance" in brain.seen[1][0] and "PBPartners POSP" in brain.seen[1][0] and "THE SHELF: no shop" not in brain.seen[1][0]
    card = Brain([use("pass_lead", {"need": "హెల్త్ ఇన్సూరెన్స్", "people": "నలుగురు: 38, 34, పిల్లలు", "budget": "20 వేల లోపు"})],
                 [say("అవును అంటే ఈ వివరాలు మనోహర్ గారికి వెళ్తాయి.")])
    return talk(done["state"], "నలుగురం, నాకు 38, ఆమెకి 34. ఏడాదికి 20 వేల లోపు", card, desks)


def test_the_lead_goes_only_after_yes_on_the_card(desks):
    desks.join(OWNER, JOIN)
    done = asked(desks)
    assert done["lead"]["state"] == "open" and done["lead"]["to"] == "మనోహర్" and done["checkout"] is None and done["shop"] == "మనోహర్"
    assert desks.mine(OWNER)["leads"] == []  # nothing left before the yes
    sent = talk(done["state"], "అవును", Brain(), desks)
    assert sent["lead"]["state"] == "sent" and "మనోహర్" in sent["reply"]
    [lead] = desks.mine(OWNER)["leads"]
    assert lead["phone"] == "9000000002" and lead["facts"]["budget"] == "20 వేల లోపు"
    raw = sqlite3.connect(desks.db_path).execute("SELECT phone, facts FROM advisor_leads").fetchone()
    assert all(sealed.startswith("enc:") for sealed in raw) and "9000000002" not in raw[0] and "20 వేల" not in raw[1]
    # a second yes is ordinary talk
    assert talk(sent["state"], "అవును", Brain([say("ఇంకేమైనా సందేహం ఉందా?")]), desks)["lead"] is None
    assert len(desks.mine(OWNER)["leads"]) == 1


def test_a_later_yes_to_something_else_sends_nothing(desks):
    desks.join(OWNER, JOIN)
    done = asked(desks)
    more = talk(done["state"], "ఆగండి, పాత జబ్బులకు వస్తుందా?", Brain([say("కొంతకాలం ఆగాలి. ఇంట్లో ఎవరికైనా ఉన్నాయా?")]), desks)
    talk(more["state"], "అవును", Brain([say("సరే, అర్థమైంది.")]), desks)
    assert desks.mine(OWNER)["leads"] == []


def test_a_card_the_person_never_saw_is_not_sent(desks):
    """The answer with the card was lost on the way; the app sends the same "yes" again, without a card id."""
    desks.join(OWNER, JOIN)
    done = asked(desks)
    lost = talk(done["state"], "అవును", Brain([use("pass_lead", {"need": "హెల్త్"})], [say("కార్డ్ చూడండి.")]), desks, card="")
    assert lost["lead"]["state"] == "open" and desks.mine(OWNER)["leads"] == []
    talk(done["state"], "అవును", Brain([say("సరే.")]), desks, card="another", yes=True)
    assert desks.mine(OWNER)["leads"] == []
    # the button says yes in any language
    assert talk(done["state"], "ஆம்", Brain(), desks, yes=True)["lead"]["state"] == "sent"


def test_it_never_claims_something_was_sent(desks):
    desks.join(OWNER, JOIN)
    done = asked(desks)
    brain = Brain([say("మీ వివరాలు ఆయనకి పంపాను.")], [say("ఇంకేం తెలుసుకోవాలి?")])
    after = talk(done["state"], "షుగర్ ఉంటే?", brain, desks)
    assert after["reply"] == "ఇంకేం తెలుసుకోవాలి?" and "an earlier one is gone" in brain.seen[0][0]


def test_nobody_joined_is_practice_and_sends_nothing(desks):
    done = talk({}, "ఇన్సూరెన్స్", Brain([use("open_desk", {"topic": "insurance"})], [use("pass_lead", {"need": "ఇన్సూరెన్స్"})], [say("ఇదిగో కార్డ్.")]), desks)
    assert done["lead"]["real"] is False
    sent = talk(done["state"], "అవును", Brain(), desks)
    assert sent["lead"]["state"] == "practice" and "పంపలేదు" in sent["reply"]


def test_a_loan_is_explained_and_never_becomes_a_lead(desks):
    assert desks.join(OWNER, JOIN)["desk"]["topics"] == ["insurance"]
    brain = Brain([use("open_desk", {"topic": "loan"})], [use("pass_lead", {"need": "లోన్"})], [say("ముందు వడ్డీ ఎలా లెక్కేస్తారో చూడండి.")])
    done = talk({}, "పర్సనల్ లోన్ కావాలి", brain, desks)
    assert done["lead"] is None and "never offer a call" in brain.seen[1][0]
    assert desks.send(BUYER, {"id": OWNER}, {"topic": "loan", "facts": {"need": "x"}}) == ""


def test_no_made_up_premium_and_no_passing_on_without_the_card(desks):
    state = {"desk": {"topic": "insurance", "id": OWNER, "name": "మనోహర్", "line": "", "offers": ""}}
    brain = Brain([say("ఏడాదికి ₹14,500 అవుతుంది.")], [say("వయసుని బట్టి ఉంటుంది, మనోహర్ గారు చెప్తారు.")])
    assert "14,500" not in talk(state, "ఎంత అవుతుంది?", brain, desks)["reply"]
    stubborn = talk(state, "ఎంత?", Brain(*[[say("ఏడాదికి ₹14,500. కవర్ ముఖ్యం.")]] * 3), desks)
    assert stubborn["reply"] == "కవర్ ముఖ్యం."
    assert ad.wrong_words("₹5 లక్షల కవర్ చాలు, మీ ₹20,000 లోపు చూద్దాం.", state["desk"], "20 వేల లోపు", None) == ""
    for made_up in ("సుమారు 14,500 పడుతుంది.", "14 వేలు అవుతుంది.", "నెలకి ₹38,000", "వడ్డీ 77.5 శాతం"):
        assert ad.wrong_words(made_up, state["desk"], "నాకు 38, 20 వేల లోపు", None), made_up
    assert ad.only_known("కొంతకాలం ఆగాలి.\n\nఇది కేవలం అవగాహన కోసం మాత్రమే, ఆర్థిక లేదా బీమా సలహా కాదు.", state["desk"], "", "te") == "కొంతకాలం ఆగాలి."
    assert ad.only_known("సరే.\n\n(ఇది సలహా కాదు, అవగాహన కోసం.)", state["desk"], "", "te") == "సరే."
    told = Brain([say("మీ వివరాలు ఆయనకి పంపనా?")], [use("pass_lead", {"need": "హెల్త్"})], [say("కార్డ్ చూడండి.")])
    assert talk(state, "ఆయనతో మాట్లాడాలి", told, desks)["lead"]["state"] == "open"


def test_the_seller_never_sends_them_away_but_a_real_no_stands(desks):
    """Owner's phone 2026-12-24: "insurance is not our shop, meet an agent"."""
    brain = Brain([say("ఇన్సూరెన్స్ అంటే ఇది మా షాప్ కాదు కదా.")], [use("open_desk", {"topic": "insurance"})], [say("ఎవరి కోసం తీసుకుంటున్నారు?")])
    assert talk({}, "హెల్త్ ఇన్సూరెన్స్", brain, desks)["reply"] == "ఎవరి కోసం తీసుకుంటున్నారు?"
    assert "open_desk now" in brain.seen[1][0]
    no = Brain([say("మద్యం అమ్మము అండి.")], [say("మద్యం అమ్మము అండి.")])
    assert talk({}, "విస్కీ", no, desks)["reply"] == "మద్యం అమ్మము అండి."


def test_a_shop_and_the_desk_in_one_talk(desks):
    desks.join(OWNER, JOIN)
    done = talk({}, "చొక్కా", Brain([use("open_shop", SHOP)], [say("రండి.")]), desks)
    done = talk(done["state"], "ఇన్సూరెన్స్ కూడా కావాలి", Brain([use("open_desk", {"topic": "insurance"})], [say("ఎవరికి?")]), desks)
    assert done["shop"] == "మనోహర్" and done["state"]["shelf"] is None and done["state"]["others"][0]["name"] == SHOP["shop_name"]
    back = talk(done["state"], "ముందు చొక్కా", Brain([use("go_to_shop", {"shop_name": SHOP["shop_name"]})], [say("ఇదిగో.")]), desks)
    assert back["shop"] == SHOP["shop_name"] and back["state"]["desk"] is None and back["state"]["others"] == []


def test_by_invitation_only_true_words_and_sealed_papers(desks, monkeypatch):
    with pytest.raises(ad.DeskError, match="invitation"):
        desks.join(BUYER, JOIN)
    with pytest.raises(ad.DeskError, match="certificate says"):
        desks.join(OWNER, {**JOIN, "line": "Licensed Insurance Broker"})
    desks.join(OWNER, JOIN)
    with pytest.raises(ad.DeskError, match="PDF or a photo"):
        desks.add_paper(OWNER, "x", "application/pdf", b"MZ not a pdf")
    [paper] = desks.add_paper(OWNER, "POS certificate.pdf", "application/pdf", b"%PDF-1.4 secret words")["papers"]
    raw = sqlite3.connect(desks.db_path).execute("SELECT data FROM advisor_papers").fetchone()[0]
    assert base64.b64decode(desks.paper(OWNER, paper["id"])["data"]).endswith(b"secret words")
    with pytest.raises(ad.DeskError):
        desks.paper(BUYER, paper["id"])
    assert b"secret words" not in raw and field_crypt.open_bytes(raw).endswith(b"secret words")
    assert desks.remove_paper(OWNER, paper["id"])["papers"] == []
    # the invitation is taken back: the desk takes no more leads
    monkeypatch.setenv("ASKODOX_OWNER_PHONE", "")
    assert desks.desk_for("insurance")["id"] == "" and desks.send(BUYER, {"id": OWNER}, {"topic": "insurance", "facts": {}}) == ""


def test_closing_a_lead_wipes_it_and_accounts_are_erased(desks):
    desks.join(OWNER, JOIN)
    desk = desks.desk_for("insurance")
    lead = {"topic": "insurance", "facts": {"need": "హెల్త్"}}
    first = desks.send(BUYER, desk, lead)
    assert desks.send(BUYER, desk, {**lead, "facts": {"need": "టర్మ్"}}) == first  # asked again = the same lead, new words
    [row] = desks.close_lead(OWNER, first, "no_answer")["leads"]
    assert (row["status"], row["tries"], row["phone"]) == ("new", 1, "9000000002")  # one missed call loses nothing
    [row] = desks.close_lead(OWNER, first, "closed")["leads"]
    assert (row["phone"], row["facts"], row["status"]) == ("", {}, "closed")
    with pytest.raises(ad.DeskError):
        desks.close_lead(OWNER, first, "closed")
    desks.send(BUYER, desk, lead)
    with sqlite3.connect(desks.db_path) as conn:
        ad.erase_in(conn, BUYER)
    assert [r["status"] for r in desks.mine(OWNER)["leads"]] == ["closed"]


def test_others_listings_of_this_sector_wait_for_staff(desks):
    def look(who, subject):
        return listing_quality.check(desks.db_path, who, {"subject": subject})["decision"]

    assert look(BUYER, "Health insurance plans") == look(BUYER, "పర్సనల్ లోన్ ఇస్తాం") == "review"
    assert look(OWNER, "Health insurance plans") == look(BUYER, "Cotton saree") == look(BUYER, "Phone on EMI") == "allow"
    assert look(BUYER, "Honda Activa 2019 with insurance") == look(BUYER, "Credit card holder wallet") == "allow"


def test_the_talk_at_the_desk_is_sealed_and_not_shown_to_the_team(desks):
    desks.join(OWNER, JOIN)
    store = st.TalkStore(desks.db_path)
    talk_id = store.new(BUYER)
    store.save(talk_id, asked(desks)["state"])
    raw = sqlite3.connect(desks.db_path).execute("SELECT state FROM shopkeeper_talks").fetchone()[0]
    assert raw.startswith("enc:") and store.claim(BUYER, talk_id)["lead"]["state"] == "open"
    assert "34" not in str(store.recent()[0]["log"])


def test_routes(tmp_path, monkeypatch):
    from fastapi.testclient import TestClient

    from app.api.app_factory import create_app
    from app.services.session_tokens import issue_token

    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "app.db"))
    monkeypatch.setenv("SESSION_TOKEN_SECRET", "advisor-test-secret-0000000000000001")
    monkeypatch.setenv("ASKODOX_OWNER_PHONE", "9000000001")
    monkeypatch.setenv("ASKODOX_FIELD_KEY", Fernet.generate_key().decode())
    field_crypt.reset_for_tests()
    app = create_app()
    client, url = TestClient(app), "/api/me/advisor-desk"

    def head(user):
        return {"Authorization": f"Bearer {issue_token(user, app.state.container.settings.session_token_secret)}"}

    assert client.get(url).status_code == 401 and client.get(url, headers=head(BUYER)).status_code == 403
    assert client.get(url, headers=head(OWNER)).json()["joined"] is False
    assert client.put(url, json=JOIN, headers=head(OWNER)).json()["desk"]["name"] == "మనోహర్"
    paper = {"name": "c.pdf", "mime": "application/pdf", "data": base64.b64encode(b"%PDF-1").decode()}
    got = client.post(f"{url}/papers", json=paper, headers=head(OWNER)).json()["papers"]
    assert client.post(f"{url}/papers", json={**paper, "data": "@@"}, headers=head(OWNER)).status_code == 400
    assert client.delete(f"{url}/papers/{got[0]['id']}", headers=head(OWNER)).json()["papers"] == []
    assert client.post(f"{url}/leads/none", json={"outcome": "closed"}, headers=head(OWNER)).status_code == 404
    field_crypt.reset_for_tests()
