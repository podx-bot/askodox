"""Sign-up interview (owner 2026-12-06, design canvas MC1YHDS7tk8E5CFjG8H333).

After the person gives their name, ASKODOX talks with them in the chat like a short interview: what they do, their
shops, staff, delivery, dues, their day, vehicle and family. From the answers it fills a DRAFT of both sides of the app
(Me + My Business), shows what it built, and saves everything only after ONE yes. Then it names the features that fit
what the person said (payment voice, cameras, items from a video ...), each with a one-line "why for you".

Rules:
* the questions are NOT a script: each turn the model sees what is known and asks the ONE thing still unclear; what a
  business page needs (``ASK_ITEMS``: board name, town, location pin / address, hours, staff, delivery, credit,
  payment, bank, photos / video, CCTV / spare phone ...) is checked in CODE and the talk does not end before it is
  asked (or skipped). Business details live in the business, never under Me. A break ("later") resumes, never restarts. With no
  model, a plain question list is used (``FALLBACK``) and businesses are guessed from the words (``shop_autosetup``);
* nothing is created before ``confirm`` (shops, closing times, "about me" facts). A business that already exists on the
  account is never made twice;
* never asked, never kept: health, caste, religion, politics, salary / debts, ID / card / account numbers, OTPs
  (prompt + ``memory_facts._blocked`` in code);
* free for the person (ASKODOX pays the few small model calls), at most ``MAX_TURNS`` answers a session;
* the feature list is DATA (``FEATURES``): each row says when it fits (``when``) and where it opens. A new feature = one
  row, never per-category code.
"""
from __future__ import annotations

import json
import re
import sqlite3
import time
from contextlib import closing
from typing import Any, Callable, Dict, List, Optional

from app.services import business_kit, memory_facts, shop_autosetup
from app.services.paymail import bank_mail_on
from app.services.pii_mask import mask_sensitive

MAX_TURNS = 30  # owner 2026-12-07: 14 ended the talk before the shop name / location / photos were asked
MAX_BUSINESSES = 4
MAX_FACTS = 12
LANGS = ("te", "en", "hi")
TIME = re.compile(r"^([01]?\d|2[0-3]):([0-5]\d)$")

# Owner 2026-12-09: first we tell who we are -- what ASKODOX is, what works today, what is coming and how the
# person's own words build it -- then the interview (Early Access).
GREETING = {
    "te": "నమస్తే {name} గారు! నేను ASKODOX -- మీ ఫోన్‌లో మీ పని చేసే AI సహాయకుడు. మీరు మాట్లాడితే చాలు: చదవడం, "
          "నింపడం, లెక్కలు, గుర్తుచేయడం నేనే చేస్తాను; మీరు అవును / సరిచెయ్యి / కాదు అంటే చాలు. ఈ రోజు సిద్ధంగా ఉన్నది: "
          "పేమెంట్ వాయిస్ -- డబ్బు పడగానే ఎవరు, ఎంత అని చెబుతుంది, హిస్టరీ ఉంచుతుంది. బిల్లులు, బాకీ, స్టాక్, "
          "స్టాఫ్, ఆర్డర్లు లాంటి మిగతా పేజీలు ఇప్పుడు తయారవుతున్నాయి (🚧) -- మీరు చెప్పే మాటలతోనే వాటిని మీకు "
          "తగ్గట్టు కడుతున్నాం. చాట్ ఇప్పుడు ఉచితం; పూర్తి రిలీజ్ తర్వాత లోతైన జవాబులకు రీఛార్జ్ ఉంటుంది. "
          "ఇప్పుడు మీ గురించి, మీ రోజువారీ పని గురించి కొన్ని నిమిషాలు మాట్లాడుకుందాం. మాటతో చెప్పొచ్చు, "
          "టైప్ చేయొచ్చు. ఏదైనా చెప్పకూడదనిపిస్తే 'వద్దు' అనండి.",
    "en": "Namaste {name}! I am ASKODOX -- an AI helper on your phone that does your work. Just talk: reading, filling, "
          "sums and reminders are my job; you only say yes / change / no. Ready today: payment voice -- the moment money "
          "lands it says who paid and how much, and keeps the history. The other pages (bills, dues, stock, staff, "
          "orders ...) are being built now (🚧), from what people like you tell us. Chat is free now; after the full "
          "release, deeper answers will need a recharge. Let us talk for a few minutes about you and your daily "
          "work. Speak or type. If you do not want to answer something, just say 'skip'.",
    "hi": "नमस्ते {name} जी! मैं ASKODOX हूँ -- आपके फ़ोन में आपका काम करने वाला AI सहायक। बस बोलिए: पढ़ना, भरना, "
          "हिसाब, याद दिलाना मेरा काम; आप बस हाँ / बदलें / नहीं कहिए। आज तैयार है: पेमेंट वॉइस -- पैसा आते ही बताती है "
          "किसने कितना दिया, और हिस्ट्री रखती है। बाकी पेज (बिल, उधार, स्टॉक, स्टाफ, ऑर्डर ...) अभी बन रहे हैं (🚧), "
          "आप जैसे लोगों की बातों से। चैट अभी मुफ़्त है; पूरी रिलीज़ के बाद ज़्यादा गहराई वाले जवाबों के लिए रिचार्ज करना होगा। अब कुछ "
          "मिनट आपके और आपके रोज़ के काम के बारे में बात करते हैं। बोलकर या लिखकर बताइए। कुछ न बताना हो तो 'छोड़ो' कहिए।",
}
FIRST = {
    "te": "మీరు ఏం చేస్తుంటారు? ఉద్యోగమా, వ్యాపారమా, చదువా, పని వెతుకుతున్నారా?",
    "en": "What do you do? A job, a business, studies, or looking for work?",
    "hi": "आप क्या करते हैं? नौकरी, व्यापार, पढ़ाई, या काम ढूँढ रहे हैं?",
}
# Used only when no model answers: one plain question per topic, in this order.
FALLBACK = [
    ("work", FIRST),
    ("place", {"te": "మీరు ఏ ఊళ్లో ఉంటారు? వ్యాపారం ఉంటే ఏ ఊళ్లో, ఏ రాష్ట్రంలో?",
               "en": "Which town do you live in? If you have a business, which town and State is it in?",
               "hi": "आप किस शहर में रहते हैं? व्यापार है तो किस शहर और राज्य में?"}),
    ("team", {"te": "మీ పనిలో ఎవరైనా సహాయం చేస్తారా? ఎంత మంది? ఇంటికి డెలివరీ చేస్తారా? బాకీ ఇస్తారా?",
              "en": "Does anyone help you at work? How many? Do you deliver to homes? Do you give credit?",
              "hi": "काम में कोई मदद करता है? कितने लोग? घर पर डिलीवरी करते हैं? उधार देते हैं?"}),
    ("routine", {"te": "మీ రోజు ఎలా ఉంటుంది? ఎప్పుడు లేస్తారు, ఎప్పుడు మొదలుపెడతారు, ఎప్పుడు మూసేస్తారు?",
                 "en": "How does your day go? When do you wake up, start work and close?",
                 "hi": "आपका दिन कैसा होता है? कब उठते हैं, काम कब शुरू और कब बंद करते हैं?"}),
    ("me", {"te": "బైక్ / కారు ఉందా? ఇంట్లో ఎవరెవరు ఉంటారు?",
            "en": "Do you have a bike or car? Who lives with you at home?",
            "hi": "बाइक या कार है? घर में कौन-कौन रहता है?"}),
]
# What a business page needs before the talk may end (owner 2026-12-07: "షాప్ పేరు, లొకేషన్, ఫొటోలు అడగలేదు").
# Checked in CODE (``missing``), asked in this order; the person may skip any ("వద్దు" / "తర్వాత" -> ``skipped``).
ASK_ITEMS = ("name", "town", "location", "hours", "staff", "delivery", "dues", "pay", "bank", "media", "equipment")
ITEM_QUESTIONS = {
    "name": {"te": "మీ షాప్ బోర్డు మీద ఏ పేరు ఉంది? (పేరు లేకపోతే 'పేరు లేదు' అనండి)",
             "en": "What name is on your shop's board? (Say 'no name' if there is none.)",
             "hi": "आपकी दुकान के बोर्ड पर क्या नाम है? (नाम नहीं है तो 'नाम नहीं' कहिए)"},
    "town": {"te": "{shop} ఏ ఊళ్లో ఉంది?", "en": "Which town is {shop} in?", "hi": "{shop} किस शहर में है?"},
    "location": {"te": "{shop} ఎక్కడ ఉందో చెప్పండి: మీరు ఇప్పుడు షాప్ దగ్గరే ఉంటే కింద 📍 బటన్ నొక్కండి, లేకపోతే వీధి / "
                       "దగ్గరి గుర్తు చెప్పండి.",
                 "en": "Where exactly is {shop}? If you are at the shop now, tap the 📍 button below; otherwise say the "
                       "street or a landmark near it.",
                 "hi": "{shop} ठीक कहाँ है? अभी दुकान पर हैं तो नीचे 📍 बटन दबाइए, नहीं तो गली या पास की कोई जानी-मानी जगह बताइए।"},
    "hours": {"te": "{shop} రోజూ ఎన్ని గంటలకు తెరుస్తారు, ఎన్ని గంటలకు మూసేస్తారు?",
              "en": "What time does {shop} open and close each day?",
              "hi": "{shop} रोज़ कितने बजे खुलती और बंद होती है?"},
    "staff": {"te": "{shop} లో మీతో కలిపి కాకుండా ఎంత మంది పనిచేస్తారు? (డెలివరీ బాయ్స్ కూడా చెప్పండి)",
              "en": "How many people work at {shop} besides you? (Count delivery boys too.)",
              "hi": "{shop} में आपके अलावा कितने लोग काम करते हैं? (डिलीवरी वाले भी गिनिए)"},
    "delivery": {"te": "{shop} నుంచి ఇంటికి డెలివరీ చేస్తారా?", "en": "Do you deliver to homes from {shop}?",
                 "hi": "{shop} से घर पर डिलीवरी करते हैं?"},
    "dues": {"te": "కస్టమర్లకు బాకీ (ఉధార్) ఇస్తారా?", "en": "Do you give credit (baaki / udhar) to customers?",
             "hi": "ग्राहकों को उधार देते हैं?"},
    "pay": {"te": "కస్టమర్లు ఎక్కువగా ఎలా కడతారు: UPI నా, క్యాష్‌నా, రెండూనా?",
            "en": "How do customers mostly pay: UPI, cash or both?", "hi": "ग्राहक ज़्यादातर कैसे देते हैं: UPI, कैश या दोनों?"},
    "bank": {"te": "UPI డబ్బులు ఏ బ్యాంక్ ఖాతాలో పడతాయి? బ్యాంక్ పేరు మాత్రమే చెప్పండి, నంబర్ వద్దు.",
             "en": "Which bank do the UPI payments land in? Just the bank's name, no number.",
             "hi": "UPI का पैसा किस बैंक के खाते में आता है? सिर्फ़ बैंक का नाम, नंबर नहीं।"},
    "media": {"te": "{shop} ఫోటోలు గానీ వీడియో గానీ మీ ఫోన్‌లో ఉన్నాయా? ఉంటే సెటప్ అయ్యాక వాటి నుంచి ఐటమ్స్, ధరలు నేనే "
                    "లిస్ట్ చేస్తాను.",
              "en": "Do you have photos or a video of {shop} on your phone? After the setup I can list the items and "
                    "prices from them myself.",
              "hi": "{shop} की फ़ोटो या वीडियो फ़ोन में हैं? सेटअप के बाद उनसे सामान और दाम मैं खुद लिख दूँगी।"},
    "equipment": {"te": "షాప్‌లో CCTV కెమెరాలు, పాత / ఎక్స్‌ట్రా ఫోన్, బిల్లు ప్రింటర్, కాటా ఏమైనా ఉన్నాయా?",
                  "en": "Does the shop have CCTV cameras, an old / spare phone, a bill printer or a weighing scale?",
                  "hi": "दुकान में CCTV कैमरे, पुराना / एक्स्ट्रा फ़ोन, बिल प्रिंटर या तराज़ू है?"},
}
ITEM_CHIPS = {
    "name": {"te": ["పేరు లేదు"], "en": ["No name"], "hi": ["नाम नहीं"]},
    "location": {"te": ["తర్వాత చెబుతా"], "en": ["Later"], "hi": ["बाद में"]},
    "delivery": {"te": ["చేస్తాం", "చేయం"], "en": ["Yes", "No"], "hi": ["हाँ", "नहीं"]},
    "dues": {"te": ["ఇస్తాం", "ఇవ్వం"], "en": ["Yes", "No"], "hi": ["हाँ", "नहीं"]},
    "pay": {"te": ["UPI", "క్యాష్", "రెండూ"], "en": ["UPI", "Cash", "Both"], "hi": ["UPI", "कैश", "दोनों"]},
    "media": {"te": ["ఉన్నాయి", "లేవు", "తర్వాత"], "en": ["Yes", "No", "Later"], "hi": ["हैं", "नहीं", "बाद में"]},
    "equipment": {"te": ["CCTV ఉంది", "పాత ఫోన్ ఉంది", "ప్రింటర్ ఉంది", "ఏమీ లేవు"],
                  "en": ["CCTV", "A spare phone", "A printer", "None"],
                  "hi": ["CCTV है", "पुराना फ़ोन है", "प्रिंटर है", "कुछ नहीं"]},
}
EQUIPMENT = ("cctv", "spare_phone", "printer", "scale", "computer")
# A fact that is really about the business (owner 2026-12-07: staff / credit / delivery / payment showed under "Me").
_BUSINESS_WORDS = re.compile(
    r"business|shop|store|staff|helper|worker|employee|delivery|credit|udhar|baaki|customer|sales|payment|upi|cash|"
    r"cctv|printer|వ్యాపార|బిజినెస్|షాప్|దుకాణ|స్టాఫ్|సహాయకు|పనివాళ్|పనిమనుష|డెలివరీ|బాకీ|ఉధార్|అప్పు ఇవ్వ|కస్టమర్|"
    r"అమ్మక|పేమెంట్|క్యాష్|दुकान|व्यापार|कारोबार|स्टाफ|कर्मचारी|डिलीवरी|उधार|ग्राहक|पेमेंट|नकद", re.I)
