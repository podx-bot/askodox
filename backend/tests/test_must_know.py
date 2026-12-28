"""Must-know of every chat card (owner 2026-12-26: the fixed cards go, "nothing important may be missed").

``app/assets/must_know.json`` says for each card what has to be known, checked and written. The card names are read from the
code (``ai_choice`` and the app's own card classes), never copied here: a new card without its row fails."""
import json
import re
from pathlib import Path

import pytest

from app.services import ai_choice

BACKEND = Path(__file__).resolve().parents[1]
REPO = BACKEND.parent
HOME = REPO / "lib" / "features" / "home" / "presentation"
CARDS = json.loads((BACKEND / "app" / "assets" / "must_know.json").read_text(encoding="utf-8"))["cards"]
FIELDS = {"key", "kind", "who", "must_know", "checks", "limits", "permission", "writes", "screen_only", "talk", "covered", "gaps"}
OPTIONAL = {"read_only", "widget", "not_in_ai_choice"}
EXPANDS = {"skill"}  # not a card of its own: it opens the one named by SKILL_CARD_KEYS
CARD_CLASS = r"Askodox\w*(?:Card|OrderLive|ConfirmRow|DealPanel|StudyPanel)"
TALK = re.compile(r"\b([a-z_]+_talk|shopkeeper_order)\b")
ROUTE = re.compile(r"^(GET|POST|PUT|PATCH|DELETE) (/\S+)$")


def _skills() -> set:
    return {key for name in dir(ai_choice) if re.fullmatch(r"[A-Z][A-Z_]*_KEYS", name) and name != "AGENT_KEYS" for key in getattr(ai_choice, name)}


def _from_code() -> set:
    return (set(ai_choice.CHAT_CARDS) - set(ai_choice._GATES) - EXPANDS) | _skills() | set(ai_choice.INFO_CARDS)


def _ids(rows=CARDS):
    return [row["key"] for row in rows]


def test_every_card_of_the_code_has_one_row_and_no_row_is_unknown():
    keys = _ids()
    assert len(keys) == len(set(keys)), "a card has two rows"
    missing = _from_code() - set(keys)
    assert not missing, f"cards without a must-know row: {sorted(missing)}"
    unknown = {row["key"] for row in CARDS if not row.get("not_in_ai_choice")} - _from_code()
    assert not unknown, f"rows whose card is not in ai_choice: {sorted(unknown)}"
    wrong = {row["key"] for row in CARDS if row.get("not_in_ai_choice")} & _from_code()
    assert not wrong, f"rows marked not_in_ai_choice that are there: {sorted(wrong)}"
    assert {row["key"] for row in CARDS if row["kind"] == "skill"} == _skills()


def test_every_card_the_home_chat_draws_has_a_row():
    drawn = {name for file in HOME.glob("*.dart") for name in re.findall(rf"^class ({CARD_CLASS}) extends", file.read_text(encoding="utf-8"), re.M)}
    drawn |= set(re.findall(rf"\b({CARD_CLASS})\(", (HOME / "askodox_primary_home_screen.dart").read_text(encoding="utf-8")))
    # drawn above the chat, on the strip every page of the Home chat has
    drawn |= set(re.findall(rf"\b({CARD_CLASS})\(", (REPO / "lib" / "shared" / "widgets" / "chat_pins.dart").read_text(encoding="utf-8")))
    known = {row["widget"].split("::")[1] for row in CARDS if row.get("widget")}
    assert len(drawn) > 25, "the card classes were not found: has the folder moved?"
    assert not drawn - known, f"cards drawn in the chat without a must-know row: {sorted(drawn - known)}"


@pytest.mark.parametrize("row", CARDS, ids=_ids())
def test_row_is_complete(row):
    assert FIELDS <= set(row) <= FIELDS | OPTIONAL, set(row) ^ FIELDS
    assert row["kind"] in ("chat_card", "skill")
    assert row["who"] in ("buyer", "seller", "both", "partner")
    assert row["covered"] in ("full", "part", "none")
    assert row["permission"].strip()
    assert row["must_know"], "nothing to know?"
    for fact in row["must_know"]:
        assert set(fact) == {"fact", "why", "if_missing"} and all(str(v).strip() for v in fact.values()), fact
    for key in ("checks", "limits", "writes", "screen_only", "gaps"):
        assert isinstance(row[key], list) and all(isinstance(v, str) and v.strip() for v in row[key]), key
    assert row["writes"] or row.get("read_only") is True, "say what it writes, or mark it read_only"
    if row.get("not_in_ai_choice"):
        assert row.get("widget"), "a card outside ai_choice has to name its widget"
    if row.get("widget"):
        file, _, name = row["widget"].partition("::")
        assert (REPO / file).is_file(), file
        assert re.search(rf"^class {re.escape(name)}\b", (REPO / file).read_text(encoding="utf-8"), re.M), row["widget"]


@pytest.mark.parametrize("row", CARDS, ids=_ids())
def test_talk_is_a_real_engine(row):
    talk = row["talk"]
    if not talk:
        assert row["covered"] == "none"
        assert row["gaps"], "no talk covers it: say what is lacking"
        return
    assert row["covered"] in ("full", "part")
    assert TALK.match(talk), "begin with the engine's module name"
    for name in set(TALK.findall(talk)):
        assert (BACKEND / "app" / "services" / f"{name}.py").is_file(), f"no engine {name}"
    if row["covered"] == "part":
        assert row["gaps"], "covered in part: say what is lacking"


def test_the_kinds_of_shop_talk_named_here_exist():
    from app.services import shop_talk

    propose = next(t for t in shop_talk.TOOLS if t["name"] == "propose")
    kinds = set(propose["input_schema"]["properties"]["changes"]["items"]["properties"]["kind"]["enum"])
    named = {word for row in CARDS if row["talk"].startswith("shop_talk") for part in re.findall(r"propose ([a-z_, ]+)", row["talk"])
             for word in re.findall(r"[a-z_]+", part.split(", tool")[0].split(" only")[0]) if "_" in word}
    assert named <= kinds, sorted(named - kinds)


def test_the_writes_are_real_routes():
    from server import app

    def shape(path: str) -> str:
        return re.sub(r"\{[^}]+\}", "{}", path)

    have = {f"{method} {shape(r.path)}" for r in app.routes for method in (getattr(r, "methods", None) or ())}
    gone = []
    for row in CARDS:
        for write in row["writes"]:
            route = ROUTE.match(write)
            if route:
                if f"{route[1]} {shape(route[2])}" not in have:
                    gone.append(f"{row['key']}: {write}")
            else:
                module = re.match(r"[a-z_]+", write)
                assert module and (BACKEND / "app" / "services" / f"{module[0]}.py").is_file(), write
    assert not gone, gone
