"""The figures of a sentence, read so that they can be held against counted facts (company_meeting.py): number words of Telugu and English, also
joined ("నూటయాభై", "పదిలక్షల") and English ones in Telugu letters ("ఫైవ్ హండ్రెడ్"), and what each figure counts (rupees, percent, times ...).

A word that begins as a number and goes on in a way nobody here understands, or a share like "పదో వంతు", gives the part ``UNKNOWN``: such a
sentence cannot be held against anything, so it is not said.
"""
from __future__ import annotations

import re
from decimal import Decimal
from typing import Dict, List, Optional, Set, Tuple

from app.services.company_agents import _CODE, _TELUGU_DIGITS

UNKNOWN = "?"
_ONES: Dict[str, int] = {}
for _value, _names in {
    0: "సున్నా", 2: "రెండు ఇద్దరు టూ", 3: "మూడు ముగ్గురు త్రీ", 4: "నాలుగు నలుగురు ఫోర్", 5: "ఐదు అయిదు ఐదుగురు అయిదుగురు ఫైవ్", 6: "ఆరు ఆరుగురు సిక్స్",
    7: "ఏడు ఏడుగురు సెవెన్", 8: "ఎనిమిది ఎనమిది ఎనమండుగురు ఎయిట్", 9: "తొమ్మిది తొమ్మండుగురు నైన్", 10: "పది పదుల టెన్", 11: "పదకొండు ఎలెవెన్ ఎలెవన్",
    12: "పన్నెండు పండ్రెండు ట్వెల్వ్ డజను డజన్", 13: "పదమూడు థర్టీన్", 14: "పద్నాలుగు పధ్నాలుగు ఫోర్టీన్", 15: "పదిహేను పదిహేడ ఫిఫ్టీన్", 16: "పదహారు సిక్స్‌టీన్ సిక్స్టీన్",
    17: "పదిహేడు సెవెంటీన్", 18: "పద్దెనిమిది ఎయిటీన్", 19: "పందొమ్మిది పంతొమ్మిది నైంటీన్", 20: "ఇరవై ఇరవయ్యి ఇరవయ్ ఇరవయి ట్వంటీ ట్వెంటీ", 25: "పాతిక",
    30: "ముప్పై ముప్ఫై ముప్పయ్యి ముప్పయ్ ముప్పయి థర్టీ", 40: "నలభై నలబై నలభయ్యి నలభయ్ నలభయి ఫార్టీ", 50: "యాభై యాబై ఏభై యాభయ్యి యాభయ్ యాభయి ఫిఫ్టీ",
    60: "అరవై అరవయ్యి అరవయ్ అరవయి సిక్స్టీ", 70: "డెబ్బై డెబ్భై డెబ్బయ్యి డెబ్బయి సెవెంటీ", 80: "ఎనభై ఎనబై ఎనభయ్యి ఎనభయి ఎయిటీ", 90: "తొంభై తొంబై తొంభయ్యి తొంభయి నైంటీ",
    200: "ఇన్నూరు రెండొందలు", 300: "మున్నూరు", 400: "నన్నూరు నాన్నూరు", 500: "ఐనూరు ఐదునూరు"}.items():
    for _name in _names.split():
        _ONES[_name.replace("\u200c", "")] = _value
_ONES.pop("పదిహేడ")
_ONES["రెట్టింపు"] = _ONES["డబుల్"] = 2
_ONES["ట్రిపుల్"] = 3
_ONES_EN = dict(two=2, three=3, four=4, five=5, six=6, seven=7, eight=8, nine=9, ten=10, eleven=11, twelve=12, thirteen=13, fourteen=14, fifteen=15,
                sixteen=16, seventeen=17, eighteen=18, nineteen=19, twenty=20, thirty=30, forty=40, fifty=50, sixty=60, seventy=70, eighty=80,
                ninety=90, zero=0, dozen=12, dozens=12, double=2, doubled=2, twice=2, triple=3, tripled=3, thrice=3, tens=10)
