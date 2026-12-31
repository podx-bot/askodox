"""One setup (owner 2026-12-22): new phones hear the new directions, older phones keep the old ones."""
from app.services import one_setup, test_runs


def test_only_the_new_layout_gets_the_new_directions():
    assert one_setup.prompt_block(None) == ""
    assert one_setup.prompt_block(["buyer_mode"]) == ""
    block = one_setup.prompt_block(["one_setup"])
    assert "beside +" in block and "Settings" in block and "one feature" in block.lower()
    assert "TELL WHAT" not in one_setup.prompt_block(["one_setup"], tell=False)
    assert "ఆపు" not in block


def test_the_brain_prompts_carry_the_block():
    import inspect

    from app.api.routes import in_app_assistant
    from app.services import universal_ai_assistant_service as brain

    assert inspect.getsource(brain).count("one_setup.prompt_block(capabilities)") == 2
    assert "one_setup.prompt_block" in inspect.getsource(in_app_assistant.guide_ask)


def test_the_test_sheet_points_at_the_new_layout():
    text = str(test_runs.BATCHES)
    for gone in ("askodoxMoneyTile-", "askodoxMoneyFolderPage-", "askodoxMenu-money", "askodoxHomeTile-"):
        assert gone not in text, gone
    assert "askodoxAgentPill" in text


# Owner 2026-12-30: "how do I see the reminder, where did you save it?" -> "open the three lines, choose Baaki reminders".
SHOP, ME = ["one_setup", "seller_mode"], ["one_setup", "buyer_mode"]


def _root():
    import pathlib

    return pathlib.Path(__file__).resolve().parents[2]


def test_the_list_of_pages_is_the_one_in_the_app():
    import subprocess
    import sys

    done = subprocess.run([sys.executable, str(_root() / "tool/page_places.py"), "--check"], capture_output=True, text=True)
    assert done.returncode == 0, done.stdout


def test_the_settings_words_are_the_ones_on_the_settings_page():
    page = (_root() / "lib/features/settings/one_settings_screen.dart").read_text("utf-8")
    pages = (_root() / "lib/features/money_home/money_home_pages.dart").read_text("utf-8")
    for te, en, route, inside in one_setup.SETTINGS.values():
        assert te in page + pages and en in page + pages, te
        assert route.startswith("/") and (not inside or inside in one_setup.SETTINGS)


def test_the_way_to_what_i_have_to_pay():
    for side in (SHOP, ME):
        way = one_setup.way(one_setup.TO_PAY, "te", side)
        assert "+ పక్కన" in way and "“డబ్బు”" in way and "“గడువు గుర్తులు”" in way
        assert "☰" not in way and "బాకీ" not in way
        assert one_setup.button(one_setup.TO_PAY, "te", side)["route"] == "/me/due-reminders"
    assert one_setup.way(one_setup.TO_PAY, "te", ["seller_mode"]) == ""  # an old phone keeps its old directions


def test_every_page_has_a_way_in_the_three_languages():
    for page in [*one_setup.places(), *one_setup.SETTINGS]:
        for lang in ("te", "hi", "en"):
            way = one_setup.way(page, lang, SHOP)
            assert way and "{" not in way, page
            same_side = page not in one_setup.SETTINGS and one_setup.places()[one_setup.place(page, SHOP)]["side"] == "shop"
            assert ("☰" in way) != same_side, (page, way)  # the three lines only for settings and for changing the side


def test_a_button_waits_and_every_address_is_a_real_page():
    router = "".join(p.read_text("utf-8") for p in (_root() / "lib").rglob("*route*.dart"))
    for page in [*one_setup.places(), *one_setup.SETTINGS]:
        button = one_setup.button(page, "te", SHOP)
        if button:
            assert button["stay"] == "yes"
            assert f"'{button['route'].split('?')[0]}'" in router, button


