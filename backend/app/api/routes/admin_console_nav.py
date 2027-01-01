"""ONE map of the Command Center console (/admin/console).

Main heading -> category -> page, each page exactly once (no duplicates).
Owner rule (2026-10-27): every name and guide line is ONE mixed Telugu-English
text, the way the team speaks ("Payment స్థితి", "Orders చూడండి") -- business /
tech words stay English, actions / status / warnings in simple Telugu. Never an
English line plus a Telugu copy of it. The console draws its sidebar, the home
grid, the section grids, the breadcrumbs, the page search and the per-page guide
from this list only.

A page is either a console view (``view``, drawn by a JS function of the same
name, gated by ``perm``) or a schema resource (``res``; its permission comes
from the platform schema). ``tests/test_admin_console_nav.py`` checks that
every console view and every schema resource is listed exactly once.
"""
from __future__ import annotations

from typing import Any, Dict, List


def _v(view: str, perm: str, label: str, what: str, do: str) -> Dict[str, str]:
    return {"id": view, "perm": perm, "label": label, "what": what, "do": do}


def _r(res: str, label: str, what: str, do: str) -> Dict[str, str]:
    return {"id": "r:" + res, "res": res, "label": label, "what": what, "do": do}


def _cat(label: str, items: List[Dict[str, str]]) -> Dict[str, Any]:
    return {"label": label, "items": items}


