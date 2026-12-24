

def test_skill_cards_match_the_app_and_only_reach_sellers_whose_app_draws_them():
    import re
    from pathlib import Path

    from app.services import ai_choice

    dart = (Path(__file__).resolve().parents[2] / "lib/features/home/presentation/skill_cards.dart").read_text()
    keys = set(re.findall(r"'(\w+)'", re.search(r"askodoxSkillCardKeys = <String>\{([^}]*)\}", dart).group(1)))
    assert keys == set(ai_choice.SKILL_CARD_KEYS)
    from app.services import chat_actions

    # The shop link and today's post are cards only: no page button for them in the chat.
    assert keys - {"shop_link", "shop_post", *ai_choice.CAMERA_KEYS} <= set(chat_actions._BY_KEY)
    seller = ["chat_cards", "seller_mode", "skill_cards"]
    assert "skill" in ai_choice.allowed_cards(seller, signed_in=True)
    assert "skill" not in ai_choice.allowed_cards(["chat_cards", "seller_mode"], signed_in=True)  # older app
    me = ["chat_cards", "buyer_mode", "skill_cards"]
    assert "skill" not in ai_choice.allowed_cards(me, signed_in=True)
    assert "skill" in ai_choice.allowed_cards(me, signed_in=True, has_shop=True)  # a shop keeper on the Me side
    assert ai_choice._job_of("share_shop_link") == "shop_link" and ai_choice._job_of("show_link_help") == ""
    assert "skill" not in ai_choice.allowed_cards(seller, signed_in=False)
    assert "entities.skill" in ai_choice.cards_block(("skill",))


def test_marketing_cards_only_for_apps_that_draw_them():
    from app.services import ai_choice

    old, new = ["chat_cards", "skill_cards", "seller_mode"], ["chat_cards", "skill_cards", "marketing_cards", "seller_mode"]
    before, now = (ai_choice.allowed_cards(c, signed_in=True) for c in (old, new))
    assert "send_offer to" not in ai_choice.cards_block(before) and "send_offer to" in ai_choice.cards_block(now)
    assert "skill_marketing" not in ai_choice.cards_block(now)
    for cards, want in ((before, ""), (now, "send_offer")):
        data = {"chat_card": "skill", "entities": {"skill": "send_offer"}}
        chose, entities = ai_choice.read(data, cards), {"skill": "send_offer"}
        ai_choice.settle_skill(chose, data, entities, cards)
        assert chose["chat_card"] == ("skill" if want else "")
    assert "skill_marketing" not in ai_choice.allowed_cards(new, signed_in=False)


def test_camera_cards_only_for_apps_that_draw_them():
    from app.services import ai_choice

    base = ["chat_cards", "skill_cards", "marketing_cards", "seller_mode"]
    before, now = (ai_choice.allowed_cards(c, signed_in=True) for c in (base, [*base, "camera_cards"]))
    assert "camera_today" not in ai_choice.cards_block(before) and "camera_today" in ai_choice.cards_block(now)
    for cards, want in ((before, ""), (now, "skill")):
        data = {"chat_card": "skill", "entities": {"skill": "shop_count"}}
        chose, entities = ai_choice.read(data, cards), {"skill": "shop_count"}
        ai_choice.settle_skill(chose, data, entities, cards)
        assert chose["chat_card"] == want
    assert ai_choice._job_of("camera_assign") == "camera_people" and ai_choice._job_of("explain_camera") == ""
    data = {"action": "photo_count", "app_action": {"key": "photo_count"}}
    for cards, want in ((before, {}), (now, {"skill": "shop_count"})):
        chose, entities = ai_choice.read(data, cards), {}
        ai_choice.settle_skill(chose, data, entities, cards)
        assert entities == want

def test_old_bills_and_gst_cards_only_for_apps_that_draw_them():
    from app.services import ai_choice

    old = ["chat_cards", "skill_cards", "marketing_cards", "seller_mode"]
    before, now = (ai_choice.allowed_cards(c, signed_in=True) for c in (old, [*old, "history_cards"]))
    assert "shop_bills to" not in ai_choice.cards_block(before) and "shop_bills to" in ai_choice.cards_block(now)
    assert "skill_history" not in ai_choice.cards_block(now)
    for key in ai_choice.HISTORY_KEYS:
        for cards, want in ((before, ""), (now, "skill")):
            data = {"chat_card": "skill", "entities": {"skill": key}}
            chose = ai_choice.read(data, cards)
            ai_choice.settle_skill(chose, data, {"skill": key}, cards)
            assert chose["chat_card"] == want


