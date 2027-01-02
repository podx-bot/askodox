"""What data ASKODOX takes, and why (owner 2026-12-01, DPDP Rules 2025 rule 3 "notice").

Owner rule: in the app only ONE short line where the data is asked for (`short`); the full details
(why, how long it is kept, who else sees it, what the person can do) live in the Privacy Center and the
privacy policy. This list is the ONE place for both, so the short line and the full details never drift.

Every line here must be TRUE of the code today. Change the code -> change the line in the same PR.
The app keeps a copy of the ids + short lines in `lib/features/privacy/domain/data_notes.dart`;
`tests/test_data_notices.py` fails when the two lists differ.
"""

from __future__ import annotations

from typing import Any, Dict, List

POLICY_URL = "https://askodox.com/privacy"

# id -> te / en for every field. Keep `short` to one line on a phone (<= 90 characters).
ITEMS: List[Dict[str, Any]] = [
    {
        "id": "phone",
        "title": {"en": "Mobile number", "te": "మొబైల్ నంబర్"},
        "short": {
            "en": "Your number is only for sign-in. We never show it to others without your OK.",
            "te": "మీ నంబర్ సైన్-ఇన్ కోసం మాత్రమే. మీ అనుమతి లేకుండా ఎవరికీ చూపించం.",
        },
        "why": {
            "en": "To send the sign-in code and to keep your account yours.",
            "te": "సైన్-ఇన్ కోడ్ పంపడానికి, మీ ఖాతా మీదే అని సరిచూడటానికి.",
        },
        "kept": {
            "en": "While your account exists. Deleting the account removes it; orders made with another person stay on record for them.",
            "te": "మీ ఖాతా ఉన్నంత కాలం. ఖాతా తొలగిస్తే తీసేస్తాం; ఇతరులతో చేసిన ఆర్డర్లు వారి రికార్డులో ఉంటాయి.",
        },
        "shared": {
            "en": "Shared only after you and the other person both accept a request.",
            "te": "మీరు, అవతలి వ్యక్తి ఇద్దరూ రిక్వెస్ట్‌కి సరే అన్నాకే పంచుకుంటాం.",
        },
    },
    {
        "id": "location",
        "title": {"en": "Location", "te": "లొకేషన్"},
        "short": {
            "en": "Location finds shops near you. Your exact spot is never shown, except your shop’s place.",
            "te": "దగ్గర షాపులు చూపడానికి లొకేషన్. మీ షాప్ చోటు తప్ప, మీ ఖచ్చితమైన చోటు ఎవరికీ చూపించం.",
        },
        "why": {
            "en": "To show nearby shops and services and to name your area. If you run a shop: to find where it stands, from the place you make its bills. We also count how many people use ASKODOX in each town: the town’s or state’s name alone, without who you are.",
            "te": "దగ్గరి షాపులు, సేవలు చూపడానికి, మీ ప్రాంతం పేరు చెప్పడానికి. మీకు షాప్ ఉంటే, మీరు బిల్లులు వేసే చోటును బట్టి షాప్ ఎక్కడ ఉందో తెలుసుకోవడానికి. ఏ ఊళ్ళో ఎంతమంది ASKODOX వాడుతున్నారో కూడా లెక్కపెడతాం: ఊరి పేరు మాత్రమే, మీరెవరో కాదు.",
        },
        "kept": {
            "en": "The place you choose is saved on this phone only. Once a month the phone tells us just its town’s (or state’s) name, without your name, number or account, and never the exact spot. You can clear it in the Privacy Center. Your shop’s place is kept with the shop until you take it off the map in Business details; if you have staff, their attendance goes on using it, seen only by your team.",
            "te": "మీరు ఎంచుకున్న చోటు ఈ ఫోన్‌లో మాత్రమే సేవ్ అవుతుంది. నెలకి ఒకసారి ఆ ఊరి పేరు మాత్రమే ఫోన్ మాకు చెప్తుంది; మీ పేరు, నంబర్, ఖాతా, ఖచ్చితమైన చోటు ఎప్పుడూ కాదు. ప్రైవసీ సెంటర్‌లో తీసేయొచ్చు. మీ షాప్ చోటు షాప్‌తో పాటు ఉంటుంది; బిజినెస్ వివరాల్లో మ్యాప్ నుంచి ఎప్పుడైనా తీసేయొచ్చు. స్టాఫ్ ఉంటే వాళ్ల హాజరుకు మాత్రం ఆ చోటు ఉంటుంది, మీ టీమ్‌కు మాత్రమే కనిపిస్తుంది.",
        },
        "shared": {
            "en": "Sellers see your area, never your exact location. Customers see where your shop stands: we tell you when it is put on the map, and a shop that may be a home is shown only after your yes.",
            "te": "అమ్మేవారికి మీ ప్రాంతం మాత్రమే, ఖచ్చితమైన లొకేషన్ కాదు. మీ షాప్ చోటు కస్టమర్లకు కనిపిస్తుంది: మ్యాప్‌లో పెట్టినప్పుడు మీకు చెప్తాం; ఇల్లు అయ్యే అవకాశం ఉన్న షాప్ అయితే మీరు అవును అన్నాకే చూపిస్తాం.",
        },
    },
    {
        "id": "voice",
        "title": {"en": "Voice (mic)", "te": "మాట (మైక్)"},
        "short": {
            "en": "Your voice is only turned into text. ASKODOX does not keep the audio.",
            "te": "మీ మాటను టెక్స్ట్‌గా మార్చడానికి మాత్రమే. ఆడియోను ASKODOX దాచదు.",
        },
        "why": {
            "en": "So you can speak instead of typing.",
            "te": "టైప్ చేయకుండా మాట్లాడి చెప్పడానికి.",
        },
        "kept": {
            "en": "The audio is not saved by ASKODOX. The text becomes part of your chat history until you delete it.",
            "te": "ఆడియోను ASKODOX సేవ్ చేయదు. టెక్స్ట్ మీ చాట్ చరిత్రలో ఉంటుంది, మీరు తొలగించే వరకు.",
        },
        "shared": {
            "en": "The audio goes to our speech-to-text provider only to convert it.",
            "te": "టెక్స్ట్‌గా మార్చడానికి మాత్రమే ఆడియో మా స్పీచ్-టు-టెక్స్ట్ సర్వీస్‌కు వెళ్తుంది.",
        },
    },
    {
        "id": "chats",
        "title": {"en": "Chats and questions", "te": "చాట్‌లు, ప్రశ్నలు"},
        "short": {
            "en": "Your chats help answer you. You can download or delete them any time.",
            "te": "మీ చాట్‌లు మీకు జవాబు ఇవ్వడానికే. ఎప్పుడైనా డౌన్‌లోడ్ లేదా తొలగించవచ్చు.",
        },
        "why": {
            "en": "To answer your questions and remember what you asked earlier (only if you allow it).",
            "te": "మీ ప్రశ్నలకు జవాబు ఇవ్వడానికి, ముందు అడిగింది గుర్తుంచుకోవడానికి (మీరు అనుమతిస్తేనే).",
        },
        "kept": {
            "en": "Until you delete them or your account.",
            "te": "మీరు వాటిని లేదా మీ ఖాతాను తొలగించే వరకు.",
        },
        "shared": {
            "en": "Your words go to our AI providers (some run outside India) only to make the answer.",
            "te": "జవాబు తయారు చేయడానికి మాత్రమే మీ మాటలు మా AI సర్వీసులకు (కొన్ని భారతదేశం బయట) వెళ్తాయి.",
        },
    },
    {
        "id": "payments",
        "title": {"en": "Payment messages", "te": "పేమెంట్ మెసేజ్‌లు"},
        "short": {
            "en": "Payment messages are read on your phone. Only speaking and shop-count details leave it.",
            "te": "పేమెంట్ మెసేజ్‌లు ఫోన్‌లోనే చదువుతాం. పలకడానికి, షాప్ లెక్కకి కావాల్సిన వివరాలే బయటకి వెళ్తాయి.",
        },
        "why": {
            "en": "To say aloud when money comes in or goes out, and to count your day.",
            "te": "డబ్బు వచ్చినప్పుడు, వెళ్ళినప్పుడు గట్టిగా చెప్పడానికి, రోజు లెక్క వేయడానికి.",
        },
        "kept": {
            "en": "Your own payment rows stay on this phone. A shop's payments are kept for that shop's people.",
            "te": "మీ పేమెంట్ వరుసలు ఈ ఫోన్‌లోనే ఉంటాయి. షాప్ పేమెంట్లు ఆ షాప్ వారి కోసం ఉంటాయి.",
        },
        "shared": {
            "en": ("Only with people the shop owner chose to hear the payment sound. The words to be spoken "
                   "(name, amount) go to our voice provider to be turned into sound."),
            "te": ("షాప్ ఓనర్ ఎంచుకున్న వారికి మాత్రమే పేమెంట్ సౌండ్ వినిపిస్తుంది. పలికే మాటలు (పేరు, మొత్తం) "
                   "వాయిస్‌గా మార్చడానికి మా వాయిస్ కంపెనీకి వెళ్తాయి."),
        },
    },
    {
        "id": "photos",
        "title": {"en": "Photos and papers", "te": "ఫోటోలు, పేపర్లు"},
        "short": {
            "en": "Photos are read only for the job you asked. Bills & warranty papers stay on your phone.",
            "te": "మీరు అడిగిన పనికే ఫోటో చదువుతాం. బిల్లులు, వారంటీ పేపర్లు మీ ఫోన్‌లోనే.",
        },
        "why": {
            "en": "To read a bill, an item or a paper you share.",
            "te": "మీరు పంపిన బిల్, ఐటెమ్ లేదా పేపర్ చదవడానికి.",
        },
        "kept": {
            "en": "Bills & warranty papers are kept on this phone only. Item photos you add to your shop stay with your shop.",
            "te": "బిల్లులు, వారంటీ పేపర్లు ఈ ఫోన్‌లో మాత్రమే. షాప్‌కు పెట్టిన ఐటెమ్ ఫోటోలు షాప్‌తో ఉంటాయి.",
        },
        "shared": {
            "en": "A photo goes to our AI reader only to read it.",
            "te": "చదవడానికి మాత్రమే ఫోటో మా AI రీడర్‌కు వెళ్తుంది.",
        },
    },
    {
        # QR print (owner 2026-12-13, design docs/designs/qr-print section 15.11)
        "id": "print_files",
        "title": {"en": "Files you send to print", "te": "ప్రింట్‌కి పంపే ఫైళ్ళు"},
        "short": {
            "en": "Only for the shop to print. Gone 2 hours after you get it, or in 24 hours.",
            "te": "ఫైల్ షాప్ ప్రింట్ కోసమే. ASKODOX లో: ఇచ్చేసిన 2 గంటల్లో, లేదా 24 గంటల్లో తీసేస్తాం. AI చదవదు, ఎవరికీ ఇవ్వం. "
                  "షాప్ తన ఫోన్ / కంప్యూటర్‌లో సేవ్ చేసిన కాపీ షాప్ బాధ్యత.",
        },
        "why": {
            "en": "So the shop you chose can print it.",
            "te": "మీరు ఎంచుకున్న షాప్ ప్రింట్ చేయడానికి.",
        },
        "kept": {
            "en": "Locked (encrypted) on our server: an unsent file 1 hour, then 2 hours after you get the prints, "
                  "24 hours at most; at once when the order is cancelled. A copy the shop saves is the shop's.",
            "te": "మా సర్వర్‌లో లాక్ చేసి ఉంచుతాం: పంపని ఫైల్ 1 గంట, ప్రింట్ తీసుకున్న 2 గంటల తర్వాత, గరిష్ఠం 24 గంటలు; "
                  "ఆర్డర్ రద్దు అయితే వెంటనే. షాప్ సేవ్ చేసిన కాపీ షాప్ బాధ్యత.",
        },
        "shared": {
            "en": "Only the shop you sent it to. No AI reads it.",
            "te": "మీరు పంపిన షాప్‌కి మాత్రమే. AI చదవదు.",
        },
    },
]

