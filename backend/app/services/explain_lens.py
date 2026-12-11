"""Explain-lens chips (owner 2026-12-03): the same topic explained from the angle the person picks -- simple, engineer,
science + maths, history, society, PhD, real life. A tapped chip (or the same words typed / spoken) re-answers the
PREVIOUS question through that lens, again as a picture story; only PhD goes to the strongest model (more cost, only
when asked). Universal: lenses are ways of looking, never topic lists."""
from __future__ import annotations

import re
from dataclasses import dataclass

_TELUGU = re.compile(r"[ఀ-౿]")


@dataclass(frozen=True)
class Lens:
    key: str
    words: re.Pattern
    chips: dict
    rule: str
    deep: bool = False
    story: bool = True  # a lens redraws the picture story; a voice only changes how the answer is said


_STORY = (" Draw it as a picture story ('@@' lines, 4-6 scenes) and keep the person's own language and script. Say "
          "plainly what is not verified; never invent numbers, names or dates.")

LENSES = [
    Lens("engineer", re.compile(r"engineer|ఇంజనీర్|ఇంజినీర్|इंजीनियर", re.I),
         {"te": "ఇంజనీర్ లెవెల్లో చెప్పు", "te_latin": "Engineer level lo cheppu", "en": "Explain at engineer level"},
         "Explain it at ENGINEER level: the parts and what each does, the forces / power / speeds with typical "
         "numbers, the materials, where it fails and how it is maintained or kept safe."),
    Lens("science", re.compile(r"science|maths?|formula|equation|సైన్స్|లెక్కల|ఫార్ములా|విజ్ఞాన|विज्ञान|गणित", re.I),
         {"te": "సైన్స్ + లెక్కలతో చెప్పు", "te_latin": "Science + lekkalatho cheppu", "en": "Explain with science and maths"},
         "Explain it through SCIENCE and MATHS: the principle behind it, the formula, and one worked calculation step "
         "by step with real units (e.g. '%% label: number' bars where amounts compare)."),
    Lens("history", re.compile(r"history|histor|చరిత్ర|charitra|इतिहास", re.I),
         {"te": "చరిత్ర చెప్పు", "te_latin": "Charitra cheppu", "en": "Tell its history"},
         "Explain its HISTORY: who made it first, when and where, and how it changed step by step to today -- the "
         "picture story is a timeline, one era per scene."),
    Lens("phd", re.compile(r"\bph\.?\s?d\b|పీహెచ్\s?డీ|పిహెచ్డి|research\s+level|expert\s+level", re.I),
         {"te": "PhD లెవెల్లో చెప్పు", "te_latin": "PhD level lo cheppu", "en": "Explain at PhD level"},
         "Explain it at PhD level: the inner mechanism in depth, the models / equations used, current research "
         "directions and the open questions; separate settled knowledge from what is debated.", deep=True),
    Lens("social", re.compile(r"social|society|samajam|prabhavam|సమాజ|సోషల్|समाज", re.I),
         {"te": "సమాజంపై ప్రభావం చెప్పు", "te_latin": "Samajam pai prabhavam cheppu", "en": "Its effect on society"},
         "Explain its effect on SOCIETY: who uses it and who cannot, cost, jobs it made or removed, safety and "
         "fairness, with an Indian everyday example."),
    Lens("simple", re.compile(r"simpl|eli5|సింపుల్|సులభంగా|పిల్లలకి|आसान|सरल", re.I),
         {"te": "సింపుల్‌గా చెప్పు", "te_latin": "Simple ga cheppu", "en": "Explain it simply"},
         "Explain it SIMPLY, so a 10-year-old understands: one everyday comparison, no jargon, short sentences."),
    Lens("real", re.compile(r"real\s?life|daily\s?life|నిజ\s?జీవిత|రియల్\s?లైఫ్|रोज़मर्रा", re.I),
         {"te": "నిజ జీవితంలో ఎలా?", "te_latin": "Real life lo ela?", "en": "How it shows up in real life"},
         "Explain how it shows up in REAL LIFE: where the person meets it at home, in a shop, on the road, what to "
         "watch for and one practical tip."),
]
# Voices (owner 2026-12-03): "akka laga cheppu", "like a teacher", "friend la cheppu" ... -- the previous answer again,
# said in that voice; any earlier answer, not only a story. The role word must come with "laga / like / as a / style".
_LIKE_AFTER = r"\s*(?:లాగా|లాగ|లా\b|laaga|laga|lāga|la\b|style|stylelo|ga\b)"
_VOICES = [
    ("teacher", r"teacher|టీచర్|ఉపాధ్యాయ|sir|madam|మాస్టారు|టీచరు|गुरु|शिक्षक", "a patient TEACHER"),
    ("principal", r"principal|ప్రిన్సిపల్|प्रिंसिपल", "a firm but fair PRINCIPAL"),
    ("elder", r"elder|పెద్దవాళ్ళ|పెద్దవాళ్ల|పెద్దాయన|peddavalla|peddavaalla|बड़ों|बुज़ुर्ग", "a caring ELDER"),
    ("grand", r"grandma|grandpa|grandmother|grandfather|అమ్మమ్మ|నానమ్మ|తాతయ్య|తాత|ammamma|nanamma|thatha|दादी|नानी|दादा",
     "a loving GRANDPARENT with old wisdom"),
    ("parent", r"mother|father|mom|dad|అమ్మ|నాన్న|amma|nanna|माँ|पापा", "a caring PARENT"),
    ("friend", r"friend|ఫ్రెండ్|స్నేహితుడ|స్నేహితురాల|snehithudu|dost|दोस्त", "a close FRIEND"),
    ("philosopher", r"philosopher|ఫిలాసఫర్|తత్వవేత్త|दार्शनिक", "a PHILOSOPHER"),
    ("akka", r"akka|అక్క|elder sister|didi|दीदी", "an ELDER SISTER (akka)"),
    ("anna", r"anna|అన్న|elder brother|bhaiya|भैया", "an ELDER BROTHER (anna)"),
    ("young", r"chelli|చెల్లి|thammudu|tammudu|తమ్ముడు|younger (?:sister|brother)|छोटी बहन|छोटा भाई",
     "a playful YOUNGER sibling"),
    ("coach", r"coach|mentor|కోచ్|గురువు|guruvu", "a COACH / mentor"),
]
for _key, _words, _who in _VOICES:
    LENSES.append(Lens(
        f"voice_{_key}",
        re.compile(rf"(?:(?:{_words}){_LIKE_AFTER}|\b(?:like|as)\s+(?:a|an|my)?\s*(?:{_words}))", re.I),
        {"te": "", "te_latin": "", "en": ""},
        f"Say the answer above again in the voice of {_who}: same facts, same safety notes and help lines, only the "
        "tone, words, examples and warmth change; never claim to be a person or a relative.",
        story=False))

