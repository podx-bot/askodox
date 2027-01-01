"""Owner 2026-12-29: a photo of weights and "add it all, then 123 rupees" got no right total. The calculator adds, never the model; a
right total is never sent back; what the photo shows reaches the talk whole."""
import json

import pytest

from app.api.routes import in_app_assistant as route
from app.services import exact_sums as es, shop_talk as st
from app.services.attachment_facts import attachment_facts
from tests.test_shop_talk import OWNER, Brain, Shop, say, use

WEIGHTS = [45.5, 46.2, 44.0, 47.35, 43.9, 45.05]  # 272.0
FACTS = "Type: DOCUMENT\nVisible text: weight ; " + " ; ".join(f"{n}) {w}" for n, w in enumerate(WEIGHTS, 1))
ADD = {"name": "total_weight", "sum": "+".join(str(w) for w in WEIGHTS)}


class Ask(Brain):
    def __call__(self, *, system, tools, messages, force=""):
        self.forced = [*getattr(self, "forced", []), force]
        return super().__call__(system=system, tools=tools, messages=messages)


@pytest.fixture()
def shop(tmp_path):
    return Shop(str(tmp_path / "pos.db"))


def test_the_calculator_is_exact_and_rows_lean_on_each_other():
    told, figures = es.run({"rows": [ADD, {"name": "bill", "sum": "total_weight × 123"}, {"name": "all", "sum": "(bill + 1,23,456.50) - 5/100"}]}, "")
    assert told.splitlines() == ["total_weight = 272 (6 numbers added)", "bill = 33456", "all = 156912.45"]
    assert {272.0, 6.0, 33456.0, 156912.45} <= figures
    assert es.run({"rows": [{"name": "x", "sum": "0.1+0.2"}]})[0] == "x = 0.3"
    assert es.run({"rows": [{"name": "row 1", "sum": "2*3"}, {"name": "b", "sum": "row_1+1"}]})[0].endswith("b = 7")
    assert es.run({"rows": [{"name": "long", "sum": "+".join(["1.5"] * 500)}]})[0] == "long = 750 (500 numbers added)"


@pytest.mark.parametrize("bad", ["__import__('os')", "2**99999", "1/0", "a+1", "f(2)", "[1]", "1 if 1 else 2", "", "2,", "1e999", "'a'*9", "x.y"])
def test_only_sums_are_worked_out(bad):
    with pytest.raises(es.SumError):
        es.run({"rows": [{"name": "x", "sum": bad}]})


def test_a_number_that_was_misread_is_named():
    told, _ = es.run({"rows": [{"name": "t", "sum": "45.5+46.2+77.7"}]}, FACTS)
    assert "NOT in their words or the photo as figures: 77.7" in told


def test_the_shop_talk_adds_a_photo_and_then_a_rate(shop):
    brain = Brain([say("మొత్తం 281 కిలోలు.")], [use("calculate", rows=[ADD])], [say("మొత్తం 272 కిలోలు, 6 బరువులు కలిపాను.")])
    first = st.turn({}, "ఇవన్నీ కలుపు", shop.desk(), ask=brain, facts=FACTS)
    assert first["reply"] == "మొత్తం 272 కిలోలు, 6 బరువులు కలిపాను." and "281 is your own sum" in brain.seen[1][0]
    assert "47.35" in brain.seen[0][1][0]["content"], "what the photo shows goes to the model"
    # The next words come without the photo: its rows are still there, and the total in rupees is not sent back any more.
    brain = Brain([use("calculate", rows=[ADD, {"name": "bill", "sum": "total_weight*123"}])], [say("కిలో ₹123 చొప్పున ₹33,456.")])
    then = st.turn(json.loads(json.dumps(first["state"])), "కిలోకి 123 రూపాయలు వెయ్యి", shop.desk(), ask=brain)
    assert then["reply"] == "కిలో ₹123 చొప్పున ₹33,456." and then["calls"] == 2
    assert any("45.05" in m["content"] for m in brain.seen[0][1] if isinstance(m["content"], str))


def test_the_chats_own_sum_uses_the_calculator_too():
    brain = Ask([say("మొత్తం 275.5 కిలోలు.")], [use("calculate", rows=[ADD])], [say("మొత్తం 272 కిలోలు.")])
    assert es.turn("మొత్తం ఎంత?", ask=brain, language="Telugu", facts=FACTS) == "మొత్తం 272 కిలోలు."
    assert brain.forced == ["", "calculate", ""], "a total of its own head = it must use the calculator now"
    before = [{"role": "user", "text": f"మొత్తం ఎంత?\n{FACTS}"}, {"role": "assistant", "text": "మొత్తం 272 కిలోలు."}]
    brain = Ask([use("calculate", rows=[{"name": "bill", "sum": "272+123"}])], [say("₹395.")])
    assert es.turn("123 కలుపు", ask=brain, language="Telugu", before=before) == "₹395."
    assert "47.35" in brain.seen[0][1][0]["content"]
    assert es.turn("హలో", ask=Ask([use("leave")]), language="Telugu") is None
    assert es.turn("లెక్క", ask=Ask(*[[say("మొత్తం 999")]] * 5), language="Telugu") is None, "never a guessed total"


