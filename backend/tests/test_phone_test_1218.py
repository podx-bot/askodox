"""Owner phone test 2026-12-18: a Telugu reader got English on the chat's pictures and cards."""
from app.services import explainer, intelligence_gate, smart_tricks


def test_the_scenes_script_is_read_from_the_scenes():
    assert explainer.scenes_script("1. వాన: మేఘం నుంచి నీటి చుక్కలు పడతాయి") == "Telugu"
    assert explainer.scenes_script("1. बारिश: बादल से बूँदें गिरती हैं") == "Devanagari (Hindi)"
    assert explainer.scenes_script("1. Rain: drops fall from the cloud") == ""


def test_an_english_label_on_a_telugu_picture_goes_but_a_formula_stays():
    assert explainer.label_in_script("Vapour", "Telugu") == ""
    assert explainer.label_in_script("Bigger drop", "Telugu") == ""
    assert explainer.label_in_script("ఆవిరి", "Telugu") == "ఆవిరి"
    assert explainer.label_in_script("H2O", "Telugu") == "H2O"
    assert explainer.label_in_script("CO₂", "Telugu") == "CO₂"
    assert explainer.label_in_script("LED బల్బు", "Telugu") == "LED బల్బు"
    assert explainer.label_in_script("Vapour", "") == "Vapour"


def test_the_picture_prompt_names_the_letters_and_labels_are_cleaned(tmp_path):
    prompts = []

    def writer(prompt):
        prompts.append(prompt)
        if "illustrator" in prompt:
            return ('{"setting": "outdoor", "scenes": [{"items": [{"k": "sun", "x": 15, "y": 20, "s": 14}, '
                    '{"k": "steam", "x": 40, "y": 40, "s": 20, "label": "Vapour"}, '
                    '{"k": "pic", "icon": "🌊", "x": 70, "y": 55, "s": 24, "label": "నది"}]}, '
                    '{"items": [{"k": "rain", "x": 50, "y": 40, "s": 40, "label": "Falls"}, '
                    '{"k": "pic", "icon": "🌳", "x": 20, "y": 55, "s": 20, "label": "చెట్టు"}]}]}')
        return "{}"

    reply = ("@@ ☀️ | ఎండ | ఎండకు నీరు ఆవిరిగా పైకి వెళ్తుంది.\n"
             "@@ 🌧️ | వాన | చుక్కలు బరువై వానగా కిందకు పడతాయి.")
    seen = []
    import app.services.scene_draw as scene_draw
    real_draw = scene_draw.draw

    def spy(items, setting, title, emoji):
        seen.append([it["label"] for it in items])
        return real_draw(items, setting, title, emoji)

    scene_draw.draw = spy
    try:
        story = explainer.pictures_for_story(writer, str(tmp_path / "db.sqlite"), "https://x", reply, "te")
    finally:
        scene_draw.draw = real_draw
    assert "Telugu letters" in prompts[0]
    assert story is not None and seen
    labels = [label for scene in seen for label in scene if label]
    assert "Vapour" not in labels and "Falls" not in labels
    assert "నది" in labels


def test_the_smart_trick_card_line_is_in_the_readers_language():
    te = intelligence_gate.build("కరెంట్ బిల్లు ఎలా తగ్గించుకోవాలి", "te-IN", info_card="smart_tricks")
    assert te["evidence_rule"] == smart_tricks.EVIDENCE_RULE_BY_LANGUAGE["te"]
    assert intelligence_gate.build("current bill how to cut", "en", info_card="smart_tricks")["evidence_rule"] == \
        smart_tricks.EVIDENCE_RULE
    # A language without its own line gets none, never the English one.
    assert intelligence_gate.build("மின் கட்டணம் குறைப்பது எப்படி", "ta", info_card="smart_tricks")["evidence_rule"] == ""


def test_both_answer_prompts_ask_for_concrete_words():
    import inspect
    from app.services import universal_ai_assistant_service as svc

    assert "never 'a few rupees'" in svc.CONCRETE_LANGUAGE_RULES
    assert inspect.getsource(svc).count("+ CONCRETE_LANGUAGE_RULES") == 2


def test_sums_are_worked_out_before_the_first_sentence():
    # Q37 family (2026-12-19 real model): a saree discount answer wrote "1,000" first and corrected itself to 960.
    from app.services import universal_ai_assistant_service as svc
    rule = svc.CONCRETE_LANGUAGE_RULES
    assert "BEFORE you write" in rule
    assert "FIRST sentence give the final figure" in rule
    assert "Never write a figure and correct it" in rule
