"""Words that ask to MAKE something to look at (owner 2026-12-03, phone test 21:57).

"Murali Manohar Mutton Chicken Shop కి ఈ రోజు ధరల పోస్టర్ తయారు చేయి: చికెన్ ₹220 kg, మటన్ ₹800 kg" went to the
quick-bill detector (₹6,88,400 bill saved) and the shop's menu card, instead of the assistant. A poster / photo /
design / price list ask is NEVER a bill and NEVER a shop order: the bill detector and the shop menu step aside.

Universal: any shop, any item, any language the app speaks (te / en / hi / Tenglish / Hinglish). The app keeps the
same lists in ``lib/features/home/domain/make_intent.dart``; both run ``test/fixtures/make_intent_cases.json``.
"""

from __future__ import annotations

import re

# Something to look at: poster, photo, flyer, banner, design, logo, image, picture, ad, status, sticker, video,
# reel, rate board, menu card, visiting card, invitation, price list (rate board).
VISUAL_WORDS = re.compile(
    r"పోస్టర్|పోస్టరు|ఫోటో|ఫొటో|ఫ్లయర్|బ్యానర్|డిజైన్|లోగో|బొమ్మ|చిత్రం|ఇమేజ్|పిక్చర్|యాడ్|ప్రకటన|వాట్సాప్\s*స్టేటస్|స్టేటస్\s*పెట్ట|స్టిక్కర్|వీడియో|రీల్|"
    r"బోర్డు|బోర్డ్|మెనూ\s*కార్డ్|మెనూ\s*కార్డు|విజిటింగ్\s*కార్డ్|ఆహ్వాన|ఇన్విటేషన్|టెంప్లేట్|ధరల\s*పట్టిక|ధరల\s*లిస్ట్|రేట్\s*లిస్ట్|రేటు\s*లిస్ట్|రేట్ల\s*లిస్ట్|"
    r"\bposter|\bphoto|\bpic\b|\bpics\b|\bflyer|\bbanner|\bdesign|\blogo\b|\bimage|\bpicture|\bad\b|\badvert|"
    r"\bwhats\s*app\s*status|\bwa\s*status|\bsticker|\bvideo|\breel|\bmenu\s*card|\bvisiting\s*card|\binvitation|\binvite\b|"
    r"\btemplate|\bthumbnail|\bbrochure|\bpamphlet|\bprice\s*list|\brate\s*list|\brate\s*card|\bprice\s*board|"
    r"\bpostar|\bdizain|\bfoto\b|"
    r"पोस्टर|फोटो|फ़ोटो|डिज़ाइन|डिजाइन|बैनर|लोगो|तस्वीर|चित्र|इमेज|वीडियो|रील|विज्ञापन|मेनू\s*कार्ड|रेट\s*लिस्ट|भाव\s*सूची",
    re.IGNORECASE,
)

# A making verb: make / create / draw / generate / prepare.
MAKE_WORDS = re.compile(
    r"తయారు|తయార్|చేసి\s*ఇవ్వు|చేసివ్వు|గీయి|గీసి|డిజైన్\s*చేయి|"
    r"\bmake\b|\bcreate\b|\bdraw\b|\bgenerate\b|\bdesign\b|\btayaru\b|\btayar\b|\bbanao\b|\bbana\s*do\b|"
    r"बनाओ|बना\s*दो|बनाइए|बनाना|तैयार|डिज़ाइन\s*करो",
    re.IGNORECASE,
)

# A bill / sum word: "బిల్లు తయారు చేయి" is still a bill (the bill detector stays).
BILL_WORDS = re.compile(
    r"\bbill\b|\binvoice\b|\breceipt\b|బిల్లు|బిల్|రసీదు|बिल|रसीद|\bhisab\b|हिसाब|లెక్క|\blekka\b|"
    r"మొత్తం|టోటల్|\btotal\b|\bsum\b|ఎంత|\bentha\b|\benta\b|कितना|कुल",
    re.IGNORECASE,
)


def asks_visual(text: str) -> bool:
    """True when the words name something to LOOK at (poster, photo, design, price list ...). The shop menu card and
    the quick bill both step aside for it. A plain "make / prepare" alone is not enough here ("2 బిర్యానీ తయారు
    చేయి" to a named shop can still be an order)."""
    return bool(VISUAL_WORDS.search(str(text or "")))


def wants_creation(text: str) -> bool:
    """True when the person asks to MAKE something to look at (poster / photo / design / price list ...).

    - A visual word (poster, photo, design, price list ...) -> always True: a bill has no poster.
    - Only a making verb (తయారు చేయి / make / create / बनाओ) -> True unless a bill or sum word is there too
      ("బిల్లు తయారు చేయి: చికెన్ 2 kg 440" is still a bill).
    """
    t = str(text or "")
    if not t.strip():
        return False
    if asks_visual(t):
        return True
    return bool(MAKE_WORDS.search(t)) and not BILL_WORDS.search(t)
