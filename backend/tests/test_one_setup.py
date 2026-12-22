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