_SCALES = {"వంద": 100, "హండ్రెడ్": 100, "వెయ్యి": 1000, "వేలు": 1000, "వేల": 1000, "థౌజండ్": 1000, "థౌజెండ్": 1000, "థౌసండ్": 1000, "లక్ష": 100_000, "లాక్": 100_000,
           "కోటి": 10_000_000, "కోట్లు": 10_000_000, "కోట్ల": 10_000_000, "క్రోర్": 10_000_000, "మిలియన్": 1_000_000, "బిలియన్": 1_000_000_000}
_SCALES_EN = {"hundred": 100, "thousand": 1000, "lakh": 100_000, "lac": 100_000, "crore": 10_000_000, "million": 1_000_000, "billion": 1_000_000_000}
_BEHIND_A_FIGURE = {"k": 1000, "m": 1_000_000, "mn": 1_000_000, "l": 100_000, "cr": 10_000_000, "bn": 1_000_000_000}  # 7k, 2.5L: only glued to it
_PAIRS = {"ఐదారు": "5 6", "అయిదారు": "5 6", "నాలుగైదు": "4 5", "ఆరేడు": "6 7", "ఏడెనిమిది": "7 8", "రెండుమూడు": "2 3", "మూడునాలుగు": "3 4"}
_HALF, _QUARTER, _THREE = "సగం", "పావు", "ముప్పావు"
_PARTS = tuple((re.compile(rule, re.I), name) for rule, name in (
    ("^సగ(?:ం.*|మే|మూ|ాని.*|భాగ.*)$|^(?:half|halved|హాఫ్|అర)$|^½$", _HALF), ("^ముప్పావు.{0,3}$|^¾$", _THREE),
    ("^పావు(?:వంతు.*|లో|కి|భాగ.*)?$|^quarter$|^¼$", _QUARTER), ("^[⅓⅔⅕⅖⅗⅘⅙⅚⅛⅜⅝⅞]$|^(?:thirds?|fifths?|tenths?|quarters|manifold)$", UNKNOWN)))
# What may be glued behind a number: an ending, or the counted thing.
_BEHIND = re.compile("^(?:కి|కు|కే|లో|లోనే|తో|లు|ల|ల్లో.*|లాది.*|ాది.*|లకి|లకు|లే|నే|నూ|ది|వి|మంది.*|సార్.*|రోజు.*|రెట్.*|గంట.*|నెల.*|షాపు.*|ఆర్డర్.*|శాతం.*|నిమిష.*|"
                     "రూపాయ.*|పైస.*|కిలో.*|బిల్లు.*|వార.*|ఫోన్.*|పేమెంట్.*|పేజీ.*|మాట.*|ఫోటో.*|కాల్.*|సంవత్స.*|పని.*|ప్లాన్.*|మనుష.*|కస్టమర్.*|ఊళ్.*|పైగా.*|దాకా.*|వరకు.*)?$")
_INFLECTED = re.compile("^(?:ింత.*|ింట.*|ొంతు.*|ి(?:కి|కీ|ని|లో|తో)?|ిటి.*|ే|ూ|ీ|ేసి|ేళ్.*|ేండ్.*)$")
_ORDINAL = re.compile("^(?:వ|ో|వది|ోది|వంత.*|వవంత.*)$")  # రెండో రోజు: which one, not how many
# Ordinary words that begin like a number.
_NO_NUMBER = re.compile("^(?:పదే|ఏడుపు.*|ఏడుస్.*|ఏడుకొండ.*|వేలం.*|వేలిముద్ర.*|వేలాడ.*|వందన.*|లక్షణ.*|లక్షిత.*|కోటిరెడ్డ.*|కోటేశ్వర.*|పదిలం.*|పదవి.*|లాక్‌?డౌన్.*|లాక్|టూర్.*|టూల్.*|టెన్షన్.*|ఫోర్స్.*|"
                        "ఆరుబయట.*|ఆరుద్ర.*|మూడుముళ్.*|నూరిపో.*)$")