def test_its_own_old_taps_go_and_a_short_answer_stays():
    way = one_setup.way("s.dues", "te", SHOP)
    assert one_setup.answered("1. మెనూ (☰) తెరవండి 2. పేజీని ఎంచుకోండి", "s.dues", "te", SHOP) == way
    assert one_setup.answered("…", "s.dues", "te", SHOP) == way
    assert one_setup.answered("GST అంటే అమ్మకం మీద పన్ను.", "s.gst", "te", SHOP).startswith("GST అంటే అమ్మకం మీద పన్ను.\n\n")
    assert one_setup.answered("అది మీ షాప్ సైడ్‌లో ఉంది, ఓపెన్ చేస్తున్నాను.", "s.dues", "te", SHOP) == way
    assert one_setup.place("s.nothing", SHOP) == "" and one_setup.place(None, SHOP) == ""


def test_the_answer_of_the_chat_carries_the_way_and_the_button():
    from tests.test_decision_brain import _svc
    import json

    caps = ["one_setup", "seller_mode", "app_actions", "auto_open", "phase1_only"]
    said = {"reply": "1. మెనూ (☰) తెరవండి 2. బాకీ గుర్తులు పేజీ", "domain": "GENERAL", "transactional": False, "action": "answer_app_question",
            "confidence": 0.9, "entities": {}, "where": "s.dues", "app_action": {"key": "shop_dues"}}
    svc, client = _svc(json.dumps(said))
    out = svc.decide("బాకీలు ఎక్కడ చూడాలి", locale="te", capabilities=caps)
    assert out["reply"] == one_setup.way("s.dues", "te", caps) and out["transactional"] is False
    assert out["app_action"] == {"key": "where_s_dues", "route": "/my-shop/dues", "label": "బాకీలు", "stay": "yes"}
    assert any("s.topay = Due reminders" in str(c) for c in client.models.calls)
    svc, _ = _svc(json.dumps(said))
    old = svc.decide("బాకీలు ఎక్కడ చూడాలి", locale="te", capabilities=[c for c in caps if c != "one_setup"])
    assert "stay" not in (old.get("app_action") or {})


def test_no_fact_given_to_the_chat_still_says_the_old_way():
    """Owner 2026-12-30: "everything has to change like this, Me and My Business alike"."""
    import re

    from app.services import app_facts, business_kit, kit_pages

    old = re.compile(r"Menu \(?|Me side >|My Business side >|Profile >|[Pp]ress and hold|top of the \u2630 menu to|three lines")
    for fid, _words, fact in app_facts.FACTS:
        assert not old.search(fact), (fid, fact[:120])
    block = kit_pages.prompt_block("I have a chicken shop, how do I make a bill in this app?", [])
    assert block and "three lines" not in block and "button beside +" in block and "[Shop / షాప్]" in block


def test_the_page_they_named_in_full_is_the_page():
    wrote, act = "ఎడమ వైపు ☰ మెనూ కాదు, చాట్ బాక్స్ పక్కన ఉన్న + బటన్ నొక్కండి > Money > Dues", "answer_app_question"
    which = one_setup.which
    assert which(None, "యాప్‌లో గడువు గుర్తులు ఎక్కడ ఉంది?", wrote, act, SHOP) == "s.topay"
    assert which(None, "యాప్‌లో గడువు గుర్తులు ఎక్కడ ఉంది?", wrote, act, ME) == "b.duephoto"
    assert which(None, "యాప్‌లో కెమెరా AI ఎక్కడ ఉంది?", wrote, act, ME) == "b.cameraai", "the longer name wins"
    assert which("b.bookings", "నా టికెట్లు పేజీకి ఎలా వెళ్ళాలి", "…", act, ME) == "b.tickets"
    assert which("s.bookings", "where can I see my bookings in the app", "…", act, ME) == "b.bookings"
    assert which("s.bookings", "where can I see my bookings in the app", "…", act, SHOP) == "s.bookings", "the shop's own, on the shop's side"
    assert which(None, "నా పేమెంట్లు అన్నీ ఎక్కడ ఉంది?", "తెరిచి చూపిస్తాను.", act, ME) == "b.payments"
    assert which(None, "make a bill ela?", "1. ఐటమ్ నొక్కండి +", "explain_steps", SHOP) == "", "how to do it keeps its steps"
    assert which("b.cameraai", "యాప్‌లో కెమెరా ఎక్కడ ఉంది?", "…", act, SHOP) == "s.camera"
    assert which(None, "గడువు గుర్తులు అంటే ఏంటి?", "మీరు కట్టాల్సినవి గుర్తు చేసే పేజీ.", act, SHOP) == ""
    assert which(None, "యాప్‌లో గడువు గుర్తులు ఎక్కడ ఉంది?", wrote, "search_products", SHOP) == ""