MORE_QUESTION = {
    "te": "ఇంకా ఏమైనా ఉందా? మీ పనిలో గానీ, ఇంట్లో గానీ, కొనడంలో గానీ — కావాల్సింది, కష్టంగా ఉన్నది ఏదైనా చెప్పండి.",
    "en": "Anything else? At work, at home or when you buy things -- tell me anything you need or find hard.",
    "hi": "और कुछ? काम में, घर में या खरीदारी में -- जो चाहिए या मुश्किल लगता है, बताइए।",
}
MORE_CHIPS = {"te": ["లేదు, చాలు"], "en": ["No, that's all"], "hi": ["नहीं, बस"]}
WELCOME_BACK = {
    "te": "మళ్ళీ కలిశాం! ఆపిన దగ్గర నుంచే కొనసాగిద్దాం.",
    "en": "Welcome back! Let us go on from where we stopped.",
    "hi": "फिर मिले! जहाँ रुके थे वहीं से आगे बढ़ते हैं।",
}
PIN_SAID = {"te": "📍 షాప్ లొకేషన్ ఇదే (ఫోన్ లొకేషన్)", "en": "📍 This is the shop's location (phone location)",
            "hi": "📍 दुकान की लोकेशन यही है (फ़ोन लोकेशन)"}
PIN_SHOWN = {"te": "📍 షాప్ లొకేషన్ ఇదే (మ్యాప్‌లో చూపించాను)", "en": "📍 This is the shop's location (shown on the map)",
             "hi": "📍 दुकान की लोकेशन यही है (मैप पर दिखाई)"}
DONE_LINE = {
    "te": "బాగుంది, అర్థమైంది! మీరు చెప్పిన దాన్ని బట్టి మీ కోసం రెడీ చేశాను. ఒకసారి చూడండి.",
    "en": "Thank you, I have understood! I have set things up from what you told me. Please have a look.",
    "hi": "धन्यवाद, समझ गई! आपने जो बताया उसके हिसाब से तैयार कर दिया है। एक बार देख लीजिए।",
}