_PIECE = re.compile(r"(?P<fig>\d[\d,]*(?:\.\d+)?)|(?P<word>[\u0C00-\u0C7F]+|[A-Za-z]+)|(?P<gap>[\s\u200c\u200d]+)|(?P<rest>.)", re.S)
_VIRAMA = "\u0C4D"
_Found = List[Tuple[str, Decimal]]


def _english(low: str) -> Optional[_Found]:
    if low in _ONES_EN:
        return [("n", Decimal(_ONES_EN[low]))]
    if low.rstrip("s") in _SCALES_EN:
        return [("x", Decimal(_SCALES_EN[low.rstrip("s")]))]
    fold = re.fullmatch("(.+)fold", low)
    if fold and fold[1] in _ONES_EN:
        return [("n", Decimal(_ONES_EN[fold[1]]))]
    for tens in ("twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"):
        if low.startswith(tens) and _ONES_EN.get(low[len(tens):], 99) < 10:
            return [("n", Decimal(_ONES_EN[tens])), ("n", Decimal(_ONES_EN[low[len(tens):]]))]
    return None


def _telugu(word: str, inside: bool = False) -> Optional[_Found]:
    """The parts of one Telugu word, [("?", 0)] = it begins as a number and nobody knows how it ends, None = no number."""
    if _NO_NUMBER.match(word):
        return None
    half = Decimal("0.5")
    if word.startswith("ఒకటిన్నర"):
        return [("n", Decimal("1.5"))]
    if word in ("ఒకటి", "వన్"):
        return [("one", Decimal(1))]
    if word.startswith("అర") and len(word) > 3:  # అరలక్ష
        rest = next((v for n, v in _SCALES.items() if v >= 1000 and word[2:].startswith(n)), 0)
        if rest:
            return [("n", Decimal(rest) / 2)]
    for hundred in ("నూటికి", "నూట", "నూరు"):
        if word.startswith(hundred):
            behind = word[len(hundred):]
            if hundred == "నూటికి":
                return [("n", Decimal(100))]
            return _go_on([("x", Decimal(100))], behind)
    for name in sorted(_SCALES, key=len, reverse=True):
        if word.startswith(name) and not word[len(name):].startswith(_VIRAMA):  # లక్ష్మి is no లక్ష
            value, behind = Decimal(_SCALES[name]), word[len(name):]
            if behind.startswith("న్నర"):
                return [("n", value * Decimal("1.5"))]
            return _go_on([("x", value)], behind)
    for name in sorted(_ONES, key=len, reverse=True):
        value = Decimal(_ONES[name])
        stem = name[:-1] if name[-1] in "ుి" else name  # రెండు, రెండే, రెండూ, రెండింటికి, రెండింతలు, రెండున్నర, రెండొందలు
        if not word.startswith(stem):
            continue
        rest, end = word[len(stem):], name[len(stem):]
        if re.match("^(?:ు|ి)?న్నర", rest):
            tail = re.sub("^(?:ు|ి)?న్నర", "", rest)
            return _go_on([("n", value + half)], tail)
        if rest.startswith("ొంద"):
            return [("n", value), ("x", Decimal(100))]
        if end and _INFLECTED.match(rest):
            return [("n", value)] + ([("రెట్లు", Decimal(0))] if rest.startswith("ింత") else [])
        if not rest.startswith(end) or rest[len(end):].startswith(_VIRAMA):
            continue
        behind = rest[len(end):]
        if _ORDINAL.match(behind) or end and _ORDINAL.match(rest):
            return None
        return _go_on([("n", value)], behind)
    return None


