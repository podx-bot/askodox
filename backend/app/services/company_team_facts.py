"""What the four who make the app read each night (owner 2026-12-31, after a reel "7 AI ki company": "build the ones we do not have"):
PRODUCT MANAGER (what people ask us to build), DESIGNER (how the pages look), DEVELOPER (what he said yes to and is not done),
TESTER (what the nightly checks found). Readers of company_facts.READS: same rules as there (counts by code, no free text of people except
short masked subjects, nothing written)."""
from __future__ import annotations

from datetime import timezone
from typing import Any

from app.services import app_checks
from app.services.company_facts import many, page_name, people

PAGES_A_LIST = 3


def _days(n: int) -> str:
    return "ఈ రోజు" if n == 0 else "నిన్న" if n == 1 else f"{n} రోజుల క్రితం"


# -------------------------------------------------------------------------------------------------------- tester --
def tests(n: Any, s: Any) -> None:
    runs = [(r, app_checks.fresh(r.get("at") or "", n.now)) for r in app_checks.kept(n.db, "runs") or []]
    runs = [(r, age) for r, age in runs if age is not None and r.get("file") in app_checks.TESTS]
    bad = [(r, age) for r, age in runs if not r["ok"]]
    if runs:
        s.add(f"చూసిన పరీక్షలు {len(runs)}, పాస్ కానివి {len(bad)}", news=bool(bad), say=True,
              mouth=f"యాప్ మీద {many(len(runs), 'పరీక్ష', 'రకాల పరీక్షలు')} నడిచాయి, " + ("అన్నీ పాస్ అయ్యాయి" if not bad else f"అందులో {many(len(bad), 'పరీక్ష', 'పరీక్షలు')} పాస్ కాలేదు"))
    for r, age in bad:
        name = app_checks.TESTS[r["file"]]
        s.add(f"పాస్ కాలేదు: {name}, {_days(age)}", mouth=f"{name} {_days(age)} పాస్ కాలేదు")
        s.about(f"test:{r['file']}", f"{name} పాస్ కాలేదు", ("fix",), "alerts")


def _audit(n: Any) -> Any:
    audit = app_checks.kept(n.db, "audit") or {}
    return audit if app_checks.fresh(audit.get("at") or "", n.now) is not None else {}


def pages_broken(n: Any, s: Any) -> None:
    audit = _audit(n)
    if not audit.get("pages"):
        return
    broken = [(w["route"], page_name(w["route"])) for w in audit["worst"] if any(k in app_checks.BROKEN for k in w["kinds"])]
    named = [(route, name) for route, name in broken if name]
    s.add(f"తెరిచి చూసిన పేజీలు {audit['pages']}, పాడైనట్టు కనిపించినవి {len(named)}", news=bool(named), say=True,
          mouth=f"రాత్రి {audit['pages']} పేజీలు తెరిచి చూశాను, " + (f"{many(len(named), 'పేజీలో', 'పేజీల్లో')} తప్పు కనిపించింది" if named else "ఏదీ పాడవలేదు"))
    for route, name in named[:PAGES_A_LIST]:
        s.add(f"పాడైన పేజీ: {name}", mouth=f"“{name}” పేజీ సరిగా కనిపించడం లేదు")
        s.about(f"broken:{route[:60]}", f"పేజీ {name}", ("fix",), "today")


# ----------------------------------------------------------------------------------------------------------- law --
def law_check(n: Any, s: Any) -> None:
    """Owner 2027-01-01: are the policies, permissions and Play Store answers still true to the app? (tool/legal_ready.py, every night)"""
    run = next((r for r in app_checks.kept(n.db, "runs") or [] if r.get("file") == app_checks.LAW), None)
    age = app_checks.fresh(run.get("at") or "", n.now) if run else None
    if run is None or age is None:
        return
    if run["ok"]:
        s.add(f"పాలసీలు, అనుమతులు, ప్లే స్టోర్ రూల్స్: {_days(age)} చూశాను, తేడా లేదు", mouth="పాలసీలు, అనుమతులు, ప్లే స్టోర్ రూల్స్ అన్నీ సరిగ్గా ఉన్నాయి")
        return
    s.add(f"పాలసీల్లో రాసినదానికీ యాప్ చేసేదానికీ తేడా ఉంది, {_days(age)} కనిపించింది. ఇది సరిచేశాకే ప్లే స్టోర్ ఫైల్ తయారవుతుంది", news=True, say=True,
          mouth="పాలసీల్లో రాసినదానికీ యాప్ చేసేదానికీ తేడా ఉంది, అది సరిచేశాకే ప్లే స్టోర్ ఫైల్ తయారవుతుంది")
    s.about("law:check", "పాలసీకీ యాప్‌కీ తేడా", ("fix",), "alerts")


# ------------------------------------------------------------------------------------------------------ designer --
def pages_look(n: Any, s: Any) -> None:
    audit = _audit(n)
    for kind, words in app_checks.LOOKS.items():
        count = (audit.get("kinds") or {}).get(kind, 0)
        if not count:
            continue
        s.add(f"{words}: {count} పేజీలు", mouth=f"{many(count, 'పేజీలో', 'పేజీల్లో')} {words}")
        s.about(f"look:{kind}", f"{words} ({count} పేజీలు)", ("fix",), "today")
        named = [name for w in audit["worst"] if kind in w["kinds"] for name in [page_name(w["route"])] if name]
        for name in named[:2]:
            s.add(f"ఉదాహరణ, {words}: {name}", mouth="")


