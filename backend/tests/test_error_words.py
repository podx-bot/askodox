"""Every server error sentence has Telugu (owner 2026-12-04: Telugu screens showed English server words)."""
from __future__ import annotations

import ast
import re
from pathlib import Path

from fastapi import FastAPI, HTTPException
from fastapi.testclient import TestClient

from app.services import error_words

APP_DIR = Path(__file__).resolve().parents[1] / "app"
TELUGU = re.compile("[ఀ-౿]")


def _pos_error_sentences():
    found = {}
    for path in sorted(APP_DIR.rglob("*.py")):
        try:
            tree = ast.parse(path.read_text(encoding="utf-8"))
        except SyntaxError:
            continue
        for node in ast.walk(tree):
            if not isinstance(node, ast.Call) or len(node.args) < 3:
                continue
            name = getattr(node.func, "id", getattr(node.func, "attr", None))
            if name != "PosError":
                continue
            message = node.args[2]
            if isinstance(message, ast.Constant) and isinstance(message.value, str):
                found.setdefault(message.value, f"{path.name}:{node.lineno}")
            elif isinstance(message, ast.JoinedStr):
                skeleton = "".join(part.value if isinstance(part, ast.Constant) else "{}" for part in message.values)
                found.setdefault(skeleton, f"{path.name}:{node.lineno}")
    return found


def test_every_pos_error_sentence_has_telugu():
    table = error_words.table()
    missing = [f"{where}: {sentence!r}" for sentence, where in _pos_error_sentences().items()
               if not TELUGU.search(sentence) and sentence not in table]
    assert not missing, ("Add the Telugu for these PosError sentences to backend/app/services/error_words_te.json "
                         "(values = {} in the key, {0} {1} in the Telugu):\n" + "\n".join(missing))


def test_telugu_keeps_every_value_slot():
    for english, telugu in error_words.table().items():
        slots = sorted({int(n) for n in re.findall(r"\{(\d+)\}", telugu)})
        assert slots == list(range(english.count("{}"))), english
        assert TELUGU.search(telugu), english


def test_plain_and_valued_sentences():
    assert error_words.telugu("Choose the date.") == "తేదీ ఎంచుకోండి."
    assert error_words.telugu("Your role (cashier) cannot bill.") == "మీ పాత్ర (cashier) బిల్ చేయలేదు."
    # The specific skeleton wins over the catch-all "Line {}: {}".
    assert error_words.telugu("Line 3: item not found.") == "లైన్ 3: ఐటమ్ కనబడలేదు."
    # Word order may change in Telugu.
    assert error_words.telugu("How many pieces are in one box?") == "ఒక box లో ఎన్ని pieces ఉంటాయి?"
    assert error_words.telugu("Something nobody wrote.") == ""
    assert error_words.telugu("మీ పేరు రాయండి.") == ""  # already Telugu
    assert error_words.telugu(None) == ""


def test_every_http_error_gets_message_te_once():
    app = FastAPI()
    error_words.install(app)

    @app.get("/known")
    def known():
        raise HTTPException(status_code=400, detail={"code": "date", "message": "Choose the date.", "x": 1})

    @app.get("/unknown")
    def unknown():
        raise HTTPException(status_code=409, detail={"code": "c", "message": "Not in the table."})

    @app.get("/plain")
    def plain():
        raise HTTPException(status_code=403, detail="Forbidden")

    client = TestClient(app)
    body = client.get("/known").json()["detail"]
    assert body == {"code": "date", "message": "Choose the date.", "x": 1, "message_te": "తేదీ ఎంచుకోండి."}
    assert client.get("/known").status_code == 400
    assert "message_te" not in client.get("/unknown").json()["detail"]
    assert client.get("/plain").json() == {"detail": "Forbidden"}
    assert client.get("/no-such-route").status_code == 404