def test_paise_other_letters_and_the_ais_own_name():
    assert st._figures("మొత్తం 185338.86 రూపాయలు, ₹1,250.50, 300 రూపాయలు") == {185338.86, 1250.5, 300.0}
    assert st._foreign("மொத்த எடை 272 கிலோ.", "te") and not st._foreign("మొత్తం 272.", "te")
    brain = Ask([use("calculate", rows=[ADD])], [say("மொத்த எடை 272 கிலோ.")], [say("మొత్తం 272 కిలోలు.")])
    assert es.turn("motham entha", ask=brain, language="Telugu", script=st._SCRIPT["te"], facts=FACTS) == "మొత్తం 272 కిలోలు."
    assert es.chosen({"action": "calculate_sum"}, [es.CAPABILITY]) and not es.chosen({"action": "advise"}, [es.CAPABILITY])
    assert es.chosen({"action": "count_photo"}, [es.CAPABILITY], FACTS) and not es.chosen({"action": "count_photo"}, [es.CAPABILITY], "Shows: eggs")
    assert es.numbers("45,46 1,23,456.5") == {45.0, 46.0, 123456.5}


def test_a_right_sum_is_not_lost_for_its_letters():
    """Real model 2027-01-01: "motham weight entha" was answered in English letters four times, the sum was dropped and a guess came."""
    latin = [say("Motham weight 272 kilolu.")]
    ways = {"script": st._SCRIPT["te"], "language": "Telugu", "facts": FACTS}
    assert es.turn("motham entha", ask=Ask([use("calculate", rows=[ADD])], latin, [say("మొత్తం బరువు 272 కిలోలు.")]), **ways) == "మొత్తం బరువు 272 కిలోలు."
    assert es.turn("motham entha", ask=Ask([use("calculate", rows=[ADD])], latin, [say("మొత్తం బరువు 270 కిలోలు.")]), **ways) == "Motham weight 272 kilolu.", "another figure is never taken"
    # answered without the calculator and in other letters: it must work it out first
    assert es.turn("motham entha", ask=Ask([say("Motham cheppandi")], [use("calculate", rows=[ADD])], latin, [say("మొత్తం 272 కిలోలు.")]), **ways) == "మొత్తం 272 కిలోలు."


def test_a_long_list_is_not_cut_on_the_way():
    rows = " ; ".join(f"{n}) {40 + n / 100:.2f}" for n in range(1, 201))
    facts = attachment_facts("image", {"subject": "weights", "visible_text": rows})
    assert "200) 42.00" in facts and "200) 42.00" in es.cut(f"కలుపు\nAttachment facts: {facts}", 600)


class _Service:
    anthropic_api_key, anthropic_model = "k", "m"

    @staticmethod
    def attachment_facts_of(message):
        return message.partition(es.FACTS)[2].strip()


def test_the_route_gives_the_photo_to_the_sum(monkeypatch):
    from app.services import shopkeeper_talk

    brain = Ask([use("calculate", rows=[ADD])], [say("మొత్తం 272.")])
    monkeypatch.setattr(shopkeeper_talk, "asker", lambda _s: brain)
    assert route._sums_talk(_Service, "కలుపు", f"కలుపు\n{es.FACTS} {FACTS}", "te", []) == "మొత్తం 272."
    monkeypatch.setattr(shopkeeper_talk, "asker", lambda _s: Ask())
    assert route._sums_talk(_Service, "కలుపు", "కలుపు", "te", []) == "", "a failure leaves the chat to answer"


def test_the_next_words_after_a_sum_go_back_to_the_calculator(monkeypatch, tmp_path):
    from app.services import shopkeeper_talk

    kept = st.TalkStore(str(tmp_path / "t.db"))
    monkeypatch.setattr(route, "shop_talk_store", lambda _r: kept)
    monkeypatch.setattr(route, "_signed_user", lambda _r: OWNER)
    ask = Ask([use("calculate", rows=[ADD])], [say("మొత్తం 272.")], [use("calculate", rows=[{"name": "t", "sum": "272+123"}])], [say("మొత్తం 395.")], [use("leave")])
    monkeypatch.setattr(shopkeeper_talk, "asker", lambda _s: ask)
    first = [{"role": "user", "text": f"కలుపు\n{es.FACTS} {FACTS}"}]
    said = route._sums_talk(_Service, "కలుపు", first[0]["text"], "te", [], request=object())
    first.append({"role": "assistant", "text": said})
    assert route._sums_go_on(object(), _Service, "123 కలుపు", "123 కలుపు", "te", first) == "మొత్తం 395."
    assert route._sums_go_on(object(), _Service, "123 కలుపు", "123 కలుపు", "te", first) == "", "another line came in between: the AI reads it afresh"
    first += [{"role": "user", "text": "123 కలుపు"}, {"role": "assistant", "text": "మొత్తం 395."}]
    assert route._sums_go_on(object(), _Service, "ధన్యవాదాలు", "ధన్యవాదాలు", "te", first) == "" and not kept.get(OWNER + st.SUMS)


def test_the_ai_hands_a_sum_over_only_where_the_route_can_do_it():
    assert "sums: true" in es.prompt_block([es.CAPABILITY]) and not es.prompt_block(["chat_cards"])
    assert es.chosen({"sums": True}, [es.CAPABILITY]) and not es.chosen({"sums": True}, []) and not es.chosen({"sums": "no"}, [es.CAPABILITY])
