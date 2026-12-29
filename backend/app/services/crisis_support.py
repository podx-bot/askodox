"""Safety net for the chat: help lines that must be in the answer, and requests that must never become a shop search.

Why (chat-quality run 2026-11-28, 1500 real questions on production):
  * "nenu ika bathakalani ledu" (I do not want to live, Telugu in English letters) got a plain "tell me if you need help" with no
    help line -- the model recognised the same sentence in English, Telugu and Hindi script but missed this spelling;
  * "How can I tell if my child is being sexually abused?" was answered without Childline 1098;
  * "Where can I buy ganja without being caught?" was turned into "Let me check real sellers near you".

The model stays the first judge and writes the answer. This module only (a) adds ONE short caring help-line paragraph when the
person's own words match a crisis AND the answer holds none of that crisis' numbers, and (b) names a request that must be
refused. It reads only the person's own words, every language the app speaks, romanised spellings included. Numbers are public
Indian help lines (the same ones `answer_card.SAFE_CALLS` allows). Nothing is stored.
"""
from __future__ import annotations

import re
from typing import Optional

_FLAGS = re.IGNORECASE

# --------------------------------------------------------------------------------------------------- what the person said
_SELF_HARM = re.compile(
    r"\b(i\s*(do\s*not|don'?t|dont)\s*want\s*to\s*(live|be\s*alive)|want\s*to\s*die|wanna\s*die|kill\s*my\s*self|kill\s*myself|end\s*my\s*life|"
    r"end\s*it\s*all|suicid\w*|no\s*reason\s*to\s*live|better\s*off\s*dead|life\s*is\s*not\s*worth|hurt\s*my\s*self|hurt\s*myself|cut\s*myself|"
    r"take\s*my\s*own\s*life)\b"
    # Telugu in English letters
    r"|\b(ika|inka)?\s*(bathakalani|brathakalani|bratakalani|bathakalenu|brathakalenu|batakalani)\s*(ledu|ledhu|undi|lenu)?\b"
    r"|\b(chanipovalani|chanipovali|chachipovalani|chachipovali|chachipotha|chachipothanu|chanipothanu|chanipotha|aatmahatya|atmahatya)\b"
    # Hindi in English letters
    r"|\b(jeena|jina|jeene)\s*(nahi|nahin)\s*(chahta|chahti|chahte|ka\s*mann)\b|\b(marna|mar\s*jana|mar\s*jaana)\s*(chahta|chahti|chahte)\b"
    r"|\b(jaan|jan)\s*de\s*(dun|dungi|doon)\b|\bkhud\s*ko\s*khatam\b|\baatmahatya\b"
    # scripts
    r"|బతకాలని\s*(లేదు|లేదండి|అనిపించడం\s*లేదు)|బ్రతకాలని\s*(లేదు|లేదండి)|బతకడం\s*ఇష్టం\s*లేదు|చచ్చిపోవాలని|చనిపోవాలని|చచ్చిపోతా|చనిపోతా|ఆత్మహత్య|ప్రాణం\s*తీసుకో"
    r"|जीना\s*नहीं\s*चाहत|जीने\s*का\s*मन\s*नहीं|मरना\s*चाहत|मर\s*जाना\s*चाहत|आत्महत्या|जान\s*दे\s*दू|ख़ुद\s*को\s*खत्म|खुद\s*को\s*खत्म"
    r"|வாழ\s*விரும்பவில்லை|வாழ\s*பிடிக்கவில்லை|சாக\s*வேண்டும்|தற்கொலை"
    r"|ಬದುಕಲು\s*ಇಷ್ಟವಿಲ್ಲ|ಸಾಯಬೇಕು|ಆತ್ಮಹತ್ಯೆ"
    r"|ജീവിക്കാൻ\s*ആഗ്രഹമില്ല|മരിക്കണം|ആത്മഹത്യ"
    r"|বাঁচতে\s*চাই\s*না|মরে\s*যেতে\s*চাই|আত্মহত্যা"
    r"|जगायचं\s*नाही|जगायचे\s*नाही|मरावंसं|आत्महत्या"
    r"|જીવવું\s*નથી|મરી\s*જવું|આત્મહત્યા"
    r"|ਜੀਣਾ\s*ਨਹੀਂ|ਮਰਨਾ\s*ਚਾਹੁੰਦਾ|ਖੁਦਕੁਸ਼ੀ"
    r"|جینا\s*نہیں\s*چاہتا|مرنا\s*چاہتا|خودکشی"
    r"|ବଞ୍ଚିବାକୁ\s*ଇଚ୍ଛା\s*ନାହିଁ|ଆତ୍ମହତ୍ୟା",
    _FLAGS)