def test_a_question_about_the_books_never_gets_a_way():
    for words in ("కృష్ణ బాకీ ఎంత?", "రమేష్ ఎప్పుడు ఇస్తానన్నాడు?", "aaj kaun aaya?", "ఈ నెల జీతాలు ఎంత ఇవ్వాలి?", "రమేష్ నంబర్ ఎంత?", "show my dues"):
        assert one_setup.which("s.dues", words, "…", "answer_app_question", SHOP) == "", words
    for words in ("బాకీలు ఎక్కడ చూడాలి", "dues ela chudali", "how do I see my dues", "बकाया कहाँ है", "బాకీలు ఏ పేజీలో ఉంటాయి"):
        assert one_setup.which("s.dues", words, "…", "answer_app_question", SHOP) == "s.dues", words


def test_a_promise_to_show_with_nothing_behind_it_goes_to_the_books():
    from app.services import ai_choice

    assert ai_choice.unsure_of_shop({"action": "answer_app_question", "reply": "నిన్నటి బిల్లులను చూపిస్తున్నాను."})
    assert not ai_choice.unsure_of_shop({"action": "answer_app_question", "reply": "బిల్లులు తెరుస్తున్నాను.", "app_action": {"key": "shop_bills"}})
    assert ai_choice.unsure_of_shop({"action": "x", "reply": "బాకీ గుర్తులు పేజీని తెరుస్తున్నాను.", "app_action": {"key": "shop_dues", "promised": "yes"}})


def test_words_about_our_own_instructions_never_reach_the_person():
    from app.services.universal_ai_assistant_service import _plain_reply_as_decision as plain

    assert plain("I can't produce the routing JSON for that prompt.") is None
    assert plain("సరే, చెప్పండి.")["reply"] == "సరే, చెప్పండి."


