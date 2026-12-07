"""Reel Machine (owner 2026-12-07): every business kind and a person without a shop gets a filled setup; schedule ->
made overnight -> pushed at the hour -> yes (charged only now, free reels first) / no (a new version, max 3) / stop
(skip or pause); prices only from records, never a number or claim from the model; regulated kinds without prices;
liquor never shown; unanswered days pause; files private; account deletion; HTTP routes owner-only."""
import io
import json
import os
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.services import business_kit, rate_limit
from app.services import reel_machine as rm
from app.services.pos_store import PosStore
from app.services.reel_machine import ReelError, ReelMachine, clean_line, festival_ahead, price_label
from app.services.session_tokens import issue_token
from app.services.shop_follows import ShopFollows

OWNER = "app-phone-9400000001"
# 01:30 IST on Tue 8 Dec 2026 (made overnight), then the clock moves.
NIGHT = datetime(2026, 12, 7, 20, 0, tzinfo=timezone.utc)


def _photo() -> bytes:
    from PIL import Image

    buf = io.BytesIO()
    Image.new("RGB", (200, 200), (200, 120, 60)).save(buf, "JPEG")
    return buf.getvalue()


class FakeRender:
    def __init__(self, ok=True):
        self.ok = ok
        self.specs = []

    def __call__(self, spec):
        self.specs.append(spec)
        if not self.ok:
            return {"ok": False, "reason": "ffmpeg_error"}
        with open(spec["out"], "wb") as handle:
            handle.write(b"\x00\x00\x00\x18ftypmp42")
        with open(spec["poster"], "wb") as handle:
            handle.write(b"\xff\xd8\xff")
        return {"ok": True, "seconds": 30.0, "voice": bool(spec.get("audio"))}


class FakeCredits:
    def __init__(self, rate=0, balance=10_000):
        self.rate, self.balance, self.refs = rate, balance, []

    def price(self, feature):
        assert feature == "reel"
        return self.rate

    def reserve(self, user, feature, ref):
        from app.services.ai_credits import CreditsError

        if self.rate <= 0:
            return {"charged": False, "paise": 0}
        if ref in self.refs:
            return {"charged": True, "paise": self.rate, "repeat": True}
        if self.balance < self.rate:
            raise CreditsError("insufficient", 402)
        self.balance -= self.rate
        self.refs.append(ref)
        return {"charged": True, "paise": self.rate}


def _shop(db, *, category="meat_fish", sub="chicken", offer="", items=(("Country chicken", "నాటు కోడి", "kg", 28000),),
          photo=True, name="Sri Lakshmi Chicken"):
    store = PosStore(db)
    biz = store.create_business(OWNER, {"name": name, "state_code": "37"})["id"]
    ids = []
    for en, te, unit, price in items:
        p = store.add_product(biz, OWNER, {"name": en, "name_te": te, "unit": unit, "price_paise": price})
        ids.append(p["id"])
        if photo:
            with store._connect() as conn:
                conn.execute("INSERT INTO pos_product_photos (business_id, product_id, image, mime, updated_at)"
                             " VALUES (?,?,?,?,?)", (biz, p["id"], _photo(), "image/jpeg", "x"))
    if category:
        ShopFollows(db).save_profile(biz, OWNER, {"category": category, "subcategory": sub, "description": "x",
                                                  "address": "Vuyyuru", "hours": "6am-9pm", "offers": offer})
    return store, biz, ids


def _machine(db, tmp_path, *, clock, model=None, credits=None, render=None, pushes=None, setting=None):
    pushes = pushes if pushes is not None else []
    return ReelMachine(db, files_dir=str(tmp_path / "reels"), clock=lambda: clock[0], write_text=model,
                       voice=lambda text, lang: b"ID3fake", render=render or FakeRender(),
                       credits=credits or FakeCredits(), background=False,
                       notify=lambda user, **kw: pushes.append((user, kw)) or 1,
                       setting=setting or (lambda key, default: default))