def _go_on(found: _Found, behind: str) -> Optional[_Found]:
    """What stands glued behind a number: nothing, an ending, the counted thing, another number, or something nobody knows."""
    if _BEHIND.match(behind):
        return found + ([(behind, Decimal(0))] if any(rule.match(behind) for rule, _unit in _THINGS) else [])
    lean = re.sub("^(?:య|న్)", "", behind)  # ఇరవయ్యేడు, వెయ్యిన్నూట: the next one leans on it
    for next_ in (behind, lean, {"ే": "ఏ", "ా": "ఆ", "ై": "ఐ"}.get(lean[:1], "") + lean[1:]):
        more = _telugu(next_) if next_ else None
        if more and more[0][0] not in ("one", "?"):
            return found + more
    if behind.startswith("ఒకటి"):
        return found + [("n", Decimal(1))]
    return [("?", Decimal(0))]


def _number_word(word: str) -> Optional[_Found]:
    """[(n = a count, x = a scale: hundred, thousand ..), ..] of one written word, None = no number."""
    if word[0].isascii():
        return [("one", Decimal(1))] if word.lower() == "one" else _english(word.lower())
    return _telugu(word)


def read_numbers(text: str) -> Tuple[str, Set[str]]:
    """("రెండు వందల ఎనభై షాపులు, సగం" -> "280 షాపులు, సగం", {"సగం"}): the words with every number in figures, and the parts of a whole in it."""
    out: List[str] = []
    parts: Set[str] = set()
    whole = part = Decimal(0)  # the number being read: "రెండు వేల" is finished, "మూడు వందల" still grows
    open_ = False
    gap = ""

    def close() -> None:
        nonlocal whole, part, open_, gap
        if open_:
            out.append(f"{(whole + part).normalize():f}")
        out.append(gap)
        whole, part, open_, gap = Decimal(0), Decimal(0), False, ""

    pieces = list(_PIECE.finditer(str(text or "").translate(_TELUGU_DIGITS)))
    glued = -1
    for at, piece in enumerate(pieces):
        word = piece["word"]
        if at == glued:
            continue
        if piece["gap"]:
            gap += piece["gap"]
            continue
        found = _number_word(word) if word else None
        if found and any(kind == "?" for kind, _value in found) or word and re.match("^వంత(?:ు|ుల.*|ుకి)$", word) and _shares(pieces, at):
            parts.add(UNKNOWN)
            found = None
        if piece["fig"]:  # "3 వేలు": a figure counts only as the beginning of what follows it
            behind = next((p["word"] for p in pieces[at + 1:at + 3] if p["word"]), None)
            size = _BEHIND_A_FIGURE.get((pieces[at + 1]["word"] or "").lower()) if at + 1 < len(pieces) else None
            after = _number_word(behind) if behind and not any(p["rest"] or p["fig"] for p in pieces[at + 1:at + 2]) else None
            if size or after and after[0][0] == "x":
                close()
                part, open_ = Decimal(piece["fig"].replace(",", "")), True
                if size:
                    whole, part, glued = part * size, Decimal(0), at + 1
                continue
        if found and found[0][0] == "one" and not (open_ and part % 10 == 0 and part):  # "ఒకటి" alone is an ordinary word; "ఇరవై ఒకటి" is 21
            found = None
        if not found:
            close()
            shown = piece.group(0)
            if word or not piece["fig"]:
                shown = _PAIRS.get(shown, shown)
                name = next((n for rule, n in _PARTS if rule.match(shown)), "")
                if name:
                    parts.add(name)
                    shown = name if name != UNKNOWN else shown
            out.append(shown)
            continue
        if not open_:
            close()  # only the space before it
        for kind, value in found:
            if kind not in ("n", "x", "one"):  # పదిమంది: the counted thing was glued to it
                gap = " " + kind + gap
                continue
            if kind == "x":
                if value == 100:
                    part = (part or 1) * 100
                else:
                    whole, part = whole + (part or 1) * value, Decimal(0)
            else:
                fits = not part or part % 100 == 0 or (part % 10 == 0 and part % 100 >= 20 and value < 10)
                if open_ and not fits:  # "రెండు మూడు రోజులు" = two numbers
                    gap = gap or " "
                    close()
                part += value
            open_, gap = True, ""
        if found[-1][0] not in ("n", "x", "one"):
            close()
    close()
    return "".join(out), parts


