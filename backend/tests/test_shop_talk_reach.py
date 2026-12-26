"""Owner 2026-12-27 ("change the old cards to the AI brain"): offers, the shop's web link and the customer list are talked about."""
import sqlite3
from datetime import datetime, timezone

import pytest

from app.api.routes.notices import Reach
from app.services import ai_choice, shop_talk as st
from app.services.notice_broadcast import NoticeBroadcast
from app.services.notice_offers import NoticeOffers
from app.services.pos_customer_suggestions import suggestions
from app.services.shop_links import ShopLinks
from test_shop_talk import Brain, OWNER, Shop, say, use

NOON = datetime(2026, 12, 29, 6, tzinfo=timezone.utc)


class Near:
    """What the route gives, without a server."""

    def __init__(self, shop):
        self.shop, self.left, self.sent = shop, None, []
        cast = NoticeBroadcast(shop.store.db_path, setting={"notices.rate_paise": 50, "notices.per_day_sender": 5, "notices.per_day_receiver": 3, "notices.max_recipients": 5000}.get, clock=lambda: NOON)
        self.offers = NoticeOffers(cast, writer=lambda _p: '{"want": "offer", "title": "Rice ₹55 today", "body": "Come before evening", "item": "Rice"}')
        self.links = ShopLinks(shop.store, menu=lambda _b: {"items": []}, upi=lambda _u: None)

    def credits(self):
        return self.left

    def waiting(self, business):
        with self.shop.store._connect() as conn:
            return suggestions(conn, business)

    def send(self, c, txn):
        image, mime = self.offers.picture_of(OWNER, c["business"], c["title"], c["ref"])
        assert image and mime == "image/jpeg"
        out = self.offers.cast.create(OWNER, title=c["title"], body=c["body"], image=image, image_mime=mime, audience=c["audience"], business_id=c["business"],
                                      radius_km=c["km"], client_txn_id=txn, charge=lambda _r, _p: {}, ref=c["ref"], auto=c["auto"], lang=c["lang"])
        self.sent.append(out)


@pytest.fixture()
def shop(tmp_path):
    made = Shop(str(tmp_path / "pos.db"))
    made.near = Near(made)
    made.desk = lambda user=OWNER: st.Desk(user, store=made.store, bills=made.bills, attendance=made.att, dues=made.dues, reach=made.near)
    return made


def follow(shop, *people):
    from app.services.shop_follows import ShopFollows

    for person in people:
        ShopFollows(shop.store.db_path).follow(shop.id, person)
        with sqlite3.connect(shop.store.db_path) as conn:
            conn.execute("CREATE TABLE IF NOT EXISTS push_tokens (user_id TEXT, token TEXT)")
            conn.execute("INSERT INTO push_tokens VALUES (?, ?)", (person, f"t-{person}"))


def ref(shop):
    return st._id("h", shop.id)


def talk(shop, *rounds, state=None, words="మాట", language="te"):
    return st.turn(state or {}, words, shop.desk(), ask=Brain(*rounds), language=language)


def test_an_offer_goes_out_once_and_only_after_the_yes(shop):
    follow(shop, "app-phone-9400000001", "app-phone-9400000002")
    shop.near.left = 1000
    asked = talk(shop, [use("propose", changes=[{"kind": "offer", "id": ref(shop), "words": "rice 55 today"}])], words="rice 55 today ani cheppu")
    assert asked["reply"] == "“Rice ₹55 today. Come before evening” మీ షాప్‌ని ఫాలో అయ్యే 2 మందికి, ఖర్చు 10 credits. పంపనా?" and asked["chips"]
    assert shop.near.sent == []
    for _ in range(2):  # the same yes twice is one offer
        done = talk(shop, state=asked["state"], words="అవును")
        assert done["reply"].startswith("పంపాను.") and done["wrote"] == 1
    assert len({n["id"] for n in shop.near.sent}) == 1 and shop.near.sent[0]["people"] == ["app-phone-9400000001", "app-phone-9400000002"]
    assert "LAST OFFER" in shop.desk().look()