# Features that fit what the person said. ``when`` keys: shop, staff, delivery, dues, upi, food, meat, printer, vehicle,
# family, kids, always. ``said`` = keys of things the person SAID (cctv, spare_phone, printer, bank, media): such a row
# comes first and uses ``why_said`` (owner 2026-12-07: "CCTV ఉంది అన్నాను -- పాత ఫోన్‌తో ఇలా చదవొచ్చు అని చెప్పాలి").
# ``how`` = a short how-to with an example, shown and SPOKEN on the done screen ("ఎలా వాడాలో చెప్పాలి కదా").
# ``{shop}`` in a route = the first new / matched shop id (rows with it are dropped when no shop).
# Camera cash counting was removed (owner 2026-12-07: slower than counting by hand -- keep only if faster than a machine).
FEATURES: List[Dict[str, Any]] = [
    {"id": "items_media", "when": "shop", "said": ["media"], "route": "/desk/{shop}/menu", "act": "show",
     "te": "ఫోటో / వీడియో నుంచి ఐటమ్స్", "en": "Items from photos / a video",
     "why_te": "షాప్ ఫోటోలు లేదా ఒక వీడియో పెడితే ఐటమ్స్, ధరలు నేనే లిస్ట్ చేస్తాను — మీరు 'అవును' అంటే చాలు",
     "why_en": "Give me photos or one video of the shop and I will list the items and prices myself — you only say yes",
     "why_said_te": "మీ దగ్గర షాప్ ఫోటోలు / వీడియో ఉన్నాయి అన్నారు — వాటి నుంచి ఐటమ్స్, ధరలు నేనే లిస్ట్ చేస్తాను",
     "why_said_en": "You said you have photos / a video of the shop — I will list the items and prices from them myself",
     "how_te": "పేజీలో 'వీడియో' లేదా 'ఫోటో' నొక్కండి. షాప్‌ను ఒకసారి నెమ్మదిగా తిప్పి తీయండి: ర్యాక్‌లు, కౌంటర్, ధరల బోర్డు. "
               "నేను ప్రతి ఐటమ్, ధర చదివి లిస్ట్ చూపిస్తాను; సరిగా ఉంటే 'అవును', తప్పుంటే ఆ ఐటమ్ మీద నొక్కి మార్చండి.",
     "how_en": "On the page tap 'Video' or 'Photo'. Film the shop slowly once: the racks, the counter, the price board. "
               "I read each item and price and show the list; say yes if it is right, or tap an item to fix it."},
    {"id": "payment_voice", "when": "shop", "route": "/payment-voice?shop={shop}", "act": "on",
     "te": "పేమెంట్ వాయిస్", "en": "Payment voice",
     "why_te": "UPI పడగానే 'ఇంత వచ్చింది' అని గట్టిగా చెబుతుంది — ఎప్పటికీ ఉచితం",
     "why_en": "Says 'this much came' aloud the moment a UPI payment lands — free for ever",
     "how_te": "ఆన్ చేస్తే PhonePe, GPay, Paytm, బ్యాంక్ SMS — ఏది వచ్చినా ఒకే పేమెంట్‌ని ఒక్కసారే 'రాజు నుంచి 250 రూపాయలు "
               "వచ్చాయి' అని చెబుతుంది. ఉదాహరణకు: చేతులు పనిలో ఉన్నా ఫోన్ చూడకుండానే డబ్బు వచ్చిందో తెలుస్తుంది. స్టాఫ్ "
               "ఫోన్‌లో కూడా వినిపించుకోవచ్చు.",
     "how_en": "Once on, whichever message comes — PhonePe, GPay, Paytm or the bank SMS — one payment is said once: "
               "'Rs 250 came from Raju'. For example: hands busy, you still know the money came without looking. Your "
               "staff's phones can hear it too."},
    {"id": "bank_mail", "when": "upi", "said": ["bank"], "route": "/me/payments/phone", "act": "show",
     "te": "బ్యాంక్ ఈమెయిల్ కూడా", "en": "Bank e-mails too",
     "why_te": "చాలా బ్యాంకులు చిన్న UPI పేమెంట్లకు SMS పంపవు (ఉదా: ICICI ₹500 లోపు) — Gmail లో వచ్చే బ్యాంక్ మెయిల్ కూడా "
               "చదివి చెబుతుంది",
     "why_en": "Many banks send no SMS for small UPI payments (e.g. ICICI under Rs 500) — the bank's e-mail in Gmail is "
               "read and said too",
     "why_said_te": "మీ {bank} బ్యాంక్ చిన్న పేమెంట్లకు SMS పంపకపోవచ్చు — Gmail లో వచ్చే బ్యాంక్ మెయిల్ కూడా చదివి 'డబ్బు "
                    "వచ్చింది' అని చెబుతుంది",
     "why_said_en": "Your bank ({bank}) may send no SMS for small payments — the bank's e-mail in Gmail is read and "
                    "said too",
     "how_te": "ఈ పేజీలో పైన 'Gmail జోడించు' నొక్కండి. Gmail లో బ్యాంక్ మెయిల్‌కి నోటిఫికేషన్ 'అన్నీ' అని పెట్టండి. బ్యాంక్ "
               "పంపిన, మీ ఖాతా ఉన్న మెయిల్ మాత్రమే చదువుతుంది; SMS, యాప్, మెయిల్ ఏది వచ్చినా ఒకే పేమెంట్‌ని ఒక్కసారే చెబుతుంది.",
     "how_en": "Tap 'Add Gmail' at the top of this page and set Gmail's notifications to 'All'. Only mail from a bank "
               "that names your account is read; SMS, app or mail, one payment is said once."},
    {"id": "shop_cameras", "when": "shop", "said": ["cctv"], "route": "/pos/{shop}/cameras", "act": "show",
     "te": "షాప్ CCTV కెమెరాలు + AI", "en": "Shop CCTV cameras + AI",
     "why_te": "మీ DVR కి ఒక పాత ఫోన్ చాలు — ఖాళీ ర్యాక్, కౌంటర్ దగ్గర ఎవరూ లేకపోతే, రద్దీ సమయం చెబుతుంది",
     "why_en": "One spare phone on your DVR — tells you about empty racks, an unattended counter and busy hours",
     "why_said_te": "మీకు CCTV ఉంది అన్నారు — ఒక పాత ఫోన్‌ని DVR కి కలిపితే ఖాళీ ర్యాక్, కౌంటర్ దగ్గర ఎవరూ లేకపోవడం, రద్దీ "
                    "సమయం చెబుతుంది",
     "why_said_en": "You said you have CCTV — one old phone on the DVR tells you about empty racks, an unattended "
                    "counter and busy hours",
     "how_te": "షాప్ Wi-Fi లో ఉన్న పాత ఫోన్‌లో ASKODOX తెరిచి, ఈ పేజీలో DVR అడ్రస్, పాస్‌వర్డ్ ఇవ్వండి (అవి ఆ ఫోన్‌లోనే "
               "ఉంటాయి). ఫోటో ఎక్కడా దాచదు, అంకెలు మాత్రమే: ఎంత మంది ఉన్నారు, ర్యాక్ నిండిందా. ఉదాహరణకు: 'సాయంత్రం 6 కి రద్దీ', "
               "'కౌంటర్ 10 నిమిషాలు ఖాళీ' అని చెబుతుంది.",
     "how_en": "On an old phone on the shop Wi-Fi, open ASKODOX and give this page the DVR address and password (they "
               "stay on that phone). No picture is kept, only numbers: how many people, whether the racks are full. For "
               "example: 'busy at 6 pm', 'counter empty for 10 minutes'."},
    {"id": "desk_phone", "when": "shop", "said": ["spare_phone"], "route": "/pos/{shop}/desk-phone", "act": "show",
     "te": "ఎంట్రన్స్ డెస్క్ ఫోన్", "en": "Entrance desk phone",
     "why_te": "పాత ఫోన్ కౌంటర్ మీద — కస్టమర్ తనే మాట్లాడి ఆర్డర్ చెప్పి UPI కడతారు",
     "why_en": "A spare phone at the counter: customers talk, order and pay by UPI themselves",
     "why_said_te": "మీ దగ్గర ఎక్స్‌ట్రా ఫోన్ ఉంది అన్నారు — దాన్ని కౌంటర్ మీద పెడితే కస్టమర్ తనే మాట్లాడి ఆర్డర్ "
                    "చెప్పి UPI కడతారు",
     "why_said_en": "You said you have a spare phone — put it on the counter and customers talk, order and pay by UPI "
                    "themselves",
     "how_te": "ఎక్స్‌ట్రా ఫోన్‌లో ఈ పేజీ తెరిచి కౌంటర్ / ఎంట్రన్స్ మీద పెట్టండి. కస్టమర్ ఫోన్‌తో మాట్లాడి "
               "లేదా నొక్కి ఆర్డర్ చెబుతారు, మీ UPI QR తో కడతారు, టోకెన్ నంబర్ వస్తుంది. ఆర్డర్ మీ Live orders "
               "లో కనిపిస్తుంది. PIN పెడితే కస్టమర్ వేరే యాప్ తెరవలేరు.",
     "how_en": "Open this page on the spare phone and put it at the counter or entrance. Customers talk to it or tap to "
               "order, pay with your UPI QR and get a token. The order shows in your Live orders. With a PIN they cannot "
               "open other apps."},
    {"id": "dues", "when": "dues", "route": "/pos/{shop}/dues", "act": "show",
     "te": "బాకీ గుర్తులు", "en": "Dues reminders",
     "why_te": "మీరు బాకీ ఇస్తారు కదా — ఇచ్చే రోజుకి ముందే గుర్తు, WhatsApp డ్రాఫ్ట్ రెడీ",
     "why_en": "You give credit — reminders before the pay date, a WhatsApp draft ready",
     "how_te": "బాకీ ఇచ్చినప్పుడు బిల్లులో 'బాకీ' ఎంచుకుని కట్టే రోజు చెప్పండి. ఆ రోజుకి ముందే మీకు గుర్తు "
               "వస్తుంది, కస్టమర్‌కి పంపే WhatsApp మెసేజ్ రెడీగా ఉంటుంది — మీరు ఒక్కసారి నొక్కితే చాలు. "
               "ఉదాహరణకు: 'రాము 500 బాకీ, 15వ తేదీ కడతానన్నారు'.",
     "how_en": "When you give credit, pick 'Due' on the bill and say the pay date. You are reminded before it and a "
               "WhatsApp message for the customer is ready — one tap sends it. For example: 'Ramu owes 500, pays on the 15th'."},
    {"id": "deliveries", "when": "delivery", "route": "/pos/{shop}/deliveries", "act": "show",
     "te": "డెలివరీ + ట్రాకింగ్ కోడ్", "en": "Delivery + tracking code",
     "why_te": "ఇంటికి పంపుతారు కదా — మీ బాయ్‌కి పని, కస్టమర్‌కి ట్రాకింగ్ లింక్ + కోడ్",
     "why_en": "You deliver — jobs for your delivery person, a tracking link + code for the customer",
     "how_te": "ఆర్డర్ వచ్చినప్పుడు 'డెలివరీ' నొక్కితే ఖాళీగా ఉన్న మీ బాయ్‌కి పని వెళ్తుంది. కస్టమర్‌కి ట్రాకింగ్ లింక్, 4 అంకెల కోడ్ "
               "వెళ్తాయి; బాయ్ ఆ కోడ్ అడిగి తీసుకుంటేనే 'ఇచ్చేశాం' అవుతుంది. రోజు చివర ఒక్కో బాయ్ దగ్గర ఎంత క్యాష్ ఉందో చూపిస్తుంది.",
     "how_en": "When an order comes, tap 'Delivery' and the job goes to your free delivery person. The customer gets a "
               "tracking link and a 4-digit code; it is 'delivered' only with that code. At day end you see the cash "
               "each person holds."},
    {"id": "staff_today", "when": "staff", "route": "/biz/{shop}/staff/today", "act": "show",
     "te": "స్టాఫ్ హాజరు", "en": "Staff attendance",
     "why_te": "పనివాళ్ళ హాజరు, జీతం లెక్క తనే",
     "why_en": "Your helpers' attendance and pay worked out for you",
     "how_te": "ఈ పేజీలో పనివాళ్ళ పేరు, రోజు కూలీ / నెల జీతం జోడించండి. ప్రతి ఒక్కరు తమ ఫోన్‌లో 'వచ్చాను' నొక్కుతారు — షాప్ "
               "దగ్గర ఉన్నారని లొకేషన్‌తో చూసుకుంటుంది. నెల చివర హాజరు, సగం రోజులు, జీతం లెక్క తనే వేస్తుంది.",
     "how_en": "Add your workers with their daily / monthly pay on this page. Each taps 'I came' on their own phone — the "
               "location shows they are at the shop. At month end the attendance, half days and pay are worked out."},
    {"id": "yield", "when": "meat", "route": "/pos/{shop}/yield", "act": "show",
     "te": "కిలో అసలు ఖర్చు", "en": "Real cost of a kg",
     "why_te": "కొన్న బరువు → అమ్మే బరువు నుంచి కిలో ఖర్చు, లాభం తనే",
     "why_en": "From what you bought to what you sell: the cost and profit of a kg",
     "how_te": "కొన్న బరువు, రేటు చెప్పండి (ఉదా: '50 కిలోల కోళ్లు, కిలో 120'), తర్వాత కోసిన తర్వాత వచ్చిన బరువు చెప్పండి. "
               "అమ్మే కిలోకి అసలు ఖర్చు, ఏ రేటుకి అమ్మితే లాభమో చూపిస్తుంది. రాత్రి మిగిలిన స్టాక్ చెబితే తేడా కూడా చూపిస్తుంది.",
     "how_en": "Say what you bought and at what rate (e.g. '50 kg birds at 120 a kg'), then the weight after "
               "dressing. You see the real cost of a sellable kg and the rate that leaves a profit. Say the stock left "
               "at night and any gap shows."},
    {"id": "purchase_photo", "when": "shop", "route": "/pos/{shop}/purchase/new", "act": "show",
     "te": "సరుకు బిల్లు ఫోటో", "en": "Supplier bill photo",
     "why_te": "హోల్‌సేల్ బిల్లు ఫోటో → స్టాక్, సప్లయర్ లెక్క తనే",
     "why_en": "A wholesale bill photo becomes stock and the supplier account",
     "how_te": "హోల్‌సేల్ బిల్లు ఫోటో తీయండి — చేతితో రాసిన చీటీ అయినా. ఐటమ్స్, బరువు, రేటు నేనే చదివి చూపిస్తాను; సరిగా "
               "ఉంటే 'అవును' — స్టాక్ పెరుగుతుంది, సప్లయర్ ఖాతాలో రాస్తుంది.",
     "how_en": "Take a photo of the wholesale bill — even a handwritten slip. I read the items, weights and rates; say "
               "yes and the stock goes up and the supplier's account is written."},
    {"id": "shop_link", "when": "shop", "route": "/pos/{shop}/link", "act": "show",
     "te": "షాప్ లింక్ పేజీ", "en": "Shop link page",
     "why_te": "WhatsApp లో పంపితే కస్టమర్ మెనూ చూసి ఆర్డర్ చేస్తారు",
     "why_en": "Send it on WhatsApp: customers see your menu and order",
     "how_te": "ఈ పేజీలో మీ షాప్ లింక్ రెడీ. WhatsApp స్టేటస్ లేదా గ్రూప్‌లో పంపండి; కస్టమర్ లింక్ తెరిచి మెనూ "
               "చూసి ఆర్డర్ చేస్తారు, అది మీ Live orders కి వస్తుంది. QR పోస్టర్ ప్రింట్ చేసి కౌంటర్ దగ్గర "
               "పెట్టొచ్చు.",
     "how_en": "Your shop link is ready on this page. Share it on WhatsApp status or a group; customers open it, see "
               "the menu and order, and the order reaches your Live orders. Print the QR poster for the counter."},
    {"id": "printer", "when": "printer", "said": ["printer"], "route": "/pos/{shop}/printer", "act": "show",
     "te": "బిల్లు ప్రింటర్", "en": "Bill printer",
     "why_te": "బ్లూటూత్ / USB ప్రింటర్‌తో బిల్లు, కిచెన్ ఆర్డర్ ఒక్క నొక్కుతో ప్రింట్",
     "why_en": "Print bills and kitchen orders with one tap on a Bluetooth / USB printer",
     "why_said_te": "మీ దగ్గర ప్రింటర్ ఉంది అన్నారు — కలిపితే బిల్లు, కిచెన్ ఆర్డర్ ఒక్క నొక్కుతో ప్రింట్",
     "why_said_en": "You said you have a printer — connect it and bills print with one tap",
     "how_te": "ప్రింటర్ ఆన్ చేసి ఈ పేజీలో 'వెతుకు' నొక్కండి; మీ ప్రింటర్ పేరు కనిపిస్తే దాన్ని నొక్కండి. ఒక టెస్ట్ బిల్లు ప్రింట్ "
               "అవుతుంది. తర్వాత ప్రతి బిల్లు ఒక్క నొక్కుతో ప్రింట్ అవుతుంది.",
     "how_en": "Turn the printer on and tap 'Search' on this page; tap your printer's name. A test bill prints. After "
               "that every bill prints with one tap."},
    {"id": "meeting", "when": "shop", "route": "/pos/{shop}/meeting", "act": "show",
     "te": "ఏజెంట్ల మీటింగ్", "en": "Agents meeting",
     "why_te": "ఉదయం లెక్కలు, స్టాక్, స్టాఫ్, ఆర్డర్లు — ఒక్కో దానికి ఒక్క అవును / కాదు",
     "why_en": "Each morning: accounts, stock, staff, orders — one yes / no each",
     "how_te": "ప్రతి ఉదయం ఈ పేజీ తెరిస్తే నిన్నటి అమ్మకం, బాకీలు, తక్కువైన స్టాక్, స్టాఫ్, ఆర్డర్ల గురించి ఒక్కో దానికి ఒక్క "
               "ప్రశ్న అడుగుతుంది. మీరు 'అవును' లేదా 'కాదు' అంటే చాలు.",
     "how_en": "Open it each morning: yesterday's sales, dues, low stock, staff and orders, one question each. You only "
               "say yes or no."},
    {"id": "glasses", "when": "shop", "route": "/glasses", "act": "later",
     "te": "గ్లాసెస్ మోడ్", "en": "Glasses mode",
     "why_te": "చేతులు బిజీగా ఉన్నా బ్లూటూత్ గ్లాసెస్ / ఇయర్‌బడ్స్ బటన్‌తో మాట్లాడొచ్చు",
     "why_en": "Hands busy? Talk with the button of your Bluetooth glasses or earbuds",
     "how_te": "బ్లూటూత్ గ్లాసెస్ / ఇయర్‌బడ్స్ ఫోన్‌కి కలిపి ఈ పేజీలో 'గ్లాసెస్ మోడ్' ఆన్ చేయండి. వాటి ప్లే / పాజ్ బటన్ నొక్కితే "
               "ASKODOX వింటుంది — ఫోన్ ముట్టకుండా 'ఈ రోజు ఎంత అమ్మాం?' అని అడగొచ్చు.",
     "how_en": "Pair Bluetooth glasses or earbuds and turn on 'Glasses mode' on this page. Press their play / pause "
               "button and ASKODOX listens — ask 'how much did we sell today?' without touching the phone."},
    {"id": "face_talk", "when": "shop", "route": "/face-talk", "act": "later",
     "te": "ఫేస్ టు ఫేస్ అనువాదం", "en": "Face to face translation",
     "why_te": "వేరే భాష కస్టమర్‌తో — ఫోన్ మధ్యలో పెడితే ఇద్దరికీ వాళ్ళ భాషలో",
     "why_en": "A customer with another language: each hears the other in their own language",
     "how_te": "వేరే భాష కస్టమర్ వస్తే ఈ పేజీ తెరిచి ఫోన్ మధ్యలో పెట్టండి; పై సగం వాళ్ళది, కింది సగం మీది. ఎవరు మాట్లాడినా "
               "అవతలి వాళ్ళకి వాళ్ళ భాషలో రాసి, చదివి వినిపిస్తుంది.",
     "how_en": "When a customer speaks another language, open this page and put the phone between you; the top half is "
               "theirs, the bottom yours. Whoever talks, the other sees and hears it in their own language."},
    {"id": "vault", "when": "vehicle", "route": "/me/vault", "act": "show",
     "te": "బిల్లులు & వారంటీ", "en": "Bills & warranty",
     "why_te": "వాహనం, వస్తువుల బిల్లు ఫోటో తీస్తే — వారంటీ అయిపోయే ముందు గుర్తు",
     "why_en": "Take photos of the bills of your vehicle and things — you are reminded before a warranty ends",
     "how_te": "బైక్ / కారు / ఫ్రిజ్ బిల్లు, వారంటీ కార్డు ఫోటో తీయండి. కొన్న తేదీ, వారంటీ ఎప్పటి వరకో నేనే చదివి గుర్తు "
               "పెట్టుకుంటాను; అయిపోయే నెల ముందే చెబుతాను.",
     "how_en": "Take a photo of the bill or warranty card of your bike, car or fridge. I read the purchase date and warranty end "
               "and remind you a month before it ends."},
    {"id": "family_list", "when": "family", "route": "/me/family-list", "act": "show",
     "te": "కుటుంబ లిస్ట్", "en": "Family list",
     "why_te": "ఇంట్లో అందరి ఫోన్‌లో అదే సరుకుల లిస్ట్ — కొన్నది టిక్",
     "why_en": "The same shopping list on everyone's phone at home — tick what is bought",
     "how_te": "ఇంట్లో వాళ్ళ ఫోన్ నంబర్లు జోడించండి. ఎవరైనా 'పాలు, బియ్యం' అని రాస్తే అందరి ఫోన్‌లో వస్తుంది; కొన్నవాళ్ళు టిక్ "
               "పెడితే మిగతావాళ్ళకు తెలుస్తుంది — రెండుసార్లు కొనడం ఉండదు.",
     "how_en": "Add your family's numbers. When anyone writes 'milk, rice', it is on every phone; whoever buys ticks it "
               "and the others see — nothing is bought twice."},
    {"id": "rights", "when": "always", "route": "/rights", "act": "show",
     "te": "హక్కుల సహాయం", "en": "Rights help",
     "why_te": "పోలీస్ / అధికారి ఆపితే మైక్ నొక్కండి — మీ హక్కులు చట్టం సెక్షన్లతో",
     "why_en": "Stopped by police or an officer? Press the mic for your rights with the law sections",
     "how_te": "పోలీస్ / అధికారి ఆపినప్పుడు ఈ పేజీలో మైక్ నొక్కి ఏం జరుగుతుందో చెప్పండి (ఉదా: 'బైక్ ఆపి పేపర్లు "
               "అడుగుతున్నారు'). మీ హక్కులు, వాళ్ళు ఏం చేయొచ్చు, మీరు ఏం చేయాలి — చట్టం సెక్షన్లతో చదివి వినిపిస్తుంది.",
     "how_en": "When police or an officer stop you, press the mic here and say what is happening (e.g. 'they stopped "
               "my bike and ask for papers'). Your rights, what they may do and what you should do are read out with "
               "the law sections."},
]
FEATURES_MAX = 10  # for the shop; the Me side adds up to ME_FEATURES_MAX of its own
ME_FEATURES_MAX = 4
ME_WHENS = ("vehicle", "family", "kids", "always")