# How long each kind of data is kept (owner 2026-12-01, DPDP rule 8). Every number here is the one the code uses --
# change the code and this list together (tests/test_data_notices.py reads the constants).
RETENTION: List[Dict[str, Any]] = [
    {"id": "ride_safety", "days": 7, "en": "Rides: trip points 24 hours; if SOS was pressed, that ride's points and the SOS record 7 days; a shared ride link stops an hour after the ride ends; cancel-fee records until paid or let go, removed with your account.",
     "te": "రైడ్‌లు: ట్రిప్ పాయింట్లు 24 గంటలు; SOS నొక్కితే ఆ రైడ్ పాయింట్లు, SOS రికార్డు 7 రోజులు; పంపిన రైడ్ లింక్ రైడ్ అయ్యాక గంటకి ఆగుతుంది; రద్దు ఫీజు రికార్డులు ఇచ్చే వరకు లేదా వదిలేసే వరకు, అకౌంట్‌తో పాటు తొలగిస్తాం."},
    {"id": "flow_progress", "days": 180, "en": "Setup reminders (which step is left): 180 days after the setup ends.",
     "te": "సెటప్ గుర్తులు (ఏ స్టెప్ మిగిలింది): సెటప్ అయిపోయాక 180 రోజులు."},
    {"id": "company_reports", "days": 180, "en": "ASKODOX's own nightly work reports: counts, and which shop our team should help (no customer's name, number or words): 180 days, removed earlier with the shop owner's account.",
     "te": "ASKODOX సొంత రాత్రి రిపోర్టులు: లెక్కలు, మా టీమ్ ఏ షాపుకి సాయం చేయాలి అన్నది (కస్టమర్ పేరు, నంబర్, మాటలు ఉండవు): 180 రోజులు; షాపు ఓనర్ అకౌంట్ తొలగిస్తే ముందే పోతాయి."},
    {"id": "prepared_offers", "days": 90, "en": "What ASKODOX offered to keep for you in the chat (a reminder, a warranty, a list) and whether you wanted it: 90 days, so it is not offered again; removed with the account. The reminders themselves stay until you stop them. A warranty stays on your phone only.",
     "te": "చాట్‌లో మీ కోసం ఏది ఉంచనా అని అడిగాం (గుర్తు, వారంటీ, లిస్ట్), మీరు కావాలన్నారా లేదా: 90 రోజులు, మళ్ళీ అదే అడగకుండా; అకౌంట్‌తో పాటు తొలగిస్తాం. గుర్తులు మీరు వద్దనే వరకు ఉంటాయి. వారంటీ మీ ఫోన్‌లోనే ఉంటుంది."},
    {"id": "runs_out", "days": 400, "en": "A shop you buy from may see, from its own bills, about when what you bought will run out, and send you a message from its own WhatsApp; the message never names what you bought. How many days it lasts: 400 days; the day a message was made: 180 days; both go with your account. If you say you do not want such messages, a mark without your number stays, so that they do not begin again.",
     "te": "మీరు కొనే షాపు, తన సొంత బిల్లుల నుంచి, మీరు కొన్నవి ఎప్పుడు అయిపోవచ్చో చూసి తన WhatsApp నుంచి మెసేజ్ పంపొచ్చు; మీరు ఏం కొన్నారో ఆ మెసేజ్‌లో ఉండదు. ఎన్ని రోజులకి సరిపోతుందో: 400 రోజులు; మెసేజ్ సిద్ధం చేసిన రోజు: 180 రోజులు; రెండూ మీ అకౌంట్‌తో పాటు పోతాయి. ఇలాంటి మెసేజ్‌లు వద్దంటే, మళ్ళీ మొదలవకుండా మీ నంబర్ లేని ఒక గుర్తు మాత్రం ఉంటుంది."},
    {"id": "answer_checks", "days": 14, "en": "Our own staff and testers only: chat questions and answers, without numbers that identify anyone, kept to check that the AI answered right: 14 days; removed with the account.",
     "te": "మా స్టాఫ్, టెస్టర్లకు మాత్రమే: AI సరిగా చెప్పిందా అని చూడటానికి చాట్ ప్రశ్న, జవాబు (ఎవరిదో తెలిపే నంబర్లు లేకుండా): 14 రోజులు; అకౌంట్‌తో పాటు తొలగిస్తాం."},
    {"id": "answer_again", "days": 180, "en": "Our own staff and testers only: a question the AI once answered wrong, with the talk before it (without numbers that identify anyone), asked again to see that the mistake stays repaired: 180 days; removed with the account.",
     "te": "మా స్టాఫ్, టెస్టర్లకు మాత్రమే: AI ఒకసారి తప్పు చెప్పిన ప్రశ్న, దాని ముందు మాటలు (ఎవరిదో తెలిపే నంబర్లు లేకుండా), ఆ తప్పు మళ్లీ రాలేదని అడిగి చూడటానికి: 180 రోజులు; అకౌంట్‌తో పాటు తొలగిస్తాం."},
    {"id": "talk_days", "days": 7, "en": "How many AI answers you had each day from shops (a count, no words): 7 days. We also keep a code, without its number, that shows a shop had its free trial.",
     "te": "షాపుల AI నుంచి రోజుకి ఎన్ని జవాబులు వచ్చాయి (లెక్క మాత్రమే, మాటలు కాదు): 7 రోజులు. ఒక షాపు ఫ్రీ ట్రయల్ వాడిందని నంబర్ లేకుండా ఒక కోడ్‌గా ఉంచుతాం."},
    {"id": "offer_notices", "days": 180, "en": "Offer notifications: the offer, who it reached and whether they opened it (the sender sees only counts, never names): 180 days; the picture 60 days.",
     "te": "ఆఫర్ నోటిఫికేషన్లు: ఆఫర్, ఎవరికి చేరింది, తెరిచారా లేదా (పంపినవాళ్ళకి సంఖ్యలు మాత్రమే, పేర్లు కనిపించవు): 180 రోజులు; బొమ్మ 60 రోజులు."},
    {"id": "visit_estimates", "days": 180, "en": "Work at home (testers only for now): what the worker found, what it costs and your yes or no, so both see the same: 180 days; removed with your account.",
     "te": "ఇంటి దగ్గర పని (ప్రస్తుతం టెస్టర్లకు మాత్రమే): వచ్చినవాళ్ళు ఏం చూశారు, ఎంత అవుతుంది, మీ అవును / కాదు, ఇద్దరికీ ఒకే లెక్క కనిపించడానికి: 180 రోజులు; అకౌంట్‌తో పాటు తొలగిస్తాం."},
    {"id": "change_money", "days": 180, "en": "Cash at the door: the bill, the amount you gave and the change that came back, so both sides see the same: 180 days.",
     "te": "తలుపు దగ్గర క్యాష్: బిల్లు, మీరు ఇచ్చింది, తిరిగి వచ్చిన చిల్లర, ఇద్దరికీ ఒకే లెక్క కనిపించడానికి: 180 రోజులు."},
    {"id": "fair_photos", "days": 90, "en": "Order trouble (late, broken ...): the photo you took 90 days; what you said and where 400 days. The amount taken off stays with the bill.",
     "te": "ఆర్డర్ సమస్య (ఆలస్యం, పగిలింది ...): మీరు తీసిన ఫోటో 90 రోజులు; మీరు చెప్పింది, ఎక్కడ అన్నది 400 రోజులు. తగ్గించిన మొత్తం బిల్లుతో ఉంటుంది."},
    {"id": "order_care", "days": 180, "en": "Help with an order that went wrong: your complaint with its ticket number, what you told us in your own words, when, and what came of it, 180 days after it is settled. Its copy opens only with its own link, which you get. Your words and the copy go with your account; the ticket number and its dates stay.",
     "te": "ఆర్డర్ సమస్యకి సాయం: టికెట్ నంబర్‌తో మీ ఫిర్యాదు, మీరు మీ మాటల్లో చెప్పింది, ఎప్పుడు, ఏం తేలిందో, సమస్య తీరిన తర్వాత 180 రోజులు. దాని కాపీ మీకు ఇచ్చిన లింక్‌తోనే తెరుచుకుంటుంది. అకౌంట్ తీసేస్తే మీ మాటలు, కాపీ పోతాయి; టికెట్ నంబర్, తేదీలు ఉంటాయి."},
    {"id": "account", "en": "Account, profile, chats, memory: until you delete them or your account.",
     "te": "ఖాతా, ప్రొఫైల్, చాట్‌లు, మెమరీ: మీరు తొలగించే వరకు."},
    {"id": "payment_events", "days": 90, "en": "Shop payment-sound records: 90 days, then deleted.",
     "te": "షాప్ పేమెంట్ సౌండ్ రికార్డులు: 90 రోజులు, తర్వాత తొలగిస్తాం."},
    {"id": "attendance_photos", "days": 90, "en": "Staff attendance photos: 90 days, then deleted.",
     "te": "సిబ్బంది హాజరు ఫోటోలు: 90 రోజులు, తర్వాత తొలగిస్తాం."},
    {"id": "app_records", "days": 400, "en": "What was searched and opened in the app, how often AI worked for you, offers shown to you: counts and notes without any bill or amount, 400 days; changes to a listing or video 365 days.",
     "te": "యాప్ లో ఏం వెతికారు, ఏం తెరిచారు, మీ కోసం AI ఎన్నిసార్లు పని చేసింది, మీకు చూపించిన ఆఫర్లు: బిల్లు, డబ్బు లేని లెక్కలు మాత్రమే, 400 రోజులు; మీరు పెట్టిన వస్తువు, వీడియోలో మార్పులు 365 రోజులు."},
    {"id": "sent_notes", "days": 180, "en": "Which notifications and reminders came to you (so that none comes twice), calls inside the app (who and when, never the talk), your requests passed to shops, searches that found nothing: 180 days.",
     "te": "మీకు వచ్చిన నోటిఫికేషన్లు, గుర్తు చేసినవి (ఒకటే రెండుసార్లు రాకుండా), యాప్ లోపల కాల్స్ (ఎవరు, ఎప్పుడు; మాటలు కాదు), షాపులకి పంపిన మీ అడిగినవి, దొరకని వెతుకులాటలు: 180 రోజులు."},
    {"id": "old_notifications", "days": 90, "en": "Old lines in your notifications list, words in the talk rooms, messages written to our WhatsApp number, which delivery person was asked for a trip: 90 days.",
     "te": "నోటిఫికేషన్ల లిస్ట్ లో పాతవి, మాట్లాడే గదుల్లో మాటలు, మా WhatsApp నంబర్ కి రాసినవి, ట్రిప్ కోసం ఏ డెలివరీ వ్యక్తిని అడిగాం అన్నది: 90 రోజులు."},
    {"id": "ask_links", "days": 30, "en": "AI links you send to somebody: what both of you wrote is removed 30 days after the link ends.",
     "te": "మీరు ఎవరికైనా పంపిన AI లింక్: ఇద్దరూ రాసినవి లింక్ అయిపోయిన 30 రోజులకి తీసేస్తాం."},
    {"id": "order_photos", "days": 90, "en": "Photos of goods given back: 90 days; the photo the shop takes of your packed order: 30 days.",
     "te": "తిరిగి ఇచ్చిన వస్తువుల ఫోటోలు: 90 రోజులు; ప్యాక్ చేసిన మీ ఆర్డర్ ఫోటో: 30 రోజులు."},
    {"id": "server_errors", "days": 30, "en": "When a page of ours fails: which page and what kind of failure (never who, never what was typed): 30 days.",
     "te": "మా పేజీ పని చేయకపోతే: ఏ పేజీ, ఏం తప్పు అన్నది మాత్రమే (ఎవరు, ఏం రాశారు అన్నది ఉండదు): 30 రోజులు."},
    {"id": "videos", "en": "Videos you put into the app: until you take them off or delete your account; then the files go too.",
     "te": "మీరు యాప్ లో పెట్టిన వీడియోలు: మీరు తీసేసే వరకు లేదా అకౌంట్ తొలగించే వరకు; తర్వాత ఆ ఫైల్స్ కూడా పోతాయి."},
    {"id": "item_reels", "days": 30, "en": "The short video of an item, cut from your shop's video: as long as you sell the item; 30 days after you take the item off, or when you delete your account, the file goes too.",
     "te": "షాప్ వీడియో నుండి తీసిన ఒక్కో ఐటెమ్ చిన్న వీడియో: ఆ ఐటెమ్ అమ్ముతున్నంత వరకు; ఐటెమ్ తీసేసిన 30 రోజులకు, లేదా అకౌంట్ తొలగించినప్పుడు, ఆ ఫైల్ కూడా పోతుంది."},
    {"id": "item_turns", "days": 30, "en": "The pictures of an item from all sides, made from the video you filmed round it (the video itself is not kept): as long as you sell the item; 30 days after you take the item off, or when you delete your account, they go too.",
     "te": "ఐటెమ్ చుట్టూ మీరు తీసిన వీడియో నుండి వచ్చిన అన్ని వైపుల ఫోటోలు (ఆ వీడియో ఉంచం): ఆ ఐటెమ్ అమ్ముతున్నంత వరకు; ఐటెమ్ తీసేసిన 30 రోజులకు, లేదా అకౌంట్ తొలగించినప్పుడు, అవి కూడా పోతాయి."},
    {"id": "answer_library", "days": 30, "en": "General answers kept for reuse (no personal details): 30 days.",
     "te": "మళ్ళీ వాడటానికి ఉంచే సాధారణ జవాబులు (వ్యక్తిగత వివరాలు లేవు): 30 రోజులు."},
    {"id": "backups", "days": 30, "en": "Encrypted backup copies: the one of each night 30 days, the ones in between 2 days, then removed.",
     "te": "ఎన్‌క్రిప్ట్ చేసిన బ్యాకప్ కాపీలు: ప్రతి రాత్రిది 30 రోజులు, మధ్యలో తీసినవి 2 రోజులు, తర్వాత తీసేస్తాం."},
    {"id": "photo_video", "en": "Photos you ask to make into a video, and that video: 24 hours, then deleted.",
     "te": "వీడియో చేయమని పంపిన ఫోటోలు, ఆ వీడియో: 24 గంటలు, తర్వాత తొలగిస్తాం."},
    {"id": "eye_reports", "en": "Eye reports: only the page and what went wrong (never a picture of the screen, what you typed, your number or name); 90 days.",
     "te": "కన్ను రిపోర్టులు: ఏ పేజీలో ఏం తప్పు జరిగిందో మాత్రమే (స్క్రీన్ ఫోటో, మీరు టైప్ చేసింది, మీ నంబర్ / పేరు ఎప్పుడూ కాదు); 90 రోజులు."},
    {"id": "mentor", "en": "Mentor advice and your yes / no: the last 60 answers, removed with your account or when you ask.",
     "te": "Mentor సలహాలు, మీ అవును / కాదు: చివరి 60 జవాబులు; మీరు అడిగినప్పుడు లేదా అకౌంట్‌తో పాటు తొలగిస్తాం."},
    {"id": "reel_machine", "en": "Auto reels: a reel waits a day for your yes, then it is deleted; photos you add to a reel plan stay until you stop the plan or delete your account.",
     "te": "ఆటో రీల్స్: రీల్ మీ అవును కోసం ఒక రోజు ఉంటుంది, తర్వాత తొలగిస్తాం; రీల్ ప్లాన్‌కి పెట్టిన ఫోటోలు ప్లాన్ ఆపే వరకు లేదా అకౌంట్ తొలగించే వరకు."},
    {"id": "paymail", "en": "ASKODOX payment mail: the mail itself is never kept; bank, amount, reference and whether it was real are kept 30 days; the bank's sentence and payer name only until your phone takes them (at most a day). Account numbers: last 4 digits only.",
     "te": "ASKODOX పేమెంట్ మెయిల్: మెయిల్ దాచం; బ్యాంక్, మొత్తం, రిఫరెన్స్, నిజమా కాదా అనేది 30 రోజులు; బ్యాంక్ వాక్యం, పంపినవారి పేరు మీ ఫోన్ తీసుకునే వరకే (గరిష్ఠం ఒక రోజు). అకౌంట్ నంబర్: చివరి 4 అంకెలే."},
    {"id": "payment_shapes", "en": "Shared bank-message wording: when you say whether a bank SMS was money in or out, only its shape (fixed words like 'credited', no names, numbers or amounts), the bank's SMS id and your answer are kept, with you as a code, so every phone learns it; removed with your account.",
     "te": "బ్యాంక్ మెసేజ్ పద్ధతి పంచుకోవడం: ఒక బ్యాంక్ SMS డబ్బు వచ్చిందా వెళ్ళిందా అని మీరు చెప్పినప్పుడు, దాని ఆకారం మాత్రమే ('credited' లాంటి మాటలు, పేర్లు, నంబర్లు, మొత్తాలు లేకుండా), బ్యాంక్ SMS id, మీ జవాబు ఒక కోడ్‌గా దాచుతాం, అన్ని ఫోన్లు నేర్చుకోవడానికి; అకౌంట్‌తో పాటు తొలగిస్తాం."},
    {"id": "shop_talk", "days": 3, "en": "Talking to the chat about your shop's dues, stock, prices, bills, orders or staff: the last few words of that talk, so it can go on, about 15 minutes; what was read from a photo of a bill you bought waits up to 3 days for you to save it; removed with your account.",
     "te": "షాప్ బాకీ, స్టాక్, ధరలు, బిల్లులు, ఆర్డర్లు, స్టాఫ్ గురించి చాట్‌లో మాట్లాడితే: మాట కొనసాగడానికి చివరి కొన్ని మాటలు సుమారు 15 నిమిషాలు; కొన్న బిల్లు ఫోటో నుంచి చదివిన వివరాలు మీరు సేవ్ చేసే వరకు గరిష్ఠం 3 రోజులు; అకౌంట్‌తో పాటు తొలగిస్తాం."},
    {"id": "poster_last", "days": 1, "en": "The last poster you made in the chat: its words, and the AI photo behind it if you had one made, are kept 1 day, so you can say 'make it better' or 'change this'; removed with your account.",
     "te": "చాట్‌లో చివరిగా చేయించిన పోస్టర్: 'ఇంకా బాగా', 'ఇది మార్చు' అంటే మార్చడానికి అందులోని మాటలు, AI ఫోటో చేయిస్తే ఆ ఫోటో, 1 రోజు ఉంటాయి; మీ అకౌంట్‌తో పాటు తొలగిపోతాయి."},
    {"id": "shopkeeper_talk", "days": 30, "en": "Demo shop talks (testers only): what you and the demo seller said, and an address you give in the demo bill, is kept 30 days, stored encrypted, so the team can improve it (the talk with an insurance / card advisor is not shown to the team); removed with your account.",
     "te": "డెమో షాప్ మాటలు (టెస్టర్లకు మాత్రమే): మీరు, డెమో సెల్లర్ మాట్లాడినవి, డెమో బిల్లులో ఇచ్చిన అడ్రస్ మెరుగుపరచడానికి 30 రోజులు లాక్ చేసి ఉంచుతాం (ఇన్సూరెన్స్ / కార్డ్ సలహాదారుతో మాటలు టీమ్‌కి చూపించం); అకౌంట్‌తో పాటు తొలగిస్తాం."},
    {"id": "kept_papers", "days": 180, "en": "Your own papers (OP slip, ticket, bill) from the demo shop: kept for you in My bills, stored encrypted, only you can open them, 180 days; removed with your account.",
     "te": "మీ కాగితాలు (OP స్లిప్, టికెట్, బిల్లు) డెమో షాప్‌వి: మీ కోసం 'నా బిల్లులు'లో లాక్ చేసి ఉంచుతాం, మీరు మాత్రమే చూడగలరు, 180 రోజులు; అకౌంట్‌తో పాటు తొలగిస్తాం."},
    {"id": "cloth_views", "days": 30, "en": "A saree photo turned into a 360 view (testers only): the photo itself is not kept; only the cut-out piece of cloth, without any person, the words about it and your price are kept 30 days; removed with your account.",
     "te": "చీర ఫోటోతో 360 వ్యూ (టెస్టర్లకు మాత్రమే): మీ ఫోటో దాచం; అందులోంచి తీసిన బట్ట ముక్క (మనుషులు లేకుండా), దాని గురించిన మాటలు, మీ ధర 30 రోజులు ఉంటాయి; అకౌంట్‌తో పాటు తొలగిస్తాం."},
    {"id": "advisor_leads", "days": 90, "en": "Insurance / credit card leads: only after your yes on the card, what the card shows and your number go to that advisor, stored encrypted; the number and the details are wiped when the advisor closes the lead, at most 90 days; removed with your account. An advisor's own papers are stored encrypted until the advisor removes them.",
     "te": "ఇన్సూరెన్స్ / క్రెడిట్ కార్డ్ లీడ్లు: కార్డ్ మీద మీరు అవును అన్నాకే, ఆ కార్డ్‌లో ఉన్న వివరాలు, మీ నంబర్ ఆ సలహాదారుకి వెళ్తాయి, లాక్ చేసి దాచుతాం; ఆయన లీడ్ ముగించగానే నంబర్, వివరాలు చెరిపేస్తాం, గరిష్ఠం 90 రోజులు; అకౌంట్‌తో పాటు తొలగిస్తాం. సలహాదారు సొంత కాగితాలు ఆయన తీసేసేదాకా లాక్ చేసి ఉంటాయి."},
    {"id": "page_feedback", "days": 90, "en": "Page advice: photos and videos you send are kept 90 days, your words 1 year; all removed with your account.",
     "te": "పేజీ సలహా: మీరు పంపిన ఫోటోలు, వీడియోలు 90 రోజులు, మీ మాటలు 1 సంవత్సరం; అకౌంట్‌తో పాటు అన్నీ తొలగిస్తాం."},
    {"id": "camera_eyes", "days": 7, "en": "Camera eyes: no picture or video is kept on our server; at setup one picture of each camera, faces blurred on the phone, goes to the AI service and is not kept (never from shops with children or patients; from shops with private rooms only the cameras the owner ticks); the live camera: while it is on and you said yes, small pictures of what it sees and the words you say to it go to the AI service, faces blurred on the phone first, and are not kept there; the pictures of what happened stay only on that phone for 7 days; sealed counts 7 days, night alert times 30 days; how many looks and their cost, without pictures, 400 days.",
     "te": "కెమెరా కళ్ళు: ఫోటో, వీడియో దాచం; పెట్టేటప్పుడు ఒక్కో కెమెరా నుండి ఒక ఫోటో, ముఖాలు ఫోన్‌లోనే మసకబారి, AI కి వెళ్తుంది, దాచం (పిల్లలు, రోగులు ఉండే చోటు నుండి ఎప్పుడూ వెళ్ళదు; ప్రైవేట్ గదులు ఉన్న షాపుల్లో యజమాని ఎంచుకున్న కెమెరాలు మాత్రమే); లైవ్ కెమెరా: మీరు అవును అని, అది ఆన్‌లో ఉన్నంతసేపు, కనిపించేవాటి చిన్న ఫోటోలు (ముఖాలు ముందే ఫోన్‌లోనే మసకబారి), మీరు దానికి చెప్పిన మాటలు AI కి వెళ్తాయి, అక్కడ దాచం; జరిగినవాటి ఫోటోలు ఆ ఫోన్‌లోనే 7 రోజులు ఉంటాయి; లాక్ చేసిన లెక్కలు 7 రోజులు, రాత్రి alert సమయాలు 30 రోజులు; ఎన్ని సార్లు చూశాం, ఖర్చు ఎంత అన్న అంకెలు (ఫోటో లేకుండా) 400 రోజులు."},
    {"id": "camera_trial", "en": "Camera trial: only with the shop owner's or manager's own yes; no face is ever identified. Up to 8 small pictures of busy or empty-rack moments go from the shop phone to ASKODOX, with faces and writing blurred on that phone first (in rare cases it can miss one); none from counter cameras or from salon, clothing, health, school or private shops; only the owner and managers see them; they are deleted on no and 30 days after the trial. The reading picture itself goes to the AI service and is not kept. The yes / no and a small numbers summary stay with the shop; on no, the cameras and camera phone added for the trial and their counts are deleted. Please tell your staff.",
     "te": "కెమెరా ట్రయల్: షాప్ యజమాని / మేనేజర్ స్వయంగా అవును అంటేనే; ఎవరి ముఖమూ గుర్తించం. రద్దీ / ఖాళీ ర్యాక్ సమయాల చిన్న ఫోటోలు 8 వరకు షాప్ ఫోన్ నుండి ASKODOX కి వస్తాయి, ముందే ఆ ఫోన్‌లో ముఖాలు, రాతలు మసకబారుస్తాం (అరుదుగా ఒకటి తప్పిపోవచ్చు); కౌంటర్ కెమెరా, సెలూన్, బట్టల షాప్, ఆసుపత్రి, స్కూల్, ప్రైవేట్ గదుల షాపుల నుండి ఫోటో తీసుకోం; యజమాని, మేనేజర్లు మాత్రమే చూస్తారు; కాదు అంటే, ట్రయల్ అయిన 30 రోజులకు తొలగిస్తాం. లెక్క చూసే ఫోటో AI కి వెళ్తుంది, దాచం. అవును / కాదు, చిన్న లెక్కల సారాంశం షాప్ దగ్గరే; కాదు అంటే ట్రయల్ కోసం కలిపిన కెమెరాలు, కెమెరా ఫోన్, వాటి లెక్కలు తొలగిస్తాం. మీ స్టాఫ్‌కి చెప్పండి."},
    {"id": "camera_jobs", "days": 30, "en": "Camera jobs: only after the shop owner's or manager's yes; a piece of work names a place and a job, never a person; no face, no picture; who tapped done is not kept; an owner's or manager's answer to the team report's questions is kept on their account; smoke / flame and night-person alarms go to everyone in the shop, and 'no' pauses that camera's check for an hour; the shop's camera readings (counts and yes / no answers, never the picture) are kept 30 days; the gate check sends one photo of the cart and the bill with faces blurred on the phone, the photo is dropped and only day counts are kept; 30 days.",
     "te": "కెమెరా పనులు: షాప్ యజమాని / మేనేజర్ అవును అన్నాకే; ఒక పనిలో చోటు, పని పేరు మాత్రమే, ఎవరి పేరూ కాదు; ముఖం, ఫోటో లేవు; అయింది ఎవరు నొక్కారో దాచం; టీమ్ రిపోర్ట్ ప్రశ్నలకు యజమాని / మేనేజర్ జవాబు వాళ్ళ ఖాతాలో; పొగ / మంట, రాత్రి మనిషి అలారం షాపులో అందరికీ వెళ్తుంది, 'కాదు' అంటే ఆ కెమెరా చెక్ ఒక గంట ఆగుతుంది; కెమెరా చూపుల లెక్కలు (ఫోటో కాదు) 30 రోజులు; గేటు చెక్‌లో బండి, బిల్లు ఫోటో ఒకటి ముఖాలు ఫోన్‌లోనే మసకబారి వెళ్తుంది, ఫోటో ఉంచం, రోజు లెక్కలు మాత్రమే; 30 రోజులు."},
    {"id": "camera_work", "days": 90, "en": "Do it with the camera: photos are read, not kept; a small picture of each bill staff save with the camera is kept 90 days for the owner; a made video 24 hours.",
     "te": "కెమెరాతో పని: ఫోటోలు చదువుతాం, దాచం; స్టాఫ్ కెమెరాతో సేవ్ చేసిన బిల్లు చిన్న ఫోటో యజమాని కోసం 90 రోజులు; చేసిన వీడియో 24 గంటలు."},
    {"id": "buddy", "en": "Talking friend: your voice is changed and sent back at once, never kept; a made video is not kept on our server.",
     "te": "నా బొమ్మ: మీ గొంతును మార్చి వెంటనే తిరిగి పంపుతాం, దాచం; చేసిన వీడియో మా సర్వర్‌లో ఉండదు."},
    {"id": "own_pet_videos", "en": "Your own pet: the one photo chosen (people cut out) and its AI videos are kept until you delete them or your account; the other photos are not kept. The photo goes to our video AI partner only to make the video.",
     "te": "మీ సొంత పెట్: ఎంచుకున్న ఒక ఫోటో (మనుషులని కట్ చేసి), దాని AI వీడియోలు మీరు తీసేసే వరకు లేదా అకౌంట్ తీసేసే వరకు ఉంటాయి; మిగతా ఫోటోలు దాచం. వీడియో చేయడానికి మాత్రమే ఆ ఫోటో మా వీడియో AI భాగస్వామికి వెళ్తుంది."},
    {"id": "camera_ai", "days": 30, "en": "Camera AI: pictures and sounds stay on the phone, nothing is sent; only an alert's kind and time (and which phones you paired) are kept, alerts 30 days.",
     "te": "కెమెరా AI: ఫోటోలు, శబ్దాలు ఫోన్‌లోనే ఉంటాయి, ఎక్కడికీ పంపం; అలర్ట్ రకం, సమయం (మీరు జత చేసిన ఫోన్లు) మాత్రమే, అలర్ట్‌లు 30 రోజులు."},
    {"id": "outbound_taps", "days": 90, "en": "Taps on links to other sites (Amazon, Flipkart, insurance and others): the site's name, the kind of item, the search (never one with numbers, ids or health / money-trouble words), a coded app id (never your name or number) and your town; 90 days, then only day totals without any id or search for 400 days.",
     "te": "బయటి సైట్ల లింకులు నొక్కినప్పుడు (Amazon, Flipkart, ఇన్సూరెన్స్ మొదలైనవి): సైట్ పేరు, వస్తువు రకం, మీరు వెతికిన మాట (నంబర్లు, ID లు, ఆరోగ్యం / అప్పు మాటలు ఉంటే దాచం), కోడ్ చేసిన యాప్ ID (మీ పేరు / నంబర్ కాదు), మీ ఊరు; 90 రోజులు, తర్వాత ID, వెతికిన మాట లేని రోజువారీ మొత్తాలు మాత్రమే 400 రోజులు."},
    {"id": "usage_counts", "days": 400, "en": "How much you use each part of ASKODOX (only counts with your account: how many times chat, bills, orders and so on, and on which day; never what you typed or any amount): 400 days, or until you delete your account.",
     "te": "ASKODOX లో ఏ భాగం ఎంత వాడారో (మీ ఖాతాతో లెక్క మాత్రమే: చాట్, బిల్లులు, ఆర్డర్లు ఏ రోజు ఎన్నిసార్లు; మీరు టైప్ చేసింది, డబ్బు మొత్తాలు ఎప్పుడూ కాదు): 400 రోజులు, లేదా మీరు ఖాతా తొలగించే వరకు."},
    {"id": "town_counts", "days": 400, "en": "How many people use ASKODOX in each town, and how the app was installed (from Play, a shop's link, an advertisement): numbers only, nobody's name, number or account with them, 400 days. With no place in the app (chosen by you, or found when you allow location), no town is counted.",
     "te": "ఏ ఊళ్ళో ఎంతమంది ASKODOX వాడుతున్నారు, యాప్ ఎలా పెట్టుకున్నారు (Play నుంచి, షాపు లింక్ నుంచి, ప్రకటన నుంచి): అంకెలు మాత్రమే, వాటితో ఎవరి పేరు, నంబర్, ఖాతా ఉండవు, 400 రోజులు. యాప్‌లో చోటు లేకపోతే (మీరు ఎంచుకున్నది, లేదా లొకేషన్ ఇస్తే దొరికినది) ఊరు లెక్కలోకి రాదు."},
    {"id": "print_files", "hours": 24, "en": "Files sent to print: 1 hour if not sent, 2 hours after you get the prints, 24 hours at most; never read by AI.",
     "te": "ప్రింట్‌కి పంపిన ఫైళ్ళు: పంపకపోతే 1 గంట, ప్రింట్ తీసుకున్న 2 గంటల తర్వాత, గరిష్ఠం 24 గంటలు; AI చదవదు."},
    {"id": "voice", "en": "Voice audio: not kept by ASKODOX.", "te": "మాట ఆడియో: ASKODOX దాచదు."},
    {"id": "phone_only", "en": "Bills & warranty papers, kitchen list, your own payment rows: on your phone only.",
     "te": "బిల్లులు & వారంటీ, కిచెన్ లిస్ట్, మీ పేమెంట్ వరుసలు: మీ ఫోన్‌లోనే."},
]