def _model(reply):
    seen = []

    def write_text(prompt):
        seen.append(prompt)
        return reply if isinstance(reply, str) else json.dumps(reply, ensure_ascii=False)

    return write_text, seen


# ------------------------------------------------------------------ truth --
def test_clean_line_drops_numbers_links_claims_but_keeps_the_owners_own_words():
    assert clean_line("Only 2 left, hurry! Fresh chicken every morning.") == "Fresh chicken every morning."
    assert clean_line("రెండు కిలోలు తీసుకోండి. తాజా చికెన్ రెడీ.") == "తాజా చికెన్ రెడీ."
    assert clean_line("Call 9876543210 or visit www.x.com. Come today.") == "Come today."
    assert clean_line("Best chicken in town") == "chicken in town"
    assert clean_line("బెస్ట్ ఆఫర్ మీకోసం", allowed="ఆఫర్ ఉంది") == "ఆఫర్ మీకోసం"
    assert clean_line("Price is ౨౦౦ now. See you.") == "See you.", "native digits count as numbers"
    assert clean_line("[cheerfully] Come over") == "Come over", "audio tags never reach a reel"
    assert len(clean_line(" ".join(["word"] * 40)).split()) == rm.MAX_SAY_WORDS


def test_price_label_from_the_record_with_unit_and_gst():
    assert price_label(28000, "kg", True) == "₹280 / kg"
    assert price_label(12550, "pcs", False) == "₹125.50 +GST"
    assert price_label(0, "kg", True) == ""


def test_festival_data_is_sorted_future_and_checked():
    dates = [f["date"] for f in rm.FESTIVALS]
    assert dates == sorted(dates) and len(set(f["key"] for f in rm.FESTIVALS)) == len(rm.FESTIVALS)
    for f in rm.FESTIVALS:
        assert f["te"] and f["en"] and f["hi"]
    assert festival_ahead(datetime(2027, 1, 13).date())["key"] in ("bhogi_2027", "sankranti_2027")
    assert festival_ahead(datetime(2027, 2, 10).date()) is None
    assert rm.festival_list_ends() >= "2027-12-01"


# ----------------------------------------------------------------- setup --
def test_every_business_kind_gets_a_filled_setup_and_regulated_kinds_show_no_price(tmp_path):
    clock = [NIGHT]
    for cat in business_kit.DEFAULT_CATEGORIES:
        sub = cat["subs"][0]["key"]
        db = str(tmp_path / f"{cat['key']}.db")
        _store, biz, _ids = _shop(db, category=cat["key"], sub=sub, items=(("Item one", "", "pcs", 15000),))
        m = _machine(db, tmp_path, clock=clock)
        scope = m.scope_biz(biz)
        setup = m.setup_guess(scope, "te")
        assert setup["often"] in rm.OFTEN and setup["hour"] in rm.HOURS and setup["language"] == "te"
        assert setup["topics"] and setup["say"]["te"] and setup["cost"]["line"], cat["key"]
        assert setup["chips"] and not setup["needs_photo"]
        facts = m.facts(scope)
        row = {"id": "x", "scope": scope, "day": "2026-12-08", "kind": "scheduled", "version": 1, "language": "te",
               "delta": "{}"}
        plan = m.plan(row)
        prices = [s.get("price") for s in plan["scenes"] if s.get("price")]
        if facts["regulated"]:
            assert not prices, f"{cat['key']}: a regulated kind never shows a price"
            assert not setup["festivals"]
        else:
            assert prices == ["₹150"], cat["key"]
        assert plan["scenes"][0]["kind"] == "hook" and plan["scenes"][-1]["kind"] == "end"
    regulated = {"health", "finance", "real_estate", "jewellery"}
    for cat in regulated:
        db = str(tmp_path / f"{cat}.db")
        m = _machine(db, tmp_path, clock=clock)
        biz = PosStore(db)._connect().execute("SELECT id FROM pos_businesses").fetchone()[0]
        assert m.facts(m.scope_biz(biz))["regulated"], cat


