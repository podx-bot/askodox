"""Voice test guide (owner 2026-12-05): testers do the printed test sheet INSIDE the app.

The app reads each step aloud (Telugu / English), lights up the button to press, and the tester answers with
"done" / "not like this" (a spoken note) / Pass / Fail. Results land here, so nobody writes screenshots or times on
paper; Claude reads them next to the Test Mode events of the same phone (``user_ref``).

* The scripts are DATA (``BATCHES``): a new batch or a corrected step needs no new app build.
* Who may send results: ASKODOX staff numbers and the TESTER numbers a staff member added (``test_testers``) --
  testers of every education level the owner appoints, who are not staff.
* Nothing private is kept: notes go through ``pii_mask.mask_sensitive`` and are cut short; the tester's phone id is
  stored only as the Test Mode ``user_ref``.
"""
from __future__ import annotations

import json
import sqlite3
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from typing import Any

from app.services.account_identity import phone_key
from app.services.pii_mask import mask_sensitive
from app.services.test_diagnostics import user_ref

RESULTS = ("pass", "fail", "skip")
MAX_NOTE_CHARS = 600
MAX_RESULTS_PER_CALL = 30
RETENTION_DAYS = 120
SCRIPTS_VERSION = "2026-12-22.1"


def now() -> datetime:
    return datetime.now(timezone.utc)


def _step(te: str, en: str, target: str = "") -> dict[str, str]:
    return {"te": te, "en": en, "target": target}


def _test(no: int, title_te: str, title_en: str, why_te: str, why_en: str, who_te: str, needs_te: str,
          steps: list[dict[str, str]], expect_te: list[str], expect_en: list[str]) -> dict[str, Any]:
    return {"no": no, "title_te": title_te, "title_en": title_en, "why_te": why_te, "why_en": why_en,
            "who_te": who_te, "needs_te": needs_te, "steps": steps, "expect_te": expect_te, "expect_en": expect_en}