NAV: List[Dict[str, Any]] = [
    {"id": "today", "icon": "⭐", "color": "#5b3df5", "label": "ఈరోజు పని",
     "what": "ఇక్కడ మొదలుపెట్టండి: ఇప్పుడు మీరు చూడాల్సినవి.",
     "cats": [
         _cat("ఇక్కడ మొదలుపెట్టండి", [
             _v("today", "finance:view", "ఆస్కోడాక్స్ ఈ రోజు",
                "ఒకే పేజీలో కంపెనీ: వచ్చిన డబ్బు, ఖర్చు, ఒక ఆర్డర్ ఖర్చు, ట్రయల్స్, ఎక్కడ ఆగుతున్నారు, కేర్, ఏజెంట్ల రిపోర్ట్లు.",
                "రోజూ ఉదయం ముందు ఇది చూడండి. ధరలు, హద్దులు కింద బాక్స్‌ల్లో మార్చి Save నొక్కండి."),
             _v("chief", "support:view", "కొనుగోలు అమ్మకాల CEO",
                "ప్రతి నిమిషం ప్రతి ఆర్డర్‌ని చూస్తుంది: ఎక్కడ ఆగింది, ఏం చేసింది, ఏది సరైంది.",
                "'మనిషి చూడాలి' అన్నవి ముందు చూడండి. మిగతావి ఏజెంటే చూసుకుంటుంది."),
             _v("meeting", "staff:manage", "AI టీమ్ మీటింగ్",
                "ఆరుగురు AI టీమ్ వాళ్ళు నిన్నటి లెక్క ఒక్కొక్కరుగా మాటల్లో చెప్తారు. మధ్యలో మీరు అడగొచ్చు. చివర్లో ఒకే నిర్ణయం, అది మీదే.",
                "'మీటింగ్ మొదలుపెట్టండి' నొక్కి వినండి. ఏదైనా అడగాలంటే మైక్ నొక్కండి, లేదా రాయండి."),
             _v("dashboard", "overview:view", "Dashboard",
                "మొత్తం platform live లెక్కలు: కొనేవాళ్ళు, అమ్మేవాళ్ళు, requests, ఆదాయం, alerts.",
                "ముందు Alerts card చూడండి; ప్రతి warning కి ఇచ్చిన పేజీ open చేయండి."),
             _v("workqueue", "overview:view", "నా Work Queue",
                "నిజమైన records నుండి లెక్కించిన మీ పని: ఎరుపు = వెంటనే, orange = త్వరలో.",
                "ఎరుపు వాటితో మొదలుపెట్టండి. 'ఇది వివరించు' నొక్కితే ఏమైంది, ఎందుకు, ఏం చేయాలో చెబుతుంది."),
             _v("approvals", "approvals:view", "Approval కోసం ఆగినవి",
                "జరగడానికి ముందు owner / manager OK కోసం ఆగి ఉన్న మార్పులు.",
                "ఒక్కొక్కటి open చేసి, మార్పు చదివి, Approve లేదా Reject చేయండి."),
             _v("assistant", "overview:view", "Admin Assistant ని అడగండి",
                "English లేదా తెలుగులో అడగండి; సమాధానాలు record అయిన డేటా నుండే వస్తాయి.",
                "'ఏవి review కావాలి?' లాంటి ప్రశ్న type చేయండి. command screen మాత్రమే తెరుస్తుంది; మీరు confirm చేయకుండా ఏదీ save కాదు."),
         ]),
     ]},
    {"id": "insights", "icon": "📊", "color": "#0e9384", "label": "Analytics & సూచనలు",
     "what": "లెక్కలు, trends, ఏది ఎందుకు పెరిగింది / తగ్గింది.",
     "cats": [
         _cat("లెక్కలు", [
             _v("alerts", "overview:view", "హెచ్చరికలు",
                "Quota అయిపోవడం, key, build fail, affiliate items, errors, మన బిల్లులు: తప్పు జరిగితే ఇక్కడ, phone కి కూడా.",
                "ఎరుపు వాటిని ముందు చూడండి. సరైపోతే హెచ్చరిక తనంతట తనే పోతుంది."),
             _v("ownbills", "finance:view", "మన బిల్లులు & GST",
                "ASKODOX కట్టే బిల్లులు (Claude, Google, Railway…): PDF, మొత్తం, GST నెల వారీగా.",
                "నారింజ రంగు బిల్లులు సరిచూసి, నెల ఫైల్ download చేసి CA కి పంపండి."),
             _v("costbook", "finance:view", "ఖర్చు, రూపాయల్లో",
                "మనకి నిజంగా ఎంత ఖర్చు అయింది, మన రేటుకి ఎంత: ఏ పనికి, ఏ గంటలో, రాత్రి, నెల మొత్తం, ఏ ఊరి షాపులు.",
                "పైన రోజు లేదా నెల ఎంచుకోండి. 'Excel కి' నొక్కితే అవే లెక్కలు file గా వస్తాయి."),
             _v("joined", "analytics:view", "చేరినవాళ్ళు",
                "ఎంతమంది ఎలా చేరుతున్నారు, ఎక్కడ ఆగుతున్నారు, మళ్ళీ వస్తున్నారా, ఏం వాడుతున్నారు.",
                "పైన 7, 30, 90 రోజులు ఎంచుకోండి. 'ఇక్కడ ఆగినవాళ్ళు' ఎక్కువున్న అడుగు ముందు సరిచేయాలి."),
             _v("usage", "analytics:view", "వాడకం రిపోర్ట్",
                "ఎవరెవరు ఎంత వాడుతున్నారు, సొంతానికా వ్యాపారానికా, ఏ వ్యాపారం ఎంత, రోజూ వాడేవాళ్ళు.",
                "పైన రోజులు ఎంచుకోండి. 'ఎదగడానికి ప్రశ్నలు' card లో ప్రతి జవాబు కింద ఉన్న button నొక్కండి."),
             _v("analytics", "analytics:view", "Analytics",
                "రోజు, category, ఊరు వారీగా searches, requests, orders మరియు funnel.",
                "పైన days / category / place ఎంచుకోండి. రెండు funnel steps మధ్య పెద్ద తగ్గుదల = అక్కడ జనం వదిలేస్తున్నారు."),
             _v("outbound", "analytics:view", "బయటి sites కి వెళ్ళినవాళ్ళు",
                "యాప్ నుంచి Amazon, Flipkart, insurance, ఇతర sites కి రోజూ ఎన్ని taps, ఎంతమంది users, ఏ category, ఏ search నుంచి, ఏ state నుంచి.",
                "Partner తో మాట్లాడే ముందు ఆ site row లో 'Partner report PDF' నొక్కి పంపండి: మొత్తాలు మాత్రమే, పేర్లు / నంబర్లు ఉండవు."),
             _v("rechargeshops", "support:view", "రీఛార్జ్ / బిల్ షాప్స్",
                "Users కోసం దగ్గర్లో షాప్‌లు చేసే రీఛార్జ్ / బిల్ రిక్వెస్ట్‌లు: షాప్స్, strikes, 'రాలేదు' tickets, షాప్ దొరకని demand.",
                "కొత్త షాప్‌కి owner phone + UPI పెట్టండి; ticket వస్తే షాప్‌కి call చేసి refund చూసుకోండి."),
             _v("shopretention", "analytics:view", "Shops వాడకం",
                "Shops చేరాక ASKODOX ని వాడుతూనే ఉన్నాయా: ఈ వారం వాడినవి, నెమ్మదిస్తున్నవి, ఆపేసినవి, నెల తర్వాత కూడా మిగిలినవి.",
                "'నెమ్మదిస్తున్నవి' list లోని shops కి ముందు call చేయండి; 'ఎప్పుడూ వాడనివి' కి setup లో సాయం చేయండి."),
             _v("automations", "analytics:view", "ఆగిన Shops & AI ఖర్చు guard",
                "నెమ్మదించిన / ఆగిపోయిన shops call list, వాళ్ళ owners కి help push, ఈ రోజు AI ఖర్చు budget లో ఎంత.",
                "List లోని shops కి ముందు call చేయండి; 'Help push పంపు' వారానికి ఒక్కసారే వెళ్తుంది. AI budget ని Settings లో automation.ai_cost_daily_inr గా పెట్టండి."),
             _v("phonereports", "analytics:view", "Phone reports",
                "Users 'పంపు' నొక్కి పంపిన ఫోన్ ఆరోగ్యం reports: ఏ brand ఫోన్లలో ఏ setting వల్ల payment voice ఆగుతోంది.",
                "ఎక్కువ సమస్యలు ఉన్న brand కి ఆ settings page మాటలు ముందు సరిచేయండి. ఇక్కడ user number పూర్తిగా కనిపించదు."),
             _v("featurerequests", "analytics:view", "యాప్ లో లేనివి కావాలన్నవి",
                "గైడ్ తో మాట్లాడిన వాళ్ళు యాప్ లో లేని ఫీచర్ కావాలని, తమ అనుమతితో (పేరు లేకుండా) పంపినవి. ఎక్కువమంది అడిగినవి పైన.",
                "ఎక్కువమంది అడిగినదాన్ని 'చేస్తున్నాం' గా మార్చండి; తయారయ్యాక 'అయింది' నొక్కితే 'చెప్పండి' అన్నవాళ్ళకు తెలుస్తుంది."),
             _v("pagefeedback", "analytics:view", "పేజీ సలహాలు",
                "పేజీ పని అయ్యాక 'అర్థమైందా?' కి వచ్చిన అవును / కాదు, మాట / ఫోటో / వీడియో సలహాలు, టెస్టర్ గ్రూప్ వారీగా.",
                "ఎక్కువమందికి ఇబ్బంది ఉన్న పేజీ ముందు సరిచేయండి; 'మార్చాం' నొక్కితే చెప్పినవాళ్ళకు push వెళ్తుంది. నంబర్ చివరి 4 అంకెలే."),
             _v("skills", "analytics:view", "AI తయారు చేసిన Skills",
                "Users అడిగిన పనికి ASKODOX తానే తయారు చేసిన skills. Judge agent test చేసి, అందరికీ ఉపయోగపడేవి తానే అందరికీ ఇచ్చింది; test fail / సురక్షితం కానివి ఆగాయి.",
                "ఏదైనా skill సరిగా లేదనిపిస్తే 'వెనక్కి తీసుకో' నొక్కండి: కొత్తవాళ్ళకు రాదు (ఇప్పటికే వాడుతున్నవాళ్ళ copy వాళ్ళది)."),
             _v("guidefeedback", "analytics:view", "గైడ్ అర్థమైందా",
                "ఏ పేజీ గైడ్ జనానికి అర్థం కాలేదు: 'అర్థం కాలేదు' ఎన్నిసార్లు, సులభంగా చెప్పాక / స్క్రీన్‌పై చూపించాక / చాట్‌కి చెప్పాల్సి వచ్చినవి.",
                "పైన ఉన్న పేజీల గైడ్ మాటలు (లేదా ఆ పేజీనే) ముందు మార్చండి — sales executive అవసరం తగ్గుతుంది."),
             _v("outcomes", "analytics:view", "Outcomes & లోటులు",
                "Customers అడిగినా మనం ఇవ్వలేకపోయినవి.",
                "ఆ లోటుల కోసం sellers ని పిలవండి లేదా catalogue లో items చేర్చండి."),
             _v("eadash", "early_access:view", "Early Access Dashboard",
                "Testers app ఎలా వాడుతున్నారు, వాళ్ళ feedback, app errors.",
                "కొత్త feedback రోజూ చదవండి; మళ్ళీ మళ్ళీ వచ్చే errors ని incidents పేజీలో చూడండి."),
             _v("events", "analytics:view", "Events వరుస",
                "ఇటీవలి platform events వరుస (search, request, order...).",
                "ఒక flow నిజంగా జరిగిందో లేదో చూడటానికి; మామూలుగా Analytics పేజీ చాలు."),
         ]),
         _cat("AI సూచనలు", [
             _v("insights", "insights:view", "AI సూచనలు",
                "తీవ్రత, నమ్మకం, కారణం కావచ్చు, ఏం చేయాలి — ఇవన్నీ ఉన్న సూచనలు.",
                "ముందు HIGH వాటిపై పని చేయండి. 'Possible reason' నిరూపణ కాదు - evidence చూడండి."),
             _v("demand", "demand:view", "Demand సమాచారం",
                "ఊరు, budget వారీగా జనం ఎక్కువగా వెతికేవి, ఏ sellers కి alert వెళ్ళింది.",
                "Demand ఎక్కువ, sellers తక్కువ ఉన్నవి చూసి sellers ని పిలవండి."),
             _r("demand_alert_rules", "Demand Alert Rules",
                "Demand alert ఎప్పుడు, ఎవరికి వెళ్ళాలి (cooldown, రోజుకు max తో).",
                "Rule స్ తక్కువగా, స్పష్టంగా ఉంచండి; మార్చాక Demand intelligence చూడండి."),
         ]),
         _cat("Search ఫలితాలు", [
             _v("resultdiag", "requests:view", "Results పరిశీలన",
                "ఒక search లో result ఎందుకు వచ్చింది / రాలేదు: sources, filters, ranking.",
                "Customer మాటలు type చేయండి; 'rejected' లో ఏది ఎందుకు తీసేశారో చూడండి."),
         ]),
     ]},
    {"id": "money", "icon": "💰", "color": "#039855", "label": "డబ్బు & Payments",
     "what": "ఆదాయం, చెల్లింపులు, commissions, rewards, plans.",
     "cats": [
         _cat("Revenue", [
             _v("revcmd", "revenue:view", "Revenue Command Center",
                "Partner, source వారీగా confirmed + paid ఆదాయం, 'ఎందుకు పెరిగింది / తగ్గింది' తో.",
                "CONFIRMED వాటిని నమ్మండి; POSSIBLE వాటిని check చేసి తర్వాతే పని చేయండి."),
             _v("ledger", "finance:view", "Revenue Ledger",
                "Record అయిన ప్రతి ఆదాయ entry, కొత్తది ముందు. Entries ఎప్పుడూ మార్చబడవు.",
                "తప్పు ఉంటే సరిచేసే entry వేయండి, delete చేయకండి."),
             _v("transactions", "finance:view", "అన్ని Transactions",
                "అన్ని డబ్బు లావాదేవీలు ఒకే list లో: orders, refunds, settlements.",
                "State తో filter చేయండి; FAILED / DISPUTED వాటిని follow-up చేయండి."),
         ]),
         _cat("Payments", [
             _v("payments", "payments:view", "Payment స్థితి",
                "Customer చెల్లింపులు, gateway నుండి వచ్చిన నిజమైన స్థితి.",
                "PAID అంటేనే డబ్బు వచ్చింది. QR చూపించడం payment కాదు."),
             _v("billingadmin", "growth:view", "Billing, Gateways & Push",
                "Razorpay / Cashfree setup, TEST లేదా LIVE mode, push settings.",
                "Key మార్చిన ప్రతిసారీ gateway check చేయండి. LIVE కి owner server approval కావాలి."),
             _v("shopplans", "growth:view", "షాప్ Plans",
                "నెల plans (100 / 300 / 1,000 ఆర్డర్లు), కెమెరా: switch (OFF / TEST / ON), త్వరలో ఉన్నవి, ఎన్ని షాపులు తీసుకున్నాయి.",
                "ముందు TEST లో billing testers తో చూడండి. ON కి AI Credits charging, Google Play Billing రెండూ కావాలి. ధర Plans లో (audience shop)."),
             _v("aicredits", "growth:view", "AI Credits",
                "Pay-as-you-go AI: charging switch, ఒక్కో AI వాడకానికి రేటు (paise), రోజుకు ఉచిత వాడకాలు, ledger totals.",
                "నిజమైన AI + GST + gateway ఖర్చు చూశాకే రేట్లు పెట్టండి. Packs ని Plans లో (audience ai_credits) sale లో పెట్టండి."),
         ]),
         _cat("Commissions & Rewards", [
             _v("commissions", "commissions:view", "Commission Dashboard",
                "Affiliate commissions: expected, confirmed, paid. Clicks ని sales గా లెక్కించం.",
                "Partner reports / postbacks import చేయండి; OVERDUE వాటిని follow-up చేయండి."),
             _v("rewards", "rewards:view", "Rewards Ledger",
                "Customer rewards: పని పూర్తయ్యాకే వస్తాయి, approval తర్వాతే pay.",
                "Approve చేసి, నిజంగా pay చేశాకే PAID పెట్టండి."),
         ]),
         _cat("Plans", [
             _v("plansadmin", "growth:view", "Plans & ధరలు",
                "Buyers, sellers, partners కోసం subscription plans.",
                "Live pricing ఆన్ చేసినప్పుడే paid plans అమ్మకానికి వస్తాయి."),
             _r("subscription_promos", "Subscription ఆఫర్లు",
                "Plans పై discounts, trial offers.",
                "Start / end తేదీలు పెట్టండి; గడువు అయిపోతే అదే ఆగిపోతుంది."),
             _v("radioadmin", "growth:view", "Travel Radio (Test మాత్రమే)",
                "Travel Radio add-on అంతర్గత test; అమ్మకానికి లేదు.",
                "Testers కి PROMOTIONAL passes మాత్రమే ఇవ్వండి."),
         ]),
     ]},
    {"id": "growth", "icon": "📣", "color": "#dd2590", "label": "Growth & Offers",
     "what": "Ads, offers, referrals, affiliate links — అన్నీ ఇక్కడే.",
     "cats": [
         _cat("Ads & Campaigns", [
             _v("sponsored", "sponsored:view", "Sponsored Campaigns",
                "Results లో చూపించే paid ads, budget మరియు reach తో.",
                "Budget, end date చూడండి; clicks రాని campaign ని pause చేయండి."),
             _r("promotion_campaigns", "Targeted Promotions",
                "ఎంచుకున్న users గుంపుకు సందేశాలు (role, ఊరు, ఆసక్తి వారీగా).",
                "Audience చిన్నగా, సంబంధితంగా ఉంచండి; users వీటిని ఆపేయగలరు."),
         ]),
         _cat("Offers", [
             _v("benefits", "growth:view", "Offers & Coupons",
                "Customers కి చూపించే verified offers, cashback, Scratch & Reveal.",
                "బయటి offer చూపించాలంటే దాని source link, verified తేదీ కావాలి."),
             _r("merchant_offers", "Shop ఆఫర్లు",
                "Sellers / shops తమ items కోసం పెట్టిన offers.",
                "కొత్తవి review చేయండి; తప్పుదారి పట్టించే ధరలను reject చేయండి."),
         ]),
         _cat("Referrals", [
             _v("referrals", "growth:view", "Referrals",
                "ఎవరు ఎవరిని పిలిచారు, ఏ invites నిజమైన users అయ్యాయి.",
                "ఒకే నంబర్ నుండి చాలా invites ఉంటే - దుర్వినియోగం కావచ్చు."),
             _r("referral_credit_rules", "Referral Credit Rules",
                "ఒక invite కి ఎంత credit, ఎప్పుడు వస్తుంది.",
                "కొత్త invites కే rule మార్చండి; పాతవి వాటి rule తోనే ఉంటాయి."),
         ]),
         _cat("Affiliate Links", [
             _r("affiliate_programs", "Affiliate Programs",
                "మనకు commission ఇచ్చే partner programs (Amazon, Flipkart...).",
                "ప్రతి program commission నిబంధనలు, status update గా ఉంచండి."),
             _r("affiliate_links", "Affiliate Links",
                "Partner products కి tracked links.",
                "చేర్చాక link test చేయండి; పని చేయని link = నష్టం."),
             _r("smart_links", "Smart Links",
                "జనాన్ని app కు, deal కు లేదా పేజీకి పంపే tracked links.",
                "ఒక campaign కి ఒక smart link వాడండి, అప్పుడు పోల్చవచ్చు."),
         ]),
     ]},
    {"id": "catalogue", "icon": "🛍️", "color": "#f79009", "label": "Catalogue & Sources",
     "what": "Items, categories, listings, results ఎక్కడ నుండి వస్తాయి.",
     "cats": [
         _cat("Items చేర్చండి", [
             _v("smartentry", "overview:view", "Smart Entry (Links పేస్ట్ చేయండి)",
                "Links లేదా CSV paste చేయండి; forms ready అవుతాయి, ఏదీ దానంతట అదే save కాదు.",
                "REVIEW / MISSING ఉన్న ప్రతి field check చేసి, drafts గా import చేయండి."),
             _v("affhub", "affiliate_products:create", "Affiliate Product Hub",
                "Marketplace products ని preview చేసి import చేయండి, ప్రతి field కి source తో.",
                "Commission పేజీ నుండి తీసుకోము; program నిబంధనల నుండి మీరే నమోదు చేయండి."),
             _r("entry_templates", "Entry Templates",
                "Items త్వరగా చేర్చడానికి ready form layouts (structure మాత్రమే).",
                "తరచుగా వచ్చే item రకానికి ఒక template పెట్టండి."),
         ]),
         _cat("Items & Listings", [
             _v("affproducts", "affiliate_products:view", "Affiliate Products",
                "సిబ్బంది తయారుచేసిన items: DRAFT -> REVIEW -> LIVE.",
                "LIVE items మాత్రమే customers కి కనిపిస్తాయి. Live కి ముందు లేని ధరలు సరిచేయండి."),
             _r("listing_reviews", "Listing Review",
                "Review కోసం ఆపిన seller listings (contact details, links, repeats).",
                "సరిగ్గా ఉన్నవి approve చేయండి; rule స్ తప్పినవి reject చేయండి."),
             _r("prohibited_terms", "నిషేధిత పదాలు (Listings)",
                "Listing ని ఆపే పదాలు (చట్టవిరుద్ధ / ప్రమాదకర items).",
                "ఎప్పుడూ తప్పు అయిన పదమే చేర్చండి, మంచి sellers ఆగిపోకుండా."),
         ]),
         _cat("Categories", [
             _r("taxonomy_nodes", "Category చెట్టు",
                "Category చెట్టు: ప్రధాన category -> సబ్ category -> item రకం.",
                "సరైన parent కింద child చేర్చండి; సామర్థ్యాలు చెట్టు కిందకు వెళ్తాయి."),
             _r("work_types", "Work types (workers)",
                "Workers చేసే పనులు (డెలివరీ, డ్రైవర్, సెక్యూరిటీ...) ఏ businesses కి కావాలో.",
                "కొత్త పని వస్తే row చేర్చండి; categories లో Business Kit category keys పెట్టండి."),
             _r("business_kit", "Business Kit (shop categories)",
                "Shop owners pick ఏ వ్యాపారం: category -> సబ్ category, ఒక్కోదానికి పని తీరులు, item వివరాలు, customers అడిగేవి.",
                "కొత్త వ్యాపారం వస్తే parent category కింద sub-category చేర్చండి; key ఒకసారి పెట్టాక మార్చకండి."),
             _r("camera_task_library", "కెమెరా పనులు",
                "కెమెరా చేయగల ప్రతి పని: ఎలా చూస్తుంది, ఏ చోట, ఏం చేస్తుంది.",
                "కొత్త పని = కొత్త row; డబ్బు, బిల్లు, హాజరు పనులు ఎప్పుడూ యజమాని అవును తర్వాతే."),
             _r("camera_kits", "ఏ బిజినెస్‌కి ఏ కెమెరా పనులు",
                "ఒక్కో Business Kit కి కెమెరా పనులు, ఏ ప్లాన్‌లో ఉన్నాయి.",
                "tasks లో కెమెరా పనుల keys వరుసగా పెట్టండి; key = Business Kit sub-category key."),
             _r("svc_types", "రీఛార్జ్ / బిల్ రకాలు",
                "షాప్‌లు users కోసం చేసే పనులు: మొబైల్, DTH, కరెంట్, గ్యాస్, నీరు, FASTag... (ఒక్కో row ఒక రకం).",
                "కొత్త బిల్ రకం = row చేర్చండి; key ఒకసారి పెట్టాక మార్చకండి."),
             _r("svc_plans", "రీఛార్జ్ ప్లాన్లు",
                "Users ఎంచుకునే ప్లాన్లు. ఈ రోజు ఈ ధరకి ప్లాన్ ఇక్కడ ఉంటేనే user పే చేయగలరు.",
                "ఆపరేటర్ చూపించే ధరే పెట్టండి; ప్లాన్ ఆగిన రోజు valid till పెట్టండి లేదా disable."),
             _r("svc_operator_prefixes", "నంబర్ series -> ఆపరేటర్",
                "నంబర్ మొదటి 4-5 అంకెలతో ఆపరేటర్ అంచనా. ఇది అంచనా మాత్రమే, user ఎప్పుడూ సరే అనాలి.",
                "పొడవైన prefix గెలుస్తుంది."),
             _r("svc_commissions", "రీఛార్జ్ కమిషన్ టేబుల్",
                "ఆపరేటర్ వారీగా రిటైలర్ % + డిస్ట్రిబ్యూటర్ వాటా (షాప్ summary లో అంచనా కమిషన్ కోసం).",
                "రేట్లు మారితే ఇక్కడ మార్చండి; seen on తేదీ పెట్టండి."),
             _r("catalog_templates", "Catalogue Templates",
                "ప్రతి shop రకానికి item కోసం ఏ వివరాలు నింపాలి (size, colour, weight...).",
                "Field పేర్లు simple గా ఉంచండి; app వాటిని sellers కి boxes గా చూపిస్తుంది."),
         ]),
         _cat("Results ఎక్కడ నుండి", [
             _v("affsources", "affiliate_products:view", "Affiliate Sources",
                "Item store ని నింపే marketplace adapters, feeds.",
                "ERROR లో ఉన్న source దాని items ని update చేయదు; health చూడండి."),
             _r("sources", "Sources",
                "Results వచ్చే అన్ని చోట్లు (feeds, JSON search, site search, APIs).",
                "కొత్త source ఇక్కడే చేర్చండి - ప్రతి source కి code అవసరం లేదు."),
             _v("sourcehealth", "sources:view", "Source ఆరోగ్యం",
                "ఏ sources సమాధానం ఇస్తున్నాయి, fail అవుతున్నాయి, slow గా ఉన్నాయి.",
                "Fail అవుతున్న source ని సరిచేయండి లేదా pause చేయండి; మిగతావి పని చేస్తాయి."),
             _r("result_orchestration", "Results క్రమం",
                "ఏ result sections ముందు, ఒక్కోదానిలో ఎన్ని rows.",
                "ఒకసారి ఒక్కటే మార్చి Result diagnostics చూడండి."),
         ]),
     ]},
    {"id": "ai", "icon": "🧠", "color": "#7a5af8", "label": "AI Assistant & జవాబులు",
     "what": "AI customers ని ఏమి అడుగుతుంది, తనంతట తాను ఎలా జవాబిస్తుంది.",
     "cats": [
         _cat("Advisor ప్రశ్నలు", [
             _r("advisor_categories", "Advisor Categories",
                "Advisor కి తెలిసిన categories, అడగాల్సిన వివరాలతో.",
                "నిజంగా అవసరమైన వివరాలనే required గా పెట్టండి."),
             _r("advisor_questions", "Advisor ప్రశ్నలు",
                "ప్రతి follow-up ప్రశ్న మాటలు (en / te).",
                "చిన్న, స్నేహపూర్వక ప్రశ్నలు - ఒక్కో ప్రశ్నలో ఒక్కటే అడగండి."),
             _r("advisor_rules", "Advisor సలహా Rules",
                "ఒక సందర్భంలో assistant ఇచ్చే సలహా (ఉదా: warranty చూడండి).",
                "ప్రతి rule సాధారణంగా ఉంచండి - ఒక్కో product కి కాదు."),
         ]),
         _cat("Auto జవాబులు", [
             _r("auto_response_rules", "Auto జవాబులు",
                "Sellers chats లో తనంతట తాను పంపే approved FAQ సమాధానాలు.",
                "ఎప్పుడూ నిజమైన సమాధానాలనే approve చేయండి."),
             _v("socialdm", "autoresponse:view", "Social Auto-DM",
                "Facebook / Instagram సందేశాలకు Auto సమాధానాలు (Meta setup కావాలి).",
                "నిజమైన page కలిపే ముందు 'simulate' తో test చేయండి."),
             _r("social_dm_accounts", "Social DM Accounts",
                "కలిపిన Facebook / Instagram pages (tokens చూపించబడవు).",
                "వ్యాపారానిది కాని page ని disconnect చేయండి."),
             _r("greeting_templates", "పలకరింపులు & Texts",
                "Assistant వాడే పలకరింపులు, స్థిర మాటలు.",
                "ప్రతి మాటకూ English, తెలుగు రెండూ రాయండి."),
         ]),
         _cat("Screen Guide", [
             _v("screenguide", "companion:view", "Screen Guide వాడకం",
                "App లో guide వాడకం: మొదలైన, పూర్తైన walkthroughs, అడిగిన ప్రశ్నలు.",
                "మధ్యలో ఆపేసే walkthrough కి స్పష్టమైన steps కావాలి."),
         ]),
     ]},
    {"id": "content", "icon": "🎬", "color": "#e04f16", "label": "Videos & Content",
     "what": "Videos, creators, reviews, వార్తలు.",
     "cats": [
         _cat("Videos", [
             _r("videos", "Videos",
                "Results లో, content పేజీలో చూపించే videos.",
                "Titles స్పష్టంగా ఉంచండి; report అయిన videos pause చేయండి."),
             _v("videoreports", "content:view", "Video Reports",
                "తప్పు / ప్రమాదకరం అని users report చేసిన videos.",
                "ప్రతి report చూసి, నిజమైతే video దాచండి."),
             _v("discovered", "content:view", "దొరికిన Videos",
                "Automatic గా దొరికిన videos; approval తర్వాతే చూపిస్తాం.",
                "ఉపయోగపడేవి approve చేయండి, మిగతావి reject చేయండి."),
         ]),
         _cat("Creators & Reviews", [
             _r("creators", "Creators & Influencers",
                "ASKODOX / partners కోసం videos చేసేవాళ్ళు.",
                "Contact, agreement status update గా ఉంచండి."),
             _r("video_sources", "Video Sources",
                "Videos వచ్చే channels / feeds.",
                "తప్పు videos తెచ్చే source ని pause చేయండి."),
             _r("reviews", "Reviews",
                "Sellers, items పై customer reviews.",
                "నకిలీ / తిట్ల reviews దాచండి; నిజమైనవి ఎప్పుడూ మార్చకండి."),
         ]),
     ]},
    {"id": "people", "icon": "👥", "color": "#1570ef", "label": "Customers, Staff & Partners",
     "what": "Customers, support, ధృవీకరణ, delivery partners, సిబ్బంది.",
     "cats": [
         _cat("Customers", [
             _v("accounts", "users:view", "Users & Accounts",
                "Sign up అయిన ప్రతి account, role, status తో (నంబర్లు దాచబడతాయి).",
                "స్పష్టమైన కారణంతోనే block చేయండి; audit log లో నమోదవుతుంది."),
             _v("supportdesk", "support:view", "సపోర్ట్ డెస్క్",
                "సాయం కోసం ఆగినవన్నీ ఒకే చోట: tickets, తప్పు జవాబులు, సలహాలు, రీఛార్జ్ సమస్యలు.",
                "పైన ఎరుపు వాటితో మొదలుపెట్టండి; కింద ఎక్కువసేపు ఆగిన ticket ముందు ఉంటుంది."),
             _v("fairdesk", "support:view", "ఆర్డర్ సమస్యలు",
                "ఆలస్యం, పగిలింది, బాగాలేదు అన్నవి; ఒకే సమస్య మళ్ళీ మళ్ళీ చెప్పేవాళ్ళు, వచ్చే షాపులు.",
                "ఎవరినీ నిందించకండి; నిజంగా తప్పు లేదనిపిస్తే ఆ గుర్తు తీసేయండి."),
             _v("support", "support:view", "Support Tickets",
                "Customers చెప్పిన సమస్యలు.",
                "పాతవాటికి ముందు జవాబివ్వండి; పరిష్కారం అయ్యాకే close చేయండి."),
             _r("feedback_reports", "Feedback & సమస్యలు",
                "App నుండి వచ్చిన feedback (వ్యక్తిగత వివరాలు దాచబడతాయి).",
                "ఒకేలాంటివి కలపండి; నిజమైన bugs ని staff tasks గా మార్చండి."),
             _r("answer_corrections", "తప్పు జవాబులు & సరిదిద్దులు",
                "Users 'తప్పు' అన్న AI జవాబులు (వ్యక్తిగత వివరాలు దాచబడతాయి).",
                "సరైన జవాబు రాసి Approve చేయండి -- అదే ప్రశ్నకు AI ఇకపై అదే చెబుతుంది."),
             _r("interview_lessons", "Interview నేర్చుకున్నవి",
                "Sign-up interview లో ఒకరు అడిగిన కొత్త ప్రశ్నలు / అవసరాలు -- అదే రకం తర్వాతి వాళ్ళకి AI అడుగుతుంది.",
                "తప్పుగా / వింతగా ఉన్నది Block చేయండి; మిగతావి AI తనే వాడుతుంది."),
             _r("early_access", "Early Access Testers",
                "కొత్త features ముందుగా వాడటానికి పిలిచిన testers.",
                "కొద్దిమందిని ఒకసారి పిలవండి; వాళ్ళ feedback చదవండి."),
         ]),
         _cat("KYC & Verification", [
             _v("kycqueue", "kyc:view", "KYC Review",
                "సిబ్బంది ధృవీకరణ కోసం ఆగిన business / professional documents.",
                "Document లో నిజంగా ఉన్నదే verify చేయండి; AI చదవడం verify కాదు."),
             _r("role_verifications", "Role ధృవీకరణ",
                "Seller / partner / provider నిజంగా వాళ్ళేనా అని check.",
                "Evidence రాసి approve చేయండి; అస్పష్టంగా ఉంటే correction అడగండి."),
         ]),
         _cat("Delivery & Rides", [
             _v("mobility", "delivery:view", "Mobility సారాంశం",
                "Rides, parcels, deliveries - వాటి నిజమైన స్థితి.",
                "NEEDS_PARTNER అంటే దగ్గర approved partner లేరు - partners ని చేర్చండి."),
             _r("delivery_partners", "Delivery Partners",
                "Apply చేసిన drivers / riders, documents status తో.",
                "Documents check చేశాకే approve చేయండి."),
             _r("mobility_services", "Mobility Services & ఛార్జీలు",
                "Ride / parcel services, ఛార్జీలు (ధరలు ఇక్కడ నుండే).",
                "ఒక service, ఊరికి ఒకే ACTIVE row ఉంచండి."),
         ]),
         _cat("Staff", [
             _v("testreset", "staff:manage", "Test reset (లాగిన్‌లు ఫ్రెష్)",
                "ఇప్పటిదాకా లాగిన్ అయిన ప్రతి నంబర్ మళ్ళీ step 1 (నంబర్ -> OTP) నుంచి మొదలయ్యేలా: వాళ్ళ డేటా, వాళ్ళ షాప్‌లు తీసేస్తుంది. Staff, Command Center, staff పెట్టినవి, డబ్బు రికార్డులు అలాగే ఉంటాయి. Owner మాత్రమే.",
                "ముందు ఎన్ని పోతాయో చూడండి. RESET అని టైప్ చేసి నొక్కితే ముందు backup తీసి, అది పాస్ అయితేనే తీసేస్తుంది. ఫోన్లలో యాప్ storage కూడా clear చేయండి."),
             _v("staff", "staff:manage", "Staff & Roles",
                "సిబ్బంది, వాళ్ళ పాత్రలు, అనుమతులు.",
                "పనికి సరిపడా చిన్న role ఇవ్వండి; వెళ్ళిపోయినవాళ్ళని వెంటనే తీసేయండి."),
             _r("staff_tasks", "Staff పనులు",
                "సిబ్బందికి ఇచ్చిన పనులు, గడువు తేదీలతో.",
                "ఒక పనికి ఒకే బాధ్యుడు; అయ్యాక close చేయండి."),
             _v("workspace", "workspace:view", "Staff Workspace తెరవండి",
                "సిబ్బంది రోజువారీ simple screen (అవే అనుమతులు).",
                "పూర్తి console అవసరం లేని సిబ్బందికి ఇది ఇవ్వండి."),
         ]),
     ]},
    {"id": "messages", "icon": "🔔", "color": "#c11574", "label": "Messages & Notifications",
     "what": "Notifications, e-mail, ఏది చేరింది.",
     "cats": [
         _cat("Notifications & E-mail", [
             _r("notification_templates", "Notification Templates",
                "ప్రతి notification మాటలు (en / te).",
                "చిన్నగా ఉంచండి; వ్యక్తిగత వివరాలు మాటల్లో పెట్టకండి."),
             _r("notification_rules", "Notification Rules",
                "Notification ఎప్పుడు, ఎవరికి వెళ్తుంది.",
                "ఒకే విషయం రోజుకు రెండుసార్లు పంపకండి."),
             _v("outbox", "integrations:view", "Messages చేరాయా?",
                "పంపిన ప్రతి సందేశం - చేరిందా, fail అయిందా.",
                "ఒక channel నుండి చాలా FAILED = ఆ integration check చేయండి."),
             _r("email_roles", "Domain & E-mail Roles",
                "ఏ @askodox.com address దేనికి (support, billing...).",
                "ప్రతి address కి ఒకే బాధ్యుడు."),
         ]),
     ]},
    {"id": "system", "icon": "⚙️", "color": "#475467", "label": "System ఆరోగ్యం & Settings",
     "what": "అన్నీ పని చేస్తున్నాయా? connections, settings, tests, records.",
     "cats": [
         _cat("System ఆరోగ్యం", [
             _v("incidents", "health:view", "Incidents & చర్యలు (AI)",
                "Live system లో దొరికిన సమస్యలు: ఏమైంది, ఎందుకు, ఏం చేయాలి.",
                "'ఎందుకు', 'ఏం చేయాలి' చదవండి. మార్పులకు approval కావాలి; కారణం provider జవాబుతోనే నిర్ధారణ."),
             _v("apibilling", "health:view", "API Health & Billing",
                "ప్రతి paid API: పని చేస్తోందా, వాడకం, provider చెప్తే balance.",
                "QUOTA EXHAUSTED = ఆ provider account లో recharge చేయండి (ASKODOX బయట)."),
             _v("readiness", "integrations:view", "Integration సిద్ధత",
                "ప్రతి బయటి service live check: LIVE, NEEDS CONFIGURATION, ERROR.",
                "Key సరిచేశాక 'Check' నొక్కి నిజంగా పని చేస్తోందో చూడండి."),
             _v("selfheal", "selfheal:view", "Auto Repair",
                "Automatic గా ప్రయత్నించిన fixes, నిజంగా కోలుకుందా.",
                "APPLIED అంటే కోలుకున్నట్టు కాదు - VERIFIED చూడండి."),
         ]),
         _cat("Connections", [
             _v("wizard", "integrations:view", "Integration Setup Wizard",
                "కొత్త బయటి service ని step by step setup.",
                "Steps వరుసగా చేయండి; keys server లోనే ఉంటాయి."),
             _v("integrations", "integrations:view", "Integrations",
                "కలిపిన అన్ని services, వాటి settings.",
                "ఒకసారి ఒక్క సర్వీసే మార్చి, Readiness లో check చేయండి."),
         ]),
         _cat("Settings", [
             _v("setup", "config:view", "ASKODOX Setup చెక్‌లిస్ట్",
                "Owner checklist: ఏది setup అయింది, ఏది ఇంకా లేదు.",
                "ముందు ఎరుపు వాటిని పూర్తి చేయండి."),
             _r("platform_settings", "Platform Settings",
                "Platform వాడే పరిమిత విలువలు (limits, timings).",
                "అనుమతించిన పరిధి బయటి విలువలు తిరస్కరించబడతాయి."),
             _v("flags", "config:view", "Feature Flags (On / Off)",
                "కొత్త app లేకుండా features ఆన్ / ఆఫ్.",
                "పని చేయని feature ని ముందు ఇక్కడ ఆఫ్ చేసి, తర్వాత సరిచేయండి."),
             _r("flag_rollouts", "Feature Flag Targeting",
                "ఒక feature ముందు కొంతమందికే (role, category, %).",
                "చిన్నగా (5-10%) మొదలుపెట్టి, errors రాకపోతే పెంచండి."),
             _v("cfgbundle", "config:view", "Settings Import / Export",
                "Staging, production మధ్య settings ఒకే file గా కాపీ.",
                "ఏదైనా import చేసే ముందు export backup తీసుకోండి."),
         ]),
         _cat("Testing & Records", [
             _r("qa_checks", "Phone Test / QA Center",
                "నిజమైన phone checks: phone లో proof తో test అయ్యేవరకు CODE READY.",
                "Screenshot / video evidence ఉంటేనే PHONE VERIFIED పెట్టండి."),
             _v("audit", "audit:view", "Audit Log",
                "ఎవరు, ఏమి, ఎప్పుడు మార్చారు. దీన్ని మార్చలేం.",
                "ఒక మార్పుని వెతకడానికి staff పేరు / record తో search చేయండి."),
         ]),
     ]},
]


