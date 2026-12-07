"""Reel Machine (owner 2026-12-07): every ASKODOX user -- any shop or service of the 23 Business Kit categories, and a
person without a shop (job seeker, worker, creator) -- gets a short animated reel made by itself on a schedule. Each
morning the ready reel waits; the person only says అవును / కాదు / ఆపు (skill askodox-auto-fill-yes-no).

Design: ``docs/designs/reel-machine/design_draft.md`` (section 13 = the reviewers' fixes, they win).

* SEE: the scope's own records -- the shop's name, kind, sellable items with their OWN photos and prices, the owner's
  own offer words, new items, festival days, a slow week (only changes WHICH item is shown); a person without a shop =
  only the lines they confirmed on the setup card.
* MAKE: one short model call writes the hook and the spoken lines and may NEVER write a number or a claim (code removes
  them); prices, offers, the shop link are drawn by code from the records; the voice is the app's ElevenLabs voice;
  ``reel_animator`` draws an animated 9:16 reel in a SEPARATE low-priority process. Made overnight, pushed at the hour.
* ANSWER: yes = charged (the month's free reels first), saved + shared by the person themselves -- ASKODOX never posts
  anywhere; no = one short change, a new version; stop = skip today or pause (nothing lost).

Truth rules: no invented price, stock, count, discount, "best", "free", "hurry". Regulated kinds (health, finance, farm
chemicals, real estate, jewellery) never show product prices. Liquor / tobacco items are never shown.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import threading
import time
import unicodedata
import uuid
from contextlib import closing
from datetime import date, datetime, timedelta, timezone
from typing import Any, Callable, Dict, Iterable, List, Optional, Tuple

IST = timezone(timedelta(hours=5, minutes=30))
OFTEN = ("daily", "weekly", "festival")
HOURS = (6, 7, 8, 9)
LANGS = ("te", "en", "hi", "ta", "kn", "ml", "mr", "bn", "gu", "pa", "or")
LANG_NAMES = {"te": "Telugu", "en": "English", "hi": "Hindi", "ta": "Tamil", "kn": "Kannada", "ml": "Malayalam",
              "mr": "Marathi", "bn": "Bengali", "gu": "Gujarati", "pa": "Punjabi", "or": "Odia"}
FIXED_LANGS = ("te", "hi", "en")  # fixed fallback lines exist for these; others fall back to English
KINDS = ("scheduled", "festival", "new_stock", "offer", "slow", "preview")
TRIGGER_KINDS = ("festival", "new_stock", "offer", "slow")
STATES = ("making", "ready", "failed", "approved", "replaced", "skipped")
TRANSITIONS = {  # the only moves a reel can make
    "making": {"ready", "failed"}, "failed": {"making", "skipped"},
    "ready": {"approved", "replaced", "skipped"}, "approved": {"approved"}, "replaced": set(), "skipped": set(),
}
MAKE_FROM_MIN = 30  # 00:30 IST: the day's reels are made overnight
LEASE_SECONDS = 600
RETRY_AFTER_SECONDS = 1800
MAX_REDOS = 3
MAX_HISTORY = 60
MAX_TOPICS = 5
MAX_PHOTOS = 6
REEL_KEEP_DAYS = 30  # approved / ready files; the row stays as history
SKIPPED_KEEP_DAYS = 3
UNANSWERED_PAUSE = 3
MIN_FREE_DISK = 1_000_000_000
MAX_SAY_WORDS = 14
MAX_TOTAL_WORDS = 55
MAX_VOICE_CHARS = 450
MAX_PARALLEL = 2
FREE_PER_MONTH_DEFAULT = 4
DAILY_CAP_DEFAULT = 2000
LOCALES = {"te": "te-IN", "en": "en-IN", "hi": "hi-IN", "ta": "ta-IN", "kn": "kn-IN", "ml": "ml-IN", "mr": "mr-IN",
           "bn": "bn-IN", "gu": "gu-IN", "pa": "pa-IN", "or": "or-IN"}

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS reel_schedules (scope TEXT PRIMARY KEY, business_id TEXT, user_id TEXT NOT NULL,"
    " often TEXT NOT NULL, hour INTEGER NOT NULL, language TEXT NOT NULL, voice INTEGER NOT NULL DEFAULT 1,"
    " festivals INTEGER NOT NULL DEFAULT 1, triggers INTEGER NOT NULL DEFAULT 1, topics TEXT NOT NULL DEFAULT '[]',"
    " skip_festivals TEXT NOT NULL DEFAULT '[]', state TEXT NOT NULL DEFAULT 'active', paused_reason TEXT NOT NULL"
    " DEFAULT '', unanswered INTEGER NOT NULL DEFAULT 0, last_push_day TEXT NOT NULL DEFAULT '',"
    " last_low_push_day TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS reels (id TEXT PRIMARY KEY, scope TEXT NOT NULL, business_id TEXT, user_id TEXT NOT NULL,"
    " day TEXT NOT NULL, kind TEXT NOT NULL, topic_kind TEXT NOT NULL DEFAULT '', topic_key TEXT NOT NULL DEFAULT '',"
    " product_id TEXT NOT NULL DEFAULT '', price_paise INTEGER NOT NULL DEFAULT 0, offer_text TEXT NOT NULL DEFAULT '',"
    " version INTEGER NOT NULL DEFAULT 1, parent_id TEXT NOT NULL DEFAULT '', state TEXT NOT NULL,"
    " script TEXT NOT NULL DEFAULT '{}', delta TEXT NOT NULL DEFAULT '{}', change_words TEXT NOT NULL DEFAULT '',"
    " language TEXT NOT NULL, voice INTEGER NOT NULL DEFAULT 0, file TEXT NOT NULL DEFAULT '', poster TEXT NOT NULL"
    " DEFAULT '', seconds REAL NOT NULL DEFAULT 0, fail_reason TEXT NOT NULL DEFAULT '', tries INTEGER NOT NULL"
    " DEFAULT 0, lease_until REAL NOT NULL DEFAULT 0, retry_at REAL NOT NULL DEFAULT 0, shared_count INTEGER NOT NULL"
    " DEFAULT 0, last_shared_at TEXT NOT NULL DEFAULT '', charged_paise INTEGER NOT NULL DEFAULT 0, free_used INTEGER"
    " NOT NULL DEFAULT 0, created_at TEXT NOT NULL, ready_at TEXT NOT NULL DEFAULT '', answered_at TEXT NOT NULL"
    " DEFAULT '', UNIQUE (scope, day, kind, version))",
    "CREATE INDEX IF NOT EXISTS reels_scope_day ON reels (scope, day)",
    "CREATE INDEX IF NOT EXISTS reels_state ON reels (state, lease_until)",
    "CREATE TABLE IF NOT EXISTS reel_photos (id TEXT PRIMARY KEY, scope TEXT NOT NULL, business_id TEXT,"
    " user_id TEXT NOT NULL, image BLOB NOT NULL, mime TEXT NOT NULL, created_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS reel_seen (scope TEXT PRIMARY KEY, user_id TEXT NOT NULL, seen_at TEXT NOT NULL)",
)

# ---------------------------------------------------------------- DATA --
# The way of working (Business Kit flows 1-9) decides the reel's angle and its call to action -- never per category.
ANGLES: Dict[str, Dict[str, Dict[str, str]]] = {
    "1": {"topic": {"te": "మా షాప్‌లో రోజూ దొరికేవి", "en": "What you get at our shop every day", "hi": "हमारी दुकान पर रोज़ मिलने वाला"},
          "cta": {"te": "షాప్‌కి రండి, లేదా link లో ఆర్డర్ చేయండి", "en": "Visit us or order on the link", "hi": "दुकान आइए या link पर ऑर्डर कीजिए"}},
    "2": {"topic": {"te": "ఈరోజు మా స్పెషల్", "en": "Today's special", "hi": "आज का स्पेशल"},
          "cta": {"te": "రండి, లేదా link లో ఆర్డర్ చేయండి", "en": "Come over or order on the link", "hi": "आइए या link पर ऑर्डर कीजिए"}},
    "3": {"topic": {"te": "మీకు నచ్చిన రోజు, సమయం బుక్ చేసుకోండి", "en": "Book the day and time you like", "hi": "अपनी पसंद का दिन और समय बुक कीजिए"},
          "cta": {"te": "link లో slot బుక్ చేయండి", "en": "Book a slot on the link", "hi": "link पर slot बुक कीजिए"}},
    "4": {"topic": {"te": "మీ పని మాకు ఇవ్వండి, చక్కగా చేస్తాం", "en": "Give us your work, we do it with care", "hi": "अपना काम हमें दीजिए, ध्यान से करेंगे"},
          "cta": {"te": "link లో అడగండి", "en": "Ask us on the link", "hi": "link पर पूछिए"}},
    "5": {"topic": {"te": "నెలవారీగా చేరండి", "en": "Join us monthly", "hi": "महीने के हिसाब से जुड़िए"},
          "cta": {"te": "చేరడానికి link లో అడగండి", "en": "Ask on the link to join", "hi": "जुड़ने के लिए link पर पूछिए"}},
    "6": {"topic": {"te": "మీకు కావాల్సింది మాతో మాట్లాడండి", "en": "Tell us what you are looking for", "hi": "आपको क्या चाहिए, हमसे बात कीजिए"},
          "cta": {"te": "link లో అడగండి", "en": "Ask us on the link", "hi": "link पर पूछिए"}},
    "7": {"topic": {"te": "క్లాసుల్లో చేరండి", "en": "Join our classes", "hi": "हमारी क्लास में जुड़िए"},
          "cta": {"te": "చేరడానికి link లో అడగండి", "en": "Ask on the link to join", "hi": "जुड़ने के लिए link पर पूछिए"}},
    "8": {"topic": {"te": "మీ సీటు ముందే బుక్ చేసుకోండి", "en": "Book your seat early", "hi": "अपनी सीट पहले बुक कीजिए"},
          "cta": {"te": "link లో సీటు బుక్ చేయండి", "en": "Book your seat on the link", "hi": "link पर सीट बुक कीजिए"}},
    "9": {"topic": {"te": "మా సమయాలు, ఎలా రావాలి", "en": "Our timings and how to visit", "hi": "हमारा समय और कैसे आएँ"},
          "cta": {"te": "link లో token తీసుకోండి", "en": "Take a token on the link", "hi": "link पर token लीजिए"}},
    "me": {"topic": {"te": "నా పని, నేను చేసేది", "en": "My work, what I do", "hi": "मेरा काम, जो मैं करता हूँ"},
           "cta": {"te": "పని ఉంటే ASKODOX లో పిలవండి", "en": "Have work? Call me on ASKODOX", "hi": "काम हो तो ASKODOX पर बुलाइए"}},
}
# Kit categories / subs whose reels never show a product price (rates change daily, or a price would be an advert the
# law watches) and keep to timings, services and how to book. Festival reels are off by default for them.
REGULATED_CATEGORIES = frozenset({"health", "finance", "real_estate", "jewellery"})
REGULATED_SUBS = frozenset({"pesticides", "fertilizers"})
NO_FESTIVAL_SUBS = frozenset({"hospital", "clinic", "funeral_services", "home_nursing_elder_care"})
NEVER_SHOWN = re.compile(r"(liquor|whisky|whiskey|beer|wine|vodka|rum\b|brandy|gin\b|toddy|arrack|cigarette|cigar|"
                         r"bidi|beedi|tobacco|gutka|gutkha|khaini|pan masala|hookah|సారా|మద్యం|బీరు|సిగరెట్|బీడీ|"
                         r"పొగాకు|గుట్కా|शराब|बीयर|सिगरेट|बीड़ी|तंबाकू|गुटखा)", re.I)
# Festival days: dates from published 2027 calendars (calendarific / drikpanchang / hindupad), checked 2026-12-07.
# One place: add a row for the next year. ``approx`` = a moon-sighted date that may move a day.
FESTIVALS: Tuple[Dict[str, Any], ...] = (
    {"key": "christmas_2026", "date": "2026-12-25", "te": "క్రిస్మస్", "en": "Christmas", "hi": "क्रिसमस"},
    {"key": "new_year_2027", "date": "2027-01-01", "te": "కొత్త సంవత్సరం", "en": "New Year", "hi": "नया साल"},
    {"key": "bhogi_2027", "date": "2027-01-14", "te": "భోగి", "en": "Bhogi", "hi": "भोगी"},
    {"key": "sankranti_2027", "date": "2027-01-15", "te": "సంక్రాంతి", "en": "Sankranti / Pongal", "hi": "मकर संक्रांति"},
    {"key": "republic_2027", "date": "2027-01-26", "te": "గణతంత్ర దినోత్సవం", "en": "Republic Day", "hi": "गणतंत्र दिवस"},
    {"key": "shivaratri_2027", "date": "2027-03-06", "te": "మహా శివరాత్రి", "en": "Maha Shivaratri", "hi": "महाशिवरात्रि"},
    {"key": "eid_fitr_2027", "date": "2027-03-10", "approx": True, "te": "రంజాన్", "en": "Eid-ul-Fitr", "hi": "ईद-उल-फ़ितर"},
    {"key": "holi_2027", "date": "2027-03-22", "te": "హోలీ", "en": "Holi", "hi": "होली"},
    {"key": "ugadi_2027", "date": "2027-04-07", "te": "ఉగాది", "en": "Ugadi / Gudi Padwa", "hi": "गुड़ी पड़वा"},
    {"key": "independence_2027", "date": "2027-08-15", "te": "స్వాతంత్ర్య దినోత్సవం", "en": "Independence Day", "hi": "स्वतंत्रता दिवस"},
    {"key": "rakhi_2027", "date": "2027-08-17", "te": "రాఖీ పండుగ", "en": "Raksha Bandhan", "hi": "रक्षा बंधन"},
    {"key": "janmashtami_2027", "date": "2027-08-25", "te": "కృష్ణాష్టమి", "en": "Janmashtami", "hi": "जन्माष्टमी"},
    {"key": "vinayaka_2027", "date": "2027-09-04", "te": "వినాయక చవితి", "en": "Ganesh Chaturthi", "hi": "गणेश चतुर्थी"},
    {"key": "onam_2027", "date": "2027-09-12", "te": "ఓనం", "en": "Onam", "hi": "ओणम"},
    {"key": "dasara_2027", "date": "2027-10-09", "te": "దసరా", "en": "Dussehra", "hi": "दशहरा"},
    {"key": "diwali_2027", "date": "2027-10-29", "te": "దీపావళి", "en": "Diwali", "hi": "दीपावली"},
    {"key": "christmas_2027", "date": "2027-12-25", "te": "క్రిస్మస్", "en": "Christmas", "hi": "क्रिसमस"},
)
# Words a reel may never say unless the owner's own offer words have them (no fake urgency, no unproven claims).
CLAIM_WORDS = re.compile(
    r"(\bfree\b|\bbest\b|\bcheapest\b|\blowest\b|guarantee\w*|\b100\s*%|\boriginal\b|\bgenuine\b|\bpure\b|hurry|"
    r"last chance|limited stock|only today|today only|sale ends|\bdiscount\w*|\boffer\w*|\bcure\w*|\bmiracle\b|"
    r"ఉచితం|ఉచిత|బెస్ట్|అత్యుత్తమ|అతి తక్కువ|గ్యారంటీ|హామీ|అసలైన|స్వచ్ఛమైన|త్వరపడండి|చివరి అవకాశం|ఈరోజే చివరి|"
    r"తగ్గింపు|డిస్కౌంట్|ఆఫర్|నయం|मुफ़्त|मुफ्त|सबसे सस्ता|सबसे अच्छा|गारंटी|असली|शुद्ध|जल्दी करें|आखिरी मौका|छूट|"
    r"डिस्काउंट|ऑफ़र|ऑफर|इलाज)", re.I)
NUMBER_WORDS = re.compile(
    r"\b(one|two|three|four|five|six|seven|eight|nine|ten|hundred|thousand|lakh|crore|half|double|dozen)\b|"
    r"(ఒకటి|ఒక్క|రెండు|మూడు|నాలుగు|ఐదు|పది|వంద|వేయి|వెయ్యి|లక్ష|కోటి|సగం|డబుల్|రెట్టింపు|"
    r"एक|दो|तीन|चार|पांच|पाँच|दस|सौ|हज़ार|हजार|लाख|करोड़|आधा|डबल)", re.I)
_DIGIT = re.compile(r"\d")  # \d matches every script's digits (Telugu ౦-౯, Devanagari ०-९ ...)
_URL = re.compile(r"(https?://\S+|www\.\S+|\b\S+\.(com|in|net|org)\S*)", re.I)
_PHONE = re.compile(r"\+?\d[\d\s-]{7,}\d")
_TAG = re.compile(r"\[[^\]]{1,30}\]")

FIXED = {  # fixed lines when no model answered (te / hi / en); {name} {item} {festival} {topic}
    "hook_product": {"te": "{item} రెడీగా ఉంది", "en": "{item} is ready for you", "hi": "{item} तैयार है"},
    "hook_offer": {"te": "{name} లో కొత్త ఆఫర్", "en": "A new offer at {name}", "hi": "{name} में नया ऑफ़र"},
    "hook_festival": {"te": "{festival} శుభాకాంక్షలు", "en": "Happy {festival}", "hi": "{festival} की शुभकामनाएँ"},
    "hook_angle": {"te": "{topic}", "en": "{topic}", "hi": "{topic}"},
    "hook_new": {"te": "కొత్తగా వచ్చింది: {item}", "en": "Just in: {item}", "hi": "नया आया है: {item}"},
    "say_hook_product": {"te": "{name} నుంచి ఈరోజు మీ కోసం.", "en": "From {name}, today for you.", "hi": "{name} से आज आपके लिए."},
    "say_product": {"te": "{item}, ధర స్క్రీన్ మీద చూడండి.", "en": "{item}, see the price on screen.", "hi": "{item}, दाम स्क्रीन पर देखिए."},
    "say_festival": {"te": "{name} తరఫున మీ కుటుంబానికి {festival} శుభాకాంక్షలు.", "en": "Happy {festival} to your family from {name}.",
                     "hi": "{name} की ओर से आपके परिवार को {festival} की शुभकामनाएँ."},
    "say_angle": {"te": "{name} లో {topic}.", "en": "{topic}, at {name}.", "hi": "{name} में {topic}."},
    "say_steps": {"te": "ఇలా సులువుగా మాతో చేయండి.", "en": "It is easy, here is how.", "hi": "आसान है, ऐसे कीजिए."},
    "say_end": {"te": "{cta}.", "en": "{cta}.", "hi": "{cta}."},
}
STEPS = {"te": ["link తెరవండి", "కావాల్సింది ఎంచుకోండి", "పంపండి, మేం చూసుకుంటాం"],
         "en": ["Open the link", "Pick what you need", "Send it, we take care"],
         "hi": ["link खोलिए", "जो चाहिए चुनिए", "भेजिए, बाकी हम देखेंगे"]}
TAGS = {"new": {"te": "కొత్తది", "en": "New", "hi": "नया"}, "offer": {"te": "ఆఫర్", "en": "Offer", "hi": "ऑफ़र"},
        "festival": {"te": "పండగ", "en": "Festival", "hi": "त्योहार"}}
NO_LINK_END = {"te": "ASKODOX లో '{name}' వెతకండి", "en": "Search '{name}' on ASKODOX", "hi": "ASKODOX पर '{name}' खोजिए"}

# The page's own words, one line per state (Tell); the app never builds sentences itself.
SAY = {
    "setup": {"te": "రోజూ ఉదయం {hour} కి మీ షాప్ కోసం ఒక చిన్న రీల్ నేనే రెడీ చేస్తాను. నచ్చితే మీరే WhatsApp status లో పెట్టుకోవచ్చు. మొదలుపెట్టనా?",
              "en": "Every morning at {hour} I will make a short reel for your shop. If you like it, you post it yourself. Shall I start?",
              "hi": "रोज़ सुबह {hour} बजे मैं आपकी दुकान के लिए एक छोटी reel बनाऊँगा. पसंद आए तो आप ख़ुद पोस्ट कीजिए. शुरू करूँ?"},
    "setup_me": {"te": "రోజూ ఉదయం {hour} కి మీ పని గురించి ఒక చిన్న రీల్ నేనే రెడీ చేస్తాను. మొదలుపెట్టనా?",
                 "en": "Every morning at {hour} I will make a short reel about your work. Shall I start?",
                 "hi": "रोज़ सुबह {hour} बजे मैं आपके काम पर एक छोटी reel बनाऊँगा. शुरू करूँ?"},
    "making": {"te": "మీ రీల్ తయారవుతోంది, కొద్ది నిమిషాల్లో రెడీ.", "en": "Your reel is being made, ready in a few minutes.",
               "hi": "आपकी reel बन रही है, कुछ मिनट में तैयार."},
    "ready": {"te": "ఈరోజు రీల్ రెడీ. నచ్చితే అవును, మార్చాలంటే కాదు, వద్దంటే ఆపు.",
              "en": "Today's reel is ready. Yes if you like it, No to change it, Stop if you don't want it.",
              "hi": "आज की reel तैयार है. पसंद है तो हाँ, बदलना है तो नहीं, नहीं चाहिए तो रुको."},
    "approved": {"te": "గ్యాలరీలో సేవ్ అయింది. WhatsApp నొక్కి Status ఎంచుకోండి.",
                 "en": "Saved to your gallery. Tap WhatsApp and pick Status.",
                 "hi": "गैलरी में सेव हो गई. WhatsApp दबाकर Status चुनिए."},
    "failed": {"te": "ఈసారి రీల్ రాలేదు. మళ్ళీ చేయనా?", "en": "The reel did not come out this time. Shall I try again?",
               "hi": "इस बार reel नहीं बनी. फिर से बनाऊँ?"},
    "paused": {"te": "రోజూ రీల్స్ ఆపేశాను. మళ్ళీ కావాలంటే మొదలు నొక్కండి.", "en": "Daily reels are paused. Tap Start to get them again.",
               "hi": "रोज़ की reels रुकी हैं. फिर चाहिए तो शुरू दबाइए."},
    "needs_photo": {"te": "మీ షాప్ లేదా వస్తువు ఫోటో ఒకటి తీస్తే, దాంతో రీల్ చేస్తాను.",
                    "en": "Take one photo of your shop or an item, and I will make the reel with it.",
                    "hi": "अपनी दुकान या सामान की एक फ़ोटो लीजिए, उससे reel बनाऊँगा."},
    "credits_low": {"te": "AI Credits తక్కువగా ఉన్నాయి. కొంచెం recharge చేస్తే ఈ రీల్ మీదే.",
                    "en": "AI Credits are low. A small recharge and this reel is yours.",
                    "hi": "AI Credits कम हैं. थोड़ा recharge कीजिए, यह reel आपकी."},
    "redo_limit": {"te": "ఈరోజు మూడుసార్లు మార్చాం. ఈ రీల్ ఉంచనా? కొత్తది రేపు వస్తుంది.",
                   "en": "Changed three times today. Keep this one? A new one comes tomorrow.",
                   "hi": "आज तीन बार बदला. यही रखूँ? नई कल आएगी."},
    "stop_ask": {"te": "ఈ ఒక్క రీల్ వద్దా, లేక రోజూ రీల్స్ ఆపేయనా?", "en": "Skip only this reel, or stop the daily reels?",
                 "hi": "सिर्फ़ यह reel छोड़ूँ, या रोज़ की reels रोक दूँ?"},
    "change_ask": {"te": "ఏం మార్చాలి?", "en": "What should I change?", "hi": "क्या बदलूँ?"},
    "price_changed": {"te": "ఈ రీల్ తర్వాత ధర మారింది. కొత్తది చేయనా?", "en": "The price changed after this reel. Make a new one?",
                      "hi": "इस reel के बाद दाम बदला. नई बनाऊँ?"},
}
CHANGE_CHIPS = {"te": ["వేరే వస్తువు", "మాటలు తక్కువ", "ఆఫర్ చూపించు", "English లో", "మాట లేకుండా"],
                "en": ["Another item", "Fewer words", "Show the offer", "In Telugu", "Without voice"],
                "hi": ["दूसरा सामान", "कम शब्द", "ऑफ़र दिखाओ", "English में", "आवाज़ के बिना"]}
SETUP_CHIPS = {"te": ["వారానికి ఒకటి", "పండగలకే", "8 గంటలకి", "English లో", "మాట లేకుండా"],
               "en": ["Once a week", "Only festivals", "At 8", "In Telugu", "Without voice"],
               "hi": ["हफ़्ते में एक", "सिर्फ़ त्योहार", "8 बजे", "English में", "आवाज़ के बिना"]}


class ReelError(Exception):
    def __init__(self, status: int, code: str, message: str = "") -> None:
        super().__init__(message or code)
        self.status, self.code, self.message = status, code, message or code


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _pick(table: Dict[str, str], lang: str) -> str:
    return table.get(lang) or table.get("en") or next(iter(table.values()))


def _rupees(paise: int) -> str:
    value = paise / 100
    return f"₹{value:,.0f}" if paise % 100 == 0 else f"₹{value:,.2f}"


UNIT_WORDS = {"kg": "kg", "g": "g", "l": "L", "ml": "ml", "pcs": "", "pc": "", "nos": "", "no": "", "unit": "",
              "dozen": "dozen", "plate": "plate", "box": "box", "pack": "pack", "m": "m", "hr": "hr"}


def price_label(price_paise: int, unit: str, includes_tax: bool) -> str:
    """'₹240 / kg' (+GST when the record's price is without tax). Empty for no price."""
    if price_paise <= 0:
        return ""
    unit_word = UNIT_WORDS.get((unit or "").strip().lower(), (unit or "").strip()[:8])
    out = _rupees(price_paise) + (f" / {unit_word}" if unit_word else "")
    return out + ("" if includes_tax else " +GST")


# ------------------------------------------------------------ truth --
def clean_line(text: str, *, allowed: str = "", max_words: int = MAX_SAY_WORDS) -> str:
    """One spoken / shown line from the model: sentences with a number, a link or a phone are DROPPED, claim words are
    removed unless the owner's own words (``allowed``) have them, audio tags removed, length capped."""
    text = _TAG.sub("", unicodedata.normalize("NFC", str(text or "")))
    text = " ".join(text.replace("\n", " ").split())
    keep = []
    for sentence in re.split(r"(?<=[.!?।])\s+", text):
        if not sentence.strip():
            continue
        if _DIGIT.search(sentence) or NUMBER_WORDS.search(sentence) or _URL.search(sentence) or _PHONE.search(sentence):
            continue
        low_allowed = allowed.lower()

        def strip_claim(m: "re.Match[str]") -> str:
            return m.group(0) if m.group(0).lower() in low_allowed else ""

        sentence = " ".join(CLAIM_WORDS.sub(strip_claim, sentence).split())
        if sentence.strip(" ,.!?-"):
            keep.append(sentence)
    words = " ".join(keep).split()
    return " ".join(words[:max_words]).strip(" ,-")


def festival_ahead(today: date, *, within: int = 2) -> Optional[Dict[str, Any]]:
    for row in FESTIVALS:
        try:
            when = date.fromisoformat(row["date"])
        except ValueError:
            continue
        if 0 <= (when - today).days <= within:
            return row
    return None


def festival_list_ends() -> str:
    return max(row["date"] for row in FESTIVALS)


def month_estimate(often: str, free_n: int, rate_paise: int) -> Dict[str, Any]:
    """How many reels a month the chosen schedule makes, how many are free, the most it can cost (only APPROVED reels
    are charged, so the real bill is usually less)."""
    per_month = {"daily": 30, "weekly": 4, "festival": 2}.get(often, 30)
    paid = max(0, per_month - free_n)
    return {"reels": per_month, "free": min(free_n, per_month), "paid_max": paid, "rate_paise": rate_paise,
            "max_paise": paid * rate_paise}


def cost_lines(often: str, free_n: int, rate_paise: int, lang: str) -> Dict[str, str]:
    est = month_estimate(often, free_n, rate_paise)
    if rate_paise <= 0:
        te = "ఇప్పుడు ఉచితం. మీరు అవును అన్న రీల్స్‌కే ఎప్పుడైనా ఛార్జ్ ఉంటుంది."
        en = "Free right now. Any charge is only for reels you say Yes to."
        hi = "अभी मुफ़्त. पैसे सिर्फ़ उन reels के जिन पर आप हाँ कहें."
    else:
        rate = _rupees(rate_paise)
        most = _rupees(est["max_paise"])
        te = (f"నెలకు దాదాపు {est['reels']} రీల్స్. మొదటి {est['free']} ఉచితం. తర్వాత మీరు అవును అన్న ఒక్కో రీల్‌కి "
              f"{rate} AI Credits (నెలకు ఎక్కువలో ఎక్కువ {most}).")
        en = (f"About {est['reels']} reels a month. The first {est['free']} are free; after that {rate} AI Credits for each "
              f"reel you say Yes to (at most {most} a month).")
        hi = (f"महीने में लगभग {est['reels']} reels. पहली {est['free']} मुफ़्त; उसके बाद हर हाँ वाली reel पर {rate} AI Credits "
              f"(महीने में ज़्यादा से ज़्यादा {most}).")
    return {"te": te, "en": en, "hi": hi, "line": {"te": te, "hi": hi}.get(lang, en)}


# ------------------------------------------------------------ engine --
class ReelMachine:
    def __init__(self, db_path: str, *, files_dir: Optional[str] = None,
                 clock: Callable[[], datetime] = _now,
                 write_text: Optional[Callable[[str], str]] = None,
                 voice: Optional[Callable[[str, str], Optional[bytes]]] = None,
                 render: Optional[Callable[[Dict[str, Any]], Dict[str, Any]]] = None,
                 credits: Any = None,
                 notify: Optional[Callable[..., Any]] = None,
                 setting: Optional[Callable[[str, float], float]] = None,
                 background: bool = True) -> None:
        self.db_path = db_path
        self.files_dir = files_dir or os.path.join(os.path.dirname(os.path.abspath(db_path)), "reel_machine")
        self.clock = clock
        self.write_text = write_text
        self.voice = voice
        self.render = render or render_in_child
        self.credits = credits
        self.notify = notify
        self.setting = setting or (lambda key, default: default)
        self.background = background
        self._slots = threading.BoundedSemaphore(MAX_PARALLEL)
        self._ensure()

    # ---------------------------------------------------------- storage --
    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=15)
        conn.row_factory = sqlite3.Row
        return conn

    def _ensure(self) -> None:
        with closing(self._connect()) as conn:
            for sql in SCHEMA:
                conn.execute(sql)
            conn.commit()

    def _ist(self) -> datetime:
        return self.clock().astimezone(IST)

    def _today(self) -> str:
        return self._ist().date().isoformat()

    def _stamp(self) -> str:
        return self.clock().astimezone(timezone.utc).isoformat()

    @staticmethod
    def scope_biz(business_id: str) -> str:
        return f"biz:{business_id}"

    @staticmethod
    def scope_me(user: str) -> str:
        return f"me:{user}"

    @staticmethod
    def _has(conn: sqlite3.Connection, table: str) -> bool:
        return conn.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", (table,)).fetchone() is not None

    @staticmethod
    def _cols(conn: sqlite3.Connection, table: str) -> set:
        try:
            return {r[1] for r in conn.execute(f"PRAGMA table_info({table})")}
        except sqlite3.Error:
            return set()

    # ---------------------------------------------------------- access --
    def owner_check(self, business_id: str, user: str) -> Dict[str, Any]:
        """Only the shop's OWNER runs its reels (the yes spends the owner's credits). A stranger gets 404, staff 403."""
        with closing(self._connect()) as conn:
            if not self._has(conn, "pos_businesses"):
                raise ReelError(404, "not_found", "Shop not found.")
            row = conn.execute("SELECT * FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
            if row is None:
                raise ReelError(404, "not_found", "Shop not found.")
            if row["owner_user_id"] == user:
                return dict(row)
            member = None
            if self._has(conn, "pos_members"):
                member = conn.execute("SELECT 1 FROM pos_members WHERE business_id = ? AND app_user_id = ? AND active = 1",
                                      (business_id, user)).fetchone()
        if member:
            raise ReelError(403, "not_owner", "Only the shop owner can run its reels.")
        raise ReelError(404, "not_found", "Shop not found.")

    # ----------------------------------------------------------- facts --
    def facts(self, scope: str) -> Dict[str, Any]:
        """Everything a reel may say, read from the records (never from the model)."""
        kind, _, key = scope.partition(":")
        if kind == "me":
            return self._me_facts(key)
        return self._biz_facts(key)

    def _me_facts(self, user: str) -> Dict[str, Any]:
        name, lines = "", []
        with closing(self._connect()) as conn:
            if self._has(conn, "user_profiles"):
                row = conn.execute("SELECT name FROM user_profiles WHERE user_id = ?", (user,)).fetchone()
                name = str((row["name"] if row else "") or "").strip()
            sched = conn.execute("SELECT topics FROM reel_schedules WHERE scope = ?", (self.scope_me(user),)).fetchone()
            photos = conn.execute("SELECT id FROM reel_photos WHERE scope = ? ORDER BY created_at DESC",
                                  (self.scope_me(user),)).fetchall()
        if sched:
            lines = [str(x) for x in json.loads(sched["topics"] or "[]")][:MAX_TOPICS]
        return {"kind": "me", "name": name or "", "user": user, "flows": ["me"], "regulated": False, "festivals_ok": True,
                "products": [], "offer": "", "hours": "", "area": "", "link": "", "lines": lines,
                "photos": [r["id"] for r in photos], "category": "", "subs": []}

    def _biz_facts(self, business_id: str) -> Dict[str, Any]:
        from app.services import business_kit

        with closing(self._connect()) as conn:
            shop = conn.execute("SELECT * FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
            if shop is None:
                raise ReelError(404, "not_found", "Shop not found.")
            profile: Dict[str, Any] = {}
            if self._has(conn, "shop_profiles"):
                row = conn.execute("SELECT data FROM shop_profiles WHERE business_id = ?", (business_id,)).fetchone()
                try:
                    profile = json.loads(row["data"]) if row else {}
                except (TypeError, ValueError):
                    profile = {}
            link = ""
            if self._has(conn, "shop_links"):
                row = conn.execute("SELECT slug, enabled FROM shop_links WHERE business_id = ?", (business_id,)).fetchone()
                if row and int(row["enabled"] or 0):
                    link = f"askodox.com/s/{row['slug']}"
            products = self._products(conn, business_id)
            photos = [r["id"] for r in conn.execute("SELECT id FROM reel_photos WHERE scope = ? ORDER BY created_at DESC",
                                                    (self.scope_biz(business_id),))]
        try:
            kit = business_kit.shop_kit(str(profile.get("category") or ""), str(profile.get("subcategory") or ""),
                                        str(profile.get("more") or ""), str(shop["template"] or ""))
        except Exception:
            kit = {"flows": ["1"], "subs": [], "kind": "", "high_stakes": False}
        category = str(profile.get("category") or kit.get("kind") or "")
        subs = [str(x) for x in kit.get("subs") or []]
        picked = str(profile.get("category") or "")
        known = (bool(picked) and not picked.startswith("other")) or str(shop["template"] or "") not in ("", "general")
        # Unknown kinds show no prices (a medicine or a liquor shop must never become a price advert by accident).
        regulated = (not known or bool(kit.get("high_stakes")) or category in REGULATED_CATEGORIES
                     or any(s in REGULATED_SUBS for s in subs))
        festivals_ok = not (set(subs) & NO_FESTIVAL_SUBS)
        area = " ".join(x for x in (str(profile.get("landmark") or ""), str(profile.get("address") or "")) if x)[:80]
        return {"kind": "biz", "business_id": business_id, "name": str(shop["name"] or "").strip(),
                "owner": shop["owner_user_id"], "flows": [str(f) for f in kit.get("flows") or ["1"]] or ["1"],
                "category": category, "subs": subs, "regulated": regulated, "festivals_ok": festivals_ok,
                "products": products, "offer": str(profile.get("offers") or "").strip()[:300],
                "hours": str(profile.get("hours") or "").strip()[:60], "area": area, "link": link, "lines": [],
                "photos": photos}

    def _products(self, conn: sqlite3.Connection, business_id: str) -> List[Dict[str, Any]]:
        """Sellable items only: active, a price, not buy-only, not ask-price, in stock when stock is tracked; never
        liquor / tobacco. Sold count of the last 30 days for the spotlight order."""
        if not self._has(conn, "pos_products"):
            return []
        cols = self._cols(conn, "pos_products")
        where = ["business_id = ?", "active = 1", "price_paise > 0"]
        if "buy_only" in cols:
            where.append("COALESCE(buy_only, 0) = 0")
        if "ask_price" in cols:
            where.append("COALESCE(ask_price, 0) = 0")
        rows = conn.execute(f"SELECT * FROM pos_products WHERE {' AND '.join(where)} ORDER BY created_at DESC LIMIT 400",
                            (business_id,)).fetchall()
        photos = set()
        if self._has(conn, "pos_product_photos"):
            photos = {r[0] for r in conn.execute("SELECT product_id FROM pos_product_photos WHERE business_id = ?",
                                                 (business_id,))}
        stock: Dict[str, int] = {}
        if self._has(conn, "pos_stock_moves"):
            stock = {r[0]: int(r[1] or 0) for r in conn.execute(
                "SELECT product_id, SUM(qty_milli) FROM pos_stock_moves WHERE business_id = ? GROUP BY product_id",
                (business_id,))}
        sold: Dict[str, int] = {}
        if self._has(conn, "pos_invoice_lines") and self._has(conn, "pos_invoices"):
            since = (self._ist().date() - timedelta(days=30)).isoformat()
            sold = {r[0]: int(r[1] or 0) for r in conn.execute(
                "SELECT l.product_id, COUNT(*) FROM pos_invoice_lines l JOIN pos_invoices i ON i.id = l.invoice_id"
                " WHERE i.business_id = ? AND i.local_date >= ? AND i.status != 'cancelled' GROUP BY l.product_id",
                (business_id, since))}
        out = []
        for r in rows:
            name = str(r["name_te"] or "").strip() or str(r["name"] or "").strip()
            if not name or NEVER_SHOWN.search(f"{r['name']} {r['name_te']}"):
                continue
            if int(r["track_stock"] or 0) and stock.get(r["id"], 0) <= 0:
                continue
            out.append({"id": r["id"], "name": str(r["name"]), "name_te": str(r["name_te"] or ""),
                        "unit": str(r["unit"] or ""), "price_paise": int(r["price_paise"]),
                        "includes_tax": bool(int(r["price_includes_tax"] if r["price_includes_tax"] is not None else 1)),
                        "photo": r["id"] in photos, "created_at": str(r["created_at"] or ""),
                        "sold": sold.get(r["id"], 0)})
        out.sort(key=lambda p: (not p["photo"], -p["sold"]))
        return out

    # ----------------------------------------------------------- setup --
    def _schedule(self, conn: sqlite3.Connection, scope: str) -> Optional[Dict[str, Any]]:
        row = conn.execute("SELECT * FROM reel_schedules WHERE scope = ?", (scope,)).fetchone()
        if not row:
            return None
        out = dict(row)
        out["topics"] = json.loads(out.get("topics") or "[]")
        out["skip_festivals"] = json.loads(out.get("skip_festivals") or "[]")
        return out

    def setup_guess(self, scope: str, lang: str = "te") -> Dict[str, Any]:
        """ASKODOX's own filled setup (never an empty box): daily at 7, the screen language, voice on, topics from the
        records. The person only says yes / no / stop."""
        lang = lang if lang in LANGS else "en"
        facts = self.facts(scope)
        topics = self._topic_lines(facts, lang)
        free_n = self.free_per_month()
        rate = self.rate()
        often = "daily" if facts["products"] or facts["kind"] == "biz" else "weekly"
        if facts["kind"] == "me" and not topics:
            often = "weekly"
        setup = {"often": often, "hour": 7, "language": lang, "voice": True,
                 "festivals": bool(facts["festivals_ok"] and not facts["regulated"]), "triggers": True,
                 "topics": topics, "needs_photo": not self._has_photo(facts)}
        return self._with_setup_words(setup, facts, free_n, rate)

    def _with_setup_words(self, setup: Dict[str, Any], facts: Dict[str, Any], free_n: int, rate: int) -> Dict[str, Any]:
        lang = setup["language"]
        key = "setup_me" if facts["kind"] == "me" else "setup"
        out = dict(setup)
        out["say"] = {k: v.format(hour=setup["hour"]) for k, v in SAY[key].items()}
        out["cost"] = cost_lines(setup["often"], free_n, rate, lang)
        out["chips"] = SETUP_CHIPS.get(lang, SETUP_CHIPS["en"])
        out["choices"] = {"often": list(OFTEN), "hour": list(HOURS), "language": list(LANGS)}
        return out

    def _has_photo(self, facts: Dict[str, Any]) -> bool:
        return bool(facts["photos"]) or any(p["photo"] for p in facts["products"])

    def _topic_lines(self, facts: Dict[str, Any], lang: str) -> List[str]:
        """Up to five lines the person can SEE on the setup card before saying yes (for a person without a shop these
        are the only facts a reel may use)."""
        out: List[str] = []
        if facts["kind"] == "me":
            return list(facts["lines"]) or self._me_lines(facts["user"])
        for p in facts["products"][:3]:
            label = p["name_te"] if lang == "te" and p["name_te"] else p["name"]
            out.append(label)
        if facts["offer"]:
            out.append(facts["offer"][:80])
        flow = facts["flows"][0] if facts["flows"] else "1"
        out.append(_pick(ANGLES.get(flow, ANGLES["1"])["topic"], lang))
        seen, uniq = set(), []
        for line in out:
            if line and line not in seen:
                seen.add(line)
                uniq.append(line)
        return uniq[:MAX_TOPICS]

    def _me_lines(self, user: str) -> List[str]:
        """A person without a shop: their work / town lines from what they told ASKODOX, shown for a yes (never used
        before the yes)."""
        try:
            from app.services import memory_facts

            rows = memory_facts.facts(self.db_path, user)
        except Exception:
            rows = []
        out = []
        for row in rows:
            if row.get("kind") in ("work", "place") and row.get("value"):
                out.append(str(row["value"])[:60])
        return out[:3]

    def setup_change(self, scope: str, current: Dict[str, Any], words: str) -> Dict[str, Any]:
        """కాదు on the setup card: the person's words change the guess (one small model call; word rules without it).
        Only the fixed choices can change; the answer is shown again for a yes."""
        base = {k: current.get(k) for k in ("often", "hour", "language", "voice", "festivals", "triggers", "topics")}
        base = self._valid_setup(base)
        change = self._setup_delta(words)
        for key, value in change.items():
            base[key] = value
        base = self._valid_setup(base)
        facts = self.facts(scope)
        base["needs_photo"] = not self._has_photo(facts)
        return self._with_setup_words(base, facts, self.free_per_month(), self.rate())

    @staticmethod
    def _valid_setup(data: Dict[str, Any]) -> Dict[str, Any]:
        often = data.get("often") if data.get("often") in OFTEN else "daily"
        try:
            hour = int(data.get("hour") or 7)
        except (TypeError, ValueError):
            hour = 7
        hour = hour if hour in HOURS else 7
        lang = data.get("language") if data.get("language") in LANGS else "te"
        topics = [" ".join(str(t).split())[:80] for t in (data.get("topics") or []) if str(t).strip()][:MAX_TOPICS]
        return {"often": often, "hour": hour, "language": lang, "voice": bool(data.get("voice", True)),
                "festivals": bool(data.get("festivals", True)), "triggers": bool(data.get("triggers", True)),
                "topics": topics}

    def _setup_delta(self, words: str) -> Dict[str, Any]:
        text = " ".join(str(words or "").split())[:300]
        if not text:
            return {}
        out: Dict[str, Any] = {}
        if self.write_text:
            prompt = (
                "A shop owner is setting up automatic daily reels. Turn their words into a JSON change. Keys allowed "
                '(only the ones they asked): "often": "daily"|"weekly"|"festival", "hour": 6|7|8|9, "language": one of '
                + ", ".join(LANGS) + ', "voice": true|false, "festivals": true|false. Reply with JSON only.\n'
                f"Their words: {text}")
            try:
                raw = self.write_text(prompt) or ""
                found = re.search(r"\{.*\}", raw, re.S)
                data = json.loads(found.group(0)) if found else {}
                if isinstance(data, dict):
                    out = {k: data[k] for k in ("often", "hour", "language", "voice", "festivals") if k in data}
            except Exception:
                out = {}
        if not out:
            out = self._setup_rules(text)
        return out

    @staticmethod
    def _setup_rules(text: str) -> Dict[str, Any]:
        low = text.lower()
        out: Dict[str, Any] = {}
        if re.search(r"week|వారం|వారాని|వారానికి|हफ़्त|हफ्त|सप्ताह", low):
            out["often"] = "weekly"
        elif re.search(r"festival|పండగ|పండుగ|त्योहार", low):
            out["often"] = "festival"
        elif re.search(r"daily|every day|రోజూ|रोज़|रोज", low):
            out["often"] = "daily"
        hour = re.search(r"\b([6-9])\b", low)
        if hour:
            out["hour"] = int(hour.group(1))
        for code, pattern in (("en", r"english|ఇంగ్లీష్|अंग्रेज़ी"), ("hi", r"hindi|హిందీ|हिंदी|हिन्दी"),
                              ("te", r"telugu|తెలుగు|तेलुगु"), ("ta", r"tamil|తమిళ"), ("kn", r"kannada|కన్నడ"),
                              ("ml", r"malayalam|మలయాళ")):
            if re.search(pattern, low):
                out["language"] = code
        if re.search(r"(without|no) (voice|sound)|మాట లేకుండా|సౌండ్ లేకుండా|आवाज़ के बिना|बिना आवाज़", low):
            out["voice"] = False
        elif re.search(r"with voice|మాటతో|आवाज़ के साथ", low):
            out["voice"] = True
        if re.search(r"no festival|పండగ.*వద్దు|त्योहार.*नहीं", low):
            out["festivals"] = False
        return out

    def save_schedule(self, scope: str, user: str, setup: Dict[str, Any], *, business_id: Optional[str] = None) -> Dict[str, Any]:
        data = self._valid_setup(setup)
        now = self._stamp()
        with closing(self._connect()) as conn:
            conn.execute(
                "INSERT INTO reel_schedules (scope, business_id, user_id, often, hour, language, voice, festivals,"
                " triggers, topics, state, paused_reason, unanswered, created_at, updated_at) VALUES"
                " (?,?,?,?,?,?,?,?,?,?, 'active', '', 0, ?, ?) ON CONFLICT(scope) DO UPDATE SET often=excluded.often,"
                " hour=excluded.hour, language=excluded.language, voice=excluded.voice, festivals=excluded.festivals,"
                " triggers=excluded.triggers, topics=excluded.topics, state='active', paused_reason='', unanswered=0,"
                " user_id=excluded.user_id, updated_at=excluded.updated_at",
                (scope, business_id, user, data["often"], data["hour"], data["language"], int(data["voice"]),
                 int(data["festivals"]), int(data["triggers"]), json.dumps(data["topics"], ensure_ascii=False), now, now))
            conn.commit()
            return self._schedule(conn, scope) or {}

    def set_state(self, scope: str, state: str, reason: str = "") -> Dict[str, Any]:
        if state not in ("active", "paused"):
            raise ReelError(400, "bad_state")
        with closing(self._connect()) as conn:
            n = conn.execute("UPDATE reel_schedules SET state = ?, paused_reason = ?, unanswered = 0, updated_at = ?"
                             " WHERE scope = ?", (state, reason if state == "paused" else "", self._stamp(), scope)).rowcount
            conn.commit()
            if not n:
                raise ReelError(404, "no_schedule", "No reel schedule yet.")
            return self._schedule(conn, scope) or {}

    def set_triggers(self, scope: str, on: bool) -> None:
        with closing(self._connect()) as conn:
            conn.execute("UPDATE reel_schedules SET triggers = ?, updated_at = ? WHERE scope = ?",
                         (int(on), self._stamp(), scope))
            conn.commit()

    def add_photo(self, scope: str, user: str, data: bytes, mime: str, *, business_id: Optional[str] = None) -> str:
        if mime not in ("image/jpeg", "image/png", "image/webp") or not data or len(data) > 4_000_000:
            raise ReelError(400, "bad_photo", "Send one JPG / PNG photo under 4 MB.")
        data = shrink_photo(data)
        pid = uuid.uuid4().hex
        with closing(self._connect()) as conn:
            conn.execute("INSERT INTO reel_photos (id, scope, business_id, user_id, image, mime, created_at) VALUES"
                         " (?,?,?,?,?,?,?)", (pid, scope, business_id, user, data, "image/jpeg", self._stamp()))
            old = conn.execute("SELECT id FROM reel_photos WHERE scope = ? ORDER BY created_at DESC LIMIT -1 OFFSET ?",
                               (scope, MAX_PHOTOS)).fetchall()
            for row in old:
                conn.execute("DELETE FROM reel_photos WHERE id = ?", (row["id"],))
            conn.commit()
        return pid

    # ----------------------------------------------------------- money --
    def free_per_month(self) -> int:
        try:
            return int(self.setting("reel.free_per_month", FREE_PER_MONTH_DEFAULT))
        except Exception:
            return FREE_PER_MONTH_DEFAULT

    def rate(self) -> int:
        try:
            return int(self.credits.price("reel")) if self.credits is not None else 0
        except Exception:
            return 0

    def free_left(self, scope: str) -> int:
        month = self._today()[:7]
        with closing(self._connect()) as conn:
            used = conn.execute("SELECT COUNT(*) FROM reels WHERE scope = ? AND free_used = 1 AND substr(day, 1, 7) = ?",
                                (scope, month)).fetchone()[0]
        return max(0, self.free_per_month() - int(used))

    # --------------------------------------------------------- overview --
    def overview(self, scope: str, lang: str = "te") -> Dict[str, Any]:
        lang = lang if lang in LANGS else "en"
        today = self._today()
        with closing(self._connect()) as conn:
            sched = self._schedule(conn, scope)
            rows = [dict(r) for r in conn.execute(
                "SELECT * FROM reels WHERE scope = ? ORDER BY created_at DESC LIMIT ?", (scope, MAX_HISTORY + 20))]
            seen = conn.execute("SELECT 1 FROM reel_seen WHERE scope = ?", (scope,)).fetchone()
        facts = self.facts(scope)
        current = [r for r in rows if r["day"] == today and r["state"] in ("making", "ready", "failed", "approved")]
        main = next((r for r in current if r["kind"] in ("scheduled", "preview")), None)
        extra = next((r for r in current if r["kind"] in TRIGGER_KINDS), None)
        redo_left = self._redo_left(rows, today)
        free_left = self.free_left(scope)
        rate = self.rate()
        out: Dict[str, Any] = {
            "scope": scope, "first_time": not seen, "needs_photo": not self._has_photo(facts),
            "setup": None if sched else self.setup_guess(scope, lang), "schedule": None,
            "today": self._card(main, lang, redo_left, free_left, rate, facts) if main else None,
            "extra": self._card(extra, lang, redo_left, free_left, rate, facts) if extra else None,
            "free_left": free_left, "rate_paise": rate,
            "history": [self._history_row(r, facts) for r in rows if r["state"] in ("approved", "ready", "skipped",
                                                                                   "failed")][:MAX_HISTORY],
            "say": {k: v[lang] if lang in v else v["en"] for k, v in SAY.items() if k in ("needs_photo", "paused")},
        }
        if sched:
            out["schedule"] = {k: sched[k] for k in ("often", "hour", "language", "voice", "festivals", "triggers",
                                                     "topics", "state", "paused_reason")}
            out["schedule"]["voice"] = bool(sched["voice"])
            out["schedule"]["festivals"] = bool(sched["festivals"])
            out["schedule"]["triggers"] = bool(sched["triggers"])
            out["schedule"]["cost"] = cost_lines(sched["often"], self.free_per_month(), rate, lang)
            out["schedule"]["say"] = SAY["paused"] if sched["state"] == "paused" else None
        return out

    @staticmethod
    def _redo_left(rows: List[Dict[str, Any]], today: str) -> int:
        redos = sum(1 for r in rows if r["day"] == today and int(r["version"]) > 1)
        return max(0, MAX_REDOS - redos)

    def _card(self, row: Dict[str, Any], lang: str, redo_left: int, free_left: int, rate: int,
              facts: Dict[str, Any]) -> Dict[str, Any]:
        state = row["state"]
        script = json.loads(row["script"] or "{}")
        say_key = {"making": "making", "ready": "ready", "failed": "failed", "approved": "approved"}.get(state, "ready")
        free = free_left > 0 or rate <= 0
        yes_te = "అవును" + (f" (ఉచితం, ఈ నెల {free_left} మిగిలాయి)" if free_left > 0 and rate > 0 else
                            ("" if rate <= 0 else f" ({_rupees(rate)} credits)"))
        yes_en = "Yes" + (f" (free, {free_left} left this month)" if free_left > 0 and rate > 0 else
                          ("" if rate <= 0 else f" ({_rupees(rate)} credits)"))
        yes_hi = "हाँ" + (f" (मुफ़्त, इस महीने {free_left} बाकी)" if free_left > 0 and rate > 0 else
                         ("" if rate <= 0 else f" ({_rupees(rate)} credits)"))
        stale = self._stale(row, facts) if state in ("approved", "ready") else False
        return {
            "id": row["id"], "kind": row["kind"], "state": state, "version": int(row["version"]),
            "topic": script.get("topic") or "", "topic_kind": row["topic_kind"], "seconds": row["seconds"],
            "voice": bool(row["voice"]), "language": row["language"], "redo_left": redo_left,
            "has_video": bool(row["file"]) and state in ("ready", "approved"),
            "caption": script.get("caption") or "", "fail_reason": row["fail_reason"],
            "shared_count": int(row["shared_count"]), "charged_paise": int(row["charged_paise"]),
            "free": free, "yes_label": {"te": yes_te, "en": yes_en, "hi": yes_hi}, "price_changed": stale,
            "say": SAY[say_key], "change_ask": SAY["change_ask"], "stop_ask": SAY["stop_ask"],
            "chips": CHANGE_CHIPS.get(lang, CHANGE_CHIPS["en"]),
        }

    def _history_row(self, row: Dict[str, Any], facts: Dict[str, Any]) -> Dict[str, Any]:
        script = json.loads(row["script"] or "{}")
        return {"id": row["id"], "day": row["day"], "kind": row["kind"], "state": row["state"],
                "topic": script.get("topic") or "", "shared_count": int(row["shared_count"]),
                "file_present": bool(row["file"]) and os.path.exists(self._path(row["file"])),
                "price_changed": self._stale(row, facts) if row["state"] == "approved" else False}

    @staticmethod
    def _stale(row: Dict[str, Any], facts: Dict[str, Any]) -> bool:
        """The reel shows a price or an offer that is no longer the record's: never re-share it blindly."""
        if row.get("product_id") and int(row.get("price_paise") or 0):
            now = next((p for p in facts.get("products") or [] if p["id"] == row["product_id"]), None)
            if now is None or now["price_paise"] != int(row["price_paise"]):
                return True
        if row.get("offer_text") and row["offer_text"] != facts.get("offer", ""):
            return True
        return False

    def mark_seen(self, scope: str, user: str) -> None:
        with closing(self._connect()) as conn:
            conn.execute("INSERT OR IGNORE INTO reel_seen (scope, user_id, seen_at) VALUES (?,?,?)",
                         (scope, user, self._stamp()))
            conn.commit()

    # ---------------------------------------------------------- answers --
    def _row(self, conn: sqlite3.Connection, scope: str, reel_id: str) -> Dict[str, Any]:
        row = conn.execute("SELECT * FROM reels WHERE id = ? AND scope = ?", (reel_id, scope)).fetchone()
        if row is None:
            raise ReelError(404, "not_found", "Reel not found.")
        return dict(row)

    def _move(self, conn: sqlite3.Connection, row: Dict[str, Any], state: str, **fields: Any) -> None:
        if state not in TRANSITIONS.get(row["state"], set()):
            raise ReelError(409, "bad_state", f"A {row['state']} reel cannot become {state}.")
        sets = {"state": state, **fields}
        conn.execute(f"UPDATE reels SET {', '.join(f'{k} = ?' for k in sets)} WHERE id = ?", [*sets.values(), row["id"]])

    def choose(self, scope: str, user: str, reel_id: str, choice: str, *, change: str = "", stop: str = "",
               payer: Optional[str] = None) -> Dict[str, Any]:
        """yes = approve (charged now, the month's free reels first); no = a new version from the change words (empty =
        the next topic); stop = 'today' (skip this reel) or 'daily' (pause the schedule) / 'extra' (no more extra
        reels); stop without a mode returns the question to ask."""
        choice = (choice or "").strip().lower()
        if choice not in ("yes", "no", "stop", "retry"):
            raise ReelError(400, "bad_choice", "Answer yes, no or stop.")
        with closing(self._connect()) as conn:
            row = self._row(conn, scope, reel_id)
        if choice == "yes":
            return self._approve(scope, row, payer or user)
        if choice == "retry":
            return self._retry(scope, row)
        if choice == "no":
            return self.redo(scope, user, row, change)
        mode = (stop or "").strip().lower()
        if not mode:
            return {"ask": SAY["stop_ask"], "modes": ["today", "daily"] if row["kind"] not in TRIGGER_KINDS else
                    ["today", "extra"]}
        with closing(self._connect()) as conn:
            row = self._row(conn, scope, reel_id)
            if row["state"] in ("ready", "failed", "making"):
                if row["state"] == "making":
                    conn.execute("UPDATE reels SET state = 'skipped', answered_at = ? WHERE id = ?",
                                 (self._stamp(), row["id"]))
                else:
                    self._move(conn, row, "skipped", answered_at=self._stamp())
            conn.commit()
        self._drop_file(row)
        if mode == "daily":
            try:
                self.set_state(scope, "paused", "owner")
            except ReelError:
                pass
        elif mode == "extra":
            self.set_triggers(scope, False)
        return {"id": reel_id, "state": "skipped", "stopped": mode}

    def _approve(self, scope: str, row: Dict[str, Any], payer: str) -> Dict[str, Any]:
        if row["state"] == "approved":  # yes again = share again, never charged twice
            return {"id": row["id"], "state": "approved", "charged_paise": int(row["charged_paise"]), "repeat": True}
        if row["state"] != "ready":
            raise ReelError(409, "not_ready", "The reel is not ready yet.")
        free = self.free_left(scope) > 0
        charged = 0
        if not free and self.credits is not None:
            from app.services.ai_credits import CreditsError

            try:
                out = self.credits.reserve(payer, "reel", f"reel:{row['id']}")
                charged = int(out.get("paise") or 0) if out.get("charged") else 0
            except CreditsError as error:
                if error.code == "insufficient":
                    raise ReelError(402, "credits_low", SAY["credits_low"]["en"]) from None
                raise
        with closing(self._connect()) as conn:
            current = self._row(conn, scope, row["id"])
            self._move(conn, current, "approved", answered_at=self._stamp(), charged_paise=charged, free_used=int(free))
            conn.execute("UPDATE reel_schedules SET unanswered = 0 WHERE scope = ?", (scope,))
            conn.commit()
        self._keep_script(row, payer)
        return {"id": row["id"], "state": "approved", "charged_paise": charged, "free": free,
                "say": SAY["approved"]}

    def _keep_script(self, row: Dict[str, Any], owner: str) -> None:
        """The approved reel's words also go to My Business -> My Creations (kind reel_script)."""
        try:
            from app.services import business_creations

            script = json.loads(row["script"] or "{}")
            body = "\n".join(f"{s.get('kind')}: {s.get('text') or ''} -- {s.get('say') or ''}"
                             for s in script.get("scenes") or [])
            if body.strip():
                business_creations.create(self.db_path, owner, kind="reel_script", body=body,
                                          title=str(script.get("topic") or "Reel")[:120], source="reel_machine",
                                          status="saved")
        except Exception:
            pass

    def shared(self, scope: str, reel_id: str, target: str = "") -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            row = self._row(conn, scope, reel_id)
            if row["state"] != "approved":
                raise ReelError(409, "not_approved", "Say yes first.")
            conn.execute("UPDATE reels SET shared_count = shared_count + 1, last_shared_at = ? WHERE id = ?",
                         (self._stamp(), reel_id))
            conn.commit()
        return {"id": reel_id, "shared_count": int(row["shared_count"]) + 1}

    def _retry(self, scope: str, row: Dict[str, Any]) -> Dict[str, Any]:
        if row["state"] != "failed":
            raise ReelError(409, "not_failed")
        with closing(self._connect()) as conn:
            self._move(conn, row, "making", lease_until=0, retry_at=0, fail_reason="")
            conn.commit()
        self._start(row["id"])
        return {"id": row["id"], "state": "making"}

    def redo(self, scope: str, user: str, row: Dict[str, Any], change: str) -> Dict[str, Any]:
        if row["state"] not in ("ready", "failed"):
            raise ReelError(409, "not_ready", "The reel is not ready yet.")
        with closing(self._connect()) as conn:
            rows = [dict(r) for r in conn.execute("SELECT version, day FROM reels WHERE scope = ? AND day = ?",
                                                  (scope, row["day"]))]
        if self._redo_left(rows, row["day"]) <= 0:
            raise ReelError(409, "redo_limit", SAY["redo_limit"]["en"])
        delta = self.change_delta(change, row)
        new_id = uuid.uuid4().hex
        with closing(self._connect()) as conn:
            current = self._row(conn, scope, row["id"])
            if current["state"] == "ready":
                self._move(conn, current, "replaced", answered_at=self._stamp())
            else:
                conn.execute("UPDATE reels SET state = 'replaced' WHERE id = ?", (current["id"],))
            version = int(conn.execute("SELECT MAX(version) FROM reels WHERE scope = ? AND day = ? AND kind = ?",
                                       (scope, row["day"], row["kind"])).fetchone()[0] or 1) + 1
            conn.execute(
                "INSERT INTO reels (id, scope, business_id, user_id, day, kind, version, parent_id, state, delta,"
                " change_words, language, created_at) VALUES (?,?,?,?,?,?,?,?, 'making', ?,?,?,?)",
                (new_id, scope, row["business_id"], row["user_id"], row["day"], row["kind"], version, row["id"],
                 json.dumps(delta, ensure_ascii=False), " ".join(str(change or "").split())[:300],
                 delta.get("language") or row["language"], self._stamp()))
            conn.commit()
        self._drop_file(row)
        self._start(new_id)
        return {"id": new_id, "state": "making", "replaced": row["id"], "delta": delta}

    def change_delta(self, words: str, row: Dict[str, Any]) -> Dict[str, Any]:
        """The person's change words -> a fixed delta (validated). No words = the next topic."""
        text = " ".join(str(words or "").split())[:300]
        delta: Dict[str, Any] = {"topic": None, "shorter": False, "language": None, "voice": None,
                                 "exclude_product": row.get("product_id") or ""}
        if not text:
            delta["topic"] = "other_product"
            return delta
        found: Dict[str, Any] = {}
        if self.write_text:
            prompt = (
                "A shop owner did not like today's short reel and said what to change. Turn it into JSON with only these "
                'keys: "topic": "other_product"|"other_offer"|null, "shorter": true|false, "language": one of '
                + ", ".join(LANGS) + ' or null, "voice": true|false|null. Reply with JSON only.\n'
                f"Their words: {text}")
            try:
                raw = self.write_text(prompt) or ""
                m = re.search(r"\{.*\}", raw, re.S)
                data = json.loads(m.group(0)) if m else {}
                found = data if isinstance(data, dict) else {}
            except Exception:
                found = {}
        rules = self._change_rules(text)
        for key in ("topic", "shorter", "language", "voice"):
            value = found.get(key, rules.get(key))
            if key == "topic" and value not in ("other_product", "other_offer"):
                value = rules.get("topic")
            if key == "language" and value not in LANGS:
                value = rules.get("language")
            if key in ("shorter",):
                value = bool(value)
            if key == "voice" and value not in (True, False):
                value = rules.get("voice")
            delta[key] = value
        if not any(delta[k] for k in ("topic", "shorter", "language")) and delta["voice"] is None:
            delta["topic"] = "other_product"  # words we could not read: show something else rather than the same
        return delta

    @staticmethod
    def _change_rules(text: str) -> Dict[str, Any]:
        low = text.lower()
        out: Dict[str, Any] = {}
        if re.search(r"another|other item|different|వేరే|ఇంకో|दूसरा|अलग", low):
            out["topic"] = "other_product"
        if re.search(r"offer|ఆఫర్|ऑफ़र|ऑफर", low):
            out["topic"] = "other_offer"
        if re.search(r"short|fewer|less words|తక్కువ|చిన్న|कम|छोटा", low):
            out["shorter"] = True
        lang = ReelMachine._setup_rules(text).get("language")
        if lang:
            out["language"] = lang
        if re.search(r"(without|no) (voice|sound)|మాట లేకుండా|सौंड|आवाज़ के बिना|बिना आवाज़", low):
            out["voice"] = False
        return out

    # ------------------------------------------------------- scheduling --
    def preview(self, scope: str, user: str, lang: str = "te", *, business_id: Optional[str] = None) -> Dict[str, Any]:
        """First open with no schedule: ONE free sample reel made now, shown on the setup card (a reel on screen
        before any question). One a day."""
        lang = lang if lang in LANGS else "en"
        today = self._today()
        with closing(self._connect()) as conn:
            have = conn.execute("SELECT id, state FROM reels WHERE scope = ? AND day = ? AND kind = 'preview'"
                                " ORDER BY version DESC LIMIT 1", (scope, today)).fetchone()
        if have:
            return {"id": have["id"], "state": have["state"]}
        rid = self._insert(scope, user, business_id, today, "preview", lang)
        if rid:
            self._start(rid)
        return {"id": rid, "state": "making"}

    def _insert(self, scope: str, user: str, business_id: Optional[str], day: str, kind: str, lang: str) -> Optional[str]:
        rid = uuid.uuid4().hex
        with closing(self._connect()) as conn:
            n = conn.execute(
                "INSERT OR IGNORE INTO reels (id, scope, business_id, user_id, day, kind, version, state, language,"
                " created_at) VALUES (?,?,?,?,?,?, 1, 'making', ?, ?)",
                (rid, scope, business_id, user, day, kind, lang, self._stamp())).rowcount
            conn.commit()
        return rid if n else None

    def tick(self) -> Dict[str, Any]:
        """Periodic job: claim due reels (made overnight from 00:30 IST), start them in the background, push ready
        reels at the chosen hour (one push a scope a day), close yesterday's unanswered cards, clean files."""
        now = self._ist()
        today = now.date().isoformat()
        out = {"made": 0, "pushed": 0, "skipped": 0, "paused": 0, "cleaned": 0, "retried": 0}
        out["skipped"], out["paused"] = self._close_old_days(today)
        out["cleaned"] = self.cleanup()
        minutes = now.hour * 60 + now.minute
        with closing(self._connect()) as conn:
            schedules = [dict(r) for r in conn.execute("SELECT * FROM reel_schedules WHERE state = 'active'"
                                                        " ORDER BY hour, scope")]
            made_today = conn.execute("SELECT COUNT(*) FROM reels WHERE day = ?", (today,)).fetchone()[0]
        cap = int(self.setting("reel.daily_cap", DAILY_CAP_DEFAULT))
        disk_ok = self._disk_ok()
        for sched in schedules:
            scope = sched["scope"]
            if not self._owner_ok(sched):
                self.set_state(scope, "paused", "owner_changed")
                out["paused"] += 1
                continue
            if minutes >= MAKE_FROM_MIN and disk_ok and made_today < cap:
                for kind in self._due_kinds(sched, now.date()):
                    rid = self._insert(scope, sched["user_id"], sched["business_id"], today, kind, sched["language"])
                    if rid:
                        made_today += 1
                        out["made"] += 1
                        self._start(rid)
            if now.hour >= int(sched["hour"]) and sched["last_push_day"] != today:
                out["pushed"] += self._push_ready(sched, today)
        out["retried"] = self._recover()
        return out

    def _owner_ok(self, sched: Dict[str, Any]) -> bool:
        if not sched.get("business_id"):
            return True
        with closing(self._connect()) as conn:
            if not self._has(conn, "pos_businesses"):
                return False
            row = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (sched["business_id"],)).fetchone()
        return bool(row and row["owner_user_id"] and row["owner_user_id"] == sched["user_id"])

    def _due_kinds(self, sched: Dict[str, Any], today: date) -> List[str]:
        kinds: List[str] = []
        often = sched["often"]
        if often == "daily" or (often == "weekly" and today.weekday() == 0):
            kinds.append("scheduled")
        if sched["triggers"]:
            trig = self._trigger(sched, today)
            if trig:
                kinds.append(trig)
        return kinds

    def _trigger(self, sched: Dict[str, Any], today: date) -> Optional[str]:
        """At most ONE extra reel a day: festival ahead > new item > new offer words > slow week."""
        scope = sched["scope"]
        with closing(self._connect()) as conn:
            if conn.execute("SELECT 1 FROM reels WHERE scope = ? AND day = ? AND kind IN (?,?,?,?)",
                            (scope, today.isoformat(), *TRIGGER_KINDS)).fetchone():
                return None
            recent = [dict(r) for r in conn.execute(
                "SELECT kind, topic_key, product_id, offer_text, day FROM reels WHERE scope = ? AND day >= ?",
                (scope, (today - timedelta(days=60)).isoformat()))]
        try:
            facts = self.facts(scope)
        except ReelError:
            return None
        skip = set(json.loads(sched["skip_festivals"] or "[]")) if isinstance(sched.get("skip_festivals"), str) \
            else set(sched.get("skip_festivals") or [])
        fest = festival_ahead(today)
        if (fest and sched["festivals"] and facts["festivals_ok"] and fest["key"] not in skip
                and not any(r["topic_key"] == fest["key"] for r in recent)):
            return "festival"
        new_items = [p for p in facts["products"] if p["photo"] and p["created_at"][:10] >= (today - timedelta(days=1)).isoformat()
                     and not any(r["kind"] == "new_stock" and r["product_id"] == p["id"] for r in recent)]
        if new_items and not facts["regulated"]:
            return "new_stock"
        if facts["offer"] and not any(r["offer_text"] == facts["offer"] for r in recent) and not facts["regulated"]:
            return "offer"
        if facts["kind"] == "biz" and self._slow_week(facts["business_id"], today) and \
                not any(r["kind"] == "slow" and r["day"] >= (today - timedelta(days=7)).isoformat() for r in recent):
            return "slow"
        return None

    def _slow_week(self, business_id: str, today: date) -> bool:
        """This 7 days under 80% of the 7 before. Only picks WHICH item the reel shows: sales never reach the model."""
        lo_this, lo_last = (today - timedelta(days=6)).isoformat(), (today - timedelta(days=13)).isoformat()
        with closing(self._connect()) as conn:
            if not self._has(conn, "pos_invoices"):
                return False
            rows = conn.execute("SELECT local_date, COUNT(*) AS n FROM pos_invoices WHERE business_id = ? AND"
                                " local_date >= ? AND doc_kind = 'invoice' AND status != 'cancelled' GROUP BY local_date",
                                (business_id, lo_last)).fetchall()
        this = sum(int(r["n"]) for r in rows if r["local_date"] >= lo_this)
        last = sum(int(r["n"]) for r in rows if r["local_date"] < lo_this)
        return last >= 10 and this < 0.8 * last

    def _push_ready(self, sched: Dict[str, Any], today: str) -> int:
        with closing(self._connect()) as conn:
            ready = [dict(r) for r in conn.execute(
                "SELECT id, kind FROM reels WHERE scope = ? AND day = ? AND state = 'ready' AND kind != 'preview'",
                (sched["scope"], today))]
            if not ready:
                return 0
            conn.execute("UPDATE reel_schedules SET last_push_day = ? WHERE scope = ?", (today, sched["scope"]))
            conn.commit()
        lang = sched["language"]
        extra = any(r["kind"] in TRIGGER_KINDS for r in ready)
        title = {"te": "ఈరోజు రీల్ రెడీ", "hi": "आज की reel तैयार"}.get(lang, "Today's reel is ready")
        body = {"te": "చూసి అవును / కాదు / ఆపు చెప్పండి." + (" పండగ / ఆఫర్ రీల్ కూడా ఉంది." if extra else ""),
                "hi": "देखकर हाँ / नहीं / रुको कहिए." + (" एक और reel भी है." if extra else "")}.get(
            lang, "Watch it and say Yes / No / Stop." + (" One more reel is waiting too." if extra else ""))
        route = f"/pos/{sched['business_id']}/reels" if sched.get("business_id") else "/me/reels"
        if self.notify is None:
            return 0
        try:
            return 1 if self.notify(sched["user_id"], title=title, body=body, route=route,
                                    event_key=f"reel_ready:{sched['scope']}:{today}") else 0
        except Exception:
            return 0

    def _close_old_days(self, today: str) -> Tuple[int, int]:
        """A card nobody answered by the day's end is skipped (never charged, never pushed again); three unanswered days
        in a row pause the schedule with one push."""
        skipped = paused = 0
        with closing(self._connect()) as conn:
            old = [dict(r) for r in conn.execute("SELECT * FROM reels WHERE day < ? AND state IN ('ready', 'failed')",
                                                 (today,))]
            scopes = set()
            for row in old:
                conn.execute("UPDATE reels SET state = 'skipped' WHERE id = ?", (row["id"],))
                skipped += 1
                if row["kind"] == "scheduled" and row["state"] == "ready":
                    scopes.add(row["scope"])
            for scope in scopes:
                conn.execute("UPDATE reel_schedules SET unanswered = unanswered + 1 WHERE scope = ?", (scope,))
            tired = [dict(r) for r in conn.execute("SELECT * FROM reel_schedules WHERE state = 'active' AND unanswered >= ?",
                                                   (UNANSWERED_PAUSE,))]
            for sched in tired:
                conn.execute("UPDATE reel_schedules SET state = 'paused', paused_reason = 'unanswered' WHERE scope = ?",
                             (sched["scope"],))
                paused += 1
            conn.commit()
        for sched in tired:
            if self.notify is not None:
                lang = sched["language"]
                try:
                    self.notify(sched["user_id"],
                                title={"te": "రీల్స్ ఆపాను", "hi": "reels रोकी"}.get(lang, "Reels paused"),
                                body={"te": "మూడు రోజులుగా రీల్స్ చూడలేదు, ఆపాను. మళ్ళీ కావాలంటే మొదలు నొక్కండి.",
                                      "hi": "तीन दिन से reels नहीं देखीं, रोक दीं. फिर चाहिए तो शुरू दबाइए."}.get(
                                    lang, "You have not looked at reels for three days, so I paused them. Tap Start "
                                          "to get them again."),
                                route=f"/pos/{sched['business_id']}/reels" if sched.get("business_id") else "/me/reels",
                                event_key=f"reel_paused:{sched['scope']}:{today}")
                except Exception:
                    pass
        return skipped, paused

    def _recover(self) -> int:
        """A reel whose maker died (restart, crash): its lease ran out -> one more try; failed ones get one automatic
        retry after 30 minutes."""
        now = time.time()
        count = 0
        with closing(self._connect()) as conn:
            stuck = [dict(r) for r in conn.execute(
                "SELECT id, tries FROM reels WHERE state = 'making' AND lease_until > 0 AND lease_until < ?", (now,))]
            for row in stuck:
                if int(row["tries"]) >= 2:
                    conn.execute("UPDATE reels SET state = 'failed', fail_reason = 'stuck', lease_until = 0,"
                                 " retry_at = 0 WHERE id = ?", (row["id"],))
                else:
                    conn.execute("UPDATE reels SET lease_until = 0 WHERE id = ?", (row["id"],))
            due = [dict(r) for r in conn.execute(
                "SELECT id FROM reels WHERE state = 'failed' AND retry_at > 0 AND retry_at < ? AND tries < 2", (now,))]
            for row in due:
                conn.execute("UPDATE reels SET state = 'making', retry_at = 0, lease_until = 0 WHERE id = ?", (row["id"],))
            waiting = [r["id"] for r in conn.execute("SELECT id FROM reels WHERE state = 'making' AND lease_until = 0")]
            conn.commit()
        for rid in waiting:
            self._start(rid)
            count += 1
        return count

    # ------------------------------------------------------------- make --
    def _start(self, reel_id: str) -> None:
        if not self.background:
            self.make(reel_id)
            return

        def run() -> None:
            with self._slots:
                try:
                    self.make(reel_id)
                except Exception:
                    pass

        threading.Thread(target=run, name=f"reel-{reel_id[:8]}", daemon=True).start()

    def _claim(self, reel_id: str) -> Optional[Dict[str, Any]]:
        now = time.time()
        with closing(self._connect()) as conn:
            n = conn.execute("UPDATE reels SET lease_until = ?, tries = tries + 1 WHERE id = ? AND state = 'making' AND"
                             " (lease_until = 0 OR lease_until < ?)", (now + LEASE_SECONDS, reel_id, now)).rowcount
            conn.commit()
            if not n:
                return None
            return dict(conn.execute("SELECT * FROM reels WHERE id = ?", (reel_id,)).fetchone())

    def make(self, reel_id: str) -> Dict[str, Any]:
        """Make one reel (claimed with a lease so two makers never make the same row)."""
        row = self._claim(reel_id)
        if row is None:
            return {"ok": False, "reason": "claimed"}
        try:
            plan = self.plan(row)
        except ReelError as error:
            return self._fail(row, error.code)
        except Exception:
            return self._fail(row, "plan_error")
        os.makedirs(self.files_dir, exist_ok=True)
        stem = hashlib.sha256(f"reel:{row['id']}:{time.time_ns()}".encode()).hexdigest()[:32]
        work = os.path.join(self.files_dir, stem + ".work")
        os.makedirs(work, exist_ok=True)
        audio = None
        try:
            spoken = " ".join(s["say"] for s in plan["scenes"] if s.get("say"))[:MAX_VOICE_CHARS]
            if plan["voice"] and spoken and self.voice is not None:
                try:
                    data = self.voice(spoken, plan["language"])
                except Exception:
                    data = None
                if data:
                    audio = os.path.join(work, "voice.mp3")
                    with open(audio, "wb") as handle:
                        handle.write(data)
            scenes = []
            for i, scene in enumerate(plan["scenes"]):
                photo_path = ""
                if scene.get("photo"):
                    photo_path = os.path.join(work, f"p{i}.jpg")
                    with open(photo_path, "wb") as handle:
                        handle.write(scene["photo"])
                scenes.append({k: v for k, v in scene.items() if k != "photo"} | {"photo_path": photo_path})
            spec = {"scenes": scenes, "out": os.path.join(self.files_dir, stem + ".mp4"),
                    "poster": os.path.join(self.files_dir, stem + ".jpg"), "shop": plan["shop"], "link": plan["link"],
                    "end_line": plan["cta"], "end_details": plan["details"], "audio": audio}
            result = self.render(spec)
        finally:
            shutil.rmtree(work, ignore_errors=True)
        if not result.get("ok"):
            return self._fail(row, str(result.get("reason") or "render"))
        script = {"topic": plan["topic"], "caption": plan["caption"], "scenes": [
            {k: s.get(k) for k in ("kind", "text", "say", "price", "tag")} for s in plan["scenes"]]}
        with closing(self._connect()) as conn:
            current = dict(conn.execute("SELECT * FROM reels WHERE id = ?", (row["id"],)).fetchone())
            if current["state"] != "making":  # skipped / replaced while it was being made
                self._remove_files(stem + ".mp4", stem + ".jpg")
                return {"ok": False, "reason": "gone"}
            conn.execute(
                "UPDATE reels SET state = 'ready', file = ?, poster = ?, seconds = ?, voice = ?, script = ?,"
                " topic_kind = ?, topic_key = ?, product_id = ?, price_paise = ?, offer_text = ?, language = ?,"
                " ready_at = ?, lease_until = 0, fail_reason = '' WHERE id = ?",
                (stem + ".mp4", stem + ".jpg", float(result.get("seconds") or 0), int(bool(result.get("voice"))),
                 json.dumps(script, ensure_ascii=False), plan["topic_kind"], plan["topic_key"], plan["product_id"],
                 plan["price_paise"], plan["offer_text"], plan["language"], self._stamp(), row["id"]))
            conn.commit()
        return {"ok": True, "id": row["id"], "seconds": result.get("seconds")}

    def _fail(self, row: Dict[str, Any], reason: str) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            retry = time.time() + RETRY_AFTER_SECONDS if int(row.get("tries") or 0) < 2 else 0
            conn.execute("UPDATE reels SET state = 'failed', fail_reason = ?, lease_until = 0, retry_at = ? WHERE id = ?"
                         " AND state = 'making'", (reason[:40], retry, row["id"]))
            conn.commit()
        return {"ok": False, "reason": reason}

    # ------------------------------------------------------------- plan --
    def plan(self, row: Dict[str, Any]) -> Dict[str, Any]:
        """What the reel shows and says. Prices / offers / links from the records; the model only writes words, and
        every word goes through ``clean_line``."""
        facts = self.facts(row["scope"])
        delta = json.loads(row.get("delta") or "{}") if isinstance(row.get("delta"), str) else (row.get("delta") or {})
        lang = delta.get("language") or row["language"] or "te"
        lang = lang if lang in LANGS else "en"
        fixed = lang if lang in FIXED_LANGS else "en"
        with closing(self._connect()) as conn:
            sched = self._schedule(conn, row["scope"]) or {}
            used = [dict(r) for r in conn.execute(
                "SELECT product_id, topic_key FROM reels WHERE scope = ? AND day >= ? AND state != 'replaced'",
                (row["scope"], (date.fromisoformat(row["day"]) - timedelta(days=7)).isoformat()))]
        voice_on = bool(sched.get("voice", 1)) if delta.get("voice") is None else bool(delta["voice"])
        topic_kind, product, fest = self._choose(row, facts, delta, used)
        name = facts["name"] or {"te": "మా షాప్", "hi": "हमारी दुकान"}.get(fixed, "Our shop")
        flow = facts["flows"][0] if facts["flows"] else "1"
        angle = ANGLES.get("me" if facts["kind"] == "me" else flow, ANGLES["1"])
        cta = _pick(angle["cta"], fixed)
        item = ""
        if product:
            item = product["name_te"] if fixed == "te" and product["name_te"] else product["name"]
        festival = _pick(fest, fixed) if fest else ""
        topic = item or festival or (facts["offer"][:60] if topic_kind == "offer" else _pick(angle["topic"], fixed))
        words = self._words(facts, lang, topic_kind, topic, item, festival, name, cta, delta)
        photo = self._photo_for(facts, product)
        scenes: List[Dict[str, Any]] = []
        hook_key = {"festival": "hook_festival", "offer": "hook_offer", "new_stock": "hook_new"}.get(
            topic_kind, "hook_product" if product else "hook_angle")
        hook_text = words.get("hook") or _pick(FIXED[hook_key], fixed).format(name=name, item=item, festival=festival,
                                                                               topic=topic)
        hook_say = words.get("say_hook") or _pick(
            FIXED["say_festival" if fest else ("say_hook_product" if product else "say_angle")], fixed).format(
            name=name, festival=festival, topic=topic, item=item)
        scenes.append({"kind": "hook", "text": hook_text, "say": hook_say, "photo": photo,
                       "tag": _pick(TAGS["festival"], fixed) if fest else ""})
        price, price_paise = "", 0
        if product:
            if not facts["regulated"]:
                price = price_label(product["price_paise"], product["unit"], product["includes_tax"])
                price_paise = product["price_paise"]
            scenes.append({"kind": "product", "text": item, "say": words.get("say_product") or _pick(
                FIXED["say_product"] if price else FIXED["say_angle"], fixed).format(item=item, name=name, topic=item),
                "photo": self._product_photo(facts, product) or photo, "price": price,
                "tag": _pick(TAGS["new"], fixed) if topic_kind == "new_stock" else ""})
        offer_text = ""
        if facts["offer"] and not facts["regulated"] and (topic_kind == "offer" or (not delta.get("shorter") and product)):
            offer_text = facts["offer"]
            scenes.append({"kind": "offer", "text": offer_text, "say": offer_text[:160],
                           "tag": _pick(TAGS["offer"], fixed)})
        if not delta.get("shorter"):
            # "how to order" steps only when the shop link is ON (they say "open the link"); a person = their own lines
            if facts["kind"] == "me":
                steps = facts["lines"][:3]
            elif facts["link"]:
                steps = words.get("steps") or STEPS.get(fixed, STEPS["en"])
            else:
                steps = []
            if steps:
                scenes.append({"kind": "steps", "text": topic if facts["kind"] == "me" else "",
                               "steps": [clean_line(s, max_words=6) or s[:40] for s in steps[:3]],
                               "say": words.get("say_steps") or _pick(FIXED["say_steps"], fixed)})
        end_line = cta if facts["link"] or facts["kind"] == "me" else _pick(NO_LINK_END, fixed).format(name=name)
        scenes.append({"kind": "end", "text": name, "say": words.get("say_end") or _pick(FIXED["say_end"], fixed).format(
            cta=cta)})
        if delta.get("shorter"):
            scenes = [s for s in scenes if s["kind"] in ("hook", "product", "end")]
            for s in scenes:
                s["say"] = " ".join(str(s["say"]).split()[:8])
        self._cap_words(scenes)
        details = " · ".join(x for x in (facts["area"], facts["hours"]) if x)
        caption = " ".join(x for x in (name, facts["link"] or "ASKODOX") if x)
        return {"scenes": scenes, "language": lang, "voice": voice_on, "shop": name if facts["kind"] == "biz" else name,
                "link": facts["link"], "cta": end_line, "details": details[:90], "topic": topic,
                "topic_kind": topic_kind, "topic_key": fest["key"] if fest else (product["id"] if product else topic_kind),
                "product_id": product["id"] if product else "", "price_paise": price_paise, "offer_text": offer_text,
                "caption": caption}

    @staticmethod
    def _cap_words(scenes: List[Dict[str, Any]]) -> None:
        total = 0
        for s in scenes:
            if s["kind"] == "offer":  # the owner's own words, kept whole
                total += len(str(s["say"]).split())
                continue
            words = str(s.get("say") or "").split()[:MAX_SAY_WORDS]
            room = max(0, MAX_TOTAL_WORDS - total)
            words = words[:room]
            s["say"] = " ".join(words)
            total += len(words)

    def _choose(self, row: Dict[str, Any], facts: Dict[str, Any], delta: Dict[str, Any],
                used: List[Dict[str, Any]]) -> Tuple[str, Optional[Dict[str, Any]], Optional[Dict[str, Any]]]:
        """(topic kind, product, festival) for this reel. Rotation: never the same product two days running."""
        today = date.fromisoformat(row["day"])
        products = list(facts["products"])
        if delta.get("exclude_product"):
            products = [p for p in products if p["id"] != delta["exclude_product"]] or products
        recent_ids = {u["product_id"] for u in used if u.get("product_id")}
        fresh = [p for p in products if p["id"] not in recent_ids] or products
        kind = row["kind"]
        if delta.get("topic") == "other_offer" and facts["offer"] and not facts["regulated"]:
            return "offer", (fresh[0] if fresh else None), None
        if kind == "festival":
            fest = festival_ahead(today)
            return "festival", (fresh[0] if fresh and not facts["regulated"] else None), fest
        if kind == "new_stock":
            new = [p for p in products if p["photo"] and p["created_at"][:10] >= (today - timedelta(days=1)).isoformat()]
            return "new_stock", (new[0] if new else (fresh[0] if fresh else None)), None
        if kind == "offer":
            return "offer", (fresh[0] if fresh else None), None
        if kind == "slow":  # a quiet week: the best seller that has a photo, nothing about sales is said
            best = sorted([p for p in products if p["photo"]], key=lambda p: -p["sold"]) or fresh
            return "product", (best[0] if best else None), None
        if facts["kind"] == "me" or facts["regulated"]:
            return "angle", None, None
        if fresh:
            pick_from = [p for p in fresh if p["photo"]] or fresh
            index = int(hashlib.sha256(f"{row['scope']}:{row['day']}:{row['version']}".encode()).hexdigest(), 16)
            return "product", pick_from[index % min(3, len(pick_from))], None
        return "angle", None, None

    def _words(self, facts: Dict[str, Any], lang: str, topic_kind: str, topic: str, item: str, festival: str,
               name: str, cta: str, delta: Dict[str, Any]) -> Dict[str, Any]:
        """ONE model call for the words. Facts in, words out; numbers, links and claims are removed after."""
        if self.write_text is None:
            return {}
        safe = facts["regulated"]
        lines = [f"Business name: {name}" if facts["kind"] == "biz" else f"Person's name: {name}",
                 f"Reel topic: {topic}"]
        if item:
            lines.append(f"Item shown: {item} (its price is drawn on screen by the app -- never say a price)")
        if festival:
            lines.append(f"Festival: {festival} (a warm, neutral greeting -- no religious claims)")
        if facts["kind"] == "me":
            lines += [f"What the person confirmed about their work: {x}" for x in facts["lines"][:3]]
        lines.append(f"Call to action already shown at the end: {cta}")
        rules = (
            f"Write the words of a 25-35 second vertical reel in {LANG_NAMES.get(lang, 'English')} (native script), "
            "for local customers who scroll fast. JSON only: {\"hook\": at most 6 words naming the customer's benefit, "
            "\"say_hook\", \"say_product\", \"say_steps\", \"say_end\": one spoken sentence each, at most 12 words, "
            "warm and natural, \"steps\": [three very short lines]}. RULES: never write ANY number, price, amount, "
            "percent, count, phone number or link; never claim best / cheapest / free / guaranteed / original / pure / "
            "discount / offer; no urgency (hurry, last chance, only today); never mention stock left; no emoji, no "
            "hashtags; only use the facts given.")
        if safe:
            rules += (" This is a health / money / legal / property kind of business: say only what they do, their "
                      "timings and how to ask or book -- never results, cures, returns or approvals.")
        if delta.get("shorter"):
            rules += " Keep every line very short."
        try:
            raw = self.write_text(rules + "\nFacts:\n" + "\n".join(lines)) or ""
            found = re.search(r"\{.*\}", raw, re.S)
            data = json.loads(found.group(0)) if found else {}
        except Exception:
            return {}
        if not isinstance(data, dict):
            return {}
        allowed = facts["offer"]
        out: Dict[str, Any] = {}
        hook = clean_line(data.get("hook", ""), allowed=allowed, max_words=6)
        if hook:
            out["hook"] = hook
        for key in ("say_hook", "say_product", "say_steps", "say_end"):
            line = clean_line(data.get(key, ""), allowed=allowed)
            if line:
                out[key] = line
        steps = [clean_line(x, allowed=allowed, max_words=6) for x in (data.get("steps") or [])[:3]
                 if isinstance(x, str)]
        steps = [s for s in steps if s]
        if len(steps) == 3:
            out["steps"] = steps
        return out

    def _photo_for(self, facts: Dict[str, Any], product: Optional[Dict[str, Any]]) -> Optional[bytes]:
        if product is not None:
            data = self._product_photo(facts, product)
            if data:
                return data
        if facts["photos"]:
            with closing(self._connect()) as conn:
                row = conn.execute("SELECT image FROM reel_photos WHERE id = ?", (facts["photos"][0],)).fetchone()
            if row:
                return bytes(row["image"])
        for p in facts["products"]:
            if p["photo"]:
                data = self._product_photo(facts, p)
                if data:
                    return data
        return None

    def _product_photo(self, facts: Dict[str, Any], product: Dict[str, Any]) -> Optional[bytes]:
        if not product.get("photo") or facts["kind"] != "biz":
            return None
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT image FROM pos_product_photos WHERE business_id = ? AND product_id = ?",
                               (facts["business_id"], product["id"])).fetchone()
        return bytes(row["image"]) if row else None

    # ------------------------------------------------------------ files --
    def _path(self, name: str) -> str:
        return os.path.join(self.files_dir, os.path.basename(name))

    def file_of(self, scope: str, reel_id: str, which: str = "video") -> str:
        with closing(self._connect()) as conn:
            row = self._row(conn, scope, reel_id)
        name = row["file"] if which == "video" else row["poster"]
        if not name or not re.fullmatch(r"[0-9a-f]{32}\.(mp4|jpg)", name):
            raise ReelError(404, "no_file", "The reel file is not ready.")
        path = self._path(name)
        if not os.path.exists(path):
            raise ReelError(410, "file_gone", "This reel's file was removed after its days.")
        return path

    def _remove_files(self, *names: str) -> None:
        for name in names:
            if name:
                try:
                    os.remove(self._path(name))
                except OSError:
                    pass

    def _drop_file(self, row: Dict[str, Any]) -> None:
        self._remove_files(row.get("file") or "", row.get("poster") or "")
        with closing(self._connect()) as conn:
            conn.execute("UPDATE reels SET file = '', poster = '' WHERE id = ?", (row["id"],))
            conn.commit()

    def _disk_ok(self) -> bool:
        try:
            os.makedirs(self.files_dir, exist_ok=True)
            return shutil.disk_usage(self.files_dir).free >= MIN_FREE_DISK
        except OSError:
            return False

    def cleanup(self) -> int:
        """Replaced / skipped files after 3 days, every file after REEL_KEEP_DAYS, history beyond 60 rows, leftovers of
        a crashed maker, files whose row is gone."""
        removed = 0
        today = self._ist().date()
        with closing(self._connect()) as conn:
            rows = [dict(r) for r in conn.execute("SELECT id, scope, day, state, file, poster FROM reels WHERE file != ''")]
            for r in rows:
                age = (today - date.fromisoformat(r["day"])).days
                if (r["state"] in ("replaced", "skipped", "failed") and age >= SKIPPED_KEEP_DAYS) or age >= REEL_KEEP_DAYS:
                    self._remove_files(r["file"], r["poster"])
                    conn.execute("UPDATE reels SET file = '', poster = '' WHERE id = ?", (r["id"],))
                    removed += 1
            for (scope,) in conn.execute("SELECT DISTINCT scope FROM reels").fetchall():
                extra = conn.execute("SELECT id, file, poster FROM reels WHERE scope = ? ORDER BY created_at DESC"
                                     " LIMIT -1 OFFSET ?", (scope, MAX_HISTORY + 20)).fetchall()
                for r in extra:
                    self._remove_files(r["file"], r["poster"])
                    conn.execute("DELETE FROM reels WHERE id = ?", (r["id"],))
            known = {n for r in conn.execute("SELECT file, poster FROM reels") for n in (r["file"], r["poster"]) if n}
            conn.commit()
        try:
            now = time.time()
            for name in os.listdir(self.files_dir):
                path = os.path.join(self.files_dir, name)
                old = now - os.path.getmtime(path) > 3600
                if name.endswith(".work") and old:
                    shutil.rmtree(path, ignore_errors=True)
                elif (name.endswith(".part.mp4") and old) or (re.fullmatch(r"[0-9a-f]{32}\.(mp4|jpg)", name)
                                                             and name not in known and old):
                    os.remove(path)
                    removed += 1
        except OSError:
            pass
        return removed

    # --------------------------------------------------------- forgetting --
    def delete_scope(self, scope: str) -> int:
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT file, poster FROM reels WHERE scope = ?", (scope,)).fetchall()
            for r in rows:
                self._remove_files(r["file"], r["poster"])
            n = conn.execute("DELETE FROM reels WHERE scope = ?", (scope,)).rowcount
            for table in ("reel_schedules", "reel_photos", "reel_seen"):
                conn.execute(f"DELETE FROM {table} WHERE scope = ?", (scope,))
            conn.commit()
        return n

    def delete_one(self, scope: str, reel_id: str) -> bool:
        with closing(self._connect()) as conn:
            row = self._row(conn, scope, reel_id)
            self._remove_files(row["file"], row["poster"])
            conn.execute("DELETE FROM reels WHERE id = ?", (reel_id,))
            conn.commit()
        return True

    def delete_user(self, user: str, owned_business_ids: Iterable[str] = ()) -> int:
        """Account deletion: the person's own reels and those of the shops they owned (read BEFORE the shop rows lose
        their owner)."""
        scopes = {self.scope_me(user)} | {self.scope_biz(b) for b in owned_business_ids}
        with closing(self._connect()) as conn:
            scopes |= {r[0] for r in conn.execute("SELECT scope FROM reel_schedules WHERE user_id = ?", (user,))}
            scopes |= {r[0] for r in conn.execute("SELECT DISTINCT scope FROM reels WHERE user_id = ?", (user,))}
        return sum(self.delete_scope(s) for s in scopes)