@pytest.mark.parametrize("why", ["nobody", "credits", "night"])
def test_an_offer_that_cannot_go_is_told_before_any_yes(shop, why):
    if why != "nobody":
        follow(shop, "app-phone-9400000001")
    if why == "credits":
        shop.near.left = 10
    if why == "night":
        shop.near.offers.cast.clock = lambda: NOON.replace(hour=18)
    brain = Brain([use("propose", changes=[{"kind": "offer", "id": ref(shop), "words": "rice 55"}])], [say("ఇప్పుడు వెళ్లదు.")])
    done = st.turn({}, "rice 55 ani cheppu", shop.desk(), ask=brain, language="te")
    told = brain.seen[1][1][-1]["content"][0]["content"]
    assert {"nobody": "Nobody can be reached", "credits": "only 1 credits are left", "night": "8 in the morning"}[why] in told
    assert done["chips"] == [] and not shop.near.sent


def test_the_shop_link_is_made_after_the_yes_and_then_handed_over(shop):
    brain = Brain([use("share_link")], [use("propose", changes=[{"kind": "link", "id": ref(shop), "on": True}])])
    asked = st.turn({}, "నా షాప్ లింక్ ఇవ్వు", shop.desk(), ask=brain)
    assert asked["reply"] == "మీ షాప్ లింక్ askodox.com/s/sai-kirana. ఇలా పెట్టనా?"
    done = talk(shop, state=asked["state"], words="అవును")
    assert done["reply"].startswith("పెట్టాను.") and "(https://askodox.com/s/sai-kirana)" in done["reply"] and "https://wa.me/?text=" in done["reply"]
    again = talk(shop, [use("share_link")])
    assert "sai-kirana" in again["reply"] and again["chips"] == []
    closed = talk(shop, [use("propose", changes=[{"kind": "link", "id": ref(shop), "on": False}])])
    talk(shop, state=closed["state"], words="అవును")
    assert shop.near.links.get(shop.id, OWNER)["link"]["enabled"] is False


def test_customers_are_named_and_added_by_talk(shop):
    shop.owes("రమేష్", "9300000041", 5)
    brain = Brain([use("customers")], [say("ఒకరు ఉన్నారు, రమేష్.")])
    assert st.turn({}, "నా కస్టమర్లు ఎవరు?", shop.desk(), ask=brain)["reply"] == "ఒకరు ఉన్నారు, రమేష్."
    told = brain.seen[1][1][-1]["content"][0]["content"]
    assert "phone ending 0041" in told and "9300000041" not in told and "due ₹300" in told
    brain = Brain([{**use("customers"), "input": {"name": "రమేష్"}}], [say("9300000041.")])
    st.turn({}, "రమేష్ నంబర్ ఎంత?", shop.desk(), ask=brain)
    assert "9300000041" in brain.seen[1][1][-1]["content"][0]["content"]
    asked = talk(shop, [use("propose", changes=[{"kind": "customer_new", "id": ref(shop), "name": "రవి", "phone": "9300000077"}])])
    assert asked["reply"] == "కొత్త కస్టమర్ రవి, 9300000077. చేర్చనా?"
    for _ in range(2):
        talk(shop, state=asked["state"], words="అవును")
    assert sorted(c["name"] for c in shop.store.customers(shop.id, OWNER)) == ["రమేష్", "రవి"]


def test_the_marketing_jobs_come_to_the_talk_and_the_picture_post_stays_a_card():
    caps = ["chat_cards", "seller_mode", "skill_cards", "marketing_cards"]
    cards = ai_choice.allowed_cards(caps, signed_in=True, has_shop=True, shop_talk=True)
    for key, card in (("send_offer", "shop_talk"), ("shop_link", "shop_talk"), ("shop_customers", "shop_talk"), ("shop_post", "skill")):
        data = {"chat_card": "skill", "entities": {"skill": key}}
        chose, entities = ai_choice.read(data, cards), dict(data["entities"])
        ai_choice.settle_skill(chose, data, entities, cards)
        assert chose["chat_card"] == card, key
    assert hasattr(Reach, "send") and hasattr(Reach, "credits") and hasattr(Reach, "waiting")
