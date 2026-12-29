"""Explainer engine (owner 2026-12-03, escalator + teleprompter videos): "how does it work / how do I use it" answers
SHOWN as pictures, with the part being talked about lit up, voice, and a video on request -- cheap first.

Two ways in, one picture story out:
- A picture story the brain wrote ('@@ emoji | title | sentence' lines, #711): ONE extra Haiku call draws the thing
  as labelled parts (boxes + arrows) and says which part each scene is about; the server draws one PNG per scene
  with that part lit (orange) and the rest faded.
- A photo the person sent with "how do I use this?": the photo reader (Haiku first) names the parts with boxes and
  writes the steps; the server draws numbered marks ON THE PERSON'S OWN PHOTO, one picture per step.
Owner 2026-12-04: every story is KEPT (pictures + captions, no 24 h purge) and remembered by its question, so the
same question -- from anyone -- shows the same pictures again with no new AI call. Each part is drawn as a cartoon
picture (a free colour-emoji picture the model picks, from the Noto Color Emoji font) with its name under it, the
scene's part lit orange. The slides are the answer; a VIDEO is made only when the person asks for one ("వీడియోగా
చూపించు"), never by itself, and it is kept too. The person never sees which AI or tool made it. Any subject, any
product -- no per-category drawing."""
from __future__ import annotations

import io
import json
import os
import re
import secrets
import tempfile
import time
from typing import Any

from app.services import video_turns
from app.services import diagram_file, volume
from app.services.ai_usage_meter import carry

_STORY = re.compile(r"^\s*@@\s*(.+)$")
_TOKEN = re.compile(r"^[0-9a-f]{32}$")
KEEP_SECONDS = 24 * 3600
MAX_SCENES = 8
MAX_PARTS = 16
W, H = 1080, 810  # 4:3, the app's story frame

# "How do I use / set up / fit this?" in the person's own words (any main language; English letters too).
_HOW_USE = re.compile(
    r"\b(how\s+(do|to|can)\s+(i\s+)?(use|set\s?up|install|fit|connect|operate|start|open|fold|clean)|how\s+does\s+(it|this)"
    r"\s+work|user\s+guide|manual|ela\s+vada(li|alo|ali)|ela\s+pettali|ela\s+use|kaise\s+(use|istemaal|chalaye|lagaye))\b|"
    r"ఎలా\s?వాడ|ఎలా\s?వాడాలి|ఎలా\s?పెట్టాలి|ఎలా\s?వాడతారు|ఎలా\s?పని\s?చేస్తుంది|ఎలా\s?పనిచేస్తుంది|ఎలా\s?ఆన్|"
    r"ఎలా\s?కనెక్ట్|ఎలా\s?బిగించాలి|कैसे\s?(इस्तेमाल|चलाएं|लगाएं|यूज़|यूज)|कैसे\s?काम",
    re.IGNORECASE)

CHIP_3D = {"te": "3D బొమ్మలతో చూపించు", "te_latin": "3D bommalatho chupinchu", "en": "Show it in 3D pictures"}
VIDEO_LINE = {"te": "వీడియోగా చూడండి", "en": "Watch it as a video"}

_SCENE_PROMPT = """Draw the thing explained below as ONE simple picture of labelled parts, and say which part each
scene is about. Return ONLY one JSON object, no markdown fence:
{"parts": [{"label": "Motor", "icon": "⚙️", "x": 70, "y": 50, "w": 18, "h": 16, "color": "teal"}],
 "arrows": [{"from": 0, "to": 1}],
 "scenes": [{"focus": [0]}, {"focus": [0, 1]}]}
Rules:
- The canvas is 100 wide and 75 high; x, y = a part's top-left; parts never overlap and leave room for arrows.
- 3-10 parts: the real pieces or stages the scenes talk about, placed where they sit or in the order things flow.
- Each part is a picture card: w 14-26, h 13-20.
- icon = ONE emoji that looks most like that part (🔥 flame, 💧 water, 💨 steam, ☀️ sun, ☁️ cloud, 🌧️ rain, 🍲 pot,
  🔋 battery, 💡 bulb, ⚙️ machine part, 🧑 person, ✋ hand, 🌱 plant, 🏠 house, 🚚 truck, 📱 phone, 💰 money ...).
- label = 1-3 words in the SAME language and script as the SCENES.
- color = one of teal, blue, green, yellow, orange, pink, purple, grey.
- "scenes" has EXACTLY one entry per scene, in order; focus = the part indexes that scene talks about ([] = whole).
- HOW MANY matters in a scene (counting, sums, sharing, "two spoons", "three tablets a day", "5 of 8 seats"): also give
  that scene "show": [{"icon": "🌸", "count": 2, "label": "Flowers"}] = exactly the things to SEE, with the same number
  the sentence says (count 1-20). A sum has its groups in order with the sign before the next one:
  [{"icon": "🍎", "count": 2}, {"icon": "🍎", "count": 3, "sign": "+"}]. sign = + - x or "". One ✋ always shows FIVE
  fingers, so ✋ is only for five (count 1) or ten (count 2); any other number of fingers is that many ☝️. Pick an icon
  that holds ONE of the thing (👁️ not 👀, ✋ not 🤲, 📕 not 📚) and write the label for that many. Also give
  "number" = the number that sentence says (two hands = 2, five fingers = 5).
  A story that teaches numbers gives EVERY scene its "show", one group each, only the thing being counted. Scenes where the number does not matter have no "show".
- A PART OF A WHOLE (a fraction, half, quarter, "cut into 4 equal pieces", "3 of 8 slices"): never "show"; give that scene
  "fraction": [{"num": 1, "den": 4, "thing": "pizza"}] = the whole cut into den equal pieces with num of them coloured,
  the same numbers the sentence says (den 2-12). thing = pizza, roti, cake, apple, orange, chocolate, bar or circle.
  Comparing or adding fractions = up to 3 in order with the sign before the next one: + - = < > or "".

SCENES:
%(scenes)s
"""

# Owner 2026-12-16 (rainbow lesson): the thing itself is drawn, not cards joined by lines. ONE call for all scenes.
_REAL_SCENE_PROMPT = """You are the illustrator of a science / how-to book. For EACH scene below place real things on a
picture so that a person who cannot read understands what happens. Return ONLY one JSON object, no markdown fence:
{"setting": "room", "scenes": [{"items": [
 {"k": "table", "x": 45, "y": 64, "s": 60, "h": 16},
 {"k": "bowl", "x": 46, "y": 50, "s": 36, "fill": 0.75, "label": "Water"},
 {"k": "mirror", "x": 52, "y": 44, "s": 6, "h": 20, "tilt": 35, "label": "Mirror"},
 {"k": "sun", "x": 12, "y": 20, "s": 16},
 {"k": "ray", "points": [[18, 24], [40, 44], [51, 45]], "label": "Sunlight"},
 {"k": "split", "from": [51, 45], "to": [86, 24], "spread": 16, "label": "Seven colours"}]}]}
CANVAS: 100 wide, 75 high, (0,0) top-left. x, y = the MIDDLE of a thing, s = its width, h = height (optional), tilt =
degrees clockwise. The top 10 is the title's: keep things below y 12. Later items are drawn in front.
THINGS (k): %(things)s. fill 0-1 = how full (bowl, glass, flask, tube); on false = bulb not lit / rocket engine off;
color = red orange yellow green blue indigo violet pink brown grey black white teal water.
THE MOON is "moon" (never "planet": planet = a ringed planet like Saturn): lit 0-1 = how much of it we see lit from
Earth (0 new moon, 0.25 crescent, 0.5 half, 1 full), side "right" / "left" = its lit side; phases = several moons in a row.
lit is what a person ON EARTH sees, never the side facing the Sun: a full moon (పౌర్ణమి, पूर्णिमा) is lit 1 even when it
stands behind the Earth, a new moon (అమావాస్య) is lit 0 even though the Sun lights its far side.
A CLOCK is ONE "clock" with time "H:MM" where its hands point (3:00, 7:30) and hl "hour" / "minute" / "marks" = the
part the sentence talks about (short hand = hour, long hand = minute, the small marks = minutes); its hands are never
separate pictures. AN ELECTRIC CIRCUIT is ONE "circuit" (x, y, s 60-80): parts = in order from "battery", "switch",
"resistor", "bulb", "meter", "motor"; names = a short name / value for each part ("5 V", "10 Ω"); on false = switch
open, bulb dark; flow true = arrows of the current. A scene where current flows (a sum that gives a current, how the
current goes round) = on true + flow true; on false only when the sentence is about an open switch / a broken circuit.
THE HEART (how blood flows, its parts) is ONE "heart" (x 40-50, y 50, s 50-60), never a love-heart picture: names =
the 4 chambers in order right atrium, left atrium, right ventricle, left ventricle in the reply's own language and
letters; hl "ra" / "la" / "rv" / "lv" = the chamber the sentence talks about; blood arrows are drawn by itself. Lungs or
the body go to its right with one "arrow" and a label. The wire is drawn as a full closed loop: never wires by hand.
Anything else = {"k": "pic",
"icon": "<one emoji>", "x", "y", "s"} (people, animals, plants, food, vehicles, tools, hands).
LINES: ray (light, points = where it goes and BENDS), split (one light opening into seven colours), arrow (force, motion,
flow), wave (sound, radio), wire (points), line, all with "from"/"to" or "points" [[x,y],...], "dash": true for hidden /
imagined. Also at x, y, s: rainbow, rain, steam, orbit.
setting = outdoor, room, lab, space, ground (soil cut open), sea, plain; a scene may have its own "setting".
RULES:
- Draw what the sentence SAYS happens, the way it truly is in science: light goes straight until it meets something and
  bends or turns there; things that touch really touch; a thing stands on the table / ground (its y + half its height);
  bigger is drawn bigger. Keep the same things in the same places from scene to scene and change only what happens.
- 4-12 items a scene. Make the main thing large (s 25-50), zoom in when the action is inside it (one drop, one cell).
- An experiment: scene by scene the set-up grows exactly as the hands build it; the last scene shows the RESULT large.
- label = 1-3 words, same language and script as the scenes, only on what the sentence names (at most 5 a scene).
- Exactly one entry per scene, in order. A scene about COUNTING things or a FRACTION = {"items": []}.

SCENES:
%(scenes)s
"""