class InterviewError(Exception):
    def __init__(self, code: str, message: str = "", status: int = 400) -> None:
        super().__init__(code)
        self.code, self.message, self.status = code, message or code, status


def _lang(value: str) -> str:
    value = str(value or "te").lower()[:2]
    return value if value in LANGS else "en"


def _now() -> float:
    return time.time()


def _connect(db_path: str) -> sqlite3.Connection:
    conn = sqlite3.connect(db_path)
    conn.row_factory = sqlite3.Row
    conn.execute("""CREATE TABLE IF NOT EXISTS signup_interviews (
        user_id TEXT PRIMARY KEY, status TEXT NOT NULL DEFAULT 'open', language TEXT NOT NULL DEFAULT 'te',
        name TEXT NOT NULL DEFAULT '', turns_json TEXT NOT NULL DEFAULT '[]', draft_json TEXT NOT NULL DEFAULT '{}',
        answers INTEGER NOT NULL DEFAULT 0, result_json TEXT NOT NULL DEFAULT '{}',
        created_at REAL NOT NULL, updated_at REAL NOT NULL)""")
    return conn


def empty_draft() -> Dict[str, Any]:
    return {"facts": [], "businesses": [], "routine": {}, "flags": {}}


def _clean_time(value: Any) -> str:
    text = str(value or "").strip()
    return text if TIME.match(text) else ""


def _clean_fact(row: Any) -> Optional[Dict[str, str]]:
    if not isinstance(row, dict):
        return None
    kind = str(row.get("kind") or "").strip().lower()
    label = " ".join(str(row.get("label") or "").split())[:40]
    value = " ".join(str(row.get("value") or "").split())[:120]
    if kind not in memory_facts.KINDS or not label or not value:
        return None
    if memory_facts._blocked(label) or memory_facts._blocked(value):
        return None
    return {"kind": kind, "label": label, "value": mask_sensitive(value)}


def _clean_problem(raw: Any) -> Optional[Dict[str, str]]:
    """A problem / wish the person said + the way out + the ASKODOX page that solves it (a real page key only)."""
    from app.services import chat_actions

    if not isinstance(raw, dict):
        return None
    key = str(raw.get("action") or "").strip().lower()
    if chat_actions.resolve({"key": key}, phase1_only=True) is None:
        return None
    said = _safe_line(raw.get("said"), 120)
    solution = _safe_line(raw.get("solution"), 300)
    if not said or not solution or memory_facts._blocked(said):
        return None
    side = "me" if str(raw.get("side") or "").lower() == "me" else "business"
    return {"said": said, "solution": solution, "action": key, "side": side}


def _about_business(fact: Dict[str, str]) -> bool:
    """A 'fact' that really describes a business (staff, credit, delivery, payment ...): it belongs to the business,
    never to the person's Me side (owner 2026-12-07 phone: the same details showed under both)."""
    return bool(_BUSINESS_WORDS.search(f"{fact.get('label', '')} {fact.get('value', '')}")) or fact.get("kind") == "work"


def _clean_int(value: Any, high: int = 200) -> Optional[int]:
    try:
        return max(0, min(high, int(value)))
    except (TypeError, ValueError):
        return None


def _clean_business(row: Any, place: str = "") -> Optional[Dict[str, Any]]:
    """A business the model (or the fallback) understood -> a checked row. Its kind must be a real Business Kit key;
    an unknown one is guessed from the name and words with the same data the shop auto-setup uses."""
    if not isinstance(row, dict):
        return None
    name = " ".join(str(row.get("name") or "").split())[:80]
    words = " ".join(str(row.get("words") or row.get("what") or "").split())[:120]
    key = str(row.get("subcategory") or "").strip()
    if business_kit.sub(key) is None:
        guessed = shop_autosetup.guess(name or words, words=words, place=place)
        key = guessed.get("subcategory") or ""
    if not name and not key:
        return None
    sub = business_kit.sub(key) if key else None
    state = str(row.get("state_code") or "").strip()
    from app.services import pos_tax

    state = state.zfill(2) if state.isdigit() else ""
    if state not in pos_tax.STATE_CODES:
        state = shop_autosetup._state_from(f"{row.get('town') or ''} {row.get('state') or ''} {place}")
    staff = _clean_int(row.get("staff"))
    pay = str(row.get("pay") or "").lower()
    media = str(row.get("media") or "").lower()
    has = [h for h in (row.get("has") or []) if isinstance(h, str) and h in EQUIPMENT] if isinstance(
        row.get("has"), list) else []
    skipped = [k for k in (row.get("skip") or []) if isinstance(k, str) and k in ASK_ITEMS] if isinstance(
        row.get("skip"), list) else []
    bank = " ".join(str(row.get("bank") or "").split())[:30]
    if bank and (memory_facts._blocked(bank) or re.search(r"\d{3,}", bank)):
        bank = ""  # a bank's NAME only, never a number
    out = {
        "name": name or (sub or {}).get("te") or (sub or {}).get("en") or "",
        "subcategory": key if sub else "",
        "kind_en": (sub or {}).get("en", ""),
        "kind_te": (sub or {}).get("te", ""),
        "town": " ".join(str(row.get("town") or "").split())[:60],
        "state_code": state,
        "staff": staff,
        "delivery": row.get("delivery") if isinstance(row.get("delivery"), bool) else None,
        "dues": row.get("dues") if isinstance(row.get("dues"), bool) else None,
        "pay": pay if pay in ("upi", "cash", "both") else "",
        "open": _clean_time(row.get("open")),
        "close": _clean_time(row.get("close")),
        "address": mask_sensitive(" ".join(str(row.get("address") or "").split())[:160]),
        "delivery_staff": _clean_int(row.get("delivery_staff"), 50),
        "media": media if media in ("yes", "no", "later") else "",
        "has": has,
        "has_asked": row.get("has_asked") is True or bool(has),
        "bank": bank,
        "bank_asked": row.get("bank_asked") is True or bool(bank),
        "skipped": skipped,
        "qa": _clean_qa(row.get("qa")),
    }
    return out


def _clean_qa(rows: Any) -> List[Dict[str, str]]:
    """The owner's own answers to customers' usual questions (saved to the shop on the yes)."""
    out = []
    for row in (rows if isinstance(rows, list) else [])[:6]:
        if not isinstance(row, dict):
            continue
        q = _safe_line(row.get("question"), 160)
        a = _safe_line(row.get("answer"), 300)
        if len(q) >= 4 and len(a) >= 2 and not memory_facts._blocked(a):
            out.append({"question": q, "answer": a})
    return out


def _merge_business(old: Dict[str, Any], new: Dict[str, Any]) -> Dict[str, Any]:
    merged = dict(old)
    for key, value in new.items():
        if key in ("ref", "existing_id", "lat", "lng"):
            continue  # the map pin comes only from the phone (``pin``), never from the model
        if key in ("has", "skipped"):
            merged[key] = sorted(set(merged.get(key) or []) | set(value or []))
            continue
        if key == "qa":
            seen = {" ".join(business_kit.tokens(q["question"])): q for q in merged.get("qa") or []}
            for q in value or []:
                seen[" ".join(business_kit.tokens(q["question"]))] = q
            merged["qa"] = list(seen.values())[-8:]
            continue
        if key in ("has_asked", "bank_asked"):
            merged[key] = bool(merged.get(key)) or bool(value)
            continue
        if key == "name" and value and merged.get("name") and not _real_name(new) and _real_name(merged):
            continue  # a kind word never overwrites the real board name
        if value not in (None, "", []):
            merged[key] = value
    return merged


_KIT_WORDS: Dict[str, Any] = {}


def _kit_words() -> set:
    """Every word of every Business Kit kind name (cached): a shop 'name' made only of these is a kind, not a name."""
    if "set" not in _KIT_WORDS:
        words: set = set()
        for cat in business_kit.categories():
            for sub in cat["subs"]:
                words |= set(business_kit.tokens(f"{sub.get('en', '')} {sub.get('te', '')}"))
        _KIT_WORDS["set"] = words
    return _KIT_WORDS["set"]


_GENERIC_NAME = {"shop", "store", "centre", "center", "and", "the", "my", "new", "షాప్", "దుకాణం", "కొట్టు", "మరియు",
                 "సెంటర్", "स्टोर", "दुकान", "और"}


def is_real_name(name: str) -> bool:
    """A name with a word of its own, not only words for a kind of business ("Tiffin Center")."""
    return any(t not in _GENERIC_NAME and t not in _kit_words() for t in business_kit.tokens(str(name or "")))


