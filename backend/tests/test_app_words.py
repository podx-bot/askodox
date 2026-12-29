"""App words in every language (design docs/designs/app-words-every-language/)."""
import json
import pathlib
import subprocess
import sys

from fastapi.testclient import TestClient

from app.services import app_words
from app.services.app_words import AppWords, ok

ROOT = pathlib.Path(__file__).resolve().parents[2]
BRANDS = {"Galaxy Wearable", "Google Pay", "Bluetooth / USB"}  # names of other apps: written the same in every language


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
    monkeypatch.setattr(app_words, "checked", lambda lang: {})  # a language no person has read yet: the model writes it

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
    monkeypatch.setattr(app_words, "checked", lambda lang: {})
    w = AppWords(str(tmp_path / "w.db"), write_text=lambda p: "")
    assert w.fill("hi") == {"done": 0, "failed": 0}
    assert w.words("hi", start=False)["done"] == 0


def test_a_line_with_places_keeps_each_place():
    assert ok("Bill {0} is ready", "बिल {0} तैयार है")
    assert not ok("Bill {0} is ready", "बिल तैयार है")
    assert not ok("Found {n} options", "विकल्प मिले")


def test_read_lines_win_and_cost_nothing(tmp_path, monkeypatch):
    monkeypatch.setattr(app_words, "english", lambda: ["Yes", "Close"])
    monkeypatch.setattr(app_words, "checked", lambda lang: {"Yes": "हाँ", "Close": "बंद करें", "Gone": "x"})
    asked = []
    w = AppWords(str(tmp_path / "w.db"), write_text=lambda p: asked.append(p) or "")
    body = w.words("hi")
    assert body["words"] == {"Yes": "हाँ", "Close": "बंद करें"} and body["done"] == body["total"] == 2
    assert not asked and w.fill("hi") == {"done": 0, "failed": 0} and not asked


def test_a_corrected_line_reaches_a_phone_with_the_same_count(tmp_path, monkeypatch):
    monkeypatch.setattr(app_words, "english", lambda: ["Yes"])
    said = {"Yes": "हां"}
    monkeypatch.setattr(app_words, "checked", lambda lang: said)
    w = AppWords(str(tmp_path / "w.db"))
    mark = w.words("hi")["mark"]
    assert w.words("hi", have=1, mark=mark)["same"] is True
    said["Yes"] = "हाँ"
    assert w.words("hi", have=1, mark=mark)["words"] == {"Yes": "हाँ"}
    assert w.words("hi", have=1, mark="-")["words"] == {"Yes": "हाँ"}
    assert w.words("hi", have=1)["same"] is True  # an older app sends only the count


def test_every_read_list_covers_the_app_and_keeps_numbers_and_brands():
    lists = sorted(app_words.CHECKED.glob("*.json"))
    assert lists
    everything = app_words.english()
    for path in lists:
        said = json.loads(path.read_text(encoding="utf-8"))
        bad = [e for e, t in said.items() if e in everything and t != e and not ok(e, t)]
        same = [e for e, t in said.items() if t == e and len(e) > 9 and e not in BRANDS]  # only a brand or a unit may stay as it is
        assert not same, (path.name, same[:5])
        assert not bad, (path.name, bad[:5])
        if path.stem == "hi":  # every line of the app is read in Hindi: a new line needs its Hindi here
            missing = [e for e in everything if e not in said]
            assert not missing, (path.name, len(missing), missing[:5])