# Owner 2026-12-16 ("audit it, put every option where it belongs"): SEVEN headings, each one a question the team comes
# with. Placement is DATA: heading -> [(group, [page ids])]. The ten lists above keep each page's own label and guide.
# A page nobody placed is never lost: it shows under System -> "ఇంకా చోటు పెట్టనివి" and a test fails until it is placed.
_UNPLACED = "ఇంకా చోటు పెట్టనివి"
_HEADINGS = [
    ("today", "⭐", "#0F5E63", "ఈరోజు పని", "ఇక్కడ మొదలుపెట్టండి: ఇప్పుడు మీరు చూడాల్సినవి.", [
        ("ముందు ఇవి", ["today", "chief", "meeting", "alerts", "dashboard", "workqueue", "approvals", "incidents", "assistant"]),
    ]),
    ("usage", "📊", "#2B4C9B", "వాడకం & రిపోర్ట్లు", "ఎవరు, ఎంత, ఎలా వాడుతున్నారు; ఎదగడానికి ఏం చేయాలి.", [
        ("ఎంత వాడుతున్నారు", ["costbook", "joined", "usage", "shopretention", "analytics", "outbound", "screenguide", "events"]),
        ("ఎదగడానికి", ["insights", "automations", "demand", "r:demand_alert_rules", "outcomes", "featurerequests"]),
    ]),
    ("support", "🎧", "#B0362A", "కస్టమర్ సపోర్ట్", "సాయం కోసం ఆగినవాళ్ళు, ఫిర్యాదులు, అర్థం కానివి.", [
        ("సాయం కోసం ఆగినవాళ్ళు", ["supportdesk", "fairdesk", "support", "r:feedback_reports", "rechargeshops", "phonereports"]),
        ("జనానికి అర్థం కానివి", ["pagefeedback", "guidefeedback", "r:answer_corrections", "r:interview_lessons",
                               "resultdiag"]),
        ("Testers", ["r:early_access", "eadash"]),
    ]),
    ("money", "💰", "#2E6B3E", "డబ్బు & Offers", "ఆదాయం, payments, commissions, plans, ads, offers.", [
        ("మనం కట్టేవి", ["ownbills"]),
        ("ఆదాయం & Payments", ["revcmd", "ledger", "transactions", "payments", "billingadmin"]),
        ("AI Credits & Plans", ["aicredits", "shopplans", "plansadmin", "r:subscription_promos", "radioadmin"]),
        ("Commissions & Affiliate Links", ["commissions", "rewards", "r:affiliate_programs", "r:affiliate_links",
                                           "r:smart_links"]),
        ("Ads, Offers & Referrals", ["sponsored", "r:promotion_campaigns", "benefits", "r:merchant_offers", "referrals",
                                     "r:referral_credit_rules"]),
    ]),
    ("catalogue", "🛍️", "#8C5A07", "Items, AI & Videos", "ఐటమ్స్, sources, AI జవాబులు, వీడియోలు.", [
        ("Items", ["smartentry", "affhub", "affproducts", "r:entry_templates", "r:listing_reviews", "r:prohibited_terms"]),
        ("Categories", ["r:business_kit", "r:camera_kits", "r:camera_task_library", "r:taxonomy_nodes", "r:work_types", "r:catalog_templates"]),
        ("రీఛార్జ్ & బిల్ settings", ["r:svc_types", "r:svc_plans", "r:svc_operator_prefixes", "r:svc_commissions"]),
        ("Results ఎక్కడ నుండి", ["affsources", "r:sources", "sourcehealth", "r:result_orchestration"]),
        ("AI జవాబులు", ["r:advisor_categories", "r:advisor_questions", "r:advisor_rules", "r:auto_response_rules",
                       "r:greeting_templates", "skills", "socialdm", "r:social_dm_accounts"]),
        ("Videos & Reviews", ["r:videos", "videoreports", "discovered", "r:creators", "r:video_sources", "r:reviews"]),
    ]),
    ("people", "👥", "#6A2C70", "మనుషులు & Messages", "Customers, staff, partners, notifications: అందరూ ఇక్కడే.", [
        ("Customers", ["accounts", "kycqueue", "r:role_verifications"]),
        ("Staff", ["staff", "r:staff_tasks", "workspace"]),
        ("Delivery & Rides", ["mobility", "r:delivery_partners", "r:mobility_services"]),
        ("Notifications & E-mail", ["r:notification_templates", "r:notification_rules", "outbox", "r:email_roles"]),
    ]),
    ("system", "⚙️", "#475467", "System & Settings", "Keys, quota, flags, settings, tests: system ఆరోగ్యం.", [
        ("Quota, Keys & Connections", ["apibilling", "integrations", "wizard", "readiness"]),
        ("Settings", ["setup", "r:platform_settings", "flags", "r:flag_rollouts", "cfgbundle"]),
        ("Testing & Records", ["selfheal", "r:qa_checks", "testreset", "audit"]),
    ]),
]