# Batch 1 = the same 10 tests as the printed sheet (build 1920). Button names are the app's own words; targets are
# the widget keys the app lights up (empty = nothing to light up, e.g. the Play Store or the phone's settings).
BATCH_1: list[dict[str, Any]] = [
    _test(1, "Play నుంచి install / update, తెల్ల స్క్రీన్ రాకూడదు", "Install / update from Play, no white screen",
          "కొత్త కస్టమర్ మొదటిసారి తెరిచినప్పుడు తెల్ల స్క్రీన్ వస్తే వెంటనే uninstall చేస్తాడు.",
          "A new customer uninstalls at once if the first open shows a white screen.",
          "ఎవరైనా", "testing లో చేరిన Gmail, ఇంటర్నెట్, 300 MB ఖాళీ",
          [_step("యాప్ ఇప్పటికే install అయి ఉంటే అయింది నొక్కండి. లేకపోతే Play Store లో ASKODOX install చేసి తెరవండి.",
                 "If the app is installed, tap Done. Otherwise install ASKODOX from the Play Store and open it."),
           _step("యాప్‌ని పూర్తిగా మూసేయండి: Recent apps నుంచి పైకి తోసేయండి. మళ్ళీ ఐకాన్ నుంచి తెరవండి. ఇలా రెండు సార్లు.",
                 "Close the app fully from Recent apps and open it again from the icon. Do it twice."),
           _step("ఇంటర్నెట్ ఆఫ్ చేసి ఒకసారి తెరవండి. తర్వాత ఇంటర్నెట్ ఆన్ చేయండి.",
                 "Turn the internet off, open the app once, then turn the internet back on.")],
          ["ముదురు ఊదా స్క్రీన్ మీద ASKODOX గుర్తు, తర్వాత క్రీమ్ రంగు పేజీ, 5 సెకన్ల లోపు.",
           "తెల్ల లేదా ఖాళీ స్క్రీన్ 3 సెకన్లకు పైగా ఉండకూడదు, యాప్ ఆగిపోకూడదు.",
           "ఇంటర్నెట్ లేకపోయినా యాప్ తెరుచుకోవాలి."],
          ["The ASKODOX mark on a dark purple screen, then the cream page, within 5 seconds.",
           "No white or empty screen for more than 3 seconds, no crash.",
           "The app opens even without internet."]),
    _test(2, "ఫోన్ నంబర్ + OTP తో sign-in", "Sign in with phone number + OTP",
          "ప్రతి కస్టమర్ మొదట చేసేది ఇదే. OTP రాకపోతే అక్కడే ఆగిపోతారు.",
          "Every customer does this first; without the OTP they stop there.",
          "ఎవరైనా", "SMS వచ్చే సిమ్ అదే ఫోన్‌లో",
          [_step("ఇప్పటికే sign-in అయి ఉంటే: పైన ఎడమ వైపు మూడు గీతల మెనూ, తర్వాత సెట్టింగ్స్, తర్వాత కింద లాగ్ అవుట్ నొక్కండి. ఈ గైడ్ అలాగే ఉంటుంది.",
                 "If you are signed in: Menu at the top left, then Settings, then Logout at the bottom. This guide stays.",
                 "askodoxHeaderMenu"),
           _step("భాష పేజీలో తెలుగు నొక్కండి. నిబంధనల పేజీ కింది వరకు స్క్రోల్ చేసి, టిక్ పెట్టి, అంగీకరిస్తున్నాను నొక్కండి.",
                 "Tap Telugu, scroll the terms to the end, tick the box and tap I agree."),
           _step("మొబైల్ నంబర్ టైప్ చేసి OTP పంపండి నొక్కండి.", "Type the mobile number and tap Send OTP."),
           _step("SMS కోసం ఆగండి. Allow అడిగితే Allow నొక్కండి. కోడ్ నిండకపోతే టైప్ చేసి OTP వెరిఫై చేయండి నొక్కండి.",
                 "Wait for the SMS. Tap Allow if asked. If the code does not fill, type it and tap Verify OTP."),
           _step("మీ పేరు రాసి కొనసాగించండి నొక్కండి. తర్వాత సరిపోయేవి టిక్ చేసి ASKODOXకి కొనసాగండి నొక్కండి.",
                 "Write your name, tap Continue, tick what fits and tap Continue to ASKODOX."),
           _step("యాప్ మూసి మళ్ళీ తెరవండి. sign-in మళ్ళీ అడగకూడదు.",
                 "Close and reopen the app. It must not ask you to sign in again.")],
          ["కోడ్ 30 సెకన్లలో రావాలి, 60 సెకన్లు దాటితే Fail.",
           "సరైన కోడ్ తర్వాత 5 సెకన్లలో పేరు పేజీ, చివరికి Home చాట్.",
           "మళ్ళీ తెరిచినప్పుడు sign-in అడగకూడదు."],
          ["The code arrives within 30 seconds; over 60 seconds is Fail.",
           "After the right code the name page comes within 5 seconds, then Home chat.",
           "Reopening the app does not ask to sign in again."]),
    _test(3, "భాష తెలుగు, స్క్రీన్లు తెలుగులో", "Telugu language, screens in Telugu",
          "తెలుగు మాత్రమే చదివే వాళ్ళకి English పేజీ వస్తే భయపడి వదిలేస్తారు.",
          "People who read only Telugu leave when a page comes in English.",
          "ఎవరైనా", "sign-in అయిన ఫోన్",
          [_step("పైన ఎడమ వైపు మూడు గీతల మెనూ, తర్వాత సెట్టింగ్స్ నొక్కండి. భాష నొక్కి తెలుగు ఎంచుకోండి.",
                 "Tap Menu at the top left, then Language, and choose Telugu.", "askodoxHeaderMenu"),
           _step("Home లో కింద చాట్ బాక్స్, పైన బొమ్మలు తెలుగులో ఉన్నాయో చూడండి.",
                 "Check that the chat box and the tiles on Home are in Telugu.", "askodoxComposerField"),
           _step("ఏవైనా మూడు పేజీలు తెరిచి చూడండి. పూర్తి English వాక్యం కనపడితే ఇలా కాదు నొక్కి ఆ పేజీ పేరు చెప్పండి.",
                 "Open any three pages. If a whole English sentence shows, tap Not like this and say the page name.")],
          ["చాట్ బాక్స్‌లో మీకు ఏమి కావాలో చెప్పండి అని ఉండాలి.",
           "Home బొమ్మలు నా డబ్బు, కట్టాల్సినవి, దగ్గర షాపులు.",
           "UPI, OTP, AI లాంటి పదాలు English లో ఉండొచ్చు, అవి సరి."],
          ["The chat box says what do you need, in Telugu.", "Home tiles are in Telugu.",
           "Words like UPI, OTP, AI may stay in English."]),
    _test(4, "Home చాట్‌లో టైప్ చేసి ప్రశ్న అడగడం", "Ask a typed question in Home chat",
          "ASKODOX లో ముఖ్యమైనది చాట్. జవాబు ఆలస్యమైతే కస్టమర్ Google కి వెళ్తాడు. సెకన్లు సర్వర్ లాగ్స్‌లో తనంతట తానే నోట్ అవుతాయి.",
          "Chat is the heart of ASKODOX. The seconds are noted by themselves in the server logs.",
          "ఎవరైనా", "మంచి ఇంటర్నెట్",
          [_step("చాట్ బాక్స్‌లో ఇది టైప్ చేయండి: పనీర్ ఫ్రిజ్‌లో ఎన్ని రోజులు నిలుస్తుంది? తర్వాత కుడి వైపు గుండ్రటి పైకి బాణం బటన్ నొక్కండి. Enter నొక్కితే పంపదు.",
                 "Type: how many days does paneer keep in the fridge? Then tap the round up-arrow. Enter only adds a line.",
                 "askodoxComposerField"),
           _step("ఇప్పుడు అడగండి: నా షాప్ కి మంచి పేరు 3 చెప్పు.", "Now ask: give three good names for my shop.",
                 "askodoxComposerField"),
           _step("ఇప్పుడు అడగండి: 100 రూపాయలకు 18 శాతం GST ఎంత?", "Now ask: what is 18 percent GST on 100 rupees?",
                 "askodoxComposerField")],
          ["మొదటి మాటలు 3 సెకన్లలో, పూర్తి జవాబు 10 సెకన్లలో.", "జవాబు తెలుగులో, ప్రశ్నకు సరిపోయేలా. GST జవాబు 18 రూపాయలు.",
           "టైప్ చేసి అడిగితే వాయిస్ రాదు, అది సరి.", "ఖాళీ జవాబు లేదా 30 సెకన్లకు పైగా అయితే Fail."],
          ["First words within 3 seconds, full answer within 10.", "Answer in Telugu and on the point; GST is 18 rupees.",
           "A typed question gets no voice; that is right.", "An empty answer or over 30 seconds is Fail."]),
    _test(5, "మైక్ నొక్కి మాట్లాడి అడగడం, జవాబు వాయిస్‌లో", "Ask by mic, answer in voice",
          "చాలామంది టైప్ చేయలేరు. మాట్లాడితే చాలు అనేదే ASKODOX బలం.",
          "Many cannot type; just talking is ASKODOX's strength.",
          "ఎవరైనా", "సౌండ్ పెంచండి, నిశ్శబ్దంగా ఉండే చోటు",
          [_step("చాట్ బాక్స్ పక్కన మైక్ ఒక్కసారి నొక్కండి. పట్టుకోకండి. అనుమతి అడిగితే While using the app నొక్కండి.",
                 "Tap the mic once, do not hold it. If asked, tap While using the app.", "askodoxComposerMic"),
           _step("చెప్పండి: ఇడ్లీ పిండి పులవకపోతే ఏం చేయాలి? చిన్నగా చెప్పు. మాట్లాడటం ఆపితే అదే ఆగుతుంది.",
                 "Say: what to do if idli batter does not ferment? keep it short. It stops when you stop talking.",
                 "askodoxComposerMic"),
           _step("ఇంకోసారి మైక్ నొక్కి చెప్పండి: Bluetooth speaker connect కాకపోతే ఏం చేయాలి?",
                 "Tap the mic again and say: what to do if the Bluetooth speaker does not connect?",
                 "askodoxComposerMic")],
          ["మీ మాటలు 3 సెకన్లలో రాతలో దాదాపు సరిగ్గా.", "జవాబు తెలుగులో, ఆడ గొంతు వాయిస్ 5 సెకన్లలో మొదలవ్వాలి.",
           "వాయిస్, రాత ఒకటే. గొంతు మారకూడదు, చివరి మాట కట్ కాకూడదు."],
          ["Your words appear in text within 3 seconds, nearly right.", "A Telugu answer and a female voice within 5 seconds.",
           "Voice and text match; no voice change, the last word not cut."]),
    _test(6, "నేను నుంచి నా బిజినెస్ కి మారడం", "Switch from Me to My Business",
          "ఒకే మనిషి ఇంట్లో కొనేవాడు, షాప్‌లో అమ్మేవాడు. రెండు డబ్బులు కలవకూడదు.",
          "One person buys at home and sells at the shop; the two must not mix.",
          "ఎవరైనా", "sign-in",
          [_step("పైన ఎడమ వైపు మూడు గీతల మెనూ నొక్కండి.", "Tap Menu at the top left.", "askodoxHeaderMenu"),
           _step("నా బిజినెస్ నొక్కండి. తర్వాత మెనూ మూసేయండి.", "Tap My Business, then close the menu.",
                 "askodoxMenuSide-sell"),
           _step("చాట్ బాక్స్‌లో + పక్కన ఉన్న ఆటో బటన్ నొక్కండి.", "Tap the Auto button beside + in the chat box.", "askodoxAgentPill"),
           _step("మళ్ళీ మెనూ తెరిచి నేను నొక్కండి.", "Open the menu again and tap Me.", "askodoxMenuSide-buy")],
          ["నా బిజినెస్ లో ఆటో బటన్ నొక్కితే షాప్, డబ్బు, స్టాఫ్ లాంటి పనులు కనిపించాలి.", "షాప్ లేకపోతే Home లో షాప్ మొదలుపెట్టే కార్డ్ వస్తుంది, అది సరి.",
           "నేను కి మారితే అదే బటన్‌లో నేను, డబ్బు, ఆర్డర్లు రావాలి."],
          ["On My Business the Auto button lists Shop, Money, Staff and more.", "Without a shop, Home shows the start-your-shop card; that is right.",
           "Back on Me the same button lists Me, Money, Orders."]),
    _test(7, "మొదటిసారి టెస్ట్ షాప్ తయారు చేయడం", "Create the first test shop",
          "కొత్త షాప్ ఓనర్ మొదట చేసే పని. 1 నిమిషంలో పూర్తవ్వాలి.",
          "The first thing a new shop owner does; it must finish within a minute.",
          "ఓనర్ లేదా ఓనర్ చెప్పిన స్టాఫ్", "ఒక నంబర్‌కి ఒకే టెస్ట్ షాప్",
          [_step("మెనూలో నా బిజినెస్ నొక్కి, మెనూ మూసేయండి.", "In the menu tap My Business, then close the menu.",
                 "askodoxMenuSide-sell"),
           _step("షాప్ పేరు బాక్స్‌లో రాయండి: టెస్ట్ షాప్, మీ పేరు.", "In Shop name write: Test shop, your name.",
                 "askodoxShopSetupName"),
           _step("రాష్ట్రం ఎంచుకుని, ఏ రకం షాప్ లో కిరాణా నొక్కండి.", "Pick the state and tap Kirana as the shop kind.",
                 "askodoxShopSetupState"),
           _step("ఇది వాడతాను నొక్కండి.", "Tap I will use this.", "askodoxShopSetupStart")],
          ["కిరాణా కిట్ లో బిల్లు, బాకీ గుర్తు, పేమెంట్ సౌండ్ కనపడాలి.", "5 సెకన్లలో షాప్ తయారవ్వాలి; ఆటో బటన్‌లో షాప్ పేజీలు రావాలి.",
           "షాప్ సేవ్ కాలేదు అని వస్తే Fail."],
          ["The kirana kit shows bill, dues reminder, payment sound.", "The shop is ready within 5 seconds.",
           "Shop not saved is Fail."]),
    _test(8, "ఐటమ్ add చేయడం, టైప్ చేసి + ఫోటోతో", "Add items, typed and by photo",
          "ఐటమ్స్ లేకపోతే బిల్లు వేయలేరు. ఫోటో తీస్తే పేరు, రేటు ASKODOX నే నింపాలి.",
          "No items, no bills; a photo should fill names and prices by itself.",
          "టెస్ట్ షాప్ ఓనర్", "ధరలు రాసి ఉన్న కాగితం లేదా బోర్డు",
          [_step("చాట్ బాక్స్‌లో ఆటో బటన్ నొక్కి, షాప్ నొక్కండి.", "Tap the Auto button in the chat box, then Shop.",
                 "askodoxAgentPill"),
           _step("లోపల ఐటమ్స్ లిస్ట్ నొక్కండి.", "Inside tap Items list.",
                 "askodoxAgentPage-s.menu"),
           _step("కింద ఐటమ్స్ చేర్చు నొక్కండి.", "Tap Add items at the bottom.", "askodoxDeskMenuStepsAdd"),
           _step("బాక్స్‌లో ఒక్కో లైన్‌కి ఒక ఐటమ్ రాయండి: సర్ఫ్ ప్యాకెట్ 10, పార్లే బిస్కెట్ 5. తర్వాత చూడండి నొక్కండి.",
                 "Write one item a line: Surf packet 10, Parle biscuit 5. Then tap Check.", "askodoxDeskMenuStepsText"),
           _step("రెండు ఐటమ్స్ సరిగ్గా ఉంటే మెనూలో సేవ్ నొక్కండి.", "If both are right tap Save to menu.",
                 "askodoxDeskMenuStepsSave"),
           _step("ఇప్పుడు ఫోటో: పైన కుడి వైపు మూడు చుక్కలు, ఫోటోతో, తర్వాత చేర్చు టాబ్‌లో ఫోటో తీయి. ధరల కాగితం ఫోటో తీయండి.",
                 "Now by photo: the three dots at the top right, With photo, then Take photo in the Add tab.")],
          ["టైప్ చేసినవి మెనూలో సేవ్ అయింది అని వచ్చి లిస్ట్‌లో సరైన పేరు, రేటుతో ఉండాలి.",
           "ఫోటో 30 సెకన్లలో చదవాలి, ఫోటోలో ఉన్న పేర్లు, రేట్లే రావాలి.", "సేవ్ ముందు ఏదీ సేవ్ అవ్వకూడదు."],
          ["Typed items save with the right name and price.", "The photo is read within 30 seconds with its own names and prices.",
           "Nothing is saved before Save."]),
    _test(9, "క్యాష్ బిల్లు, WhatsApp లో షేర్", "Cash bill, share on WhatsApp",
          "షాప్‌లో రోజూ ఎక్కువగా చేసే పని బిల్లు. 3 నొక్కుల్లో అయిపోవాలి.",
          "The bill is the most common shop job; three taps.",
          "ఎవరైనా, టెస్ట్ షాప్‌లో", "ASKODOX వాడని WhatsApp నంబర్ ఉన్న రెండో ఫోన్",
          [_step("చాట్ బాక్స్‌లో ఆటో బటన్, షాప్, తర్వాత బిల్లు చేయి నొక్కండి.", "In the chat box tap Auto, Shop, then Make a bill.",
                 "askodoxAgentPill"),
           _step("ఒక ఐటమ్ బొమ్మ రెండు సార్లు, ఇంకోటి ఒకసారి నొక్కండి. తర్వాత కింద తర్వాత బటన్ నొక్కండి.",
                 "Tap one item twice and another once, then tap Next.", "askodoxBillStepsNext"),
           _step("క్యాష్ నొక్కండి.", "Tap Cash.", "askodoxBillPayCash"),
           _step("WhatsApp కి నొక్కి, రెండో ఫోన్ నంబర్ టైప్ చేసి పంపు నొక్కండి. WhatsApp లో Send నొక్కండి.",
                 "Tap To WhatsApp, type the second phone's number, tap Send, then Send in WhatsApp.",
                 "askodoxBillStepsSend")],
          ["మొత్తం సరిగ్గా లెక్క: 10 x 2 + 5 = 25 రూపాయలు.", "క్యాష్ నొక్కిన 3 సెకన్లలో బిల్లు నంబర్‌తో పేజీ.",
           "WhatsApp లో షాప్ పేరు, ఐటమ్స్, మొత్తం, బిల్లు లింక్ ఉండాలి; లింక్ తెరిస్తే బిల్లు పేజీ."],
          ["The total adds up: 10 x 2 + 5 = 25 rupees.", "The bill number page within 3 seconds of Cash.",
           "WhatsApp has the shop name, items, total and a bill link that opens."]),
    _test(10, "పేమెంట్ వాయిస్ ఆన్, ₹1 UPI పంపితే వాయిస్", "Payment voice on, ₹1 UPI is spoken",
          "డబ్బు వచ్చిందా అని ఫోన్ చూడాల్సిన పని ఉండకూడదు, ఫోనే చెప్పాలి.",
          "Nobody should have to look at the phone; the phone says it.",
          "ఫోన్ ఎవరిదో వాళ్ళు", "PhonePe లేదా Google Pay, ₹1 పంపే రెండో ఫోన్",
          [_step("మెనూలో నేను నొక్కి, సెట్టింగ్స్, తర్వాత పేమెంట్ వాయిస్ నొక్కండి.", "In the menu tap Me, Settings, then Payment voice.",
                 "askodoxSetup-b.voice"),
           _step("కిందకి వచ్చి భాష, పేరు, ఖాతా పేరు చెప్పాలా నొక్కండి.", "Scroll down and tap Language, say names, account names.",
                 "askodoxPaymentVoiceMore"),
           _step("అన్నీ ఆన్ చేయి నొక్కండి. తెరుచుకునే లిస్ట్‌లో ASKODOX ఆన్ చేసి, Allow నొక్కి వెనక్కి రండి.",
                 "Tap Turn all on, switch ASKODOX on in the list, tap Allow and come back.", "askodoxMineQuickOn"),
           _step("టెస్ట్ నొక్కి టెస్ట్ వాయిస్ వినండి.", "Tap Test and listen.", "askodoxMineQuickTest"),
           _step("రెండో ఫోన్ నుంచి ఈ ఫోన్ UPI కి ఒక రూపాయి పంపండి. యాప్ తెరిచే ఉంచండి.",
                 "Send one rupee from the second phone to this phone's UPI. Keep the app open."),
           _step("ఇప్పుడు యాప్ మూసి, స్క్రీన్ లాక్ చేసి, మళ్ళీ ఒక రూపాయి పంపండి.",
                 "Now close the app, lock the screen and send one rupee again.")],
          ["టెస్ట్ వాయిస్ తెలుగులో వినపడాలి.", "రూపాయి వచ్చిన 10 సెకన్లలో పంపిన వాళ్ళ పేరు, ఒక్క రూపాయి వచ్చింది అని చెప్పాలి.",
           "ఒక పేమెంట్‌కి ఒక్కసారే చెప్పాలి. ఖాతా నంబర్ చెప్పకూడదు.", "యాప్ మూసి ఉన్నా చెప్పాలి."],
          ["The test voice speaks in Telugu.", "Within 10 seconds it says the payer's name and one rupee came.",
           "One payment is said once; no account number.", "It speaks even with the app closed."]),
]