# Owner 2026-12-22: the app shows ASKODOX and the mail only, never a person's name (the website's legal pages keep it).
GRIEVANCE = {"name": "ASKODOX", "email": "admin@askodox.com",
             "en": "Reply within 24 hours, resolved within 15 days. Not satisfied? You may approach the Data Protection Board of India.",
             "te": "24 గంటల్లో జవాబు, 15 రోజుల్లో పరిష్కారం. సంతృప్తి లేకపోతే Data Protection Board of India ని సంప్రదించవచ్చు."}

RIGHTS = {
    "en": "You can download your data, delete your account, or complain to our Grievance Officer at any time.",
    "te": "ఎప్పుడైనా మీ డేటా డౌన్‌లోడ్ చేయొచ్చు, ఖాతా తొలగించొచ్చు, లేదా మా Grievance Officer కు ఫిర్యాదు చేయొచ్చు.",
}


def _pick(field: Dict[str, str], lang: str) -> str:
    return field.get(lang) or field["en"]


def notices(lang: str = "en") -> Dict[str, Any]:
    lang = "te" if str(lang or "").lower().startswith("te") else "en"
    return {
        "items": [
            {"id": item["id"], **{key: _pick(item[key], lang) for key in ("title", "short", "why", "kept", "shared")}}
            for item in ITEMS
        ],
        "rights": _pick(RIGHTS, lang),
        "retention": [_pick(row, lang) for row in RETENTION],
        "grievance": {"name": GRIEVANCE["name"], "email": GRIEVANCE["email"], "note": _pick(GRIEVANCE, lang)},
        "policy_url": POLICY_URL,
        "language": lang,
    }
