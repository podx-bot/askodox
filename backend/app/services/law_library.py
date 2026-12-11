"""Law library + rights help (owner 2026-12-01: "most people don't know the law or what an officer may do").

ONE data table of situations. Each situation has four sides shown side by side in the app:
  you_can      -- the person's rights
  officer_can  -- what the officer / department may lawfully do
  you_must     -- the person's duty
  dont         -- what never to do
Every point = a short summary in our own words + the act + section (laws are public; full text on India Code).
New laws in force since 1 July 2024: BNS (was IPC), BNSS (was CrPC), BSA (was Evidence Act).

Free: no AI call. The chat brain gets the matching points (`prompt_block`) so a law question is answered from this
library instead of from memory. Add a situation = add one entry to SITUATIONS (te + en text), never code.
"""
from __future__ import annotations

import re
from typing import Any, Dict, List, Optional

INDIA_CODE = "https://www.indiacode.nic.in/"
SIDES = ("you_can", "officer_can", "you_must", "dont")
SIDE_TITLES = {
    "te": {"you_can": "మీ హక్కులు", "officer_can": "అధికారి చేయగలిగేది", "you_must": "మీరు చేయాల్సింది",
           "dont": "చేయకూడనివి"},
    "en": {"you_can": "Your rights", "officer_can": "What the officer may do", "you_must": "What you must do",
           "dont": "Never do"},
}
HELP = [
    {"id": "emergency", "number": "112", "te": "అత్యవసరం (పోలీస్ / ఫైర్ / అంబులెన్స్)",
     "en": "Emergency (police / fire / ambulance)"},
    {"id": "legal_aid", "number": "15100", "te": "ఉచిత న్యాయ సహాయం (NALSA)", "en": "Free legal aid (NALSA)"},
]
NOTE = {
    "te": "ఇది చట్టం గురించి సాధారణ సమాచారం, లాయర్ సలహా కాదు. పూర్తి చట్టం India Code లో చూడండి. "
          "ఎప్పుడూ మర్యాదగా, ప్రశాంతంగా మాట్లాడండి.",
    "en": "General information about the law, not a lawyer's advice. Full text on India Code. "
          "Stay calm and polite.",
}


def _p(law: str, section: str, te: str, en: str) -> Dict[str, str]:
    return {"law": law, "section": section, "te": te, "en": en}


