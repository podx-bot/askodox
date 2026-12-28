"""Data of the money study library (owner 2026-12-07). See `money_library.py` for how it is used.

Every topic = sections of short points in our own words (te + en), the rule's source where there is one (IRDAI /
RBI / an Act), pictures (numbers worked out in code, never typed here) and related topics. Add a topic = add one
entry; never per-topic code. No company is named as good or bad here: a company's own numbers change every year and
are looked up live with the year and the source.
"""
from __future__ import annotations

from typing import Any, Dict, List


def _p(te: str, en: str, src: str = "") -> Dict[str, str]:
    return {"te": te, "en": en, "src": src}


GROUPS: List[Dict[str, str]] = [
    {"id": "insurance", "side": "me", "te": "ఇన్సూరెన్స్", "en": "Insurance"},
    {"id": "loans", "side": "me", "te": "లోన్లు", "en": "Loans"},
    {"id": "cards", "side": "me", "te": "క్రెడిట్ కార్డులు", "en": "Credit cards"},
    {"id": "score", "side": "me", "te": "సిబిల్ స్కోర్", "en": "Credit score"},
    {"id": "safety", "side": "me", "te": "మోసాలు & ఫిర్యాదులు", "en": "Frauds & complaints"},
    {"id": "savings", "side": "me", "te": "పొదుపు", "en": "Savings"},
    {"id": "agents", "side": "agent", "te": "ఏజెంట్ల కోసం", "en": "For agents"},
]

SECTION_TITLES: Dict[str, Dict[str, str]] = {
    "what": {"te": "ఇది ఏంటి", "en": "What it is"},
    "kinds": {"te": "రకాలు", "en": "Kinds"},
    "how": {"te": "ఎలా తీసుకోవాలి", "en": "How to take it"},
    "check": {"te": "తప్పక చూడాల్సినవి", "en": "Must check"},
    "rules": {"te": "నియమాలు (మీ హక్కులు)", "en": "Rules (your rights)"},
    "careful": {"te": "జాగ్రత్తలు", "en": "Be careful"},
    "need": {"te": "ఏజెంట్‌కి కావాల్సినవి", "en": "What the agent needs"},
    "ask": {"te": "కస్టమర్‌ని అడగాల్సినవి", "en": "Ask the customer"},
    "docs": {"te": "కావాల్సిన పత్రాలు", "en": "Documents"},
    "steps": {"te": "దశలు", "en": "Steps"},
    "compare": {"te": "పోల్చడం ఎలా", "en": "How to compare"},
    "do": {"te": "చేయాల్సినవి", "en": "Do"},
}
SECTION_ORDER = ("what", "kinds", "need", "ask", "docs", "how", "steps", "check", "compare", "rules", "do", "careful")

