"""Money, weights, times and numbers as a Telugu person says them (owner 2026-12-27: one neat pronunciation everywhere).

The screen keeps "₹1,280" and "2.5 kg"; only the voice hears "వెయ్యి రెండు వందల ఎనభై రూపాయలు" and "రెండున్నర కిలోలు".
Code, no model. A line with no Telugu letters, a link, a list number ("1.") and anything this page
does not know stays as it was: a figure read plainly is better than a wrong word.
"""
from __future__ import annotations

import re
from typing import Match, Optional

_ONES = ("సున్నా ఒకటి రెండు మూడు నాలుగు ఐదు ఆరు ఏడు ఎనిమిది తొమ్మిది పది పదకొండు పన్నెండు పదమూడు పద్నాలుగు పదిహేను "
         "పదహారు పదిహేడు పద్దెనిమిది పందొమ్మిది").split()
_TENS = "_ _ ఇరవై ముప్పై నలభై యాభై అరవై డెబ్బై ఎనభై తొంభై".split()
_PEOPLE = {1: "ఒక్కరు", 2: "ఇద్దరు", 3: "ముగ్గురు", 4: "నలుగురు", 5: "ఐదుగురు", 6: "ఆరుగురు", 7: "ఏడుగురు"}
_MONTHS = "జనవరి ఫిబ్రవరి మార్చి ఏప్రిల్ మే జూన్ జూలై ఆగస్టు సెప్టెంబర్ అక్టోబర్ నవంబర్ డిసెంబర్".split()