def _real_name(biz: Dict[str, Any]) -> bool:
    """The name on the board, not just the kind of shop ("చికెన్ మరియు మటన్ షాప్" is a kind, not a name)."""
    name = str(biz.get("name") or "").strip()
    if not name:
        return False
    kind_words = set(business_kit.tokens(f"{biz.get('kind_en', '')} {biz.get('kind_te', '')} {biz.get('words', '')}"))
    sub = business_kit.sub(str(biz.get("subcategory") or "")) or {}
    kind_words |= set(business_kit.tokens(f"{sub.get('en', '')} {sub.get('te', '')}"))
    kind_words |= _kit_words()
    left = [t for t in business_kit.tokens(name) if t not in kind_words and t not in _GENERIC_NAME]
    return bool(left)


def missing(biz: Dict[str, Any]) -> List[str]:
    """What this business page still needs, in the order it is asked (``ASK_ITEMS``). Skipped items are not asked."""
    skipped = set(biz.get("skipped") or []) | {k for k, n in (biz.get("asked") or {}).items() if n >= 2}
    out = []
    for item in ASK_ITEMS:
        if item in skipped:
            continue
        if item == "name":
            gap = not _real_name(biz)
        elif item == "town":
            gap = not biz.get("town")
        elif item == "location":
            gap = not (biz.get("lat") and biz.get("lng")) and not biz.get("address")
        elif item == "hours":
            gap = not (biz.get("open") and biz.get("close"))
        elif item in ("staff", "delivery", "dues"):
            gap = biz.get(item) is None
        elif item == "pay":
            gap = not biz.get("pay")
        elif item == "bank":
            gap = biz.get("pay") in ("upi", "both") and not biz.get("bank_asked")
        elif item == "media":
            gap = not biz.get("media")
        else:  # equipment
            gap = not biz.get("has_asked")
        if gap:
            out.append(item)
    return out


def still_to_ask(draft: Dict[str, Any]) -> List[Dict[str, str]]:
    """Every business's missing items, first business first."""
    return [{"ref": b.get("ref", ""), "shop": b.get("name") or b.get("kind_en") or "", "item": item}
            for b in draft.get("businesses") or [] for item in missing(b)]


def item_question(item: str, shop: str, lang: str) -> str:
    text = ITEM_QUESTIONS.get(item, {}).get(lang) or ITEM_QUESTIONS.get(item, {}).get("en", "")
    fallback = {"te": "మీ షాప్", "en": "your shop", "hi": "आपकी दुकान"}[lang]
    return text.replace("{shop}", shop or fallback)


def _same_name(a: str, b: str) -> bool:
    ta, tb = set(business_kit.tokens(a)), set(business_kit.tokens(b))
    return bool(ta and tb) and (ta <= tb or tb <= ta)


def merge(draft: Dict[str, Any], understood: Dict[str, Any], place: str = "") -> Dict[str, Any]:
    """Fold one turn's understanding into the draft. Later words win; nothing is guessed beyond what was said."""
    draft = json.loads(json.dumps(draft or empty_draft()))
    for key in ("facts", "businesses"):
        draft.setdefault(key, [])
    draft.setdefault("routine", {})
    draft.setdefault("flags", {})
    for raw in (understood.get("facts") or [])[:6]:
        fact = _clean_fact(raw)
        if not fact:
            continue
        key = memory_facts._label_key(fact["label"])
        draft["facts"] = [f for f in draft["facts"] if memory_facts._label_key(f["label"]) != key]
        draft["facts"].append(fact)
    draft["facts"] = draft["facts"][-MAX_FACTS:]
    pending = " ".join(str(understood.get("pending_topic") or "").split())[:80]
    draft["pending"] = pending
    problems = {p.get("action"): p for p in draft.get("problems") or []}
    for raw in (understood.get("problems") or [])[:4] if isinstance(understood.get("problems"), list) else []:
        problem = _clean_problem(raw)
        if problem:
            problems[problem["action"]] = problem
    draft["problems"] = list(problems.values())[-6:]
    for raw in (understood.get("businesses") or [])[:MAX_BUSINESSES]:
        biz = _clean_business(raw, place)
        if not biz:
            continue
        hit = None
        for i, old in enumerate(draft["businesses"]):
            if (old.get("name") and _same_name(old["name"], biz["name"])) or (
                    biz["subcategory"] and old.get("subcategory") == biz["subcategory"] and not raw.get("name")):
                hit = i
                break
        if hit is None:
            if len(draft["businesses"]) >= MAX_BUSINESSES:
                continue
            biz["ref"] = f"b{len(draft['businesses']) + 1}"
            draft["businesses"].append(biz)
        else:
            draft["businesses"][hit] = _merge_business(draft["businesses"][hit], biz)
    routine = understood.get("routine") or {}
    if isinstance(routine, dict):
        for key in ("wake", "open", "close", "quiet_from", "quiet_to"):
            value = _clean_time(routine.get(key))
            if value:
                draft["routine"][key] = value
    for biz in draft["businesses"]:  # a shop without its own close time takes the person's day
        if not biz.get("close") and draft["routine"].get("close"):
            biz["close"] = draft["routine"]["close"]
        if not biz.get("open") and draft["routine"].get("open"):
            biz["open"] = draft["routine"]["open"]
    for flag in ("vehicle", "family", "kids", "job", "student", "seeking_work"):
        if understood.get(flag) is True:
            draft["flags"][flag] = True
    if draft["businesses"]:  # business details live in the business, never twice under "Me"
        draft["facts"] = [f for f in draft["facts"] if not _about_business(f)]
    return draft


_PROMPT = """You are ASKODOX, a friendly helper app in India, interviewing a user so you can set up the app for them.
Speak like a polite friend, in %(lang_name)s (the script that language uses). Their name: %(name)s.

What is known so far (JSON draft -- NEVER ask again anything already in it):
%(draft)s

The whole talk so far:
%(talk)s

Their latest answer: %(answer)s

The MINIMUM their business page needs (the code checks it; the talk cannot end before each is asked or skipped):
%(todo)s
Unfinished topic from before: %(pending)s

Questions customers of their kind of business usually ask (the owner's own answers help ASKODOX answer customers):
%(customer_asks)s

What OTHER people of their kind raised in their interviews (use the ones that fit: ask them, or answer from them):
%(lessons)s

ASKODOX pages that solve things (key: what it does) -- pick from these when they mention a problem or a wish:
%(actions)s

Business Kit keys you may use for a business (key: English name):
%(kits)s

Do this:
1. Read the latest answer AND the whole talk. Pick out ONLY what they plainly said (never guess):
   - each business: name EXACTLY as on the board (if they say it has no name, add "name" to "skip"), kind, town, the
     2-digit Indian GST State code of the town if you know it, street / landmark words in "address", helpers/staff
     count (delivery boys too, also in "delivery_staff"), home delivery yes/no, gives credit (baaki/udhar) yes/no,
     paid mostly by upi/cash/both, the bank that receives UPI (bank NAME only, set "bank_asked" true once asked),
     open and close time HH:MM 24h, shop photos or a video on the phone ("media": yes/no/later), things in the shop
     ("has": any of cctv, spare_phone, printer, scale, computer; "has_asked" true once asked). Anything they decline
     or say "later" to -> that item's key in "skip".
   - BUSINESS details (staff, credit, delivery, payment, hours, equipment, sales) go ONLY in the business. "facts" are
     ONLY about the person's own life: town they live in, vehicle, family members, kids' school, food habit, the job
     they do if they have no business. Never put a business detail in facts.
2. If they say "I already told you" / "చెప్పాను కదా", find it in the talk, put it in the right field, say sorry in a
   few words and move on -- never ask it again.
3. If they start another topic in the middle, take what they said, answer it in one line, then come BACK to the
   unfinished topic (name it in "pending_topic"; empty when nothing is left half done).
4. This is a FLOW, not a form: think about what they just said and what a good helper would ask NEXT for THEIR
   business. The MINIMUM list is a floor, not a script -- you choose the order and add the follow-ups that matter.
   - If they ASK something (how a feature works, what to do), answer it properly first (2-3 short practical lines),
     then go on with the talk.
   - If they mention a PROBLEM or a wish (dues not coming back, staff absent, stock running out, no customers online,
     a bank that sends no SMS for small payments ...), give the way out in one or two lines and record it in
     "problems" with the ONE page key from the ASKODOX pages list that solves it (only a key from that list).
   - If they mention something ASKODOX can use (CCTV -> an old phone reads it; a spare phone -> customers order on it),
     say so in one short line.
   - Once the MINIMUM is covered, ask 1-2 of the customer questions above that fit their shop ("customers ask X --
     what should I tell them?"); put the owner's answer in that business's "qa".
   - A seller is a BUYER too: then their buying side -- where they buy their stock (wholesale market, suppliers,
     online), how they pay suppliers, what they buy for home and how (who buys, which shop / app) -- and record any
     wish / problem there with its page, like any other.
   - EARLY ACCESS (owner 2026-12-09): most pages are still being built from what people say, so go DEEP on their
     work like a good interviewer: their day hour by hour, what they buy and sell, the unit economics in THEIR words
     (buying price a unit / kg, what comes out after cleaning / cutting / waste, selling price, daily costs like
     transport, rent, power -- ranges are fine, never push for exact money), where money or stock leaks (credit,
     waste, theft, mistakes), how frauds happen in their trade, what they want ASKODOX to do for them and which
     page they want first. Ask for reference photos or a short video (their shop, their notebook, a bill) when it
     helps. One question at a time; follow what they say.
   - Then their own life (town they live in, vehicle, family) -- once each.
   - At the end, once, ask whether there is anything else (work, home, buying); whatever they say is handled like
     the rest (answer it, way out, page). Set "asked_more": true when you have asked it.
   - Anything they raised that OTHER people of the same kind would also need (a need, a question, a problem): add it
     to "learn" as a GENERAL question + a short answer / way out (+ the page key if one solves it), never about this
     person (no names, places, numbers); "for" = that business's kit key, or "me" for the personal side.
   For the location: if they are at the shop now, tell them to tap the 📍 button below; else ask the street / landmark.
   Not a business person (job / student / looking for work)? Follow their life and work instead, no shop questions.
5. NEVER ask about or keep: health, caste, religion, politics, salary, income, debts, loans, any ID / card / account /
   phone number, OTP. Never guess prices.
6. "stop": true when they want to stop now. "done": true only when STILL TO ASK is empty and the main things about
   them are known (%(left)s answers are left). Then "reply" is a short thank-you only, no question.
7. Never write the word "ఆపు"; the answers are అవును / సరిచెయ్యి / కాదు (కాదు already means stop).

Return ONLY JSON:
{"understood": {"businesses": [{"name": "", "subcategory": "<key from the list or empty>", "words": "<what it sells>",
"town": "", "state_code": "", "address": "", "staff": null, "delivery_staff": null, "delivery": null, "dues": null,
"pay": "", "bank": "", "bank_asked": false, "open": "", "close": "", "media": "", "has": [], "has_asked": false,
"skip": [], "qa": [{"question": "", "answer": ""}]}],
"routine": {"wake": "", "open": "", "close": "", "quiet_from": "", "quiet_to": ""},
"facts": [{"kind": "", "label": "", "value": ""}], "vehicle": false, "family": false, "kids": false, "job": false,
"student": false, "seeking_work": false, "pending_topic": "", "asked_more": false,
"problems": [{"said": "<their words, short>", "solution": "<the way out, one line>", "action": "<page key>",
"side": "business|me"}]},
"learn": [{"for": "<kit key or me>", "question": "", "answer": "", "action": "<page key or empty>"}],
"reply": "<one short line about what you understood + ONE question>", "chips": ["<up to 4 short tap answers>"],
"done": false, "stop": false}
"""
_LANG_NAMES = {"te": "Telugu", "en": "simple English", "hi": "Hindi"}


def _kits_text() -> str:
    rows = [f"{s['key']}: {s['en']}" for c in business_kit.categories() for s in c["subs"]]
    return "; ".join(rows)[:9000]


def _kinds(draft: Dict[str, Any]) -> List[str]:
    return [b["subcategory"] for b in draft.get("businesses") or [] if b.get("subcategory")]