BATCHES: list[dict[str, Any]] = [
    {"id": "1", "title_te": "Batch 1 — బేసిక్స్ (టెస్ట్ 1-10)", "title_en": "Batch 1 — basics (tests 1-10)",
     "build": "1920", "tests": BATCH_1},
]


def scripts() -> dict[str, Any]:
    return {"version": SCRIPTS_VERSION, "batches": BATCHES}


def batch(batch_id: str) -> dict[str, Any] | None:
    return next((b for b in BATCHES if b["id"] == str(batch_id)), None)


def _clean(text: Any, limit: int = 120) -> str:
    return mask_sensitive(str(text or "").strip())[:limit]


def clean_result(raw: dict[str, Any], test_numbers: set[int]) -> dict[str, Any] | None:
    try:
        no = int(raw.get("no"))
    except (TypeError, ValueError):
        return None
    result = str(raw.get("result") or "").strip().lower()
    if no not in test_numbers or result not in RESULTS:
        return None
    try:
        seconds = max(0, min(int(raw.get("seconds") or 0), 24 * 3600))
    except (TypeError, ValueError):
        seconds = 0
    notes = []
    for note in (raw.get("notes") if isinstance(raw.get("notes"), list) else [])[:10]:
        note = note if isinstance(note, dict) else {"text": note}
        text = _clean(note.get("text"), MAX_NOTE_CHARS)
        if not text:
            continue
        try:
            step = max(0, min(int(note.get("step") or 0), 50))
        except (TypeError, ValueError):
            step = 0
        notes.append({"step": step, "text": text, "screen": _clean(note.get("screen")), "at": _clean(note.get("at"), 40)})
    return {"no": no, "result": result, "seconds": seconds, "notes": notes,
            "screen": _clean(raw.get("screen"), 120), "at": _clean(raw.get("at"), 40)}