def number(n: int, *, before: bool = False) -> str:
    """1280 -> "వెయ్యి రెండు వందల ఎనభై". [before] = a counted thing follows ("రెండు వందల రూపాయలు", "ఒక కిలో")."""
    if n == 1 and before:
        return "ఒక"
    parts = []
    for size, one, many, of in ((10_000_000, "కోటి", "కోట్లు", "కోట్ల"), (100_000, "లక్ష", "లక్షలు", "లక్షల"),
                                (1000, "వెయ్యి", "వేలు", "వేల")):
        count, n = divmod(n, size)
        if count:
            parts.append(one if count == 1 else f"{number(count, before=True)} {of if n or before else many}")
    hundreds, n = divmod(n, 100)
    if hundreds == 1:
        parts.append("నూట" if n else "వంద")
    elif hundreds:
        parts.append(f"{_ONES[hundreds]} {'వందల' if n or before else 'వందలు'}")
    if n >= 20:
        parts.append(_TENS[n // 10] + (f" {_ONES[n % 10]}" if n % 10 else ""))
    elif n or not parts:
        parts.append(_ONES[n])
    return " ".join(parts)


def nth(n: int) -> str:
    """24 -> "ఇరవై నాలుగవ" (24వ)."""
    word = number(n)
    if word.endswith("ై"):
        return word[:-1] + "య్యవ"
    return (word[:-1] if word[-1] in "ుి" else word) + "వ"


def digits(text: str) -> str:
    """A phone number, a code: one by one."""
    return " ".join(_ONES[int(d)] for d in text if d.isdigit())


def _half(n: int) -> str:
    """2 -> "రెండున్నర", 10 -> "పదిన్నర"."""
    word = _ONES[n]
    return (word[:-1] if word.endswith("ు") else word) + ("ున్నర" if word.endswith("ు") else "న్నర")


def _int(text: str) -> int:
    return int(text.replace(",", ""))


_NUM = r"\d{1,3}(?:,\d{2,3})++|\d++"  # taken whole, never "50" out of "500-600"
_LEFT = r"(?<![\w.,:/\-₹])"  # not inside another figure, a word, a date or a range
_RIGHT = r"(?![\d:/\-]|[.,]\d)"

# How much of a thing: (what is written, one, many, of it)
_UNITS = (
    (r"kgs?|KGs?|Kgs?|కేజీలు|కేజీల|కేజీ|కిలోలు|కిలోల|కిలో", "కిలో", "కిలోలు", "కిలోల"),
    (r"grams?|gms?|g|గ్రాములు|గ్రాముల|గ్రాము", "గ్రాము", "గ్రాములు", "గ్రాముల"),
    (r"ml|ML|మిల్లీలీటర్లు", "మిల్లీలీటరు", "మిల్లీలీటర్లు", "మిల్లీలీటర్ల"),
    (r"litres?|liters?|ltr|L|l|లీటర్లు|లీటర్ల|లీటరు|లీటర్", "లీటరు", "లీటర్లు", "లీటర్ల"),
    (r"km|KM|కిలోమీటర్లు|కిలోమీటర్ల|కిలోమీటరు", "కిలోమీటరు", "కిలోమీటర్లు", "కిలోమీటర్ల"),
)
_SMALL = {"కిలో": ("గ్రాములు", "గ్రాముల"), "లీటరు": ("మిల్లీలీటర్లు", "మిల్లీలీటర్ల")}
_PER = {"kg": "కిలో", "కిలో": "కిలో", "కేజీ": "కిలో", "l": "లీటరు", "ltr": "లీటరు", "litre": "లీటరు", "లీటరు": "లీటరు",
        "pc": "ఒక్కోటి", "pcs": "ఒక్కోటి", "piece": "ఒక్కోటి", "dozen": "డజను", "డజను": "డజను", "packet": "ప్యాకెట్",
        "ప్యాకెట్": "ప్యాకెట్", "day": "రోజుకు", "రోజు": "రోజుకు", "month": "నెలకు", "నెల": "నెలకు", "km": "కిలోమీటరుకు"}

_MONEY = re.compile(rf"(?<![\w.,\-])(?:₹|Rs\.?)\s?({_NUM})(?:\.(\d{{1,2}}))?(?![\d,]\d|\.\d|\s?-\s?[\d₹])"
                    rf"(?:\s?/\s?({'|'.join(sorted(_PER, key=len, reverse=True))})(?![A-Za-z]))?(/-)?([ఀ-౿]*)")

_FROM_TO = re.compile(r" (?:నుంచి|నుండి|వరకు|దాకా)(?![ఀ-౿])")


def _money(m: Match[str]) -> str:
    rupees, paise, per, tail = _int(m[1]), int((m[2] or "0").ljust(2, "0")), m[3], m[5] or ""
    if rupees > 99_99_99_999:
        return m[0]
    if not rupees and paise:
        said, of = f"{number(paise, before=True)} పైసలు", f"{number(paise, before=True)} పైసల"
    elif paise:
        whole = "ఒక రూపాయి" if rupees == 1 else f"{number(rupees, before=True)} రూపాయల"
        said, of = f"{whole} {number(paise, before=True)} పైసలు", f"{whole} {number(paise, before=True)} పైసల"
    elif rupees == 1:
        said, of = "ఒక రూపాయి", "ఒక రూపాయి"
    else:
        said, of = f"{number(rupees, before=True)} రూపాయలు", f"{number(rupees, before=True)} రూపాయల"
    if per:
        said, of = f"{_PER[per]} {said}", f"{_PER[per]} {of}"
    if not tail:
        return of if _FROM_TO.match(m.string, m.end()) else said  # "₹79 నుంచి" -> "డెబ్బై తొమ్మిది రూపాయల నుంచి"
    return of if tail == "ల" else of + tail  # "₹500కి" -> "ఐదు వందల రూపాయలకి"


# After one of these the measure stands alone ("రెండు కిలోలు కావాలి"); before a thing it belongs to it ("రెండు కిలోల చికెన్").
_ALONE = re.compile(r"\s(?!ఉంద|ఉన్న|ఉండ|కావా|అయ|అవు|రెడీ|అమ్మ|ఇవ్వ|ఇచ్చ|ఇస్త|పంప|వచ్చ|వస్త|వేయ|వేస|వేశ|మిగ|బాకీ|చాలు|చాల|తక్కువ|ఎక్కువ|"
                    r"కొన|తీసు|పెట్ట|లేదా|లేదు|లేవు|మాత్ర|కూడా|మరియు|కలిప|సరే|మొత్తం|దాట|పోయ|ఒక్క)[ఀ-౿]")


def _amount(m: Match[str], unit: tuple[str, str, str, str]) -> str:
    _, one, many, of = unit
    whole, part, tail = _int(m[1]), (m[2] or "").rstrip("0"), m["tail"] or ""
    oblique = m["unit"].endswith("ల") or bool(tail) or (m["unit"].isascii() and bool(_ALONE.match(m.string, m.end())))
    end = of if oblique else many
    if not part:
        return f"{number(whole, before=True)} {one if whole == 1 else end}{tail}"
    if part == "5" and whole < 20:
        return f"అర {one}{tail}" if whole == 0 else f"{_half(whole)} {end}{tail}"
    if whole == 0 and part in ("25", "75"):
        return f"{'పావు' if part == '25' else 'ముప్పావు'} {one}{tail}"
    if one not in _SMALL or len(part) > 3:
        return f"{number(whole)} పాయింట్ {digits(part)} {end}{tail}"
    small = number(int(part.ljust(3, "0")), before=True) + " " + _SMALL[one][1 if oblique else 0] + tail
    return small if whole == 0 else f"{number(whole, before=True)} {one if whole == 1 else of} {small}"


_AMOUNTS = [(re.compile(rf"{_LEFT}({_NUM})(?:\.(\d+))?\s?(?P<unit>{u[0]})(?![A-Za-z/])(?P<tail>(?:కి|కు|లో|తో)?)(?![ఀ-౿])"), u)
            for u in _UNITS]
_CLOCK = re.compile(r"(?:(?:ఉదయం|మధ్యాహ్నం|సాయంత్రం|రాత్రి)\s)?(?<![\w.,:/\-₹])(\d{1,2})(?::([0-5]\d))?\s?(AM|PM|am|pm|a\.m\.|p\.m\.)(?:\s?(కి|కు|లోపు|వరకు)(?![ఀ-౿]))?(?![A-Za-zఀ-౿])")


def _clock(m: Match[str]) -> str:
    hour, minute, night = int(m[1]), int(m[2] or 0), m[3].lower().startswith("p")
    if not 1 <= hour <= 12:
        return m[0]
    at = hour % 12 + (12 if night else 0)
    part = ("రాత్రి" if at < 4 else "ఉదయం" if at < 12 else "మధ్యాహ్నం" if at < 16 else "సాయంత్రం" if at < 19 else "రాత్రి")
    tail = m[4] or ""
    tail = {"లోపు": " లోపు", "వరకు": " వరకు"}.get(tail, tail)
    if minute == 30:
        return f"{part} {_half(hour)}{tail}"
    hours = "ఒంటి గంట" if hour == 1 else f"{_ONES[hour]} గంటల"
    if minute:
        return f"{part} {'ఒంటి గంట' if hour == 1 else hours} {number(minute, before=True)} నిమిషాల{tail or 'కు'}"
    if not tail:
        return f"{part} ఒంటి గంట" if hour == 1 else f"{part} {_ONES[hour]} గంటలు"
    return f"{part} {hours}{tail}"


_DAY = re.compile(r"(?<![\w.,:/\-₹])(?:(\d{4})-(\d{1,2})-(\d{1,2})|(\d{1,2})[/-](\d{1,2})[/-](\d{4}))(?![\d/\-])")


def _day(m: Match[str]) -> str:
    month, day = (int(m[2]), int(m[3])) if m[1] else (int(m[5]), int(m[4]))
    return f"{_MONTHS[month - 1]} {number(day)}" if 1 <= month <= 12 and 1 <= day <= 31 else m[0]


_PHONE = re.compile(r"(?<![\w.,:/\-₹])(?:\+?91[\s-]?)?([6-9]\d{4}[\s-]?\d{5})(?!\d)")
_CODE = re.compile(r"((?:OTP|PIN|పిన్|కోడ్|code|ఓటీపీ)\s?(?:నంబర్\s?)?[:=]?\s?)(\d{3,8})(?!\d|[.,:/]\d)", re.I)
# Numbers people ring for help are said one by one, never "వెయ్యి తొమ్మిది వందల ముప్పై".
_HELP = re.compile(r"(?<![\w.,:/\-₹])(100|101|104|108|112|181|1091|1098|1906|1930|14416)(?=(?:కి|కు)(?![ఀ-౿])|\s?(?:నంబర్|కాల్|ఫోన్|హెల్ప్))")
_PERCENT = re.compile(rf"{_LEFT}({_NUM})(?:\.(\d))?\s?%")
_COUNT = re.compile(rf"{_LEFT}({_NUM}){_RIGHT}( ?)(?=[ఀ-౿])(?:(మంది)(కి|కు|(?= దగ్గర| నుంచి| పేర్ల))?(?![ఀ-౿])|(వ)(?![ఀ-౿]))?")
_RANGE = re.compile(rf"(?<![\w.,:/\-₹])(₹\s?)?({_NUM})\s?-\s?₹?({_NUM})(?![\d:/\-]|[.,]\d)(?=(\s?)([ఀ-౿])?)")
# Our own bill numbers: "INV/2627/000010" is said "బిల్లు నంబర్ పది", never letter by letter. The word before it, when the
# line already has it, is taken along so it is not said twice.
_BILL = re.compile(r"(?<![\w/])(?:(బిల్లు|బిల్|వాపసు నోట్|డెబిట్ నోట్)\s(?:నంబర్\s)?|నంబర్\s)?(INV|CN|DN)/\d{2,8}/0*(\d{1,8})(?![\w/])")
_BILL_KIND = {"INV": "బిల్లు", "CN": "వాపసు నోట్", "DN": "డెబిట్ నోట్"}
# "బిల్లు నంబర్ 104." at the end of a line, "ఆర్డర్ #1042": a number that names something. "104-2" is not ours: it stays.
_NAMED = re.compile(rf"((?:బిల్లు|బిల్|ఆర్డర్|టోకెన్|టేబుల్|రూమ్|సీటు|సీట్)\s)(?:(నంబర్)\s?[:#]?\s?|#\s?)?({_NUM})(?![\d:/\-]|[.,]\d|\s?[A-Za-zఀ-౿%])")
_HASH = re.compile(rf"(?<=\s)#\s?(?={_NUM}(?![\d:/\-]|[.,]\d))")
# A number plate: letters as letters, the last figures one by one.
_PLATE = re.compile(r"(?<![\w/])([A-Z]{2})[ -]?(\d{1,2})[ -]?([A-Z]{1,3})[ -]?(\d{4})(?![\w/])")

# How a person's name is written -> how it is said. A name in capitals is spelled out by the voice, so it becomes a name.
_TITLES = [(re.compile(pattern), said) for pattern, said in (
    (r"(?<![A-Za-z])(?:Dr|DR)\.?\s(?=[A-Zఀ-౿])", "డాక్టర్ "), (r"(?<![ఀ-౿])(?:డా|డా౹౹)\.\s?(?=[A-Zఀ-౿])", "డాక్టర్ "),
    (r"(?<![A-Za-z])(?:Smt|SMT)\.?\s(?=[A-Zఀ-౿])", "శ్రీమతి "), (r"(?<![A-Za-z])(?:Sri|Shri|SRI|SHRI)\.?\s(?=[A-Zఀ-౿])", "శ్రీ "),
    (r"(?<![A-Za-z])(?:Mr|MR)\.?\s(?=[A-Zఀ-౿])", ""), (r"(?<![A-Za-z])(?:Mrs|MRS|Ms|MS)\.?\s(?=[A-Zఀ-౿])", ""),
)]
_NOT_A_NAME = {"ASKODOX", "GSTIN", "GST", "UPI", "UPIID", "OTP", "PIN", "SMS", "QR", "PDF", "EMI", "ATM", "IFSC", "NEFT", "IMPS",
               "RTGS", "HDFC", "ICICI", "SBI", "IDBI", "IDFC", "RBL", "BHIM", "LIC", "AADHAAR", "WIFI", "CCTV", "ONVIF", "RTSP",
               "START", "MRP", "FSSAI", "UDYAM", "KYC", "ONDC"}
_CAPITALS = re.compile(r"(?<![\w/.@-])[A-Z]{3,}(?:\s[A-Z]+)*(?![\w/@-])")
_VOWEL = re.compile(r"[AEIOUY]")
_AFTER_A_NAME = re.compile(r"\s?(?:గారు|గారి|గారికి|నుంచి|నుండి|కి|కు|పేరు)(?![ఀ-౿])")


def _name(m: Match[str]) -> str:
    """RAVI KUMAR -> Ravi Kumar: two words in capitals, or one with గారు / నుంచి after it. A short form (HDFC) stays."""
    words = m[0].split()
    if any(w in _NOT_A_NAME for w in words) or not any(len(w) > 2 and _VOWEL.search(w) for w in words):
        return m[0]
    if len(words) == 1 and not _AFTER_A_NAME.match(m.string, m.end()):
        return m[0]
    return " ".join(w if len(w) == 1 or not _VOWEL.search(w) else w.capitalize() for w in words)


def names(text: str) -> str:
    for pattern, said in _TITLES:
        text = pattern.sub(said, text)
    text = _CAPITALS.sub(_name, text)
    return re.sub(r"గారు\s+గారు", "గారు", text)


def _plate(m: Match[str]) -> str:
    return f"{' '.join(m[1])} {number(int(m[2]))} {' '.join(m[3])} {digits(m[4])}"


_LINK = re.compile(r"(\S*(?:://|www\.)\S*)")
_TELUGU = re.compile(r"[ఀ-౿]")


def _count(m: Match[str]) -> str:
    n = _int(m[1])
    if n > 99_99_99_999 or (len(m[1]) > 1 and m[1].startswith("0")):
        return m[0]
    if m[3]:
        people, tail = _PEOPLE.get(n) or f"{number(n, before=True)} మంది", m[4]
        return people if tail is None else re.sub("రు$", "రి", people) + tail
    if m[5]:
        return nth(n)
    if not m[2]:  # "5కి", "20వ": the word's own ending is joined
        return number(n)
    return f"{number(n, before=True)}{m[2]}"


def _range(m: Match[str]) -> str:
    """₹500-600, 2-3 రోజులు; a score or a bill number ("104-2") stays."""
    low, high = _int(m[2]), _int(m[3])
    if low >= high or high > 99_99_99_999 or not (m[1] or m[5]):
        return m[0]
    near = high - low == 1 and high <= 20
    said = f"{number(low)} {number(high, before=True)}" if near else f"{number(low, before=True)} నుంచి {number(high, before=True)}"
    return f"{said} రూపాయలు" if m[1] else said


def _spoken(text: str) -> str:
    text = _PLATE.sub(_plate, text)
    text = _BILL.sub(lambda m: f"{m[1] or _BILL_KIND[m[2]]} నంబర్ {number(int(m[3]))}", text)
    text = _NAMED.sub(lambda m: f"{m[1]}{'నంబర్ ' if m[2] else ''}{number(_int(m[3]))}", text)
    text = _HASH.sub("", text)
    text = _PHONE.sub(lambda m: digits(m[1]), text)
    text = _HELP.sub(lambda m: digits(m[1]), text)
    text = _CODE.sub(lambda m: m[1] + digits(m[2]), text)
    text = _DAY.sub(_day, text)
    text = _CLOCK.sub(_clock, text)
    text = _RANGE.sub(_range, text)
    text = _MONEY.sub(_money, text)
    for pattern, unit in _AMOUNTS:
        text = pattern.sub(lambda m, u=unit: _amount(m, u), text)
    text = _PERCENT.sub(lambda m: (f"{number(_int(m[1]), before=True)} శాతం" if not m[2]
                                   else f"{number(_int(m[1]))} పాయింట్ {digits(m[2])} శాతం"), text)
    return _COUNT.sub(_count, text)


def aloud(text: Optional[str]) -> str:
    """The Telugu line as the voice should say it. Anything else comes back untouched."""
    if not text or not _TELUGU.search(text):
        return text or ""
    parts = [part if _LINK.fullmatch(part) else names(part) for part in _LINK.split(text)]
    if not re.search(r"\d", text):
        return "".join(parts)
    return "".join(part if _LINK.fullmatch(part) else _spoken(part) for part in parts)