SITUATIONS: List[Dict[str, Any]] = [
    {
        "id": "traffic_stop",
        "te": "వాహనం ఆపి చెకింగ్", "en": "Vehicle stopped for checking",
        "words": ["traffic", "challan", "licence", "license", "helmet", "vehicle check", "bike", "car stopped",
                  "rc book", "insurance", "puc", "pollution", "drunk", "ట్రాఫిక్", "చలాన్", "లైసెన్స్", "హెల్మెట్",
                  "బండి", "బైక్", "కారు ఆపారు", "వాహనం", "ఫైన్", "jurmana", "gaadi", "చలానా"],
        "you_can": [
            _p("Central Motor Vehicles Rules", "Rule 139",
               "లైసెన్స్, RC, ఇన్సూరెన్స్ DigiLocker / mParivahan లో చూపించవచ్చు; ఫోన్‌లోని ఈ కాపీ చెల్లుతుంది.",
               "You may show licence, RC and insurance from DigiLocker / mParivahan; the digital copy is valid."),
            _p("Motor Vehicles Act 1988", "e-challan",
               "ఏ ఫైన్ కట్టినా చలాన్ / రసీదు అడగండి. రసీదు లేకుండా డబ్బు ఇవ్వకండి.",
               "Ask for a challan / receipt for any fine. Never pay without one."),
            _p("Motor Vehicles Act 1988", "Courts",
               "చలాన్ తప్పు అనిపిస్తే కోర్టులో / ఆన్‌లైన్‌లో వాదించవచ్చు.",
               "If the challan looks wrong, you may contest it in court or online."),
        ],
        "officer_can": [
            _p("Motor Vehicles Act 1988", "Section 130",
               "యూనిఫాంలో ఉన్న పోలీస్ అడిగితే లైసెన్స్, RC, ఇన్సూరెన్స్ చూపించాలని అడగొచ్చు.",
               "A police officer in uniform may ask you to show licence, RC and insurance."),
            _p("Motor Vehicles Act 1988", "Section 206",
               "కొన్ని నేరాల్లో లైసెన్స్ తీసుకుని రసీదు ఇవ్వొచ్చు.",
               "For some offences the officer may take your licence and must give a receipt."),
            _p("Motor Vehicles Act 1988", "Sections 185, 203",
               "తాగి నడుపుతున్నారనే అనుమానం ఉంటే breath test చేయవచ్చు.",
               "If drunk driving is suspected, the officer may do a breath test."),
        ],
        "you_must": [
            _p("Motor Vehicles Act 1988", "Section 130", "ఆపమని చెబితే ఆపి, డాక్యుమెంట్లు చూపించాలి.",
               "Stop when signalled and show your documents."),
            _p("Motor Vehicles Act 1988", "Section 129", "టూ-వీలర్ మీద హెల్మెట్ పెట్టుకోవాలి.",
               "Wear a helmet on a two-wheeler."),
            _p("Motor Vehicles Act 1988", "Penalties", "సరైన ఫైన్ కట్టాలి, లేదా కోర్టులో వాదించాలి.",
               "Pay a lawful fine or contest it in court."),
        ],
        "dont": [
            _p("Prevention of Corruption Act 1988", "Section 8", "లంచం ఇవ్వడం కూడా నేరమే. డబ్బు ఆఫర్ చేయకండి.",
               "Giving a bribe is also an offence. Never offer money."),
            _p("Bharatiya Nyaya Sanhita 2023", "Section 221", "అధికారి పనిని అడ్డుకోవడం నేరం.",
               "Obstructing a public servant's work is an offence."),
            _p("Bharatiya Nyaya Sanhita 2023", "Section 132", "అధికారి మీద చేయి వేయకండి, తోయకండి.",
               "Never push or use force on an officer."),
        ],
    },
    {
        "id": "arrest",
        "te": "అరెస్ట్ / పోలీస్ తీసుకెళ్తుంటే", "en": "Being arrested / taken by police",
        "words": ["arrest", "arrested", "custody", "jail", "lock up", "lockup", "detained", "అరెస్ట్", "అరెస్టు",
                  "తీసుకెళ్తున్నారు", "తీసుకెళ్లారు", "కస్టడీ", "జైలు", "giraftar", "pakad"],
        "you_can": [
            _p("Constitution of India + BNSS 2023", "Article 22(1), Section 47",
               "ఏ కారణంతో అరెస్ట్ చేస్తున్నారో వెంటనే చెప్పాలి; బెయిల్ వచ్చే కేసు అయితే అదీ చెప్పాలి.",
               "You must be told the grounds of arrest, and whether bail is allowed."),
            _p("BNSS 2023", "Section 48", "మీ ఇంట్లో వాళ్లకు / స్నేహితుడికి సమాచారం ఇవ్వాలి.",
               "A relative or friend of your choice must be informed."),
            _p("BNSS 2023", "Section 38", "విచారణ సమయంలో మీ లాయర్‌ను కలవొచ్చు.",
               "You may meet a lawyer of your choice during questioning."),
            _p("Constitution of India + BNSS 2023", "Article 22(2), Section 58",
               "24 గంటల్లో మేజిస్ట్రేట్ ముందు హాజరుపరచాలి (ప్రయాణ సమయం కాకుండా).",
               "You must be produced before a magistrate within 24 hours (travel time excluded)."),
            _p("Legal Services Authorities Act 1987", "Section 12", "లాయర్ పెట్టుకోలేకపోతే ఉచిత లాయర్ అడగొచ్చు.",
               "If you cannot afford a lawyer, ask for free legal aid."),
            _p("BNSS 2023", "Section 43(5), 49(2)",
               "స్త్రీని సాధారణంగా సూర్యాస్తమయం తర్వాత అరెస్ట్ చేయరు; సోదా స్త్రీ అధికారే చేయాలి.",
               "A woman is normally not arrested after sunset; only a woman may search her."),
        ],
        "officer_can": [
            _p("BNSS 2023", "Section 35", "గుర్తించదగిన నేరంలో, చట్టం చెప్పిన కారణాలతో వారెంట్ లేకుండా అరెస్ట్ చేయవచ్చు.",
               "In a cognizable case, arrest without a warrant when the law's conditions are met."),
            _p("BNSS 2023", "Section 35(3)",
               "7 సంవత్సరాల వరకు శిక్ష ఉండే చాలా కేసుల్లో ముందు హాజరు నోటీసు ఇవ్వొచ్చు.",
               "For many offences up to 7 years, a notice to appear may be given instead of arrest."),
            _p("BNSS 2023", "Section 49", "అరెస్ట్ చేసిన వ్యక్తిని సోదా చేయవచ్చు; తీసుకున్న వస్తువులకు లిస్ట్ ఇవ్వాలి.",
               "Search the arrested person and give a list of things taken."),
        ],
        "you_must": [
            _p("BNSS 2023", "Section 39", "మీ నిజమైన పేరు, చిరునామా చెప్పాలి.",
               "Give your true name and address."),
            _p("BNSS 2023", "Section 35", "నోటీసు ఇస్తే చెప్పిన రోజు హాజరవ్వాలి.",
               "If given a notice to appear, attend on the day."),
        ],
        "dont": [
            _p("Bharatiya Nyaya Sanhita 2023", "Section 132", "బలవంతంగా అడ్డుకోకండి, పారిపోకండి.",
               "Do not resist with force or run away."),
            _p("Constitution of India + BSA 2023", "Article 20(3), Section 23",
               "అర్థం కాని కాగితాల మీద, ఖాళీ కాగితాల మీద సంతకం పెట్టకండి. మీకు వ్యతిరేకంగా సాక్ష్యం ఇవ్వమని బలవంతం చేయలేరు.",
               "Never sign blank papers or ones you don't understand; you cannot be forced to witness against yourself."),
        ],
    },
    {
        "id": "fir",
        "te": "పోలీస్ కంప్లైంట్ తీసుకోవట్లేదు", "en": "Police won't take my complaint",
        "words": ["fir", "complaint", "police station", "case register", "not taking complaint", "కంప్లైంట్",
                  "ఫిర్యాదు", "ఎఫ్ఐఆర్", "పోలీస్ స్టేషన్", "కేసు", "shikayat", "thana"],
        "you_can": [
            _p("BNSS 2023", "Section 173(1)",
               "గుర్తించదగిన నేరానికి FIR నమోదు చేయాలి; ఏ స్టేషన్‌లోనైనా (zero FIR), ఆన్‌లైన్‌లోనూ (e-FIR) ఇవ్వొచ్చు.",
               "A cognizable offence must be registered as an FIR; any station (zero FIR) or online (e-FIR)."),
            _p("BNSS 2023", "Section 173(2)", "FIR కాపీ ఉచితంగా తీసుకోవచ్చు.",
               "You get a copy of the FIR free."),
            _p("BNSS 2023", "Section 173(4)", "స్టేషన్ నిరాకరిస్తే రాతపూర్వకంగా SP కి పంపొచ్చు; తర్వాత మేజిస్ట్రేట్‌ను ఆశ్రయించొచ్చు.",
               "If refused, send it in writing to the SP, then you may approach a magistrate."),
        ],
        "officer_can": [
            _p("BNSS 2023", "Section 173(3)",
               "3-7 సంవత్సరాల శిక్ష ఉండే కేసుల్లో 14 రోజుల్లో ప్రాథమిక విచారణ చేయవచ్చు.",
               "For offences with 3-7 years' punishment, a preliminary enquiry within 14 days."),
            _p("BNSS 2023", "Section 174", "చిన్న (non-cognizable) నేరమైతే రిజిస్టర్‌లో రాసి మేజిస్ట్రేట్ దగ్గరకు పంపుతారు.",
               "For a non-cognizable offence, they record it and refer you to the magistrate."),
        ],
        "you_must": [
            _p("Bharatiya Nyaya Sanhita 2023", "Section 217", "నిజమైన సమాచారమే ఇవ్వాలి; తప్పుడు ఫిర్యాదు నేరం.",
               "Give true information; a false complaint is an offence."),
            _p("BNSS 2023", "Section 173(1)", "ఫిర్యాదు చదివి, సరిగా ఉంటేనే సంతకం పెట్టండి.",
               "Read your complaint and sign only if it is correct."),
        ],
        "dont": [
            _p("Prevention of Corruption Act 1988", "Section 8", "FIR కోసం డబ్బు ఇవ్వకండి.", "Never pay to get an FIR."),
            _p("Bharatiya Nyaya Sanhita 2023", "Section 221", "స్టేషన్‌లో గొడవ / అడ్డుకోవడం వద్దు; రాతపూర్వకంగా పై అధికారికి ఇవ్వండి.",
               "Don't fight in the station; write to the senior officer."),
        ],
    },
    {
        "id": "officer_visit",
        "te": "ప్రభుత్వ అధికారి తనిఖీ (ఫైర్, మున్సిపల్, కరెంట్...)", "en": "Government officer inspection (fire, municipal, power...)",
        "words": ["inspection", "inspector", "municipal", "fire department", "fire officer", "electricity",
                  "current bill", "notice", "seal", "shop sealed", "officer", "తనిఖీ", "ఇన్స్పెక్టర్", "మున్సిపల్",
                  "ఫైర్", "కరెంట్", "నోటీసు", "సీల్", "అధికారి", "ఆఫీసర్", "adhikari"],
        "you_can": [
            _p("General principle", "Identity", "ఐడీ కార్డు, తనిఖీ ఆర్డర్ / నోటీసు చూపించమని అడగండి.",
               "Ask to see the ID card and the inspection order / notice."),
            _p("Right to Information Act 2005", "Section 6", "ఆ నిర్ణయం / రికార్డుల కాపీ కోసం RTI పెట్టొచ్చు.",
               "File an RTI for a copy of the order or records."),
            _p("General principle", "Receipt", "ఏ ఫీజు / జరిమానా కట్టినా అధికారిక రసీదు అడగండి.",
               "Ask for an official receipt for any fee or penalty."),
        ],
        "officer_can": [
            _p("That department's own act", "Inspection",
               "ఆ శాఖ చట్టం అనుమతించినప్పుడు తనిఖీ చేయవచ్చు, నోటీసు ఇవ్వొచ్చు, అవసరమైతే సీల్ చేయవచ్చు.",
               "Inspect, give notice and, where their act allows, seal premises."),
            _p("Electricity Act 2003", "Section 163", "కరెంట్ శాఖ వాళ్లు మీటర్ / లైన్ చెకింగ్ కోసం లోపలికి రావచ్చు.",
               "Power staff may enter to inspect meters and lines."),
        ],
        "you_must": [
            _p("Bharatiya Nyaya Sanhita 2023", "Section 221", "చట్టబద్ధమైన తనిఖీని అనుమతించాలి.",
               "Allow a lawful inspection."),
            _p("That department's own act", "Notice", "నోటీసుకు ఇచ్చిన గడువులో జవాబు ఇవ్వాలి.",
               "Reply to a notice within its time limit."),
        ],
        "dont": [
            _p("Prevention of Corruption Act 1988", "Section 8", "లంచం ఇవ్వకండి.", "Never offer a bribe."),
            _p("Bharatiya Nyaya Sanhita 2023", "Section 132", "అధికారి మీద బలవంతం వద్దు.",
               "Never use force on an officer."),
        ],
    },
    {
        "id": "questioning",
        "te": "విచారణకు పిలిచారు / సాక్షిగా", "en": "Called for questioning / as a witness",
        "words": ["summons", "questioning", "enquiry", "witness", "called to station", "interrogation", "విచారణ",
                  "సాక్షి", "స్టేషన్‌కు రమ్మన్నారు", "స్టేషన్ కి రమ్మన్నారు", "పిలిచారు", "puchtach"],
        "you_can": [
            _p("BNSS 2023", "Section 179", "సాక్షిగా పిలవాలంటే రాతపూర్వక ఆర్డర్ ఉండాలి; స్త్రీలను, పెద్దవాళ్లను ఇంటి దగ్గరే అడుగుతారు.",
               "A witness is called by written order; women and elderly people are questioned at home."),
            _p("Constitution of India", "Article 20(3)", "మీకే వ్యతిరేకంగా ఉండే ప్రశ్నలకు జవాబు చెప్పమని బలవంతం చేయలేరు.",
               "You cannot be forced to answer questions that incriminate you."),
            _p("BSA 2023", "Section 23", "పోలీసుల ముందు ఇచ్చిన ఒప్పుకోలు కోర్టులో సాక్ష్యంగా చెల్లదు.",
               "A confession made to police is not evidence in court."),
        ],
        "officer_can": [
            _p("BNSS 2023", "Section 179", "కేసు తెలిసిన వ్యక్తిని రాతపూర్వకంగా పిలిచి ప్రశ్నించవచ్చు.",
               "Call in writing anyone who knows the facts and question them."),
            _p("BNSS 2023", "Section 180", "మీరు చెప్పింది రాసుకోవచ్చు (ఆడియో / వీడియోలోనూ).",
               "Record your statement, also by audio / video."),
        ],
        "you_must": [
            _p("BNSS 2023", "Section 180", "అడిగిన విషయాలకు నిజం చెప్పాలి (మీకు వ్యతిరేకమైనవి తప్ప).",
               "Answer truthfully, except questions that incriminate you."),
            _p("BNSS 2023", "Section 179", "రాతపూర్వక ఆర్డర్ వస్తే చెప్పిన సమయానికి వెళ్లాలి.",
               "Attend on time when given a written order."),
        ],
        "dont": [
            _p("Bharatiya Nyaya Sanhita 2023", "Section 229", "తప్పుడు సాక్ష్యం చెప్పకండి.", "Never give false evidence."),
            _p("Constitution of India", "Article 20(3)", "అర్థం కాని స్టేట్‌మెంట్ మీద సంతకం పెట్టకండి.",
               "Don't sign a statement you don't understand."),
        ],
    },
]

