"""Guard: no code default may name an OpenAI model that OpenAI has shut down (owner 2026-12-22: gpt-5 was shut down on
2026-12-11 and every OpenAI fallback answered 404 until this was caught). See app/services/openai_models.py."""
import re
from pathlib import Path

from app.core.settings import load_settings
from app.services import openai_models

APP = Path(__file__).resolve().parents[1] / "app"


def _quoted_ids(text: str) -> set[str]:
    return set(re.findall(r"[\"']((?:gpt|o[0-9]|tts|whisper|dall-e)[A-Za-z0-9.\-]*)[\"']", text))


def _is_retired(model: str) -> bool:
    for old in openai_models.RETIRED:
        # exact id, or a dated snapshot of it (gpt-5-2025-08-07); gpt-5.4 / gpt-image-2.5-sunburst are other models
        if model == old or re.fullmatch(re.escape(old) + r"-\d{4}-\d{2}-\d{2}", model):
            return True
    return False


def test_default_model_is_not_retired():
    assert not _is_retired(openai_models.TEXT_MODEL)


def test_no_app_code_names_a_retired_openai_model():
    found = []
    for path in APP.rglob("*.py"):
        if path.name == "openai_models.py":
            continue
        text = path.read_text(encoding="utf-8")
        for model in _quoted_ids(text):
            # the usage meter keeps old price rows so past usage rows still get a price
            if _is_retired(model) and path.name != "ai_usage_meter.py":
                found.append(f"{path.relative_to(APP)}: {model}")
    assert not found, "retired OpenAI model ids in code defaults: " + ", ".join(sorted(found))


def test_settings_default_to_the_current_model(monkeypatch):
    monkeypatch.delenv("OPENAI_TEXT_MODEL", raising=False)
    monkeypatch.delenv("OPENAI_VISION_MODEL", raising=False)
    s = load_settings()
    assert s.openai_text_model == openai_models.TEXT_MODEL
    assert s.openai_vision_model == openai_models.TEXT_MODEL