@dataclass
class TestRunsStore:
    db_path: str

    def __post_init__(self) -> None:
        with self._connect() as conn:
            conn.execute("CREATE TABLE IF NOT EXISTS test_testers (phone_key TEXT PRIMARY KEY, name TEXT NOT NULL "
                         "DEFAULT '', level TEXT NOT NULL DEFAULT '', added_by TEXT NOT NULL DEFAULT '', "
                         "added_at TEXT NOT NULL)")
            conn.execute("CREATE TABLE IF NOT EXISTS test_runs (run_id TEXT PRIMARY KEY, user_ref TEXT NOT NULL, "
                         "batch TEXT NOT NULL, tester_name TEXT NOT NULL DEFAULT '', phone_model TEXT NOT NULL DEFAULT "
                         "'', android TEXT NOT NULL DEFAULT '', network TEXT NOT NULL DEFAULT '', app_version TEXT NOT "
                         "NULL DEFAULT '', started_at TEXT NOT NULL, updated_at TEXT NOT NULL)")
            conn.execute("CREATE TABLE IF NOT EXISTS test_run_results (run_id TEXT NOT NULL, test_no INTEGER NOT NULL, "
                         "result TEXT NOT NULL, seconds INTEGER NOT NULL DEFAULT 0, notes_json TEXT NOT NULL DEFAULT "
                         "'[]', screen TEXT NOT NULL DEFAULT '', at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL, "
                         "PRIMARY KEY (run_id, test_no))")

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=10)
        conn.row_factory = sqlite3.Row
        return conn

    # -------------------------------------------------------------- testers --
    def is_tester(self, app_user: str) -> bool:
        key = phone_key(app_user)
        if len(key) < 10:
            return False
        with self._connect() as conn:
            return conn.execute("SELECT 1 FROM test_testers WHERE phone_key=?", (key,)).fetchone() is not None

    def add_tester(self, phone: str, *, name: str = "", level: str = "", added_by: str = "") -> dict[str, Any]:
        key = phone_key(phone)
        if len(key) < 10:
            raise ValueError("A 10-digit mobile number is needed")
        with self._connect() as conn:
            conn.execute("INSERT INTO test_testers(phone_key, name, level, added_by, added_at) VALUES(?,?,?,?,?) "
                         "ON CONFLICT(phone_key) DO UPDATE SET name=excluded.name, level=excluded.level",
                         (key, _clean(name, 60), _clean(level, 20), _clean(added_by, 60), now().isoformat()))
        return self._tester_row({"phone_key": key, "name": _clean(name, 60), "level": _clean(level, 20)})

    def remove_tester(self, last4_or_key: str) -> bool:
        digits = "".join(ch for ch in str(last4_or_key) if ch.isdigit())
        with self._connect() as conn:
            if len(digits) >= 10:
                cur = conn.execute("DELETE FROM test_testers WHERE phone_key=?", (phone_key(digits),))
            else:
                rows = conn.execute("SELECT phone_key FROM test_testers WHERE phone_key LIKE ?",
                                    (f"%{digits}",)).fetchall() if len(digits) == 4 else []
                if len(rows) != 1:
                    return False
                cur = conn.execute("DELETE FROM test_testers WHERE phone_key=?", (rows[0]["phone_key"],))
        return cur.rowcount > 0

    @staticmethod
    def _tester_row(row: dict[str, Any]) -> dict[str, Any]:
        key = str(row.get("phone_key") or "")
        return {"last4": key[-4:], "name": row.get("name") or "", "level": row.get("level") or ""}

    def testers(self) -> list[dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute("SELECT * FROM test_testers ORDER BY added_at DESC").fetchall()
        return [self._tester_row(dict(r)) for r in rows]

    # ----------------------------------------------------------------- runs --
    def save(self, app_user: str, body: dict[str, Any], at: datetime | None = None) -> dict[str, Any]:
        moment = (at or now()).isoformat()
        run_id = "".join(ch for ch in str(body.get("run_id") or "") if ch.isalnum() or ch in "-_")[:40]
        found = batch(str(body.get("batch") or ""))
        if not run_id or found is None:
            raise ValueError("run_id and a known batch are needed")
        numbers = {int(t["no"]) for t in found["tests"]}
        ref = user_ref(app_user)
        with self._connect() as conn:
            owner = conn.execute("SELECT user_ref FROM test_runs WHERE run_id=?", (run_id,)).fetchone()
            if owner is not None and owner["user_ref"] != ref:
                raise PermissionError("This test run belongs to another phone")
            conn.execute(
                "INSERT INTO test_runs(run_id, user_ref, batch, tester_name, phone_model, android, network, app_version, "
                "started_at, updated_at) VALUES(?,?,?,?,?,?,?,?,?,?) ON CONFLICT(run_id) DO UPDATE SET "
                "tester_name=excluded.tester_name, phone_model=excluded.phone_model, android=excluded.android, "
                "network=excluded.network, app_version=excluded.app_version, updated_at=excluded.updated_at",
                (run_id, ref, found["id"], _clean(body.get("tester_name"), 60), _clean(body.get("phone_model"), 60),
                 _clean(body.get("android"), 20), _clean(body.get("network"), 20), _clean(body.get("app_version"), 40),
                 moment, moment))
            saved = 0
            for raw in list(body.get("results") or [])[:MAX_RESULTS_PER_CALL]:
                item = clean_result(raw, numbers) if isinstance(raw, dict) else None
                if item is None:
                    continue
                conn.execute(
                    "INSERT INTO test_run_results(run_id, test_no, result, seconds, notes_json, screen, at, updated_at) "
                    "VALUES(?,?,?,?,?,?,?,?) ON CONFLICT(run_id, test_no) DO UPDATE SET result=excluded.result, "
                    "seconds=excluded.seconds, notes_json=excluded.notes_json, screen=excluded.screen, at=excluded.at, "
                    "updated_at=excluded.updated_at",
                    (run_id, item["no"], item["result"], item["seconds"], json.dumps(item["notes"], ensure_ascii=False),
                     item["screen"], item["at"], moment))
                saved += 1
            conn.execute("DELETE FROM test_run_results WHERE run_id IN (SELECT run_id FROM test_runs WHERE updated_at < ?)",
                         ((now() - timedelta(days=RETENTION_DAYS)).isoformat(),))
            conn.execute("DELETE FROM test_runs WHERE updated_at < ?",
                         ((now() - timedelta(days=RETENTION_DAYS)).isoformat(),))
        return {"run_id": run_id, "saved": saved}

    def runs(self, *, days: int = 14) -> list[dict[str, Any]]:
        since = (now() - timedelta(days=max(1, min(int(days), RETENTION_DAYS)))).isoformat()
        with self._connect() as conn:
            rows = conn.execute("SELECT * FROM test_runs WHERE updated_at >= ? ORDER BY updated_at DESC LIMIT 200",
                                (since,)).fetchall()
            out = []
            for r in rows:
                counts = {k: 0 for k in RESULTS}
                for c in conn.execute("SELECT result, COUNT(*) n FROM test_run_results WHERE run_id=? GROUP BY result",
                                      (r["run_id"],)):
                    counts[c["result"]] = c["n"]
                out.append({**dict(r), "counts": counts})
        return out

    def run(self, run_id: str) -> dict[str, Any] | None:
        with self._connect() as conn:
            row = conn.execute("SELECT * FROM test_runs WHERE run_id=?", (run_id,)).fetchone()
            if row is None:
                return None
            results = [{**{k: r[k] for k in ("test_no", "result", "seconds", "screen", "at", "updated_at")},
                        "notes": json.loads(r["notes_json"] or "[]")}
                       for r in conn.execute("SELECT * FROM test_run_results WHERE run_id=? ORDER BY test_no",
                                             (run_id,))]
        found = batch(row["batch"]) or {"tests": []}
        titles = {int(t["no"]): t["title_te"] for t in found["tests"]}
        for item in results:
            item["title_te"] = titles.get(int(item["test_no"]), "")
        return {**dict(row), "results": results}