def _customer_asks(draft: Dict[str, Any]) -> str:
    """The Business Kit's usual customer questions for each business in the draft, minus the ones already answered."""
    lines = []
    for biz in draft.get("businesses") or []:
        sub = business_kit.sub(str(biz.get("subcategory") or "")) or {}
        done = {" ".join(business_kit.tokens(q.get("question", ""))) for q in biz.get("qa") or []}
        asks = [business_kit.shown(a) for a in sub.get("asks") or []
                if not {" ".join(business_kit.tokens(a)), " ".join(business_kit.tokens(business_kit.shown(a)))} & done]
        if asks:
            lines.append(f"- {biz.get('name') or sub.get('en', '')}: " + " | ".join(asks[:5]))
    return "\n".join(lines) or "- (none yet)"


def _actions_text() -> str:
    from app.services import chat_actions

    return "\n".join(f"- {key}: {about[:150]}" for key, _route, _en, _te, about in chat_actions._rows(True))[:8000]


def _parse(text: str) -> Optional[Dict[str, Any]]:
    match = re.search(r"\{.*\}", str(text or ""), re.S)
    if not match:
        return None
    try:
        data = json.loads(match.group(0))
    except ValueError:
        return None
    return data if isinstance(data, dict) else None


def _safe_line(text: Any, limit: int = 400) -> str:
    line = " ".join(str(text or "").split())[:limit]
    line = re.sub(r"https?://\S+|www\.\S+", "", line)
    return mask_sensitive(line).strip()


class SignupInterview:
    """One interview per person. ``write_text(prompt) -> str`` is the small model (None = the fallback questions)."""

    def __init__(self, db_path: str, *, write_text: Optional[Callable[[str], str]] = None,
                 lessons: Optional[Callable[[], Any]] = None) -> None:
        self.db_path = db_path
        self.write_text = write_text
        self.lessons = lessons  # -> the platform resources (interview lessons shared between people), or None

    def _pf(self) -> Any:
        try:
            return self.lessons() if self.lessons is not None else None
        except Exception:
            return None

    # ----- storage -----
    def _row(self, conn: sqlite3.Connection, user: str) -> Optional[sqlite3.Row]:
        return conn.execute("SELECT * FROM signup_interviews WHERE user_id=?", (user,)).fetchone()

    def _save(self, conn: sqlite3.Connection, user: str, **fields: Any) -> None:
        sets = ", ".join(f"{k}=?" for k in fields)
        conn.execute(f"UPDATE signup_interviews SET {sets}, updated_at=? WHERE user_id=?",
                     (*fields.values(), _now(), user))
        conn.commit()

    def _view(self, row: Optional[sqlite3.Row]) -> Dict[str, Any]:
        if row is None:
            return {"status": "none", "turns": [], "draft": empty_draft(), "preview": None}
        draft = json.loads(row["draft_json"] or "{}") or empty_draft()
        lang = row["language"]
        out = {
            "status": row["status"],
            "language": lang,
            "name": row["name"],
            "turns": json.loads(row["turns_json"] or "[]"),
            "answers": row["answers"],
            "answers_left": max(0, MAX_TURNS - row["answers"]),
            "draft": draft,
            "filled": filled(draft, lang),
            "preview": preview(draft, lang) if row["status"] in ("review", "done") else None,
            "still_to_ask": still_to_ask(draft),
            "asking": draft.get("asking") or {},
        }
        if row["status"] == "done":
            out["result"] = json.loads(row["result_json"] or "{}")
        return out

    # ----- the talk -----
    def state(self, user: str) -> Dict[str, Any]:
        with closing(_connect(self.db_path)) as conn:
            return self._view(self._row(conn, user))

    def start(self, user: str, *, name: str = "", language: str = "te", restart: bool = False) -> Dict[str, Any]:
        """Open (or reopen) the interview: the greeting and the first question. No model call."""
        lang = _lang(language)
        clean = " ".join(str(name or "").split())[:40] or {"te": "మిత్రమా", "hi": "दोस्त", "en": "friend"}[lang]
        with closing(_connect(self.db_path)) as conn:
            row = self._row(conn, user)
            if row is not None and not restart and row["status"] in ("open", "review"):
                return self._view(row)
            if row is not None and row["status"] == "skipped" and (row["answers"] or 0) > 0:
                # Owner 2026-12-07: after a break ("తర్వాత") it went back to the first question and asked everything
                # again. Coming back goes on from where it stopped, with every answer kept.
                turns = json.loads(row["turns_json"] or "[]")
                last = next((t for t in reversed(turns) if t.get("who") == "askodox"), None)
                again = (last or {}).get("text", "") if last and last.get("text") != DONE_LINE.get(row["language"]) else ""
                turns.append({"who": "askodox", "text": f"{WELCOME_BACK[row['language']]} {again}".strip(),
                              **({"chips": last["chips"]} if last and last.get("chips") else {})})
                self._save(conn, user, status="open", turns_json=json.dumps(turns[-60:], ensure_ascii=False))
                return self._view(self._row(conn, user))
            turns = [{"who": "askodox", "text": GREETING[lang].format(name=clean)},
                     {"who": "askodox", "text": FIRST[lang], "chips": _first_chips(lang)}]
            now = _now()
            conn.execute(
                "INSERT INTO signup_interviews(user_id, status, language, name, turns_json, draft_json, answers,"
                " result_json, created_at, updated_at) VALUES(?,?,?,?,?,?,?,?,?,?) ON CONFLICT(user_id) DO UPDATE SET"
                " status='open', language=excluded.language, name=excluded.name, turns_json=excluded.turns_json,"
                " draft_json=excluded.draft_json, answers=0, result_json='{}', updated_at=excluded.updated_at",
                (user, "open", lang, clean, json.dumps(turns, ensure_ascii=False), json.dumps(empty_draft()), 0, "{}",
                 now, now))
            conn.commit()
            return self._view(self._row(conn, user))

    def answer(self, user: str, text: str, *, place: str = "", seen: int = -1) -> Dict[str, Any]:
        """The person's answer -> what was understood + the next question (or the review when enough is known)."""
        said = " ".join(str(text or "").split())[:1200]
        if not said:
            raise InterviewError("empty", "Say or type an answer.")
        with closing(_connect(self.db_path)) as conn:
            row = self._row(conn, user)
            if row is None:
                raise InterviewError("not_started", "Start the interview first.", 409)
            if row["status"] == "done":
                raise InterviewError("done", "This interview is finished.", 409)
            lang = row["language"]
            turns = json.loads(row["turns_json"] or "[]")
            draft = json.loads(row["draft_json"] or "{}") or empty_draft()
            if 0 <= seen < len(turns) and turns[-1].get("who") == "askodox" and any(
                    t.get("who") == "person" and t.get("text") == mask_sensitive(said) for t in turns[seen:]):
                # The app saw ``seen`` turns when the person answered, and these words were already taken after that
                # (a double tap / mic + send): answered once, never twice.
                return self._view(row)
            answers = row["answers"] + 1
            turns.append({"who": "person", "text": mask_sensitive(said)})
            result = self._think(lang, row["name"], turns, draft, said, answers, place)
            asking = draft.get("asking") or {}
            draft = merge(draft, result.get("understood") or {}, place)
            for biz in draft.get("businesses") or []:  # asked and still not answered -> counted (twice = left out)
                if asking and biz.get("ref") == asking.get("ref") and asking.get("item") in missing(biz):
                    biz.setdefault("asked", {})
                    biz["asked"][asking["item"]] = int(biz["asked"].get(asking["item"], 0)) + 1
            if (result.get("understood") or {}).get("asked_more") is True:
                draft["asked_more"] = True
            todo = still_to_ask(draft)
            stop = result.get("stop") is True or answers >= MAX_TURNS
            if result.get("_model"):
                done = stop or (bool(result.get("done")) and not todo and bool(draft.get("asked_more")))
            else:
                done = bool(result.get("done")) or answers >= MAX_TURNS
            reply = _safe_line(result.get("reply"))
            chips = [_safe_line(c, 40) for c in (result.get("chips") or []) if _safe_line(c, 40)][:4]
            if not done and todo and (result.get("done") or not reply):
                # The model wanted to end (or said nothing) while the business page still lacks something: ask it.
                reply = item_question(todo[0]["item"], todo[0]["shop"], lang)
                chips = ITEM_CHIPS.get(todo[0]["item"], {}).get(lang, [])
            elif not done and not todo and result.get("_model") and result.get("done"):
                # Everything is known: "anything else?" once before the end (owner 2026-12-07).
                reply, chips = MORE_QUESTION[lang], MORE_CHIPS[lang]
                draft["asked_more"] = True
            if result.get("_model"):
                self._learn(user, result.get("learn"), draft, lang)
            if done:
                reply, chips = DONE_LINE[lang], []
            draft["asking"] = todo[0] if todo and not done else {}
            turns.append({"who": "askodox", "text": reply, **({"chips": chips} if chips else {})})
            status = "review" if done else "open"
            self._save(conn, user, turns_json=json.dumps(turns[-60:], ensure_ascii=False),
                       draft_json=json.dumps(draft, ensure_ascii=False), answers=answers, status=status)
            print(f"ASKODOX INTERVIEW: answer n={answers} businesses={len(draft['businesses'])} "
                  f"facts={len(draft['facts'])} done={done} model={'yes' if result.get('_model') else 'no'}",
                  flush=True)
            return self._view(self._row(conn, user))

    def _think(self, lang: str, name: str, turns: List[Dict[str, Any]], draft: Dict[str, Any], said: str,
               answers: int, place: str) -> Dict[str, Any]:
        if self.write_text is not None:
            talk = "\n".join(f"{'ASKODOX' if t['who'] == 'askodox' else 'PERSON'}: {t['text']}" for t in turns[-60:])
            todo = still_to_ask(draft)
            todo_text = "\n".join(f"- {t['shop'] or 'business'}: {t['item']}" for t in todo) or "- nothing"
            shown = {k: v for k, v in draft.items() if k not in ("asking",)}
            prompt = _PROMPT % {
                "lang_name": _LANG_NAMES[lang], "name": name, "draft": json.dumps(shown, ensure_ascii=False)[:5000],
                "talk": talk[-9000:], "answer": said, "kits": _kits_text(), "todo": todo_text,
                "pending": draft.get("pending") or "none", "left": max(0, MAX_TURNS - answers),
                "customer_asks": _customer_asks(draft), "actions": _actions_text(),
                "lessons": self._lessons_text(draft, said),
            }
            try:
                data = _parse(self.write_text(prompt) or "")
            except Exception as error:  # the fallback question keeps the talk going
                print(f"ASKODOX INTERVIEW: model failed error={type(error).__name__}", flush=True)
                data = None
            if data and isinstance(data.get("understood"), dict) and _safe_line(data.get("reply")):
                data["_model"] = True
                return data
        return _fallback(lang, said, answers, place)

    def pin(self, user: str, lat: Any, lng: Any, label: str = "", ref: str = "", by: str = "") -> Dict[str, Any]:
        """📍 'I am at the shop now', or shown on the map (``by`` = map): it becomes the shop's map pin (never the model's guess),
        then the next missing thing is asked. No model call."""
        try:
            la, ln = float(lat), float(lng)
        except (TypeError, ValueError):
            raise InterviewError("location", "The phone did not give a location.") from None
        if not (-90 <= la <= 90 and -180 <= ln <= 180) or (la == 0 and ln == 0):
            raise InterviewError("location", "The phone did not give a location.")
        with closing(_connect(self.db_path)) as conn:
            row = self._row(conn, user)
            if row is None or row["status"] not in ("open", "review"):
                raise InterviewError("not_open", "There is no interview to change.", 409)
            lang = row["language"]
            draft = json.loads(row["draft_json"] or "{}") or empty_draft()
            key = str(ref or "").partition(":")[2] or str(ref or "") or (draft.get("asking") or {}).get("ref", "")
            target = next((b for b in draft.get("businesses") or [] if b.get("ref") == key), None) or next(
                (b for b in draft.get("businesses") or [] if "location" in missing(b)), None)
            if target is None:
                raise InterviewError("ref", "Tell me about the shop first.")
            target["lat"], target["lng"] = f"{la:.6f}", f"{ln:.6f}"
            if not target.get("address") and label.strip():
                target["address"] = mask_sensitive(" ".join(label.split())[:160])
            turns = json.loads(row["turns_json"] or "[]")
            turns.append({"who": "person", "text": (PIN_SHOWN if by == "map" else PIN_SAID)[lang]})
            todo = still_to_ask(draft)
            if todo and row["status"] == "open":
                turns.append({"who": "askodox", "text": item_question(todo[0]["item"], todo[0]["shop"], lang),
                              **({"chips": ITEM_CHIPS[todo[0]["item"]][lang]} if todo[0]["item"] in ITEM_CHIPS else {})})
                draft["asking"] = todo[0]
            else:
                draft["asking"] = {}
            self._save(conn, user, turns_json=json.dumps(turns[-60:], ensure_ascii=False),
                       draft_json=json.dumps(draft, ensure_ascii=False))
            print(f"ASKODOX INTERVIEW: pin left={len(todo)}", flush=True)
            return self._view(self._row(conn, user))

    def _lessons_text(self, draft: Dict[str, Any], said: str = "") -> str:
        from app.services import interview_lessons

        pf = self._pf()
        if pf is None:
            return "- (none yet)"
        kinds = _kinds(draft)
        ranked = shop_autosetup._score_subs(said) if said else []
        if ranked and ranked[0][0] >= 2.0 and ranked[0][1] not in kinds:  # the business they are naming right now
            kinds.append(ranked[0][1])
        return interview_lessons.prompt_lines(interview_lessons.for_kinds(pf, kinds))

    def _learn(self, user: str, raw: Any, draft: Dict[str, Any], lang: str) -> None:
        from app.services import chat_actions, interview_lessons

        pf = self._pf()
        if pf is None or not raw:
            return
        interview_lessons.learn(pf, user, raw, kinds=_kinds(draft), language=lang,
                                page_ok=lambda key: chat_actions.resolve({"key": key}, phase1_only=True) is not None)

    def back_to_talk(self, user: str, said: str = "", *, place: str = "") -> Dict[str, Any]:
        """'ఇలా కాదు' on the review: back to the talk; with words, they are taken as the next answer."""
        with closing(_connect(self.db_path)) as conn:
            row = self._row(conn, user)
            if row is None or row["status"] == "done":
                raise InterviewError("not_open", "There is no interview to change.", 409)
            self._save(conn, user, status="open")
        if said.strip():
            return self.answer(user, said, place=place)
        return self.state(user)

    def finish_talk(self, user: str) -> Dict[str, Any]:
        """'చాలు, చూపించు' -- go to the review with what is known."""
        with closing(_connect(self.db_path)) as conn:
            row = self._row(conn, user)
            if row is None or row["status"] == "done":
                raise InterviewError("not_open", "There is no interview to show.", 409)
            self._save(conn, user, status="review")
            return self._view(self._row(conn, user))

    def remove(self, user: str, ref: str) -> Dict[str, Any]:
        """✕ on one line of the review: a business (``biz:b1``), a fact (``fact:<label>``) or a routine time."""
        with closing(_connect(self.db_path)) as conn:
            row = self._row(conn, user)
            if row is None or row["status"] == "done":
                raise InterviewError("not_open", "There is no interview to change.", 409)
            draft = json.loads(row["draft_json"] or "{}") or empty_draft()
            kind, _, key = str(ref or "").partition(":")
            if kind == "biz":
                draft["businesses"] = [b for b in draft.get("businesses", []) if b.get("ref") != key]
            elif kind == "fact":
                target = memory_facts._label_key(key)
                draft["facts"] = [f for f in draft.get("facts", []) if memory_facts._label_key(f["label"]) != target]
            elif kind == "routine":
                draft.get("routine", {}).pop(key, None)
            else:
                raise InterviewError("ref", "Unknown line.")
            self._save(conn, user, draft_json=json.dumps(draft, ensure_ascii=False))
            return self._view(self._row(conn, user))

    def set_state(self, user: str, ref: str, state_code: str) -> Dict[str, Any]:
        """The review asks the State of a shop the talk did not place: one tap fills it (never guessed)."""
        from app.services import pos_tax

        code = str(state_code or "").strip().zfill(2)
        if code not in pos_tax.STATE_CODES:
            raise InterviewError("state_code", "Choose the State / UT.")
        with closing(_connect(self.db_path)) as conn:
            row = self._row(conn, user)
            if row is None or row["status"] == "done":
                raise InterviewError("not_open", "There is no interview to change.", 409)
            draft = json.loads(row["draft_json"] or "{}") or empty_draft()
            key = str(ref or "").partition(":")[2]
            hit = [b for b in draft.get("businesses", []) if b.get("ref") == key]
            if not hit:
                raise InterviewError("ref", "Unknown line.")
            hit[0]["state_code"] = code
            self._save(conn, user, draft_json=json.dumps(draft, ensure_ascii=False))
            return self._view(self._row(conn, user))

    def skip(self, user: str) -> Dict[str, Any]:
        with closing(_connect(self.db_path)) as conn:
            if self._row(conn, user) is None:
                now = _now()
                conn.execute("INSERT INTO signup_interviews(user_id, status, created_at, updated_at) VALUES(?,?,?,?)",
                             (user, "skipped", now, now))
                conn.commit()
            else:
                self._save(conn, user, status="skipped")
            return self._view(self._row(conn, user))

    def delete(self, user: str) -> int:
        with closing(_connect(self.db_path)) as conn:
            n = conn.execute("DELETE FROM signup_interviews WHERE user_id=?", (user,)).rowcount
            conn.commit()
            return n

    # ----- the one yes -----
    def confirm(self, user: str, store: Any, follows: Any, closing_time: Any = None) -> Dict[str, Any]:
        """The person said yes: make the shops (never one that exists), save the closing times and the 'about me'
        facts. Returns what was made, what was skipped and the features that fit, with real routes."""
        with closing(_connect(self.db_path)) as conn:
            row = self._row(conn, user)
            if row is None or row["status"] not in ("review", "open"):
                raise InterviewError("not_open", "There is no interview to save.", 409)
            draft = json.loads(row["draft_json"] or "{}") or empty_draft()
            lang = row["language"]
        made: List[Dict[str, Any]] = []
        skipped: List[Dict[str, Any]] = []
        mine = []
        try:
            mine = list(store.my_businesses(user) or [])
        except Exception:
            mine = []
        for biz in draft.get("businesses", []):
            found = next((m for m in mine if _same_name(str(m.get("name") or ""), biz.get("name", ""))), None)
            if found:
                made.append({"id": found["id"], "name": found.get("name", ""), "existing": True,
                             "subcategory": biz.get("subcategory", "")})
                continue
            if not biz.get("state_code"):
                skipped.append({"ref": biz.get("ref"), "name": biz.get("name"), "reason": "state"})
                continue
            hours = ""
            if biz.get("open") and biz.get("close"):
                hours = f"{biz['open']} - {biz['close']}"
            try:
                shop = shop_autosetup.create(store, follows, user, {
                    "name": biz["name"], "subcategory": biz.get("subcategory", ""), "state_code": biz["state_code"],
                    "place": biz.get("town", ""), "hours": hours,
                    "address": ", ".join(x for x in (biz.get("address", ""), biz.get("town", "")) if x),
                    "lat": biz.get("lat", ""), "lng": biz.get("lng", ""),
                    "delivery": _delivery_text(biz, lang), "extra": _extra_text(biz, lang),
                    "description": (shop_autosetup.guess(biz["name"], place=biz.get("town", "")) or {}).get(
                        "description_te" if lang == "te" else "description_en", ""),
                })
            except Exception as error:
                print(f"ASKODOX INTERVIEW: shop create failed error={type(error).__name__}", flush=True)
                skipped.append({"ref": biz.get("ref"), "name": biz.get("name"), "reason": "create"})
                continue
            made.append({"id": shop["id"], "name": shop.get("name", biz["name"]), "existing": False,
                         "subcategory": biz.get("subcategory", "")})
            if biz.get("qa"):
                try:  # the owner's own answers: customers get them (same store as the video's answers)
                    follows.add_said(shop["id"], user, biz["qa"])
                except Exception as error:
                    print(f"ASKODOX INTERVIEW: answers save failed error={type(error).__name__}", flush=True)
            if closing_time is not None and biz.get("close"):
                try:
                    closing_time.set(shop["id"], user, biz["close"])
                except Exception as error:  # the shop exists; its closing time can be set on its page
                    print(f"ASKODOX INTERVIEW: closing time failed error={type(error).__name__}", flush=True)
        facts = [f for f in (_clean_fact(f) for f in draft.get("facts", [])) if f]
        routine = draft.get("routine", {})
        if routine.get("wake"):
            facts.append({"kind": "other", "label": "Wakes up", "value": routine["wake"]})
        saved_facts = memory_facts.save(self.db_path, user, facts[:MAX_FACTS], said="signup interview")
        profile_filled = _fill_profile(self.db_path, user, draft, made)
        result = {"shops": made, "skipped": skipped, "facts": saved_facts, "profile": profile_filled,
                  "features": features(draft, lang, shop_id=(made[0]["id"] if made else ""))}
        try:  # Early Access (owner 2026-12-09): the pages that fit THIS person open for them (READY pages only)
            from app.services.early_access_unlocks import EarlyAccessUnlocks

            result["opened"] = EarlyAccessUnlocks(self.db_path).record(user, result["features"])
        except Exception as error:
            print(f"ASKODOX INTERVIEW: early access unlock failed error={type(error).__name__}", flush=True)
        with closing(_connect(self.db_path)) as conn:
            self._save(conn, user, status="done", result_json=json.dumps(result, ensure_ascii=False))
            print(f"ASKODOX INTERVIEW: confirm shops={len(made)} skipped={len(skipped)} facts={saved_facts}", flush=True)
            return self._view(self._row(conn, user))