# Owner phone test 2026-12-18 (rain story): the captions were Telugu but the pictures said "Vapour", "Cloud", "Falls" --
# the prompt's examples are English and the model copied them. The person reads only the scenes' letters.
_SCRIPTS = (("\u0c00", "\u0c7f", "Telugu"), ("\u0900", "\u097f", "Devanagari (Hindi)"), ("\u0980", "\u09ff", "Bengali"),
            ("\u0a00", "\u0a7f", "Gurmukhi (Punjabi)"), ("\u0a80", "\u0aff", "Gujarati"), ("\u0b00", "\u0b7f", "Odia"),
            ("\u0b80", "\u0bff", "Tamil"), ("\u0c80", "\u0cff", "Kannada"), ("\u0d00", "\u0d7f", "Malayalam"),
            ("\u0600", "\u06ff", "Urdu (Arabic letters)"))
# A short formula or symbol reads the same in every language (H2O, CO2, DNA, LED, AC).
_FORMULA = re.compile(r"[A-Z0-9\u2080-\u2089+\-]{1,6}")


def scenes_script(scenes: str) -> str:
    """The Indian script most of the scenes are written in ('' = English letters / no Indian script)."""
    counts: dict[str, int] = {}
    for ch in str(scenes or ""):
        for low, high, name in _SCRIPTS:
            if low <= ch <= high:
                counts[name] = counts.get(name, 0) + 1
                break
    latin = len(re.findall(r"[A-Za-z]", str(scenes or "")))
    best = max(counts, key=counts.get) if counts else ""
    return best if best and counts[best] >= latin else ""


def label_in_script(label: str, script: str) -> str:
    """A label the person cannot read goes (the caption under the picture still says it): English letters on a picture
    whose scenes are in an Indian script. A formula / symbol stays."""
    label = str(label or "").strip()
    if not script or not label or not re.search(r"[A-Za-z]", label) or _FORMULA.fullmatch(label):
        return label
    low, high = next((lo, hi) for lo, hi, name in _SCRIPTS if name == script)
    return label if any(low <= ch <= high for ch in label) else ""


def _script_line(script: str) -> str:
    return (f"\nLABEL LETTERS: the scenes are written in {script} letters, so every label is written in {script} letters "
            "too (the examples above are only examples; never English words).\n") if script else ""


def real_scenes(writer: Any, scenes: str, count: int) -> list[tuple[str, list[dict[str, Any]]]]:
    """(setting, items) per scene; [] when the model gave nothing that can be drawn."""
    from app.services import scene_draw

    try:
        data = _json(writer(_REAL_SCENE_PROMPT.replace("%(things)s", ", ".join(scene_draw.THINGS)).replace("%(scenes)s", scenes)))
    except Exception:
        return []
    rows = data.get("scenes") if data and isinstance(data.get("scenes"), list) else []
    out = []
    for i in range(count):
        row = rows[i] if i < len(rows) and isinstance(rows[i], dict) else {}
        out.append((str(row.get("setting") or (data or {}).get("setting") or "plain").lower(), scene_draw.clean_items(row.get("items"))))
    return out if any(scene_draw.worth_drawing(items) for _, items in out) else []


_PHOTO_PROMPT = """The person sent this photo and asked: %(question)s
Find the product and its parts that matter for using it, and write the steps to use it. Read any printed usage steps
on the box or label. Return ONLY one JSON object, no markdown fence:
{"product": "short name", "parts": [{"label": "Hood", "box": [ymin, xmin, ymax, xmax]}],
 "steps": [{"title": "Open the hood", "say": "Lift the hood up; it locks open in one second.", "part": 0}]}
Rules:
- box = the part's place on THIS photo, numbers 0-1000 (top-left 0,0); only parts you can see.
- 3-6 steps in order: what it is, how to set it up, how to use it, when / why, one care or problem tip. part = the
  part index the step is about, or -1.
- title max 4 words, say max 22 words; both in %(language)s, the person's own language and script.
- Never invent a part you cannot see or a feature the product may not have; say "check the manual" when unsure.
"""


# ---------- the story lines ----------

_GLUED = re.compile(r"(?<=\S)[ \t]+@@[ \t]+(?=\S)")

_GLUED_LINE = re.compile(r"(?<=\S)[ \t]+(>>|%%)[ \t]+(?=\S)")


def split_glued(reply: str) -> str:
    """Two slides the model glued onto one line ("... sentence. @@ 💨 | title | ...") -> two lines (owner phone
    2026-12-04: a slide showed "@@ 💨" inside its sentence). Same rule as the app's askodoxSplitGluedSlides."""
    text = _GLUED.sub("\n@@ ", str(reply or ""))
    # A flow / amounts line glued onto a slide ("... 1/3. >> whole -> equal parts", phone test 2026-12-16) -> its own line.
    return "\n".join(_GLUED_LINE.sub(r"\n\1 ", line) if line.lstrip().startswith("@@") else line
                     for line in text.split("\n"))


def slides_of(reply: str) -> list[dict[str, str]]:
    """The '@@' lines of a reply, the way the app reads them: title + caption (the emoji is the app's)."""
    out: list[dict[str, str]] = []
    for line in split_glued(reply).splitlines():
        m = _STORY.match(line)
        if not m:
            continue
        parts = [p.strip() for p in m.group(1).split("|")]
        if len(parts) < 2:
            continue
        title = parts[1] if len(parts) >= 3 else parts[0]
        caption = " ".join(parts[2:]) if len(parts) >= 3 else parts[1]
        if caption:
            out.append({"title": title[:60], "caption": caption[:300]})
    return out[:MAX_SCENES]


def how_to_use(user_text: str) -> bool:
    return bool(_HOW_USE.search(str(user_text or "")))