# Pictures: numbers are worked out by `money_library.picture` (ratio / split / emi / flat / min_due / ltv).
TOPICS: List[Dict[str, Any]] = [
    # ------------------------------------------------------------------------------------------------ insurance
    {
        "id": "ins_basics", "group": "insurance", "te": "ఇన్సూరెన్స్ అంటే ఏంటి (మాటల అర్థాలు)",
        "en": "Insurance basics (words explained)",
        "words": ["insurance", "policy", "premium", "sum assured", "nominee", "rider", "బీమా", "ఇన్సూరెన్స్",
                  "పాలసీ", "ప్రీమియం", "నామినీ", "bima", "insurence"],
        "sections": {
            "what": [
                _p("చాలా మంది కొంచెం కొంచెం డబ్బు (ప్రీమియం) కడతారు; ఎవరికైనా నష్టం వస్తే ఆ మొత్తంలోంచి కంపెనీ చెల్లిస్తుంది.",
                   "Many people pay a small amount (premium); when one of them has a loss, the company pays from that pool."),
                _p("Sum assured / sum insured = కంపెనీ ఇచ్చే గరిష్ట మొత్తం. నామినీ = మీ తర్వాత డబ్బు ఎవరికి వెళ్లాలి.",
                   "Sum assured / sum insured = the most the company pays. Nominee = who gets the money after you."),
                _p("Rider = చిన్న అదనపు కవర్ (accident, critical illness). Waiting period = మొదట్లో కవర్ కాని కాలం.",
                   "Rider = a small extra cover (accident, critical illness). Waiting period = time at the start with no cover."),
            ],
            "rules": [
                _p("పాలసీ నచ్చకపోతే పేపర్ వచ్చిన 30 రోజుల్లో (free look) తిరిగి ఇవ్వొచ్చు; కొద్ది ఖర్చులు తీసి డబ్బు వెనక్కి.",
                   "Not happy? Return the policy within 30 days of getting the papers (free look); money back minus small costs.",
                   "IRDAI 2024"),
                _p("నామినీ పెట్టడం తప్పనిసరి అడుగుతారు; పెళ్లి / పిల్లలు అయితే నామినీ మార్చుకోండి.",
                   "You are asked to name a nominee; change it after marriage / children."),
            ],
            "careful": [
                _p("ఇన్సూరెన్స్ రక్షణ కోసం; పెట్టుబడి కోసం కాదు. 'ఇన్సూరెన్స్ + మంచి లాభం' అని చెబితే రెండుసార్లు ఆలోచించండి.",
                   "Insurance is for protection, not for growing money. 'Insurance plus big returns' needs a second look."),
                _p("ప్రపోజల్ ఫారం మీరే చదివి సంతకం పెట్టండి; జబ్బులు, అలవాట్లు నిజంగా రాయండి.",
                   "Read the proposal form yourself before signing; write illnesses and habits truthfully."),
            ],
        },
        "related": ["ins_company_check", "term_insurance", "health_insurance"],
    },
    {
        "id": "ins_company_check", "group": "insurance", "te": "కంపెనీని ఎలా చూడాలి (క్లెయిమ్ రేషియో)",
        "en": "How to check a company (claim ratios)",
        "words": ["claim settlement ratio", "csr", "amount settlement", "solvency", "persistency", "repudiation",
                  "which company", "best insurance company", "క్లెయిమ్ సెటిల్మెంట్", "సాల్వెన్సీ", "ఏ కంపెనీ",
                  "claim ratio", "క్లెయిమ్ రేషియో", "కంపెనీ మంచిదా"],
        "sections": {
            "what": [
                _p("Claim Settlement Ratio (CSR) = వచ్చిన 100 క్లెయిమ్‌లలో ఎన్ని చెల్లించారు (సంఖ్య).",
                   "Claim Settlement Ratio (CSR) = out of 100 claims, how many were paid (by count)."),
                _p("Amount Settlement Ratio = అడిగిన మొత్తం డబ్బులో ఎంత డబ్బు నిజంగా ఇచ్చారు (విలువ). CSR ఎక్కువైనా ఇది తక్కువ ఉండొచ్చు.",
                   "Amount Settlement Ratio = of the money claimed, how much was really paid (by value). It can be low even when CSR is high."),
            ],
            "check": [
                _p("1. CSR, 2. Amount ratio: రెండూ చూడండి; చాలామంది నిపుణులు 90% పైన ఉండాలంటారు.",
                   "1. CSR, 2. amount ratio: look at both; many experts look for above 90%."),
                _p("3. Repudiation ratio (తిరస్కరించినవి) తక్కువ, 4. Pending claims తక్కువ ఉండాలి.",
                   "3. Repudiation (rejected) ratio low, 4. pending claims low."),
                _p("5. Solvency ratio: IRDAI కనీసం 1.5 (150%) కావాలంటుంది; ఎక్కువ అంటే కంపెనీ దగ్గర చెల్లించే బలం ఉంది.",
                   "5. Solvency ratio: IRDAI wants at least 1.5 (150%); higher = more strength to pay.", "IRDAI"),
                _p("6. ఫిర్యాదులు (10,000 పాలసీలకు ఎన్ని), 7. Persistency (ఎంత మంది పాలసీ కొనసాగిస్తున్నారు), 8. ఎన్నేళ్లుగా ఉంది / ఎవరు నడుపుతున్నారు.",
                   "6. Complaints (per 10,000 policies), 7. persistency (how many keep paying), 8. years running / who owns it."),
            ],
            "how": [
                _p("ఈ నంబర్లు ప్రతి ఏడాది మారుతాయి: IRDAI annual report, కంపెనీ website 'public disclosures' లో ఏ సంవత్సరానిదో చూసి చదవండి.",
                   "These numbers change every year: read them in the IRDAI annual report or the company's 'public disclosures', with the year."),
                _p("ఒక్క సంవత్సరం కాదు, 3 సంవత్సరాలు కలిపి చూడండి; ఒక్క నంబర్‌తో నిర్ణయం వద్దు.",
                   "Look at 3 years, not one; never decide on a single number."),
            ],
            "careful": [
                _p("ప్రకటనల్లో 'ఉత్తమ' అంకె మాత్రమే చూపిస్తారు; ఏ సంవత్సరం, ఏ రకం (individual / group) అనేది అడగండి.",
                   "Ads show only their best number; ask which year and which kind (individual / group)."),
                _p("Health ఇన్సూరెన్స్‌కి claim speed, network hospitals, incurred claim ratio కూడా చూడాలి.",
                   "For health insurance also check claim speed, network hospitals and incurred claim ratio."),
            ],
        },
        "pictures": [
            {"kind": "ratio", "num": 99, "den": 100, "te": "100 క్లెయిమ్‌లలో 99 చెల్లించారు = CSR 99%",
             "en": "99 of 100 claims paid = CSR 99%"},
            {"kind": "split", "total": 10000000, "part": 8500000, "te": "₹1 కోటి అడిగితే ₹85 లక్షలు ఇచ్చారు = 85% (విలువ)",
             "en": "₹1 crore claimed, ₹85 lakh paid = 85% by value"},
            {"kind": "split", "total": 10000000, "part": 5000000, "te": "అన్నీ 'చెల్లించారు' కానీ సగం డబ్బే = 50%",
             "en": "Every claim 'paid', but only half the money = 50%"},
        ],
        "related": ["term_insurance", "health_insurance", "claims_complaints"],
    },
    {
        "id": "term_insurance", "group": "insurance", "te": "టర్మ్ ఇన్సూరెన్స్ (కుటుంబ రక్షణ)",
        "en": "Term insurance (family protection)",
        "words": ["term", "term plan", "term insurance", "life cover", "టర్మ్", "జీవిత బీమా", "life insurance",
                  "1 crore cover", "కోటి కవర్"],
        "sections": {
            "what": [
                _p("మీరు లేకపోతే కుటుంబానికి పెద్ద మొత్తం వస్తుంది. బతికి ఉంటే డబ్బు వెనక్కి రాదు, అందుకే ప్రీమియం తక్కువ.",
                   "If you die, your family gets a big amount. If you live, nothing comes back, so the premium is low."),
            ],
            "how": [
                _p("కవర్ ఎంత: చాలా మంది వార్షిక ఆదాయానికి 10-15 రెట్లు + అప్పులు చూస్తారు (ఒక గైడ్ మాత్రమే).",
                   "How much cover: many use 10-15 times yearly income plus loans (only a guide)."),
                _p("ఎప్పటి వరకు: పిల్లలు సెటిల్ అయ్యే వరకు / రిటైర్మెంట్ వరకు (ఉదా: 60-65 ఏళ్లు).",
                   "Till when: until children settle / retirement (e.g. 60-65 years)."),
                _p("చిన్న వయసులో తీసుకుంటే ప్రీమియం తక్కువ; అది మొత్తం కాలం అలాగే ఉంటుంది.",
                   "If you take it when young, the premium is lower and usually stays the same for the whole term."),
            ],
            "check": [
                _p("కంపెనీ claim ratios (డబ్బు విలువతో సహా), medical test అవసరమా, accident / critical illness riders.",
                   "The company's claim ratios (by value too), medical tests, accident / critical illness riders."),
            ],
            "rules": [
                _p("పాలసీ 3 సంవత్సరాలు దాటాక, ఏ కారణంతోనూ క్లెయిమ్ తిరస్కరించలేరు (మోసం రుజువైతే తప్ప ఉండే నియమాలు చట్టంలో ఉన్నాయి).",
                   "After the policy is 3 years old, a claim cannot be refused on any ground (fraud has its own rules in the Act).",
                   "Insurance Act 1938, Section 45"),
            ],
            "careful": [
                _p("సిగరెట్, మద్యం, జబ్బులు దాచకండి: క్లెయిమ్ సమయంలో తిరస్కరణకు ఇదే ముఖ్య కారణం.",
                   "Never hide smoking, drinking or illness: it is the main reason claims are refused."),
                _p("'Return of premium' వెర్షన్ ఖరీదు చాలా ఎక్కువ; సాదా టర్మ్‌తో పోల్చి చూడండి.",
                   "'Return of premium' versions cost much more; compare with plain term."),
            ],
        },
        "related": ["ins_company_check", "savings_plans", "claims_complaints"],
    },
    {
        "id": "health_insurance", "group": "insurance", "te": "హెల్త్ ఇన్సూరెన్స్", "en": "Health insurance",
        "words": ["health insurance", "mediclaim", "hospital", "cashless", "family floater", "హెల్త్ ఇన్సూరెన్స్",
                  "ఆరోగ్య బీమా", "హాస్పిటల్ బిల్లు", "క్యాష్‌లెస్", "medical insurance", "waiting period"],
        "sections": {
            "kinds": [
                _p("Individual (ఒక్కరికి), Family floater (కుటుంబం అందరికీ ఒకే మొత్తం), Top-up / super top-up (పెద్ద బిల్లులకు తక్కువ ఖర్చుతో అదనం).",
                   "Individual, family floater (one amount shared by the family), top-up / super top-up (cheap extra for big bills)."),
                _p("Critical illness (జబ్బు తెలిసిన వెంటనే ఒకే మొత్తం), senior citizen plans.",
                   "Critical illness (one lump sum on diagnosis), senior citizen plans."),
            ],
            "check": [
                _p("Room rent limit, co-pay (మీరు కట్టాల్సిన %), ఉప-పరిమితులు (కొన్ని ఆపరేషన్లకు cap).",
                   "Room rent limit, co-pay (the % you pay), sub-limits (caps on some operations)."),
                _p("మీ ఊరి దగ్గర network hospitals, restore benefit, no-claim bonus.",
                   "Network hospitals near your town, restore benefit, no-claim bonus."),
            ],
            "rules": [
                _p("ముందే ఉన్న జబ్బులకు waiting period గరిష్టం 36 నెలలు.",
                   "Waiting period for existing illnesses is at most 36 months.", "IRDAI 2024"),
                _p("60 నెలలు వరుసగా పాలసీ ఉంటే, మోసం రుజువైతే తప్ప క్లెయిమ్ తిరస్కరించలేరు (moratorium).",
                   "After 60 months in a row, a claim cannot be refused except for proven fraud (moratorium).",
                   "IRDAI 2024"),
                _p("Cashless అనుమతి 1 గంటలో, discharge అనుమతి 3 గంటల్లో ఇవ్వాలి.",
                   "Cashless approval within 1 hour, discharge approval within 3 hours.", "IRDAI 2024"),
                _p("Renewal కి గడువు తర్వాత grace period ఉంటుంది; ఆలస్యం చేయకండి, బ్రేక్ వస్తే waiting మళ్లీ మొదలవుతుంది.",
                   "There is a grace period after the due date; don't be late, a break can restart waiting periods."),
            ],
            "careful": [
                _p("Office group insurance ఒక్కటే నమ్మకండి: ఉద్యోగం మారితే ఆగిపోతుంది.",
                   "Don't rely only on office group cover: it stops when the job ends."),
                _p("జబ్బులు, మందులు ప్రపోజల్‌లో నిజంగా రాయండి.", "Write illnesses and medicines truthfully in the proposal."),
            ],
        },
        "related": ["ins_company_check", "claims_complaints", "govt_insurance"],
    },
    {
        "id": "motor_insurance", "group": "insurance", "te": "వాహనం ఇన్సూరెన్స్ (బైక్ / కారు)",
        "en": "Vehicle insurance (bike / car)",
        "words": ["bike insurance", "car insurance", "motor insurance", "third party", "own damage", "zero dep",
                  "ncb", "బైక్ ఇన్సూరెన్స్", "కారు ఇన్సూరెన్స్", "వాహనం ఇన్సూరెన్స్", "auto insurance"],
        "sections": {
            "kinds": [
                _p("Third party = ఇతరులకు జరిగిన నష్టం (చట్టప్రకారం తప్పనిసరి). Comprehensive = మీ బండి నష్టం కూడా.",
                   "Third party = damage to others (compulsory by law). Comprehensive = your own vehicle too.",
                   "Motor Vehicles Act 1988, Section 146"),
                _p("Add-ons: zero depreciation, engine protect, roadside help.",
                   "Add-ons: zero depreciation, engine protect, roadside help."),
            ],
            "check": [
                _p("IDV (బండి ఇప్పటి విలువ) సరిగా ఉందా, NCB (క్లెయిమ్ లేని సంవత్సరాల డిస్కౌంట్) వచ్చిందా.",
                   "Is the IDV (vehicle's current value) right? Did you get your NCB (no-claim discount)?"),
            ],
            "careful": [
                _p("గడువు దాటితే బండి నడపకండి; చిన్న డెంట్‌కి క్లెయిమ్ వేస్తే NCB పోతుంది: లెక్క వేసి నిర్ణయించండి.",
                   "Don't drive after expiry; a claim for a small dent can cost you your NCB: work it out first."),
                _p("బండి అమ్మితే ఇన్సూరెన్స్ పేరు కూడా మార్చండి.", "When you sell the vehicle, transfer the insurance too."),
            ],
        },
        "related": ["claims_complaints"],
    },
    {
        "id": "savings_plans", "group": "insurance", "te": "సేవింగ్స్ పాలసీలు (ఎండోమెంట్, మనీ బ్యాక్, ULIP)",
        "en": "Savings policies (endowment, money back, ULIP)",
        "words": ["endowment", "money back", "ulip", "guaranteed return", "savings plan", "child plan", "pension plan",
                  "ఎండోమెంట్", "మనీ బ్యాక్", "గ్యారంటీ రిటర్న్", "పెన్షన్ ప్లాన్", "చైల్డ్ ప్లాన్"],
        "sections": {
            "what": [
                _p("ఇన్సూరెన్స్ + పొదుపు కలిపినవి. కాలం ముగిశాక డబ్బు వస్తుంది, కానీ కవర్ చిన్నది, ప్రీమియం పెద్దది.",
                   "Insurance plus saving. Money comes back at the end, but the cover is small and the premium big."),
                _p("ULIP = డబ్బులో భాగం షేర్ / బాండ్ మార్కెట్‌లోకి వెళ్తుంది; లాభం గ్యారంటీ కాదు, 5 ఏళ్ల lock-in.",
                   "ULIP = part of the money goes to share / bond markets; returns not guaranteed, 5-year lock-in."),
            ],
            "check": [
                _p("Benefit illustration లో 'guaranteed' ఏది, 'non-guaranteed' ఏది వేర్వేరుగా చదవండి.",
                   "In the benefit illustration, read what is 'guaranteed' and what is 'non-guaranteed' separately."),
                _p("మధ్యలో ఆపితే (surrender) ఎంత వస్తుంది: మొదటి సంవత్సరాల్లో చాలా తక్కువ.",
                   "What you get if you stop midway (surrender): very little in the early years."),
            ],
            "rules": [
                _p("Life savings పాలసీలపై policy loan సౌకర్యం ఉండాలి.", "Life savings policies must offer a policy loan.",
                   "IRDAI 2024"),
            ],
            "careful": [
                _p("బ్యాంక్ FD లాగా చెప్పి అమ్మితే అడగండి: ఇది FD కాదు, ఇన్సూరెన్స్.",
                   "If it is sold as a 'bank FD', ask: it is insurance, not an FD."),
                _p("ప్రతి సంవత్సరం కట్టగలిగే మొత్తమే తీసుకోండి; మధ్యలో ఆపితే నష్టం.",
                   "Take only what you can pay every year; stopping midway loses money."),
            ],
        },
        "related": ["term_insurance", "savings_basics"],
    },
    {
        "id": "accident_other_insurance", "group": "insurance", "te": "యాక్సిడెంట్, ఇల్లు / షాప్, ట్రావెల్ ఇన్సూరెన్స్",
        "en": "Accident, home / shop and travel insurance",
        "words": ["accident insurance", "personal accident", "shop insurance", "fire insurance", "home insurance",
                  "travel insurance", "యాక్సిడెంట్ ఇన్సూరెన్స్", "షాప్ ఇన్సూరెన్స్", "ఇంటి ఇన్సూరెన్స్", "ట్రావెల్ ఇన్సూరెన్స్"],
        "sections": {
            "kinds": [
                _p("Personal accident: ప్రమాదంలో మరణం / అంగవైకల్యం / పని చేయలేని రోజులకు డబ్బు; ప్రీమియం తక్కువ.",
                   "Personal accident: money for death / disability / days unable to work after an accident; low premium."),
                _p("ఇల్లు / షాప్: అగ్ని, వరద, దొంగతనం నుంచి భవనం + సరుకు.",
                   "Home / shop: building and stock against fire, flood, theft."),
                _p("Travel: ప్రయాణంలో వైద్యం, బ్యాగ్ పోవడం, ఫ్లైట్ ఆలస్యం.", "Travel: medical care, lost bags, flight delay on a trip."),
            ],
            "check": [
                _p("షాప్ సరుకు విలువ సరిగ్గా చెప్పండి: తక్కువ చెబితే క్లెయిమ్‌లో అదే నిష్పత్తిలో తగ్గిస్తారు (under-insurance).",
                   "Declare the correct stock value: declare less and the claim is cut in the same ratio (under-insurance)."),
            ],
            "careful": [
                _p("ఏం కవర్ కాదు (exclusions) లిస్ట్ ముందే చదవండి.", "Read the 'not covered' (exclusions) list first."),
            ],
        },
        "related": ["govt_insurance", "claims_complaints"],
    },
    {
        "id": "govt_insurance", "group": "insurance", "te": "ప్రభుత్వ బీమా పథకాలు", "en": "Government insurance schemes",
        "words": ["pmjjby", "pmsby", "ayushman", "pm jay", "government insurance", "ప్రభుత్వ బీమా", "ఆయుష్మాన్",
                  "aarogyasri", "ఆరోగ్యశ్రీ", "jeevan jyoti", "suraksha bima"],
        "sections": {
            "kinds": [
                _p("PMJJBY: 18-50 ఏళ్లు, ఏడాదికి ₹436 కి ₹2 లక్షల జీవిత కవర్ (బ్యాంక్ ఖాతా నుంచి auto-debit).",
                   "PMJJBY: age 18-50, ₹2 lakh life cover for ₹436 a year (auto-debit from the bank account)."),
                _p("PMSBY: 18-70 ఏళ్లు, ఏడాదికి ₹20 కి ₹2 లక్షల ప్రమాద కవర్.",
                   "PMSBY: age 18-70, ₹2 lakh accident cover for ₹20 a year."),
                _p("Ayushman Bharat PM-JAY: అర్హత ఉన్న కుటుంబాలకు ఏడాదికి ₹5 లక్షల వరకు ఆసుపత్రి వైద్యం; 70+ వయసు వారందరికీ కూడా.",
                   "Ayushman Bharat PM-JAY: up to ₹5 lakh a year of hospital care for eligible families; also everyone 70+."),
            ],
            "how": [
                _p("మీ బ్యాంక్ బ్రాంచ్ / నెట్ బ్యాంకింగ్‌లో PMJJBY / PMSBY చేరవచ్చు. Ayushman కార్డ్ కోసం అధికారిక యాప్ / సెంటర్‌కే వెళ్లండి.",
                   "Join PMJJBY / PMSBY at your bank branch / net banking. For the Ayushman card use only the official app / centre."),
            ],
            "careful": [
                _p("ప్రభుత్వ పథకానికి 'ఫీజు కడితే కార్డు' అని ఫోన్ వస్తే మోసం.", "A call asking for a fee for a government scheme card is a fraud."),
            ],
        },
        "related": ["health_insurance", "money_frauds"],
    },
    {
        "id": "claims_complaints", "group": "insurance", "te": "క్లెయిమ్ ఎలా వేయాలి, తిరస్కరిస్తే ఏం చేయాలి",
        "en": "How to claim, and what to do if refused",
        "words": ["claim", "claim rejected", "claim reject", "complaint insurance", "ombudsman", "bima bharosa",
                  "క్లెయిమ్", "క్లెయిమ్ రిజెక్ట్", "క్లెయిమ్ తిరస్కరించారు", "బీమా ఫిర్యాదు", "insurance complaint"],
        "sections": {
            "steps": [
                _p("1. వెంటనే కంపెనీకి చెప్పండి (ఆసుపత్రి / ప్రమాదం / మరణం). 2. claim number తీసుకోండి.",
                   "1. Tell the company at once (hospital / accident / death). 2. Get a claim number."),
                _p("3. అడిగిన పత్రాలు ఒకేసారి ఇవ్వండి, కాపీలు మీ దగ్గర ఉంచండి. 4. ప్రతి మాట రాతపూర్వకంగా (email / letter).",
                   "3. Give all the documents they ask for together, keep copies. 4. Keep everything in writing (email / letter)."),
            ],
            "rules": [
                _p("తిరస్కరిస్తే కారణం రాతపూర్వకంగా ఇవ్వాలి. ముందు కంపెనీ grievance cell కి ఫిర్యాదు చేయండి.",
                   "A refusal must come with a written reason. First complain to the company's grievance cell."),
                _p("సమాధానం రాకపోతే / నచ్చకపోతే: IRDAI Bima Bharosa (bimabharosa.irdai.gov.in) లేదా 155255.",
                   "No answer / not happy: IRDAI Bima Bharosa (bimabharosa.irdai.gov.in) or 155255.", "IRDAI"),
                _p("ఇంకా తేలకపోతే Insurance Ombudsman (Bima Lokpal): ఉచితం, లాయర్ అవసరం లేదు.",
                   "Still not solved: Insurance Ombudsman (Bima Lokpal): free, no lawyer needed."),
            ],
            "careful": [
                _p("'క్లెయిమ్ ఇప్పిస్తా, ఫీజు ఇవ్వండి' అనే మధ్యవర్తులకు డబ్బు ఇవ్వకండి.",
                   "Never pay middlemen who promise to 'get your claim' for a fee."),
            ],
        },
        "related": ["complaints_where", "ins_company_check"],
    },
    # ------------------------------------------------------------------------------------------------ loans
    {
        "id": "loan_basics", "group": "loans", "te": "లోన్ తీసుకునే ముందు (EMI, APR, KFS)",
        "en": "Before any loan (EMI, APR, KFS)",
        "words": ["loan", "emi", "interest rate", "apr", "kfs", "processing fee", "flat rate", "reducing rate",
                  "prepayment", "foreclosure", "లోన్", "అప్పు", "వడ్డీ", "ఈఎంఐ", "ఇ.ఎం.ఐ", "best loan", "ఏ లోన్ మంచిది"],
        "sections": {
            "what": [
                _p("EMI = ప్రతి నెల కట్టే మొత్తం (అసలు + వడ్డీ). APR = వడ్డీ + ఫీజులు అన్నీ కలిపిన ఏడాది ఖర్చు.",
                   "EMI = the monthly amount (principal + interest). APR = the yearly cost with interest and all fees."),
                _p("'Flat rate' 12% అంటే నిజానికి దాదాపు 21-22% (reducing) లాంటిది: కింద బొమ్మ చూడండి.",
                   "A 'flat rate' of 12% is really close to 21-22% reducing: see the picture below."),
            ],
            "check": [
                _p("Key Fact Statement (KFS) లో APR, మొత్తం కట్టేది, ఫీజులు, ఆలస్యం ఛార్జీలు ఉంటాయి: సంతకం ముందు అడగండి.",
                   "The Key Fact Statement (KFS) shows APR, total payable, fees, late charges: ask for it before signing.",
                   "RBI KFS rules"),
                _p("మీ అన్ని EMIలు కలిపి నెల జీతంలో సగం దాటకూడదు అని చాలా బ్యాంకులు చూస్తాయి (FOIR).",
                   "Most banks want all your EMIs together below about half the monthly income (FOIR)."),
            ],
            "rules": [
                _p("వ్యక్తులు వ్యాపారేతర floating rate loan ముందే కట్టేస్తే prepayment charge లేదు.",
                   "Individuals prepaying a non-business floating-rate loan pay no prepayment charge.",
                   "RBI Pre-payment Charges Directions 2025"),
                _p("Recovery agents ఉదయం 8 కి ముందు, సాయంత్రం 7 తర్వాత ఫోన్ చేయకూడదు; బెదిరించకూడదు.",
                   "Recovery agents must not call before 8 am or after 7 pm, and must not threaten.", "RBI"),
            ],
            "careful": [
                _p("ఒక్క 'వడ్డీ రేటు' కాదు, మొత్తం కట్టే డబ్బు (interest + fees) పోల్చండి.",
                   "Compare the total you pay (interest + fees), not just the 'rate'."),
                _p("ఖాళీ పేపర్లు / ఖాళీ చెక్కుల మీద సంతకం పెట్టకండి.", "Never sign blank papers or blank cheques."),
            ],
        },
        "pictures": [
            {"kind": "emi", "amount": 100000, "months": 12, "rates": [12, 24, 36],
             "te": "₹1 లక్ష, 12 నెలలు: వడ్డీ రేటు మారితే మొత్తం వడ్డీ ఎంత", "en": "₹1 lakh for 12 months: total interest at each rate"},
            {"kind": "flat", "amount": 100000, "months": 12, "rate": 12,
             "te": "'Flat 12%' నిజానికి ఎంత?", "en": "What 'flat 12%' really is"},
        ],
        "related": ["loan_compare", "personal_loan", "loan_trouble"],
    },
    {
        "id": "loan_compare", "group": "loans", "te": "లోన్ ఆఫర్లు పోల్చడం", "en": "Comparing loan offers",
        "words": ["compare loan", "loan comparison", "which bank loan", "లోన్ పోల్చు", "ఏ బ్యాంక్ లోన్", "loan offer",
                  "కంపారిజన్", "comparison"],
        "sections": {
            "compare": [
                _p("ఒకే మొత్తం, ఒకే నెలలకు అన్ని ఆఫర్లు అడగండి; అప్పుడే సరిగ్గా పోల్చొచ్చు.",
                   "Ask every lender for the same amount and months; only then can you compare."),
                _p("చూడాల్సినవి: APR, EMI, processing fee, insurance కలిపారా, prepayment, ఆలస్యం ఛార్జీ, ఎన్ని రోజుల్లో డబ్బు.",
                   "Look at: APR, EMI, processing fee, insurance added, prepayment, late fee, days to get the money."),
                _p("కింద 'పోల్చండి' లో ఆఫర్లు పెడితే మొత్తం ఖర్చు ASKODOX లెక్కిస్తుంది.",
                   "Put the offers in 'Compare' below and ASKODOX works out the total cost."),
            ],
            "careful": [
                _p("లోన్‌తో కలిపి ఇన్సూరెన్స్ తప్పనిసరి అంటే అడగండి: ఎంత, ఏ కంపెనీ, వద్దంటే ఏమవుతుంది.",
                   "If insurance is added to the loan, ask: how much, which company, what if you refuse."),
                _p("చాలా చోట్ల ఒకేసారి అప్లై చేస్తే సిబిల్ స్కోర్ తగ్గొచ్చు; ముందు ఆఫర్ అడిగి తర్వాతే అప్లై.",
                   "Applying at many places at once can lower your credit score; ask for offers first, apply later."),
            ],
        },
        "related": ["loan_basics", "credit_score"],
    },
    {
        "id": "personal_loan", "group": "loans", "te": "పర్సనల్ లోన్", "en": "Personal loan",
        "words": ["personal loan", "instant loan", "పర్సనల్ లోన్", "salary loan", "cash loan"],
        "sections": {
            "what": [_p("ఏ ఆస్తి పెట్టకుండా వచ్చే లోన్; అందుకే వడ్డీ ఎక్కువ.", "A loan without any security, so the interest is higher.")],
            "docs": [_p("KYC (Aadhaar, PAN), 3-6 నెలల జీతం స్లిప్పులు / బ్యాంక్ స్టేట్‌మెంట్, ఆఫీస్ ID.",
                        "KYC (Aadhaar, PAN), 3-6 months salary slips / bank statement, office ID.")],
            "check": [_p("APR, processing fee, insurance, prepayment ఛార్జీలు; మొత్తం కట్టేది.",
                         "APR, processing fee, insurance, prepayment charges; the total payable.")],
            "careful": [
                _p("చిన్న ఖర్చులకు, సరదాలకు personal loan మంచిది కాదు; అవసరం + తిరిగి కట్టే దారి ఉంటేనే.",
                   "Not for small wants or fun; only for a need with a clear way to repay."),
            ],
        },
        "related": ["loan_basics", "loan_compare", "loan_apps"],
    },
    {
        "id": "home_loan", "group": "loans", "te": "హోమ్ లోన్", "en": "Home loan",
        "words": ["home loan", "housing loan", "house loan", "హోమ్ లోన్", "ఇంటి లోన్", "plot loan", "ఫ్లాట్ లోన్"],
        "sections": {
            "how": [
                _p("ఆస్తి విలువలో కొంత మీరు (down payment) కట్టాలి; మిగతా బ్యాంక్ ఇస్తుంది.",
                   "You pay part of the property value (down payment); the bank lends the rest."),
                _p("బ్యాంక్ లీగల్ + వాల్యుయేషన్ చెక్ చేస్తుంది: ఇది మీకూ ఉపయోగం (పత్రాలు సరిగా ఉన్నాయో తెలుస్తుంది).",
                   "The bank does legal + valuation checks: useful to you too (shows whether the papers are clean)."),
            ],
            "docs": [_p("KYC, ఆదాయ పత్రాలు (జీతం / ITR), ఆస్తి పత్రాలు (sale deed, EC, approved plan, tax receipts).",
                        "KYC, income proof (salary / ITR), property papers (sale deed, EC, approved plan, tax receipts).")],
            "rules": [
                _p("Floating rate home loan ముందే కట్టేస్తే prepayment ఛార్జీ లేదు (వ్యక్తులకు).",
                   "No prepayment charge on a floating-rate home loan for individuals.", "RBI"),
            ],
            "careful": [
                _p("Builder ప్రాజెక్ట్ అయితే RERA రిజిస్ట్రేషన్ చూడండి. Fixed vs floating తేడా అడగండి.",
                   "For a builder project check RERA registration. Ask fixed vs floating."),
            ],
        },
        "related": ["agent_real_estate", "loan_basics"],
    },
    {
        "id": "gold_loan", "group": "loans", "te": "గోల్డ్ లోన్", "en": "Gold loan",
        "words": ["gold loan", "గోల్డ్ లోన్", "బంగారం లోన్", "బంగారం తాకట్టు", "pledge gold", "నగలు తాకట్టు"],
        "sections": {
            "rules": [
                _p("బంగారం విలువలో ఎంత వరకు లోన్: ₹2.5 లక్షల వరకు 85%, ₹2.5-5 లక్షలు 80%, ₹5 లక్షలు దాటితే 75%.",
                   "Loan up to: 85% of gold value up to ₹2.5 lakh, 80% for ₹2.5-5 lakh, 75% above ₹5 lakh.",
                   "RBI Gold & Silver Directions 2025"),
                _p("లోన్ తీరాక బంగారం త్వరగా తిరిగి ఇవ్వాలి; వేలం వేసే ముందు నోటీసు ఇవ్వాలి.",
                   "Gold must be returned soon after closure; you must get a notice before any auction.", "RBI"),
            ],
            "check": [
                _p("బరువు, purity మీ ముందే చూడమని అడగండి; రసీదులో బరువు, క్యారెట్ రాయించండి.",
                   "Ask for weight and purity to be checked in front of you; get weight and carat on the receipt."),
                _p("వడ్డీ నెలకా, ఏడాదికా; గడువు; ఆలస్యం అయితే ఛార్జీ.", "Interest per month or year; tenure; late charges."),
            ],
            "careful": [
                _p("గడువు గుర్తు పెట్టుకోండి; కట్టకపోతే బంగారం వేలం.", "Remember the due date; unpaid gold can be auctioned."),
            ],
        },
        "pictures": [
            {"kind": "ltv", "value": 100000, "pct": 85, "te": "₹1 లక్ష బంగారానికి గరిష్టం", "en": "Most on ₹1 lakh of gold"},
        ],
        "related": ["loan_basics", "loan_compare"],
    },
    {
        "id": "vehicle_loan", "group": "loans", "te": "బైక్ / కారు లోన్", "en": "Bike / car loan",
        "words": ["vehicle loan", "bike loan", "car loan", "two wheeler loan", "బైక్ లోన్", "కారు లోన్", "auto loan",
                  "tractor loan"],
        "sections": {
            "check": [
                _p("షోరూమ్ ఫైనాన్స్ vs బ్యాంక్: రెండింటి APR అడిగి పోల్చండి. '0% EMI' లో ఫీజులు దాగి ఉండొచ్చు.",
                   "Showroom finance vs bank: compare both APRs. '0% EMI' can hide fees."),
                _p("RC మీద బ్యాంక్ పేరు (hypothecation) ఉంటుంది; లోన్ తీరాక NOC తీసుకుని RC నుంచి తీయించండి.",
                   "The RC carries the bank's name (hypothecation); after closing, get the NOC and have the bank's name removed from the RC."),
            ],
            "careful": [_p("EMI ఆలస్యం అయితే బండి తీసుకెళ్లే ముందు నోటీసు ఇవ్వాలి; బలవంతం చేస్తే ఫిర్యాదు చేయండి.",
                           "You must get a notice before they take the vehicle back; complain if they use force.")],
        },
        "related": ["loan_basics", "motor_insurance"],
    },
    {
        "id": "education_loan", "group": "loans", "te": "ఎడ్యుకేషన్ లోన్", "en": "Education loan",
        "words": ["education loan", "study loan", "student loan", "ఎడ్యుకేషన్ లోన్", "చదువు లోన్", "vidya lakshmi",
                  "abroad loan"],
        "sections": {
            "how": [
                _p("PM-Vidyalaxmi పోర్టల్‌లో ఒకే ఫారంతో చాలా బ్యాంకులకు అప్లై చేయొచ్చు.",
                   "Apply to many banks with one form on the PM-Vidyalaxmi portal."),
                _p("చదువు అయ్యాక కొంత కాలం (moratorium) EMI ఉండదు; కానీ వడ్డీ పెరుగుతూ ఉంటుంది.",
                   "No EMI for a while after the course (moratorium), but interest keeps adding up."),
            ],
            "docs": [_p("అడ్మిషన్ లెటర్, ఫీజు వివరాలు, మార్కులు, తల్లిదండ్రుల KYC + ఆదాయం.",
                        "Admission letter, fee details, marks, parents' KYC + income.")],
            "careful": [_p("కాలేజీ గుర్తింపు ఉందో చూడండి; ఏజెంట్ 'సీటు + లోన్' ప్యాకేజీలకు జాగ్రత్త.",
                           "Check the college is recognised; be careful with agents' 'seat + loan' packages.")],
        },
        "related": ["loan_basics"],
    },
    {
        "id": "business_loan", "group": "loans", "te": "బిజినెస్ లోన్ (ముద్ర, MSME)", "en": "Business loan (MUDRA, MSME)",
        "words": ["business loan", "mudra", "msme loan", "shop loan", "working capital", "బిజినెస్ లోన్", "ముద్ర",
                  "షాప్ లోన్", "udyam", "cgtmse", "od limit", "cc limit"],
        "sections": {
            "kinds": [
                _p("MUDRA (ఆస్తి పెట్టనక్కర్లేదు): శిశు ₹50,000 వరకు, కిశోర్ ₹5 లక్షల వరకు, తరుణ్ ₹10 లక్షల వరకు, తరుణ్ ప్లస్ ₹20 లక్షల వరకు.",
                   "MUDRA (no security): Shishu up to ₹50,000, Kishore up to ₹5 lakh, Tarun up to ₹10 lakh, Tarun Plus up to ₹20 lakh."),
                _p("Working capital (OD / CC limit): వాడినంత మీదే వడ్డీ. Term loan: మెషిన్ / షాప్ కోసం.",
                   "Working capital (OD / CC limit): interest only on what you use. Term loan: for machines / the shop."),
            ],
            "docs": [_p("Udyam రిజిస్ట్రేషన్, KYC, బ్యాంక్ స్టేట్‌మెంట్ 6-12 నెలలు, GST రిటర్న్స్ / ITR (ఉంటే), కొటేషన్.",
                        "Udyam registration, KYC, 6-12 months bank statement, GST returns / ITR (if any), quotations.")],
            "check": [_p("అమ్మకాలు బ్యాంక్ / UPI లో పడితే లోన్ సులువు: ASKODOX బిల్లులు, పేమెంట్ రికార్డులు ఉపయోగపడతాయి.",
                         "Sales landing in the bank / UPI make loans easier: ASKODOX bills and payment records help.")],
            "careful": [_p("'ముద్ర లోన్ ఇప్పిస్తా, ముందు ఫీజు' అంటే మోసం; ప్రభుత్వ పథకానికి మధ్యవర్తి ఫీజు లేదు.",
                           "'I'll get you a MUDRA loan, pay a fee first' is a fraud; no middleman fee for a government scheme.")],
        },
        "related": ["loan_basics", "loan_compare"],
    },
    {
        "id": "loan_apps", "group": "loans", "te": "లోన్ యాప్స్ & Pay later", "en": "Loan apps & pay later",
        "words": ["loan app", "instant loan app", "pay later", "bnpl", "లోన్ యాప్", "యాప్ లోన్", "fake loan app",
                  "loan app harassment", "లోన్ యాప్ వేధింపు"],
        "sections": {
            "check": [
                _p("యాప్ వెనక ఉన్న బ్యాంక్ / NBFC పేరు యాప్‌లో, KFS లో ఉండాలి; RBI digital lending apps జాబితాలో చూడండి.",
                   "The bank / NBFC behind the app must be named in the app and KFS; check RBI's list of digital lending apps.",
                   "RBI Digital Lending Directions 2025"),
                _p("డబ్బు నేరుగా మీ బ్యాంక్ ఖాతాకే రావాలి; తిరిగి కట్టడమూ నేరుగా ఆ బ్యాంక్ / NBFC ఖాతాకే.",
                   "Money must come straight to your bank account and go back straight to the lender's account.", "RBI"),
            ],
            "rules": [
                _p("Cooling-off రోజుల్లో లోన్ వద్దనుకుంటే అసలు + ఆ రోజుల వడ్డీ కట్టి వదిలేయొచ్చు; ఆ రోజులు KFS లో ఉంటాయి.",
                   "In the cooling-off days you can exit by paying principal + those days' cost; the days are in the KFS.",
                   "RBI"),
                _p("మీ contacts, ఫోటోలు, files యాప్ తీసుకోకూడదు.", "The app must not take your contacts, photos or files.", "RBI"),
            ],
            "careful": [
                _p("బెదిరింపులు, మీ ఫోటోలు మార్ఫ్ చేస్తామనడం = నేరం: 1930 కి కాల్ చేయండి, cybercrime.gov.in లో ఫిర్యాదు.",
                   "Threats or 'we will morph your photos' = crime: call 1930, complain on cybercrime.gov.in."),
                _p("Pay later కూడా లోనే; ఆలస్యం అయితే సిబిల్ స్కోర్ పడిపోతుంది.", "Pay later is a loan too; late payment hurts your score."),
            ],
        },
        "related": ["money_frauds", "credit_score", "loan_trouble"],
    },
    {
        "id": "loan_trouble", "group": "loans", "te": "EMI కట్టలేకపోతే ఏం చేయాలి", "en": "If you cannot pay the EMI",
        "words": ["cannot pay emi", "emi bounce", "loan default", "recovery agent", "restructure", "settlement",
                  "EMI కట్టలేను", "లోన్ కట్టలేను", "రికవరీ", "వేధిస్తున్నారు", "emi miss", "kattalek", "kattaleka", "కట్టలేక",
                  "కట్టలేకపో", "harassment"],
        "sections": {
            "do": [
                _p("గడువు ముందే బ్యాంక్‌తో మాట్లాడండి: EMI కాలం పెంచడం, కొంత కాలం తగ్గించడం అడగొచ్చు (రాతపూర్వకంగా).",
                   "Talk to the lender before the due date: ask for a longer tenure or a short relief (in writing)."),
                _p("ముందు అధిక వడ్డీ లోన్లు (కార్డు, యాప్స్) తీర్చండి.", "Clear the costliest loans first (cards, apps)."),
            ],
            "rules": [
                _p("Recovery agents ఉదయం 8 - సాయంత్రం 7 మధ్యలోనే, మర్యాదగా; ఇంటి వారిని, ఆఫీస్‌ని అవమానించకూడదు.",
                   "Recovery agents only between 8 am and 7 pm, politely; no shaming family or office.", "RBI"),
                _p("వేధిస్తే: బ్యాంక్ grievance → 30 రోజుల్లో తేలకపోతే RBI CMS (cms.rbi.org.in) / 14448.",
                   "If harassed: lender's grievance cell → not solved in 30 days: RBI CMS (cms.rbi.org.in) / 14448.", "RBI"),
            ],
            "careful": [
                _p("పాత లోన్ కట్టడానికి కొత్త అధిక వడ్డీ లోన్ తీసుకోకండి: అప్పు పెరుగుతుంది.",
                   "Don't take a new costly loan to pay an old one: the debt grows."),
                _p("'Settlement' చేస్తే సిబిల్‌లో 'settled' అని ఏళ్ల తరబడి ఉంటుంది.", "A 'settlement' shows as 'settled' on your report for years."),
            ],
        },
        "related": ["credit_score", "complaints_where"],
    },
    # ------------------------------------------------------------------------------------------------ cards
    {
        "id": "card_choose", "group": "cards", "te": "క్రెడిట్ కార్డ్ ఎలా ఎంచుకోవాలి", "en": "Choosing a credit card",
        "words": ["credit card", "which credit card", "first credit card", "క్రెడిట్ కార్డ్", "క్రెడిట్ కార్డు",
                  "కార్డు తీసుకోవాలా", "lifetime free card", "secured card", "card against fd"],
        "sections": {
            "how": [
                _p("మొదటి కార్డు: lifetime free / తక్కువ ఫీజు కార్డు; స్కోర్ లేకపోతే FD మీద కార్డు (secured).",
                   "First card: lifetime free / low fee; no score yet = a card against an FD (secured)."),
                _p("మీరు ఎక్కువ ఖర్చు చేసే దాని మీద (పెట్రోల్, కిరాణా, ఆన్‌లైన్) rewards చూడండి.",
                   "Pick rewards for where you spend most (fuel, groceries, online)."),
            ],
            "check": [_p("ఏడాది ఫీజు, waiver నియమం, వడ్డీ (నెలకు %), late fee, cash withdrawal ఛార్జీ.",
                         "Annual fee and waiver rule, interest (per month), late fee, cash withdrawal charge.")],
            "rules": [
                _p("మీ అనుమతి లేకుండా కార్డు పంపకూడదు, లిమిట్ పెంచకూడదు.", "No card or limit increase without your consent.", "RBI card rules"),
            ],
            "careful": [_p("Rewards కోసం అవసరం లేని ఖర్చు చేయకండి.", "Don't spend more just for rewards.")],
        },
        "related": ["card_use", "card_fees_close", "credit_score"],
    },
    {
        "id": "card_use", "group": "cards", "te": "కార్డు సరిగా వాడటం (minimum due ఉచ్చు)",
        "en": "Using a card well (the minimum due trap)",
        "words": ["minimum due", "minimum amount", "credit card bill", "interest free", "billing cycle", "card emi",
                  "మినిమమ్ డ్యూ", "కార్డు బిల్లు", "కార్డు వడ్డీ", "credit card interest"],
        "sections": {
            "what": [
                _p("బిల్లు మొత్తం గడువులోగా కడితే వడ్డీ లేదు (సుమారు 20-50 రోజులు, కొన్న రోజును బట్టి).",
                   "Pay the full bill by the due date and there is no interest (about 20-50 days, by purchase date)."),
                _p("Minimum due మాత్రమే కడితే మిగతా మొత్తం మీద నెలకు సుమారు 3-3.75% (ఏడాదికి 36-45%) వడ్డీ.",
                   "Paying only the minimum due leaves the rest at about 3-3.75% a month (36-45% a year)."),
            ],
            "do": [
                _p("Auto-pay 'total amount' మీద పెట్టండి. లిమిట్‌లో 30% లోపే వాడితే స్కోర్‌కి మంచిది.",
                   "Set auto-pay to 'total amount'. Using under 30% of the limit helps your score."),
            ],
            "careful": [
                _p("కార్డుతో ATM లో నగదు తీస్తే అదే రోజు నుంచి వడ్డీ + ఫీజు.", "Cash from an ATM on a card costs interest from day one + a fee."),
                _p("కార్డు నంబర్, CVV, OTP ఎవరికీ చెప్పకండి.", "Never share the card number, CVV or OTP."),
            ],
        },
        "pictures": [
            {"kind": "min_due", "balance": 50000, "monthly_rate": 3.5, "min_pct": 5, "min_floor": 200,
             "te": "₹50,000 బాకీ, ప్రతి నెల minimum due మాత్రమే కడితే", "en": "₹50,000 due, paying only the minimum each month"},
        ],
        "related": ["card_choose", "card_fees_close", "credit_score"],
    },
    {
        "id": "card_fees_close", "group": "cards", "te": "కార్డు ఫీజులు, మూసివేయడం", "en": "Card fees and closing a card",
        "words": ["close credit card", "card closure", "annual fee", "card fee", "కార్డు మూసివేయి", "కార్డు క్యాన్సల్",
                  "కార్డు ఫీజు", "unwanted card", "close", "క్లోజ్", "మూసే"],
        "sections": {
            "rules": [
                _p("బాకీ లేకపోతే మూసివేయమన్న 7 పని దినాల్లో మూసేయాలి; ఆలస్యం అయితే రోజుకు ₹500 మీకు చెల్లించాలి.",
                   "With no dues, the card must be closed within 7 working days of asking; after that they pay you ₹500 a day.",
                   "RBI card rules"),
                _p("మీరు అడగని కార్డు వచ్చి activate చేయకపోతే, మీకు ఖర్చు లేకుండా మూసేయాలి.",
                   "An unasked card you don't activate must be closed at no cost to you.", "RBI card rules"),
            ],
            "do": [_p("మూసివేయమని email / app లో రాతపూర్వకంగా అడిగి, reference నంబర్ ఉంచుకోండి.",
                      "Ask to close in writing (email / app) and keep the reference number.")],
            "careful": [_p("పాత కార్డు మూస్తే స్కోర్ కొద్దిగా మారొచ్చు; ఫీజు లేని పాత కార్డు ఉంచడం మంచిది కావచ్చు.",
                           "Closing an old card can move your score a little; an old free card may be worth keeping.")],
        },
        "related": ["card_use", "complaints_where"],
    },
    # ------------------------------------------------------------------------------------------------ score
    {
        "id": "credit_score", "group": "score", "te": "సిబిల్ / క్రెడిట్ స్కోర్", "en": "CIBIL / credit score",
        "words": ["cibil", "credit score", "cibil score", "credit report", "సిబిల్", "స్కోర్", "సిబిల్ స్కోర్",
                  "low cibil", "score improve"],
        "sections": {
            "what": [
                _p("స్కోర్ 300-900: మీరు అప్పులు ఎంత సరిగా తీరుస్తారో చెప్పే నంబర్. 750 పైన అంటే సాధారణంగా మంచిది.",
                   "Score 300-900: how well you repay. Above 750 is usually good."),
            ],
            "rules": [
                _p("ప్రతి credit bureau (CIBIL, Experian, Equifax, CRIF) నుంచి ఏడాదికి ఒకసారి పూర్తి రిపోర్ట్ ఉచితం.",
                   "One full report a year is free from each bureau (CIBIL, Experian, Equifax, CRIF).", "RBI"),
                _p("రిపోర్ట్‌లో తప్పు ఉంటే bureau కి / బ్యాంక్‌కి dispute వేయొచ్చు.", "Dispute any error with the bureau / lender."),
            ],
            "do": [
                _p("EMI, కార్డు బిల్లు ఒక్క రోజూ ఆలస్యం లేకుండా; కార్డు లిమిట్‌లో 30% లోపే; ఒకేసారి చాలా లోన్లకు అప్లై చేయకండి.",
                   "Never be late on EMIs / card bills; use under 30% of the limit; don't apply for many loans at once."),
            ],
            "careful": [_p("'సిబిల్ స్కోర్ పెంచుతాం, ఫీజు ఇవ్వండి' = మోసం.", "'We will raise your score for a fee' = fraud.")],
        },
        "related": ["loan_trouble", "card_use"],
    },
    # ------------------------------------------------------------------------------------------------ safety
    {
        "id": "money_frauds", "group": "safety", "te": "డబ్బు మోసాలు గుర్తించడం", "en": "Spotting money frauds",
        "words": ["fraud", "scam", "otp", "kyc update", "fake call", "fake agent", "policy bonus call", "మోసం", "స్కామ్",
                  "ఫేక్ కాల్", "kyc call", "lottery", "screen share", "anydesk"],
        "sections": {
            "careful": [
                _p("బ్యాంక్ / ఇన్సూరెన్స్ / RBI ఎప్పుడూ OTP, PIN, CVV అడగవు. అడిగితే ఫోన్ పెట్టేయండి.",
                   "Banks / insurers / RBI never ask for OTP, PIN or CVV. Hang up."),
                _p("'మీ పాలసీ బోనస్ వచ్చింది, ఫీజు కట్టండి' = ఇన్సూరెన్స్ మోసం; కంపెనీ నంబర్‌కే మీరే ఫోన్ చేసి అడగండి.",
                   "'Your policy bonus is ready, pay a fee' = insurance fraud; call the company's own number yourself."),
                _p("Screen share యాప్స్ (AnyDesk మొదలైనవి) ఎవరి మాటతోనూ వేయకండి.", "Never install screen-share apps because a caller says so."),
                _p("డబ్బు 'తీసుకోవడానికి' UPI PIN వేయాల్సిన పని లేదు; PIN అంటే డబ్బు పోతుంది.",
                   "You never enter a UPI PIN to receive money; a PIN means money goes out."),
            ],
            "do": [
                _p("డబ్బు పోతే వెంటనే 1930 కి కాల్ / cybercrime.gov.in; బ్యాంక్‌కి చెప్పి కార్డు / UPI బ్లాక్ చేయండి.",
                   "Lost money? Call 1930 / cybercrime.gov.in at once; tell the bank and block the card / UPI."),
                _p("డిపాజిట్ / పెట్టుబడి పేరుతో అడిగేవారు RBI కి తెలుసా అని sachet.rbi.org.in లో చూడండి.",
                   "Check deposit / investment offers on sachet.rbi.org.in."),
            ],
        },
        "related": ["complaints_where", "loan_apps"],
    },
    {
        "id": "complaints_where", "group": "safety", "te": "ఫిర్యాదు ఎక్కడ చేయాలి", "en": "Where to complain",
        "words": ["complaint", "ombudsman", "rbi complaint", "bank complaint", "consumer court", "ఫిర్యాదు",
                  "కంప్లైంట్", "బ్యాంక్ మీద ఫిర్యాదు", "grievance"],
        "sections": {
            "steps": [
                _p("1. ముందు బ్యాంక్ / కంపెనీ grievance cell కి రాతపూర్వకంగా. 2. reference నంబర్ ఉంచుకోండి.",
                   "1. First, in writing, to the bank / company's grievance cell. 2. Keep the reference number."),
                _p("బ్యాంక్ / NBFC / కార్డు / లోన్: 30 రోజుల్లో తేలకపోతే RBI CMS (cms.rbi.org.in), 14448.",
                   "Bank / NBFC / card / loan: not solved in 30 days → RBI CMS (cms.rbi.org.in), 14448.", "RBI"),
                _p("ఇన్సూరెన్స్: Bima Bharosa / 155255, తర్వాత Insurance Ombudsman.",
                   "Insurance: Bima Bharosa / 155255, then the Insurance Ombudsman.", "IRDAI"),
                _p("మ్యూచువల్ ఫండ్ / షేర్లు: SEBI SCORES. సైబర్ మోసం: 1930. వినియోగదారు సమస్య: 1915.",
                   "Mutual funds / shares: SEBI SCORES. Cyber fraud: 1930. Consumer problem: 1915."),
            ],
        },
        "related": ["claims_complaints", "loan_trouble"],
    },
    # ------------------------------------------------------------------------------------------------ savings
    {
        "id": "savings_basics", "group": "savings", "te": "పొదుపు మొదటి అడుగులు", "en": "First steps in saving",
        "words": ["savings", "fd", "rd", "ppf", "sip", "mutual fund", "emergency fund", "పొదుపు", "ఎఫ్‌డి", "సిప్",
                  "మ్యూచువల్ ఫండ్", "sukanya", "post office", "nps", "where to invest"],
        "sections": {
            "steps": [
                _p("1. 3-6 నెలల ఖర్చులు వెంటనే తీయగలిగేలా (savings / FD) ఉంచండి. 2. టర్మ్ + హెల్త్ ఇన్సూరెన్స్.",
                   "1. Keep 3-6 months of expenses ready (savings / FD). 2. Term + health insurance."),
                _p("3. అధిక వడ్డీ అప్పులు తీర్చండి. 4. తర్వాతే దీర్ఘకాల పొదుపు (PPF, SIP, NPS మొదలైనవి).",
                   "3. Clear costly debts. 4. Only then long-term saving (PPF, SIP, NPS and so on)."),
            ],
            "kinds": [
                _p("రిస్క్ తక్కువ: FD, RD, PPF, పోస్టాఫీస్ పథకాలు, సుకన్య సమృద్ధి (ఆడపిల్లకు). రిస్క్ ఉంది: మ్యూచువల్ ఫండ్లు, షేర్లు.",
                   "Low risk: FD, RD, PPF, post office schemes, Sukanya Samriddhi (girl child). With risk: mutual funds, shares."),
            ],
            "careful": [
                _p("'నెలకు 5% / రెట్టింపు గ్యారంటీ' = మోసం గుర్తు.", "'5% a month / double guaranteed' = a fraud sign."),
                _p("ఇది చదువు మాత్రమే; మీకు ఏది సరిపోతుందో SEBI / AMFI రిజిస్టర్ అయిన సలహాదారుని అడగండి.",
                   "This is for learning only; ask a SEBI / AMFI-registered person what fits you."),
            ],
        },
        "related": ["savings_plans", "money_frauds", "agent_mf"],
    },
    # ------------------------------------------------------------------------------------------------ agents
    {
        "id": "agent_insurance", "group": "agents", "side": "agent", "te": "పాలసీ / ఇన్సూరెన్స్ ఏజెంట్ (POSP)",
        "en": "Policy / insurance agent (POSP)",
        "words": ["insurance agent", "policy agent", "posp", "lic agent", "ఇన్సూరెన్స్ ఏజెంట్", "పాలసీ ఏజెంట్",
                  "agent licence", "sell insurance", "పాలసీ అమ్మాలి"],
        "sections": {
            "need": [
                _p("IRDAI లైసెన్స్ (కంపెనీ / broker ద్వారా ఏజెంట్ లేదా POSP), గుర్తింపు కార్డు, ప్రతి కంపెనీ ప్రోడక్ట్ పత్రాలు (brochure, policy wording).",
                   "An IRDAI licence (agent through an insurer / broker, or POSP), ID card, each product's papers (brochure, policy wording)."),
                _p("ప్రతి కస్టమర్ ఫైల్: అవసరాల లెక్క, ఇచ్చిన ఆప్షన్లు, కస్టమర్ ఎంచుకున్నది, సంతకం.",
                   "A file per customer: needs worked out, options shown, the customer's choice, signature."),
            ],
            "ask": [
                _p("వయసు, కుటుంబం, నెల ఆదాయం, ఉన్న అప్పులు, ఇప్పటికే ఉన్న పాలసీలు.", "Age, family, monthly income, loans, existing policies."),
                _p("జబ్బులు, మందులు, సిగరెట్ / మద్యం, ప్రమాదకర పని: నిజంగా రాయమని చెప్పండి.",
                   "Illnesses, medicines, smoking / drinking, risky work: tell them to write the truth."),
                _p("ప్రతి ఏడాది ఎంత కట్టగలరు, ఎన్నేళ్లు.", "How much they can pay every year, and for how many years."),
            ],
            "docs": [_p("KYC (Aadhaar, PAN), ఫోటో, ఆదాయ పత్రం (పెద్ద కవర్‌కి), బ్యాంక్ వివరాలు, నామినీ వివరాలు, మెడికల్ రిపోర్ట్స్ (అడిగితే).",
                        "KYC (Aadhaar, PAN), photo, income proof (for big cover), bank details, nominee details, medical reports (if asked).")],
            "do": [
                _p("ముందు term + health, తర్వాత పొదుపు: అవసరానికి సరిపడేదే చెప్పండి.", "Term + health first, savings later: suggest what fits the need."),
                _p("2-3 కంపెనీల పోలిక చూపించండి: ప్రీమియం, కవర్, claim ratios (సంవత్సరంతో), exclusions.",
                   "Show 2-3 companies side by side: premium, cover, claim ratios (with the year), exclusions."),
                _p("Renewal గుర్తు చేయండి; క్లెయిమ్ సమయంలో కుటుంబం పక్కన ఉండండి: అదే మీ పేరు పెంచుతుంది.",
                   "Remind customers about renewals; stand with the family at claim time: that builds your name."),
            ],
            "careful": [
                _p("ప్రపోజల్ ఫారం కస్టమర్ తరఫున మీరే నింపి జబ్బులు దాచకండి: క్లెయిమ్ పోతుంది, మీ లైసెన్స్ పోవచ్చు.",
                   "Never fill the proposal for the customer and hide illnesses: the claim fails and your licence can go."),
                _p("కమీషన్‌లో భాగం తిరిగి ఇస్తానని (rebate) ఆఫర్ చేయకూడదు.", "Don't offer part of your commission back (rebate).",
                   "Insurance Act 1938, Section 41"),
                _p("'FD లాంటిది', 'గ్యారంటీ డబుల్' అని అమ్మకండి (mis-selling).", "Never sell it as 'like an FD' or 'guaranteed double' (mis-selling)."),
                _p("కస్టమర్ ప్రీమియం నగదు మీ ఖాతాకు తీసుకోకండి; నేరుగా కంపెనీకే.", "Never take premium into your own account; it goes to the insurer."),
            ],
        },
        "related": ["ins_company_check", "term_insurance", "health_insurance"],
    },
    {
        "id": "agent_loan", "group": "agents", "side": "agent", "te": "లోన్ ఏజెంట్ (DSA) & లోన్ ప్రాసెసింగ్",
        "en": "Loan agent (DSA) & loan processing",
        "words": ["loan agent", "dsa", "loan processing", "loan file", "loan login", "sanction", "disbursal",
                  "లోన్ ఏజెంట్", "లోన్ ప్రాసెసింగ్", "లోన్ ఫైల్", "శాంక్షన్", "డిస్బర్స్", "dsa code"],
        "sections": {
            "need": [
                _p("ప్రతి బ్యాంక్ / NBFC తో రాతపూర్వక ఒప్పందం (DSA code), ఆ బ్యాంక్ ఇచ్చిన ID కార్డు, అధికారిక రేట్లు / ఫీజుల లిస్ట్.",
                   "A written agreement with each bank / NBFC (DSA code), the lender's ID card, its official rates / fees list."),
            ],
            "ask": [
                _p("ఎంత కావాలి, ఎందుకు, ఎన్ని నెలల్లో కట్టగలరు; జీతం / వ్యాపారం; నెల ఆదాయం; ఇప్పటి EMIలు.",
                   "How much, for what, in how many months; salaried / business; monthly income; current EMIs."),
                _p("ముందు సిబిల్ స్కోర్ (కస్టమర్ అనుమతితో); గతంలో ఆలస్యాలు, settlements ఉన్నాయా.",
                   "Credit score first (with consent); any past delays or settlements."),
            ],
            "docs": [
                _p("జీతం ఉద్యోగి: KYC, 3-6 నెలల జీతం స్లిప్, 6 నెలల బ్యాంక్ స్టేట్‌మెంట్, Form 16.",
                   "Salaried: KYC, 3-6 months salary slips, 6 months bank statement, Form 16."),
                _p("వ్యాపారి: KYC, Udyam / GST, 1-2 ఏళ్ల ITR, 12 నెలల బ్యాంక్ స్టేట్‌మెంట్, షాప్ ఫోటో / అడ్రస్ ప్రూఫ్.",
                   "Business: KYC, Udyam / GST, 1-2 years ITR, 12 months bank statement, shop photo / address proof."),
                _p("ఆస్తి లోన్ అయితే: sale deed, EC, approved plan, tax receipts, link documents.",
                   "Property loans: sale deed, EC, approved plan, tax receipts, link documents."),
            ],
            "steps": [
                _p("1. అర్హత లెక్క (ఆదాయం, EMIలు, స్కోర్) 2. సరిపడే 2-3 బ్యాంకులు ఎంచుకోవడం 3. పత్రాలు సేకరణ.",
                   "1. Eligibility (income, EMIs, score) 2. pick 2-3 fitting lenders 3. collect documents."),
                _p("4. Login (బ్యాంక్‌లో ఫైల్ పెట్టడం) 5. Verification (ఫోన్ / ఇంటికి / షాప్‌కి) 6. Legal + valuation (ఆస్తి లోన్‌కి).",
                   "4. Login (file with the lender) 5. verification (phone / home / shop visit) 6. legal + valuation (property loans)."),
                _p("7. Sanction letter + KFS (APR, మొత్తం కట్టేది) కస్టమర్‌కి చూపించడం 8. Agreement + NACH / e-mandate 9. Disbursal 10. ప్రతి దశ కస్టమర్‌కి చెప్పడం.",
                   "7. Sanction letter + KFS (APR, total payable) shown to the customer 8. agreement + NACH / e-mandate 9. disbursal 10. update the customer at every step."),
            ],
            "compare": [
                _p("ఒకే మొత్తం, ఒకే నెలలకు బ్యాంకుల ఆఫర్ల పట్టిక: APR, EMI, ఫీజు, insurance, prepayment, ఎన్ని రోజులు. ASKODOX 'పోల్చండి' లెక్కిస్తుంది.",
                   "One table of offers for the same amount and months: APR, EMI, fee, insurance, prepayment, days. ASKODOX 'Compare' works it out."),
            ],
            "careful": [
                _p("కస్టమర్ నుంచి నగదు, 'ఫైల్ ఛార్జ్' తీసుకోకండి: ఫీజులు KFS లో ఉన్నవే, బ్యాంక్‌కే.",
                   "Never take cash or 'file charges' from the customer: fees are only those in the KFS, paid to the lender."),
                _p("నకిలీ జీతం స్లిప్, నకిలీ స్టేట్‌మెంట్ = మోసం కేసు; ఎప్పుడూ చేయకండి.", "Fake salary slips / statements = fraud case; never."),
                _p("కస్టమర్ పత్రాలు, Aadhaar కాపీలు భద్రంగా; పని అయ్యాక వాడకండి, షేర్ చేయకండి.",
                   "Keep customers' papers and Aadhaar copies safe; never reuse or share them."),
                _p("చాలా బ్యాంకుల్లో ఒకేసారి login చేస్తే స్కోర్ పడొచ్చు; సరిపడే వాటిలోనే.", "Logging in at many lenders at once can lower the score; choose only suitable ones."),
            ],
        },
        "pictures": [
            {"kind": "emi", "amount": 500000, "months": 60, "rates": [10.5, 13, 16],
             "te": "₹5 లక్షలు, 5 ఏళ్లు: బ్యాంకు రేటు మారితే మొత్తం వడ్డీ", "en": "₹5 lakh for 5 years: total interest by rate"},
        ],
        "related": ["loan_basics", "loan_compare", "credit_score"],
    },
    {
        "id": "agent_real_estate", "group": "agents", "side": "agent", "te": "రియల్ ఎస్టేట్ ఏజెంట్", "en": "Real estate agent",
        "words": ["real estate agent", "property agent", "broker", "rera", "plot", "site", "flat sale",
                  "రియల్ ఎస్టేట్", "బ్రోకర్", "ప్లాట్", "స్థలం", "రెరా", "ఇల్లు అమ్మాలి", "registration", "రిజిస్ట్రేషన్"],
        "sections": {
            "need": [
                _p("రాష్ట్ర RERA లో ఏజెంట్ రిజిస్ట్రేషన్ (RERA ప్రాజెక్టులు అమ్మడానికి తప్పనిసరి).",
                   "Agent registration with the state RERA (needed to sell RERA projects).", "RERA Act 2016, Section 9"),
                _p("అమ్మేవారితో రాతపూర్వక ఒప్పందం: ధర, కమీషన్ %, ఎన్ని రోజులు, ఎవరు ఇస్తారు.",
                   "A written deal with the seller: price, commission %, days, who pays it."),
            ],
            "ask": [
                _p("అమ్మేవారిని: యజమాని ఎవరు, పత్రాలు, లోన్ / తాకట్టు ఉందా, కోర్టు కేసులు, వారసుల సంతకాలు కావాలా.",
                   "Seller: who owns it, papers, any loan / mortgage, court cases, do heirs need to sign."),
                _p("కొనేవారిని: బడ్జెట్, లోన్ కావాలా, ఎక్కడ, ఎంత స్థలం, ఎప్పటికి.", "Buyer: budget, loan needed, where, size, by when."),
            ],
            "docs": [
                _p("Sale deed + link documents (30 ఏళ్లు), EC (Encumbrance Certificate), పాస్ బుక్ / అడంగల్ / 1-B (వ్యవసాయ భూమి), mutation.",
                   "Sale deed + link documents (30 years), EC (encumbrance certificate), pass book / adangal / 1-B (farm land), mutation."),
                _p("Layout approval (DTCP / HMDA / పంచాయతీ), building plan, ఆస్తి పన్ను రసీదులు, NALA (వ్యవసాయ భూమి ఇళ్లకు మార్చితే).",
                   "Layout approval (DTCP / HMDA / panchayat), building plan, property tax receipts, NALA (farm land changed to plots)."),
                _p("Builder ప్రాజెక్ట్: RERA నంబర్, ప్రాజెక్ట్ వివరాలు RERA website లో.", "Builder project: RERA number and details on the RERA website."),
            ],
            "steps": [
                _p("1. పత్రాలు లాయర్‌తో చెక్ 2. సైట్ విజిట్, హద్దులు, రోడ్డు 3. ధర ఒప్పందం 4. టోకెన్ / అగ్రిమెంట్ 5. లోన్ (ఉంటే) 6. సబ్ రిజిస్ట్రార్ వద్ద రిజిస్ట్రేషన్ 7. mutation, కరెంట్ / నీళ్ళు / పన్ను పేరు మార్పు.",
                   "1. Lawyer checks papers 2. site visit, boundaries, road 3. price deal 4. token / agreement 5. loan (if any) 6. registration at the sub-registrar 7. mutation, power / water / tax name change."),
            ],
            "rules": [
                _p("RERA ప్రాజెక్ట్‌లో రాతపూర్వక agreement for sale రిజిస్టర్ కాకుండా 10% కంటే ఎక్కువ అడ్వాన్స్ తీసుకోకూడదు.",
                   "In a RERA project, no more than 10% advance before a registered agreement for sale.", "RERA Act 2016, Section 13"),
                _p("₹50 లక్షలు, అంతకంటే ఎక్కువ ఆస్తి కొంటే కొనేవారు 1% TDS కట్టాలి.",
                   "Buying property of ₹50 lakh or more: the buyer deducts 1% TDS.", "Income Tax Act, Section 194-IA"),
            ],
            "compare": [
                _p("ఒకే ప్రాంతంలో 3 ఆస్తులు: చదరపు గజానికి / అడుగుకి ధర, approval, రోడ్డు వెడల్పు, ఫేసింగ్, లోన్ వస్తుందా, రిజిస్ట్రేషన్ విలువ.",
                   "3 properties in one area: price per sq yard / ft, approval, road width, facing, loan possible, registration value."),
            ],
            "careful": [
                _p("ఒకే స్థలం ఇద్దరికి అమ్మడం (double registration) కేసులు ఉంటాయి: రిజిస్ట్రేషన్ ముందు EC మళ్ళీ తీయండి.",
                   "The same plot is sometimes sold twice: take a fresh EC right before registration."),
                _p("అడ్వాన్స్ నగదుగా వద్దు; బ్యాంక్ ద్వారా, రసీదుతో.", "Do not give the advance in cash; pay through the bank and get a receipt."),
                _p("ప్రభుత్వ / అసైన్డ్ / వివాద భూములు అమ్మకండి.", "Never sell government / assigned / disputed land."),
            ],
        },
        "related": ["home_loan", "agent_loan"],
    },
    {
        "id": "agent_mf", "group": "agents", "side": "agent", "te": "మ్యూచువల్ ఫండ్ డిస్ట్రిబ్యూటర్", "en": "Mutual fund distributor",
        "words": ["mutual fund distributor", "arn", "amfi", "nism", "mf distributor", "sip agent", "మ్యూచువల్ ఫండ్ డిస్ట్రిబ్యూటర్",
                  "ఏఆర్ఎన్", "mutual fund agent"],
        "sections": {
            "need": [
                _p("NISM Series V-A సర్టిఫికెట్ + AMFI ARN; గడువు ముందే renew (CPE).", "NISM Series V-A certificate + AMFI ARN; renew (CPE) before expiry."),
            ],
            "ask": [_p("లక్ష్యం, ఎన్నేళ్లు, రిస్క్ ఎంత తట్టుకోగలరు, emergency fund ఉందా, ఇన్సూరెన్స్ ఉందా.",
                       "Goal, years, risk they can bear, emergency fund ready, insurance in place.")],
            "docs": [_p("KYC (PAN, Aadhaar), బ్యాంక్ వివరాలు, నామినీ, FATCA.", "KYC (PAN, Aadhaar), bank details, nominee, FATCA.")],
            "careful": [
                _p("లాభం గ్యారంటీ అని చెప్పకూడదు; 'మార్కెట్ రిస్క్' స్పష్టంగా చెప్పండి.", "Never promise returns; state market risk clearly."),
                _p("కస్టమర్ డబ్బు మీ ఖాతాకు కాదు, నేరుగా ఫండ్‌కే.", "Customer money goes straight to the fund, never your account."),
            ],
        },
        "related": ["savings_basics", "complaints_where"],
    },
]
