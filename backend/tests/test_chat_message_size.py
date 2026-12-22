"""Owner phone 2026-12-22: "talk to Customer Care" carries the app's screen list; it was refused (422), so no answer."""
import pytest
from pydantic import ValidationError

from app.api.routes.in_app_assistant import MAX_CHAT_MESSAGE, AssistantRequest


def test_the_care_message_of_installed_phones_is_taken():
    said = "నేను కస్టమర్ కేర్‌తో మాట్లాడాలి\n" + "x" * 7500
    assert AssistantRequest(message=said).message == said


def test_the_app_stays_under_the_server_limit():
    import re
    from pathlib import Path

    care = (Path(__file__).resolve().parents[2] / "lib/features/home/domain/app_care.dart").read_text(encoding="utf-8")
    assert int(re.search(r"askodoxAiMessageMax = (\d+)", care).group(1)) < MAX_CHAT_MESSAGE
    with pytest.raises(ValidationError):
        AssistantRequest(message="x" * (MAX_CHAT_MESSAGE + 1))