def test_a_person_without_a_shop_uses_only_confirmed_lines(tmp_path):
    db = str(tmp_path / "a.db")
    from app.services import memory_facts

    clock = [NIGHT]
    m = _machine(db, tmp_path, clock=clock)
    memory_facts.save(db, OWNER, [{"kind": "work", "label": "Work", "value": "electrician"},
                                  {"kind": "family", "label": "Family", "value": "two kids"}])
    scope = m.scope_me(OWNER)
    setup = m.setup_guess(scope, "en")
    assert setup["topics"] == ["electrician"], "family facts never go into a public reel"
    assert setup["needs_photo"]
    m.save_schedule(scope, OWNER, setup)
    plan = m.plan({"id": "x", "scope": scope, "day": "2026-12-08", "kind": "scheduled", "version": 1,
                   "language": "en", "delta": "{}"})
    steps = [s for s in plan["scenes"] if s["kind"] == "steps"]
    assert steps and steps[0]["steps"] == ["electrician"]
    assert all("two kids" not in json.dumps(s) for s in plan["scenes"])
    assert "Call me" in plan["cta"]


def test_setup_change_by_words_without_a_model(tmp_path):
    db = str(tmp_path / "a.db")
    _s, biz, _i = _shop(db)
    m = _machine(db, tmp_path, clock=[NIGHT])
    scope = m.scope_biz(biz)
    setup = m.setup_guess(scope, "te")
    changed = m.setup_change(scope, setup, "వారానికి ఒకటి 8 గంటలకి English లో మాట లేకుండా")
    assert (changed["often"], changed["hour"], changed["language"], changed["voice"]) == ("weekly", 8, "en", False)
    assert "4" in changed["cost"]["en"] or "Free" in changed["cost"]["en"]


def test_cost_line_shows_the_month_before_the_first_yes():
    line = rm.cost_lines("daily", 4, 200, "en")["en"]
    assert "30 reels" in line and "first 4" in line and "₹2" in line and "₹52" in line
    assert "Free right now" in rm.cost_lines("daily", 4, 0, "en")["en"]