def _arrange(old: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    pages = {i["id"]: i for s in old for c in s["cats"] for i in c["items"]}
    placed = {p for h in _HEADINGS for _, ids in h[5] for p in ids}
    out = [{"id": sid, "icon": icon, "color": color, "label": label, "what": what,
            "cats": [_cat(group, [pages[p] for p in ids if p in pages]) for group, ids in groups]}
           for sid, icon, color, label, what, groups in _HEADINGS]
    left = [i for p, i in pages.items() if p not in placed]
    if left:
        out[-1]["cats"].append(_cat(_UNPLACED, left))
    return out


NAV = _arrange(NAV)


def views() -> List[str]:
    return [i["id"] for s in NAV for c in s["cats"] for i in c["items"] if "res" not in i]


def resources() -> List[str]:
    return [i["res"] for s in NAV for c in s["cats"] for i in c["items"] if "res" in i]


# Owner 2026-11-30: the Command Center is ONE search -- whatever the team types (Telugu, English, Tenglish, a
# problem in their own words) finds the pages for it. A typed word also matches every word of its group.
SEARCH_WORDS: List[List[str]] = [
    ["payment", "payments", "పేమెంట్", "డబ్బు", "డబ్బులు", "money", "paisa", "upi", "razorpay", "gateway", "రావట్లేదు"],
    ["credits", "క్రెడిట్స్", "recharge", "రీఛార్జ్", "ai", "usage", "వాడకం", "cost", "ఖర్చు", "రూపాయలు", "rupees", "bill", "బిల్"],
    ["shop", "shops", "షాప్", "షాపులు", "seller", "sellers", "అమ్మేవాళ్ళు", "business", "బిజినెస్", "pos", "kit", "కిట్"],
    ["join", "joined", "చేరినవాళ్ళు", "కొత్తవాళ్ళు", "install", "signup"],
    ["user", "users", "యూజర్", "యూజర్లు", "customer", "customers", "కస్టమర్", "buyer", "కొనేవాళ్ళు", "people"],
    ["complaint", "ఫిర్యాదు", "ticket", "tickets", "care", "support", "help", "సహాయం", "problem", "సమస్య", "issue"],
    ["video", "videos", "వీడియో", "reel", "reels", "youtube", "studio"],
    ["amazon", "flipkart", "clicks", "click", "క్లిక్స్", "redirect", "outbound", "traffic", "బయటి", "taps"],
    ["item", "items", "ఐటమ్", "ఐటమ్స్", "product", "products", "affiliate", "catalog", "catalogue", "store"],
    ["key", "keys", "api", "integration", "integrations", "settings", "సెట్టింగ్స్", "flag", "flags", "health"],
    ["delivery", "డెలివరీ", "ride", "rides", "cab", "క్యాబ్", "parcel", "పార్సెల్", "driver", "partner"],
    ["wrong", "తప్పు", "correction", "corrections", "answer", "జవాబు", "chat", "చాట్", "brain", "quality"],
    ["meeting", "మీటింగ్", "మీటింగు", "ceo", "cfo", "ఏజెంట్లు", "agents"],
    ["staff", "స్టాఫ్", "team", "టీమ్", "role", "roles", "permission", "audit"],
    ["order", "orders", "ఆర్డర్", "ఆర్డర్లు", "booking", "బుకింగ్", "request", "requests"],
    ["gst", "జిఎస్టీ", "invoice", "bills", "బిల్లులు", "pdf", "tax", "ca", "ఖర్చులు"],
    ["quota", "కోటా", "apk", "build", "fail", "expired", "గడువు", "backup", "హెచ్చరిక", "హెచ్చరికలు", "error", "errors"],
    ["voice", "sound", "సౌండ్", "వాయిస్", "alert", "alerts", "notification", "notifications", "push"],
]