def test_has_shop_is_an_active_member_only(tmp_path):
    import sqlite3
    from types import SimpleNamespace as N

    from app.api.routes.in_app_assistant import _has_shop

    path = str(tmp_path / "s.db")
    request = N(app=N(state=N(container=N(settings=N(database_path=path)))))
    assert _has_shop(request, "a") is False  # no table yet
    conn = sqlite3.connect(path)
    conn.execute("CREATE TABLE pos_members (app_user_id TEXT, active INTEGER)")
    conn.executemany("INSERT INTO pos_members VALUES (?, ?)", [("a", 1), ("b", 0)])
    conn.commit()
    assert (_has_shop(request, "a"), _has_shop(request, "b"), _has_shop(request, "c")) == (True, False, False)


def test_a_key_the_ai_wrote_in_another_place_still_opens_its_card():
    from app.services import ai_choice

    cards = ai_choice.allowed_cards(["chat_cards", "skill_cards", "seller_mode"], signed_in=True)
    for data in ({"chat_card": "shop_items"}, {"skill": "shop_items", "action": "skill"},
                 {"app_action": {"key": "shop_items"}, "action": "skill_card"}):
        chose, entities = ai_choice.read(data, cards), {}
        ai_choice.settle_skill(chose, data, entities, cards)
        assert (chose["chat_card"], entities) == ("skill", {"skill": "shop_items"}), data


def test_opening_the_page_of_a_job_with_a_card_opens_the_card():
    from app.services import ai_choice

    entities: dict = {}
    data = {"action": "open_app_screen", "app_action": {"key": "shop_new_bill", "route": "/my-shop/sale"}}
    chose = {"chat_card": ""}
    ai_choice.settle_skill(chose, data, entities, ("skill",))
    assert (chose["chat_card"], entities) == ("skill", {"skill": "shop_new_bill"})


def test_a_question_about_a_job_gets_the_answer_and_no_card():
    from app.services import ai_choice

    cards = ai_choice.allowed_cards(["chat_cards", "skill_cards", "marketing_cards", "seller_mode"], signed_in=True)
    assert "- asks:" in ai_choice.cards_block(cards) and "- asks:" not in ai_choice.cards_block(())
    link = {"chat_card": "skill", "action": "answer_app_question", "entities": {"skill": "shop_link"},
            "app_action": {"key": "shop_attendance"}}
    for extra, card in (({"asks": "how"}, ""), ({"asks": "do"}, "skill"), ({}, "skill"),
                        ({"action": "explain_steps"}, ""), ({"action": "explain_steps", "asks": "do"}, "skill")):
        data = {**link, **extra}
        chose, entities = ai_choice.read(data, cards), {"skill": "shop_link"}
        ai_choice.settle_skill(chose, data, entities, cards)
        assert chose["chat_card"] == card, extra
        assert ("skill" in entities) == ("app_action" in data) == bool(card), extra  # the page does not open by itself
    data = {"chat_card": "order_rule", "asks": "how", "app_action": {"key": "my_bills"}}
    chose = ai_choice.read(data, cards)
    ai_choice.settle_skill(chose, data, {}, cards)
    assert chose["chat_card"] == "" and data["app_action"]
    assert ai_choice._job_of("open_attendance") == "shop_attendance" and ai_choice._job_of("explain_attendance") == ""


def test_how_to_do_shop_work_is_say_it_here_only_when_the_app_draws_the_cards():
    from app.services import one_setup

    assert "SAYING IT HERE" in one_setup.prompt_block(["one_setup", "skill_cards"])
    assert "SAYING IT HERE" not in one_setup.prompt_block(["one_setup"])
    assert one_setup.prompt_block(["skill_cards"]) == ""
    assert "today's post" in one_setup.prompt_block(["one_setup", "skill_cards", "marketing_cards"])


def test_a_job_chosen_without_its_name_is_asked_once():
    from app.services import ai_choice

    cards = ai_choice.allowed_cards(["chat_cards", "skill_cards", "seller_mode"], signed_in=True)
    for data, want in (({"action": "skill"}, True), ({"asks": "do", "action": "stock_in"}, True), ({"chat_card": "skill"}, True),
                       ({"asks": "how", "action": "skill"}, False), ({"action": "chat"}, False)):
        chose = ai_choice.read(data, cards)
        ai_choice.settle_skill(chose, data, {}, cards)
        assert ai_choice.missing_key(chose, data, cards) is want, data
    assert not ai_choice.missing_key({"chat_card": ""}, {"action": "skill"}, ())
    seen = []

    def writer(prompt, max_tokens=0):
        seen.append(prompt)
        return " shop_dues.\n"

    assert ai_choice.ask_key(writer, "Ravi paid 1000 of his due", cards=cards) == "shop_dues"
    assert "shop_link" not in seen[0]  # this app does not draw it
    assert ai_choice.ask_key(lambda *a, **k: "none", "hello", cards=cards) == ""
    assert ai_choice.ask_key(lambda *a, **k: 1 / 0, "hello", cards=cards) == ""