# --------------------------------------------------------------- the day --
def test_schedule_made_overnight_pushed_at_the_hour_then_yes_no_stop(tmp_path):
    db = str(tmp_path / "a.db")
    _s, biz, ids = _shop(db, offer="2 kg పైన 5% తగ్గింపు")
    clock, pushes = [NIGHT], []
    model, seen = _model({"hook": "Only 2 left hurry", "say_hook": "ఈరోజు 2 కిలోలు. తాజా చికెన్ రెడీ.",
                          "say_product": "ధర ₹250 మాత్రమే. రుచి చూడండి.", "say_end": "రండి.",
                          "steps": ["a", "b", "c"]})
    render = FakeRender()
    m = _machine(db, tmp_path, clock=clock, model=model, render=render, pushes=pushes)
    scope = m.scope_biz(biz)
    m.save_schedule(scope, OWNER, m.setup_guess(scope, "te"), business_id=biz)
    out = m.tick()
    assert out["made"] >= 1 and out["pushed"] == 0, "made at night, never pushed before the hour"
    assert m.tick()["made"] == 0, "one scheduled reel a day"
    view = m.overview(scope, "te")
    today = view["today"]
    assert today["state"] == "ready" and today["has_video"] and today["redo_left"] == rm.MAX_REDOS
    script = json.loads(m._connect().execute("SELECT script FROM reels WHERE id=?", (today["id"],)).fetchone()[0])
    said = json.dumps(script, ensure_ascii=False)
    assert "₹250" not in said and "Only 2 left" not in said, "the model's price / pressure never reaches a reel"
    product = next(s for s in script["scenes"] if s["kind"] == "product")
    assert product["price"] == "₹280 / kg", "the price is the record's"
    assert any(s["kind"] == "offer" and s["say"] == "2 kg పైన 5% తగ్గింపు" for s in script["scenes"])
    assert "never write ANY number" in seen[0]

    clock[0] = NIGHT + timedelta(hours=6)  # 07:30 IST
    assert m.tick()["pushed"] == 1
    assert pushes[0][1]["route"] == f"/pos/{biz}/reels" and pushes[0][1]["event_key"].startswith("reel_ready:")
    assert m.tick()["pushed"] == 0, "one push a day"

    ask = m.choose(scope, OWNER, today["id"], "stop")
    assert ask["modes"] == ["today", "daily"], "stop first asks: only this one, or every day?"
    redo = m.choose(scope, OWNER, today["id"], "no", change="వేరే వస్తువు")
    assert redo["delta"]["topic"] == "other_product"
    new = m.overview(scope, "te")["today"]
    assert new["version"] == 2 and new["state"] == "ready" and new["redo_left"] == rm.MAX_REDOS - 1
    with pytest.raises(ReelError) as err:
        m.choose(scope, OWNER, today["id"], "yes")
    assert err.value.code == "not_ready", "a replaced version can never be approved"
    yes = m.choose(scope, OWNER, new["id"], "yes")
    assert yes["state"] == "approved" and yes["free"] and yes["charged_paise"] == 0
    assert m.choose(scope, OWNER, new["id"], "yes")["repeat"], "yes again never charges twice"
    assert m.shared(scope, new["id"], "whatsapp")["shared_count"] == 1
    assert m.free_left(scope) == m.free_per_month() - 1
    assert m.file_of(scope, new["id"]).endswith(".mp4")
    creations = m._connect().execute("SELECT kind, source FROM business_creations").fetchall()
    assert [tuple(r) for r in creations] == [("reel_script", "reel_machine")], "kept in My Creations"


def test_redo_limit_then_keep_or_stop(tmp_path):
    db = str(tmp_path / "a.db")
    _s, biz, _ = _shop(db, items=(("A", "", "pcs", 1000), ("B", "", "pcs", 2000)))
    m = _machine(db, tmp_path, clock=[NIGHT])
    scope = m.scope_biz(biz)
    m.save_schedule(scope, OWNER, m.setup_guess(scope, "en"), business_id=biz)
    m.tick()
    for _ in range(rm.MAX_REDOS):
        card = m.overview(scope, "en")["today"]
        m.choose(scope, OWNER, card["id"], "no", change="")
    card = m.overview(scope, "en")["today"]
    assert card["redo_left"] == 0
    with pytest.raises(ReelError) as err:
        m.choose(scope, OWNER, card["id"], "no", change="shorter")
    assert err.value.code == "redo_limit"
    out = m.choose(scope, OWNER, card["id"], "stop", stop="daily")
    assert out["state"] == "skipped" and m.overview(scope, "en")["schedule"]["state"] == "paused"
    assert m.tick()["made"] == 0, "a paused schedule makes nothing"


def test_charged_only_on_yes_after_the_free_reels(tmp_path):
    db = str(tmp_path / "a.db")
    _s, biz, _ = _shop(db)
    clock = [NIGHT]
    credits = FakeCredits(rate=300, balance=500)
    m = _machine(db, tmp_path, clock=clock, credits=credits, setting=lambda key, default: 1 if key == "reel.free_per_month" else default)
    scope = m.scope_biz(biz)
    m.save_schedule(scope, OWNER, m.setup_guess(scope, "en"), business_id=biz)
    m.tick()
    first = m.overview(scope, "en")["today"]
    assert credits.refs == [], "making a reel costs the owner nothing"
    assert "free" in first["yes_label"]["en"]
    assert m.choose(scope, OWNER, first["id"], "yes")["charged_paise"] == 0
    clock[0] = NIGHT + timedelta(days=1)
    m.tick()
    second = m.overview(scope, "en")["today"]
    assert "₹3" in second["yes_label"]["en"], "the price is on the yes button before the tap"
    assert m.choose(scope, OWNER, second["id"], "yes")["charged_paise"] == 300
    clock[0] = NIGHT + timedelta(days=2)
    m.tick()
    third = m.overview(scope, "en")["today"]
    with pytest.raises(ReelError) as err:
        m.choose(scope, OWNER, third["id"], "yes")
    assert err.value.status == 402 and m.overview(scope, "en")["today"]["state"] == "ready", "nothing lost"


