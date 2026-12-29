"""Names that must not leave the house (company_facts.py, company_agents.py, company_meeting.py): a shop's name becomes its letter (SHOP_A), a
person's name "ఒక మనిషి", before anything goes to an AI company, to the voice company or into a kept file.

* A shop is heard the way people say it: in any script, without the శ్రీ in front, by a part of its name. One everyday word ("Phone", "Best",
  "మన") never means a shop by itself, though a shop's name begins with it; the whole name always does.
* ``typed`` = words customers wrote (searches, what the AI could not answer). Where such words hold a shop's or a person's name, nothing else of
  them is kept either: what stands beside a name is mostly another name ("... owner Ramesh").
"""
from __future__ import annotations

import collections
import functools
import json
import re
from difflib import SequenceMatcher
from pathlib import Path
from typing import Any, Dict, List, Tuple

from app.services.name_sound import latin, same, sound

A_SHOP, A_PERSON = "ఒక షాపు", "ఒక మనిషి"
_WORDS = re.compile(r"[\u0900-\u0D7F]+|[A-Za-z0-9]+")
# Words of a question that also stand in shops' names: alone they never mean one shop.
_PLAIN_WORDS = frozenset("""shop shops store stores order orders bill bills payment payments voice cost today yesterday week day sales sale new customer customers
app askodox team report reports photo online delivery mart point center centre services service enterprises traders general hotel house home the and sri shri
phone phones mobile best first money daily good people transfer super fresh city star ok ai ceo cfo upi gst
షాపు షాపులు షాప్ స్టోర్ స్టోర్స్ ఆర్డర్ ఆర్డర్లు బిల్లు బిల్లులు ఖర్చు నిన్న మొన్న ఈరోజు రోజు రోజూ వాయిస్ పేమెంట్ హోటల్ శ్రీ ఎందుకు ఎంత ఎవరు ఎక్కువ తక్కువ కొత్త జనం వారం
ఫోన్ యాప్ మన మీ నా మా ఏ ఏది ఏం ఎన్ని ఎలా ముందు డబ్బు మంచి మొదటి మొత్తం కస్టమర్ కస్టమర్లు బాగా పని అమ్మకాలు ఆదాయం లాభం నెల పేజీ మొబైల్ సెంటర్ సర్వీస్ డైలీ బెస్ట్ ఫస్ట్ మనీ అమ్మ నాన్న
""".split())
# What people leave out when they say a shop's name: "లక్ష్మి టిఫిన్స్" is శ్రీ లక్ష్మి టిఫిన్స్.
_LEFT_OUT = ("శ్రీ", "sri", "shri", "shree", "sree", "new", "కొత్త", "the")
_SEATS = ("విక్రమ్", "జయ్", "మాధవి", "విజయ", "రవి", "చైత్ర")  # the meeting's own six (held against PEOPLE by a test)
# A person stands beside these words.
_OF_A_PERSON = frozenset("owner mr mrs ms dr doctor garu gari son wife husband ఓనర్ గారు గారి గారికి శ్రీమతి డాక్టర్ భార్య భర్త కొడుకు కూతురు".split())
EVERYDAY = 10  # an English word in this many lines of the app is a word of everyday, not somebody's name

Bit = Tuple[int, int, str, str]


def _plain(word: str) -> str:
    return re.sub(r"[^a-z0-9]", "", latin(word).lower())


@functools.lru_cache(maxsize=20000)
def bits(text: str) -> Tuple[Bit, ...]:
    """(start, end, as Latin letters, its sound) of each word, in any script."""
    out = []
    for m in _WORDS.finditer(text):
        plain = _plain(m.group(0))
        out.append((m.start(), m.end(), plain, sound(plain) or plain))
    return tuple(out)


@functools.lru_cache(maxsize=1)
def common() -> frozenset:
    """Trade words, everyday words and the names at the meeting's table, as Latin letters."""
    from app.services.shop_autosetup import NAME_WORDS

    try:
        lines = json.loads((Path(__file__).resolve().parents[1] / "assets" / "app_words_en.json").read_text("utf-8"))
    except (OSError, ValueError):
        lines = []
    seen: collections.Counter = collections.Counter()
    for line in lines:
        seen.update(set(re.findall(r"[a-z]{2,}", str(line).lower())))
    return frozenset(_plain(w) for w in (*_PLAIN_WORDS, *NAME_WORDS, *_SEATS)) | {w for w, n in seen.items() if n >= EVERYDAY}


def _alike(name: Bit, said: Bit, least: float = 0.72) -> bool:
    if not (same(name[3], said[3]) or name[2] == said[2]):
        return False
    return SequenceMatcher(None, name[2], said[2][:len(name[2]) + 1]).ratio() >= least


def _exact(name: Bit, said: Bit) -> bool:
    """For a name of trade words only: "Chicken Center" is that shop, "chicken centers" are many."""
    return name[2] == said[2] or _alike(name, said, 0.8) and not re.fullmatch("(?:s|lu|la|llu)", said[2][len(name[2]):])


@functools.lru_cache(maxsize=1)
def _polite() -> frozenset:
    return frozenset(_plain(w) for w in _LEFT_OUT)