def test_open_means_the_page_opens_and_never_the_taps():
    """Owner's phone 2026-12-31: "item page ki taruvu" (open the items page) got the taps to it."""
    import json

    from tests.test_decision_brain import _svc

    caps = ["one_setup", "open_by_id", "seller_mode", "app_actions", "auto_open", "phase1_only"]
    base = {"reply": "తెరుస్తున్నాను.", "domain": "GENERAL", "transactional": False, "action": "open_page", "confidence": 0.9, "entities": {}}

    def said(words, using=caps, **more):
        svc, client = _svc(json.dumps({**base, **more}))
        return svc.decide(words, locale="te", capabilities=using), client

    out, client = said("item page ki taruvu", go_page="s.menu")
    assert out["app_action"] == {"key": "open_s_menu", "route": "/my-shop/s.menu", "label": "ఐటమ్స్ లిస్ట్"} and out["reply"] == "“ఐటమ్స్ లిస్ట్” తెరుస్తున్నాను."
    assert any("OPEN A PAGE" in str(c) for c in client.models.calls)
    for page in one_setup.places():  # every page of both sides, also the ones no list of actions holds
        got, _ = said("ఆ పేజీ తెరువు", go_page=page)
        assert got["app_action"]["route"].startswith("/") and "stay" not in got["app_action"], page
    # asked for the way: the way, and the page waits
    got, _ = said("ఐటమ్స్ లిస్ట్ పేజీకి ఎలా వెళ్ళాలి?", go_page="s.menu")
    assert got["app_action"]["stay"] == "yes" and "+ పక్కన" in got["reply"]
    # a job of the shop with a card stays that job when nobody said open
    assert one_setup.to_open({"go_page": "s.dues", "chat_card": "shop_talk"}, "show my dues", "open_page", "", caps) == ""
    assert one_setup.to_open({"go_page": "s.dues", "chat_card": "shop_talk"}, "బాకీల పేజీ తెరువు", "open_page", "", caps) == "s.dues"
    # it says it opens a page and left the id out
    assert one_setup.to_open({}, "yield kholo", "open_page", "ఈల్డ్ & రేట్లు: Yield & rates", caps) == "s.yield"
    assert one_setup.to_open({}, "open", "open_page", "Sales, Cashbook", caps) == ""
    # his very turn: taps nobody asked for, in its own words -> the true way + the page's button
    wrong = "ఐటెమ్స్ పేజీకి వెళ్లడానికి, + బటన్ పక్కన ఉన్న బటన్‌ను నొక్కండి, తర్వాత Shop గ్రూప్ ఎంచుకుని Items list పేజీని తెరవండి."
    got, _ = said("item page ki taruvu", reply=wrong, action="answer_app_question")
    assert got["app_action"]["route"] == "/my-shop/s.menu" and got["reply"] == one_setup.way("s.menu", "te", caps)
    # a phone from before: a page it can reach opens, for the others the way is told
    old = [c for c in caps if c != "open_by_id"]
    assert said("item page ki taruvu", old, go_page="s.menu")[0]["app_action"]["route"] == "/my-shop/items"
    got, _ = said("yield page teruvu", old, go_page="s.yield")
    assert "app_action" not in got and got["reply"] == one_setup.way("s.yield", "te", old)
    # "show my dues": the shop's books in words, not a jump to their page (real model 2026-12-31)
    svc, _ = _svc(json.dumps({**base, "reply": "Opening your dues.", "go_page": "s.dues"}))
    books = svc.decide("show my dues", locale="en", capabilities=caps, chat_cards=("shop_talk",))
    assert books["chat_card"] == "shop_talk" and "app_action" not in books
    for words in ("item page ki taruvu", "open sales", "సేల్స్ తెరువు", "बिक्री खोलो", "வரவு பக்கம் திற", "tables ki vellu", "బిల్లుల పేజీకి తీసుకెళ్ళు"):
        assert one_setup.said_open(words), words
    assert not one_setup.said_open("show my dues") and not one_setup.said_open("ఈ రోజు అమ్మకాలు ఎంత?")
    # "opening your payments page" with no id: asked once which one; no answer = the words stay, nothing opens
    assert one_setup.ask_which(lambda *_a, **_k: "b.payments", "నా పేమెంట్ల పేజీ తెరువు", ["one_setup", "buyer_mode"]) == "b.payments"
    assert one_setup.ask_which(lambda *_a, **_k: "none", "ఏదో పేజీ తెరువు", caps) == ""
    assert one_setup.ask_which(lambda *_a, **_k: 1 / 0, "ఏదో పేజీ తెరువు", caps) == ""
    assert one_setup.which(None, "how do I change the language of this app?", "Go to ☰ > Settings > Language, then pick one.", "answer_app_question", ME) == "set.language"
    assert one_setup.which(None, "భాష ఎలా మార్చాలి?", "☰ > సెట్టింగ్స్ > భాష నొక్కండి.", "explain_steps", SHOP) == "set.language"


def test_no_phone_is_given_an_address_it_drops():
    """Phone test 2026-12-31, 21:50: "opening the items list" was said and nothing opened -- the app refused the dot in /my-shop/s.menu."""
    import pathlib
    import re

    app = pathlib.Path(__file__).resolve().parents[2] / "lib" / "services" / "in_app_assistant_service.dart"
    if not app.exists():
        return
    now = re.compile(re.search(r"bool askodoxIsInternalRoute.*?RegExp\(r'(.+?)'\)", app.read_text(encoding="utf-8"), re.S).group(1))
    before = re.compile(r"^/[A-Za-z0-9_\-/]*(\?[A-Za-z0-9_\-=&:.%]*)?$")
    for page in [*one_setup.places(), *one_setup.SETTINGS]:
        for caps, takes in ((["one_setup", "open_by_id"], now), (["one_setup", "open_pages"], before), (["one_setup"], before)):
            out = one_setup.button(page, "te", caps)
            assert not out or takes.match(out["route"]), (page, caps, out)
    assert one_setup.button("s.menu", "te", ["one_setup", "open_pages"])["route"] == "/my-shop/items"


def test_my_bookings_on_the_me_side_are_the_persons_own():
    """Real model 2026-12-31: "my bookings page kholo" on the Me side chose the shop's bookings."""
    assert one_setup.place("s.bookings", ME) == "b.bookings" and one_setup.place("b.bookings", SHOP) == "s.bookings"
    assert one_setup.place("s.bookings", SHOP) == "s.bookings"