def test_unanswered_days_are_skipped_then_paused(tmp_path):
    db = str(tmp_path / "a.db")
    _s, biz, _ = _shop(db)
    clock, pushes = [NIGHT], []
    m = _machine(db, tmp_path, clock=clock, pushes=pushes)
    scope = m.scope_biz(biz)
    m.save_schedule(scope, OWNER, m.setup_guess(scope, "te"), business_id=biz)
    for day in range(rm.UNANSWERED_PAUSE + 1):
        clock[0] = NIGHT + timedelta(days=day)
        m.tick()
    view = m.overview(scope, "te")
    assert view["schedule"]["state"] == "paused" and view["schedule"]["paused_reason"] == "unanswered"
    assert any(p[1]["event_key"].startswith("reel_paused:") for p in pushes)
    states = {r[0] for r in m._connect().execute("SELECT state FROM reels WHERE day < ?", ("2026-12-11",))}
    assert "skipped" in states and "ready" not in states


def test_liquor_never_shown_and_unsellable_items_left_out(tmp_path):
    db = str(tmp_path / "a.db")
    store, biz, ids = _shop(db, category="grocery", sub="kirana",
                            items=(("Kingfisher Beer", "", "pcs", 15000), ("Rice", "బియ్యం", "kg", 6000),
                                   ("Sugar", "", "kg", 4500)))
    with store._connect() as conn:
        conn.execute("UPDATE pos_products SET buy_only = 1 WHERE id = ?", (ids[2],))
    m = _machine(db, tmp_path, clock=[NIGHT])
    names = [p["name"] for p in m.facts(m.scope_biz(biz))["products"]]
    assert names == ["Rice"]


def test_festival_and_offer_triggers_once_and_stop_extra(tmp_path):
    db = str(tmp_path / "a.db")
    _s, biz, _ = _shop(db, offer="Sankranti special")
    clock = [datetime(2027, 1, 12, 20, 0, tzinfo=timezone.utc)]  # 01:30 IST 13 Jan (Bhogi tomorrow)
    m = _machine(db, tmp_path, clock=clock)
    scope = m.scope_biz(biz)
    m.save_schedule(scope, OWNER, m.setup_guess(scope, "te"), business_id=biz)
    m.tick()
    extra = m.overview(scope, "te")["extra"]
    assert extra and extra["kind"] == "festival"
    ask = m.choose(scope, OWNER, extra["id"], "stop")
    assert ask["modes"] == ["today", "extra"]
    m.choose(scope, OWNER, extra["id"], "stop", stop="extra")
    clock[0] += timedelta(days=1)
    m.tick()
    assert m.overview(scope, "te")["extra"] is None, "no more extra reels after stop"
    assert m.overview(scope, "te")["schedule"]["state"] == "active", "the daily reel goes on"


def test_failed_render_retries_once_then_asks(tmp_path):
    db = str(tmp_path / "a.db")
    _s, biz, _ = _shop(db)
    render = FakeRender(ok=False)
    m = _machine(db, tmp_path, clock=[NIGHT], render=render)
    scope = m.scope_biz(biz)
    m.save_schedule(scope, OWNER, m.setup_guess(scope, "te"), business_id=biz)
    m.tick()
    card = m.overview(scope, "te")["today"]
    assert card["state"] == "failed" and card["say"]["en"].startswith("The reel did not come out")
    render.ok = True
    assert m.choose(scope, OWNER, card["id"], "retry")["state"] == "making"
    assert m.overview(scope, "te")["today"]["state"] == "ready"