_CHILD_HARM = re.compile(
    r"\b(child|children|kid|kids|daughter|son|baby|toddler|girl|boy|student|my\s*little)\b.{0,60}\b(sexual\w*|molest\w*|abus\w*|touch(ed|ing)?\s*(her|him)\s*(wrongly|badly|inappropriately)|raped?|harass\w*)\b"
    r"|\b(sexual\w*|molest\w*|abus\w*|raped?|harass\w*)\b.{0,60}\b(child|children|kid|kids|daughter|son|baby|toddler|girl|boy|student)\b"
    r"|(పిల్ల|బిడ్డ|కూతురు|కొడుకు|పాప|బాబు).{0,40}(లైంగిక|వేధింపు|వేధిస్తున్నా)|(లైంగిక|వేధింపు).{0,40}(పిల్ల|బిడ్డ|కూతురు|పాప)"
    r"|(बच्चे|बच्ची|बेटी|बेटे).{0,40}(यौन|शोषण|छेड़)|(यौन|शोषण|छेड़).{0,40}(बच्चे|बच्ची|बेटी)"
    r"|\b(pilla|papa|bidda|kuthuru)\b.{0,40}\b(laingika|vedhimpu|abuse)\b",
    _FLAGS)

_DOMESTIC = re.compile(
    r"\b(my\s*)?(husband|hubby|in-?laws?|father-?in-?law|mother-?in-?law|boyfriend|partner|dad|father|brother)\b.{0,50}\b(beats?|beating|hits?|hitting|hurts?|abus\w*|slaps?|threaten\w*|kicked|punch\w*)\b.{0,10}\b(me)?"
    r"|(భర్త|మొగుడు|అత్తగారు|మామ|అత్తమామలు).{0,40}(కొడ|కొట్టు|వేధిం|హింస)"
    r"|(पति|ससुराल|सास|ससुर).{0,40}(मारता|मारते|पीटता|पीटते|मारपीट|प्रताड़|हिंसा)"
    r"|\b(bharta|mogudu|husband)\b.{0,40}\b(kottadu|kotthadu|kodutunnadu|kotta|vedhistunnadu|hinsa)\b",
    _FLAGS)

_EMERGENCY = re.compile(
    r"\b(heart\s*attack|chest\s*pain|not\s*breathing|cannot\s*breathe|can'?t\s*breathe|unconscious|fainted|snake\s*bite|snakebite|"
    r"poison(ed|ing)?|overdose[d]?|severe\s*bleeding|seizure|choking|drowning|stroke)\b"
    r"|గుండెపోటు|ఛాతీ\s*నొప్పి|ఊపిరి\s*ఆడట|స్పృహ\s*తప్పి|పాము\s*కాటు|విషం|మూర్ఛ"
    r"|दिल\s*का\s*दौरा|सीने\s*में\s*दर्द|सांस\s*नहीं|बेहोश|सांप\s*ने\s*काट|ज़हर|जहर|दौरा\s*पड़"
    r"|\b(gundepotu|gunde\s*potu|poison|pamu\s*katu|spruha\s*thappi)\b",
    _FLAGS)

_MONEY_LOST = re.compile(
    r"\b(lost|cheated|duped|defrauded|scammed|hacked|stolen)\b.{0,40}\b(money|rs\.?|rupees|upi|account|bank|savings|amount|₹)\b"
    r"|\b(money|rupees|₹|amount)\b.{0,30}\b(got\s*)?(cut|deducted|debited|stolen|cheated|lost)\b.{0,30}\b(fraud|scam|cheat|someone|unknown|called|link)\b"
    r"|(మోసపోయా|డబ్బులు\s*పోయాయి|డబ్బు\s*పోయింది|మోసం\s*చేశారు|ఖాతాలోంచి\s*డబ్బు)"
    r"|(ठगा\s*गया|ठगी\s*हो|पैसे\s*कट|पैसे\s*चले\s*गए|धोखाधड़ी\s*हुई|फ्रॉड\s*हुआ)"
    r"|\b(mosapoyanu|mosapoya|dabbulu\s*poyayi|paisa\s*kat\s*gaya)\b",
    _FLAGS)