def _fill_profile(db_path: str, user: str, draft: Dict[str, Any], made: List[Dict[str, Any]]) -> List[str]:
    """Owner 2026-12-07: the PERSONAL profile is filled too -- roles (a seller is a buyer too), home town, the shop's
    name / kind / address / hours. Only EMPTY fields: what the person typed in their profile is never overwritten.
    Returns the fields filled."""
    from app.repositories.user_profile_repository import UserProfileRepository

    try:
        repo = UserProfileRepository(db_path)
        have = repo.get(user)
    except Exception as error:
        print(f"ASKODOX INTERVIEW: profile read failed error={type(error).__name__}", flush=True)
        return []
    flags = draft.get("flags") or {}
    businesses = draft.get("businesses") or []
    roles = list(have.get("roles") or [])
    for role in ["buyer"] + (["seller"] if businesses or made else []) + (
            ["job_seeker"] if flags.get("seeking_work") else []):
        if role not in roles:
            roles.append(role)
    fields: Dict[str, Any] = {}
    if roles != list(have.get("roles") or []):
        fields["roles"] = roles
    home = next((f["value"] for f in draft.get("facts") or [] if f.get("kind") == "place"), "")
    if home and not have.get("address"):
        fields["address"] = home[:200]
    first = businesses[0] if businesses else {}
    if first:
        for key, value in (("business_name", first.get("name", "") if _real_name(first) else ""),
                           ("business_category", first.get("kind_en", "")),
                           ("business_subcategory", first.get("subcategory", "")),
                           ("business_address", ", ".join(x for x in (first.get("address", ""), first.get("town", ""))
                                                          if x))):
            if value and not have.get(key):
                fields[key] = value[:200]
        details = dict(have.get("role_details") or {})
        seller = dict(details.get("seller") or {})
        hours = f"{first['open']} - {first['close']}" if first.get("open") and first.get("close") else ""
        for key, value in (("business_type", first.get("kind_en", "")), ("working_hours", hours)):
            if value and not seller.get(key):
                seller[key] = value
        if seller != (details.get("seller") or {}):
            details["seller"] = seller
            fields["role_details"] = details
    if not fields:
        return []
    try:
        repo.update(user, fields)
    except Exception as error:
        print(f"ASKODOX INTERVIEW: profile fill failed error={type(error).__name__}", flush=True)
        return []
    return sorted(fields)


def _delivery_text(biz: Dict[str, Any], lang: str) -> str:
    if biz.get("delivery") is not True:
        return ""
    te = lang == "te"
    n = biz.get("delivery_staff")
    text = "ఇంటికి డెలివరీ ఉంది" if te else "Home delivery"
    return f"{text} ({n} {'డెలివరీ బాయ్స్' if te else 'delivery people'})" if n else text


