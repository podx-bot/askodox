"""Rights help: right situation from the person's words, four sides, sections named, free (no AI)."""
from fastapi.testclient import TestClient

from app.services import law_library


def test_every_situation_has_four_sides_in_both_languages():
    for s in law_library.SITUATIONS:
        for side in law_library.SIDES:
            assert s[side], (s["id"], side)
            for p in s[side]:
                assert p["te"] and p["en"] and p["law"] and p["section"]
        assert s["te"] and s["en"] and s["words"]


def test_words_pick_the_situation_any_script():
    assert law_library.match("police stopped my bike and asking for licence") == "traffic_stop"
    assert law_library.match("ట్రాఫిక్ పోలీస్ హెల్మెట్ లేదని ఫైన్ వేశారు") == "traffic_stop"
    assert law_library.match("my brother was arrested last night") == "arrest"
    assert law_library.match("పోలీస్ స్టేషన్ లో ఫిర్యాదు తీసుకోవట్లేదు") == "fir"
    assert law_library.match("municipal officer came to seal my shop") == "officer_visit"
    assert law_library.match("what is the weather today") is None


def test_new_laws_named_not_old_ones():
    text = " ".join(p["law"] + " " + p["section"] for s in law_library.SITUATIONS for side in law_library.SIDES
                    for p in s[side])
    assert "IPC" not in text and "CrPC" not in text
    assert "BNSS" in text and "Bharatiya Nyaya Sanhita" in text


def test_prompt_block_only_when_matched():
    assert law_library.prompt_block("tell me a joke") == ""
    block = law_library.prompt_block("police arrested my friend, what are his rights")
    assert "LAW LIBRARY" in block and "Section 47" in block and "Never invent a section" in block


def test_route(tmp_path, monkeypatch):
    monkeypatch.setenv("PODX_DATABASE_PATH", str(tmp_path / "r.db"))
    from app.api.app_factory import create_app

    client = TestClient(create_app())
    got = client.post("/api/rights/help", json={"text": "ట్రాఫిక్ పోలీస్ చలాన్", "language": "te"}).json()
    assert got["matched"] and got["situation"] == "traffic_stop"
    assert [s["id"] for s in got["sides"]] == list(law_library.SIDES)
    assert got["sides"][0]["title"] == "మీ హక్కులు"
    assert any(h["number"] == "112" for h in got["help"])
    none = client.post("/api/rights/help", json={"text": "hello"}).json()
    assert none["matched"] is False and len(none["situations"]) == len(law_library.SITUATIONS)
    picked = client.post("/api/rights/help", json={"text": "", "situation": "fir"}).json()
    assert picked["situation"] == "fir"
    assert client.get("/api/rights/situations?language=te").json()["situations"][0]["title"]
