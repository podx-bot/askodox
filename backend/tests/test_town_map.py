"""The toy town of the app's delivery page (owner 2027-01-02, docs/designs/toy-town-map): the routes, and the page's own reader and way
finder on the made-up town of town_tiles.py (Node, no internet). The drawing itself: tool/town_map/look.py."""
import json
import os
import re
import shutil
import subprocess

import pytest
import town_tiles
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.services import live_map


@pytest.fixture()
def client():
    from app.api.routes.pos_delivery import router

    app = FastAPI()
    app.include_router(router)
    return TestClient(app)


def test_page_knows_nobody_and_loads_only_ours_and_the_free_map(client):
    page = client.get("/api/town-map?lat=16.3&token=x")
    rules = page.headers["content-security-policy"]
    assert page.status_code == 200 and "16.3" not in page.text and "{{" not in page.text
    assert "default-src 'none'" in rules and "script-src 'self'" in rules and "unsafe-eval" not in rules and "google" not in rules.lower()
    assert "OpenMapTiles" in page.text and "© OpenStreetMap" in page.text, "the map's makers are named on the map itself"
    script = re.search(r'src="(/api/town-map/[0-9a-f]{12}/)map\.js"', page.text).group(1)
    for name in live_map.TOWN_FILES:
        plain = client.get(script + name, headers={"accept-encoding": "identity"})
        small = client.get(script + name, headers={"accept-encoding": "gzip"})
        assert plain.status_code == 200 and small.headers["content-encoding"] == "gzip" and small.content == plain.content
        assert "immutable" in plain.headers["cache-control"]
        assert not re.search(r"https?://(?!www\.w3\.org|jcgt\.org|en\.wikipedia|github\.com)[a-z.]+\.[a-z]+/", plain.text if name != "three-lib.js" else ""), name
    assert client.get("/api/town-map/000000000000/map.js").status_code == 404
    assert client.get(script + "town-map.html").status_code == 404


def test_off_switches(client, monkeypatch):
    for switch in ("ASKODOX_TOWN_MAP", "ASKODOX_FREE_MAP"):
        monkeypatch.setenv(switch, "off")
        assert client.get("/api/town-map").status_code == 404
        monkeypatch.delenv(switch)


def test_log_takes_one_word_and_a_number_never_a_place(client, capsys):
    for what in ("ready-1840", "speed-42", "far", "16.36,80.84", "ready-1-2", "x" * 60):
        assert client.get(f"/api/town-map/said/{what}").status_code == 204
    out = [line for line in capsys.readouterr().out.splitlines() if "TOWN MAP" in line]
    assert out == ["ASKODOX TOWN MAP: ready-1840", "ASKODOX TOWN MAP: speed-42", "ASKODOX TOWN MAP: far"]


NODE = shutil.which("node")


def node(script: str):
    """The page's own modules, run as they are."""
    here = live_map.TOWN_DIR.replace("\\", "/")
    done = subprocess.run([NODE, "--input-type=module", "-e", script.replace("@/", f"file://{here}/")], capture_output=True, text=True, timeout=60)
    assert done.returncode == 0, done.stderr[-1500:]
    return json.loads(done.stdout)