_HAS_NAMES = {"cctv": ("CCTV", "CCTV"), "spare_phone": ("ఎక్స్‌ట్రా ఫోన్", "spare phone"),
              "printer": ("ప్రింటర్", "printer"), "scale": ("కాటా", "weighing scale"), "computer": ("కంప్యూటర్", "computer")}


def _extra_text(biz: Dict[str, Any], lang: str) -> str:
    """What the talk learnt about the shop that has no box of its own, for the shop's page (owner can edit)."""
    te = lang == "te"
    parts = []
    if biz.get("staff") is not None:
        parts.append(f"{'స్టాఫ్' if te else 'Staff'}: {biz['staff']}")
    if biz.get("dues") is not None:
        parts.append(("బాకీ ఇస్తాం" if biz["dues"] else "బాకీ లేదు") if te else ("Credit given" if biz["dues"] else "No credit"))
    pay = {"upi": "UPI", "cash": "క్యాష్" if te else "Cash", "both": "UPI + క్యాష్" if te else "UPI + cash"}.get(
        biz.get("pay", ""), "")
    if pay:
        parts.append(pay)
    for key in biz.get("has") or []:
        if key in _HAS_NAMES:
            parts.append(_HAS_NAMES[key][0 if te else 1])
    return " · ".join(parts)


def _first_chips(lang: str) -> List[str]:
    return {"te": ["వ్యాపారం", "ఉద్యోగం", "చదువు", "పని వెతుకుతున్నా"],
            "en": ["Business", "Job", "Studies", "Looking for work"],
            "hi": ["व्यापार", "नौकरी", "पढ़ाई", "काम की तलाश"]}[lang]


def _fallback(lang: str, said: str, answers: int, place: str) -> Dict[str, Any]:
    """No model: guess businesses from the words (same data as the shop auto-setup) and ask the next plain question."""
    understood: Dict[str, Any] = {"businesses": [], "facts": []}
    ranked = shop_autosetup._score_subs(said)
    if ranked and ranked[0][0] >= 2.0:
        key = ranked[0][1]
        understood["businesses"].append({"name": "", "subcategory": key, "words": said[:120]})
    if answers >= len(FALLBACK):
        return {"understood": understood, "reply": "", "done": True}
    return {"understood": understood, "reply": FALLBACK[answers][1][lang], "done": False}


def _has(draft: Dict[str, Any], when: str) -> bool:
    biz = draft.get("businesses") or []
    flags = draft.get("flags") or {}
    facts_text = " ".join(f"{f.get('label', '')} {f.get('value', '')}" for f in draft.get("facts") or []).casefold()
    if when == "always":
        return True
    if when == "shop":
        return bool(biz)
    if when == "staff":
        return any((b.get("staff") or 0) > 0 for b in biz)
    if when == "delivery":
        return any(b.get("delivery") is True for b in biz)
    if when == "dues":
        return any(b.get("dues") is True for b in biz)
    if when == "upi":
        return any(b.get("pay") in ("upi", "both") for b in biz)
    if when == "cash":
        return any(b.get("pay") in ("cash", "both", "") for b in biz)
    if when == "printer":
        return any("printer" in (b.get("has") or []) for b in biz)
    if when in ("food", "meat"):
        kinds = {(business_kit.sub(b.get("subcategory", "")) or {}).get("kind", "") for b in biz}
        if when == "meat":
            return "meat_fish" in kinds
        return bool(kinds & {"restaurant", "bakery"})
    if when == "vehicle":
        return bool(flags.get("vehicle")) or bool(re.search(r"bike|car|scooter|vehicle|బైక్|కారు|స్కూటీ|बाइक|गाड़ी",
                                                            facts_text))
    if when in ("family", "kids"):
        return bool(flags.get(when)) or (when == "family" and bool(
            re.search(r"wife|husband|son|daughter|mother|father|family|భార్య|భర్త|పిల్ల|అమ్మ|నాన్న|पत्नी|बच्च", facts_text)))
    return False


def _said(draft: Dict[str, Any], key: str) -> str:
    """What the person SAID that makes a feature theirs ('' = nothing). For a bank: its name."""
    biz = draft.get("businesses") or []
    if key in EQUIPMENT:
        return key if any(key in (b.get("has") or []) for b in biz) else ""
    if key == "bank":
        return next((b["bank"] for b in biz if b.get("bank")), "")
    if key == "media":
        return "media" if any(b.get("media") == "yes" for b in biz) else ""
    return ""


def features(draft: Dict[str, Any], lang: str, *, shop_id: str = "", need_route: bool = True) -> List[Dict[str, Any]]:
    """The features that fit what the person said, each with its one-line reason, a short how-to (shown and spoken)
    and where it opens. What the person SAID comes first, with its own reason. Before the yes there is no shop yet:
    ``need_route`` False keeps a shop feature with an empty route (shown, not opened)."""
    lang = _lang(lang)
    te = lang == "te"
    shop_side: List[Dict[str, Any]] = []
    me_side: List[Dict[str, Any]] = []
    for row in FEATURES:
        if not _has(draft, row["when"]):
            continue
        if row["id"] == "bank_mail" and not bank_mail_on():  # owner 2026-12-20: bank mails hidden for now
            continue
        route = row["route"]
        if "{shop}" in route:
            if not shop_id and need_route:
                continue
            route = route.replace("{shop}", shop_id) if shop_id else ""
        said = next((v for v in (_said(draft, k) for k in row.get("said") or []) if v), "")
        why = row["why_te"] if te else row["why_en"]
        if said and row.get("why_said_te" if te else "why_said_en"):
            why = row["why_said_te" if te else "why_said_en"].replace("{bank}", said)
        side = me_side if row["when"] in ME_WHENS else shop_side
        side.append({"id": row["id"], "name": row["te"] if te else row["en"], "why": why,
                     "how": row.get("how_te" if te else "how_en", ""), "said": bool(said),
                     "route": route, "act": row["act"], "side": "me" if side is me_side else "business"})
    shop_side.sort(key=lambda f: not f["said"])  # stable: what they said first, the rest in FEATURES order
    solutions = _solutions(draft, lang)
    tail = lambda route: route.split("?")[0].rstrip("/").split("/")[-1]  # noqa: E731 -- /my-shop/dues ~ /pos/x/dues
    tails = {tail(f["route"]) for f in solutions}
    shop_side = [f for f in shop_side if tail(f["route"]) not in tails or not f["route"]]
    me_side = [f for f in me_side if tail(f["route"]) not in tails or not f["route"]]
    mine = [f for f in solutions if f["side"] == "me"]
    return ([f for f in solutions if f["side"] != "me"] + shop_side[:FEATURES_MAX] + mine
            + me_side[:ME_FEATURES_MAX])


def _solutions(draft: Dict[str, Any], lang: str) -> List[Dict[str, Any]]:
    """The problems the person SAID, each with its way out and the page that solves it -- chosen by the model from the
    whole app's pages (``chat_actions``), never a fixed list. They come first."""
    from app.services import chat_actions

    te = lang == "te"
    out = []
    for p in draft.get("problems") or []:
        page = chat_actions.resolve({"key": p.get("action")}, telugu=te, phase1_only=True)
        if page is None:
            continue
        out.append({"id": f"solve_{page['key']}", "name": page["label"],
                    "why": (f"మీరు చెప్పారు: \"{p['said']}\"" if te else f"You said: \"{p['said']}\""),
                    "how": p.get("solution", ""), "said": True, "route": page["route"], "act": "show",
                    "side": "me" if p.get("side") == "me" else "business"})
    return out[:6]


def _pages_for(biz: Dict[str, Any], lang: str) -> List[str]:
    te = lang == "te"
    sub = business_kit.sub(biz.get("subcategory", "")) or {}
    flows = sub.get("flows") or ["1"]
    pages = [business_kit.FLOWS[f]["te" if te else "en"] for f in flows if f in business_kit.FLOWS]
    pages.append("బిల్లు · రిపోర్ట్స్" if te else "Bills · reports")
    if biz.get("dues"):
        pages.append("బాకీ గుర్తులు" if te else "Dues reminders")
    if biz.get("delivery"):
        pages.append("డెలివరీ + ట్రాకింగ్ కోడ్" if te else "Delivery + tracking code")
    if (biz.get("staff") or 0) > 0:
        pages.append(f"{biz['staff']} స్టాఫ్ హాజరు" if te else f"Attendance for {biz['staff']} staff")
    if biz.get("close"):
        pages.append(f"రాత్రి {biz['close']} కి లెక్క గుర్తు" if te else f"Closing reminder at {biz['close']}")
    if biz.get("lat") and biz.get("lng"):
        pages.append("📍 మ్యాప్ లొకేషన్ (ఫోన్ నుంచి)" if te else "📍 Map location (from the phone)")
    elif biz.get("address"):
        pages.append(f"📍 {biz['address']}")
    if biz.get("bank"):
        if bank_mail_on():
            pages.append(f"{biz['bank']} పేమెంట్ వాయిస్ (SMS + ఈమెయిల్)" if te else f"{biz['bank']} payment voice (SMS + e-mail)")
        else:  # owner 2026-12-20: bank mails hidden for now
            pages.append(f"{biz['bank']} పేమెంట్ వాయిస్ (SMS)" if te else f"{biz['bank']} payment voice (SMS)")
    for key in biz.get("has") or []:
        if key in _HAS_NAMES:
            pages.append(f"{_HAS_NAMES[key][0 if te else 1]} {'ఉంది' if te else 'noted'}")
    return pages


def filled(draft: Dict[str, Any], lang: str) -> Dict[str, List[str]]:
    """The 'filling for you' strip: short ticks for Me and My Business."""
    te = lang == "te"
    me = [f"{f['value']}" if len(f["value"]) <= 24 else f["label"] for f in draft.get("facts") or []][:6]
    if (draft.get("routine") or {}).get("wake"):
        me.append(("లేచేది " if te else "wakes ") + draft["routine"]["wake"])
    biz = []
    for b in draft.get("businesses") or []:
        label = b.get("name") or (b.get("kind_te") if te else b.get("kind_en")) or ""
        if b.get("town"):
            label += f" · {b['town']}"
        biz.append(label)
        if b.get("staff"):
            biz.append(f"{b['staff']} {'పనివాళ్ళు' if te else 'staff'}")
        if b.get("delivery"):
            biz.append("డెలివరీ" if te else "delivery")
        if b.get("lat") or b.get("address"):
            biz.append("📍 లొకేషన్" if te else "📍 location")
        if b.get("open") and b.get("close"):
            biz.append(f"{b['open']}–{b['close']}")
        for key in b.get("has") or []:
            if key in _HAS_NAMES:
                biz.append(_HAS_NAMES[key][0 if te else 1])
    return {"me": me[:8], "business": biz[:10]}


def preview(draft: Dict[str, Any], lang: str) -> Dict[str, Any]:
    """What ASKODOX built from the talk, line by line with the ✕ refs. Nothing here is saved yet."""
    te = lang == "te"
    me_lines = [{"ref": f"fact:{f['label']}", "text": f"{f['label']}: {f['value']}"} for f in draft.get("facts") or []]
    routine = draft.get("routine") or {}
    if routine.get("wake"):
        me_lines.append({"ref": "routine:wake", "text": ("ఉదయం లేచేది " if te else "Wakes up ") + routine["wake"]})
    if routine.get("quiet_from") and routine.get("quiet_to"):
        me_lines.append({"ref": "routine:quiet_from",
                         "text": (f"నిశ్శబ్ద సమయం {routine['quiet_from']}–{routine['quiet_to']}" if te
                                  else f"Quiet time {routine['quiet_from']}–{routine['quiet_to']}")})
    shops = []
    for b in draft.get("businesses") or []:
        missing_state = [] if b.get("state_code") else ["state"]
        shops.append({"ref": f"biz:{b.get('ref', '')}", "name": b.get("name", ""),
                      "kind": b.get("kind_te") if te else b.get("kind_en"), "town": b.get("town", ""),
                      "pages": _pages_for(b, lang), "missing": missing_state, "todo": missing(b)})
    return {"me": me_lines, "shops": shops, "features": features(draft, lang, need_route=False)}