_BY_KEY = {lens.key: lens for lens in LENSES}
OFFER = ["engineer", "science", "history", "phd", "social", "simple"]


def lens_of(user_text: str) -> Lens | None:
    """The lens a SHORT message asks for (a tapped chip, or the same words typed / spoken)."""
    text = str(user_text or "").strip()
    if not text or len(text.split()) > 9:
        return None
    for lens in LENSES:
        if lens.words.search(text):
            return lens
    return None


def instruction(lens: Lens) -> str:
    if not lens.story:
        return f"({lens.rule} Keep the person's own language and script.)"
    return f"(Answer the question above again. {lens.rule}{_STORY})"


KEYS = tuple(_BY_KEY)


def chip_texts() -> set[str]:
    """Every lens chip text (casefolded) -- ASKODOX's own words, never a person's question."""
    return {text.casefold() for lens in LENSES for text in lens.chips.values() if text}


def redo(key: str, question: str) -> tuple[str, bool] | None:
    """(the earlier question + this lens's rule, deep?) for a lens the PLANNER chose (``redo``), never a word match."""
    lens = _BY_KEY.get(str(key or ""))
    question = str(question or "").strip()
    if lens is None or not question:
        return None
    return question + "\n\n" + instruction(lens), lens.deep


def chips(user_words: str, locale: str = "", count: int = 4) -> list[str]:
    """Lens chips in the person's letters, leaving out the lens just used."""
    current = lens_of(user_words)
    form = "te" if _TELUGU.search(str(user_words or "")) else ("te_latin" if str(locale or "").startswith("te") else "en")
    keys = [k for k in OFFER if not current or k != current.key][:count]
    return [_BY_KEY[k].chips[form] for k in keys]


# The person asks HOW to be told: level / explain / tell / language words (any main language).
_ASKS_TELLING = re.compile(
    r"level|లెవెల్|లెవల్|लेवल|explain|chepp|cheppu|చెప్పు|చెప్పండి|వివరించు|భాషలో|bhashalo|language|terms|"
    r"\bga\b|గా\s|samjha|batao|समझा|बताओ|तरह|style|way|like\s+a",
    re.IGNORECASE)


def again(own_words: str, history: list | None) -> tuple[str, bool] | None:
    """(the previous question + the lens rule, deep?) when the person ASKS for a level ("ఇంజనీర్ లెవెల్లో చెప్పు",
    "PhD level lo cheppu", "explain simply") after any answer (owner 2026-12-04: levels only when asked, never offered
    as chips); None when nothing was asked before, so a lone short message starts fresh."""
    lens = lens_of(own_words)
    if lens is None:
        return None
    turns = list(history or [])
    last_reply = next((str(t.get("text") or "") for t in reversed(turns) if str(t.get("role") or "").lower() != "user"),
                      "")
    if "@@" not in last_reply and not _ASKS_TELLING.search(str(own_words or "")):
        return None  # "maths lo help kavali" is a new question, not "tell that again at maths level"
    from app.services import deep_think

    earlier = deep_think.previous_question(turns)
    if not earlier:
        return None
    return earlier + "\n\n" + instruction(lens), lens.deep