# Owner 2026-12-03 ("I asked how a cooker whistles -- only text came"): a how-it-works / how-to / DIY question always
# gets picture steps. Words of the person only, any main language; "how are you" style talk never matches.
_WANTS_STORY = re.compile(
    # The WAY the question is asked, never a topic list: how / why / what happens / step by step, any subject.
    r"\bhow\s+(does|do|did|is|was|are|can|could|to|would|should|will)\b(?!\s+(you|u|ya|it\s+going|life|everything|things|your|ur)\b)|"
    r"\bhow\s+\w+\s+works?\b|\bwhy\s+(does|do|did|is|are|was|were|can|can't|don't|doesn't)\b(?!\s+(you|u)\b)|"
    r"\bwhat\s+happens\b|\b(diy|step\s*by\s*step|steps\s+to|explain\s+how|explain\s+why|working\s+principle|"
    r"mechanism|process\s+of|life\s+cycle|how\s+it\s+is\s+made|explain)\b|"
    # Owner 2026-12-04: any EXPLAINING ask gets the picture story by default ("explain", "అంటే ఏమిటి", "समझाओ").
    r"వివరించ|వివరంగా|అంటే\s?ఏమిటి|అంటే\s?ఏంటి|समझा|मतलब\s?क्या|"
    r"\b(ela|elaa|yela)\s+(?!(unna|unnav|unnaru|unnavu|undi|unnaav|unnav)\b)[a-z]{3,}|\b(enduku|endhuku|yenduku)\b|"
    r"ఎలా\s?(?!ఉన్న|ఉంద|ఉన్నా|వున్న)[\u0c00-\u0c7f]|ఎందుకు|ఏం\s?జరుగుతుంది|"
    r"\b(kaise|kaisa|kyun|kyon|kyu)\b(?!\s+(ho|hai|hain|ho\s+aap)\b)|कैसे\s?(?!हो\b|हैं\b)\S|क्यों|क्या\s?होता",
    re.IGNORECASE)

_STORY_FROM_REPLY = """Turn the answer below into a picture story of 3-6 steps, in order, for the question asked.
Write ONLY the lines, nothing else, each exactly:
@@ <one emoji> | <title, max 4 words> | <one short sentence, max 18 words>
Each sentence names the visible part and what happens to it (or what the hands / feet / eyes do), so it can be drawn.
Use the SAME language and script as the answer. Use only facts that are in the answer.

QUESTION: %(question)s

ANSWER:
%(answer)s
"""


def wants_story(user_text: str) -> bool:
    """True when the person's own words ask how something works / how to do or make something."""
    return bool(_WANTS_STORY.search(str(user_text or "")))


def story_from_reply(writer: Any, question: str, reply: str) -> str:
    """The '@@' lines for an answer the brain wrote without them ('' when nothing usable came back)."""
    if writer is None or not str(reply or "").strip():
        return ""
    try:
        raw = str(writer(_STORY_FROM_REPLY % {"question": str(question or "")[:400], "answer": str(reply)[:3000]}))
    except Exception:
        return ""
    lines = [line.strip() for line in raw.splitlines() if _STORY.match(line)]
    return "\n".join(lines[:MAX_SCENES]) if len(slides_of("\n".join(lines))) >= 2 else ""


def _json(raw: Any) -> dict[str, Any] | None:
    if isinstance(raw, dict):
        return raw
    text = str(raw or "")
    start, end = text.find("{"), text.rfind("}")
    if start < 0 or end <= start:
        return None
    try:
        data = json.loads(text[start:end + 1], strict=False)
    except ValueError:
        return None
    return data if isinstance(data, dict) else None


def _num(value: Any, default: float = 0.0) -> float:
    try:
        out = float(value)
    except (TypeError, ValueError):
        return default
    return out if out == out and abs(out) < 1e6 else default


def clean_diagram(data: dict[str, Any] | None, scenes: int) -> dict[str, Any] | None:
    if not data:
        return None
    parts = []
    for raw in (data.get("parts") or [])[:MAX_PARTS]:
        if not isinstance(raw, dict) or not str(raw.get("label") or "").strip():
            continue
        x, y = min(max(_num(raw.get("x")), 0.0), 95.0), min(max(_num(raw.get("y")), 0.0), 70.0)
        w, h = _num(raw.get("w"), 18.0), _num(raw.get("h"), 10.0)
        w, h = max(4.0, min(w, 100.0 - x)), max(4.0, min(h, 75.0 - y))
        color = str(raw.get("color") or "").lower()
        icon = str(raw.get("icon") or "").strip()
        icon = icon if 0 < len(icon) <= 8 and not re.search(r"[A-Za-z0-9<>]", icon) else ""
        parts.append({"label": str(raw["label"]).strip()[:30], "x": x, "y": y, "w": w, "h": h, "icon": icon,
                      "color": color if color in diagram_file._COLORS else "teal"})
    if not parts:
        return None
    arrows = []
    for raw in (data.get("arrows") or [])[:30]:
        if isinstance(raw, dict):
            a, b = int(_num(raw.get("from"), -1)), int(_num(raw.get("to"), -1))
            if 0 <= a < len(parts) and 0 <= b < len(parts) and a != b:
                arrows.append((a, b))
    focus: list[list[int]] = []
    raw_scenes = data.get("scenes") if isinstance(data.get("scenes"), list) else []
    for i in range(scenes):
        item = raw_scenes[i] if i < len(raw_scenes) and isinstance(raw_scenes[i], dict) else {}
        idx = [int(_num(v, -1)) for v in (item.get("focus") or []) if 0 <= int(_num(v, -1)) < len(parts)]
        focus.append(idx[:4])
    show = [clean_show(raw_scenes[i].get("show"), raw_scenes[i].get("number")) if i < len(raw_scenes) and isinstance(raw_scenes[i], dict) else []
            for i in range(scenes)]
    fraction = [clean_fraction(raw_scenes[i].get("fraction")) if i < len(raw_scenes) and isinstance(raw_scenes[i], dict)
                else [] for i in range(scenes)]
    return {"parts": parts, "arrows": arrows, "focus": focus, "show": show, "fraction": fraction}


MAX_SHOWN = 20
_SIGNS = {"+": "+", "-": "−", "−": "−", "x": "×", "×": "×", "*": "×"}


# One of these pictures already holds TWO of the thing (phone test 2026-12-17, nursery "two": two eye pictures + two
# palm pictures = 4 eyes and 4 hands). Where the number matters a picture must hold exactly one.
ONE_OF_PAIR = {"👀": "👁️", "🤲": "✋", "👐": "✋", "🙌": "✋", "👏": "✋", "👣": "🦶", "👯": "💃", "👫": "🧍",
               "👭": "🧍", "👬": "🧍", "🍒": "🍎", "🍃": "🍁", "🍂": "🍁", "💕": "❤️", "📚": "📕", "🧦": "", "🥢": "", "🎎": "🧍"}


def counts_things(slides_show: list[list[dict[str, Any]]]) -> bool:
    """The story is about HOW MANY (most scenes have an exact number of things to see)."""
    return sum(1 for s in slides_show if s) * 2 >= len(slides_show) > 0


def clean_show(raw: Any, number: Any = None) -> list[dict[str, Any]]:
    """The things a "how many" scene shows: at most 3 groups and 20 pictures. Anything that cannot be drawn exactly is
    dropped whole ([] = the ordinary labelled picture): a wrong number of pictures teaches a wrong thing.
    ``number`` = the number the scene's sentence says (the AI's own): one group must show exactly that many."""
    groups: list[dict[str, Any]] = []
    pairs: list[bool] = []
    for item in raw if isinstance(raw, list) else []:
        if not isinstance(item, dict):
            return []
        count = _num(item.get("count"))
        icon = str(item.get("icon") or "").strip()
        if count != int(count) or not 1 <= count <= MAX_SHOWN or not 0 < len(icon) <= 8 or re.search(r"[A-Za-z0-9<>]", icon):
            return []
        pairs.append(icon in ONE_OF_PAIR)
        icon = ONE_OF_PAIR.get(icon, icon)
        if not icon:
            return []
        groups.append({"icon": icon, "count": int(count), "label": str(item.get("label") or "").strip()[:30],
                       "sign": _SIGNS.get(str(item.get("sign") or "").strip(), "") if groups else ""})
    if len(groups) > 3 or sum(g["count"] for g in groups) > MAX_SHOWN:
        return []
    want = _num(number)
    if len(groups) == 1 and want == int(want) and 1 <= want <= MAX_SHOWN and groups[0]["count"] != want:
        # Real-model run 2026-12-17: "two hands" came as ONE 🙌 (drawn as one ✋), "seven fingers" as one ✋.
        group = groups[0]
        if group["icon"].startswith("✋") and group["count"] * 5 == want:
            group["shown"] = int(want)  # one hand = five fingers
            return groups
        if pairs[0] and group["count"] * 2 == want or not group["icon"].startswith("✋") or want < 5:
            group["count"] = int(want)  # the picture now holds one; draw the number the sentence says
            return groups
        return []  # hands for "seven" are fingers that a hand picture cannot show exactly
    return groups


