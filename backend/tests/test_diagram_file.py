"""Plan / layout / diagram pictures drawn from shapes (owner 2026-12-03: "house plan image ivvu" was refused)."""
from __future__ import annotations

import json

from app.services import diagram_file


def _writer(data):
    return lambda prompt: json.dumps(data)


PLAN = {"draw": True, "title": "ఇంటి ప్లాన్", "kind": "plan", "unit": "ft", "width": 30, "height": 40,
        "boxes": [{"label": "హాల్", "x": 0, "y": 0, "w": 16, "h": 14, "size": "16 x 14 ft", "color": "blue"},
                  {"label": "Kitchen", "x": 16, "y": 0, "w": 30, "h": 10},  # wider than the plot: clipped
                  {"label": "bad", "x": 5, "y": 5, "w": 0, "h": 3}],
        "marks": [{"label": "Door", "x": 8, "y": 99}], "north": "up"}


def test_wanted_needs_a_drawing_word_about_something_drawable():
    assert diagram_file.wanted("house plan image ivvu")
    assert diagram_file.wanted("ఇంటి ప్లాన్ బొమ్मా గీసి ఇవ్వు") or diagram_file.wanted("ఇంటి ప్లాన్ బొమ్మ గీసి ఇవ్వు")
    assert diagram_file.wanted("draw a flow chart of my order process")
    assert diagram_file.wanted("ippudu image ivvu", "30 x 40 house plan cheppu")  # plan was earlier in the talk
    assert not diagram_file.wanted("iphone 15 image chupinchu")
    assert not diagram_file.wanted("30 x 40 house plan cheppu")  # no picture asked: text answer only


def test_clean_clips_and_drops_bad_shapes():
    drawing = diagram_file.clean(PLAN)
    assert [b["label"] for b in drawing["boxes"]] == ["హాల్", "Kitchen"]
    assert drawing["boxes"][1]["w"] == 14  # clipped to the plot
    assert drawing["marks"][0]["y"] == 40
    assert diagram_file.clean({"draw": False}) is None
    assert diagram_file.clean({"boxes": []}) is None


def test_make_picture_stores_a_png_behind_a_token(tmp_path):
    db = str(tmp_path / "x.db")
    action = diagram_file.make_picture(_writer(PLAN), db, "http://api.example.com/", "house plan image", "", telugu=True)
    assert action["kind"] == "open_url" and action["label"] == "బొమ్మ చూడు"
    assert action["value"].startswith("https://api.example.com/api/in-app/files/png/")
    token = action["value"].rsplit("/", 1)[1]
    data = diagram_file.read(db, token)
    assert data[:8] == b"\x89PNG\r\n\x1a\n"
    assert diagram_file.read(db, "../etc/passwd") is None


def test_no_picture_when_the_model_says_it_is_not_drawable(tmp_path):
    db = str(tmp_path / "x.db")
    assert diagram_file.make_picture(_writer({"draw": False}), db, "http://x/", "my photo image", "") is None
    assert diagram_file.make_picture(None, db, "http://x/", "plan image", "") is None


def test_diagram_arrows_and_no_empty_band():
    drawing = diagram_file.clean({"kind": "diagram", "width": 100, "height": 100,
                                  "boxes": [{"label": "A", "x": 5, "y": 5, "w": 40, "h": 20},
                                            {"label": "B", "x": 55, "y": 5, "w": 40, "h": 20}],
                                  "arrows": [{"from": 0, "to": 1}, {"from": 0, "to": 7}]})
    assert drawing["height"] == 30 and len(drawing["arrows"]) == 1
    assert diagram_file.build_png(drawing)[:4] == b"\x89PNG"