def _ways(name: Tuple[Bit, ...], known: frozenset) -> List[Tuple[int, Tuple[Bit, ...], float]]:
    """(0 = the whole name / 1 = a part of it, the words, how alike they must sound; 1.0 = ``_exact``)."""
    at, plain = 0, [w[2] in known for w in name]
    while at < len(name) - 1 and name[at][2] in _polite():
        at += 1
    out: List[Tuple[int, Tuple[Bit, ...], float]] = []
    for whole, own in {name: not all(plain), name[at:]: not all(plain[at:])}.items():
        if own:
            out.append((0, whole, 0.8 if len(whole) == 1 else 0.72))
        elif len(whole) > 1:
            out.append((0, whole, 1.0))
    for n in range(len(name) - 1, 0, -1):  # "సాయి కిరాణా" of "Sai Kirana Stores", "రాయల్" of "New Royal Bakery"
        for i in range(len(name) - n + 1):
            way = name[i:i + n]
            if not all(plain[i:i + n]) and (n > 1 or len(way[0][2]) >= 4):
                out.append((1, way, 0.8 if n == 1 else 0.75))
    return out


def named_shops(shops: List[Dict[str, Any]], question: str) -> List[Tuple[int, int, List[Dict[str, Any]]]]:
    """(where it stands, the shops it may be). The longest part of a name wins, and a whole name before a part of another one."""
    said, found = bits(question), {}  # type: Any, Dict[Tuple[int, int, int], List[Dict[str, Any]]]
    towns = {b[-1][2] for b in (bits(re.sub(r"\d", " ", str(s.get("address") or ""))) for s in shops) if b}
    known = common()
    for shop in shops:
        name = bits(str(shop["name"]))
        if not name or not said:
            continue
        for rank, way, least in _ways(name, known):
            if rank and len(way) == 1 and way[0][2] in towns:  # "ఉయ్యూరు" of "Vuyyuru Bakery" is the town
                continue
            fits = _exact if least == 1.0 or sum(len(w[2]) for w in way) < 3 else functools.partial(_alike, least=least)
            spots = [i for i in range(len(said) - len(way) + 1) if all(fits(a, b) for a, b in zip(way, said[i:]))
                     and not (len(way) == 1 and said[i][2] in known)]
            for i in spots:
                found.setdefault((i, i + len(way), rank), []).append(shop)
            if spots:
                break
    out: List[Tuple[int, int, List[Dict[str, Any]]]] = []
    taken: set = set()
    for (i, j, _rank), group in sorted(found.items(), key=lambda kv: (kv[0][0] - kv[0][1], kv[0][2], kv[0][0])):
        if not taken & set(range(i, j)):
            taken |= set(range(i, j))
            out.append((said[i][0], said[j - 1][1], group))
    return sorted(out, key=lambda x: x[0])


# --------------------------------------------------------------------------------------- what the database knows --
def _shops(night: Any) -> List[Dict[str, Any]]:
    if getattr(night, "shop_names", None) is None:
        night.shop_names = night.rows("SELECT id, name, address FROM pos_businesses WHERE name != ''")
    return night.shop_names


def _people(night: Any) -> frozenset:
    """Every word of the names people gave us (their own, their customers', their staff's) that is no everyday word."""
    if getattr(night, "people_names", None) is None:
        names: set = set()
        for sql in ("SELECT DISTINCT name AS n FROM user_profiles WHERE name != ''", "SELECT DISTINCT name AS n FROM pos_customers WHERE name != ''",
                    "SELECT DISTINCT label AS n FROM pos_members WHERE label != ''"):
            for row in night.rows(sql):
                names.update(_WORDS.findall(str(row["n"])))
        night.people_names = frozenset(p for p in (_plain(w) for w in names) if len(p) >= 4 and not p.isdigit() and p not in common())
    return night.people_names


def _without_people(night: Any, text: str) -> str:
    people = _people(night)
    out, at = "", 0
    for start, end, plain, _sound in bits(text):
        if any(plain == p or plain.startswith(p) and len(plain) - len(p) <= 2 for p in (plain, plain[:-1], plain[:-2]) if p in people):
            out, at = out + ("" if out.endswith(A_PERSON) and not text[at:start].strip() else text[at:start] + A_PERSON), end
    return out + text[at:]


def typed(night: Any, text: str) -> str:
    """Words a customer wrote, as they may go out: their own words when no name is in them, else only the shop's letter or "ఒక మనిషి"."""
    codes = [night.shop(group[0]["id"]) if len(group) == 1 else A_SHOP for _s, _e, group in named_shops(_shops(night), text)]
    if codes:
        return codes[0]
    if {w.lower() for w in _WORDS.findall(text)} & _OF_A_PERSON or _without_people(night, text) != text:
        return A_PERSON
    return text


def hide(night: Any, text: str) -> str:
    """A sentence of ours (a report line, a title): each shop's name becomes its letter, each known person "ఒక మనిషి"."""
    out, at = "", 0
    for start, end, group in named_shops(_shops(night), text):
        out, at = out + text[at:start] + (night.shop(group[0]["id"]) if len(group) == 1 else A_SHOP), end
    return _without_people(night, out + text[at:])


class Which(Exception):
    """Two shops could be meant: ``group`` = the ones to choose from."""

    def __init__(self, group: List[Dict[str, Any]]) -> None:
        super().__init__("which")
        self.group = group


def of_question(night: Any, question: str, picked: List[str]) -> Tuple[str, List[str]]:
    """(his question with letters for shops, the shops it is about). ``picked`` = shops he has already chosen for it."""
    about, out, at = list(picked), "", 0
    for start, end, group in named_shops(_shops(night), question):
        ids = [s["id"] for s in group]
        biz = next((p for p in picked if p in ids), ids[0] if len(ids) == 1 else "")
        if not biz:
            raise Which(group)
        about.append(biz)
        out, at = out + question[at:start] + night.shop(biz), end
    out = _without_people(night, out + question[at:])
    missing = [night.shop(p) for p in picked if not re.search(night.shop(p) + r"(?![A-Z])", out)]
    return (f"{', '.join(missing)}: {out}" if missing else out), list(dict.fromkeys(about))