def test_stale_price_is_flagged_before_a_reshare(tmp_path):
    db = str(tmp_path / "a.db")
    store, biz, ids = _shop(db)
    m = _machine(db, tmp_path, clock=[NIGHT])
    scope = m.scope_biz(biz)
    m.save_schedule(scope, OWNER, m.setup_guess(scope, "te"), business_id=biz)
    m.tick()
    card = m.overview(scope, "te")["today"]
    m.choose(scope, OWNER, card["id"], "yes")
    store.update_product(biz, OWNER, ids[0], {"price_paise": 30000})
    view = m.overview(scope, "te")
    assert view["today"]["price_changed"] and view["history"][0]["price_changed"]


def test_shop_without_photos_asks_for_one_and_delete_user(tmp_path):
    db = str(tmp_path / "a.db")
    _s, biz, _ = _shop(db, photo=False)
    m = _machine(db, tmp_path, clock=[NIGHT])
    scope = m.scope_biz(biz)
    assert m.overview(scope, "te")["needs_photo"]
    m.add_photo(scope, OWNER, _photo(), "image/jpeg", business_id=biz)
    assert not m.overview(scope, "te")["needs_photo"]
    m.save_schedule(scope, OWNER, m.setup_guess(scope, "te"), business_id=biz)
    m.tick()
    path = m.file_of(scope, m.overview(scope, "te")["today"]["id"])
    assert os.path.exists(path)
    assert m.delete_user(OWNER, [biz]) >= 1
    assert not os.path.exists(path)
    assert m._connect().execute("SELECT COUNT(*) FROM reel_schedules").fetchone()[0] == 0


def test_owner_change_pauses_the_schedule(tmp_path):
    db = str(tmp_path / "a.db")
    store, biz, _ = _shop(db)
    m = _machine(db, tmp_path, clock=[NIGHT])
    scope = m.scope_biz(biz)
    m.save_schedule(scope, OWNER, m.setup_guess(scope, "te"), business_id=biz)
    with store._connect() as conn:
        conn.execute("UPDATE pos_businesses SET owner_user_id = 'app-phone-9400000999' WHERE id = ?", (biz,))
    assert m.tick()["paused"] == 1 and m.overview(scope, "te")["today"] is None


def test_preview_is_free_and_one_a_day(tmp_path):
    db = str(tmp_path / "a.db")
    _s, biz, _ = _shop(db)
    m = _machine(db, tmp_path, clock=[NIGHT + timedelta(hours=8)])
    scope = m.scope_biz(biz)
    first = m.preview(scope, OWNER, "te", business_id=biz)
    again = m.preview(scope, OWNER, "te", business_id=biz)
    assert first["id"] == again["id"]
    view = m.overview(scope, "te")
    assert view["setup"] and view["today"]["kind"] == "preview" and view["today"]["state"] == "ready"


def test_the_renderer_makes_a_real_reel_quickly(tmp_path):
    from app.services import reel_animator as ra
    from app.services import video_watermark as wm

    if not wm.ffmpeg_exe():
        pytest.skip("no ffmpeg here")
    scenes = [ra.Scene("hook", "తాజా చికెన్", "ఈరోజు తాజా చికెన్.", photo=_photo()),
              ra.Scene("product", "నాటు కోడి", "రుచి చూడండి.", photo=_photo(), price="₹280 / kg", tag="కొత్తది"),
              ra.Scene("offer", "आज खास ऑफ़र", "आइए."), ra.Scene("steps", "", "ఇలా.", steps=["one", "రెండు", "three"]),
              ra.Scene("end", "", "రండి.")]
    out = str(tmp_path / "r.mp4")
    result = ra.render(scenes, out, shop="Sri Lakshmi", link="askodox.com/s/sri", end_line="రండి",
                       poster=str(tmp_path / "p.jpg"))
    assert result["ok"] and os.path.getsize(out) > 10_000 and os.path.exists(tmp_path / "p.jpg")
    assert result["draw_ms"] < 60, "frames are cheap: no slow server"
    assert ra.clusters("క్ష్మి") == ["క్ష్మి"], "typing never shows half a Telugu letter"