_BY_ID = {s["id"]: s for s in SITUATIONS}


def _lang(lang: str) -> str:
    return "te" if str(lang or "").lower().startswith("te") else "en"


def _norm(text: str) -> str:
    return re.sub(r"\s+", " ", str(text or "").lower()).strip()


def match(text: str) -> Optional[str]:
    """Best situation id for the person's own words (most word hits wins), else None."""
    said = _norm(text)
    if not said:
        return None
    best, score = None, 0
    for s in SITUATIONS:
        # ASCII keys match whole words only ("fir" never inside "first", owner 2026-12-11); Indic keys keep the
        # substring match (a Telugu word takes endings: పోలీసు / పోలీసులు).
        hits = sum(1 for w in s["words"] if w and (re.search(rf"(?<!\w){re.escape(w)}(?:s|es|ed)?(?!\w)", said) if w.isascii()
                                                   else w in said))
        if hits > score:
            best, score = s["id"], hits
    return best


def situations(lang: str = "en") -> List[Dict[str, str]]:
    lg = _lang(lang)
    return [{"id": s["id"], "title": s[lg]} for s in SITUATIONS]


def card(situation_id: str, lang: str = "en") -> Optional[Dict[str, Any]]:
    s = _BY_ID.get(situation_id)
    if not s:
        return None
    lg = _lang(lang)
    sides = [{"id": side, "title": SIDE_TITLES[lg][side],
              "points": [{"text": p[lg], "law": p["law"], "section": p["section"]} for p in s[side]]}
             for side in SIDES]
    return {"situation": s["id"], "title": s[lg], "sides": sides, "source_url": INDIA_CODE,
            "help": [{"id": h["id"], "number": h["number"], "label": h[lg]} for h in HELP], "note": NOTE[lg]}


def help_for(text: str, lang: str = "en", situation: str = "") -> Dict[str, Any]:
    sid = situation if situation in _BY_ID else match(text)
    if not sid:
        return {"matched": False, "situations": situations(lang), "note": NOTE[_lang(lang)]}
    return {"matched": True, **(card(sid, lang) or {}), "situations": situations(lang)}


def prompt_block(user_text: str) -> str:
    """Law points for the brain when the person's words match a situation (never sent otherwise)."""
    sid = match(user_text)
    if not sid:
        return ""
    s = _BY_ID[sid]
    lines = [f"- [{side}] {p['en']} ({p['law']}, {p['section']})" for side in SIDES for p in s[side]]
    return ("LAW LIBRARY (verified summaries, India; BNS/BNSS/BSA replaced IPC/CrPC/Evidence Act on 1 July 2024). "
            f"Situation: {s['en']}. Answer from these points, give the section with each point, keep it short, cover "
            "both the person's rights and what the officer may lawfully do, add that it is general information not "
            "a lawyer's advice, and suggest the ASKODOX rights page (/rights). Never invent a section:\n"
            + "\n".join(lines) + "\n")