@pytest.mark.skipif(NODE is None, reason="node is not here")
def test_reader_and_way_on_the_made_up_town(tmp_path):
    x, y = int(town_tiles._mx(town_tiles.AT[1]) * town_tiles.Z), int(town_tiles._my(town_tiles.AT[0]) * town_tiles.Z)
    path = tmp_path / "t.pbf"
    path.write_bytes(town_tiles.tile(x, y))
    got = node(f"""
      import fs from 'fs'; import {{ readTile }} from '@/tiles.js'; import {{ roadNet, quickest, smooth, whole }} from '@/ways.js';
      const raw = fs.readFileSync({json.dumps(str(path))}), t = readTile(raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.length), ['transportation', 'building', 'water']);
      const K = 2345, roads = t.transportation.flatMap(f => f.parts.map(p => ({{ k: f.tags.class, over: f.tags.brunnel || '', one: 0, p: p.map(q => [q[0] * K, q[1] * K]) }})));
      const w = quickest(roadNet(roads, [-1e6, -1e6, 1e6, 1e6]), [1000, 1000], [1500, 1600]), s = smooth(w);
      console.log(JSON.stringify({{ layers: Object.keys(t), houses: t.building.length, high: t.building[0].tags.render_height, m: whole(w), same: Math.abs(whole(w) - whole(s)) < 1, sec: w.sec.at(-1) }}));""")
    assert set(got["layers"]) == {"transportation", "building", "water"} and got["houses"] > 1000 and got["high"] in (5, 18)
    assert 1050 < got["m"] < 1400 and got["same"] and 100 < got["sec"] < 400, "along the streets, not through the houses"


@pytest.mark.skipif(NODE is None, reason="node is not here")
def test_ways_keep_the_rules_of_the_road():
    got = node("""
      import { roadNet, quickest, along, whole, RealPace } from '@/ways.js';
      const R = (k, p, over = '', one = 0) => ({ k, p, over, one }), box = [-1e4, -1e4, 1e4, 1e4], go = (roads, a, b, far) => { const w = quickest(roadNet(roads, box), a, b, far); return w && Math.round(whole(w)); };
      const pace = new RealPace(); for (let i = 0; i < 20; i++) pace.note(i * 12, i * 6); const slow = pace.factor; pace.forget();
      const halt = new RealPace(); for (let i = 0; i < 40; i++) halt.note(i * 12, 30);
      console.log(JSON.stringify({
        cross: go([R('minor', [[0, 0], [200, 0]]), R('minor', [[100, -100], [100, 100]])], [5, 3], [103, 90]),
        bridge: go([R('minor', [[0, 0], [200, 0]]), R('minor', [[100, -100], [100, 100]], 'bridge')], [5, 3], [103, 90], 50),
        over: go([R('minor', [[0, 0], [50, 0]]), R('minor', [[50, 0], [90, 0]], 'bridge'), R('minor', [[90, 0], [200, 0]])], [1, 0], [199, 0]),
        oneway: go([R('primary', [[0, 0], [100, 0]], '', -1), R('primary', [[0, 20], [100, 20]], '', 1), R('minor', [[0, 0], [0, 20]]), R('minor', [[100, 0], [100, 20]])], [1, 0], [99, 0]),
        only: go([R('primary', [[0, 0], [100, 0]], '', -1)], [10, 0], [90, 0]),
        island: go([R('minor', [[0, 2], [8, 2]]), R('minor', [[0, 20], [300, 20]])], [4, 1], [290, 20]),
        rail: go([R('rail', [[0, 0], [100, 0]])], [1, 0], [99, 0]),
        slow, kept: pace.factor, halt: halt.factor,
        loop: along({ p: [[0, 0], [100, 0], [100, 50], [0, 50], [0, 1]], m: [0, 100, 150, 250, 299] }, [2, 3], 5).at }));""")
    assert got["cross"] == 185 and got["bridge"] is None and got["over"] == 198, "a bridge meets the road only at its ends"
    assert got["oneway"] == 142 and got["only"] == 80, "one-way counts, but never leaves him without a way"
    assert got["island"] is not None and got["rail"] is None
    assert got["slow"] == got["kept"] > 1.4 and got["halt"] < 1.7, "a halt is not hours"
    assert got["loop"] < 20


def test_every_outside_address_stands_in_one_place():
    """tool/legal_ready.py reads hosts only in .py and .dart: the page itself may name none."""
    for name in (*live_map.TOWN_FILES[:-1], "town-map.html"):
        with open(os.path.join(live_map.TOWN_DIR, name), encoding="utf-8") as f:
            assert "https://" not in f.read(), name