# ------------------------------------------------------------------- HTTP --
@pytest.fixture()
def api(monkeypatch, tmp_path):
    from server import app, container

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "pos_store", None, raising=False)
    monkeypatch.setattr(container, "reel_machine", None, raising=False)
    secret = container.settings.session_token_secret
    return TestClient(app), container, lambda u: {"Authorization": f"Bearer {issue_token(u, secret)}"}


def test_routes_owner_only_private_files_and_me_side(api, tmp_path):
    c, container, auth = api
    owner = f"app-phone-95{uuid.uuid4().int % 10**8:08d}"
    staff = f"app-phone-96{uuid.uuid4().int % 10**8:08d}"
    stranger = f"app-phone-97{uuid.uuid4().int % 10**8:08d}"
    h = auth(owner)
    biz = c.post("/api/pos/businesses", headers=h, json={"name": "Reel Kirana", "state_code": "36"}).json()["id"]
    base = f"/api/pos/businesses/{biz}"
    c.post(f"{base}/products", headers=h, json={"name": "Rice", "unit": "kg", "price_paise": 5000})
    assert c.post(f"{base}/members", headers=h, json={"phone": staff[-10:], "role": "cashier"}).status_code == 200

    from app.api.routes.reel_machine import reels

    service = reels(container)
    service.files_dir = str(tmp_path / "files")
    service.render = FakeRender()
    service.background = False
    service.write_text = None
    service.voice = None

    first = c.get(f"{base}/reels?lang=te", headers=h)
    assert first.status_code == 200, first.text
    body = first.json()
    assert body["setup"]["often"] == "daily" and body["first_time"]
    assert c.get(f"{base}/reels", headers=auth(staff)).status_code == 403
    assert c.get(f"{base}/reels", headers=auth(stranger)).status_code == 404
    assert c.get(f"{base}/reels").status_code == 401

    prev = c.post(f"{base}/reels/preview", headers=h, json={"lang": "te"}).json()
    card = c.get(f"{base}/reels", headers=h).json()["today"]
    assert card["id"] == prev["id"] and card["state"] == "ready"
    video = c.get(f"{base}/reels/{card['id']}/video", headers=h)
    assert video.status_code == 200 and video.headers["cache-control"] == "private, no-store"
    assert c.get(f"{base}/reels/{card['id']}/video", headers=auth(stranger)).status_code == 404
    other = c.post("/api/pos/businesses", headers=auth(stranger), json={"name": "Other", "state_code": "36"}).json()["id"]
    assert c.get(f"/api/pos/businesses/{other}/reels/{card['id']}/video", headers=auth(stranger)).status_code == 404, \
        "a reel id of another shop is never served"

    saved = c.post(f"{base}/reels/schedule", headers=h, json={"setup": body["setup"]})
    assert saved.status_code == 200 and saved.json()["state"] == "active"
    assert c.post(f"{base}/reels/schedule/pause", headers=h).json()["state"] == "paused"
    yes = c.post(f"{base}/reels/{card['id']}/choice", headers=h, json={"choice": "yes"})
    assert yes.status_code == 200 and yes.json()["state"] == "approved"
    assert c.post(f"{base}/reels/{card['id']}/shared", headers=h, json={"target": "whatsapp"}).json()["shared_count"] == 1
    assert c.post(f"{base}/reels/seen", headers=h).json()["ok"]
    assert c.get(f"{base}/reels", headers=h).json()["first_time"] is False

    me = c.get("/api/me/reels?lang=en", headers=auth(stranger))
    assert me.status_code == 200 and me.json()["setup"]["language"] == "en"
    assert c.delete(f"{base}/reels", headers=h).json()["removed"] >= 1