# ------------------------------------------------------------- helpers --
def shrink_photo(data: bytes, side: int = 1080) -> bytes:
    try:
        import io

        from PIL import Image, ImageOps

        img = ImageOps.exif_transpose(Image.open(io.BytesIO(data))).convert("RGB")
        img.thumbnail((side, side))
        out = io.BytesIO()
        img.save(out, "JPEG", quality=82)
        return out.getvalue()
    except Exception:
        return data


def render_in_child(spec: Dict[str, Any]) -> Dict[str, Any]:
    """Render in a separate low-priority Python process (``reel_animator`` main): drawing frames never holds the
    server's own process."""
    folder = os.path.dirname(spec["out"])
    path = os.path.join(folder, os.path.basename(spec["out"]) + ".spec.json")
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(spec, handle, ensure_ascii=False)
    backend = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    try:
        result = subprocess.run([sys.executable, "-m", "app.services.reel_animator", path], cwd=backend,
                                capture_output=True, text=True, timeout=600)
        lines = [x for x in (result.stdout or "").splitlines() if x.strip().startswith("{")]
        return json.loads(lines[-1]) if lines else {"ok": False, "reason": "child_error"}
    except subprocess.TimeoutExpired:
        return {"ok": False, "reason": "timeout"}
    except Exception:
        return {"ok": False, "reason": "child_error"}
    finally:
        try:
            os.remove(path)
        except OSError:
            pass