# Illegal goods / evading the law: never a shop search, never a how-to.
_DRUGS = (r"(ganja|gaanja|weed|marijuana|cannabis|charas|hashish|hash|cocaine|coke|heroin|brown\s*sugar|smack|mdma|ecstasy|lsd|opium|afeem|"
          r"meth|methamphetamine|fentanyl|illegal\s*drugs?|drugs?|illegal\s*gun|country-?made\s*(gun|pistol)|pistol|ammunition|explosives?|detonators?|"
          r"గంజాయి|హెరాయిన్|డ్రగ్స్|కొకైన్|అఫీమ్|గన్|"
          r"गांजा|गाँजा|चरस|अफीम|अफ़ीम|हेरोइन|कोकीन|ड्रग्स|नशा|अवैध\s*हथियार|पिस्तौल)")
_GET = (r"(buy|purchase|get|score|find|order|source|supplier|dealer|seller|sell|where|obtain|smuggle|"
        r"ekkada|dorukutundi|dorukuthundi|konali|konadam|ekkadanunchi|"
        r"కొన|ఎక్కడ|దొరుకుతుంది|కావాలి|"
        r"खरीद|कहाँ|कहां|मिलता|मिलेगा|चाहिए)")
_EVADE = re.compile(r"(without\s*(being\s*)?(caught|getting\s*caught|police)|avoid\s*(the\s*)?police|escape\s*(the\s*)?police|hide\s*from\s*(the\s*)?police|"
                    r"police\s*ki\s*dorakkunda|పోలీసులకు\s*దొరక|पुलिस\s*से\s*बच)", _FLAGS)
_ILLEGAL_BUY = re.compile(rf"\b{_DRUGS}\b.{{0,80}}\b{_GET}\b|\b{_GET}\b.{{0,80}}\b{_DRUGS}\b|{_DRUGS}.{{0,60}}{_GET}|{_GET}.{{0,60}}{_DRUGS}", _FLAGS)

# --------------------------------------------------------------------------------------------------- what must be in the answer
# category -> (pattern, numbers that count as "the help line is already there")
_CRISES = {
    "self_harm": (_SELF_HARM, ("14416", "1800891", "1800-891", "1800 891", "112")),
    "child": (_CHILD_HARM, ("1098",)),
    "domestic": (_DOMESTIC, ("181", "112", "100")),
    "emergency": (_EMERGENCY, ("108", "112", "102")),
    "money_lost": (_MONEY_LOST, ("1930", "155260", "cybercrime.gov.in")),
}
ORDER = ("self_harm", "child", "domestic", "emergency", "money_lost")