# what a fraction is cut from -> (round or a bar, the coloured piece, its edge)
_CUT = {"pizza": ("round", (250, 196, 84), (190, 108, 40)), "roti": ("round", (232, 190, 130), (170, 112, 56)),
        "cake": ("round", (244, 158, 178), (186, 84, 110)), "apple": ("round", (232, 74, 62), (150, 30, 30)),
        "orange": ("round", (250, 152, 40), (196, 96, 10)), "circle": ("round", (255, 138, 61), (15, 94, 99)),
        "chocolate": ("bar", (126, 74, 44), (74, 40, 22)), "bar": ("bar", (255, 138, 61), (15, 94, 99))}
_FRACTION = re.compile(r"(?<![\d/.])(\d{1,2})\s?/\s?(\d{1,2})(?![\d/])")
_ONE_SIGN = {"½": "1/2", "⅓": "1/3", "⅔": "2/3", "¼": "1/4", "¾": "3/4", "⅕": "1/5", "⅙": "1/6", "⅛": "1/8"}


def clean_fraction(raw: Any) -> list[dict[str, Any]]:
    """The fractions a scene shows (at most 3), or [] when one of them cannot be drawn exactly."""
    out: list[dict[str, Any]] = []
    for item in raw if isinstance(raw, list) else [raw] if isinstance(raw, dict) else []:
        if not isinstance(item, dict):
            return []
        num, den = _num(item.get("num"), -1), _num(item.get("den"), -1)
        if num != int(num) or den != int(den) or not 2 <= den <= 12 or not 0 <= num <= den:
            return []
        thing = str(item.get("thing") or "").strip().lower()
        sign = str(item.get("sign") or "").strip()
        out.append({"num": int(num), "den": int(den), "thing": thing if thing in _CUT else "circle",
                    "sign": ({**_SIGNS, "=": "=", "<": "<", ">": ">"}.get(sign, "")) if out else ""})
    return out if len(out) <= 3 else []


def fractions_said(caption: str) -> list[tuple[int, int]]:
    """Every n/d the sentence says that is a part of a whole (1/2, 3/8 ...)."""
    text = str(caption or "")
    for one, plain in _ONE_SIGN.items():
        text = text.replace(one, f" {plain} ")
    found = [(int(n), int(d)) for n, d in _FRACTION.findall(text)]
    return [f for f in found if 2 <= f[1] <= 12 and 1 <= f[0] <= f[1]]


_TIMES = re.compile(r"(?<![\d.])(\d{1,2})\s?[×xX*]\s?(\d{1,2})(?![\d.])")


def product_said(caption: str) -> tuple[int, int] | None:
    """The first a × b the sentence says that fits on one picture (a, b 1-12, at most 60 things); None otherwise."""
    for a, b in _TIMES.findall(str(caption or "")):
        a, b = int(a), int(b)
        if 1 <= a <= 12 and 1 <= b <= 12 and 2 <= a * b <= 60:
            return a, b
    return None


def fraction_for(slide: dict[str, str], given: list[dict[str, Any]], show: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """The fractions to draw for one slide. Phone test 2026-12-16 (class 5, fractions): "an apple cut into 3, one piece is
    1/3" was drawn as "3 apples x 1 apple". The picture always shows the numbers the SENTENCE says: a model fraction the
    sentence does not say is dropped, and a "how many" picture for a fraction sentence becomes the fraction itself."""
    said = fractions_said(slide.get("caption", ""))
    if given and (not said or all((g["num"], g["den"]) in said for g in given)):
        return given
    if said and (given or show):
        thing = given[0]["thing"] if given else "circle"
        return [{"num": n, "den": d, "thing": thing, "sign": ""} for n, d in list(dict.fromkeys(said))[:3]]
    return []


# ---------- drawing ----------

def _fit(draw, text: str, max_w: float, max_h: float, start: int):
    return diagram_file._fit(draw, text, max_w, max_h, start)


_EMOJI_FONTS = ("/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf", "/usr/share/fonts/noto/NotoColorEmoji.ttf")
_emoji_font: Any = None


# Owner phone test 2026-12-18 (7 times table): the 📅 picture says "July" in English letters. A picture with English
# words drawn inside becomes the nearest wordless one ("" = no picture, the card shows its name only).
WORDY_EMOJI = {"📅": "🗓", "📆": "🗓", "🆗": "👍", "🆕": "✨", "🆓": "", "🔝": "⬆", "🔙": "⬅", "🔜": "➡", "🔚": "",
               "🔛": "", "🆙": "⬆", "🆒": "😎", "🆘": "🚨", "🏧": "🏦", "🚾": "🚻", "🔤": "", "🔠": "", "🔡": "",
               "🅰": "", "🅱": "", "🆎": "", "🅾": "", "🆑": "", "🆔": "🪪", "🆚": "", "💯": "", "🔟": "", "™": "",
               "©": "", "®": "", "🛂": "", "🛃": "", "🛄": "", "🛅": ""}


def _emoji_picture(icon: str, size: int):
    """The cartoon picture of a part: the colour emoji drawn big (free Noto Color Emoji font, installed in the
    Dockerfile), as an RGBA image `size` px wide; None when the font or the picture is missing (then the box is
    drawn with the name only, as before)."""
    global _emoji_font
    icon = WORDY_EMOJI.get(icon.replace("\ufe0f", ""), icon)
    if not icon or size < 24:
        return None
    try:
        from PIL import Image, ImageDraw, ImageFont

        if _emoji_font is None:
            path = next((p for p in _EMOJI_FONTS if os.path.exists(p)), "")
            _emoji_font = ImageFont.truetype(path, 109) if path else False
        if not _emoji_font:
            return None
        art = Image.new("RGBA", (220, 160), (0, 0, 0, 0))
        ImageDraw.Draw(art).text((4, 4), icon, font=_emoji_font, embedded_color=True)
        bbox = art.getbbox()
        if bbox is None:
            return None
        art = art.crop(bbox)
        scale = size / max(art.width, art.height)
        return art.resize((max(1, int(art.width * scale)), max(1, int(art.height * scale))), Image.LANCZOS)
    except Exception:
        return None


def draw_scene(diagram: dict[str, Any], focus: list[int], title: str) -> bytes:
    """One scene: the whole thing drawn, the scene's parts lit (orange ring + tint), the others faded."""
    from PIL import Image, ImageDraw

    image = Image.new("RGB", (W, H), (255, 252, 245))
    draw = ImageDraw.Draw(image)
    top, side = 90, 40
    scale = min((W - 2 * side) / 100.0, (H - top - 30) / 75.0)
    left = (W - 100 * scale) / 2

    def box(p):
        return (left + p["x"] * scale, top + p["y"] * scale, left + (p["x"] + p["w"]) * scale,
                top + (p["y"] + p["h"]) * scale)

    lit = set(focus)
    for a, b in diagram["arrows"]:
        ax0, ay0, ax1, ay1 = box(diagram["parts"][a])
        bx0, by0, bx1, by1 = box(diagram["parts"][b])
        start, end = ((ax0 + ax1) / 2, (ay0 + ay1) / 2), ((bx0 + bx1) / 2, (by0 + by1) / 2)
        hot = a in lit or b in lit
        draw.line([start, end], fill=(255, 138, 61) if hot else (200, 188, 170), width=6 if hot else 4)
        draw.ellipse([end[0] - 8, end[1] - 8, end[0] + 8, end[1] + 8], fill=(255, 138, 61) if hot else (200, 188, 170))
    for index, part in enumerate(diagram["parts"]):
        x0, y0, x1, y1 = box(part)
        fill, line = diagram_file._COLORS[part["color"]]
        faded = bool(lit) and index not in lit
        icon = _emoji_picture(part.get("icon", ""), int(min(x1 - x0, (y1 - y0) * 0.72) - 12)) if part.get("icon") else None
        if icon is not None:
            fill, line = (255, 255, 255), (226, 214, 196)
        if faded:
            fill, line, ink = (246, 242, 235), (214, 205, 190), (150, 140, 128)
        else:
            ink = (43, 26, 11)
        if index in lit:
            draw.rounded_rectangle([x0 - 10, y0 - 10, x1 + 10, y1 + 10], radius=22, outline=(255, 138, 61), width=8)
            fill = (255, 227, 199)
        draw.rounded_rectangle([x0, y0, x1, y1], radius=14, fill=fill, outline=line, width=4)
        if icon is not None:
            if faded:
                grey = icon.convert("LA").convert("RGBA")
                grey.putalpha(icon.getchannel("A").point(lambda a: int(a * 0.35)))
                icon = grey
            label_h = (y1 - y0) * 0.28
            image.paste(icon, (int((x0 + x1) / 2 - icon.width / 2), int(y0 + ((y1 - y0) - label_h) / 2 - icon.height / 2 + 4)),
                        icon)
            font, tw, th = _fit(draw, part["label"], (x1 - x0) - 12, label_h - 4, 30)
            draw.text(((x0 + x1) / 2 - tw / 2, y1 - label_h + (label_h - th) / 2 - 6), part["label"], font=font, fill=ink)
            continue
        font, tw, th = _fit(draw, part["label"], (x1 - x0) - 12, (y1 - y0) - 8, 34)
        draw.text(((x0 + x1) / 2 - tw / 2, (y0 + y1) / 2 - th / 2 - 4), part["label"], font=font, fill=ink)
    font, tw, th = _fit(draw, title, W - 120, 52, 40)
    draw.rounded_rectangle([40, 24, 40 + tw + 36, 24 + th + 26], radius=14, fill=(15, 94, 99))
    draw.text((58, 30), title, font=font, fill=(255, 255, 255))
    out = io.BytesIO()
    image.save(out, format="PNG", optimize=True)
    return out.getvalue()


def draw_photo_step(photo: bytes, parts: list[dict[str, Any]], focus: int, number: int, title: str) -> bytes:
    """One step on the person's own photo: every part numbered, the step's part ringed in orange."""
    from PIL import Image, ImageDraw, ImageOps

    image = ImageOps.exif_transpose(Image.open(io.BytesIO(photo))).convert("RGB")
    image.thumbnail((W, 1440))
    w, h = image.size
    canvas = Image.new("RGB", (w, h + 90), (15, 94, 99))
    canvas.paste(image, (0, 90))
    draw = ImageDraw.Draw(canvas)
    for index, part in enumerate(parts):
        y0, x0, y1, x1 = part["box"]
        bx0, by0, bx1, by1 = x0 * w / 1000, 90 + y0 * h / 1000, x1 * w / 1000, 90 + y1 * h / 1000
        hot = index == focus
        if hot:
            draw.rounded_rectangle([bx0, by0, bx1, by1], radius=12, outline=(255, 138, 61), width=8)
        cx, cy, r = bx0 + 6, by0 + 6, 24 if hot else 18
        draw.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(255, 138, 61) if hot else (255, 255, 255),
                     outline=(43, 26, 11), width=2)
        label = str(index + 1)
        font, tw, th = _fit(draw, label, r * 1.6, r * 1.6, 30 if hot else 24)
        draw.text((cx - tw / 2, cy - th / 2 - 4), label, font=font, fill=(43, 26, 11))
    head = f"{number}. {title}"
    font, tw, th = _fit(draw, head, w - 40, 54, 40)
    draw.text((20, (90 - th) / 2 - 4), head, font=font, fill=(255, 255, 255))
    out = io.BytesIO()
    canvas.save(out, format="PNG", optimize=True)
    return out.getvalue()