def items_without_photo(n: Any, s: Any) -> None:
    """A page without a photo is what a buyer sees first (the item page of 2026-12-31)."""
    row = (n.rows("SELECT COUNT(*) AS items, SUM(f.product_id IS NULL) AS bare, COUNT(DISTINCT CASE WHEN f.product_id IS NULL THEN p.business_id END) AS shops"
                  " FROM pos_products p JOIN pos_businesses b ON b.id = p.business_id LEFT JOIN pos_product_photos f ON f.product_id = p.id"
                  " WHERE p.active = 1 AND p.is_service = 0 AND p.sku NOT LIKE 'ASKODOX-%'") or [{}])[0]
    if row.get("bare"):
        s.add(f"షాపుల్లో ఐటమ్స్ {row['items']}, ఫోటో లేనివి {row['bare']}, షాపులు {row['shops']}",
              mouth=f"{many(row['shops'], 'షాపులో', 'షాపుల్లో')} {many(row['bare'], 'ఐటమ్‌కి', 'ఐటమ్స్‌కి')} ఇంకా ఫోటో లేదు")
        s.about("items:no_photo", "ఫోటో లేని ఐటమ్స్", ("fix", "offer"), "shopretention")


# ----------------------------------------------------------------------------------------------- product manager --
def wishes(n: Any, s: Any) -> None:
    new = n.rows("SELECT id, text, count FROM guide_feature_requests WHERE status = 'new' ORDER BY count DESC, id DESC")
    if new:
        s.add(f"జనం అడిగిన కొత్తవి {len(new)}", mouth=f"యాప్‌లో లేనివి {many(len(new), 'ఒకటి', 'కొత్తవి')} కావాలని అడిగారు" if len(new) > 1 else "యాప్‌లో లేనిది ఒకటి కావాలని అడిగారు")
    for r in new[:PAGES_A_LIST]:
        what = n.typed(r["text"], 60)
        if not what:
            continue
        s.add(f"అడిగింది: {what}, {r['count']} సార్లు", private=True, mouth=f"{what} కావాలని {'ఒకసారి' if r['count'] == 1 else str(r['count']) + ' సార్లు'} అడిగారు")
        s.about(f"wish:{r['id']}", f"కొత్తది: {what}", ("build",), "featurerequests")


def pages_wanted(n: Any, s: Any) -> None:
    """Pages that say "being made": who came there and told how they want it (page_wish.py)."""
    for r in n.rows("SELECT page, COUNT(DISTINCT user_id) AS people FROM page_feedback WHERE kind = 'page_wish' AND status = 'new' AND created_at >= ?"
                    " GROUP BY page ORDER BY people DESC, page LIMIT 3", (n.ago(30),)):
        name = page_name(r["page"])
        if not name:
            continue
        s.add(f"తయారవుతున్న పేజీ {name}: చెప్పినవాళ్లు {r['people']}", mouth=f"“{name}” పేజీ ఎలా కావాలో {people(r['people'])} చెప్పారు")
        s.about(f"soon:{r['page'][:60]}", f"పేజీ {name}", ("build",), "pagefeedback")


# ----------------------------------------------------------------------------------------------------- developer --
def work(n: Any, s: Any) -> None:
    from datetime import datetime

    rows = n.rows("SELECT state, answered_at FROM company_proposals WHERE kind IN ('fix', 'build') AND day = '' AND state IN ('yes', 'done')")
    open_ = [r for r in rows if r["state"] == "yes"]
    done = [r for r in rows if r["state"] == "done" and (r["answered_at"] or "") >= n.ago(7)]
    if open_:
        oldest = min(r["answered_at"] for r in open_)
        age = (n.now.astimezone(timezone.utc) - datetime.fromisoformat(oldest)).days if oldest else 0
        s.add(f"ఓనర్ అవును అన్న పనుల్లో ఇంకా చేయనివి {len(open_)}, పాతది {age} రోజులు",
              mouth=f"మీరు అవును అన్న పనుల్లో {many(len(open_), 'పని', 'పనులు')} ఇంకా మిగిలాయి")
        s.about("work:first", "ముందు ఏ పని చేయాలి", ("fix",), "today")
    if done:
        s.add(f"గత 7 రోజుల్లో పూర్తి చేసిన పనులు {len(done)}", mouth=f"గత వారం రోజుల్లో {many(len(done), 'పని', 'పనులు')} పూర్తి చేశాం")
    wrong = n.rows("SELECT COUNT(*) AS n FROM answer_checks WHERE state = 'to_fix'")
    if wrong and wrong[0]["n"]:
        s.add(f"యాప్‌లో సరిచేయాల్సిన చాట్ జవాబులు {wrong[0]['n']}", mouth=f"{many(wrong[0]['n'], 'చాట్ జవాబుని', 'చాట్ జవాబుల్ని')} యాప్‌లోనే సరిచేయాలి")
        s.about("work:answers", "సరిచేయాల్సిన చాట్ జవాబులు", ("fix",), "today")