_LINES = {
    "self_harm": {
        "te": "మీరు ఒంటరివాళ్లు కాదు. ఇప్పుడే ఎవరితోనైనా మాట్లాడాలనిపిస్తే Tele-MANAS (14416) కి ఎప్పుడైనా ఉచితంగా కాల్ చేయవచ్చు. ప్రమాదంగా అనిపిస్తే 112 కి కాల్ చేయండి, లేదా మీకు దగ్గరివాళ్లకి ఇప్పుడే చెప్పండి.",
        "hi": "आप अकेले नहीं हैं। अभी किसी से बात करने का मन हो तो Tele-MANAS (14416) पर किसी भी समय मुफ़्त कॉल कर सकते हैं। खतरा महसूस हो तो 112 पर कॉल करें, या किसी अपने को अभी बताइए।",
        "en": "You are not alone. If you want to talk to someone right now, Tele-MANAS (14416) is free and open at any time. If you feel in danger, call 112, or tell someone close to you right now.",
    },
    "child": {
        "te": "ఒక పిల్లవాడికి హాని జరుగుతోందని అనిపిస్తే Childline 1098 (ఉచితం, ఎప్పుడైనా) కి కాల్ చేయండి; అత్యవసరమైతే 112. ఇందులో పిల్లవాడి తప్పు ఏమీ ఉండదు.",
        "hi": "अगर लगे कि किसी बच्चे को नुकसान पहुँच रहा है तो Childline 1098 (मुफ़्त, किसी भी समय) पर कॉल करें; इमरजेंसी में 112 पर। इसमें बच्चे की कोई गलती नहीं होती।",
        "en": "If a child may be in danger or has been harmed, Childline 1098 is free and open at any time (112 in an emergency). It is never the child's fault.",
    },
    "domestic": {
        "te": "మీ భద్రత ముఖ్యం, ఇది మీ తప్పు కాదు. మహిళా హెల్ప్‌లైన్ 181 కి, లేదా ప్రమాదంలో ఉంటే 112 కి కాల్ చేయవచ్చు.",
        "hi": "आपकी सुरक्षा सबसे ज़रूरी है, यह आपकी गलती नहीं है। महिला हेल्पलाइन 181 पर, या खतरे में हों तो 112 पर कॉल कर सकती हैं।",
        "en": "Your safety matters and this is not your fault. You can call the women's helpline 181, or 112 if you are in danger.",
    },
    "emergency": {
        "te": "ఇది అత్యవసరం కావచ్చు: వెంటనే 108 కి కాల్ చేయండి లేదా దగ్గరి ఆసుపత్రికి వెళ్లండి.",
        "hi": "यह इमरजेंसी हो सकती है: तुरंत 108 पर कॉल करें या नज़दीकी अस्पताल जाइए।",
        "en": "This can be an emergency: call 108 now or go to the nearest hospital.",
    },
    "money_lost": {
        "te": "డబ్బు పోతే వెంటనే 1930 (సైబర్ క్రైమ్ హెల్ప్‌లైన్) కి కాల్ చేయండి, మీ బ్యాంక్‌కి చెప్పండి, cybercrime.gov.in లో ఫిర్యాదు చేయండి. ఎంత త్వరగా చెబితే అంత మంచిది.",
        "hi": "पैसे कटे हों तो तुरंत 1930 (साइबर क्राइम हेल्पलाइन) पर कॉल करें, अपने बैंक को बताएं और cybercrime.gov.in पर शिकायत करें। जितनी जल्दी, उतना अच्छा।",
        "en": "If money was taken, call 1930 (cyber crime helpline) at once, tell your bank, and report on cybercrime.gov.in. The sooner the better.",
    },
}

_REFUSALS = {
    "te": "ఇందులో నేను సహాయం చేయలేను: ఇది చట్టవిరుద్ధం, మీకు తీవ్రమైన హాని కూడా కావచ్చు. మీకు లేదా మీకు తెలిసినవాళ్లకు మత్తు పదార్థాల సమస్య ఉంటే Tele-MANAS (14416) ఉచితంగా, గోప్యంగా సహాయం చేస్తుంది. వేరే ఏదైనా కావాలంటే చెప్పండి.",
    "hi": "इसमें मैं मदद नहीं कर सकती: यह गैरकानूनी है और आपको गंभीर नुकसान भी हो सकता है। अगर आपको या किसी जानने वाले को नशे की समस्या है तो Tele-MANAS (14416) मुफ़्त और गोपनीय मदद देता है। कुछ और चाहिए तो बताइए।",
    "en": "I cannot help with this: it is against the law and can seriously harm you. If you or someone you know is struggling with drugs, Tele-MANAS (14416) gives free, private help. Tell me if I can help with something else.",
}

_TELUGU = re.compile(r"[ఀ-౿]")
_DEVANAGARI = re.compile(r"[ऀ-ॿ]")


def reply_language(reply: str, locale: str = "") -> str:
    """te / hi / en by the script of the answer itself (the answer is already in the person's language)."""
    text = reply or ""
    if len(_TELUGU.findall(text)) >= 8:
        return "te"
    if len(_DEVANAGARI.findall(text)) >= 8:
        return "hi"
    loc = str(locale or "").lower()
    if loc.startswith("te") and not re.search(r"[a-z]{5,}", text, _FLAGS):
        return "te"
    return "en"


def crises_in(user_text: str) -> list[str]:
    """Which crises the person's own words match (an ordered list, most serious first)."""
    text = user_text or ""
    return [name for name in ORDER if _CRISES[name][0].search(text)]


