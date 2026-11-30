"""Camera Study (owner 2026-11-30): owner's OK first, recordings deleted after reading, proposal -> owner OK."""

import json
import os
import tempfile

import pytest

from app.services.camera_study import CameraStudy
from app.services.pos_store import PosError, PosStore


class FakeImages:
    def analyze_with_prompt(self, frames, prompt, **_):
        assert "NEVER identify" in prompt
        return {"kind_of_place": "tiffin centre", "items_seen": ["idli", "dosa"], "work_steps": ["pour batter"],
                "roles_seen": ["cook"], "counts": {"workers": 2}}, 1


@pytest.fixture()
def setup(tmp_path):
    db = str(tmp_path / "t.db")
    store = PosStore(db)
    shop = store.create_business("owner-1", {"name": "Tiffin", "state_code": "37"})
    sent = []
    cs = CameraStudy(db, store, notify=lambda *a, **k: sent.append(a),
                     ffmpeg=lambda: "x")
    return cs, store, shop["id"], sent


def _clip():
    fd, path = tempfile.mkstemp(suffix=".mp4")
    os.write(fd, b"video")
    os.close(fd)
    return path


def test_staff_ask_waits_for_owner_and_video_is_deleted(setup, monkeypatch):
    cs, store, shop, sent = setup
    monkeypatch.setattr("app.services.camera_study.frames_from_video", lambda *a, **k: [(b"j", "image/jpeg")])
    study = cs.staff_ask(shop, "staff-7")
    assert study["status"] == "waiting_owner" and "code" not in study and sent
    path = _clip()
    with pytest.raises(PosError):
        cs.add_clip(study["id"], path, FakeImages())
    assert not os.path.exists(path), "the recording is deleted even when refused"
    with pytest.raises(PosError):
        cs.owner_decide(shop, "someone-else", study["id"], True)
    opened = cs.owner_decide(shop, "owner-1", study["id"], True)
    assert opened["status"] == "open" and len(opened["code"]) == 6
    assert cs.by_code(opened["code"]) == study["id"]
    path = _clip()
    out = cs.add_clip(study["id"], path, FakeImages())
    assert out["clips"] == 1 and not os.path.exists(path)


def test_proposal_routes_and_owner_apply(setup, monkeypatch):
    cs, store, shop, _ = setup
    monkeypatch.setattr("app.services.camera_study.frames_from_video", lambda *a, **k: [(b"j", "image/jpeg")])
    study = cs.owner_start(shop, "owner-1")
    cs.add_clip(study["id"], _clip(), FakeImages())
    writer = lambda prompt: json.dumps({"summary": "s", "parts": [{"key": "items", "title": "Menu", "items": ["idli"]},
                                                                  {"key": "hack", "title": "x"}],
                                        "questions": ["Idli price?"]})
    proposal = cs.propose(study["id"], writer)
    assert [p["key"] for p in proposal["parts"]] == ["items"]
    assert proposal["parts"][0]["route"] == f"/desk/{shop}/menu"
    done = cs.owner_apply(shop, "owner-1", study["id"], {"0": "Rs 10"})
    assert done["status"] == "applied" and "code" not in done
    assert cs.for_shop(shop, "owner-1")["studies"][0]["answers"] == {"0": "Rs 10"}
