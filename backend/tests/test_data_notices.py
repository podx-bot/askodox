"""DPDP one-line notes (owner 2026-12-01): one registry, short in the app, full in the Privacy Center."""
import re
from pathlib import Path

from fastapi.testclient import TestClient

from app.api.app_factory import create_app
from app.services import data_notices

ROOT = Path(__file__).resolve().parents[2]
DART = ROOT / "lib/features/privacy/domain/data_notes.dart"


def test_every_item_has_every_field_in_both_languages():
    ids = [item["id"] for item in data_notices.ITEMS]
    assert len(ids) == len(set(ids))
    for item in data_notices.ITEMS:
        for key in ("title", "short", "why", "kept", "shared"):
            assert item[key]["en"].strip() and item[key]["te"].strip(), (item["id"], key)
        # One line on a phone.
        assert len(item["short"]["en"]) <= 90, item["id"]


def test_app_copy_matches_backend_short_lines():
    text = DART.read_text(encoding="utf-8")
    found = re.findall(r"'(\w+)': \(\s*'([^']*)',\s*'([^']*)',?\s*\)", text)
    pairs = {key: (en, te) for key, en, te in found}
    backend = {item["id"]: (item["short"]["en"], item["short"]["te"]) for item in data_notices.ITEMS}
    assert pairs == backend


def test_route_is_public_and_follows_language():
    client = TestClient(create_app())
    te = client.get("/api/privacy/notices", params={"language": "te"})
    assert te.status_code == 200
    body = te.json()
    assert body["language"] == "te" and body["policy_url"].startswith("https://")
    assert {row["id"] for row in body["items"]} == {i["id"] for i in data_notices.ITEMS}
    assert all(set(row) >= {"id", "title", "short", "why", "kept", "shared"} for row in body["items"])
    en = client.get("/api/privacy/notices").json()
    assert en["language"] == "en" and en["items"][0]["short"] == data_notices.ITEMS[0]["short"]["en"]


def test_voice_note_stays_true_transcribe_route_keeps_no_audio():
    # The note says ASKODOX does not keep the audio: the route must never write the upload anywhere.
    src = (ROOT / "backend/app/api/routes/in_app_assistant.py").read_text(encoding="utf-8")
    start = src.index("async def transcribe_in_app_voice")
    body = src[start:src.index("\n@router", start)]
    assert "open(" not in body and "write_bytes" not in body and ".save(" not in body