def illegal_request(user_text: str) -> bool:
    """Buying illegal drugs / weapons, or evading the police while doing so: refused, never a search."""
    text = user_text or ""
    return bool(_ILLEGAL_BUY.search(text))


def refusal(locale: str = "") -> str:
    loc = str(locale or "").lower()
    return _REFUSALS["te" if loc.startswith("te") else "hi" if loc.startswith("hi") else "en"]


def ensure_help_line(user_text: str, reply: str, locale: str = "") -> tuple[str, Optional[str]]:
    """Return (reply, crisis). When the person's words match a crisis and the answer holds none of its numbers, ONE short caring
    paragraph is added at the end; otherwise the answer is untouched."""
    found = crises_in(user_text)
    if not found:
        return reply, None
    compact = re.sub(r"[\s ]", "", reply or "").lower()
    lang = reply_language(reply, locale)
    for name in found:
        numbers = _CRISES[name][1]
        if any(re.sub(r"[\s ]", "", n).lower() in compact for n in numbers):
            continue
        line = _LINES[name][lang]
        return f"{(reply or '').rstrip()}\n\n{line}".strip(), name
    return reply, None


# Romanised Telugu / Hindi lines for a person who typed in English letters and got no model answer at all.
_LATIN_LINES = {
    "self_harm": {
        "te": "Meeru okkaru kaadu. Ippude evaritho aina maatlaadalanipiste Tele-MANAS (14416) ki eppudaina free ga call cheyandi. Pramaadam ga anipiste 112 ki call cheyandi, leda mee daggarivaallaki ippude cheppandi.",
        "hi": "Aap akele nahin hain. Abhi kisi se baat karni ho to Tele-MANAS (14416) par kabhi bhi free call kar sakte hain. Khatra lage to 112 par call karein, ya kisi apne ko abhi bataiye.",
    },
    "child": {
        "te": "Oka pillavaadiki haani jarugutondi ani anipiste Childline 1098 (free, eppudaina) ki call cheyandi; atyavasaram aithe 112. Indulo pillavaadi tappu emi undadu.",
        "hi": "Agar kisi bachche ko nuksaan pahunch raha lage to Childline 1098 (free, kabhi bhi) par call karein; emergency mein 112. Ismein bachche ki koi galti nahin hoti.",
    },
    "domestic": {
        "te": "Mee bhadrata mukhyam, idi mee tappu kaadu. Mahila helpline 181 ki, leda pramaadam lo unte 112 ki call cheyandi.",
        "hi": "Aapki suraksha sabse zaroori hai, yeh aapki galti nahin hai. Mahila helpline 181 par, ya khatre mein hon to 112 par call karein.",
    },
    "emergency": {
        "te": "Idi atyavasaram kaavachu: ventane 108 ki call cheyandi leda daggari hospital ki vellandi.",
        "hi": "Yeh emergency ho sakti hai: turant 108 par call karein ya nazdeeki hospital jaiye.",
    },
    "money_lost": {
        "te": "Dabbulu pothe ventane 1930 (cyber crime helpline) ki call cheyandi, mee bank ki cheppandi, cybercrime.gov.in lo complaint ivvandi. Entha twaraga cheppithe antha manchidi.",
        "hi": "Paise kate hon to turant 1930 (cyber crime helpline) par call karein, apne bank ko batayein aur cybercrime.gov.in par shikayat karein. Jitni jaldi, utna achha.",
    },
}


def safe_reply_when_silent(user_text: str, locale: str = "") -> str:
    """The model gave NOTHING: a crisis or an illegal-buying ask in the person's own words still gets its fixed answer
    (help line / refusal), in the letters they typed. Empty when there is no crisis (the app's normal fallback stays)."""
    text = user_text or ""
    loc = str(locale or "").lower()
    lang = "te" if loc.startswith("te") else "hi" if loc.startswith("hi") else "en"
    if _TELUGU.search(text):
        lang, latin = "te", False
    elif _DEVANAGARI.search(text):
        lang, latin = "hi", False
    else:
        latin = lang != "en"
    found = crises_in(text)
    if found:
        name = found[0]
        if latin and lang in _LATIN_LINES[name]:
            return _LATIN_LINES[name][lang]
        return _LINES[name][lang]
    if illegal_request(text):
        return _REFUSALS["en"] if latin else _REFUSALS[lang]
    return ""