def _shares(pieces: list, at: int) -> bool:
    """"పదో వంతు", "మూడు వంతులు": a share nobody counted. "పావు వంతు" is read as పావు."""
    before = next((p["word"] or p["fig"] for p in reversed(pieces[:at]) if p["word"] or p["fig"]), "")
    return bool(before) and not any(rule.match(before) for rule, name in _PARTS if name != UNKNOWN)


# ----------------------------------------------------------------------------------------- what a figure counts --
MONEY, PERCENT, TIMES = "₹", "%", "times"
_THINGS = tuple((re.compile(rule, re.I), unit) for rule, unit in (
    ("^(?:రూపాయ|పైస|rupee|rs$|paise)", MONEY), ("^(?:%|శాతం|percent|పర్సెంట్)", PERCENT), ("^(?:రెట్|సార్|మార్లు|times?$|x$|ఇంత)", TIMES),
    ("^(?:రోజు|days?$)", "day"), ("^(?:గంట|hours?$|o$|am$|pm$)", "hour"), ("^(?:నిమిష|minutes?$)", "minute"),
    ("^(?:మంది|వాళ్|మనుష|people$|persons?$|users?$|customers?$|కస్టమర్)", "person"), ("^(?:షాపు|షాప్|shops?$|stores?$)", "shop"),
    ("^(?:ఆర్డర్|orders?$)", "order"), ("^(?:బిల్లు|bills?$)", "bill")))
_STRICT = {MONEY, PERCENT, TIMES, "hour", "minute"}  # these never stand for one another, nor for a plain count
_OF_MONEY = re.compile("ఖర్చు|ఖర్చయ|డబ్బు|ఆదాయ|cost|money", re.I)
_FIGURE = re.compile(r"(₹|\brs\.?)?\s*(\d[\d,]*(?:\.\d+)?)\s*(%)?", re.I)


def figures(text: str) -> List[Tuple[Decimal, str]]:
    """(the figure, what it counts) of a text whose numbers are already figures; "" = nothing is said about what it counts."""
    plain, out = _CODE.sub(" ", text), []
    found = list(_FIGURE.finditer(plain))
    for n, m in enumerate(found):
        unit = MONEY if m[1] else PERCENT if m[3] else ""
        if not unit:
            stop = found[n + 1].start() if n + 1 < len(found) else len(plain)
            behind = re.split(r"[.,;:!?|]", plain[m.end():stop])[0]
            words = re.findall(r"[\u0C00-\u0C7F]+|[A-Za-z]+", behind)
            if not words and not re.search(r"[^\s–-]", plain[m.end():stop]) and n + 1 < len(found):
                unit = UNKNOWN  # "2 3 రోజులు": the next one says it
            for word in words[:3]:
                unit = next((u for rule, u in _THINGS if rule.match(word)), "")
                if unit:
                    break
        out.append((Decimal(m[2].replace(",", "")).normalize(), unit))
    for n in range(len(out) - 2, -1, -1):
        if out[n][1] == UNKNOWN:
            out[n] = (out[n][0], out[n + 1][1])
    return out


def stands(said: Tuple[Decimal, str], sentence: str, known: Set[Tuple[Decimal, str]]) -> bool:
    """Is this figure one of the counted ones, and does it count the same thing there?"""
    value, unit = said
    if unit == "" and _OF_MONEY.search(sentence) and (value, MONEY) in known:
        return True
    there = {u for v, u in known if v == value}
    return unit in there or unit not in _STRICT and "" in there or unit == "" and bool(there - _STRICT)
