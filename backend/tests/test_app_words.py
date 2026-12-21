"""App words in every language (design docs/designs/app-words-every-language/)."""
import json
import pathlib
import subprocess
import sys

from fastapi.testclient import TestClient

from app.services import app_words
from app.services.app_words import AppWords, ok

ROOT = pathlib.Path(__file__).resolve().parents[2]


def test_allow_list_is_up_to_date_with_the_app_code():
    r = subprocess.run([sys.executable, str(ROOT / "tool/app_words.py"), "--check"], capture_output=True, text=True)
    assert r.returncode == 0, r.stdout


def test_a_translation_that_loses_a_number_or_brand_word_is_refused():
    assert ok("Pay ₹40 by UPI", "UPI से ₹40 दें")
    assert ok("Pay ₹40 by UPI", "UPI से ₹४० दें")  # native digits keep the number
    assert not ok("Pay ₹40 by UPI", "UPI से पैसे दें")
    assert not ok("Open ASKODOX", "खोलें")
    assert not ok("Yes", "")


def test_fill_keeps_good_lines_and_marks_bad_ones(tmp_path, monkeypatch):
    monkeypatch.setattr(app_words, "english", lambda: ["Yes", "Pay ₹40 by UPI"])

    def fake(prompt):
        lines = json.loads(prompt[prompt.index("\n[") + 1:])
        return json.dumps(["हाँ" if l == "Yes" else "पैसे दें" for l in lines], ensure_ascii=False)

    w = AppWords(str(tmp_path / "w.db"), write_text=fake)
    assert w.fill("hi") == {"done": 1, "failed": 1}
    body = w.words("hi", start=False)
    assert body["words"] == {"Yes": "हाँ"} and body["done"] == 2 and body["total"] == 2


def test_route_refuses_telugu_english_and_unknown(tmp_path, monkeypatch):
    from app.api.app_factory import create_app

    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "r.db"))
    client = TestClient(create_app())
    for lang in ("te", "en", "xx"):
        assert client.get(f"/api/app-words/{lang}").status_code == 404
    r = client.get("/api/app-words/hi")
    assert r.status_code == 200 and r.json()["total"] > 1000


def test_model_down_marks_nothing_failed(tmp_path, monkeypatch):
    monkeypatch.setattr(app_words, "english", lambda: ["Yes"])
    w = AppWords(str(tmp_path / "w.db"), write_text=lambda p: "")
    assert w.fill("hi") == {"done": 0, "failed": 0}
    assert w.words("hi", start=False)["done"] == 0