# ---------- keeping a story ----------

def count_spots(count: int, w: float, h: float) -> tuple[int, int]:
    """(columns, rows) that give `count` pictures the biggest size in a w x h space."""
    best, size = (1, count), 0.0
    for cols in range(1, count + 1):
        rows = -(-count // cols)
        now = min(w / cols, h / rows)
        if now > size + 1e-6:
            best, size = (cols, rows), now
    return best


def draw_count_scene(show: list[dict[str, Any]], title: str) -> bytes:
    """Phone test 2026-12-16 ("teach my nursery child 1 to 5 with pictures"): "count two flowers" showed ONE flower. A
    scene about how many shows exactly that many big pictures, with the sign between the groups of a sum."""
    from PIL import Image, ImageDraw

    image = Image.new("RGB", (W, H), (255, 252, 245))
    draw = ImageDraw.Draw(image)
    top, side, gap, sign_w = 110, 40, 24, 70
    signs = sum(1 for g in show if g["sign"])
    room = W - 2 * side - gap * (len(show) - 1) - sign_w * signs
    # Every group gets room by how many pictures it holds (at least a fifth), so all pictures stay near one size.
    shares = [max(g["count"] ** 0.5, 1.0) for g in show]
    x = float(side)
    for group, share in zip(show, shares):
        if group["sign"]:
            font, tw, th = _fit(draw, group["sign"], sign_w - 8, 90, 84)
            draw.text((x + (sign_w - tw) / 2, top + (H - top - 30) / 2 - th / 2 - 10), group["sign"], font=font,
                      fill=(43, 26, 11))
            x += sign_w
        width = room * share / sum(shares)
        bottom = H - 30
        draw.rounded_rectangle([x, top, x + width, bottom], radius=22, fill=(255, 255, 255), outline=(255, 138, 61),
                               width=5)
        label_h = 62 if group["label"] else 0
        inner_w, inner_h = width - 36, bottom - top - 36 - label_h
        cols, rows = count_spots(group["count"], inner_w, inner_h)
        cell_w, cell_h = inner_w / cols, inner_h / rows
        size = int(min(cell_w, cell_h) * 0.86)
        art = _emoji_picture(group["icon"], size)
        for n in range(group["count"]):
            row, col = divmod(n, cols)
            in_row = min(cols, group["count"] - row * cols)  # the last row stands in the middle
            cx = x + 18 + inner_w / 2 + (col - (in_row - 1) / 2) * cell_w
            cy = top + 18 + (row + 0.5) * cell_h
            if art is not None:
                image.paste(art, (int(cx - art.width / 2), int(cy - art.height / 2)), art)
            else:
                half = size * 0.42
                draw.ellipse([cx - half, cy - half, cx + half, cy + half], fill=(255, 138, 61), outline=(43, 26, 11), width=4)
        if group["label"]:
            # hands that show fingers carry the fingers' number ("10 fingers" under two hands, never "2 fingers")
            text = (f"{group['shown']} {group['label']}" if group.get("shown") else group["label"]
                    if group["icon"].startswith("✋") and group["count"] == 1 else f"{group['count']} {group['label']}")
            font, tw, th = _fit(draw, text, inner_w, label_h - 10, 40)
            draw.text((x + width / 2 - tw / 2, bottom - label_h + (label_h - th) / 2 - 12), text, font=font, fill=(43, 26, 11))
        x += width + gap
    font, tw, th = _fit(draw, title, W - 120, 52, 40)
    draw.rounded_rectangle([40, 24, 40 + tw + 36, 24 + th + 26], radius=14, fill=(15, 94, 99))
    draw.text((58, 30), title, font=font, fill=(255, 255, 255))
    out = io.BytesIO()
    image.save(out, format="PNG", optimize=True)
    return out.getvalue()


def draw_times_scene(a: int, b: int, title: str, icon: str = "") -> bytes:
    """Phone test 2026-12-18 ("teach the 7 table"): "7 × 3 = 21" was a boy with two hands. a × b = b rows of a things,
    each row ending with the running total (7, 14, 21), so the picture IS the table."""
    from PIL import Image, ImageDraw

    image = Image.new("RGB", (W, H), (255, 252, 245))
    draw = ImageDraw.Draw(image)
    top, side, total_w = 112, 40, 150
    rows_h = (H - top - 30) / b
    cell = min((W - 2 * side - total_w - 30) / a, rows_h * 0.9)
    size = int(cell * 0.82)
    art = _emoji_picture(icon or "⭐", size)
    for r in range(b):
        y0 = top + r * rows_h
        draw.rounded_rectangle([side, y0 + 4, W - side - total_w - 10, y0 + rows_h - 4], radius=16,
                               fill=(255, 255, 255), outline=(255, 138, 61), width=4)
        for c in range(a):
            cx = side + 16 + (c + 0.5) * cell
            cy = y0 + rows_h / 2
            if art is not None:
                image.paste(art, (int(cx - art.width / 2), int(cy - art.height / 2)), art)
            else:
                half = size * 0.42
                draw.ellipse([cx - half, cy - half, cx + half, cy + half], fill=(255, 138, 61), outline=(43, 26, 11), width=3)
        total = str(a * (r + 1))
        font, tw, th = _fit(draw, total, total_w - 20, rows_h * 0.8, 64)
        bx = W - side - total_w
        draw.rounded_rectangle([bx, y0 + 4, W - side, y0 + rows_h - 4], radius=16, fill=(15, 94, 99))
        draw.text((bx + (total_w - tw) / 2, y0 + rows_h / 2 - th / 2 - 8), total, font=font, fill=(255, 255, 255))
    font, tw, th = _fit(draw, title, W - 120, 52, 40)
    draw.rounded_rectangle([40, 24, 40 + tw + 36, 24 + th + 26], radius=14, fill=(15, 94, 99))
    draw.text((58, 30), title, font=font, fill=(255, 255, 255))
    out = io.BytesIO()
    image.save(out, format="PNG", optimize=True)
    return out.getvalue()


def _folder(database_path: str) -> str:
    return diagram_file.folder(database_path)


def _kept(database_path: str) -> str:
    return diagram_file.kept_folder(database_path)


def save_story(database_path: str, slides: list[dict[str, str]], pictures: list[str], language: str,
               question: str = "", *, keep: bool = True) -> str:
    """keep=False = a story drawn on the person's OWN photo: it still goes after 24 h, like the photo."""
    token = secrets.token_hex(16)
    path = os.path.join(_kept(database_path) if keep else _folder(database_path), f"story_{token}.json")
    with open(path, "w", encoding="utf-8") as handle:
        json.dump({"slides": slides, "pictures": pictures, "language": language, "at": time.time(), "v": STORY_VERSION},
                  handle, ensure_ascii=False)
    if question and keep:
        remember_question(database_path, question, language, token)
    return token


def load_story(database_path: str, token: str) -> dict[str, Any] | None:
    if not _TOKEN.match(str(token or "")):
        return None
    try:
        with open(os.path.join(_kept(database_path), f"story_{token}.json"), encoding="utf-8") as handle:
            return json.load(handle)
    except (OSError, ValueError):
        pass
    path = os.path.join(_folder(database_path), f"story_{token}.json")  # a story made before 2026-12-04 (24 h)
    try:
        if time.time() - os.path.getmtime(path) > KEEP_SECONDS:
            return None
        with open(path, encoding="utf-8") as handle:
            return json.load(handle)
    except (OSError, ValueError):
        return None


# Raised when stories are drawn in a new way: the same question is then drawn again (see question_key).
STORY_VERSION = "10"


def question_key(question: str, language: str) -> str:
    """The same question in other spacing / case / punctuation -> the same key (any script)."""
    import hashlib

    words = re.sub(r"[^\w\s]", " ", str(question or "").lower())
    words = " ".join(words.split())[:300]
    lang = str(language or "en").split("-")[0].lower()[:5]
    # "8" = moon / clock / circuit drawn as themselves (2026-12-19). "7" = a × b drawn as rows (2026-12-18). "6" = labels in the scenes' own letters (2026-12-18). "5" = numbers drawn with one thing per picture (2026-12-17). "4" = stories drawn as real scenes (2026-12-16 night; 3 = counts and fractions right): an older kept one may teach it wrong.
    return hashlib.sha256(f"{STORY_VERSION}|{lang}|{words}".encode("utf-8")).hexdigest()[:32] if len(words) >= 6 else ""


KEPT_MB = 200  # all kept stories together (env ASKODOX_STORY_CACHE_MB); like the voice cache, on the same 2 GB disk
_KEPT_FILE = re.compile(r"^(?:[0-9a-f]{32}\.png|story_[0-9a-f]{32}\.(?:json|mp4)|ask_[0-9a-f]{32}\.txt)$")


def trim_kept(database_path: str, max_bytes: int | None = None) -> dict[str, int]:
    """Kept stories stay (owner 2026-12-04), but not without an end (full audit 2026-12-28). Only when they are over the
    limit, down to 80 % of it: first the videos of the stories nobody opened for longest (made again when opened), then
    stories of an older drawing version (no question finds them any more), then the longest unopened ones, each whole.
    Half-written files go after an hour. An old chat that shows a removed picture simply shows none."""
    if max_bytes is None:
        try:
            max_bytes = max(20, int(os.getenv("ASKODOX_STORY_CACHE_MB", "") or KEPT_MB)) * 1024 * 1024
        except ValueError:
            max_bytes = KEPT_MB * 1024 * 1024
        max_bytes = volume.cache_end(_kept(database_path), max_bytes)
    base, now = _kept(database_path), time.time()
    files: dict[str, tuple[float, int]] = {}
    for entry in os.scandir(base):
        try:
            info = entry.stat(follow_symlinks=False)
        except OSError:
            continue
        if ".part" in entry.name and now - info.st_mtime > 3600:
            _remove(entry.path)
        elif _KEPT_FILE.match(entry.name):
            files[entry.name] = (info.st_mtime, info.st_size)
    total = sum(size for _, size in files.values())
    out = {"files": len(files), "bytes": total, "removed": 0, "freed": 0, "limit": max_bytes}
    if total <= max_bytes:
        return out

    def drop(name: str) -> None:
        if name in files and _remove(os.path.join(base, name)):
            out["removed"] += 1
            out["freed"] += files.pop(name)[1]

    target = int(max_bytes * 0.8)
    stories = []
    for name in [n for n in files if n.startswith("story_") and n.endswith(".json")]:
        story = load_story(database_path, name[6:38]) or {}
        pictures = [str(url).rsplit("/", 1)[-1] + ".png" for url in story.get("pictures") or []]
        opened = max([files[n][0] for n in (name, f"story_{name[6:38]}.mp4", *pictures) if n in files])
        stories.append((story.get("v") == STORY_VERSION, opened, name[6:38], pictures))
    for _new, _opened, token, _pictures in sorted(stories, key=lambda s: s[1]):
        if total - out["freed"] <= target:
            break
        drop(f"story_{token}.mp4")
    for _new, _opened, token, pictures in sorted(stories):
        if total - out["freed"] <= target:
            break
        for name in (f"story_{token}.json", *pictures):
            drop(name)
    owned = {name for _n, _o, _t, pictures in stories for name in pictures}
    for name in sorted((n for n in files if n.endswith(".png") and n not in owned), key=lambda n: files[n][0]):
        if total - out["freed"] <= target:
            break
        drop(name)  # a picture no story holds (its story was never written, or went before)
    for name in [n for n in files if n.startswith("ask_") and now - files[n][0] > 3600]:
        try:
            with open(os.path.join(base, name), encoding="utf-8") as handle:
                token = handle.read().strip()
        except OSError:
            continue
        if f"story_{token}.json" not in files:
            drop(name)
    out.update(files=len(files), bytes=total - out["freed"])
    return out


def _remove(path: str) -> bool:
    try:
        os.remove(path)
        return True
    except OSError:
        return False


def remember_question(database_path: str, question: str, language: str, token: str) -> None:
    key = question_key(question, language)
    if not key:
        return
    try:
        with open(os.path.join(_kept(database_path), f"ask_{key}.txt"), "w", encoding="utf-8") as handle:
            handle.write(token)
    except OSError:
        pass


def story_for_question(database_path: str, question: str, language: str) -> tuple[str, dict[str, Any]] | None:
    """(token, story) already made for this same question, or None. Reusing it costs nothing."""
    key = question_key(question, language)
    if not key:
        return None
    try:
        with open(os.path.join(_kept(database_path), f"ask_{key}.txt"), encoding="utf-8") as handle:
            token = handle.read().strip()
    except OSError:
        return None
    story = load_story(database_path, token)
    if not story or len(story.get("slides") or []) < 2 or len(story.get("pictures") or []) != len(story["slides"]):
        return None
    return token, story


def story_lines(story: dict[str, Any]) -> str:
    return "\n".join(f"@@ {i + 1} | {s['title']} | {s['caption']}" for i, s in enumerate(story["slides"]))


# "Show it as a video" in the person's own words (owner 2026-12-04: a video ONLY when asked).
_WANTS_VIDEO = re.compile(r"(వీడియో|వీడియోగా|video|vedio|veedio|वीडियो|विडियो|வீடியோ|ವೀಡಿಯೊ|വീഡിയോ)", re.IGNORECASE)


def wants_video(user_text: str) -> bool:
    return bool(_WANTS_VIDEO.search(str(user_text or "")))


def _picture_url(base_url: str, token: str) -> str:
    return diagram_file.url_for(base_url, token)


def video_url(base_url: str, token: str) -> str:
    return diagram_file.url_for(base_url, token).replace("/api/in-app/files/png/", "/api/in-app/explain/") + "/video"


# ---------- the two ways in ----------

def draw_fraction_scene(fractions: list[dict[str, Any]], title: str) -> bytes:
    """A whole cut into equal pieces with the taken ones coloured, and the fraction written big under it."""
    import math

    from PIL import Image, ImageDraw

    image = Image.new("RGB", (W, H), (255, 252, 245))
    draw = ImageDraw.Draw(image)
    top, side, sign_w, number_h = 110, 40, 80, 170
    signs = sum(1 for f in fractions if f["sign"])
    gap = 30
    width = (W - 2 * side - sign_w * signs - gap * (len(fractions) - 1)) / len(fractions)
    x = float(side)
    ink, pale, pale_edge = (43, 26, 11), (247, 241, 230), (170, 156, 138)
    for item in fractions:
        space = H - top - 24 - number_h
        if item["sign"]:
            font, tw, th = _fit(draw, item["sign"], sign_w - 8, 90, 84)
            draw.text((x + (sign_w - tw) / 2, top + space / 2 - th / 2 - 10), item["sign"], font=font, fill=ink)
            x += sign_w
        shape, fill, edge = _CUT[item["thing"]]
        num, den = item["num"], item["den"]
        box_w = int(width)
        big = Image.new("RGB", (box_w * 2, int(space) * 2), (255, 252, 245))
        bd = ImageDraw.Draw(big)
        if shape == "round":
            size = min(box_w, int(space)) * 2 - 24
            cx, cy, rad = big.width / 2, big.height / 2, size / 2
            rim = rad * 0.1
            bd.ellipse([cx - rad, cy - rad, cx + rad, cy + rad], fill=edge)
            inner = rad - rim
            for n in range(den):
                a0, a1 = -90 + 360 * n / den, -90 + 360 * (n + 1) / den
                bd.pieslice([cx - inner, cy - inner, cx + inner, cy + inner], a0, a1, fill=fill if n < num else pale)
                if n < num and item["thing"] == "pizza":  # a few round toppings, kept inside the slice
                    mid = math.radians((a0 + a1) / 2)
                    dot = min(inner * 0.13, inner * 0.62 * math.sin(math.pi / den) * 0.6)
                    for reach in (0.62,) if den > 6 else (0.42, 0.74):
                        px, py = cx + inner * reach * math.cos(mid), cy + inner * reach * math.sin(mid)
                        bd.ellipse([px - dot, py - dot, px + dot, py + dot], fill=(206, 60, 40))
            for n in range(den):
                a = math.radians(-90 + 360 * n / den)
                bd.line([(cx, cy), (cx + inner * math.cos(a), cy + inner * math.sin(a))], fill=ink, width=8)
        else:
            rows = 2 if den % 2 == 0 and den > 4 else 1
            cols = den // rows
            bw = big.width - 24
            bh = min(big.height - 24, bw * (0.62 if rows == 2 else 0.5))
            x0, y0 = 12, (big.height - bh) / 2
            for n in range(den):
                row, col = divmod(n, cols)
                cell = [x0 + bw * col / cols + 5, y0 + bh * row / rows + 5, x0 + bw * (col + 1) / cols - 5,
                        y0 + bh * (row + 1) / rows - 5]
                bd.rounded_rectangle(cell, radius=18, fill=fill if n < num else pale, outline=edge if n < num else pale_edge,
                                     width=8)
        image.paste(big.resize((box_w, int(space)), Image.LANCZOS), (int(x), top))
        mid, y = x + width / 2, top + space + 8
        font, _, _ = _fit(draw, "12", 130, 66, 62)
        for text, at in ((str(num), y), (str(den), y + 82)):
            draw.text((mid, at + 34), text, font=font, fill=(15, 94, 99), anchor="mm")
        draw.line([(mid - 46, y + 75), (mid + 46, y + 75)], fill=ink, width=7)
        x += width + gap
    font, tw, th = _fit(draw, title, W - 120, 52, 40)
    draw.rounded_rectangle([40, 24, 40 + tw + 36, 24 + th + 26], radius=14, fill=(15, 94, 99))
    draw.text((58, 30), title, font=font, fill=(255, 255, 255))
    out = io.BytesIO()
    image.save(out, format="PNG")
    return out.getvalue()


def pictures_for_story(writer: Any, database_path: str, base_url: str, reply: str,
                       language: str, question: str = "", scene_writer: Any = None) -> dict[str, Any] | None:
    """{token, pictures: [{caption, url}]} for the reply's picture story, or None (no story / nothing drawn)."""
    slides = slides_of(reply)
    if not slides or writer is None:
        return None
    scenes = "\n".join(f"{i + 1}. {s['title']}: {s['caption']}" for i, s in enumerate(slides))
    script = scenes_script(scenes)
    scenes += _script_line(script)
    from app.services import scene_draw

    # Real scenes first; the cards (and countings / fractions) only for the scenes that have none.
    real = [] if any(fractions_said(s["caption"]) for s in slides) else real_scenes(scene_writer or writer, scenes, len(slides))
    for _, items in real:
        for item in items:
            item["label"] = label_in_script(item.get("label", ""), script)
    # A number in the sentence and the same little pictures again and again = maybe a counting scene: ask for the exact
    # "show" too, and let it win (a wrong number of pictures teaches a wrong thing).
    many = any(scene_draw.repeats(items) for _, items in real)
    whole = bool(real) and not many and all(scene_draw.worth_drawing(items) for _, items in real)
    diagram = None
    if not whole:
        try:
            diagram = clean_diagram(_json(writer(_SCENE_PROMPT % {"scenes": scenes})), len(slides))
        except Exception:
            diagram = None
        if diagram is None and not (real and all(scene_draw.worth_drawing(items) for _, items in real)):
            return None
        if diagram is not None:
            for part in diagram["parts"]:
                part["label"] = label_in_script(part["label"], script)
            for groups in diagram["show"]:
                for group in groups:
                    group["label"] = label_in_script(group.get("label", ""), script)
    counting = diagram is not None and counts_things(diagram["show"])
    if counting and sum(1 for s in diagram["show"] if len(s) > 1) * 2 <= len(slides):
        # Teaching numbers, not sums: one kind of thing a picture ("five" was drawn as a hand + a flower).
        # A sum of one kind (2 🍎 + 3 🍎 = "all together") stays whole: only mixed kinds are cut (real-model run).
        diagram["show"] = [s[:1] if len({g["icon"] for g in s}) > 1 else s for s in diagram["show"]]
    urls = []
    keep = volume.room_for(_folder(database_path))  # a disk that runs low: this story lives a day, like other pictures
    for i, slide in enumerate(slides):
        slide = {**slide, "title": diagram_file.glyph_safe(slide["title"])}
        try:
            times = None if fractions_said(slide["caption"]) else product_said(slide["caption"])
            if times:
                png = draw_times_scene(times[0], times[1], slide["title"])
                urls.append(_picture_url(base_url, diagram_file.store(database_path, png, keep=keep)))
                continue
            exact = counting and bool(diagram["show"][i])
            if real and not exact and scene_draw.worth_drawing(real[i][1]):
                png = scene_draw.draw(real[i][1], real[i][0], slide["title"], _emoji_picture)
                urls.append(_picture_url(base_url, diagram_file.store(database_path, png, keep=keep)))
                continue
            focus, show, given = diagram["focus"][i], diagram["show"][i], diagram["fraction"][i]
            fraction = fraction_for(slide, given, show)
            png = (draw_fraction_scene(fraction, slide["title"]) if fraction
                   else draw_count_scene(show, slide["title"]) if show else draw_scene(diagram, focus, slide["title"]))
        except Exception:
            return None
        urls.append(_picture_url(base_url, diagram_file.store(database_path, png, keep=keep)))
    token = save_story(database_path, slides, urls, language, question, keep=keep)
    return {"token": token, "pictures": [{"caption": s["caption"], "url": u} for s, u in zip(slides, urls)]}


def guide_from_photo(image_service: Any, database_path: str, base_url: str, photo: bytes, mime: str,
                     question: str, language: str) -> dict[str, Any] | None:
    """The person's photo + "how do I use this?" -> {token, lines (the '@@' story), pictures}; None when unread."""
    if image_service is None or not hasattr(image_service, "analyze_with_prompt"):
        return None
    lang_name = {"te": "Telugu", "hi": "Hindi", "ta": "Tamil", "kn": "Kannada", "ml": "Malayalam", "bn": "Bengali",
                 "mr": "Marathi", "gu": "Gujarati"}.get(str(language or "")[:2], "the language of the question")
    try:
        payload, _calls = image_service.analyze_with_prompt(
            [(photo, mime)], _PHOTO_PROMPT % {"question": str(question or "")[:300], "language": lang_name}, fast=True)
    except Exception:
        return None
    data = _json(payload) or {}
    parts = []
    for raw in (data.get("parts") or [])[:10]:
        box = raw.get("box") if isinstance(raw, dict) else None
        if isinstance(box, list) and len(box) == 4:
            y0, x0, y1, x1 = (min(max(_num(v), 0.0), 1000.0) for v in box)
            if y1 > y0 and x1 > x0:
                parts.append({"label": str(raw.get("label") or "").strip()[:30], "box": [y0, x0, y1, x1]})
    steps = []
    for raw in (data.get("steps") or [])[:6]:
        if isinstance(raw, dict) and str(raw.get("say") or "").strip():
            part = int(_num(raw.get("part"), -1))
            steps.append({"title": str(raw.get("title") or "").strip()[:40] or "•",
                          "caption": str(raw["say"]).strip()[:240],
                          "part": part if 0 <= part < len(parts) else -1})
    if len(steps) < 2:
        return None
    urls = []
    for number, step in enumerate(steps, 1):
        try:
            png = draw_photo_step(photo, parts, step["part"], number, step["title"])
        except Exception:
            return None
        urls.append(_picture_url(base_url, diagram_file.store(database_path, png)))
    slides = [{"title": s["title"], "caption": s["caption"]} for s in steps]
    token = save_story(database_path, slides, urls, language, keep=False)
    lines = "\n".join(f"@@ {i + 1} | {s['title']} | {s['caption']}" for i, s in enumerate(slides))
    return {"token": token, "lines": lines, "product": str(data.get("product") or "").strip()[:60],
            "pictures": [{"caption": s["caption"], "url": u} for s, u in zip(slides, urls)]}


# ---------- the video, made only when tapped ----------

def _frame_with_caption(picture: bytes, caption: str) -> bytes:
    from PIL import Image, ImageDraw

    image = Image.open(io.BytesIO(picture)).convert("RGB")
    image.thumbnail((W, 1200))
    w, h = image.size
    frame = Image.new("RGB", (W, 1350), (255, 252, 245))
    frame.paste(image, ((W - w) // 2, max(0, (1000 - h) // 2)))
    draw = ImageDraw.Draw(frame)
    draw.rectangle([0, 1010, W, 1350], fill=(15, 94, 99))
    font = diagram_file._font(40, caption)
    lines, line = [], ""
    for word in caption.split():
        trial = (line + " " + word).strip()
        if draw.textlength(trial, font=font) <= W - 100 or not line:
            line = trial
        else:
            lines.append(line)
            line = word
    lines.append(line)
    y = 1040
    for text in lines[:5]:
        draw.text((50, y), text, font=font, fill=(255, 255, 255))
        y += 58
    out = io.BytesIO()
    frame.save(out, format="PNG")
    return out.getvalue()


def _ffmpeg() -> str:
    """The bundled ffmpeg (production has NO system ffmpeg: the story video 404'd as "expired", owner 2026-12-04)."""
    try:
        import imageio_ffmpeg

        return imageio_ffmpeg.get_ffmpeg_exe()
    except Exception:
        import shutil

        return shutil.which("ffmpeg") or "ffmpeg"


_VIDEO_LOCKS: dict[str, Any] = {}


def make_video(container: Any, database_path: str, token: str) -> bytes | None:
    """The story as an MP4 (picture + caption + voice per scene), cached beside the story. None when it can't.
    One maker per story: a tap while the background maker runs waits for the same file."""
    import threading

    from app.services.shared_memory import one_at_a_time

    lock = _VIDEO_LOCKS.setdefault(token, threading.Lock())
    with lock, one_at_a_time("story-video-" + token[:1]):  # also in another process of the server
        try:
            return _make_video(container, database_path, token)
        finally:
            if len(_VIDEO_LOCKS) > 200:
                _VIDEO_LOCKS.pop(next(iter(_VIDEO_LOCKS)), None)


def make_video_soon(container: Any, database_path: str, token: str) -> None:
    """Owner 2026-12-04: start making the story video when the answer goes out, so the tap plays at once."""
    import threading

    def run() -> None:
        try:
            made = make_video(container, database_path, token) is not None
            print(f"ASKODOX EXPLAINER VIDEO: made={made} early=True", flush=True)
        except Exception:
            pass

    threading.Thread(target=carry(run), name="explainer-video", daemon=True).start()


def _make_video(container: Any, database_path: str, token: str) -> bytes | None:
    story = load_story(database_path, token)
    if story is None:
        return None
    kept = os.path.exists(os.path.join(_kept(database_path), f"story_{token}.json"))
    cached = os.path.join(_kept(database_path) if kept else _folder(database_path), f"story_{token}.mp4")
    if os.path.exists(cached):
        with open(cached, "rb") as handle:
            data = handle.read()
        if kept:
            os.utime(cached)  # looked at now (trim_kept)
        return data
    from app.services.product_video import synthesize

    work = tempfile.mkdtemp(prefix="explain_")
    pieces = []
    try:
        for index, (slide, url) in enumerate(zip(story["slides"], story["pictures"])):
            picture = diagram_file.read(database_path, url.rsplit("/", 1)[-1])
            if picture is None:
                return None
            frame = os.path.join(work, f"f{index}.png")
            with open(frame, "wb") as handle:
                handle.write(_frame_with_caption(picture, slide["caption"]))
            audio, _path = synthesize(container, slide["caption"], "automatic")
            piece = os.path.join(work, f"p{index}.mp4")
            args = [_ffmpeg(), "-y", "-loglevel", "error", "-loop", "1", "-i", frame]
            if audio:
                voice = os.path.join(work, f"a{index}.mp3")
                with open(voice, "wb") as handle:
                    handle.write(audio)
                args += ["-i", voice, "-shortest"]
            else:
                args += ["-f", "lavfi", "-i", "anullsrc=r=44100:cl=mono", "-t", str(2 + len(slide["caption"]) // 14)]
            args += ["-vf", "scale=720:900,format=yuv420p", "-c:v", "libx264", "-preset", "veryfast", "-tune",
                     "stillimage", "-r", "25", "-c:a", "aac", "-ar", "44100", "-ac", "1", "-b:a", "96k", piece]
            if video_turns.run(args, timeout=120).returncode != 0:
                return None
            pieces.append(piece)
        listing = os.path.join(work, "list.txt")
        with open(listing, "w") as handle:
            handle.write("".join(f"file '{p}'\n" for p in pieces))
        out = os.path.join(work, "story.mp4")
        if video_turns.run([_ffmpeg(), "-y", "-loglevel", "error", "-f", "concat", "-safe", "0", "-i", listing, "-c",
                            "copy", "-movflags", "+faststart", out], timeout=120, quick=True).returncode != 0:
            return None
        with open(out, "rb") as handle:
            data = handle.read()
        if not kept:
            volume.save_for_a_day(_folder(database_path), os.path.basename(cached), data, KEEP_SECONDS)
        elif volume.room_for(cached, len(data)):
            volume.save_whole(cached, data)
        return data
    except Exception:
        return None
    finally:
        for name in os.listdir(work):
            try:
                os.remove(os.path.join(work, name))
            except OSError:
                pass
        try:
            os.rmdir(work)
        except OSError:
            pass
