"""Real-model check of the lines that stand on Home (home_for_you.py; owner 2027-01-02: "the Home cards are only fixed").

    ANTHROPIC_API_KEY=... python tools/chat_quality/home_lines_check.py      (run in backend/, 10 small calls)

Ten different lives; printed for a person to read. Fails when a life gets no lines, the old fixed ones, another language, or something private."""
from __future__ import annotations

import os
import re
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
os.environ.setdefault("PODX_DATABASE_PATH", str(Path(tempfile.mkdtemp()) / "home.db"))
os.environ.setdefault("SESSION_TOKEN_SECRET", "home-lines-check-not-a-real-secret-01")

NEW = "no shop or business on ASKODOX"
# (who, what is known, language, letters, an offer is possible, words one of which must be in a list: (side, pattern) or None)
LIVES = [
    ("wants a fridge", [NEW, "buyer -- fridge (budget: 20000) [active]", '2027-01-01: asked about "frize konali" (active)'], "te", "native", True, ("me", r"ఫ్రిజ్|ఫ్రిడ్జ్")),
    ("looks for a driver's job", [NEW, "looks for a job, a worker or a service -- driver job (location: Vuyyuru) [active]", '2027-01-01: asked about "driver job undha" (active)'], "te", "native", True, ("me", r"ఉద్యోగ|జాబ్|పని|డ్రైవర")),
    ("owns a tailor shop", ["owns: Sai Tailors [Tailor]", "buyer -- sewing machine [completed]"], "te", "native", False, ("shop", r"బట్ట|కొలత|బ్లౌజ్|కుట్ట|ఆర్డర్|బిల్")),
    ("owns a chicken shop", ["owns: Chicken and Mutton Shop [Chicken / mutton shop]", "buyer -- deep freezer [active]", 'About this person (they said earlier) -- Town: Vuyyuru'], "te", "native", True, ("me", r"ఫ్రీజర్|ఫ్రిజ్")),
    ("gives jobs now", ["owns: Ravi Tiffins [Tiffin centre]", '2027-01-01: asked about "iddaru panivallu kavali" (active)', "looks for a job, a worker or a service -- workers for a tiffin centre [active]"], "te", "native", True, ("shop", r"పని|వర్కర్|మనుషు")),
    ("works in a shop", ["works in (not the owner): Lakshmi Kirana [Kirana]", 'asked about "cricket score"'], "te", "native", False, None),
    ("a student", [NEW, "About this person (they said earlier) -- Work: 10th class student", '2027-01-01: asked about "fractions ante enti" (active)'], "te", "native", False, None),
    ("an English phone", [NEW, "buyer -- washing machine [active]", '2027-01-01: asked about "washing machine 7kg kavali" (active)'], "en", "native", True, ("me", r"(?i)washing|machine")),
    ("ill at home", [NEW, '2027-01-01: asked about "maa nannaki sugar undi em tinali" (active)', '2026-12-31: asked about "appu teerchali ela" (active)', "buyer -- walking shoes [active]"], "te", "native", True, ("me", r"షూ|బూట|చెప్పు")),
    ("runs a small clinic", ["owns: Sai Clinic [Clinic]", "buyer -- scooter [completed]"], "te", "native", False, ("shop", r"పేషెంట్|రోగ|అపాయింట్|ఓపీ|OP|టోకెన్|మందు")),
    ("runs a hotel and a chicken shop", ["1. owns: Amaravathi Grand [Meals / restaurant, Hotel / lodge (rooms)]", "2. owns: Chicken and Mutton Shop [Chicken]", "buyer -- scooter [active]"], "te", "native", True,
     ("shops", r"టేబ|రూమ|రూము|భోజ|మీల్స్|గది|గదు|బిర్యా")),
    ("a Hindi speaker with a mobile shop", ["owns: Gupta Mobiles [Mobile shop]", "buyer -- scooter [active]"], "hi", "native", True, ("me", r"स्कूट")),
]


def main() -> int:
    from app.services import auto_language, home_for_you
    from server import container

    ai, bad = container.universal_ai_assistant_service, 0
    for who, known, language, letters, offer, must in LIVES:
        text, made = "\n".join(known), None
        script = home_for_you.letters_of(language, letters)
        for again in ("", f"\nYour last answer was not in {script}, or no JSON. Every line in {auto_language.NAMES[language]}, in {script}."):  # as the app's server does it
            ids = [line[0] for line in known if line[:1].isdigit() and line[1:2] == "."]
            raw = ai.write_text(home_for_you.prompt(text, language, script, len(ids)) + again, max_tokens=1300)
            made = home_for_you.clean(raw, text, language, letters, "n1" if offer else "", ids)
            if made and len(ids) > 1:
                made = {**made, "shops": made["shops"].get("1") or [], "other": made["shops"].get("2") or []}
            if made:
                break
        every = " | ".join([*made["me"], *made["shop"], *((made["offer"] or {}).values())]) if made else ""
        found = not must or bool(made and re.search(must[1], " | ".join([*made[must[0]], *((made["offer"] or {}).values())])))
        ok = bool(made and (made["offer"] or not offer) and len(made["me"]) >= 3 and len(made["shop"]) >= 3) and found and not re.search(r"షుగర్|మధుమేహ|అప్పు|sugar|appu", every)
        bad += not ok
        print(f"{'ok ' if ok else 'BAD'} {who}\n     me    {made and made['me']}\n     shop  {made and made['shop']}{chr(10) + '     each  ' + str(made['shops']) + ' / ' + str(made['other']) if made and made.get('other') else ''}\n     offer {made and made['offer']}\n     raw   {' '.join(str(raw).split())[:700] if not ok else ''}", flush=True)
    print(f"{len(LIVES) - bad} of {len(LIVES)} right", flush=True)
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
