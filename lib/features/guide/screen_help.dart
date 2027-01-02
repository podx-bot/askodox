/// "What do I do here?" for EVERY screen: one press of the guide button shows
/// this screen's purpose and the steps, in English or Telugu, plus "Show me on
/// the screen" when a walkthrough flow exists for it. Keyed by the router's
/// path pattern (e.g. `/pos/:id/items`). A guard test fails when a screen
/// route has neither help here nor a reason in [askodoxScreenHelpExempt].
/// Every choice described here is అవును / సరిచెయ్యి / కాదు (Yes / Change / No) (owner 2026-12-20: no ఆపు).
library;

import '../../core/i18n/app_words.dart';

class AskodoxScreenHelp {
  const AskodoxScreenHelp(this.titleEn, this.titleTe, this.stepsEn, this.stepsTe);
  final String titleEn;
  final String titleTe;
  final List<String> stepsEn;
  final List<String> stepsTe;

  String title(bool te) => te ? titleTe : askodoxInWords(titleEn);
  List<String> steps(bool te) => te ? stepsTe : askodoxInWords(stepsEn);
}

typedef _H = AskodoxScreenHelp;

/// Screens that intentionally have no guide button (with the reason).
const askodoxScreenHelpExempt = <String, String>{
  '/staff-calls': 'opens the staff page (its own words are on it); only ASKODOX staff',
  '/me/payments/voice-start': 'the page IS a spoken guide: it says and shows each tap for this phone, one step at a time',
  '/soon': 'Early Access: the page says what is being built and asks how you want it',
  '/my-shop/:tool': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/sale': 'finds the shop and opens that tool page (which has its own help)',
  '/catalog-video': 'finds the shop (or makes one in one yes) and opens its menu page, which has its own help',
  '/catalog-site': 'finds the shop and opens its menu page with the website link, which has its own help',
  '/my-shop/payment-alerts': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/collect': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/orders': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/send': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/tables': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/kitchen': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/items': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/prices': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/stock-in': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/suppliers': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/expiry': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/customers': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/dues': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/returns': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/bargains': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/jobs': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/bookings': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/monthly': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/agents': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/bills': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/day': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/today': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/gst': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/staff': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/attendance': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/salary': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/split': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/printer': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/advance': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/selfshop': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/deskphone': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/camera': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/live-camera': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/camera-eyes': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/camera-trial': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/camera-jobs': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/camera-work': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/camera-ai': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/print': 'finds the shop and opens that tool page (which has its own help)',
  '/my-shop/plans': 'finds the shop and opens its plans page (which has its own help)',
  '/onboarding': 'sign-up has its own step-by-step screen (private: number / OTP)',
  '/auth/session-expired': 'message-only screen',
  '/account-status': 'message-only screen',
  '/forbidden': 'message-only screen',
  '/product-not-found': 'message-only screen',
  '/developer': 'developer tool, not shown to customers',
  '/developer/feedback': 'developer tool, not shown to customers',
  '/sync-status': 'developer tool, not shown to customers',
  '/conflict/:id': 'developer tool, not shown to customers',
  '/storage-usage': 'developer tool, not shown to customers',
  '/performance-monitor': 'developer tool, not shown to customers',
  '/alert-simulator': 'developer tool, not shown to customers',
  '/companion-lab': 'developer tool, not shown to customers',
  '/companion-performance': 'developer tool, not shown to customers',
  '/settings/diagnostics': 'development builds only',
  '/admin': 'staff console (every /admin/... page)',
};

const askodoxScreenHelp = <String, AskodoxScreenHelp>{
  // ------------------------------------------------------------- main shell
  '/': _H('Home — ask ASKODOX', 'హోమ్ — ASKODOX ని అడగండి', [
    'Type or speak what you need (buy, sell, a service, a job, a ride).',
    'Answer the one question ASKODOX asks, or say "show me".',
    'Each answer is one card: the big line on top is the answer (🔊 reads it); tap the big tabs for more, swipe the cards sideways.',
    'Tap a button under the answer (e.g. "Money is gone") — its next step opens inside the same card.',
    'Sent a photo of an SMS? The colour bar shows the risk; money / sender / link are coloured, and one button opens your own bank / UPI app.',
    'Results appear above the chat: tap a card to send a request or open it.',
    'Examples: "Sona masoori rice 25 kg under 1500 near me" · "AC repair at home tomorrow" · "I want to sell my old scooter".',
  ], [
    'మీకు ఏం కావాలో టైప్ చేయండి లేదా మాట్లాడండి (కొనడం, అమ్మడం, సర్వీస్, ఉద్యోగం, రైడ్).',
    'ASKODOX అడిగే ఒక్క ప్రశ్నకు జవాబు ఇవ్వండి, లేదా "చూపించు" అనండి.',
    'ప్రతి జవాబు ఒకే కార్డ్: పైన పెద్ద లైన్ = జవాబు (🔊 నొక్కితే వినిపిస్తుంది); పెద్ద ట్యాబ్‌లు నొక్కి ఇంకా చూడండి, కార్డ్‌లను పక్కకి జరపండి.',
    'జవాబు కింద బటన్ నొక్కండి (ఉదా: "డబ్బు పోయింది") — తర్వాత ఏం చేయాలో అదే కార్డ్‌లో వస్తుంది.',
    'SMS ఫోటో పంపారా? రంగుల గీత ప్రమాదం చెబుతుంది; డబ్బు / పంపినవారు / లింక్ రంగుల్లో, ఒక్క బటన్ తో మీ బ్యాంక్ / UPI యాప్ తెరుచుకుంటుంది.',
    'ఫలితాలు చాట్ పైన వస్తాయి: కార్డ్ నొక్కి రిక్వెస్ట్ పంపండి లేదా తెరవండి.',
    'ఉదాహరణలు: "దగ్గరలో 1500 లోపు సోనా మసూరి బియ్యం 25 కిలో" · "రేపు ఇంటికి AC రిపేర్" · "నా పాత స్కూటర్ అమ్మాలి".',
  ]),
  '/watchlist': _H('History', 'చరిత్ర', [
    'Your earlier conversations and saved options are here.',
    'Tap one to continue where you stopped.',
  ], [
    'మీ పాత సంభాషణలు, సేవ్ చేసినవి ఇక్కడ ఉంటాయి.',
    'ఒకదాన్ని నొక్కితే వదిలిన చోటు నుండి కొనసాగించవచ్చు.',
  ]),
  '/updates': _H('Updates', 'అప్‌డేట్స్', [
    'Replies to your requests, orders and alerts arrive here.',
    'Tap an update to open the request or order it belongs to.',
  ], [
    'మీ రిక్వెస్ట్‌లకు జవాబులు, ఆర్డర్లు, అలర్ట్‌లు ఇక్కడ వస్తాయి.',
    'అప్‌డేట్ నొక్కితే దానికి సంబంధించిన రిక్వెస్ట్ / ఆర్డర్ తెరుచుకుంటుంది.',
  ]),
  '/profile': _H('Tools', 'టూల్స్', [
    'Say or type what you need in the box at the top (for example "notifications" or "my shop") — it finds it.',
    'Three tabs: Me (shopping, rides, tools, roles), Business (bills, items, enquiries, videos), Settings.',
    'Things you opened recently show first, under "Recent".',
  ], [
    'పైన బాక్స్‌లో మీకు ఏం కావాలో చెప్పండి లేదా టైప్ చేయండి (ఉదా: "నోటిఫికేషన్లు", "నా షాప్") — అదే వెతికి చూపిస్తుంది.',
    'మూడు ట్యాబ్‌లు: నేను (కొనుగోళ్లు, రైడ్స్, టూల్స్, పాత్రలు), వ్యాపారం (బిల్లులు, సరుకులు, ఎంక్వైరీలు, వీడియోలు), సెట్టింగ్స్.',
    'ఇటీవల తెరిచినవి "ఇటీవల" కింద ముందే కనిపిస్తాయి.',
  ]),
  '/location': _H('Your location', 'మీ లొకేషన్', [
    'Allow location, or search and pick a place by hand.',
    'Nearby results use this place; a place you pick stays until you change it.',
  ], [
    'లొకేషన్ అనుమతి ఇవ్వండి, లేదా ప్రదేశాన్ని వెతికి ఎంచుకోండి.',
    'దగ్గరి ఫలితాలు ఈ ప్రదేశం ఆధారంగా వస్తాయి; మీరు ఎంచుకున్నది మార్చే వరకు ఉంటుంది.',
  ]),
  '/product/:id': _H('Item details', 'వస్తువు వివరాలు', [
    'Check the price, seller and what is verified.',
    'Use the button at the bottom to send a request to the seller.',
  ], [
    'ధర, అమ్మేవారు, ఏవి సరిచూశామో చూడండి.',
    'కింద బటన్‌తో అమ్మేవారికి రిక్వెస్ట్ పంపండి.',
  ]),
  '/settings/notifications': _H('Notifications', 'నోటిఫికేషన్లు', [
    'Turn each kind of notification on or off.',
    'Changes save at once.',
  ], [
    'ఒక్కో రకం నోటిఫికేషన్‌ని ఆన్ / ఆఫ్ చేయండి.',
    'మార్పులు వెంటనే సేవ్ అవుతాయి.',
  ]),
  '/companion/screen-guide': _H('Screen guide', 'స్క్రీన్ గైడ్', [
    'Pick a task; ASKODOX points at each button on the real screen.',
  ], [
    'ఒక పని ఎంచుకోండి; ASKODOX అసలు స్క్రీన్‌పై ప్రతి బటన్‌ను చూపిస్తుంది.',
  ]),
  '/deals': _H('Requests', 'రిక్వెస్ట్‌లు', [
    'Requests you sent and received are listed here.',
    'Open one to chat, accept or close it.',
  ], [
    'మీరు పంపిన, మీకు వచ్చిన రిక్వెస్ట్‌లు ఇక్కడ ఉంటాయి.',
    'ఒకటి తెరిచి చాట్ చేయండి, అంగీకరించండి లేదా మూసివేయండి.',
  ]),
  '/deal/:requestId': _H('Request', 'రిక్వెస్ట్', [
    'Chat with the other person about this request.',
    'Contact details are shared only after the request is accepted.',
  ], [
    'ఈ రిక్వెస్ట్ గురించి అవతలి వ్యక్తితో చాట్ చేయండి.',
    'రిక్వెస్ట్ అంగీకరించాకే కాంటాక్ట్ వివరాలు కనిపిస్తాయి.',
  ]),
  '/orders/mine': _H('My orders', 'నా ఆర్డర్లు', [
    'Orders you placed and their status.',
    'Confirm "received" when the order reaches you.',
  ], [
    'మీరు చేసిన ఆర్డర్లు, వాటి స్థితి.',
    'ఆర్డర్ మీకు చేరాక "అందింది" అని చెప్పండి.',
  ]),
  '/orders/incoming': _H('Incoming orders', 'వచ్చిన ఆర్డర్లు', [
    'Orders customers sent you.',
    'Accept or decline each one, then move it forward step by step.',
  ], [
    'కస్టమర్లు మీకు పంపిన ఆర్డర్లు.',
    'ఒక్కోదానికి అవును / కాదు చెప్పండి, తర్వాత ఒక్కో స్టెప్ ముందుకు తీసుకెళ్ళండి.',
  ]),
  '/opportunities': _H('Opportunities', 'అవకాశాలు', [
    'Real customer demand near you that matches what you sell.',
    'Open one to see what customers asked for.',
  ], [
    'మీరు అమ్మే వాటికి సరిపోయే దగ్గరి కస్టమర్ డిమాండ్.',
    'ఒకటి తెరిచి కస్టమర్లు ఏం అడిగారో చూడండి.',
  ]),
  '/profile/memory': _H('What ASKODOX remembers', 'ASKODOX గుర్తుంచుకున్నవి', [
    'See, correct or delete what ASKODOX remembers about your needs.',
    'Turn memory off with the switch at the top.',
  ], [
    'మీ అవసరాల గురించి ASKODOX గుర్తుంచుకున్నవి చూడండి, సరిచేయండి, తొలగించండి.',
    'పైన స్విచ్‌తో మెమరీని ఆఫ్ చేయవచ్చు.',
  ]),
  '/profile/roles': _H('My roles', 'నా పాత్రలు', [
    'Choose what you do on ASKODOX: buy, sell, give or take services.',
    'Your tools in Profile follow these roles.',
  ], [
    'ASKODOX లో మీరు ఏం చేస్తారో ఎంచుకోండి: కొనడం, అమ్మడం, సర్వీస్ ఇవ్వడం / తీసుకోవడం.',
    'ప్రొఫైల్‌లో మీ టూల్స్ ఈ పాత్రల ప్రకారం వస్తాయి.',
  ]),
  '/business': _H('My Business', 'నా బిజినెస్', [
    'Everything for your business in one place: listings, orders, billing (POS), promotions.',
    'Tap a tile to open it.',
  ], [
    'మీ బిజినెస్‌కి కావలసినవన్నీ ఒకే చోట: లిస్టింగ్స్, ఆర్డర్లు, బిల్లింగ్ (POS), ప్రమోషన్లు.',
    'టైల్ నొక్కి తెరవండి.',
  ]),
  '/business/promotions': _H('Promotions', 'ప్రమోషన్లు', [
    'Create an offer for your listings and choose when it runs.',
  ], [
    'మీ లిస్టింగ్స్‌కి ఆఫర్ తయారు చేసి, అది ఎప్పుడు నడవాలో ఎంచుకోండి.',
  ]),
  '/business/creations': _H('Creations', 'క్రియేషన్స్', [
    'Make posters and posts for your business from your own details.',
  ], [
    'మీ వివరాలతో మీ బిజినెస్‌కి పోస్టర్లు, పోస్ట్‌లు తయారు చేయండి.',
  ]),
  '/business/automation': _H('Automation', 'ఆటోమేషన్', [
    'Set approved answers and hours so customers get replies when you are busy.',
  ], [
    'ఆమోదించిన జవాబులు, సమయాలు పెట్టండి — మీరు బిజీగా ఉన్నప్పుడు కస్టమర్లకు జవాబులు వెళ్తాయి.',
  ]),
  '/listings/mine': _H('My listings', 'నా లిస్టింగ్స్', [
    'Add what you sell with a price; customers find it in ASKODOX search.',
    'Edit price or stock, or take a listing down.',
  ], [
    'మీరు అమ్మేవి ధరతో చేర్చండి; కస్టమర్లు ASKODOX సెర్చ్‌లో చూస్తారు.',
    'ధర / స్టాక్ మార్చండి, లేదా లిస్టింగ్ తీసేయండి.',
  ]),
  '/privacy': _H('Privacy', 'ప్రైవసీ', [
    'See what data ASKODOX takes and why; tap a row for full details.',
    'Download your data or delete your account.',
    'Deleting signs you out on every phone.',
  ], [
    'ASKODOX ఏ డేటా ఎందుకు తీసుకుంటుందో చూడండి; వివరాలకు వరుస నొక్కండి.',
    'మీ డేటా డౌన్‌లోడ్ చేయండి లేదా ఖాతా తొలగించండి.',
    'తొలగిస్తే అన్ని ఫోన్లలో సైన్ అవుట్ అవుతుంది.',
  ]),
  '/videos/native': _H('Videos', 'వీడియోలు', [
    'Upload a video of your product or service and publish it.',
    'Customers can ask questions about it.',
  ], [
    'మీ ప్రొడక్ట్ / సర్వీస్ వీడియో అప్‌లోడ్ చేసి పబ్లిష్ చేయండి.',
    'కస్టమర్లు దాని గురించి ప్రశ్నలు అడగవచ్చు.',
  ]),
  '/radio': _H('Radio', 'రేడియో', [
    'Hear short updates about the places on your route.',
    'Town news: type any town and hear its latest real headlines.',
    'It runs on your AI Credits -- no separate package; nothing found = nothing charged.',
  ], [
    'మీ దారిలోని ప్రదేశాల గురించి చిన్న అప్‌డేట్స్ వినండి.',
    'ఊరి వార్తలు: ఏ ఊరి పేరు రాసినా ఆ ఊరి తాజా నిజమైన వార్తలు వినిపిస్తాయి.',
    'మీ AI Credits తోనే పనిచేస్తుంది -- వేరే ప్యాకేజ్ లేదు; ఏమీ దొరకకపోతే ఏమీ కట్ కాదు.',
  ]),
  '/talk': _H('Talk', 'చర్చ', [
    'Search a topic or start one, then talk with others about it.',
    'Nobody can see who anyone is; rude words become **** and contacts are hidden.',
    'Reading is free; hearing a message read aloud uses AI Credits.',
  ], [
    'ఒక విషయం వెతకండి లేదా కొత్తది మొదలుపెట్టండి, తర్వాత ఇతరులతో దాని మీద మాట్లాడండి.',
    'ఎవరు ఎవరో ఎవరికీ తెలియదు; బూతులు **** అవుతాయి, నంబర్లు దాచేస్తాం.',
    'చదవడం ఉచితం; మెసేజ్ వినాలంటే AI Credits ఖర్చవుతాయి.',
  ]),
  '/talk/:id': _H('Discussion', 'చర్చ', [
    'Write or speak your message; it is checked before others see it.',
    'Tap the speaker to hear a message (AI Credits); ⋮ to Report or Block.',
  ], [
    'మీ మాట రాయండి లేదా మాట్లాడండి; ఇతరులు చూసే ముందు చెక్ అవుతుంది.',
    'మాట వినడానికి స్పీకర్ నొక్కండి (AI Credits); Report / Block కి ⋮ నొక్కండి.',
  ]),
  '/plans': _H('Plans', 'ప్లాన్లు', [
    'Compare plans and what each includes.',
    'Paid plans show a Pay button only when payments are live.',
  ], [
    'ప్లాన్లు, ఒక్కోదానిలో ఏముందో పోల్చండి.',
    'పేమెంట్లు లైవ్‌లో ఉన్నప్పుడే పే బటన్ కనిపిస్తుంది.',
  ]),
  '/verification': _H('Verification', 'వెరిఫికేషన్', [
    'Give consent, then add the business document asked for.',
    'Staff check it; the status shows here.',
  ], [
    'ముందు అనుమతి ఇవ్వండి, తర్వాత అడిగిన బిజినెస్ డాక్యుమెంట్ చేర్చండి.',
    'స్టాఫ్ చెక్ చేస్తారు; స్థితి ఇక్కడ కనిపిస్తుంది.',
  ]),
  '/mobility': _H('Rides & parcels', 'రైడ్స్ & పార్సెల్స్', [
    'Choose ride or parcel, set pickup and drop on the map.',
    'Send the request; you see the partner only after one accepts.',
  ], [
    'రైడ్ లేదా పార్సెల్ ఎంచుకోండి, మ్యాప్‌లో పికప్, డ్రాప్ పెట్టండి.',
    'రిక్వెస్ట్ పంపండి; పార్ట్నర్ అంగీకరించాకే వివరాలు కనిపిస్తాయి.',
  ]),
  '/me/ideas': _H('Ideas & suggestions', 'సలహాలు & సూచనలు', [
    'Choose what it is about, then say it with the mic or type it.',
    'Tap Send. Our team reads every idea. Never write phone numbers, OTPs or card numbers.',
  ], [
    'దేని గురించో ఎంచుకోండి, మైక్‌తో చెప్పండి లేదా రాయండి.',
    'పంపు నొక్కండి. మా టీమ్ ప్రతి ఐడియా చదువుతుంది. ఫోన్ నంబర్, OTP, కార్డ్ నంబర్లు రాయకండి.',
  ]),
  '/notices/new': _H('Send an offer', 'ఆఫర్ పంపండి', [
    'For a shop, ASKODOX makes the offer from your own items: check it and tap Send. To change it, say it on the bar or tap Change.',
    'In the boxes: write the subject, tap AI design (or add your photo), check the heading and offer.',
    'Choose who gets it: your shop followers, people within 1-10 km, or both. The count and price show below; tap Send.',
  ], [
    'షాప్ అయితే మీ ఐటమ్స్ నుంచే ASKODOX ఆఫర్ తయారు చేస్తుంది: చూసి పంపు నొక్కండి. మార్చాలంటే కింద చెప్పండి లేదా సరిచెయ్యి నొక్కండి.',
    'బాక్సుల్లో: సబ్జెక్ట్ రాయండి, AI డిజైన్ నొక్కండి (లేదా మీ ఫోటో పెట్టండి), హెడ్డింగ్, ఆఫర్ చూసుకోండి.',
    'ఎవరికో ఎంచుకోండి: ఫాలోవర్స్, 1-10 కి.మీ లోపు వాళ్ళు, లేదా రెండూ. ఎంతమంది, ఎంత ఖర్చో కింద కనిపిస్తుంది; పంపండి నొక్కండి.',
  ]),
  '/notice/:id': _H('Offer', 'ఆఫర్', [
    'A shop or person near you sent this. Order, call or get directions right there.',
    'Don\'t want these? Turn "Offers" off in Settings → Notifications.',
  ], [
    'మీ దగ్గర షాప్ / వ్యక్తి పంపారు. అక్కడే ఆర్డర్, కాల్, దారి నొక్కవచ్చు.',
    'ఇవి వద్దా? సెట్టింగ్స్ → నోటిఫికేషన్స్‌లో "ఆఫర్లు" ఆఫ్ చేయండి.',
  ]),
  '/beta-feedback': _H('Report a problem', 'సమస్య చెప్పండి', [
    'Write what went wrong; add a screenshot if you like.',
    'Diagnostics are sent only if you allow it.',
  ], [
    'ఏం తప్పు జరిగిందో రాయండి; కావాలంటే స్క్రీన్‌షాట్ చేర్చండి.',
    'మీరు అనుమతిస్తేనే డయాగ్నస్టిక్స్ పంపుతాం.',
  ]),
  '/pos/:id/collect': _H('Collect by UPI', 'UPI తో కట్టించుకోండి', [
    'Type the amount and press "Show QR" — the customer scans it with any UPI app and pays the shop directly.',
    '"Note" adds a bill number to the request; "Change UPI" picks which of your UPI IDs the money comes to.',
    'On the QR, ⋮ sends the pay link to the customer\'s number (WhatsApp / SMS) or copies it.',
    'When a payment notification with the same amount arrives, it is marked — check your bank app.',
    'Press "Money received" only after you have checked. ASKODOX never holds the money.',
  ], [
    'మొత్తం టైప్ చేసి "QR చూపించు" నొక్కండి — కస్టమర్ ఏ UPI యాప్‌తో అయినా స్కాన్ చేసి నేరుగా షాపుకి కడతారు.',
    '"నోట్" తో బిల్లు నంబర్ పెట్టొచ్చు; "UPI మార్చు" తో డబ్బు మీ ఏ UPI కి రావాలో ఎంచుకోండి.',
    'QR వచ్చాక ⋮ లో కస్టమర్ నంబర్‌కి లింక్ పంపొచ్చు (WhatsApp / SMS), లేదా కాపీ చేయొచ్చు.',
    'అదే మొత్తం పేమెంట్ నోటిఫికేషన్ వస్తే గుర్తు పెడుతుంది — బ్యాంక్ యాప్‌లో చూసుకోండి.',
    'చూసుకున్నాకే "డబ్బు అందింది" నొక్కండి. ASKODOX డబ్బు పట్టుకోదు.',
  ]),
  '/me/business': _H('My business', 'నా బిజినెస్', [
    'First time: type your business name and choose your State.',
    'Then everything lives in 6 coloured groups: Orders, Bills & money, Menu & items, Staff, Customers & shop page, Settings.',
    'The three big buttons are the every-day ones: make a bill, orders, show the QR.',
    'Tap the shop card to switch shop or open / pause / close it. Or say what to do in the ASK bar at the bottom.',
  ], [
    'మొదటిసారి: మీ బిజినెస్ పేరు రాసి, రాష్ట్రం ఎంచుకోండి.',
    'తర్వాత అన్నీ 6 రంగుల విభాగాల్లో: ఆర్డర్లు, బిల్లులు & డబ్బు, మెనూ & ఐటమ్స్, సిబ్బంది, కస్టమర్లు & షాప్ పేజీ, సెట్టింగ్స్.',
    'మూడు పెద్ద బటన్లు రోజూ వాడేవి: బిల్లు చేయి, ఆర్డర్లు, QR చూపు.',
    'షాప్ కార్డ్ నొక్కితే షాప్ మార్చవచ్చు, తెరవ / మూయవచ్చు. లేదా కింద ASK బార్‌లో ఏం చేయాలో చెప్పండి.',
  ]),
  '/biz/:id': _H('My business', 'నా బిజినెస్', [
    'Today at the top, then the every-day buttons, then the 6 groups.',
    'Say anything in the ASK bar: "how much did we sell today?", "chicken 65 off".',
  ], [
    'పైన ఈ రోజు లెక్క, తర్వాత రోజూ వాడే బటన్లు, తర్వాత 6 విభాగాలు.',
    'ASK బార్‌లో ఏదైనా చెప్పండి: "ఈ రోజు ఎంత అమ్మాం?", "చికెన్ 65 ఆఫ్ చెయ్యి".',
  ]),
  '/biz/:id/:group': _H('Business section', 'బిజినెస్ విభాగం', [
    'The path at the top shows where you are. Today\'s numbers first.',
    '"Every day" buttons first, "Set once" buttons after, history at the bottom.',
    'Say what to do in the ASK bar — a change is shown first and happens only after ✓.',
  ], [
    'పైన దారి మీరు ఎక్కడ ఉన్నారో చూపిస్తుంది. ముందు ఈ రోజు అంకెలు.',
    'ముందు "రోజూ వాడేవి" బటన్లు, తర్వాత "ఒకసారి సెట్ చేసేవి", కింద చరిత్ర.',
    'ASK బార్‌లో ఏం చేయాలో చెప్పండి — మార్పు ముందు చూపించి, ✓ నొక్కాకే చేస్తుంది.',
  ]),
  '/biz/:id/money/cashbook': _H('Cashbook', 'క్యాష్‌బుక్', [
    'The number on top is what is left this month. Tap "Write an entry", choose money in or out, type the amount.',
    'Tap a line to remove a wrong one — Undo brings it back. Other months: ⋮ at the top.',
  ], [
    'పైన ఉన్న నంబర్ ఈ నెల మిగిలింది. "ఎంట్రీ రాయి" నొక్కి, ఆదాయం / ఖర్చు ఎంచుకుని, మొత్తం రాయండి.',
    'తప్పు వరుస నొక్కి తీసేయండి — "వెనక్కి" తో మళ్ళీ వస్తుంది. ఇతర నెలలు: పైన ⋮.',
  ]),
  '/biz/:id/money/dues': _H('Dues', 'బాకీలు', [
    'Three steps. 1: tap who paid (the total owed is on top; say or type a name). 2: type how much — "all" is ready; cash or online.',
    '3: done — the money goes on their oldest bills first; send the receipt on WhatsApp. Reminders: the button at the bottom.',
    'Was only one particular bill paid? In step 2 press "Bill by bill", pick the bill and how the money came, then say yes.',
  ], [
    'మూడు స్టెప్స్. 1: ఎవరు కట్టారో నొక్కండి (పైన మొత్తం బాకీ; పేరు చెప్పండి / టైప్). 2: ఎంత ఇచ్చారు — "మొత్తం" ముందే ఉంటుంది; క్యాష్ / ఆన్‌లైన్.',
    '3: అయింది — డబ్బు పాత బిల్లులకు ముందు జమ; రసీదు WhatsApp కి. గుర్తులు పంపడం: కింద బటన్.',
    'ఒక బిల్లు మాత్రమే కట్టారా? స్టెప్ 2 లో "బిల్లు వారీగా" నొక్కి, బిల్లు, ఎలా వచ్చిందో ఎంచుకుని "అవును" చెప్పండి.',
  ]),
  '/biz/:id/money/history': _H('Bill history', 'బిల్లుల చరిత్ర', [
    'The number on top is the total of the bills below; under it the totals by way of paying. Chips: all, cash, online, baaki (every unpaid bill, any day), cancelled.',
    'Search by bill or phone number; "Change day" picks the days. Tap a bill to open it: Paid, send / remind, print, return.',
  ], [
    'పైన నంబర్ కింద ఉన్న బిల్లుల మొత్తం; దాని కింద ఏ విధంగా వచ్చిందో మొత్తాలు. చిప్స్: అన్నీ, క్యాష్, ఆన్‌లైన్, బాకీ (ఏ రోజైనా కట్టని బిల్లులు), రద్దు.',
    'బిల్ / ఫోన్ నంబర్‌తో వెతకండి; "రోజు మార్చు" తో రోజులు ఎంచుకోండి. బిల్లు నొక్కితే తెరుచుకుంటుంది: కట్టారు, పంపు / గుర్తు చేయి, ప్రింట్, వాపసు.',
  ]),
  '/biz/:id/reports': _H('Reports', 'రిపోర్ట్స్', [
    'The number on top is the sales of the day you chose; the face says how the day went, Listen reads it out.',
    'Each problem says why it happened and what to do; "Go there" opens the page that fixes it. Below: money, busy hours, items, customers, staff — tap one for its bars.',
    'Tap "Change day" for today, yesterday, 7 or 30 days. ⋮ has the night report.',
  ], [
    'పైన నంబర్ మీరు ఎంచుకున్న రోజు అమ్మకం; ముఖం రోజు ఎలా ఉందో చెబుతుంది, "వినండి" చదివి వినిపిస్తుంది.',
    'సమస్యలకు కారణం, ఏం చేయాలో ఉంటాయి; "అక్కడికి వెళ్ళు" సరిచేసే పేజీ తెరుస్తుంది. కింద డబ్బు, రద్దీ టైం, ఐటమ్స్, కస్టమర్లు, సిబ్బంది — ఒకటి నొక్కితే బార్లు కనిపిస్తాయి.',
    '"రోజు మార్చు" నొక్కి ఈ రోజు, నిన్న, 7 లేదా 30 రోజులు ఎంచుకోండి. ⋮ లో రాత్రి రిపోర్ట్.',
  ]),
  '/biz/:id/reports/day': _H('Day report', 'రోజు రిపోర్ట్', [
    'The report of that day (from the night notification): the face and sales on top, then the problems with what to do.',
    'Below are the parts of the full report: tap one for its bars. Listen reads the day out.',
  ], [
    'ఆ రోజు రిపోర్ట్ (రాత్రి నోటిఫికేషన్ నుంచి): పైన ముఖం, అమ్మకం, తర్వాత సమస్యలు, ఏం చేయాలో.',
    'కింద పూర్తి రిపోర్ట్ భాగాలు: ఒకటి నొక్కితే బార్లు కనిపిస్తాయి. "వినండి" ఆ రోజును చదివి వినిపిస్తుంది.',
  ]),
  '/biz/:id/reports/settings': _H('Night report', 'రాత్రి రిపోర్ట్', [
    'Two steps. 1: send the report every night? Yes or no. 2: choose the time.',
    'It goes to you and to the manager / accountant who can see reports.',
  ], [
    'రెండు స్టెప్స్. 1: ప్రతి రాత్రి రిపోర్ట్ పంపాలా? అవును / వద్దు. 2: టైం ఎంచుకోండి.',
    'మీకు, రిపోర్ట్స్ చూడగలిగే మేనేజర్ / అకౌంటెంట్‌కి వెళ్తుంది.',
  ]),
  '/biz/:id/staff': _H('Staff & attendance', 'సిబ్బంది & హాజరు', [
    'Who came today and when. Tap a person for their month, salary and advance.',
    'Check in, tasks, the shop-phone attendance and salary are the big buttons.',
  ], [
    'ఈ రోజు ఎవరు ఎప్పుడు వచ్చారు. పేరు నొక్కితే వారి నెల, జీతం, అడ్వాన్స్.',
    'హాజరు వేయి, పనులు, షాప్ ఫోన్ హాజరు, జీతాలు — పెద్ద బటన్లు.',
  ]),
  '/biz/:id/staff/today': _H("Today's attendance", 'ఈ రోజు హాజరు', [
    'The number on top is who is here today; under it how many are absent, late and far away. Each row shows when they came and went and a mark: P, A, OT or leave.',
    'Under each name: how it was marked (live face, shop phone, by owner), at the shop or far (with the distance), late, "from outside — your call" and "old app — no face check". These are never hidden.',
    'Tap a person, then one big button: Present, Absent, Overtime (1-4 hours, or Other to type the hours) or Leave.',
    'The big button at the bottom is your own check in / out. Shop phone attendance and setup are in the three-dot menu.',
  ], [
    'పైన సంఖ్య ఈ రోజు ఎంతమంది వచ్చారు; కింద ఎంతమంది రాలేదు, ఆలస్యం, దూరంగా. ప్రతి వరుసలో ఎప్పుడు వచ్చారు, వెళ్లారు, ఒక గుర్తు: P, A, OT లేదా సెలవు.',
    'ప్రతి పేరు కింద: ఎలా వేశారు (ముఖం లైవ్, షాప్ ఫోన్, ఓనర్), షాప్ దగ్గరా దూరమా (మీటర్లతో), ఆలస్యం, "బయట నుంచి — మీరు ఒప్పుకోవాలి", "పాత యాప్ — ముఖం చెక్ లేదు". ఇవి ఎప్పుడూ దాచం.',
    'ఒకరిని నొక్కి, ఒక పెద్ద బటన్: వచ్చారు, రాలేదు, ఎక్కువ గంటలు (1-4 గంటలు, లేదా "వేరే" నొక్కి గంటలు రాయండి) లేదా సెలవు.',
    'కింద పెద్ద బటన్ మీ హాజరు వేయడానికి. షాప్ ఫోన్ హాజరు, సెటప్ మూడు చుక్కల మెనూలో.',
  ]),
  '/biz/:id/staff/checkin': _H('Check in / out', 'హాజరు వేయి', [
    'Three steps. 1: tap the big round button ("I am in", later "I am leaving"). 2: your phone asks for its own fingerprint / face / PIN.',
    '3: done — the time and how far you are from the shop. No phone lock? It takes a selfie. Half day / leave: the words under the button.',
  ], [
    'మూడు స్టెప్స్. 1: పెద్ద గుండ్రటి బటన్ నొక్కండి ("వచ్చాను", తర్వాత "వెళ్తున్నా"). 2: మీ ఫోన్ వేలిముద్ర / ముఖం / PIN అడుగుతుంది.',
    '3: అయింది — టైం, షాప్ నుంచి దూరం. ఫోన్ లాక్ లేకపోతే సెల్ఫీ. హాఫ్ డే / సెలవు: బటన్ కింద మాటలు.',
  ]),
  '/biz/:id/staff/kiosk': _H('Shop phone attendance', 'షాప్ ఫోన్ హాజరు', [
    'For people without a phone: tap the name, then in or out, then a front-camera photo.',
    'Only the owner / manager see the photos; they are deleted after 90 days.',
  ], [
    'ఫోన్ లేనివారికి: పేరు నొక్కి, వచ్చాను / వెళ్తున్నా, తర్వాత ముందు కెమెరా ఫోటో.',
    'ఫోటోలు ఓనర్ / మేనేజర్‌కి మాత్రమే; 90 రోజుల తర్వాత తీసేస్తాం.',
  ]),
  '/biz/:id/staff/person/:ref': _H('One staff member', 'ఒక సిబ్బంది', [
    'The number on top is the salary to give this month. Below it the salary line by line: days × a day\'s pay, OT, paid shop holidays, bonus, advance, and what is left to give.',
    '"Salary settings" (or "Set the salary"): per month or per day, the amount and the OT rate an hour; it changes only after your yes.',
    'Tap a day to change it: present, absent, overtime (pick or type the hours) or leave. A day row also shows the advance given that day.',
    'The bottom button gives an advance or a bonus (1 how much, 2 saved). Other months: ⋮.',
  ], [
    'పైన నంబర్ ఈ నెల ఇవ్వాల్సిన జీతం. కింద జీతం లెక్క: రోజులు × రోజు జీతం, OT, జీతంతో షాప్ సెలవులు, బోనస్, అడ్వాన్స్, ఇంకా ఇవ్వాల్సింది.',
    '"జీతం సెట్టింగ్" (లేదా "జీతం పెట్టు"): నెలకా రోజుకా, ఎంత, OT గంటకు ఎంత; మీరు "అవును" అన్నాకే మారుతుంది.',
    'రోజు నొక్కి మార్చండి: వచ్చారు, రాలేదు, OT (గంటలు ఎంచుకోండి లేదా రాయండి), సెలవు. ఆ రోజు ఇచ్చిన అడ్వాన్స్ కూడా వరుసలో కనిపిస్తుంది.',
    'కింద బటన్‌తో అడ్వాన్స్ లేదా బోనస్ (1 ఎంత, 2 సేవ్). ఇతర నెలలు: ⋮.',
  ]),
  '/biz/:id/staff/salary': _H('Salary & advance', 'జీతాలు & అడ్వాన్స్', [
    'The number on top is the salaries you still have to give this month, worked out from attendance. Each row shows days, OT hours and the advance taken.',
    'Tap a person: "Gave ₹…" marks their salary as given and writes it into the cashbook as salary, or open their month. The big button does the same for the first person.',
    'Salary not set yet? Tap the person and set it on their month page.',
  ], [
    'పైన సంఖ్య ఈ నెల ఇంకా ఇవ్వాల్సిన జీతాలు, హాజరు నుంచి లెక్క. ప్రతి వరుసలో రోజులు, OT గంటలు, తీసుకున్న అడ్వాన్స్.',
    'ఒకరిని నొక్కండి: "₹… ఇచ్చేశాను" ఇచ్చినట్టు గుర్తించి క్యాష్‌బుక్‌లో జీతంగా రాస్తుంది, లేదా వారి నెల తెరవండి. పెద్ద బటన్ మొదటి వ్యక్తికి అదే చేస్తుంది.',
    'జీతం పెట్టలేదా? ఆ వ్యక్తిని నొక్కి వారి నెల పేజీలో పెట్టండి.',
  ]),
  '/biz/:id/staff/split': _H('Split an order', 'ఆర్డర్ పంచు', [
    'Say or type the order. Each part shows the person who usually does it.',
    'Tap a part to change the person, then OK sends each part as a task to their phone.',
  ], [
    'ఆర్డర్ చెప్పండి లేదా టైప్ చేయండి. ప్రతి భాగం దగ్గర సాధారణంగా చేసే వ్యక్తి కనిపిస్తారు.',
    'వ్యక్తిని మార్చడానికి భాగాన్ని నొక్కండి, ఓకే నొక్కితే ప్రతి భాగం వాళ్ళ ఫోన్‌కి పనిగా వెళ్తుంది.',
  ]),
  '/biz/:id/staff/tasks': _H('Tasks', 'పనులు', [
    'Give a task to a person — their phone rings. They tick it when done.',
    'Late tasks show in red and in the night report.',
  ], [
    'ఒకరికి పని ఇవ్వండి — వారి ఫోన్ మోగుతుంది. అయ్యాక వారు ✓ పెడతారు.',
    'ఆలస్యమైన పనులు ఎరుపులో, రాత్రి రిపోర్ట్‌లో కనిపిస్తాయి.',
  ]),
  '/biz/:id/staff/setup': _H('Attendance setup', 'హాజరు సెటప్', [
    "Tap a row to change it: the method (each person's phone, the shop phone, or both), work hours, lateness allowed, how near the shop they must be, no-cheating switches, shop holidays.",
    'The big button sets the shop location: stand in the shop and tap it once. A fake-GPS app is never taken as the shop.',
  ], [
    'ఒక వరుస నొక్కి మార్చండి: పద్ధతి (ప్రతి ఒక్కరి ఫోన్, షాప్ ఫోన్, లేదా రెండూ), పని టైం, ఆలస్యం ఓకే, షాప్‌కి ఎంత దగ్గర, మోసం రాకుండా స్విచ్‌లు, షాప్ సెలవులు.',
    'పెద్ద బటన్ షాప్ లొకేషన్ పెడుతుంది: షాప్‌లో నిలబడి ఒక్కసారి నొక్కండి. నకిలీ GPS యాప్ ఉంటే షాప్‌గా తీసుకోదు.',
  ]),
  '/biz/:id/menu': _H('Menu & items', 'మెనూ & ఐటమ్స్', [
    'The number on top is how many items you have. Tap a section to see its items; search finds an item by name or number in every section.',
    'The big button adds items. Sort with AI, menu photo and stock & barcodes are in the three-dots menu.',
  ], [
    'పైన ఉన్న సంఖ్య మీ ఐటమ్స్. విభాగం నొక్కితే దాని ఐటమ్స్; వెతుకుడు అన్ని విభాగాల్లో పేరు / నంబర్‌తో వెతుకుతుంది.',
    'పెద్ద బటన్ ఐటమ్స్ చేరుస్తుంది. AI తో సర్దు, మెనూ ఫోటో, స్టాక్ & బార్‌కోడ్ మూడు చుక్కల మెనూలో ఉన్నాయి.',
  ]),
  '/biz/:id/menu/sort': _H('Sort with AI', 'AI తో సర్దు', [
    'AI reads the item names in parts at the same time — it can take a minute or two.',
    'Open a section to move an item. Nothing changes until you tap Save.',
  ], [
    'AI ఐటమ్ పేర్లను భాగాలుగా ఒకేసారి చదువుతుంది — 1–2 నిమిషాలు పట్టవచ్చు.',
    'విభాగం తెరిచి ఐటమ్ మార్చవచ్చు. సేవ్ నొక్కే వరకు ఏదీ మారదు.',
  ]),
  '/biz/:id/menu/section/:name': _H('One section', 'ఒక విభాగం', [
    'Each item shows its price, how many sold today and whether it is sold out today; the switch turns it on / off for today.',
    'Chips on top: all, veg / non-veg (food shops), out today, most sold. Tap an item to open it (price, veg mark, details).',
  ], [
    'ప్రతి ఐటమ్ ధర, ఈ రోజు ఎన్ని అమ్మాం, ఈ రోజు ఉందో లేదో చూపిస్తుంది; స్విచ్‌తో ఈ రోజుకి ఆన్ / ఆఫ్ చేయండి.',
    'పైన చిప్స్: అన్నీ, వెజ్ / నాన్-వెజ్ (ఆహారం షాపులకు), లేనివి, ఎక్కువ అమ్మినవి. ఐటమ్ నొక్కితే తెరుచుకుంటుంది (ధర, వెజ్ గుర్తు, వివరాలు).',
  ]),
  '/biz/:id/menu/item/:pid': _H('One item', 'ఒక ఐటమ్', [
    'Tap a button to change the price, today\'s switch, the veg mark or the section.',
    'The photo, sizes and extras are under "Photo, size, extras". GST, HSN and stock are under "GST & details".',
  ], [
    'ధర, ఈ రోజు స్విచ్, వెజ్ గుర్తు, విభాగం మార్చడానికి బటన్ నొక్కండి.',
    'ఫోటో, సైజులు, ఎక్స్‌ట్రాలు "ఫోటో, సైజు, ఎక్స్‌ట్రాలు" లో. GST, HSN, స్టాక్ "GST & వివరాలు" లో.',
  ]),
  '/me/business/:id/profile': _H('Business details', 'బిజినెస్ వివరాలు', [
    'Fill the four ★ boxes: what you sell, about, address, open hours.',
    'The rest is optional: WhatsApp, website, social pages, offers, delivery. Tap Save.',
    'ASKODOX checks the details before the shop shows as verified.',
  ], [
    '★ ఉన్న నాలుగు బాక్సులు నింపండి: ఏం అమ్ముతారు, బిజినెస్ గురించి, అడ్రస్, తెరిచి ఉండే సమయం.',
    'మిగతావి మీ ఇష్టం: వాట్సాప్, వెబ్‌సైట్, సోషల్ పేజీలు, ఆఫర్లు, డెలివరీ. సేవ్ నొక్కండి.',
    'ASKODOX వివరాలు చూసిన తర్వాతే షాప్ వెరిఫైడ్‌గా కనిపిస్తుంది.',
  ]),
  '/me/business/:id/bill': _H('Bill', 'బిల్లు', [
    'Fastest: hold the big mic, say "one coffee, two tea, cash" and let go: the cash bill is made. 5 seconds to change or cancel it.',
    'No talking: tap the item, then how many on the number pad (coffee, 2, tea, 3), or only the amount (55), then Cash, UPI or Due. "Show" = one photo of the goods fills the bill; you tap Cash.',
    '"More": how they paid — cash, online (pick the app if you like; your QR shows) or due (name + pay date). A payment sound of',
    'the same amount asks "this one?". 3: done — WhatsApp, print, PDF, or "Change" (same day: yes makes a new bill, the old one is cancelled).',
    'Usual bills come as buttons: one tap = that cash bill. If something is not heard well, it asks and never guesses. A GST shop picks the GST % of typed lines under "More".',
  ], [
    'అన్నిటికన్నా వేగం: పెద్ద మైక్ పట్టుకుని "ఒక కాఫీ, రెండు టీ, క్యాష్" అని వేలు తీయండి, క్యాష్ బిల్లు అయిపోతుంది. మార్చడానికి 5 సెకన్లు ఉంటుంది.',
    'మాట్లాడకుండా: ఐటమ్ నొక్కి, కింద నంబర్లలో ఎన్నో నొక్కండి (కాఫీ, 2, టీ, 3), లేదా మొత్తం మాత్రమే (55), తర్వాత క్యాష్, UPI లేదా బాకీ. "చూపించు" = వస్తువుల ఫోటోతో బిల్లు నిండుతుంది; క్యాష్ మీరే నొక్కుతారు.',
    '"ఇంకా": ఎలా కట్టారో నొక్కండి — క్యాష్, ఆన్‌లైన్ (కావాలంటే యాప్ ఎంచుకోండి; మీ QR వస్తుంది), బాకీ (పేరు + కట్టే రోజు). అదే మొత్తం',
    'సౌండ్ వస్తే "ఇదేనా?" అడుగుతుంది. 3: అయింది — WhatsApp, ప్రింట్, PDF, లేదా "బిల్లు మార్చు" (అదే రోజు: అవును అంటే కొత్త బిల్లు, పాతది రద్దు).',
    'ఎక్కువగా వచ్చే బిల్లులు బటన్లుగా వస్తాయి: ఒక్క నొక్కు = ఆ క్యాష్ బిల్లు. సరిగా వినపడనిది అడుగుతుంది, ఊహించదు. GST షాప్ అయితే టైప్ చేసిన లైన్ల GST % "ఇంకా" లో.',
  ]),
  '/me/following': _H('Shops I follow', 'నేను ఫాలో చేస్తున్న షాప్‌లు', [
    'Shops you follow appear here. Tap one to see it and its updates.',
    'Following is free and anyone can do it; a shop owner can follow other shops too.',
  ], [
    'మీరు ఫాలో చేసే షాప్‌లు ఇక్కడ ఉంటాయి. ఒకదాన్ని నొక్కి, దాని వివరాలు చూడండి.',
    'ఫాలో చేయడం ఉచితం. ఎవరైనా చేయవచ్చు; షాప్ యజమాని ఇతర షాప్‌లనూ ఫాలో చేయవచ్చు.',
  ]),
  '/shops/:id/post': _H("Today's post", 'ఈ రోజు పోస్ట్', [
    'Write one line in Telugu or English. The picture shows your shop name and ASKODOX.',
    'One post a day. Followers of your shop see it in their shop updates.',
  ], [
    'ఒక లైన్ తెలుగులో లేదా ఇంగ్లీష్‌లో రాయండి. చిత్రంలో మీ షాప్ పేరు, ASKODOX ఉంటాయి.',
    'రోజుకు ఒక్క పోస్ట్. మీ షాప్‌ను ఫాలో చేసేవారికి షాప్ అప్‌డేట్స్‌లో కనిపిస్తుంది.',
  ]),
  '/me/shop-feed': _H('Shop updates', 'షాప్ అప్‌డేట్స్', [
    'Pictures from the shops you follow. Share sends the picture and its caption.',
    'The ASKODOX line is part of the picture, so it stays when shared.',
  ], [
    'మీరు ఫాలో చేసే షాప్‌ల చిత్రాలు. షేర్ చేస్తే చిత్రం, క్యాప్షన్ వెళ్తాయి.',
    'ASKODOX లైన్ చిత్రంలోనే ఉంటుంది, షేర్ చేసినా అలాగే ఉంటుంది.',
  ]),
  '/me/ai-credits': _H('AI Credits', 'AI క్రెడిట్స్', [
    'Your AI Credits balance and what each AI use costs (only when charging is on).',
    'Recharge opens Razorpay; credits are added only after Razorpay confirms the payment.',
    'Credits are only for ASKODOX AI — not cash, not transferable, never used to pay a seller.',
  ], [
    'మీ AI Credits బ్యాలెన్స్, ఒక్కో AI వాడకానికి ఎంత (ఛార్జీ మొదలైనప్పుడే).',
    'రీఛార్జ్ Razorpay తెరుస్తుంది; Razorpay ఓకే చేశాకే క్రెడిట్స్ చేరతాయి.',
    'క్రెడిట్స్ ASKODOX AI కి మాత్రమే — క్యాష్ కాదు, వేరేవాళ్ళకు పంపలేరు, సెల్లర్‌కి కట్టడానికి వాడలేరు.',
  ]),
  '/me/payments': _H('Money', 'మనీ', [
    'Today shows the payments your phone heard and how many times it spoke them.',
    'These totals come from phone notifications, not the bank — check big amounts in your bank app.',
    'Show my QR and My accounts open your own UPI / bank; Alerts switches the voice on.',
  ], [
    'ఈ రోజు ఫోన్ విన్న పేమెంట్లు, ఎన్నిసార్లు మాట్లాడిందో కనిపిస్తుంది.',
    'ఈ లెక్క ఫోన్ నోటిఫికేషన్ల నుంచి, బ్యాంక్ నుంచి కాదు — పెద్ద మొత్తాలు బ్యాంక్ యాప్‌లో చూసుకోండి.',
    '"నా QR చూపించు", "నా ఖాతాలు" మీ UPI / బ్యాంక్ తెరుస్తాయి; "అలర్ట్స్" వాయిస్ ఆన్ చేస్తుంది.',
  ]),
  '/money-home': _H('Money', 'మనీ', [
    'Me side = your own money (this month in / out); My Business side = the shop\'s money (today, dues, new orders). They never mix.',
    'Every page is an icon with its name. Press and hold to arrange: it sits wherever you drop it (the others shift), to the edge = the next screen. A folder: press, hold, let go → "Put in a folder".',
    '"−" hides a page (never deleted); "Hidden" brings it back; "Reset" puts the screen back as it came. Payment voice: tap a line to switch what the phone says, ▶ to hear it.',
  ], [
    'నేను వైపు = మీ సొంత డబ్బు (ఈ నెల వచ్చింది / పోయింది); నా బిజినెస్ వైపు = షాప్ డబ్బు (ఈ రోజు, బాకీ, కొత్త ఆర్డర్లు). రెండూ కలవవు.',
    'ప్రతి పేజీ ఒక ఐకాన్, కింద పేరు. పట్టుకుని లాగండి: ఎక్కడ వదిలితే అక్కడే కూర్చుంటుంది (మిగతావి జరుగుతాయి), అంచుకి లాగితే తర్వాతి స్క్రీన్. ఫోల్డర్: నొక్కి పట్టి వదలండి → "ఫోల్డర్‌లో పెట్టు".',
    '"−" పేజీని దాచుతుంది (తొలగించదు); "దాచినవి" లో తిరిగి పెట్టండి; "మొదటిలా" మొదట ఉన్నట్టు పెడుతుంది. పేమెంట్ వాయిస్: వరుస నొక్కి ఆన్ / ఆఫ్, ▶ తో వినండి.',
  ]),
  // The side page (owner 2026-12-03: the sides are "నేను / Me" and "నా బిజినెస్ / My Business", never కొను / అమ్ము):
  // everything of the side that is not money. Owner 2026-12-07 phone: the eye still said the old "కొను / అమ్ము".
  '/mode': _H('Me / My Business', 'నేను / నా బిజినెస్', [
    'Every page of your side except money: on Me your orders, bookings, tickets and shops you follow; on My Business your shop\'s orders, items, staff, customers and settings.',
    'Switch between Me and My Business from the ☰ menu. Money stays under "Money".',
    'Search at the top finds any page of this side. Press and hold a page to arrange it, like on a phone.',
  ], [
    'మీ వైపు ఉన్న అన్ని పేజీలు, డబ్బు తప్ప: నేను లో మీ ఆర్డర్లు, బుకింగ్స్, టికెట్లు, ఫాలో చేసే షాపులు; నా బిజినెస్‌లో మీ షాప్ ఆర్డర్లు, ఐటమ్స్, సిబ్బంది, కస్టమర్లు, సెట్టింగ్స్.',
    'నేను, నా బిజినెస్ మధ్య మారడానికి ☰ మెనూ నొక్కండి. డబ్బు "మనీ" లోనే ఉంటుంది.',
    'పైన వెతికితే ఈ వైపు ఏ పేజీ అయినా దొరుకుతుంది. పేజీని పట్టుకుని ఫోన్ లాగా సర్దుకోవచ్చు.',
  ]),
  '/payment-voice': _H('Payment voice', 'పేమెంట్ వాయిస్', [
    'Tap a line to switch on or off what the phone says out loud: money received, sent, bill / EMI paid, refund, cashback, pending, failed, bill due, autopay, money asked.',
    '▶ plays the exact words. The "looks fake" warning is always on — a fake message is never counted as money.',
  ], [
    'ఫోన్ ఏం చెప్పాలో వరుస నొక్కి ఆన్ / ఆఫ్ చేయండి: డబ్బు వచ్చింది, పంపారు, బిల్లు / EMI కట్టారు, రీఫండ్, క్యాష్‌బ్యాక్, పెండింగ్, ఫెయిల్, బిల్లు కట్టాలి, ఆటోపే, డబ్బు అడిగారు.',
    '▶ నొక్కితే అవే మాటలు వినిపిస్తాయి. "ఫేక్‌లా ఉంది" హెచ్చరిక ఎప్పుడూ ఆన్ — ఫేక్ మెసేజ్ డబ్బుగా లెక్కలోకి రాదు.',
  ]),
  // The iPhone web app (owner 2026-12-14).
  '/payment-voice/iphone': _H('iPhone payment voice', 'iPhone పేమెంట్ వాయిస్', [
    'Tap "Yes, voice on" once: an iPhone plays sound only after a tap. The screen then stays on and each new shop payment is spoken.',
    'Keep this page open and the phone charging on a stand. With the page closed, only a written notification comes.',
  ], [
    '"అవును, వాయిస్ ఆన్" ఒకసారి నొక్కండి: iPhone ఒక టచ్ తర్వాతే సౌండ్ ఇస్తుంది. తర్వాత స్క్రీన్ ఆన్‌లో ఉంటుంది, షాప్‌కి వచ్చే ప్రతి పేమెంట్ చెబుతుంది.',
    'ఈ పేజీ తెరిచి, ఫోన్ ఛార్జింగ్‌లో స్టాండ్ మీద ఉంచండి. పేజీ మూస్తే రాసిన నోటిఫికేషన్ మాత్రమే వస్తుంది.',
  ]),
  '/payment-voice/iphone-setup': _H('ASKODOX on iPhone', 'iPhone లో ASKODOX', [
    'One step at a time: Safari, Share ⬆️, "Add to Home Screen", "Add". Tap Done after each step.',
    'Then open ASKODOX from the new icon and turn on payment voice.',
  ], [
    'ఒక్కో స్టెప్: Safari, Share ⬆️, "Add to Home Screen", "Add". ప్రతి స్టెప్ తర్వాత "అయింది" నొక్కండి.',
    'తర్వాత కొత్త ASKODOX బొమ్మ నుండి తెరిచి పేమెంట్ వాయిస్ ఆన్ చేయండి.',
  ]),
  '/group-buy': _H('Buy together', 'కలిసి కొనుగోలు', [
    'Neighbours or relatives join with the 6-letter code and say how much each wants.',
    'When the group reaches the shop\'s bulk quantity, each person gets the bulk price on their own order and pays the shop only for their own share.',
  ], [
    'పక్కింటివాళ్లు, బంధువులు 6 అక్షరాల కోడ్‌తో చేరి ఒక్కొక్కరికి ఎంత కావాలో చెబుతారు.',
    'గ్రూప్ మొత్తం షాపు బల్క్ పరిమాణానికి చేరగానే, ఒక్కొక్కరికి వారి సొంత ఆర్డర్‌లో బల్క్ ధర వస్తుంది; ఎవరి వాటా వాళ్లే షాపుకి కడతారు.',
  ]),
  '/me/returns': _H('My returns', 'నా రిటర్న్స్', [
    'Ask a shop to take something back at ANY hour, even at night: pick the bill, tick the items, say why.',
    'Choose when someone may pick it up, or "I will bring it". If the shop has return rules, the answer comes at once.',
    'You see each step here: accepted, pickup on the way, refunded (cash / UPI as the shop gave it).',
  ], [
    'ఏ సమయంలో అయినా, రాత్రి కూడా, వస్తువు తిరిగి ఇస్తామని షాపుకు చెప్పండి: బిల్లు ఎంచుకుని, వస్తువులు టిక్ చేసి, కారణం చెప్పండి.',
    'ఎప్పుడు వచ్చి తీసుకెళ్ళాలో ఎంచుకోండి, లేదా "నేనే తెస్తాను". షాపుకు నియమాలు ఉంటే జవాబు వెంటనే వస్తుంది.',
    'ప్రతి అడుగు ఇక్కడ కనిపిస్తుంది: అంగీకరించారు, పికప్ వస్తోంది, డబ్బు తిరిగి ఇచ్చారు.',
  ]),
  '/me/dues': _H('Coming up', 'కట్టాల్సినవి', [
    'The number on top is what is due this week; under it, this month in all. The big button adds EMI, current bill, rent, recharge with the date; the phone says them 2 days before and on the day.',
    'Bills that came by SMS and payments that look like an EMI are at the top of the list — tap one to add it, or tap "Not this".',
    'Tap a due: Paid, Edit or Delete (asks once).',
  ], [
    'పైన నంబర్ = ఈ వారం కట్టాల్సింది; దాని కింద ఈ నెల మొత్తం. పెద్ద బటన్ EMI, కరెంట్ బిల్, అద్దె, రీఛార్జ్ తేదీతో జోడిస్తుంది; గడువుకు 2 రోజుల ముందు, ఆ రోజు ఫోన్ చెప్తుంది.',
    'SMS లో వచ్చిన బిల్లులు, EMI లా ఉన్న పేమెంట్లు లిస్ట్ పైన ఉంటాయి — నొక్కి జోడించండి లేదా "ఇది కాదు" అనండి.',
    'ఒకదాన్ని నొక్కితే: కట్టాను, మార్చు, తొలగించు (ఒకసారి అడుగుతుంది).',
  ]),
  '/me/wrong-payment': _H('Money went wrong', 'డబ్బు తప్పుగా వెళ్ళింది', [
    'Say what happened: sent by mistake, cheated, never sent by you, or stuck. The one thing to do first is shown.',
    'The complaint for the bank is written from the payment message. You check it, copy it and give it; nothing is sent by itself.',
    'The next steps come in order. If you want, ASKODOX asks after three days how it went. The details stay on this phone.',
  ], [
    'ఏం జరిగిందో చెప్పండి: పొరపాటున పంపారా, మోసపోయారా, మీరు పంపనే లేదా, మధ్యలో ఆగిందా. ముందు చేయాల్సిన ఒక్క పని చూపిస్తుంది.',
    'పేమెంట్ మెసేజ్ చూసి బ్యాంక్‌కి ఇచ్చే ఫిర్యాదు రాసి ఉంచుతుంది. మీరు చూసి, కాపీ చేసి ఇవ్వాలి. దానంతట అది ఎవరికీ పంపదు.',
    'తర్వాత చేయాల్సినవి వరుసగా ఉంటాయి. కావాలంటే మూడు రోజుల తర్వాత ఏమైందో అడుగుతుంది. వివరాలు ఈ ఫోన్‌లోనే ఉంటాయి.',
  ]),
  '/me/due-reminders': _H('Reminders', 'గుర్తులు', [
    'Take a photo of a card, policy or bill; only the last 4 digits, the date and the amount are kept.',
    'The card lists what is kept: Yes saves, Change lets you fix it first, No keeps nothing. Each saved one has Paid (moves to the next date) and Stop reminding.',
    'For tablets, a doctor visit or anything else, just tell ASKODOX in the chat what and when. It comes as a notification at those times and is listed here.',
  ], [
    'కార్డ్, పాలసీ లేదా బిల్ ఫోటో తీయండి; చివరి 4 అంకెలు, తేదీ, మొత్తం మాత్రమే ఉంచుతాం.',
    'ఏమి ఉంచుతామో కార్డ్ చెప్తుంది: అవును = సేవ్, సరిచెయ్యి = ముందు మార్చండి, కాదు = ఏమీ ఉంచము. ప్రతి దానిపై కట్టాను (తర్వాత తేదీకి), ఇక గుర్తు చేయొద్దు.',
    'మాత్రలు, డాక్టర్ దగ్గరికి వెళ్ళడం, ఇంకేదైనా సరే, ఏది ఎప్పుడో చాట్‌లో చెప్పండి చాలు. ఆ సమయాలకి ఫోన్‌కి నోటిఫికేషన్ వస్తుంది, ఇక్కడ కనిపిస్తాయి.',
  ]),
  '/cart': _H('My cart', 'నా కార్ట్', [
    'Items from many shops in one cart, grouped by shop with each shop\'s delivery promise. Remove takes a line out.',
    '"Check the order" shows what will be ordered; Yes places the order, Change goes back to change it, No leaves it. You pay each shop directly: on arrival, or first when that shop asks for it (the list says so).',
  ], [
    'చాలా షాపుల ఐటమ్స్ ఒకే కార్ట్‌లో, షాప్ వారీగా ఉంటాయి; ప్రతి షాప్ ఎప్పుడు ఇస్తుందో కనిపిస్తుంది. తీసేయి = ఆ వరుస తీసేస్తుంది.',
    'ఆర్డర్ చూడు = ఏమి ఆర్డర్ అవుతుందో చూపిస్తుంది; అవును = ఆర్డర్, సరిచెయ్యి = వెనక్కి వెళ్ళి మార్చండి, కాదు = వదిలేయి. డబ్బు నేరుగా ప్రతి షాప్‌కే: అందినప్పుడు, లేదా ఆ షాప్ అడిగితే ముందే (లిస్ట్‌లో కనిపిస్తుంది).',
  ]),
  '/money': _H('My money', 'నా డబ్బు', [
    'Every payment, bill and account in one list: switch between your own money and each shop at the top.',
    'When a payment matches a bill, tap "Yes, join" -- nothing is joined without your tap. Tap a row to set what it was for.',
    'Upcoming payments: add EMI, current bill, rent, recharge; the phone says them 2 days before and on the day.',
  ], [
    'ప్రతి పేమెంట్, బిల్లు, ఖాతా ఒకే లిస్ట్‌లో: పైన మీ సొంతం / ప్రతి షాప్ మధ్య మారండి.',
    'పేమెంట్ ఒక బిల్‌కి సరిపోతే "అవును, జత చేయి" నొక్కండి — మీరు నొక్కకుండా ఏదీ జత అవ్వదు. వరుస నొక్కి "దేనికి" పెట్టండి.',
    'రాబోయే చెల్లింపులు: EMI, కరెంట్ బిల్, అద్దె, రీఛార్జ్ జోడించండి; గడువుకు 2 రోజుల ముందు, ఆ రోజు ఫోన్ చెప్తుంది.',
  ]),
  '/me/bills': _H('My bills', 'నా బిల్లులు', [
    'The number on top is what is left to pay on the bills shops sent to your number. Tap a bill to see it. Below: papers to show, like an OP slip.',
    'Pay by UPI opens your UPI app with the amount filled in; the money goes straight to the shop. Not today? Tell the shop the date.',
    'After paying, tap "I have paid" so the shop checks and closes the bill. Paid bills are in the three-dots menu.',
  ], [
    'పైన ఉన్న సంఖ్య షాపులు మీ నంబర్‌కి పంపిన బిల్లుల్లో ఇంకా కట్టాల్సింది. బిల్లు నొక్కి చూడండి. కింద: ఓపీ చీటీ లాంటి చూపించే కాగితాలు.',
    '"UPI లో కట్టు" నొక్కితే మొత్తం నిండిన UPI యాప్ తెరుచుకుంటుంది; డబ్బు నేరుగా షాప్‌కి వెళ్తుంది. ఇవాళ కాదా? షాప్‌కి తేదీ చెప్పండి.',
    'కట్టాక "కట్టేశాను" నొక్కితే షాప్ చూసి బిల్లు ముగిస్తుంది. కట్టినవి మూడు చుక్కల మెనూలో ఉన్నాయి.',
  ]),
  '/bills/:id': _H('Bill history', 'బిల్లుల హిస్టరీ', [
    'The number on top is the total of the bills below; under it the totals by way of paying. Chips: all, cash, online, baaki (every unpaid bill, any day), cancelled.',
    'Search by bill or phone number; "Change day" picks the days. Tap a bill to open it: Paid, send / remind, print, return.',
  ], [
    'పైన నంబర్ కింద ఉన్న బిల్లుల మొత్తం; దాని కింద ఏ విధంగా వచ్చిందో మొత్తాలు. చిప్స్: అన్నీ, క్యాష్, ఆన్‌లైన్, బాకీ (ఏ రోజైనా కట్టని బిల్లులు), రద్దు.',
    'బిల్ / ఫోన్ నంబర్‌తో వెతకండి; "రోజు మార్చు" తో రోజులు ఎంచుకోండి. బిల్లు నొక్కితే తెరుచుకుంటుంది: కట్టారు, పంపు / గుర్తు చేయి, ప్రింట్, వాపసు.',
  ]),
  '/me/payments/phone': _H('My phone payments', 'నా ఫోన్ పేమెంట్లు', [
    'Switch it on, then allow notification access for ASKODOX once.',
    'My apps / SMS: add or remove the apps and bank SMS you want read; rename or delete any of them.',
    'My accounts names the bank accounts; History lists every credit and debit — each row can be deleted.',
    'A bill, recharge, EMI or premium you paid shows as ONE payment that went out (the bank "Bill Paid" SMS, the app message and the company receipt join into one); a bill that only CAME is a note or an upcoming payment, never money paid.',
  ], [
    'ఆన్ చేసి, ASKODOX కి నోటిఫికేషన్ యాక్సెస్ ఒకసారి ఇవ్వండి.',
    'నా యాప్‌లు / SMS: మీకు కావలసిన యాప్‌లు, బ్యాంక్ SMS జోడించండి లేదా తీసేయండి; ఏదైనా పేరు మార్చవచ్చు, తొలగించవచ్చు.',
    'నా ఖాతాలు లో బ్యాంక్ ఖాతాలకు పేరు పెట్టండి; హిస్టరీ లో ప్రతి క్రెడిట్ / డెబిట్ ఉంటుంది — ప్రతి వరుస తొలగించవచ్చు.',
    'మీరు కట్టిన బిల్, రీఛార్జ్, EMI, ప్రీమియం ఒకే "వెళ్ళిన" పేమెంట్‌గా కనిపిస్తుంది (బ్యాంక్ "Bill Paid" SMS, యాప్ మెసేజ్, కంపెనీ రసీదు ఒకటిగా కలుస్తాయి); బిల్ వచ్చింది మాత్రమే అయితే అది నోట్ లేదా రాబోయే పేమెంట్ — కట్టిన డబ్బు కాదు.',
  ]),
  '/me/payment-methods': _H('My payment methods', 'నా పేమెంట్ పద్ధతులు', [
    'On top: the QR customers scan (your default UPI). Share or copy it from ⋮.',
    'The big button adds a UPI QR from ANY app or bank — pick its photo or photograph it — or type the UPI ID, or a bank account.',
    'Tap a saved one to make it the default or remove it (asks once). Bank numbers are stored encrypted; money goes straight to you.',
  ], [
    'పైన: కస్టమర్ స్కాన్ చేసే QR (మీ ముఖ్యమైన UPI). ⋮ లో షేర్ / కాపీ.',
    'పెద్ద బటన్: ఏ యాప్ / బ్యాంక్ UPI QR అయినా — ఫోటో ఎంచుకోండి లేదా తీయండి — లేదా UPI ID టైప్, లేదా బ్యాంక్ ఖాతా.',
    'సేవ్ చేసినదాన్ని నొక్కితే ముఖ్యమైనదిగా చేయొచ్చు లేదా తీసేయొచ్చు (ఒకసారి అడుగుతుంది). బ్యాంక్ నంబర్ ఎన్‌క్రిప్ట్; డబ్బు నేరుగా మీకే.',
  ]),
  '/me/payment-alerts': _H('Payment sound alerts', 'పేమెంట్ సౌండ్ అలర్ట్', [
    'Give your shop / business name and state once, then press "Start".',
    'If you have one shop, its alert page opens straight away; if you have several, pick the shop here.',
    'Staff, who hears it, voice and history are all on the shop\'s alert page.',
  ], [
    'మీ షాప్ పేరు, రాష్ట్రం ఒకసారి ఇచ్చి "మొదలుపెట్టు" నొక్కండి.',
    'ఒకే షాప్ ఉంటే దాని అలర్ట్ పేజీ నేరుగా తెరుచుకుంటుంది; ఎక్కువ ఉంటే ఇక్కడ షాప్ ఎంచుకోండి.',
    'సిబ్బంది, ఎవరు వింటారు, వాయిస్, హిస్టరీ — అన్నీ షాప్ అలర్ట్ పేజీలోనే.',
  ]),
  '/me/payment-alerts/:id': _H('Payment alerts', 'పేమెంట్ అలర్ట్స్', [
    'Do the setup card at the top first, one step at a time.',
    'Each row opens its own page: 1 This phone, 2 Who hears it, 3 Settings, 4 History.',
    'Big amounts: always check your bank app — alerts only say "received".',
  ], [
    'ముందు పైన ఉన్న సెటప్ కార్డ్ ఒక్కో అడుగు పూర్తి చేయండి.',
    'ప్రతి వరుస దాని పేజీ తెరుస్తుంది: 1 ఈ ఫోన్, 2 ఎవరు వింటారు, 3 సెట్టింగ్స్, 4 హిస్టరీ.',
    'పెద్ద మొత్తాలు ఎప్పుడూ బ్యాంక్ యాప్‌లో చూసుకోండి — అలర్ట్ "అందింది" అని మాత్రమే చెబుతుంది.',
  ]),
  '/me/payment-alerts/:id/:view': _H('Payment alerts — one section', 'పేమెంట్ అలర్ట్స్ — ఒక భాగం', [
    'This page is one part of Payment alerts; the back arrow returns to the list of parts.',
    "Status & tests switches alerts on and tests the speaker; Who hears it = one switch per person: ON = their phone speaks the shop's payments, OFF = it does not (their job does not matter).",
    'Voice & quiet time sets the voice; Payment history lists every alert — check big amounts in your bank app.',
  ], [
    'ఈ పేజీ పేమెంట్ అలర్ట్స్‌లో ఒక భాగం; వెనక బాణం భాగాల జాబితాకు తీసుకెళ్తుంది.',
    'స్థితి & టెస్ట్‌లో అలర్ట్స్ ఆన్ చేసి స్పీకర్ టెస్ట్ చేయండి; ఎవరు వింటారు = ఒక్కొక్కరికి ఒక్క స్విచ్: ఆన్ = వాళ్ల ఫోన్ షాపు పేమెంట్లు చెబుతుంది, ఆఫ్ = చెప్పదు (పని ఏదైనా సరే).',
    'వాయిస్ & నిశ్శబ్ద సమయం లో గొంతు; పేమెంట్ హిస్టరీ లో అన్ని అలర్ట్స్ — పెద్ద మొత్తాలు బ్యాంక్ యాప్‌లో చూసుకోండి.',
  ]),
  '/pos/:id/payment-alerts': _H('Payment alerts', 'పేమెంట్ అలర్ట్స్', [
    'Turn on alerts for the shop, then "Turn on" notification access and switch ASKODOX on in Android settings.',
    'Press "Speaker test" — connect a Bluetooth speaker first if you want the voice there.',
    'Every payment notification is listed with its time, app, voice status and "received" — check big amounts in your bank app.',
  ], [
    'షాపుకు అలర్ట్స్ ఆన్ చేసి, నోటిఫికేషన్ యాక్సెస్ "ఆన్ చేయండి" నొక్కి Android సెట్టింగ్స్‌లో ASKODOX ఆన్ చేయండి.',
    '"స్పీకర్ టెస్ట్" నొక్కండి — బ్లూటూత్ స్పీకర్‌లో కావాలంటే ముందు దాన్ని కనెక్ట్ చేయండి.',
    'ప్రతి పేమెంట్ నోటిఫికేషన్ సమయం, యాప్, వాయిస్ స్థితితో "అందింది" అని కనిపిస్తుంది — పెద్ద మొత్తాలు బ్యాంక్ యాప్‌లో చూసుకోండి.',
  ]),
  '/pos/:id/selfshop': _H('Self-shopping', 'సెల్ఫ్ షాపింగ్', [
    'The big number is today\'s entry code — show it at the entrance (the QR poster is in the ⋮ menu). It changes every day.',
    'The list shows who is shopping now; tap a list to open its exit check.',
    "Tap the big button and type the 4-digit exit code from the customer's phone. If self-shopping is off, the big button turns it on.",
  ], [
    'పెద్ద అంకె ఈ రోజు ప్రవేశ కోడ్ — ద్వారం దగ్గర చూపించండి (QR పోస్టర్ ⋮ మెనూలో ఉంది). అది రోజూ మారుతుంది.',
    'ఇప్పుడు ఎవరు షాపింగ్ చేస్తున్నారో లిస్ట్‌లో ఉంటుంది; లిస్ట్ నొక్కితే ఎగ్జిట్ చెక్ తెరుచుకుంటుంది.',
    'పెద్ద బటన్ నొక్కి కస్టమర్ ఫోన్‌లోని 4 అంకెల ఎగ్జిట్ కోడ్ రాయండి. ఆఫ్‌లో ఉంటే పెద్ద బటన్ ఆన్ చేస్తుంది.',
  ]),
  '/pos/:id/selfshop/:sid': _H('Exit check', 'ఎగ్జిట్ చెక్', [
    'On top is the total; below is the customer\'s list. Tap an item to take it off (it asks once).',
    'Ask the customer to lay all items with barcodes facing up and tap the big button: ONE photo is compared with the list.',
    'Check "not seen" items and quantities above one by hand; the big button then becomes Bill & take payment.',
  ], [
    'పైన మొత్తం, కింద కస్టమర్ లిస్ట్ ఉంటాయి. సరుకు నొక్కితే లిస్ట్ నుండి తీసేయవచ్చు (ఒకసారి అడుగుతుంది).',
    'సరుకులు బార్‌కోడ్‌లు పైకి కనిపించేలా పెట్టమని కస్టమర్‌కి చెప్పి, పెద్ద బటన్ నొక్కండి: ఒకే ఫోటోను లిస్ట్‌తో పోలుస్తుంది.',
    '"కనబడలేదు" అన్నవి, ఒకటి కంటే ఎక్కువ ఉన్నవి చేతితో చూడండి; తర్వాత పెద్ద బటన్ "బిల్లు & చెల్లింపు" అవుతుంది.',
  ]),
  '/shop-scan': _H('Scan & shop', 'స్కాన్ చేసి కొనండి', [
    'Tap the big button and photograph the QR at the shop entrance (typing the 6-digit code is in the ⋮ menu).',
    "Tap Scan barcode for each item — it is added to your list with the shop's price. Tap an item for one less / one more.",
    'Tap Checkout at the end of the list, show the big exit code at the counter, and pay there.',
  ], [
    'పెద్ద బటన్ నొక్కి షాప్ ద్వారం దగ్గర QR ఫోటో తీయండి (6 అంకెల కోడ్ రాయడం ⋮ మెనూలో ఉంది).',
    'ప్రతి సరుకుకి "బార్‌కోడ్ స్కాన్" నొక్కండి — షాప్ ధరతో మీ లిస్ట్‌లో చేరుతుంది. సరుకు నొక్కితే ఒకటి తగ్గించు / పెంచు.',
    'లిస్ట్ చివర "చెకౌట్" నొక్కి, కౌంటర్‌లో పెద్ద ఎగ్జిట్ కోడ్ చూపించి, అక్కడ డబ్బు ఇవ్వండి.',
  ]),
  '/me/shop-advances': _H('Shop advances', 'షాప్ అడ్వాన్సులు', [
    'Advances shops recorded for your number are listed here.',
    'Approve only what you really paid or agreed; tap "No" otherwise.',
    'ASKODOX keeps the record only — the money is with the shop.',
  ], [
    'షాప్‌లు మీ నంబర్‌కి నమోదు చేసిన అడ్వాన్సులు ఇక్కడ ఉంటాయి.',
    'మీరు నిజంగా ఇచ్చిన / ఒప్పుకున్నవి మాత్రమే ఆమోదించండి; లేదంటే "కాదు" నొక్కండి.',
    'ASKODOX రికార్డు మాత్రమే ఉంచుతుంది — డబ్బు షాప్ దగ్గర ఉంటుంది.',
  ]),
  // ------------------------------------------------------------- smart tools
  '/tools': _H('Smart Tools', 'స్మార్ట్ టూల్స్', [
    'Tap a tool to open it. Faded tiles are not built yet — tap to see what they need.',
    'Results are estimates, never certified measurements.',
  ], [
    'టూల్ నొక్కి తెరవండి. మసకగా ఉన్నవి ఇంకా తయారు కాలేదు — నొక్కితే ఏం కావాలో చెబుతుంది.',
    'ఫలితాలు అంచనాలు మాత్రమే, సర్టిఫైడ్ కొలతలు కావు.',
  ]),
  '/tools/level': _H('Level', 'లెవెల్', [
    'Lay the phone flat (or on its edge) on the surface.',
    'The bubble is centred when the surface is level. Use "Zero here" for a case bump.',
  ], [
    'ఫోన్‌ని చూడాల్సిన చోట చదునుగా (లేదా అంచు మీద) పెట్టండి.',
    'బుడగ మధ్యలో ఉంటే సమంగా ఉంది. కేస్ ఎత్తు ఉంటే "ఇక్కడ సున్నా" వాడండి.',
  ]),
  '/tools/compass': _H('Compass', 'దిక్సూచి', [
    'Hold the phone flat, away from metal and electronics.',
    'It shows magnetic north, not true north.',
  ], [
    'ఫోన్‌ని చదునుగా, లోహం / ఎలక్ట్రానిక్స్‌కి దూరంగా పట్టుకోండి.',
    'ఇది అయస్కాంత ఉత్తరం చూపిస్తుంది, నిజమైన ఉత్తరం కాదు.',
  ]),
  '/tools/count': _H('Count from a photo', 'ఫోటోతో లెక్క', [
    'Write what to count (bricks, bottles, sacks...) or leave it empty, then take a photo.',
    'A dot is put on each one. Tap a wrong dot to remove it, tap a missed one to add it.',
    'Add more photos for a big pile -- the counts add up. Share the count on WhatsApp. The photo is not kept.',
  ], [
    'ఏం లెక్కపెట్టాలో రాయండి (ఇటుకలు, బాటిల్స్, బస్తాలు...) లేదా ఖాళీగా ఉంచి ఫోటో తీయండి.',
    'ప్రతి దాని మీద ఒక చుక్క వస్తుంది. తప్పు చుక్క మీద టచ్ చేస్తే పోతుంది, మిస్ అయిన దాని మీద టచ్ చేస్తే కలుస్తుంది.',
    'పెద్ద కుప్పకు ఇంకా ఫోటోలు కలపండి -- మొత్తం కలుస్తుంది. WhatsApp లో షేర్ చేయండి. ఫోటో ఉంచం.',
  ]),
  '/tools/measure-photo': _H('Measure from a photo', 'ఫోటోతో కొలత', [
    'Put an A4 sheet or bank card flat beside the object and take a straight photo.',
    'Tap the reference\'s two ends, then the object\'s two ends.',
  ], [
    'A4 పేపర్ లేదా బ్యాంక్ కార్డ్ వస్తువు పక్కనే చదునుగా పెట్టి నేరుగా ఫోటో తీయండి.',
    'రిఫరెన్స్ రెండు చివర్లు, తర్వాత వస్తువు రెండు చివర్లు నొక్కండి.',
  ]),
  '/tools/protractor': _H('Protractor', 'ప్రొట్రాక్టర్', [
    'Take a straight photo of the angle.',
    'Tap the corner first, then one point on each arm.',
  ], [
    'కోణాన్ని నేరుగా ఫోటో తీయండి.',
    'ముందు మూల నొక్కండి, తర్వాత ఒక్కో భుజంపై ఒక చోట.',
  ]),
  '/tools/magnifier': _H('Magnifier', 'మాగ్నిఫైయర్', [
    'Take a close photo of the small print.',
    'Pinch or use 2x / 4x / 8x to zoom; Contrast makes faint text darker.',
  ], [
    'చిన్న అక్షరాలకు దగ్గరగా ఫోటో తీయండి.',
    'వేళ్లతో లేదా 2x / 4x / 8x తో జూమ్ చేయండి; కాంట్రాస్ట్ మసక అక్షరాలను ముదురుగా చేస్తుంది.',
  ]),
  '/tools/light': _H('Light meter', 'వెలుతురు కొలత', [
    'Point the front of the phone at the light and tap Measure (or Live).',
  ], [
    'ఫోన్ ముందు భాగాన్ని వెలుతురు వైపు పెట్టి "కొలువు" (లేదా లైవ్) నొక్కండి.',
  ]),
  '/tools/sound': _H('Sound level', 'శబ్ద స్థాయి', [
    'Tap Measure; allow the microphone the first time.',
    'For an approximate dB, calibrate once next to a real sound meter.',
  ], [
    '"కొలువు" నొక్కండి; మొదటిసారి మైక్ అనుమతి ఇవ్వండి.',
    'అంచనా dB కోసం నిజమైన సౌండ్ మీటర్ పక్కన ఒకసారి సరిచేయండి.',
  ]),
  '/tools/vehicle-report': _H('Vehicle report', 'వాహన రిపోర్ట్', [
    'Take one photo of each side: front, rear, left, right.',
    'Tap Inspect, read the report, then share the PDF.',
    'It is not a roadworthiness certificate.',
  ], [
    'ఒక్కో వైపు ఒక ఫోటో: ముందు, వెనుక, ఎడమ, కుడి.',
    '"పరిశీలించు" నొక్కి రిపోర్ట్ చదవండి, తర్వాత PDF షేర్ చేయండి.',
    'ఇది రోడ్ యోగ్యత సర్టిఫికెట్ కాదు.',
  ]),
  '/tools/inspect': _H('AI photo inspection', 'AI ఫోటో పరిశీలన', [
    'Choose what you are checking, add photos, choose Quick / Deep / Expert.',
    'The report separates what was seen, what is likely and what a photo cannot tell.',
  ], [
    'ఏం చెక్ చేస్తున్నారో ఎంచుకోండి, ఫోటోలు చేర్చండి, Quick / Deep / Expert ఎంచుకోండి.',
    'కనిపించింది, అవకాశం ఉన్నది, ఫోటోతో చెప్పలేనిది రిపోర్ట్ వేరుగా చెబుతుంది.',
  ]),
  '/tools/calc/:id': _H('Calculator', 'లెక్కల టూల్', [
    'Fill in the sizes; the estimate appears as you type.',
    'Read the assumptions under the result.',
  ], [
    'కొలతలు నింపండి; టైప్ చేస్తుండగానే అంచనా వస్తుంది.',
    'ఫలితం కింద ఉన్న అంచనాల ఆధారాలు చదవండి.',
  ]),
  '/me/finance': _H('Personal Finance', 'Personal Finance (నా డబ్బు)', [
    'Personal Tax Assistant: income tax (new vs old regime) and GST estimates from the published rules.',
    'Smart Tricks and scam checklists help with money decisions; your shop advances, payment methods and AI Credits are here too.',
    'Estimates only: confirm with a chartered accountant or the official portal before filing.',
  ], [
    'Personal Tax Assistant: ప్రకటించిన రూల్స్ ప్రకారం ఇన్‌కమ్ ట్యాక్స్ (కొత్త vs పాత విధానం), GST అంచనాలు.',
    'Smart Tricks, మోసాల చెక్‌లిస్టులు డబ్బు నిర్ణయాలకు సహాయం; మీ షాప్ అడ్వాన్సులు, పేమెంట్ పద్ధతులు, AI Credits కూడా ఇక్కడే.',
    'అంచనాలు మాత్రమే: ఫైల్ చేసే ముందు CA తో లేదా గవర్నమెంట్ పోర్టల్‌లో సరిచూసుకోండి.',
  ]),
  '/intel/tax': _H('Income tax estimate', 'ఆదాయపు పన్ను అంచనా', [
    'Enter your income and deductions; compare new vs old regime.',
    'Confirm with a chartered accountant before filing.',
  ], [
    'మీ ఆదాయం, మినహాయింపులు నింపండి; కొత్త vs పాత విధానం పోల్చండి.',
    'ఫైల్ చేసే ముందు CA తో సరిచూసుకోండి.',
  ]),
  '/intel/gst': _H('GST tool', 'జీఎస్టీ టూల్', [
    'Check if you need GST registration, composition limits, or GST on an amount.',
  ], [
    'GST రిజిస్ట్రేషన్ కావాలా, కంపోజిషన్ పరిమితులు, ఒక మొత్తంపై GST చూడండి.',
  ]),
  '/intel/fraud': _H('Scam checklists', 'మోసాల చెక్‌లిస్టులు', [
    'Pick the kind of scam to see the warning signs and where to report.',
  ], [
    'మోసం రకం ఎంచుకుంటే హెచ్చరిక గుర్తులు, ఎక్కడ ఫిర్యాదు చేయాలో చూపిస్తుంది.',
  ]),
  '/intel/fraud/:id': _H('Scam checklist', 'మోసాల చెక్‌లిస్ట్', [
    'Go through the signs; if money was lost, report on 1930 / cybercrime.gov.in at once.',
  ], [
    'గుర్తులు చూడండి; డబ్బు పోతే వెంటనే 1930 / cybercrime.gov.in లో ఫిర్యాదు చేయండి.',
  ]),
  '/intel/tricks': _H('Smart Tricks', 'స్మార్ట్ ట్రిక్స్', [
    'Pick a calculator (buy vs rent, repair vs replace, bulk, unit price) and fill it in.',
  ], [
    'ఒక లెక్క ఎంచుకోండి (కొనడం vs అద్దె, రిపేర్ vs కొత్తది, బల్క్, యూనిట్ ధర) నింపండి.',
  ]),
  '/devices': _H('My devices', 'నా పరికరాలు', [
    'Bluetooth devices you added are listed here; tap one to see live readings.',
  ], [
    'మీరు చేర్చిన బ్లూటూత్ పరికరాలు ఇక్కడ ఉంటాయి; ఒకటి నొక్కితే లైవ్ రీడింగ్ చూపిస్తుంది.',
  ]),
  '/devices/add': _H('Add a device', 'పరికరం చేర్చు', [
    'Turn the device on, tap Scan, then pick it from the list.',
    'Only standard Bluetooth devices show readings.',
  ], [
    'పరికరం ఆన్ చేసి "స్కాన్" నొక్కండి, లిస్ట్‌లో నుండి ఎంచుకోండి.',
    'స్టాండర్డ్ బ్లూటూత్ పరికరాలు మాత్రమే రీడింగ్ చూపిస్తాయి.',
  ]),
  '/devices/compatibility': _H('Which devices work', 'ఏ పరికరాలు పనిచేస్తాయి', [
    'See which kinds of devices ASKODOX can read and which it cannot.',
  ], [
    'ASKODOX ఏ రకం పరికరాలను చదవగలదో, ఏవి చదవలేదో చూడండి.',
  ]),
  '/devices/live': _H('Live reading', 'లైవ్ రీడింగ్', [
    'Keep the device close; readings update as it sends them.',
  ], [
    'పరికరాన్ని దగ్గరగా ఉంచండి; అది పంపినప్పుడల్లా రీడింగ్ మారుతుంది.',
  ]),
  '/ptt': _H('Push-to-talk', 'వాకీ-టాకీ', [
    'Create a channel or join one with its code.',
    'Both phones need internet.',
  ], [
    'ఛానల్ తయారు చేయండి లేదా కోడ్‌తో చేరండి.',
    'రెండు ఫోన్లకూ ఇంటర్నెట్ కావాలి.',
  ]),
  '/ptt/:id': _H('Talk', 'మాట్లాడండి', [
    'Hold the big button while you talk; release to let others reply.',
  ], [
    'మాట్లాడేటప్పుడు పెద్ద బటన్ నొక్కి పట్టుకోండి; వదిలితే ఇతరులు మాట్లాడవచ్చు.',
  ]),
  // ------------------------------------------------------------------- POS
  '/pos': _H('Shop billing', 'షాప్ బిల్లింగ్', [
    'Which shop? Tap your shop to open it. The big button adds a shop (name, GST type, State).',
  ], [
    'ఏ షాపు? మీ షాపు నొక్కి తెరవండి. పెద్ద బటన్ కొత్త షాపు చేరుస్తుంది (పేరు, GST రకం, రాష్ట్రం).',
  ]),
  '/pos/:id': _H('Shop dashboard', 'షాప్ డ్యాష్‌బోర్డ్', [
    'Counter bill to sell; Stock & barcodes to add what you sell.',
    'Customer list for dues; Close the day at night.',
  ], [
    'అమ్మడానికి "కౌంటర్ బిల్లు"; అమ్మేవి చేర్చడానికి "స్టాక్ & బార్‌కోడ్".',
    'బాకీలకు "కస్టమర్ల లిస్ట్"; రాత్రి "రోజు ముగింపు".',
  ]),
  '/pos/:id/sale': _H('Counter bill', 'కౌంటర్ బిల్లు', [
    'Tap an item: each tap adds one. Or tap the count on the number pad first, then the item. Hold an item for its exact weight.',
    '"Show" opens the camera: show the goods and the counts fill in. Then tap Cash, UPI or Due: the bill is made.',
    'Parcel, then Cash: it goes to the kitchen with a token. Delivery, then how it is paid: that is all. ASKODOX asks your delivery people, and the card shows who is going and when it is delivered. Say the place on the mic, or the customer marks it on the link. Table: one tap on the table.',
  ], [
    'ఐటమ్ నొక్కండి: ఒక్కో నొక్కుకి ఒకటి. లేదా కింద నంబర్ నొక్కి, తర్వాత ఐటమ్ నొక్కండి. సరైన తూకానికి ఐటమ్ నొక్కి పట్టుకోండి.',
    '"చూపించు" కెమెరా తెరుస్తుంది: సరుకు చూపిస్తే లెక్క నిండుతుంది. తర్వాత క్యాష్, UPI లేదా బాకీ నొక్కితే బిల్లు అయిపోతుంది.',
    'పార్సిల్ నొక్కి క్యాష్ నొక్కితే టోకెన్‌తో వంటకి వెళ్తుంది. డెలివరీ నొక్కి, డబ్బు ఎలాగో నొక్కితే చాలు. మీ డెలివరీ వాళ్ళని ASKODOX అడుగుతుంది; ఎవరు తీసుకెళ్తున్నారో, ఎప్పుడు అయిందో కార్డ్‌లో కనబడుతుంది. చోటు మైక్‌లో చెప్పండి, లేదా కస్టమరే లింక్‌లో పెడతారు. టేబుల్‌కి ఆ టేబుల్ నొక్కితే చాలు.',
  ]),
  '/pos/:id/items': _H('Stock & barcodes', 'స్టాక్ & బార్‌కోడ్', [
    'The number on top is how many items you have. Search the list and tap an item to open it: its stock, units, prices, offer and photo are there. The big button adds an item.',
    'Ready list, combo offers, where the whole shop sells (POS / Online / Both) and Expiry & stock value are in the menu ⋮.',
  ], [
    'పైన నంబర్ మీ సరుకుల సంఖ్య. లిస్ట్‌లో వెతికి, సరుకు నొక్కితే తెరుచుకుంటుంది: దాని స్టాక్, యూనిట్లు, ధరలు, ఆఫర్, ఫోటో అక్కడే. పెద్ద బటన్ సరుకు చేరుస్తుంది.',
    'రెడీ లిస్ట్, కాంబో ఆఫర్లు, షాప్ మొత్తం ఎక్కడ అమ్మాలి (POS / ఆన్‌లైన్ / రెండూ), ఎక్స్‌పైరీ & స్టాక్ విలువ ⋮ మెనూలో.',
  ]),
  '/pos/:id/ready': _H('Fill my shop', 'షాప్ అంతా నింపు', [
    'ASKODOX has filled the items of your kind of shop: name, unit, rate and details. You type nothing.',
    'The rates are an estimate. Tap an item to change its rate or what buyers read about it, or "I do not sell this" to leave it out.',
    'The big button puts all of it into your shop at once. Your own items and rates stay as they are; only what is empty is filled.',
  ], [
    'మీ రకం షాపుకి కావలసిన ఐటమ్స్ ASKODOX నింపింది: పేరు, కొలత, రేటు, వివరాలు. మీరు ఏమీ టైప్ చేయక్కర్లేదు.',
    'రేట్లు అంచనా మాత్రమే. రేటు, వివరణ మార్చాలంటే ఆ ఐటమ్ నొక్కండి. అమ్మనిది అయితే "నేను ఇది అమ్మను" నొక్కండి.',
    'పెద్ద బటన్ నొక్కితే అన్నీ ఒకేసారి షాపులోకి వెళ్తాయి. మీరు పెట్టిన ఐటమ్స్, రేట్లు అలాగే ఉంటాయి; ఖాళీగా ఉన్నవే నింపుతుంది.',
  ]),
  '/pos/:id/catalogue': _H('Ready list', 'రెడీ లిస్ట్', [
    '1 Pick a group of items. 2 Tap the items you sell (a tick stays when you go back for another group).',
    '3 Type YOUR price for each (size, and GST % if registered) and tap Add — items already in your shop are skipped.',
    'Kind of business (which ready list you get) is in ⋮. We never add brands or prices.',
  ], [
    '1 సరుకుల రకం ఎంచుకోండి. 2 మీరు అమ్మేవి నొక్కండి (వేరే రకం కోసం వెనక్కి వెళ్ళినా టిక్ ఉంటుంది).',
    '3 ప్రతి దానికీ మీ ధర రాయండి (సైజు, GST ఉంటే GST %), "చేర్చు" నొక్కండి — షాప్‌లో ఇప్పటికే ఉన్నవి వదిలేస్తాం.',
    'వ్యాపార రకం (ఏ రెడీ లిస్ట్ రావాలి) ⋮ లో ఉంది. బ్రాండ్‌లు, ధరలు మేము పెట్టము.',
  ]),
  '/pos/:id/listing-fill': _H('Item from photos', 'ఫోటోల నుంచి ఐటమ్', [
    'Choose photos of the pack (front, back, label); the camera is in the three-dots menu.',
    'The card says what was filled and what is missing. Yes saves the item, Change lets you try other photos, No leaves.',
  ], [
    'ప్యాక్ ముందు, వెనక, లేబుల్ ఫోటోలు ఎంచుకోండి; కెమెరా ⋮ లో ఉంది.',
    'ఏమి నింపామో, ఏమి లేదో కార్డ్ చెప్తుంది. అవును = సేవ్, సరిచెయ్యి = వేరే ఫోటోలు, కాదు = వదిలేయి.',
  ]),
  '/pos/:id/item/:pid': _H('Item details', 'సరుకు వివరాలు', [
    'The number on top = required details still missing. Tap a detail (size, colour, brand …) to pick or type it; the sheet says what to write. What the item name already says is filled for you — check those, then tap Save.',
    'The rows under "This item": Stock (purchase in, wastage out with the reason, or the counted stock), Units (1 box = 12 pieces), Online price, Offer, Where it is sold, and Photo + rates by quantity.',
    'A price or offer customers see changes only after your yes: Yes = change it, Change = keep changing, No = the old one stays. "Fill from my words" is in ⋮.',
  ], [
    'పైన నంబర్ = ఇంకా కావాల్సిన తప్పనిసరి వివరాలు. వివరం (సైజు, రంగు, బ్రాండ్ …) నొక్కి ఎంచుకోండి / రాయండి; ఏం రాయాలో అక్కడే చెబుతుంది. సరుకు పేరులో ఉన్నవి ఆటోగా నిండుతాయి — సరిచూసి "సేవ్" నొక్కండి.',
    '"ఈ సరుకు" కింద వరుసలు: స్టాక్ (కొనుగోలు +, పాడైనది − కారణంతో, లేదా లెక్కపెట్టిన స్టాక్), యూనిట్లు (1 బాక్స్ = 12 పీస్), ఆన్‌లైన్ ధర, ఆఫర్, ఎక్కడ అమ్మాలి, ఫోటో + పరిమాణం బట్టి ధర.',
    'కస్టమర్లు చూసే ధర / ఆఫర్ మీ "అవును" తర్వాతే మారుతుంది: అవును = మార్చు, సరిచెయ్యి = ఇంకా మారుస్తా, కాదు = పాతదే. "నా మాటలతో నింపు" ⋮ లో ఉంది.',
  ]),
  '/pos/:id/customers': _H('Customer list', 'కస్టమర్ల లిస్ట్', [
    'The number on top is what customers owe you. Tap a customer for bills and payments.',
    'The big button adds a customer in 3 steps: name, phone, done. Search a name above the list.',
    'A business customer? Tap "Business customer" in step 2: GSTIN (or the state), address and a credit limit.',
  ], [
    'పైన సంఖ్య కస్టమర్ల నుంచి మీకు రావాల్సింది. కస్టమర్ నొక్కితే బిల్లులు, చెల్లింపులు.',
    'పెద్ద బటన్ 3 స్టెప్స్‌లో కస్టమర్‌ని చేరుస్తుంది: పేరు, ఫోన్, అయింది. లిస్ట్ పైన పేరు వెతకవచ్చు.',
    'బిజినెస్ కస్టమరా? స్టెప్ 2 లో "బిజినెస్ కస్టమర్" నొక్కండి: GSTIN (లేదా రాష్ట్రం), అడ్రస్, బాకీ పరిమితి.',
  ]),
  '/pos/:id/bargains': _H('Bargain requests', 'బేరాలు', [
    'Buyers ask a better price on an item. Say your rule once ("up to 5% off", "8% above 10 kg", "no bargaining") and ASKODOX answers by itself: yes, or the best price your rule allows.',
    'No rule fits? Tap Yes, No, or My price. An agreed price is used once on that buyer\'s next order here (24 hours) and comes off the bill.',
  ], [
    'కస్టమర్లు ఐటమ్‌పై తక్కువ ధర అడుగుతారు. మీ నియమం ఒక్కసారి చెప్పండి ("5% వరకు తగ్గించు", "10 kg పైన 8%", "బేరం లేదు") — ASKODOX తనే అవును అంటుంది, లేదా మీ నియమం ఇచ్చే మంచి ధర చెబుతుంది.',
    'నియమం సరిపోకపోతే అవును / కాదు / నా ధర నొక్కండి. ఒప్పుకున్న ధర ఆ కస్టమర్ తర్వాతి ఆర్డర్‌లో ఒక్కసారి (24 గంటలు) వస్తుంది, బిల్లులో తగ్గుతుంది.',
  ]),
  '/pos/:id/returns': _H('Returns', 'రిటర్న్స్', [
    'Customers can ask for returns from the bills you sent them, at any hour. Say your rules once ("returns within 7 days", "no returns on vegetables") and ASKODOX answers by itself.',
    'No rule fits? Tap Yes or No. "Send pickup" asks one of your own delivery people who is free.',
    'When it is back, tap Received and how you gave the money back: the credit note is made and the stock comes back.',
  ], [
    'మీరు పంపిన బిల్లుల నుంచి కస్టమర్లు ఏ సమయంలో అయినా రిటర్న్ అడుగుతారు. మీ నియమాలు ఒక్కసారి చెప్పండి ("7 రోజుల్లో రిటర్న్", "కూరగాయలు రిటర్న్ లేదు") — ASKODOX తనే జవాబిస్తుంది.',
    'నియమం సరిపోకపోతే అవును / కాదు నొక్కండి. "పికప్ పంపు" మీ ఖాళీగా ఉన్న డెలివరీ వ్యక్తిని అడుగుతుంది.',
    'వస్తువు చేరాక "అందింది" నొక్కి డబ్బు ఎలా ఇచ్చారో చెప్పండి: క్రెడిట్ నోట్ తయారై, స్టాక్ తిరిగి వస్తుంది.',
  ]),
  '/pos/:id/dues': _H('Baaki reminders', 'బాకీ గుర్తులు', [
    'The number on top is the baaki to collect. Tap "Remind next" -- WhatsApp opens with the message and pay link ready.',
    'Tap a name for a new pay date. Customers on ASKODOX are reminded in the app by themselves.',
    'Where it is offered, the owner can turn on "Automatic WhatsApp" in the ⋮ menu: the others then get the reminder automatically, once a day.',
  ], [
    'పైన నంబర్ రావాల్సిన బాకీ. "తర్వాతి వారికి గుర్తు చేయి" నొక్కండి — మెసేజ్, పే లింక్‌తో WhatsApp తెరుచుకుంటుంది.',
    'పేరు నొక్కి కొత్త తేదీ పెట్టండి. ASKODOX ఉన్న కస్టమర్లకు యాప్‌లో గుర్తు దానంతట అదే వెళ్తుంది.',
    'ఇది ఉన్నచోట ఓనర్ ⋮ మెనూలో "ఆటోమేటిక్ WhatsApp" ఆన్ చేయొచ్చు: మిగతావారికి రోజుకి ఒకసారి గుర్తు దానంతట అదే వెళ్తుంది.',
  ]),
  '/pos/:id/customers/:cid': _H('Customer account', 'కస్టమర్ ఖాతా', [
    'The number on top is the baaki to collect. Money came? Tap "Money received": 1 how much, 2 how paid, 3 done.',
    'Shop advance: every change waits for the customer\'s approval in their app. Other months, customer history and sharing the statement: ⋮.',
  ], [
    'పైన నంబర్ రావాల్సిన బాకీ. డబ్బు వచ్చిందా? "డబ్బు వచ్చింది" నొక్కండి: 1 ఎంత, 2 ఎలా, 3 అయింది.',
    'షాప్ అడ్వాన్స్: ప్రతి మార్పుకీ కస్టమర్ తమ యాప్‌లో ఆమోదించాలి. ఇతర నెలలు, కస్టమర్ చరిత్ర, స్టేట్‌మెంట్ షేర్: ⋮.',
  ]),
  '/crm': _H('Business CRM', 'Business CRM', [
    'Opens the CRM of your shop (with more than one shop, tap the shop).',
    'No shop yet? The big button adds it: the CRM works on your shop customers, bills and staff.',
  ], [
    'మీ షాప్ CRM తెరుస్తుంది (ఒకటి కంటే ఎక్కువ షాపులు ఉంటే షాప్ నొక్కండి).',
    'షాప్ ఇంకా లేదా? పెద్ద బటన్ చేరుస్తుంది: CRM మీ షాప్ కస్టమర్లు, బిల్లులు, స్టాఫ్ మీదే పని చేస్తుంది.',
  ]),
  '/pos/:id/agents': _H('My team', 'నా టీమ్', [
    'Only the agents your role allows: owner, sales, support, finance, inventory, HR, tax.',
    'Answers come from your shop records. Money, stock, complaint closing and staff changes are only proposed; an owner / manager approves them here.',
  ], [
    'మీ పనికి అనుమతి ఉన్న ఏజెంట్లు మాత్రమే: ఓనర్, సేల్స్, సపోర్ట్, ఫైనాన్స్, స్టాక్, HR, ట్యాక్స్.',
    'జవాబులు షాప్ రికార్డుల నుంచే. డబ్బు, స్టాక్, కంప్లైంట్ మూసేయడం, స్టాఫ్ మార్పులు సూచన మాత్రమే; ఓనర్ / మేనేజర్ ఇక్కడ ఓకే చేయాలి.',
  ]),
  '/pos/:id/agents/inbox': _H('Waiting for your OK', 'మీ OK కోసం', [
    'Jobs an agent asked to do. Nothing changes until you tap Yes.',
    'Yes runs it under your name; No stops it. Who may say yes is set in Team settings.',
  ], [
    'ఏజెంట్ చేయమని అడిగిన పనులు. మీరు సరే నొక్కేవరకు ఏమీ మారదు.',
    'సరే అంటే మీ పేరు మీద జరుగుతుంది; వద్దు అంటే ఆగుతుంది. ఎవరు OK చెప్పొచ్చో టీమ్ సెట్టింగ్స్‌లో ఉంటుంది.',
  ]),
  '/pos/:id/agents/log': _H('History', 'చరిత్ర', [
    'What the agents did and who said yes. You can only read it here.',
    'Use the three buttons on top to see all, only the ones that asked for an OK, or the stopped ones.',
  ], [
    'ఏజెంట్లు ఏం చేశాయి, ఎవరు OK చెప్పారు. ఇక్కడ చూడటమే, మార్చలేరు.',
    'పైన మూడు బటన్లతో అన్నీ, OK అడిగినవి, ఆగినవి చూడొచ్చు.',
  ]),
  '/pos/:id/agents/settings': _H('Team settings', 'టీమ్ సెట్టింగ్స్', [
    'The owner switches agents on or off and chooses who may say yes: owner only, or owner and manager.',
    'Everyone else can read it. Agents never move money, message customers or delete anything.',
  ], [
    'యజమాని ఏజెంట్లను ఆన్ / ఆఫ్ చేస్తారు, ఎవరు OK చెప్పొచ్చో ఎంచుకుంటారు: యజమాని మాత్రమే, లేదా యజమాని + మేనేజర్.',
    'మిగతావారు చదవొచ్చు. ఏజెంట్లు డబ్బు కదపవు, కస్టమర్‌కి మెసేజ్ పంపవు, ఏదీ డిలీట్ చేయవు.',
  ]),
  '/pos/:id/agents/:agent': _H('Agent', 'Agent', [
    'Ask a question or read today\'s summary; "Facts used" shows exactly what the AI read.',
    'Tap a suggestion to do it; sensitive ones go for approval first.',
  ], [
    'ప్రశ్న అడగండి లేదా ఈరోజు ముఖ్య విషయాలు చదవండి; "వాడిన వివరాలు" లో AI ఏం చదివిందో కనిపిస్తుంది.',
    'సలహా నొక్కితే చేస్తుంది; జాగ్రత్తగా చేయాల్సిన వాటికి ముందు ఒప్పుకోలు కావాలి.',
  ]),
  '/me/agent': _H('My helper', 'నా సహాయకుడు', [
    'Ask in your words or with the mic: what you owe, shop advances waiting for you, your saved ways to be paid.',
    'It answers from your own records only and never pays, approves or messages anyone. Shop advances are in ⋮.',
  ], [
    'మీ మాటల్లో లేదా మైక్‌తో అడగండి: ఎవరికి ఎంత బాకీ, మీ కోసం ఆగిన షాప్ అడ్వాన్సులు, మీ పేమెంట్ పద్ధతులు.',
    'మీ రికార్డుల నుండే చెబుతుంది; మీ తరఫున డబ్బు కట్టదు, ఒప్పుకోదు, ఎవరికీ పంపదు. షాప్ అడ్వాన్సులు ⋮ లో.',
  ]),
  '/pos/:id/deliveries': _H('Send delivery', 'డెలివరీ పంపు', [
    'Say it in one line: "Uyyuru to Param, one cake, collect 250" — the job card fills itself (≈ km / minutes too).',
    'Choose who goes: green = free (shown first), orange = on a job, red = busy / off. Ask everyone who is free, or one person.',
    'Answers come back: now / 10 / 20 / 30 min / can\'t. Tap "Give" — or switch on "first to say \'now\' gets it".',
    'Every job has the shop order number (#12): cash, your UPI QR, the day report and complaints all use it.',
  ], [
    'ఒక్క లైన్‌లో చెప్పండి: "ఉయ్యూరు నుంచి పారంకి కేక్ డెలివరీ, 250 రూపాయలు" — జాబ్ కార్డ్ దానంతట అదే నిండుతుంది (≈ km / నిమిషాలు కూడా).',
    'ఎవరు వెళ్ళాలో ఎంచుకోండి: ఆకుపచ్చ = ఖాళీ (ముందు), ఆరెంజ్ = పనిలో, ఎరుపు = బిజీ / ఆఫ్. ఖాళీగా ఉన్న అందరినీ లేదా ఒక్కరిని అడగండి.',
    'జవాబులు వస్తాయి: వెంటనే / 10 / 20 / 30 ని. / కుదరదు. "ఇవ్వు" నొక్కండి — లేదా "వెంటనే అన్న మొదటివాళ్ళకి" స్విచ్ ఆన్ చేయండి.',
    'ప్రతి పనికీ షాప్ ఆర్డర్ నంబర్ (#12): క్యాష్, మీ UPI QR, రోజు రిపోర్ట్, ఫిర్యాదులు అన్నీ దానితోనే.',
  ]),
    '/me/deliveries': _H('My delivery work', 'నా డెలివరీ పని', [
    'Top: your colour. Tap free / on a job / off. Not changed for 3 hours = grey; after 11 PM = red.',
    'The list: the job you are on first, then the shops asking you. Tap one to answer "I\'ll come now", 10 / 20 / 30 min, or that you can\'t come.',
    'On a job: Directions opens Google Maps; UPI / QR shows the SHOP OWNER\'s QR with the amount. Tap how it was paid when done.',
    'The big button opens the first job.',
  ], [
    'పైన మీ రంగు. ఖాళీ / పనిలో / ఆఫ్ నొక్కండి. 3 గంటలు మార్చకపోతే బూడిద; రాత్రి 11 తర్వాత ఎరుపు.',
    'లిస్ట్: మీరు ఉన్న పని ముందు, తర్వాత అడుగుతున్న షాపులు. ఒకటి నొక్కి "వెంటనే వస్తా", 10 / 20 / 30 ని. లేదా "కుదరదు" చెప్పండి.',
    'పనిలో: "దారి చూపించు" Google Maps తెరుస్తుంది; UPI / QR = షాప్ ఓనర్ QR. అయ్యాక డబ్బు ఎలా వచ్చిందో నొక్కండి.',
    'పెద్ద బటన్ మొదటి పనిని తెరుస్తుంది.',
  ]),
  '/pos/:id/team': _H('Workers & team', 'పని వాళ్ళు & టీమ్', [
    'The number on top is the people in your team. Tap a person: call, tick what you checked, see their documents with the 6-digit code they give you (view only), give a monthly posting, or remove them (yes / change / no).',
    'Orders: tap one to give it to a team member, or to write what you paid them (a record only, yes / change / no).',
    'The big button finds new workers in 3 steps: pick a card, say yes, and they get your request. Registration (GSTIN / Udyam, address, money, prices) is in ⋮.',
  ], [
    'పైన సంఖ్య మీ టీమ్‌లో ఉన్నవాళ్ళు. ఒకరిని నొక్కితే: కాల్, మీరు చెక్ చేసినవి టిక్, వాళ్ళు చెప్పే 6 అంకెల కోడ్‌తో పత్రాలు (చూడటానికి మాత్రమే), నెలవారీ పోస్టింగ్, లేదా తీసేయడం (అవును / సరిచెయ్యి / కాదు).',
    'ఆర్డర్లు: ఒకటి నొక్కి టీమ్‌లో ఒకరికి ఇవ్వండి, లేదా వాళ్ళకి ఇచ్చిన డబ్బు రాయండి (రికార్డ్ మాత్రమే, అవును / సరిచెయ్యి / కాదు).',
    'పెద్ద బటన్ 3 స్టెప్స్‌లో కొత్త పని వాళ్ళని వెతుకుతుంది: కార్డ్ ఎంచుకోండి, అవును అనండి, వాళ్ళకి అడుగు వెళ్తుంది. రిజిస్ట్రేషన్ (GSTIN / Udyam, అడ్రస్, డబ్బు, రేట్లు) ⋮ లో.',
  ]),
  '/brief': _H('Today', 'ఈ రోజు', [
    'At most three things that wait for you today: bills to pay, things on the home list, a usual order.',
    'Each row has ONE button; it opens the page where you do it. Nothing is sent or paid from here.',
  ], [
    'ఈ రోజు మీ కోసం ఆగిన పనులు, మూడు వరకే: కట్టాల్సిన బిల్లులు, ఇంటి లిస్ట్ వస్తువులు, అలవాటైన ఆర్డర్.',
    'ప్రతి వరుసలో ఒకే బటన్; నొక్కితే ఆ పని చేసే పేజీ తెరుచుకుంటుంది. ఇక్కడి నుంచి ఏదీ పంపదు, డబ్బు కట్టదు.',
  ]),
  '/pos/:id/today': _H('Today board', 'ఈ రోజు బోర్డు', [
    'Shop time: the sky follows your shop hours (from attendance settings); the ring shows how long until closing.',
    'Today\'s numbers fill themselves from bills and payments: sales, cash, UPI, low stock. Tap one to open its page.',
    'Month target mountain: say yes to the offered target (last month + 10%) or type your own; the climber moves with sales.',
    'Savings jar and attendance garden: say yes / change / no to today\'s amount; one flower a day for each person on time.',
  ], [
    'షాప్ సమయం: మీ షాప్ గంటల ప్రకారం ఆకాశం మారుతుంది (హాజరు సెట్టింగ్స్ నుండి); రింగ్ మూసేందుకు ఎంత టైమ్ ఉందో చూపిస్తుంది.',
    'ఈ రోజు లెక్కలు బిల్లులు, పేమెంట్ల నుండి తానే నిండుతాయి: అమ్మకాలు, క్యాష్, UPI, తక్కువ స్టాక్. ఒకటి నొక్కితే దాని పేజీ.',
    'నెల టార్గెట్ కొండ: చూపించిన టార్గెట్‌కి (పోయిన నెల + 10%) అవును అనండి లేదా మీదే రాయండి; అమ్మకాలతో మనిషి పైకి ఎక్కుతాడు.',
    'పొదుపు డబ్బా, హాజరు తోట: ఈ రోజు మొత్తానికి అవును / సరిచెయ్యి / కాదు చెప్పండి; టైమ్‌కి వచ్చిన రోజుకి ఒక పువ్వు.',
  ]),
  '/pos/:id/brief': _H('Today in the shop', 'షాప్‌లో ఈ రోజు', [
    "At most three things for today: dues to remind people about, items running low, regular customers not seen, yesterday's bills.",
    'Send / Approve / View opens the page where you check and do it yourself. ASKODOX only drafts.',
    'Below: what was done yesterday, as real counts. A count ASKODOX could not read is left out.',
  ], [
    'ఈ రోజు పనులు, మూడు వరకే: గుర్తు చేయాల్సిన బాకీలు, తక్కువైన ఐటమ్స్, రాని రెగ్యులర్ కస్టమర్లు, నిన్నటి బిల్లులు.',
    'పంపు / ఓకే / చూడు నొక్కితే ఆ పేజీ తెరుచుకుంటుంది; మీరే చూసి చేయాలి. ASKODOX డ్రాఫ్ట్ మాత్రమే చేస్తుంది.',
    'కింద: నిన్న జరిగినవి, నిజమైన లెక్కలు. చదవలేని లెక్క చూపించదు.',
  ]),
  '/biz/:id/school': _H('Classes & attendance', 'క్లాసులు & హాజరు', [
    'For a school, tuition, coaching or college. Top: only what needs you today (a class not marked, a child away for days, someone not on the parent\'s list, a sick child to ask after).',
    'Open a class, tap "Mark today" and tap only the children who did not come. Tap a child for the gate (who takes the child) or the health room.',
    'Messages to parents are drafts that open in YOUR WhatsApp; they go only when you send them.',
  ], [
    'స్కూల్, ట్యూషన్, కోచింగ్, కాలేజ్ కోసం. పైన: ఈరోజు మీరు చూడాల్సినవి మాత్రమే (హాజరు వేయని క్లాస్, రోజులుగా రాని పిల్లలు, జాబితాలో లేనివారు, ఎలా ఉన్నారో అడగాల్సిన పిల్లలు).',
    'క్లాస్ తెరిచి "హాజరు వేయి" నొక్కి, రానివారిని మాత్రమే నొక్కండి. పిల్లల పేరు నొక్కితే గేట్ (ఎవరు తీసుకెళ్తున్నారు) లేదా హెల్త్ రూమ్.',
    'తల్లిదండ్రులకు మెసేజ్‌లు డ్రాఫ్ట్‌లు; మీ WhatsApp లో తెరుచుకుంటాయి, మీరు పంపితేనే వెళ్తాయి.',
  ]),
  '/biz/:id/members': _H('Members & attendance', 'సభ్యులు & హాజరు', [
    'For a gym, a class, a pool, a library: members who pay for a term. Top: members, ending this month, fee to come.',
    'New member: name, phone, term, fee. ASKODOX works out the end day. Tap a member when the fee comes: the end day moves on.',
    'Remind opens the ready message in YOUR WhatsApp; it goes only when you send it.',
  ], [
    'జిమ్, క్లాస్, స్విమ్మింగ్ పూల్, లైబ్రరీ లాంటి వాటికి: టర్మ్ ఫీజు కట్టే సభ్యులు. పైన: సభ్యులు, ఈ నెల ముగిసేవి, ఫీజు రావాల్సినవి.',
    'కొత్త మెంబర్: పేరు, ఫోన్, టర్మ్, ఫీజు. ముగింపు తేదీ ASKODOX లెక్కిస్తుంది. ఫీజు వచ్చాక సభ్యుడిని నొక్కండి: తేదీ ముందుకు జరుగుతుంది.',
    'రిమైండర్ నొక్కితే సిద్ధంగా ఉన్న మెసేజ్ మీ WhatsApp లో తెరుచుకుంటుంది; మీరు పంపితేనే వెళ్తుంది.',
  ]),
  '/biz/:id/members/attendance': _H('Today\'s attendance', 'ఈ రోజు హాజరు', [
    'Tap a name when the member comes. Or show today\'s 4-digit code: the member types it in "My memberships".',
    'Below: members away for a week, with a ready message you send yourself.',
  ], [
    'సభ్యులు రాగానే పేరు నొక్కండి. లేదా ఈ రోజు 4 అంకెల కోడ్ చూపించండి: సభ్యులు "నా సభ్యత్వాలు" లో టైప్ చేస్తారు.',
    'కింద: వారం రోజులుగా దూరంగా ఉన్నవారు, సిద్ధంగా ఉన్న మెసేజ్‌తో; మీరే పంపాలి.',
  ]),
  '/biz/:id/members/report': _H('Members: this month', 'సభ్యులు: ఈ నెల', [
    'New, renewed and left this month, and the fee collected week by week, from what you recorded.',
    'Those who left: a ready "come back" message you send yourself.',
  ], [
    'ఈ నెల కొత్తగా చేరినవారు, రెన్యూ చేసినవారు, వదిలినవారు, వారం వారీగా వసూలైన ఫీజు; మీరు నమోదు చేసిన దాని నుంచే.',
    'వదిలినవారికి: సిద్ధంగా ఉన్న "తిరిగి రండి" మెసేజ్; మీరే పంపాలి.',
  ]),
  '/me/kitchen': _H('Kitchen stock', 'వంటగది స్టాక్', [
    'Add what is in your kitchen with how much there is. Everything here is your own entry.',
    'Use + and - when you use or buy something. "Finished" puts it on the buy list. You can set your own low level too.',
    'The buy list can be shared with the family. Note the grocery spend to see the month\'s total. The list stays on this phone.',
  ], [
    'వంటగదిలో ఉన్న సరుకులను ఎంత ఉందో రాసి చేర్చండి. ఇక్కడ ఉన్నవన్నీ మీ స్వంత ఎంట్రీలే.',
    'వాడినప్పుడు, కొన్నప్పుడు + - నొక్కండి. "అయిపోయింది" నొక్కితే కొనుగోలు లిస్ట్‌కి వెళ్తుంది. మీ స్వంత తక్కువ స్థాయి కూడా పెట్టవచ్చు.',
    'కొనుగోలు లిస్ట్‌ని కుటుంబానికి పంపవచ్చు. కిరాణా ఖర్చు రాస్తే ఈ నెల మొత్తం కనిపిస్తుంది. లిస్ట్ ఈ ఫోన్‌లోనే ఉంటుంది.',
  ]),
  '/face-talk': _H('Face to face', 'ఫేస్ టు ఫేస్', [
    'Pick the other person\'s language, both agree, then put the phone between you.',
    'Each person taps their own mic and speaks; ASKODOX writes it and says it again in the other language.',
    'Tap End: the whole talk goes to the chat, which gives a short summary and asks before saving.',
  ], [
    'ఎదుటివారి భాష ఎంచుకోండి, ఇద్దరూ ఒప్పుకోండి, ఫోన్ ఇద్దరి మధ్య పెట్టండి.',
    'ఒక్కొక్కరు తమ మైక్ నొక్కి మాట్లాడండి; ASKODOX రాసి, ఎదుటివారి భాషలో మళ్ళీ చెబుతుంది.',
    'ముగించు నొక్కితే మాటలన్నీ చాట్‌కి వెళ్తాయి; ముఖ్యమైనవి చిన్నగా చెప్పి సేవ్ చేయనా అని అడుగుతుంది.',
  ]),
  '/ask-links': _H('AI links', 'AI లింక్స్', [
    'A link instead of a call: write what to ask and the facts the AI may tell, then send it on WhatsApp.',
    'They open it in any browser (no app) and tap a reply, type or speak; the AI answers only from your facts.',
    'Anything else comes here with a notification: open the link and answer; your answer shows on their page.',
  ], [
    'కాల్ బదులు లింక్: ఏం అడగాలో, AI చెప్పగల వివరాలు రాసి WhatsApp లో పంపండి.',
    'వాళ్ళు ఏ బ్రౌజర్‌లో అయినా తెరిచి ఒక్కసారి నొక్కొచ్చు, రాయొచ్చు లేదా మాట్లాడొచ్చు; AI మీ వివరాలతోనే జవాబిస్తుంది.',
    'మిగతావి నోటిఫికేషన్‌తో ఇక్కడికి వస్తాయి: లింక్ తెరిచి జవాబు రాయండి; వాళ్ళ పేజీలో కనిపిస్తుంది.',
  ]),
  '/learn/money': _H('Money study', 'డబ్బు చదువు', [
    'Ask any money question in the box or by mic: the AI answers it fully in the chat.',
    'Or tap a group (insurance, loans, cards...) and a topic to read it with pictures and the rules.',
    'Loan topics have Compare: put the offers and see the total cost and the real rate of each.',
  ], [
    'డబ్బు గురించి ఏ ప్రశ్న అయినా బాక్స్‌లో రాయండి లేదా మైక్‌లో చెప్పండి: AI చాట్‌లో పూర్తిగా చెబుతుంది.',
    'లేదా ఒక గ్రూప్ (ఇన్సూరెన్స్, లోన్లు, కార్డులు...) నొక్కి, ఒక టాపిక్ బొమ్మలు, నియమాలతో చదవండి.',
    'లోన్ టాపిక్స్‌లో "పోల్చండి" ఉంది: ఆఫర్లు పెడితే ప్రతిదాని మొత్తం ఖర్చు, నిజమైన రేటు కనిపిస్తాయి.',
  ]),
  '/learn/agents': _H('Agents study', 'ఏజెంట్ల చదువు', [
    'For policy, loan, real estate and mutual fund agents: what you need, what to ask, documents, steps, care.',
    'Ask any work doubt in the box or by mic: the AI answers it fully in the chat.',
    'The loan agent topic shows every loan processing step and a comparison of offers for the customer.',
  ], [
    'పాలసీ, లోన్, రియల్ ఎస్టేట్, మ్యూచువల్ ఫండ్ ఏజెంట్ల కోసం: కావాల్సినవి, అడగాల్సినవి, పత్రాలు, దశలు, జాగ్రత్తలు.',
    'పనిలో ఏ సందేహం అయినా బాక్స్‌లో లేదా మైక్‌లో అడగండి: AI చాట్‌లో పూర్తిగా చెబుతుంది.',
    'లోన్ ఏజెంట్ టాపిక్‌లో లోన్ ప్రాసెసింగ్ ప్రతి దశ, కస్టమర్ కోసం ఆఫర్ల పోలిక ఉన్నాయి.',
  ]),
  '/rights': _H('Rights help', 'హక్కుల సహాయం', [
    'Say or type what is happening with the police or an officer, or tap a case.',
    'Swipe the four tabs: your rights, what the officer may do, what you must do, what never to do.',
    'Each point names the law and section. Tap Listen to hear it. Call 112 in an emergency, 15100 for free legal aid.',
  ], [
    'పోలీస్ / అధికారితో ఏం జరుగుతోందో చెప్పండి లేదా రాయండి, లేదా ఒక సందర్భం నొక్కండి.',
    'నాలుగు ట్యాబ్‌లు జరపండి: మీ హక్కులు, అధికారి చేయగలిగేది, మీరు చేయాల్సింది, చేయకూడనివి.',
    'ప్రతి పాయింట్‌కి చట్టం, సెక్షన్ ఉంటుంది. వినండి నొక్కితే చదువుతుంది. అత్యవసరం 112, ఉచిత లాయర్ 15100.',
  ]),
  '/me/tell-business': _H('Tell about my business', 'నా బిజినెస్ చెప్పండి', [
    'Answer the three questions by voice or typing: what you sell, where stock comes from, what troubles you most.',
    'Under "What we understood" you see only what you said. Tap ✕ on a chip that is wrong.',
    'Then ask how to solve your problem in the chat. Your answers stay on this phone.',
  ], [
    'మూడు ప్రశ్నలకు వాయిస్‌తో లేదా టైప్ చేసి చెప్పండి: ఏం అమ్ముతారు, సరుకు ఎక్కడి నుంచి, మిమ్మల్ని బాగా ఇబ్బంది పెట్టేది ఏంటి.',
    '"మేం అర్థం చేసుకున్నవి"లో మీరు చెప్పినవే కనిపిస్తాయి. తప్పు చిప్‌పై ✕ నొక్కండి.',
    'తర్వాత మీ సమస్యకు పరిష్కారం చాట్‌లో అడగండి. మీ సమాధానాలు ఈ ఫోన్‌లోనే ఉంటాయి.',
  ]),
  '/me/solutions': _H('Problem → solution', 'సమస్య → పరిష్కారం', [
    'Each card names a common business trouble and the steps ASKODOX gives for it.',
    'Tap a step to open the page that does it. Use your own numbers there.',
    'Cards that fit what you told about your business come first.',
  ], [
    'ప్రతి కార్డ్ ఒక సాధారణ బిజినెస్ సమస్యను, దానికి ASKODOX ఇచ్చే స్టెప్స్‌ను చూపిస్తుంది.',
    'స్టెప్ నొక్కితే ఆ పని చేసే పేజీ తెరుచుకుంటుంది. అక్కడ మీ సొంత లెక్కలే వేయండి.',
    'మీ బిజినెస్ గురించి చెప్పినదానికి సరిపోయే కార్డులు ముందుగా వస్తాయి.',
  ]),
  '/me/home': _H('My home', 'నా ఇల్లు', [
    '"Photograph a bill" reads a bill or warranty paper; you check it before it is kept on this phone.',
    'The tiles open your kitchen stock, your bills & warranty, and the groceries you noted this month.',
    '"To remember this week" lists warranties that are ending and kitchen items that are low.',
  ], [
    '"బిల్ ఫోటో తీయండి" బిల్ / వారంటీ కాగితాన్ని చదువుతుంది; ఈ ఫోన్‌లో ఉంచే ముందు మీరు సరిచూస్తారు.',
    'టైల్స్ మీ వంటగది స్టాక్, బిల్స్ & వారంటీ, ఈ నెల నోట్ చేసిన కిరాణా ఖర్చు తెరుస్తాయి.',
    '"ఈ వారం గుర్తు చేయాల్సినవి" ముగుస్తున్న వారంటీలు, తక్కువగా ఉన్న వంటగది వస్తువులు చూపిస్తుంది.',
  ]),
  '/me/vault': _H('Bills & warranty', 'బిల్స్ & వారంటీ', [
    'Take a photo of a bill or a warranty card. AI reads the item, shop, dates and serial number; check them and save.',
    'The list shows which warranty is ending. Search by item or shop. Tap a paper to see its photo and details.',
    '"Share for service" sends the item, purchase date and serial number. Papers and photos stay on this phone, in your account.',
  ], [
    'బిల్ లేదా వారంటీ కార్డ్ ఫోటో తీయండి. వస్తువు, షాప్, తేదీలు, సీరియల్ నంబర్ AI చదువుతుంది; సరిచూసి సేవ్ చేయండి.',
    'ఏ వారంటీ ముగుస్తోందో లిస్ట్ చూపిస్తుంది. వస్తువు లేదా షాప్ పేరుతో వెతకండి. నొక్కితే ఫోటో, వివరాలు కనిపిస్తాయి.',
    '"సర్వీస్ కోసం షేర్" వస్తువు, కొన్న తేదీ, సీరియల్ నంబర్ పంపుతుంది. బిల్స్, ఫోటోలు ఈ ఫోన్‌లో మీ ఖాతాలోనే ఉంటాయి.',
  ]),
  '/me/cash-count': _H('Cash count', 'క్యాష్ లెక్క', [
    'Three ways: a VIDEO of you counting notes by hand (up to 2 minutes) gives an approximate total with a range; LIVE: hold one note at a time in the box and it says each value; PHOTO: fan the notes like playing cards so every corner number shows.',
    'More money? Add another video / photo: it is added to the total. Fix any count with - / +, or "Add by hand". Unread notes from a video can be added with one tap.',
    '"WhatsApp" shares the slip; "Save" keeps it on this phone. The photo / video is never kept; a phone cannot confirm a fake note.',
  ], [
    'మూడు రకాలు: చేతితో లెక్కపెడుతూ తీసిన వీడియో (2 నిమిషాల వరకు) — సుమారు మొత్తం, రేంజ్‌తో; Live — ఒక్కొక్క నోటు డబ్బాలో చూపిస్తే విలువ చెప్పి కలుపుతుంది; ఫోటో — నోట్లు పేక ముక్కల్లా విప్పి, మూల అంకెలు కనిపించేలా తీయండి.',
    'ఇంకా డబ్బు ఉందా? మరో వీడియో / ఫోటో కలపండి. ఏ లెక్క అయినా - / + తో లేదా "చేత్తో కలపండి" తో సరిచేయండి. వీడియోలో చదవని నోట్లను ఒక్క టచ్‌తో కలపొచ్చు.',
    '"వాట్సాప్" స్లిప్ పంపుతుంది; "సేవ్" ఈ ఫోన్‌లో ఉంచుతుంది. ఫోటో / వీడియో ఎక్కడా సేవ్ అవ్వదు; ఫోన్ నకిలీ నోటును నిర్ధారించలేదు.',
  ]),
  '/me/product-check': _H('Product check', 'వస్తువు చెక్', [
    'Take the back label (small print), and the front and barcode if you can. ASKODOX reads the maker, batch, dates and MRP, looks at the seal and print, and works out the expiry from the printed date.',
    'It never says genuine or fake: only looks right / doubt / not clear, with how to verify with the brand.',
  ], [
    'వెనుక లేబుల్ (చిన్న అక్షరాలు) ఫోటో తీయండి; వీలైతే ముందు వైపు, బార్‌కోడ్ కూడా. తయారీదారు, బ్యాచ్, తేదీలు, MRP చదివి, సీల్, ప్రింట్ చూసి, ప్రింట్ అయిన తేదీ నుంచి గడువు లెక్కిస్తుంది.',
    'అసలు / నకిలీ అని ఎప్పుడూ చెప్పదు: సరిగ్గా ఉంది / అనుమానం / స్పష్టంగా లేదు మాత్రమే, బ్రాండ్‌తో ఎలా చెక్ చేయాలో చెబుతుంది.',
  ]),
  '/me/note-check': _H('Note check', 'నోటు చెక్', [
    'Take 3 photos of ONE note: flat, tilted, and held against a light. A 4th under a UV torch is optional.',
    'Tap "Check". You see which RBI marks were seen: thread, colour change, watermark, see-through numeral.',
    'A ✗ means do not accept the note and get it checked at a bank. A phone never confirms a note is real.',
  ], [
    'ఒక్క నోటు 3 ఫోటోలు తీయండి: చదునుగా, వంచి, లైట్ ముందు పట్టుకుని. కావాలంటే UV టార్చ్‌లో 4వ ఫోటో కూడా తీయండి.',
    '"చెక్ చేయి" నొక్కండి. దారం, రంగు మార్పు, వాటర్‌మార్క్, లోపలి అంకె — ఏ RBI గుర్తులు కనిపించాయో చూపిస్తుంది.',
    '✗ వస్తే ఆ నోటు తీసుకోకండి, బ్యాంక్‌లో చెక్ చేయించండి. ఫోన్ అసలు నోటు అని ఎప్పుడూ నిర్ధారించదు.',
  ]),
  '/me/follow-ups': _H('My follow-ups', 'నా ఫాలో-అప్', [
    'Every shop / doctor plan in one list: what to do today and at what time.',
    'Tap "Done" (or type the number asked). Tap "Can\'t" and pick why -- you get help that fits, and you choose how often you are reminded.',
  ], [
    'ప్రతి షాప్ / డాక్టర్ ప్లాన్ ఒకే లిస్ట్‌లో: ఈ రోజు ఏం చేయాలి, ఏ టైమ్‌కి.',
    '"చేశా" నొక్కండి (లేదా అడిగిన నంబర్ టైప్ చేయండి). "చేయలేను" నొక్కి కారణం ఎంచుకోండి — సరిపడే సహాయం వస్తుంది; ఎన్ని సార్లు గుర్తు చేయాలో మీరే ఎంచుకోండి.',
  ]),
  '/biz/:id/op': _H('OP & doctors', 'OP & డాక్టర్లు', [
    'Today\'s queue per doctor. Danger words (chest pain, cannot breathe ...) come first in red.',
    'Tap "Call in" when the patient goes in; tap the row to write the prescription. Add your doctors once.',
  ], [
    'ప్రతి డాక్టర్ దగ్గర ఈ రోజు క్యూ. ప్రమాద మాటలు (ఛాతి నొప్పి, ఊపిరి ఆడట్లేదు ...) ఎరుపులో ముందు వస్తాయి.',
    'పేషెంట్ లోపలికి వెళ్ళినప్పుడు "లోపలికి" నొక్కండి; ప్రిస్క్రిప్షన్ రాయడానికి వరుస నొక్కండి. మీ డాక్టర్లను ఒక్కసారి చేర్చండి.',
  ]),
  '/biz/:id/op/kiosk': _H('Entrance tab', 'ఎంట్రన్స్ టాబ్', [
    'Keep this on a tab at the entrance. The patient types (or a staff member types) what happened.',
    'It shows this hospital\'s right doctor and the wait; "Token" gives the number. Danger words show "go to Emergency".',
  ], [
    'దీన్ని ఎంట్రన్స్ దగ్గర టాబ్‌లో పెట్టండి. పేషెంట్ (లేదా స్టాఫ్) ఏమైందో టైప్ చేస్తారు.',
    'ఈ హాస్పిటల్‌లో సరైన డాక్టర్, వెయిటింగ్ టైమ్ చూపిస్తుంది; "టోకెన్" నొక్కితే నంబర్. ప్రమాద మాటలకు "Emergency కి వెళ్ళండి" వస్తుంది.',
  ]),
  '/biz/:id/op/token/:token': _H('Patient & prescription', 'పేషెంట్ & ప్రిస్క్రిప్షన్', [
    'Left: the history in 30 seconds and allergies. Right: write each medicine with the times you want.',
    '"Sign and send" puts the schedule on the patient\'s phone and shows the pharmacy stock. Body View shows where it hurts (a drawing, not an X-ray).',
  ], [
    'ఎడమ: 30 సెకన్లలో హిస్టరీ, అలర్జీలు. కుడి: ప్రతి మందు, మీరు చెప్పే టైమ్‌తో రాయండి.',
    '"సంతకం చేసి పంపు" నొక్కితే షెడ్యూల్ పేషెంట్ ఫోన్‌కి వెళ్తుంది, షాప్ స్టాక్ కనిపిస్తుంది. Body View నొప్పి చోటు చూపిస్తుంది (బొమ్మ మాత్రమే, X-ray కాదు).',
  ]),
  '/biz/:id/pharmacy': _H('Pharmacy prescriptions', 'మెడికల్ షాప్ ప్రిస్క్రిప్షన్లు', [
    'Today\'s prescriptions with the stock your own item book shows for each medicine.',
    'Out of stock: give another company\'s medicine only after the doctor says OK.',
  ], [
    'ఈ రోజు ప్రిస్క్రిప్షన్లు, ప్రతి మందుకి మీ ఐటమ్ బుక్‌లో ఉన్న స్టాక్‌తో.',
    'స్టాక్ లేకపోతే: వేరే కంపెనీ మందు డాక్టర్ OK చెప్పాకే ఇవ్వండి.',
  ]),
  '/hospital/:id': _H('OP token', 'OP టోకెన్', [
    'Say what happened in your own words; you see the right doctor at this hospital and the waiting time.',
    'Type your name and tap "Token". Not a diagnosis -- for danger signs go to Emergency / call 108.',
  ], [
    'ఏమైందో మీ మాటల్లో చెప్పండి; ఈ హాస్పిటల్‌లో సరైన డాక్టర్, వెయిటింగ్ టైమ్ కనిపిస్తాయి.',
    'పేరు రాసి "టోకెన్" నొక్కండి. ఇది రోగ నిర్ధారణ కాదు — ప్రమాద లక్షణాలు ఉంటే Emergency / 108.',
  ]),
  '/me/health-history': _H('My treatment history', 'నా ట్రీట్మెంట్ హిస్టరీ', [
    'Every hospital visit on ASKODOX: date, doctor, what you said, the medicines written.',
    '"See the medicine schedule" opens today\'s reminders.',
  ], [
    'ASKODOX లో ప్రతి హాస్పిటల్ విజిట్: తేదీ, డాక్టర్, మీరు చెప్పింది, రాసిన మందులు.',
    '"మందుల షెడ్యూల్ చూడు" నొక్కితే ఈ రోజు రిమైండర్లు తెరుచుకుంటాయి.',
  ]),
  '/biz/:id/follow-ups': _H('Follow-up plans', 'ఫాలో-అప్ ప్లాన్‌లు', [
    'After a sale or a treatment, ASKODOX keeps checking on the customer for you.',
    '"New plan" = pick a ready plan, fill in the [ ] parts as the doctor / label says, and send. The board shows who is following it, who missed and why.',
  ], [
    'అమ్మిన తర్వాత / ట్రీట్మెంట్ తర్వాత మీ బదులు ASKODOX కస్టమర్‌ని అడుగుతూ ఉంటుంది.',
    '"కొత్త ప్లాన్" = రెడీ ప్లాన్ ఎంచుకోండి, [ ] ఉన్న చోట డాక్టర్ / లేబుల్ రాసినట్టే నింపండి, పంపండి. ఎవరు ఫాలో అవుతున్నారు, ఎవరు జారిపోయారు, ఎందుకు — బోర్డ్‌లో కనిపిస్తుంది.',
  ]),
  '/me/memberships': _H('My memberships', 'నా సభ్యత్వాలు', [
    'Places where you are a member: valid until which day, and how many days are left.',
    'When you go there, type the 4-digit code shown at the counter and tap "I came".',
  ], [
    'మీరు సభ్యులుగా ఉన్న చోట్లు: ఏ తేదీ వరకు, ఎన్ని రోజులు మిగిలాయి.',
    'అక్కడికి వెళ్ళినప్పుడు కౌంటర్ దగ్గర ఉన్న 4 అంకెల కోడ్ టైప్ చేసి "నేను వచ్చాను" నొక్కండి.',
  ]),
  '/me/family-list': _H('Family shopping list', 'ఇంటి షాపింగ్ లిస్ట్', [
    'One list for the whole home. The big number = things still needed.',
    'Tap the mic and say "sugar, milk, soap" or tap Add. Tap a thing when it is bought; ⋮ on a row = edit, not now, delete.',
    'Add family by their mobile number; they see the same list and get a notification when something is added. ⋮ on top shows where to find the things nearby.',
  ], [
    'ఇంటి మొత్తానికి ఒకే లిస్ట్. పెద్ద సంఖ్య = ఇంకా కావాల్సినవి.',
    'మైక్ నొక్కి "చక్కెర, పాలు, సబ్బు" అని చెప్పండి లేదా చేర్చు నొక్కండి. కొన్నాక ఆ వస్తువుని నొక్కండి; వరుసలో ⋮ = మార్చు, ఇప్పుడు వద్దు, తీసేయి.',
    'ఇంట్లో వాళ్ళని మొబైల్ నంబర్‌తో చేర్చండి; వాళ్ళకీ అదే లిస్ట్ కనిపిస్తుంది, ఏదైనా చేర్చితే నోటిఫికేషన్ వస్తుంది. పైన ⋮ దగ్గర్లో ఎక్కడ దొరుకుతాయో చూపిస్తుంది.',
  ]),
  '/guide-session': _H('Getting to know you', 'మీ గురించి తెలుసుకోవడం', [
    'Pick how much time you have; any amount is fine and the rest waits for later.',
    'Answer by typing or the mic. "I did not understand" or "Why do you ask?" explains again in other words. Skip anything you do not want to tell.',
    'Details are kept only if you allow it, and are never given away or sold; ⋮ > "Delete what I told" removes them all.',
  ], [
    'మీ దగ్గర ఎంత టైం ఉందో ఎంచుకోండి; ఎంతైనా సరే, మిగతాది తర్వాత కొనసాగుతుంది.',
    'టైప్ చేసి లేదా మైక్‌తో చెప్పండి. "అర్థం కాలేదు" లేదా "ఎందుకు అడుగుతున్నారు?" నొక్కితే వేరే మాటల్లో మళ్ళీ చెప్తాను. చెప్పడం ఇష్టం లేనిది వదిలేయండి.',
    'మీరు అనుమతిస్తేనే వివరాలు ఉంటాయి, ఎవరికీ ఇవ్వము, అమ్మము. ⋮ > "నేను చెప్పినవి తొలగించు" తో అన్నీ పోతాయి.',
  ]),
  '/test-guide': _H('Voice test guide', 'వాయిస్ టెస్ట్ గైడ్', [
    'Pick the batch, write your name, check the phone model and pick the internet, then Start. A card floats over every screen.',
    'The card reads each step aloud and rings the button to press. Done = next step; Not like this = say what went wrong; Pass / Fail at the end of each test.',
    'Staff add tester numbers at the bottom (only the last 4 digits are shown). Results and the phone\'s own Test Mode record go to the team.',
  ], [
    'బ్యాచ్ ఎంచుకుని, మీ పేరు రాసి, ఫోన్ మోడల్ చూసి, ఇంటర్నెట్ ఎంచుకుని "మొదలు పెట్టు" నొక్కండి. ప్రతి పేజీ మీద ఒక కార్డ్ కనపడుతుంది.',
    'కార్డ్ ప్రతి స్టెప్ చదివి చెబుతుంది, నొక్కాల్సిన బటన్ చుట్టూ నారింజ గీత వస్తుంది. "అయింది" = తర్వాతి స్టెప్; "ఇలా కాదు" = ఏం తప్పు జరిగిందో చెప్పండి; ప్రతి టెస్ట్ చివర పాస్ / ఫెయిల్.',
    'స్టాఫ్ కింద టెస్టర్ నంబర్లు చేర్చవచ్చు (చివరి 4 అంకెలే కనపడతాయి). ఫలితాలు, ఈ ఫోన్ టెస్ట్ మోడ్ రికార్డ్ టీమ్‌కి వెళ్తాయి.',
  ]),
  '/shopkeeper-talk': _H('Demo shop', 'డెమో షాప్', [
    'Talk by typing or the mic, as if you walked into any shop: clothes, food, repair, a doctor visit. That shop opens at once.',
    'Bargain, compare, change your mind. Ask for more things or another shop. For home delivery write the address and PIN code in the bill, or show the map.',
    'In a saree shop, "Turn my saree photo into a 360 view": one photo, then you hear the voice, write the price and it stands in this shop. A picture marked 360 turns when you tap it.',
    'The bill has the shop and its address, your name and phone, and what that trade needs: patient and doctor, or colour and size. After the yes a paper you need later is kept in My bills: show the phone, or send it on WhatsApp. Need it printed? Just say so.',
    '"Join with my business" on top: tell ASKODOX what you run; it writes everything down. Photo = show the doctors\' board or a rate list. At the end check the paper and say Yes; then you can go in as a customer yourself.',
    'Opened from "Really open a shop": it is not a demo. Tell it about your shop, its prices, GST or none, your UPI (show the QR with Photo). Your Yes creates the shop, still closed; make one test order yourself, accept it, say it is right, and it opens.',
    '"See the hospital" on top: follow one patient from home until they are well. You speak as each person in turn: patient, OP desk, doctor, lab, medical shop, management. The button above the box says who speaks next, or lets a day pass.',
    '"Ride, delivery, work" on top: a bike, auto, cab, parcel, food, groceries, an AC repair or any such work. You speak as each person in turn: customer, shop, the one who comes, the agency. Nobody really comes and no money goes. "Need somebody for real?" there: people of the test team are really asked; say yes to the amount first, show a place on the map if asked.',
    'It is a demo: Claude is the seller, nothing is ordered and nothing is paid. Insurance or a credit card: your details go to the advisor only when you tap Yes on the card. "New shop" starts again.',
  ], [
    'ఏ షాప్‌కైనా వెళ్ళినట్టు టైప్ చేసి లేదా మైక్‌తో మాట్లాడండి: బట్టలు, భోజనం, రిపేర్, డాక్టర్ అపాయింట్‌మెంట్. ఆ షాప్ వెంటనే తెరుచుకుంటుంది.',
    'బేరమాడండి, పోల్చండి, మనసు మార్చుకోండి. ఇంకా వస్తువులు, ఇంకో షాప్ అడగండి. ఇంటికి పంపాలంటే బిల్లులో అడ్రస్, పిన్ కోడ్ రాయండి, లేదా మ్యాప్ చూపించండి.',
    'చీరల షాప్‌లో "నా చీర ఫోటోని 360 వ్యూ చేయి": ఒక్క ఫోటో, వాయిస్ వినడం, ధర రాయడం, అంతే, ఈ షాప్‌లో ఉంటుంది. 360 అని ఉన్న ఫోటో నొక్కితే చుట్టూ తిరుగుతుంది.',
    'బిల్లులో షాప్ పేరు, అడ్రస్, మీ పేరు, ఫోన్, ఆ పనికి కావాల్సిన వివరాలు ఉంటాయి: పేషెంట్, డాక్టర్, లేదా రంగు, సైజ్. అవును తర్వాత, మళ్ళీ కావాల్సిన కాగితం నా బిల్లులులో ఉంటుంది: ఫోన్ చూపించండి, లేదా WhatsApp లో పంపండి. ప్రింట్ కావాలంటే చెప్పండి.',
    'పైన "బిజినెస్ చేర్చాలి" నొక్కితే: మీరు ఏం నడుపుతున్నారో చెప్పండి, ASKODOX తనే రాసుకుంటుంది. డాక్టర్ల బోర్డ్, రేట్ల లిస్ట్ ఉంటే "ఫోటో" నొక్కి చూపించండి. చివర కాగితం చూసి అవును అనండి; తర్వాత మీరే కస్టమర్‌గా లోపలికి వెళ్ళి చూడొచ్చు.',
    '"నిజంగా షాపు తెరవండి" నుంచి వస్తే ఇది డెమో కాదు. మీ షాపు, ధరలు, GST ఉందా లేదా, మీ UPI చెప్పండి (ఫోటోతో QR చూపించవచ్చు). మీ అవునుతో షాపు తయారవుతుంది, మూసి ఉంటుంది; మీరే ఒక పరీక్ష ఆర్డర్ చేసి, ఒప్పుకుని, బాగుంది అంటే తెరుచుకుంటుంది.',
    'పైన "హాస్పిటల్ చూడాలి" నొక్కితే: ఒక పేషెంట్ ఇంటి నుంచి తగ్గేదాకా. పేషెంట్, ఓపీ డెస్క్, డాక్టర్, ల్యాబ్, మందుల షాపు, మేనేజ్‌మెంట్: ఒక్కొక్కరుగా మీరే మాట్లాడండి. తర్వాత ఎవరు మాట్లాడాలో బాక్స్ పైన ఉన్న బటన్ చెప్తుంది; ఒక రోజు ముందుకు కూడా అదే తీసుకెళ్తుంది.',
    'పైన "రైడ్, డెలివరీ, పని" నొక్కితే: బైక్, ఆటో, క్యాబ్, పార్సిల్, ఫుడ్, సరుకులు, ఏసీ రిపేర్ లాంటి ఏ పనైనా. కస్టమర్, షాప్, వచ్చే మనిషి, ఏజెన్సీ: ఒక్కొక్కరుగా మీరే మాట్లాడండి. నిజంగా ఎవరూ రారు, డబ్బు పోదు. అక్కడే "నిజంగా ఎవరైనా రావాలా?" నొక్కితే టెస్టర్లలో నిజంగా ఒకరిని పిలుస్తుంది; ముందు ధరకి అవును చెప్పండి, అడిగితే చోటు మ్యాప్‌లో చూపించండి.',
    'ఇది డెమో: సెల్లర్ Claude, నిజమైన ఆర్డర్, డబ్బు లేవు. ఇన్సూరెన్స్, క్రెడిట్ కార్డ్ అయితే కార్డ్ మీద అవును నొక్కితేనే మీ వివరాలు సలహాదారుకి వెళ్తాయి. "కొత్త షాప్" నొక్కితే మళ్ళీ మొదలవుతుంది.',
  ]),
  '/me/advisor-desk': _H('My seller desk', 'నా సెల్లర్ డెస్క్', [
    'Only the invited seller of insurance / credit cards has this page. Write your name, the line on your certificate and what you offer, then tap Yes, I join.',
    'When a customer says yes in the talk, the lead comes here with a notification. Tap Call. After the call, tap how it ended: the number is then wiped.',
    'Put your certificates under My papers (PDF or photo). They are kept locked; customers never see them.',
  ], [
    'ఇన్సూరెన్స్, క్రెడిట్ కార్డ్ అమ్మే ఆహ్వానం ఉన్న సెల్లర్‌కి మాత్రమే ఈ పేజీ. మీ పేరు, సర్టిఫికెట్‌లోని మాట, మీరు ఇచ్చేవి రాసి "అవును, సెల్లర్‌గా చేరతాను" నొక్కండి.',
    'కస్టమర్ మాటల్లో అవును అనగానే లీడ్ ఇక్కడికి వస్తుంది, నోటిఫికేషన్ కూడా వస్తుంది. "ఫోన్ చేయి" నొక్కండి. తర్వాత ఏమైందో నొక్కితే ఆ నంబర్ చెరిగిపోతుంది.',
    '"నా కాగితాలు" లో సర్టిఫికెట్లు పెట్టండి (PDF లేదా ఫోటో). లాక్ చేసి దాచుతాం, కస్టమర్లకు కనపడవు.',
  ]),
  '/phone-health': _H('Phone health', 'ఫోన్ ఆరోగ్యం', [
    'ASKODOX checks only its own settings on this phone: notifications, battery limit, autostart, payment voice permission, voice.',
    'A red or orange line: tap "Open that page" and do what the bold line says for your phone. Come back and it turns green by itself.',
    'Still a problem? "Send a report" sends only the phone maker, app version and these lines, and only when you press Send.',
  ], [
    'ASKODOX ఈ ఫోన్‌లో తన సొంత సెట్టింగ్స్ మాత్రమే చూస్తుంది: నోటిఫికేషన్లు, బ్యాటరీ పరిమితి, ఆటోస్టార్ట్, పేమెంట్ వాయిస్ అనుమతి, వాయిస్.',
    'ఎరుపు లేదా నారింజ లైన్: "ఆ పేజీ తెరువు" నొక్కి, మీ ఫోన్‌కి ముదురు అక్షరాల్లో చెప్పింది చేయండి. వెనక్కి వస్తే అదే ఆకుపచ్చ అవుతుంది.',
    'ఇంకా సమస్య ఉందా? "report పంపు" నొక్కితే ఫోన్ కంపెనీ పేరు, యాప్ వెర్షన్, ఈ లైన్లు మాత్రమే వెళ్తాయి. మీరు "పంపు" నొక్కితేనే.',
  ]),
  '/me/buddy': _H('My talking friend', 'నా బొమ్మ', [
    'Pick a friend (chick, calf, Brownie the dog or baby elephant) and tap Yes. Tap the pencil to give it a name.',
    'Talk: tap the mic and say something; it answers you and does what you ask (a few answers a day). Feed: pick a food. Tickle: tap the friend. Your recording is not kept.',
    'Video: tap Yes, say a line, watch the 10 second video. It asks before putting it on your WhatsApp status; Kids mode never shares.',
    'Brownie: AI-made from a real dog\'s photo; feed her and watch her eat. Ask by voice: sing a song, give a speech, dance, shake hands. Say "I make the music, you dance" and clap: she dances while there is sound. Stroke her head: she loves it.',
    "Your own pet: on the page where you pick a friend tap My own pet's video, give photos, tap Yes, then tap what it should do. Where it is available, the video comes in a minute or two.",
  ], [
    'ఒక బొమ్మను ఎంచుకుని అవును నొక్కండి (కోడిపిల్ల, దూడ, కుక్క బ్రౌనీ, ఏనుగు పిల్ల). పెన్సిల్ నొక్కి పేరు పెట్టండి.',
    'మాట్లాడు: మైక్ నొక్కి ఏదైనా చెప్పండి; జవాబు ఇస్తుంది, అడిగింది చేస్తుంది (రోజుకి కొన్ని జవాబులు). తినిపించు: ఒక ఆహారం ఎంచుకోండి. గిలిగింత: బొమ్మను నొక్కండి. మీ రికార్డింగ్ దాచం.',
    'వీడియో: అవును నొక్కి ఒక మాట చెప్పండి, 10 సెకన్ల వీడియో చూడండి. WhatsApp స్టేటస్‌లో పెట్టేముందు అడుగుతుంది; పిల్లల మోడ్‌లో షేర్ ఉండదు.',
    'బ్రౌనీ: నిజమైన కుక్క ఫోటోతో AI చేసింది; తినిపిస్తే తింటుంది. మైక్ నొక్కి అడగండి: పాట పాడు, స్పీచ్ ఇవ్వు, డ్యాన్స్ చెయ్, షేక్ హ్యాండ్ ఇవ్వు. "నేను మ్యూజిక్ చేస్తా, నువ్వు డ్యాన్స్ వెయ్యి" అని చప్పట్లు కొట్టండి: శబ్దం ఉన్నంతసేపు ఆడుతుంది. తల నిమిరితే సంతోషిస్తుంది.',
    'మీ సొంత పెట్: బొమ్మను ఎంచుకునే పేజీలో నా సొంత పెట్ వీడియో నొక్కి, ఫోటోలు ఇచ్చి, అవును నొక్కి, ఏం చేయాలో నొక్కండి. తెరిచి ఉన్న వాళ్ళకి ఒకటి రెండు నిమిషాల్లో వీడియో వస్తుంది.',
  ]),
  '/me/setup': _H('Settings', 'సెట్టింగ్స్', [
    'Things you set once: your details, your shop, payment sound, notifications, language, light or dark. Tap a line to open it.',
    'Daily work is not here: tap the work button in the chat box, or just say it in the chat.',
  ], [
    'ఒక్కసారి పెట్టి వదిలేసేవి: మీ వివరాలు, మీ షాప్, పేమెంట్ సౌండ్, నోటిఫికేషన్లు, భాష, వైట్ లేదా డార్క్. వరుస నొక్కితే తెరుచుకుంటుంది.',
    'రోజూ చేసే పనులు ఇక్కడ ఉండవు: చాట్ బాక్స్‌లోని పని బటన్ నొక్కండి, లేదా చాట్‌లో చెప్పండి.',
  ]),
  '/me/setup/help': _H('Help', 'సహాయం', [
    'Something went wrong? Tap Tell a problem: the chat answers at once.',
    'No sound or no notification: tap Phone health, it checks this phone and says what to switch on.',
  ], [
    'ఏదైనా ఇబ్బందా? సమస్య చెప్పండి నొక్కండి: చాట్ వెంటనే జవాబిస్తుంది.',
    'సౌండ్ లేదా నోటిఫికేషన్ రావట్లేదా? ఫోన్ ఆరోగ్యం నొక్కండి: ఏది ఆన్ చేయాలో చెబుతుంది.',
  ]),
  '/me/setup/shop': _H('My shop setup', 'నా షాప్ సెటప్', [
    'Things a shop sets once: details, printer, attendance, reports. Tap a line to open it.',
  ], [
    'షాప్‌కి ఒక్కసారి పెట్టేవి: వివరాలు, ప్రింటర్, హాజరు, రిపోర్ట్స్. వరుస నొక్కితే తెరుచుకుంటుంది.',
  ]),
  '/message': _H('Notification', 'నోటిఫికేషన్', [
    'The words of the notification you tapped. Press Back to return.',
  ], [
    'మీరు నొక్కిన నోటిఫికేషన్‌లోని మాటలు. వెనక్కి వెళ్ళడానికి Back నొక్కండి.',
  ]),
  '/me/account': _H('Account & privacy', 'ఖాతా & ప్రైవసీ', [
    'Your data: see, download or delete it, what ASKODOX remembers about you, and whether every answer is spoken.',
    'Tap a line to open it. Nothing is deleted before you say yes.',
  ], [
    'మీ డేటా: చూడటం, డౌన్‌లోడ్ లేదా తొలగించడం, ASKODOX మీ గురించి గుర్తుపెట్టుకున్నవి, ప్రతి జవాబు వాయిస్‌లో చెప్పాలా.',
    'వరుస నొక్కితే తెరుచుకుంటుంది. మీరు అవును అనకుండా ఏదీ తొలగించదు.',
  ]),
  '/me/saved': _H('Saved', 'దాచినవి', [
    'Things you saved from answers. Tap one to open it, tap the bin to remove it.',
  ], [
    'జవాబుల నుంచి మీరు దాచుకున్నవి. నొక్కితే తెరుచుకుంటుంది, డబ్బా గుర్తు నొక్కితే పోతుంది.',
  ]),
  '/me/history': _H('History', 'చరిత్ర', [
    'Your chats, bills, payments and orders, day by day. Tap Chats, Bills, Payments or Orders to see only those.',
    'Tap a line to open it. The search button finds a name, a bill number or an amount; "Show older" brings earlier days.',
  ], [
    'మీ చాట్లు, బిల్లులు, పేమెంట్లు, ఆర్డర్లు రోజు వారీగా. ఒక్క రకమే కావాలంటే పైన చాట్లు, బిల్లులు, పేమెంట్లు, ఆర్డర్లు నొక్కండి.',
    'వరుస నొక్కితే తెరుచుకుంటుంది. వెతకండి బటన్‌తో పేరు, బిల్లు నంబర్, మొత్తం వెతకవచ్చు; "ఇంకా పాతవి చూపించు" తో పాత రోజులు వస్తాయి.',
  ]),
  '/me/join-partner': _H('Become a driver / delivery partner', 'డ్రైవర్ / డెలివరీ పార్ట్‌నర్ అవ్వండి', [
    'Choose what you do: delivery, driver, or repairs and home jobs. Your name and town are filled in. Choose your vehicle and the work you take, agree to share location during trips only, then tap Send application.',
    'ASKODOX staff check your papers. The answer shows on this page.',
  ], [
    'డెలివరీ, డ్రైవర్, రిపేర్: ఏ పని చేస్తారో నొక్కండి. మీ పేరు, ఊరు ముందే నింపి ఉంటాయి. వాహనం, తీసుకునే పనులు ఎంచుకోండి, ట్రిప్ సమయంలో మాత్రమే లొకేషన్ షేర్ అవ్వడానికి ఒప్పుకోండి, దరఖాస్తు పంపు నొక్కండి.',
    'ASKODOX సిబ్బంది మీ పత్రాలు చూస్తారు. జవాబు ఈ పేజీలోనే కనిపిస్తుంది.',
  ]),
  '/me/guide-help': _H('Learn ASKODOX', 'నేర్చుకోండి', [
    'Practice mode teaches the bill with a pretend customer; nothing is saved. Ready questions are answered at once.',
    'The app tour shows the main places one by one. Voice off = answers are written, not spoken.',
    'The picture guide shows the phone settings the payment voice needs. On any page, type or say what you want on the bottom bar.',
  ], [
    'ప్రాక్టీస్ మోడ్ ఉత్తుత్తి కస్టమర్‌తో బిల్లు నేర్పిస్తుంది; ఏదీ సేవ్ కాదు. తయారుగా ఉన్న ప్రశ్నలకి జవాబు వెంటనే వస్తుంది.',
    'యాప్ టూర్ ముఖ్యమైన చోట్లు ఒక్కొక్కటి చూపిస్తుంది. వాయిస్ ఆఫ్ చేస్తే జవాబు రాసి చూపిస్తుంది, మాట్లాడదు.',
    'పేమెంట్ వాయిస్‌కి కావాల్సిన ఫోన్ సెట్టింగ్స్ బొమ్మలతో చూపిస్తుంది. ఏ పేజీలోనైనా కింద బార్‌లో రాయండి లేదా చెప్పండి.',
  ]),
  '/me/practice': _H('Practice', 'ప్రాక్టీస్', [
    'Learn to make a bill with a pretend customer: tap what they took, then how they paid. Nothing is saved.',
    'A wrong tap is fine: it tells you which button to tap and why. Three short lessons: cash, online and due.',
  ], [
    'ఉత్తుత్తి కస్టమర్‌తో బిల్లు చేయడం నేర్చుకోండి: ఏం ఇచ్చారో నొక్కండి, తర్వాత ఎలా కట్టారో నొక్కండి. ఏదీ సేవ్ కాదు.',
    'తప్పు నొక్కినా పర్వాలేదు: ఏది నొక్కాలో, ఎందుకో చెప్తుంది. మూడు చిన్న పాఠాలు: క్యాష్, ఆన్‌లైన్, బాకీ.',
  ]),
  '/me/theme': _themeHelp,
  '/me/theme/:set': _themeHelp,
  '/me/guide/phone-settings': _H('Phone settings in pictures', 'ఫోన్ సెట్టింగ్స్ బొమ్మలతో', [
    'Each picture looks like your phone\'s own settings page. Tap the ringed thing on your phone, then tap Next.',
    'Tap "I will open it" and ASKODOX opens the right settings page for you.',
    'Come back with the phone\'s Back button; ASKODOX checks it is on and offers a test voice.',
  ], [
    'ప్రతి బొమ్మ మీ ఫోన్ సెట్టింగ్స్ పేజీ లాగానే ఉంటుంది. బంగారు రంగు గుర్తు ఉన్నదాన్ని మీ ఫోన్‌లో నొక్కి, "తర్వాత" నొక్కండి.',
    '"నేనే తెరుస్తా" నొక్కితే ASKODOX సరైన సెట్టింగ్స్ పేజీ తానే తెరుస్తుంది.',
    'ఫోన్ Back బటన్‌తో తిరిగి రండి; ఆన్ అయిందో ASKODOX చూసి టెస్ట్ వాయిస్ అడుగుతుంది.',
  ]),
  '/me/guide/gmail-app': _H('Gmail notifications in pictures', 'Gmail నోటిఫికేషన్ బొమ్మలతో', [
    'Each picture looks like the Gmail app. Do the ringed tap in Gmail, then tap Next here.',
    'Set Notifications to "All", then in Manage labels tick both boxes for Updates and Primary, so every bank mail is notified; ASKODOX reads that notification and speaks the payment.',
    'Another Gmail: add it in the Gmail app. Its password goes to Google only, never to ASKODOX.',
  ], [
    'ప్రతి బొమ్మ Gmail యాప్ లాగానే ఉంటుంది. గుర్తు ఉన్నదాన్ని Gmail లో నొక్కి, ఇక్కడ "తర్వాత" నొక్కండి.',
    'Notifications "All" పెట్టి, Manage labels లో Updates, Primary రెండింటికీ టిక్‌లు పెడితే ప్రతి బ్యాంక్ మెయిల్‌కి నోటిఫికేషన్ వస్తుంది; ASKODOX దాన్ని చదివి పేమెంట్ చెప్తుంది.',
    'ఇంకో Gmail కావాలంటే Gmail యాప్‌లోనే కలపండి. దాని పాస్‌వర్డ్ Google కి మాత్రమే, ASKODOX కి కాదు.',
  ]),
  '/me/guide/gmail-forward': _H('Gmail forwarding in pictures', 'Gmail ఫార్వర్డింగ్ బొమ్మలతో', [
    'Each picture looks like Gmail in Chrome. Do the ringed tap in Gmail, then tap Next here.',
    'ASKODOX opens Gmail, copies your ASKODOX address and the bank filter words, and confirms Google\'s mail itself.',
    'Only bank mails go to ASKODOX, through the filter. Your other mails stay with you.',
  ], [
    'ప్రతి బొమ్మ Chrome లో Gmail లాగానే ఉంటుంది. గుర్తు ఉన్నదాన్ని Gmail లో నొక్కి, ఇక్కడ "తర్వాత" నొక్కండి.',
    'ASKODOX Gmail తెరుస్తుంది, మీ ASKODOX అడ్రస్, బ్యాంక్ ఫిల్టర్ పదాలు కాపీ చేస్తుంది, Google మెయిల్‌ను తానే ఓకే చేస్తుంది.',
    'ఫిల్టర్ ద్వారా బ్యాంక్ మెయిల్స్ మాత్రమే ASKODOX కి వెళ్తాయి. మిగతా మెయిల్స్ మీ దగ్గరే.',
  ]),
  '/me/camera-ai': _H('Camera AI', 'కెమెరా AI', [
    'Pick one job and tap Yes: count at the gate, ripe / raw count, while driving, baby / elder at home, birth watch or exercise. Everything runs on this phone; no photo, video or sound is sent.',
    'Answer the yes / no cards (what to count, which vehicle and limit, which sounds), point the phone and tap Start. Keep the page open; it slows down when the phone is hot or the battery is low.',
    'Alerts are spoken and, for home and farm, sent to your other phones and to phones you paired with the 6-digit code. They are only an aid, not a guarantee: the driver stays responsible, and in an emergency call 112.',
  ], [
    'ఒక పని ఎంచుకుని అవును నొక్కండి: గేటు దగ్గర లెక్క, పండినవి / పచ్చివి, బండి నడిపేటప్పుడు, ఇంట్లో పాప / పెద్దవాళ్ళు, పశువు ఈనే సమయం, వ్యాయామం. అంతా ఈ ఫోన్‌లోనే; ఫోటో, వీడియో, శబ్దం ఎక్కడికీ వెళ్ళవు.',
    'అవును / కాదు కార్డులకు జవాబు ఇవ్వండి (ఏమి లెక్కించాలి, ఏ బండి, హద్దు, ఏ శబ్దాలు), ఫోన్ పెట్టి మొదలుపెట్టు నొక్కండి. పేజీ తెరిచే ఉంచండి; ఫోన్ వేడైతే, బ్యాటరీ తక్కువైతే నెమ్మదిస్తుంది.',
    'అలర్ట్‌లు వాయిస్‌లో చెబుతుంది; ఇల్లు, పొలం అలర్ట్‌లు మీ వేరే ఫోన్లకి, 6 అంకెల కోడ్‌తో జత చేసిన ఫోన్లకి వెళ్తాయి. ఇది సహాయం మాత్రమే, గ్యారంటీ కాదు: బండి నడిపేవారే బాధ్యులు, అత్యవసరమైతే 112 కి కాల్ చేయండి.',
  ]),
  '/me/creator-camera': _H('Creator Camera', 'క్రియేటర్ కెమెరా', [
    'Stand the phone somewhere steady and step back. The voice says where to stand and if the light is low.',
    'Tap Record. If you leave the frame the recording pauses by itself and goes on when you are back; that part is not in the video.',
    'Zoom with two fingers or 1x / 2x; too much zoom is blurry, put the phone closer. Pause button or the earbuds key pauses / resumes. After Stop the video is saved in "My videos" inside ASKODOX (not the gallery); Post in ASKODOX or Share. "Noise filter" is on by itself.',
  ], [
    'ఫోన్‌ని ఒక చోట నిలబెట్టి వెనక్కి వెళ్ళండి. ఎక్కడ నిలబడాలో, వెలుతురు తక్కువ ఉంటే వాయిస్ చెప్తుంది.',
    'రికార్డ్ నొక్కండి. మీరు ఫ్రేమ్ బయటికి వెళ్తే రికార్డ్ ఆటోగా ఆగుతుంది, తిరిగి వస్తే మొదలవుతుంది; ఆ భాగం వీడియోలో ఉండదు.',
    'రెండు వేళ్ళతో లేదా 1x / 2x తో జూమ్; జూమ్ ఎక్కువైతే బ్లర్, ఫోన్ దగ్గరికి పెట్టండి. పాజ్ / ఇయర్‌బడ్స్ బటన్‌తో పాజ్ చేసి మళ్ళీ మొదలు. ముగించాక వీడియో ASKODOX లోపల "నా వీడియోలు" లో సేవ్ (గ్యాలరీలో కాదు); ASKODOX లో పోస్ట్ లేదా షేర్. "నాయిస్ ఫిల్టర్" ఆటోగా ఆన్.',
  ]),
  '/glasses': _H('Glasses Mode', 'గ్లాసెస్ మోడ్', [
    'Connect your Bluetooth glasses, earbuds or neckband first; check that music plays in them.',
    'Turn the switch on and press the play / pause button or touch area once: a tick shows here.',
    'In the chat: one press = ASKODOX listens, press again = answer now, press while it speaks = stop and listen.',
  ], [
    'ముందు Bluetooth గ్లాసెస్ / ఇయర్‌బడ్స్ / నెక్‌బ్యాండ్ కనెక్ట్ చేయండి; పాట శబ్దం వాటిలోనే రావాలి.',
    'స్విచ్ ఆన్ చేసి Play / Pause బటన్ లేదా టచ్ ఏరియా ఒకసారి నొక్కండి: ఇక్కడ ✓ వస్తుంది.',
    'చాట్‌లో: ఒక్కసారి నొక్కితే ASKODOX వింటుంది, మళ్ళీ నొక్కితే వెంటనే జవాబు, మాట్లాడుతుండగా నొక్కితే మాట ముగించి వింటుంది.',
  ]),
  '/services/shop': _H('Recharge requests', 'రీఛార్జ్ రిక్వెస్ట్‌లు', [
    'A new request rings here: tap Accept within 2 minutes (the full number shows only after Accept).',
    'Open your recharge app, copy the number and amount, recharge, then tap "Recharge done".',
    'Cannot do it? Tap "Cannot do it"; if the customer already paid, send the money back to the same UPI first.',
  ], [
    'కొత్త రిక్వెస్ట్ ఇక్కడ వస్తుంది: 2 నిమిషాల్లో Accept నొక్కండి (పూర్తి నంబర్ Accept తర్వాతే కనిపిస్తుంది).',
    'మీ రీఛార్జ్ యాప్ తెరిచి నంబర్, మొత్తం కాపీ చేసి రీఛార్జ్ చేయండి, తర్వాత "రీఛార్జ్ అయింది" నొక్కండి.',
    'చేయలేకపోతే "చేయలేను" నొక్కండి; కస్టమర్ పే చేసి ఉంటే ముందు అదే UPI కి డబ్బు వెనక్కి పంపండి.',
  ]),
  '/services/request/:id': _H('Recharge / bill request', 'రీఛార్జ్ / బిల్ రిక్వెస్ట్', [
    'This card shows where your request is: sent, accepted, paid, done.',
    'Pay only after the shop accepts: the money goes straight to the shop, not to ASKODOX.',
    'Recharge did not come? Tap "Recharge not received" and the shop must send the money back within 24 hours.',
  ], [
    'మీ రిక్వెస్ట్ ఎక్కడ ఉందో ఈ కార్డు చూపిస్తుంది: పంపాం, ఒప్పుకున్నారు, పే చేశారు, అయింది.',
    'షాప్ ఒప్పుకున్నాకే పే చేయండి: డబ్బు నేరుగా షాప్‌కి వెళ్తుంది, ASKODOX కి కాదు.',
    'రీఛార్జ్ రాలేదా? "రీఛార్జ్ రాలేదా?" నొక్కండి; షాప్ 24 గంటల్లో డబ్బు వెనక్కి పంపాలి.',
  ]),
  '/pos/:id/automations': _H('ASKODOX noticed', 'ASKODOX గమనించింది', [
    'Running low: items at their low mark, or that will run out within a week at your own sales speed, grouped by the supplier you last bought them from. The order covers about two weeks of sales. "Make an order draft" only makes a draft in Purchase orders; you check and send it.',
    'Selling fast / Not selling: how much sells a day, and items that did not sell at all for weeks. "Change the price" opens your items; nothing changes by itself.',
    'Regulars not seen: customers who used to come often. Change the message, then "Open in WhatsApp" and send it yourself.',
    'Every card has "Not now" and "Do not show again". ASKODOX never orders, pays or messages by itself.',
  ], [
    'స్టాక్ తక్కువ: తక్కువ హద్దుకి చేరిన ఐటమ్స్, లేదా మీ అమ్మకం వేగంతో వారంలో అయిపోయేవి, చివరిగా కొన్న సప్లయర్ వారీగా. ఆర్డర్ దాదాపు రెండు వారాల అమ్మకానికి సరిపోతుంది. "Order draft చేయి" నొక్కితే కొనుగోలు ఆర్డర్లలో డ్రాఫ్ట్ మాత్రమే తయారవుతుంది; మీరు చూసి పంపాలి.',
    'వేగంగా / నెమ్మదిగా అమ్ముడవుతున్నవి: రోజుకు ఎంత పోతోంది, వారాలుగా ఒక్కటీ అమ్ముడుపోనివి. "ధర మార్చు" మీ ఐటమ్స్ తెరుస్తుంది; తనంతట ఏదీ మారదు.',
    'రాని రెగ్యులర్ కస్టమర్లు: ముందు తరచూ వచ్చినవాళ్ళు. మెసేజ్ మార్చుకుని "WhatsApp లో తెరువు" నొక్కి మీరే పంపండి.',
    'ప్రతి కార్డ్‌కి "వద్దు", "ఇక చూపించకు" ఉంటాయి. ASKODOX తనంతట ఆర్డర్, పేమెంట్, మెసేజ్ ఏదీ చేయదు.',
  ]),
  '/pos/:id/prices': _H('Change prices at once', 'ధరలు ఒకేసారి మార్చు', [
    'Step 1: all items, some sections, or tick the items.',
    'Step 2: up or down by % or ₹, or one price for all; choose rounding.',
    'Step 3: see every old → new price, then tap ✓. Old bills keep their prices; quantity rates, pack prices and a separate online price are not changed.',
  ], [
    'స్టెప్ 1: అన్ని ఐటమ్స్, కొన్ని విభాగాలు, లేదా టిక్ చేసినవి.',
    'స్టెప్ 2: % లేదా ₹ పెంచు / తగ్గించు, లేదా అన్నిటికీ ఒకే ధర; రౌండ్ ఎంచుకోండి.',
    'స్టెప్ 3: ప్రతి పాత → కొత్త ధర చూసి ✓ నొక్కండి. పాత బిల్లులు మారవు; క్వాంటిటీ రేట్లు, ప్యాక్ ధరలు, వేరే ఆన్‌లైన్ ధర మారవు.',
  ]),
  '/me/branches': _H('All my branches', 'నా అన్ని శాఖలు', [
    'On top: today\'s sales of all your linked branches together.',
    'The list: each branch with its bills and sales. Tap one to take it out of the link (it asks you once to confirm).',
    'The big button links your own shops: tick two or more. Delivery people of linked branches work as one pool; each branch keeps its own bills and GST.',
  ], [
    'పైన: లింక్ చేసిన అన్ని శాఖల ఈ రోజు సేల్స్ కలిపి.',
    'లిస్ట్: ప్రతి శాఖ బిల్లులు, సేల్స్ తో. ఒకటి నొక్కితే లింక్ నుంచి తీసేయొచ్చు (ఒకసారి అడుగుతుంది).',
    'పెద్ద బటన్ మీ సొంత షాపులను లింక్ చేస్తుంది: రెండు లేదా ఎక్కువ టిక్ చేయండి. లింక్ అయిన శాఖల డెలివరీ వాళ్ళు అందరూ కలిసి; ప్రతి శాఖకి దాని బిల్లులు, GST విడివిడిగా.',
  ]),
  '/me/work': _H('I want work', 'నేను పని చేస్తా', [
    'No card yet: pick the work you do, give your name and town, and confirm you are 18+. Businesses see your card, never your number.',
    'The big number = things waiting for your answer: work offered, your jobs, invites. The big button opens the first one.',
    'Tap a row: Take / No, Job done, Money received, Join / No, documents code or Leave. Saying No while you are free costs you a point.',
    'Your card + independent badge (with "Change card": work, town, how far, day / night / Sundays, Udyam, UPI) and your documents are in ⋮.',
  ], [
    'కార్డ్ లేకపోతే: మీరు చేసే పని ఎంచుకోండి, తర్వాత పేరు, ఊరు, 18+. బిజినెస్‌లకి కార్డ్ మాత్రమే, నంబర్ కాదు.',
    'పెద్ద నంబర్ = మీ జవాబు కోసం ఎదురుచూస్తున్నవి: పని, మీ పనులు, ఆహ్వానాలు. పెద్ద బటన్ మొదటిది తెరుస్తుంది.',
    'వరుస నొక్కండి: వెళ్తా / కుదరదు, పని అయింది, డబ్బు అందింది, చేరుతా / వద్దు, పత్రాల కోడ్ లేదా వదిలేయి. ఖాళీగా ఉండి కుదరదంటే మైనస్ పాయింట్.',
    'మీ కార్డ్ + స్వతంత్రుడు బ్యాడ్జ్ ("కార్డ్ మార్చు": పని, ఊరు, ఎంత దూరం, పగలు / రాత్రి / ఆదివారాలు, Udyam, UPI), పత్రాలు ⋮ లో ఉన్నాయి.',
  ]),
  '/hire': _H('Hire a worker', 'పని వాళ్ళు కావాలి', [
    'Your bookings are in one list; the big button "I need a worker" starts a new one.',
    '3 steps: what work -> where and when -> through whom (a business with its price, or an independent worker). Tap one to book.',
    'Where: type the address, or tap "Show it on the map"; the map can also start where you are now. Delivery / parcel / driver work asks From (pickup) and To (drop). When: tap a day button.',
    'The worker\'s name and number come after booking. Tap a booking to rate it after the work (once) or to send a complaint.',
  ], [
    'మీ బుకింగ్స్ ఒకే లిస్ట్‌లో; పెద్ద బటన్ "పని వాళ్ళు కావాలి" కొత్తది మొదలుపెడుతుంది.',
    '3 స్టెప్స్: ఏ పని -> ఎక్కడ, ఎప్పుడు -> ఎవరి ద్వారా (ధరతో బిజినెస్, లేదా స్వతంత్రుడు). నొక్కితే బుక్.',
    'ఎక్కడ: అడ్రస్ రాయండి, లేదా "మ్యాప్‌లో చూపించు" నొక్కండి. మ్యాప్‌లో "నేను ఇప్పుడు ఉన్న చోటు" కూడా ఉంటుంది. డెలివరీ / పార్సిల్ / డ్రైవర్ పనికి ఎక్కడ నుంచి (పికప్), ఎక్కడికి (డ్రాప్) అడుగుతుంది. ఎప్పుడు: రోజు బటన్ నొక్కండి.',
    'బుక్ అయ్యాక పని వాళ్ళ పేరు, నంబర్ వస్తాయి. పని అయ్యాక బుకింగ్ నొక్కి రేటింగ్ (ఒక్కసారే) లేదా ఫిర్యాదు.',
  ]),
  '/pos/:id/crm': _H('Enquiries', 'ఎంక్వైరీలు', [
    'The chips on top switch the view: Enquiries, Today, Quotations, Complaints and Reports (Reports only for people who may see reports).',
    'Enquiries: open ones first. Search by name or phone, "Only mine" shows yours, and the stage chips show New, Quoted, Won, Lost or All. Tap one to work on it.',
    'Today: follow-ups due (tap one to write what happened, set the next one, Done or Skip), open value, late and new enquiries, the pipeline by stage and new requests from ASKODOX (tap to save as an enquiry).',
    'Quotations: tap one to set Sent, Accepted, Rejected or Expired (you say yes / change / no first). Complaints: open or all; the big button adds one, even without a customer.',
  ], [
    'పైన చిప్స్‌తో మార్చి చూడండి: ఎంక్వైరీలు, ఈ రోజు, కొటేషన్లు, ఫిర్యాదులు, రిపోర్ట్స్ (రిపోర్ట్స్ చూడగలిగే వాళ్ళకే).',
    'ఎంక్వైరీలు: తెరిచి ఉన్నవి ముందు. పేరు / ఫోన్‌తో వెతకండి, "నావి మాత్రమే" మీవి చూపిస్తుంది, స్టేజ్ చిప్స్ కొత్తవి, కొటేషన్ ఇచ్చినవి, గెలిచినవి, పోయినవి లేదా అన్నీ చూపిస్తాయి. ఒకటి నొక్కి పని చేయండి.',
    'ఈ రోజు: చేయాల్సిన ఫాలో-అప్‌లు (నొక్కి ఏం జరిగిందో రాయండి, తర్వాతిది పెట్టండి, అయింది లేదా వదిలేయి), తెరిచి ఉన్న విలువ, ఆలస్యమైనవి, కొత్తవి, స్టేజ్ వారీగా, ASKODOX నుంచి వచ్చిన కొత్త అడుగులు (నొక్కితే ఎంక్వైరీగా సేవ్).',
    'కొటేషన్లు: ఒకటి నొక్కి పంపాం, ఒప్పుకున్నారు, వద్దన్నారు లేదా గడువు అయింది పెట్టండి (ముందు అవును / సరిచెయ్యి / కాదు). ఫిర్యాదులు: తెరిచినవి లేదా అన్నీ; పెద్ద బటన్ కొత్తది చేరుస్తుంది, కస్టమర్ లేకపోయినా.',
  ]),
  '/pos/:id/crm/leads': _H('Enquiries', 'ఎంక్వైరీలు', [
    'Open enquiries first, one list. The stage chips show New, Quoted, Won, Lost or All; "Only mine" shows yours; search by name or phone.',
    'Tap an enquiry to work on it. The big button adds a new one; the chips on top open Today, Quotations, Complaints and Reports.',
  ], [
    'తెరిచి ఉన్న ఎంక్వైరీలు ముందు, ఒకే లిస్ట్. స్టేజ్ చిప్స్ కొత్తవి, కొటేషన్ ఇచ్చినవి, గెలిచినవి, పోయినవి లేదా అన్నీ చూపిస్తాయి; "నావి మాత్రమే" మీవి; పేరు / ఫోన్‌తో వెతకండి.',
    'ఎంక్వైరీ నొక్కి పని చేయండి. పెద్ద బటన్ కొత్తది చేరుస్తుంది; పైన చిప్స్ ఈ రోజు, కొటేషన్లు, ఫిర్యాదులు, రిపోర్ట్స్ తెరుస్తాయి.',
  ]),
  '/pos/:id/crm/lead/:lid': _H('Enquiry', 'ఎంక్వైరీ వివరాలు', [
    'The number on top is what it is worth; below are its quotations, follow-ups and what happened. Tap a quotation to set its status.',
    'The big button moves the stage forward (Won can point to the real bill). Tap the stage to set any stage, even an earlier one; Lost needs a reason.',
    'An enquiry marked Won or Lost can be opened again only by the owner or a manager, after a yes. Notes, follow-up, quotation, assign and customer are in the menu ⋮.',
  ], [
    'పైన నంబర్ దీని విలువ; కింద కొటేషన్లు, ఫాలో-అప్‌లు, జరిగినవి. కొటేషన్ నొక్కి దాని స్టేటస్ పెట్టండి.',
    'పెద్ద బటన్ స్టేజ్‌ని ముందుకు జరుపుతుంది (Won కి అసలు బిల్లు ఎంచుకోవచ్చు). స్టేజ్ నొక్కి ఏ స్టేజ్ అయినా పెట్టండి, వెనక్కి కూడా; Lost కి కారణం రాయాలి.',
    'Won లేదా Lost అయినదాన్ని యజమాని లేదా మేనేజర్ మాత్రమే అవును చెప్పాక మళ్ళీ తెరవగలరు. నోట్స్, ఫాలో-అప్, కొటేషన్, అసైన్, కస్టమర్ ⋮ మెనూలో.',
  ]),
  '/pos/:id/crm/complaint/:cid': _H('Complaint', 'Complaint', [
    'The complaint is on top. The big button moves it to the next status; Resolved / Closed need how it was solved.',
    'Reminder, the bill and the customer history are in the menu ⋮.',
  ], [
    'పైన ఫిర్యాదు. పెద్ద బటన్ తర్వాతి స్టేటస్‌కి మారుస్తుంది; Resolved / Closed కి ఎలా పరిష్కరించారో రాయాలి.',
    'రిమైండర్, బిల్లు, కస్టమర్ హిస్టరీ ⋮ మెనూలో.',
  ]),
  '/pos/:id/crm/customer/:cid': _H('Customer history', 'Customer history', [
    'On top: how much this customer bought. Below: their bills, leads and complaints; tap one to open it.',
    'The big button opens their account / dues. A new lead or complaint is in the menu ⋮; everything that happened is listed at the bottom.',
  ], [
    'పైన: ఈ కస్టమర్ ఎంత కొన్నారు. కింద: బిల్లులు, ఎంక్వైరీలు, ఫిర్యాదులు; నొక్కితే తెరుచుకుంటుంది.',
    'పెద్ద బటన్ వారి ఖాతా / బాకీ తెరుస్తుంది. కొత్త ఎంక్వైరీ / ఫిర్యాదు ⋮ మెనూలో; జరిగినవన్నీ కింద వరుసగా ఉంటాయి.',
  ]),
  '/pos/:id/invoices': _H('Bills', 'బిల్లులు', [
    'The number on top is the total of your bills. Search by number or name; tap one to print, share, or make a credit note.',
  ], [
    'పైన నంబర్ మీ బిల్లుల మొత్తం. నంబర్ / పేరుతో వెతకండి; ఒకటి నొక్కి ప్రింట్, షేర్ లేదా క్రెడిట్ నోట్.',
  ]),
  '/pos/:id/invoice/:iid': _H('Bill', 'బిల్లు', [
    'The total is on top and the bill below. The big button is Next bill (right after billing), "Paid" while the bill has baaki (pick how it came, then yes / change / no), else Share PDF.',
    'Sending / reminding on a number and "not printed yet" are under the total; print, return (credit note) and cancel are in the menu ⋮. Issued bills are never edited.',
  ], [
    'పైన మొత్తం, కింద బిల్లు. పెద్ద బటన్: తర్వాతి బిల్లు (బిల్లు చేసిన వెంటనే), బాకీ ఉంటే "కట్టారు" (ఎలా వచ్చిందో ఎంచుకుని అవును / సరిచెయ్యి / కాదు), లేకపోతే PDF షేర్.',
    'నంబర్‌కి పంపు / గుర్తు చేయి, "ప్రింట్ కాలేదు" మొత్తం కిందే; ప్రింట్, వాపసు (క్రెడిట్ నోట్), రద్దు ⋮ మెనూలో. ఇష్యూ చేసిన బిల్లు ఎప్పుడూ మారదు.',
  ]),
  '/pos/:id/day': _H('Close the day', 'రోజు ముగింపు', [
    "Three steps. 1: is today's online money right? Compare it with your bank app (if there is a difference -> today's bills).",
    '2: type the cash in the drawer — "should be" and the difference show live. 3: done — today\'s sales; send on WhatsApp.',
    'Closing is final; it asks once before closing. The done page also shows the expected vs counted cash and any credit notes.',
  ], [
    'మూడు స్టెప్స్. 1: ఈ రోజు ఆన్‌లైన్ డబ్బు సరేనా? బ్యాంక్ యాప్‌తో పోల్చండి (తేడా ఉంటే ఈ రోజు బిల్లులు).',
    '2: డ్రాయర్‌లో క్యాష్ టైప్ చేయండి — "ఉండాల్సింది", తేడా వెంటనే కనిపిస్తాయి. 3: అయింది — ఈ రోజు అమ్మకం; WhatsApp కి పంపండి.',
    'ముగించిన తర్వాత మార్చలేం; ముగించే ముందు ఒకసారి అడుగుతుంది. చివరి పేజీలో ఉండాల్సిన / లెక్కించిన క్యాష్, క్రెడిట్ నోట్లు కూడా కనిపిస్తాయి.',
  ]),
  '/pos/:id/link': _H('My shop link', 'నా షాప్ లింక్', [
    'Three steps. 1: choose what your free page shows — menu + prices, call, directions, your own UPI, an offer line.',
    '2: pick a colour and a short English name: askodox.com/s/<name>. 3: done — send it on WhatsApp, copy it or print the QR poster.',
    'Customers order from the page without the app (name + phone): the order comes into your Live orders; WhatsApp is a backup. Money goes to your own UPI. Only the owner makes or changes the link (⋮).',
  ], [
    'మూడు స్టెప్స్. 1: మీ ఉచిత పేజీలో ఏమి చూపించాలో ఎంచుకోండి — మెనూ + ధరలు, కాల్, దారి, మీ సొంత UPI, ఆఫర్ లైన్.',
    '2: రంగు, ఇంగ్లీష్‌లో చిన్న పేరు ఎంచుకోండి: askodox.com/s/<పేరు>. 3: అయింది — WhatsApp లో పంపండి, కాపీ చేయండి లేదా QR పోస్టర్ ప్రింట్ చేయండి.',
    'యాప్ లేని కస్టమర్ కూడా పేజీ నుండి (పేరు + ఫోన్) ఆర్డర్ చేస్తారు: ఆర్డర్ మీ "వచ్చిన ఆర్డర్లు" లోకి వస్తుంది; WhatsApp బ్యాకప్. డబ్బు మీ సొంత UPI కే. లింక్ తయారు / మార్చడం ఓనర్ మాత్రమే (⋮).',
  ]),
  '/pos/:id/gst': _H('GST report', 'GST రిపోర్ట్', [
    'The number on top is the GST of the month; below it is split by rate. "Change month" picks another month.',
    'Tap a rate for CGST / SGST / IGST. Business (B2B) and others (B2C), HSN codes and cancelled bills are below. It is not a filed return.',
  ], [
    'పైన నంబర్ ఈ నెల GST; కింద రేటు వారీగా. "నెల మార్చు" తో వేరే నెల చూడండి.',
    'రేటు నొక్కితే CGST / SGST / IGST. బిజినెస్ (B2B), ఇతరులు (B2C), HSN కోడ్లు, రద్దైన బిల్లులు కింద ఉన్నాయి. ఇది ఫైల్ చేసిన రిటర్న్ కాదు.',
  ]),
  '/pos/:id/staff': _H('Staff & roles', 'సిబ్బంది & పాత్రలు', [
    'The number on top is how many people accept orders. Tap a person to pause, let them accept orders or not, change their job or remove them (Undo brings them back).',
    'Payment sound is the switch at the top of the person\'s sheet (🔊 / 🔇 on each row): ON means their phone speaks the shop\'s payments, OFF means it does not; the job never decides it. "Name & what they can open" changes the name and the pages, saved only after your yes.',
    'The big button adds a person in 3 steps: number + name, job, then "payment sound: yes / no".',
    'Order alerts (who hears each step) are in the menu ⋮.',
  ], [
    'పైన నంబర్ ఆర్డర్లు ఒప్పుకునేవారి సంఖ్య. వ్యక్తిని నొక్కితే విరామం, ఆర్డర్లు ఒప్పుకోవచ్చా వద్దా, పని మార్చడం, తీసేయడం ("తిరిగి తెచ్చు" తో వెనక్కి).',
    'పేమెంట్ సౌండ్ = వ్యక్తి షీట్ పైన ఉన్న స్విచ్ (ప్రతి వరుసలో 🔊 / 🔇): ఆన్ = వాళ్ల ఫోన్ షాపు పేమెంట్లు చెబుతుంది, ఆఫ్ = చెప్పదు; పని ఏదైనా సరే. "పేరు & ఏవి తెరవచ్చు" లో పేరు, పేజీలు — మీ "అవును" తర్వాతే సేవ్.',
    'పెద్ద బటన్ 3 స్టెప్పుల్లో చేరుస్తుంది: నంబర్ + పేరు, పని, తర్వాత "పేమెంట్ సౌండ్: అవును / కాదు".',
    'ఆర్డర్ అలర్ట్స్ (ఏ స్టెప్ ఎవరికి) ⋮ మెనూలో.',
  ]),
  '/order-desk/enter': _H('Order at a shop / table', 'షాప్ / టేబుల్ ఆర్డర్', [
    'The big button photographs the QR on the shop or table; or search the shop by its name. The menu opens.',
    'A QR from the gallery and typing the code printed under the QR are in ⋮.',
    'Your earlier orders are listed here: tap one to follow it, or "Again" to order the same.',
  ], [
    'పెద్ద బటన్ షాప్ లేదా టేబుల్ మీది QR ఫోటో తీస్తుంది; లేదా షాప్ పేరు వెతకండి. మెనూ తెరుచుకుంటుంది.',
    'గ్యాలరీ నుంచి QR, QR కింద ఉన్న కోడ్ టైప్ చేయడం ⋮ లో ఉన్నాయి.',
    'మీ పాత ఆర్డర్లు ఇక్కడ కనిపిస్తాయి: నొక్కి ఫాలో చేయండి, లేదా "మళ్ళీ" నొక్కి అదే ఆర్డర్ చేయండి.',
  ]),
  '/from-link': _H('Opened from a link', 'లింక్ నుంచి తెరిచింది', [
    'You tapped a link of ASKODOX. A shop\'s link opens that shop\'s menu: choose and send the order.',
    'An order, an item or a video opens its own page here. Calls and payments open in your phone\'s own apps.',
  ], [
    'మీరు ASKODOX లింక్ నొక్కారు. షాప్ లింక్ అయితే ఆ షాప్ మెనూ తెరుచుకుంటుంది: ఎంచుకుని ఆర్డర్ పంపండి.',
    'ఆర్డర్, వస్తువు, వీడియో లింక్ అయితే దాని పేజీ ఇక్కడే కనిపిస్తుంది. కాల్స్, డబ్బు కట్టడం మీ ఫోన్ యాప్స్‌లో తెరుచుకుంటాయి.',
  ]),
  '/order-desk': _H('Menu & order', 'మెనూ & ఆర్డర్', [
    '+ adds one, − takes one away. A tap on the photo or name opens the item: big photos, size, extras, a note — or tap the mic and say it (2 chicken biryani). Each chip on top shows one menu group; one tap on your usual adds it.',
    'The big button moves on: choose dine in, takeaway or delivery. Delivery needs an address or a map pin.',
    'Check the total and tap Send order. You pay the shop directly; ASKODOX never holds the money.',
  ], [
    '+ నొక్కితే ఒకటి చేరుతుంది, − నొక్కితే తగ్గుతుంది. ఫోటో లేదా పేరు నొక్కితే ఆ ఐటమ్ పేజీ: పెద్ద ఫోటోలు, సైజు, ఎక్స్‌ట్రాలు, నోట్ — లేదా మైక్ నొక్కి చెప్పండి (2 చికెన్ బిర్యానీ). పైన చిప్స్ ఒక్క మెనూ భాగం చూపిస్తాయి; మీ ఇష్టమైనది నొక్కితే ఒకటి చేరుతుంది.',
    'పెద్ద బటన్ ముందుకు తీసుకెళ్తుంది: ఇక్కడే తింటారా, పార్సిల్ లేదా డెలివరీనా ఎంచుకోండి. డెలివరీకి అడ్రస్ లేదా మ్యాప్ పిన్ కావాలి.',
    'మొత్తం చూసి "ఆర్డర్ పంపు" నొక్కండి. డబ్బు నేరుగా షాప్‌కే; ASKODOX డబ్బు పట్టుకోదు.',
  ]),
  '/order-desk/print': _H('Get it printed', 'ప్రింట్ చేయించు', [
    'Three steps. 1: choose a file (PDF, photo, Word / Excel) or scan a paper with the camera.',
    '2: for each file pick B&W or colour, one or both sides, size, copies and pages; say if you are in the shop. Tap "See the total" -- the shop\'s own rates.',
    '3: Send. Your token shows on the next page. Paying first? The exact amount goes to the shop\'s own UPI, then tap "I have paid". Files are removed from ASKODOX after printing.',
  ], [
    'మూడు స్టెప్స్. 1: ఫైల్ ఎంచుకోండి (PDF, ఫోటో, Word / Excel) లేదా కెమెరాతో పేపర్ స్కాన్ చేయండి.',
    '2: ప్రతి ఫైల్‌కి B&W / కలర్, ఒక వైపు / రెండు వైపులా, సైజు, కాపీలు, పేజీలు ఎంచుకోండి; షాప్‌లో ఉన్నారా చెప్పండి. "మొత్తం చూడు" -- షాప్ సొంత రేట్లు.',
    '3: పంపు. తర్వాతి పేజీలో మీ టోకెన్. ముందే కడితే: సరిగ్గా ఆ మొత్తం షాప్ UPI కి కట్టి "కట్టాను" నొక్కండి. ప్రింట్ అయ్యాక ఫైళ్ళు ASKODOX నుంచి తీసేస్తాం.',
  ]),
  '/order-desk/track/:oid': _H('My order', 'నా ఆర్డర్', [
    'On top: where your order is now. Below: each step with its time, then your items and the bill.',
    'While somebody brings it, a map shows where they are and about how many minutes are left. Tap it to see it big.',
    'The big button: how you will pay (cash, or the shop\'s UPI once billed) — or Rate it when it is done.',
    'Cancel (only before the shop accepts), Call the shop and the shop page are in ⋮. Eating here? "Need something?" is under the bill.',
  ], [
    'పైన: మీ ఆర్డర్ ఇప్పుడు ఎక్కడుందో. కింద: ప్రతి దశ సమయంతో, తర్వాత మీ ఐటమ్స్, బిల్లు.',
    'తెస్తున్నప్పుడు మ్యాప్‌లో వాళ్ళు ఎక్కడ ఉన్నారో, సుమారు ఎన్ని నిమిషాలు పడుతుందో కనిపిస్తుంది. నొక్కితే పెద్దగా వస్తుంది.',
    'పెద్ద బటన్: ఎలా కడతారు (క్యాష్, లేదా బిల్లు రాగానే షాప్ UPI) — అయిపోయాక రేటింగ్.',
    'రద్దు (షాప్ ఒప్పుకోకముందే), షాప్‌కి కాల్, షాప్ పేజీ ⋮ లో. ఇక్కడ తింటుంటే "ఏమైనా కావాలా?" బిల్లు కింద ఉంది.',
  ]),
  '/shops/:id/book': _H('Book', 'బుక్ చేయండి', [
    'Choose the day, the time (or how many nights) and how many people, then tap "Show what is free".',
    'Tap what you want and give your name: it is booked at once and the shop is told. Pay the shop directly.',
  ], [
    'రోజు, సమయం (లేదా ఎన్ని రాత్రులు), ఎంత మంది ఎంచుకుని "ఖాళీ ఉన్నవి చూపించు" నొక్కండి.',
    'కావలసింది నొక్కి పేరు ఇవ్వండి: వెంటనే బుక్ అవుతుంది, షాప్‌కి తెలుస్తుంది. డబ్బు షాప్‌కే నేరుగా కట్టండి.',
  ]),
  '/finance/:id': _H('Finance offer', 'ఫైనాన్స్ ఆఫర్', [
    'Type or say your doubt, or tap a ready question. The answer comes only from the company\'s own document, with the page number.',
    'If it is not in the document, we say so. Tap "Yes, call me" only if you want our executive to call; you can cancel it.',
  ], [
    'మీ సందేహం రాయండి లేదా చెప్పండి, లేదా సిద్ధంగా ఉన్న ప్రశ్న నొక్కండి. జవాబు కంపెనీ పత్రం నుంచి మాత్రమే, పేజీ నంబర్‌తో వస్తుంది.',
    'పత్రంలో లేకపోతే లేదని చెప్తాం. మా ఎగ్జిక్యూటివ్ కాల్ చేయాలంటేనే "అవును, కాల్ చేయండి" నొక్కండి; రద్దు కూడా చేయవచ్చు.',
  ]),
  '/try-on': _H('Try it', 'ట్రై చేసి చూడు', [
    'On me: your photo + the item\'s photo (dress, chappal, frame, hairstyle). In my home: a photo of the room / table / wall + the item.',
    'Tap "Show me": one AI picture, marked as an AI picture. Share it, or Report a bad one.',
  ], [
    'నా మీద: మీ ఫోటో + వస్తువు ఫోటో (డ్రెస్, చెప్పులు, ఫ్రేమ్, హెయిర్ స్టైల్). నా ఇంట్లో: గది / టేబుల్ / గోడ ఫోటో + వస్తువు.',
    '"చూపించు" నొక్కండి: ఒక AI చిత్రం వస్తుంది, AI అని గుర్తుతో. షేర్ చేయండి, బాగోలేకపోతే రిపోర్ట్ చేయండి.',
  ]),
  '/me/tickets': _H('My tickets', 'నా టికెట్లు', [
    'Every ticket you booked: the show or trip, your seats and the price.',
    'Tap a ticket to show its QR at the gate; it lets you in once.',
    'Cancel here until the venue\'s cancel time (usually one hour before the start); after that, ask the business.',
  ], [
    'మీరు బుక్ చేసిన ప్రతి టికెట్: షో లేదా ట్రిప్, మీ సీట్లు, ధర.',
    'టికెట్ తాకితే గేట్ QR వస్తుంది; ఒక్కసారే లోపలికి.',
    'వ్యాపారం పెట్టిన రద్దు సమయం వరకు (సాధారణంగా మొదలయ్యే ఒక గంట ముందు) ఇక్కడే రద్దు చేయొచ్చు; ఆ తర్వాత ఆ వ్యాపారిని అడగండి.',
  ]),
  '/shows/near': _H('Shows near me', 'దగ్గర షోలు', [
    'Open shows and trips with free seats near you, from every venue, soonest first.',
    'Type a name to narrow it; pick today, tomorrow or this week. Tap one to pick seats.',
  ], [
    'మీ దగ్గర, అన్ని వ్యాపారాల్లో ఖాళీ సీట్లు ఉన్న షోలు / ట్రిప్పులు, ముందు వచ్చేవి ముందు.',
    'పేరు రాసి వెతకండి; ఈ రోజు, రేపు లేదా ఈ వారం ఎంచుకోండి. ఒకటి తాకి సీట్లు ఎంచుకోండి.',
  ]),
  '/shops/:id/shows': _H('Shows & trips', 'షోలు & ట్రిప్పులు', [
    'This business\'s open shows or trips with free seats. Tap one to pick seats.',
  ], [
    'ఈ వ్యాపారంలో ఖాళీ సీట్లు ఉన్న షోలు / ట్రిప్పులు. ఒకటి తాకి సీట్లు ఎంచుకోండి.',
  ]),
  '/shops/:id/shows/:show': _H('Pick seats', 'సీట్లు ఎంచుకోండి', [
    'Tap free seats (up to 10), then Book. Grey seats are taken. You pay the business directly.',
  ], [
    'ఖాళీ సీట్లు తాకండి (10 వరకు), తర్వాత బుక్ నొక్కండి. బూడిద రంగు సీట్లు తీసుకున్నవి. డబ్బు నేరుగా వ్యాపారానికే.',
  ]),
  '/biz/:id/seats': _H('Seats & tickets', 'సీట్లు & టికెట్లు', [
    'Add each screen, bus or hall once: rows and seats per row (classes optional).',
    'Add a show or trip with its time and ticket price. Customers book from the app; you sell at the counter.',
  ], [
    'ప్రతి స్క్రీన్, బస్ లేదా హాల్ ఒక్కసారి కలపండి: వరుసలు, ఒక్కో వరుసలో సీట్లు (కావాలంటే తరగతులు కూడా).',
    'సమయం, టికెట్ ధరతో షో లేదా ట్రిప్ కలపండి. కస్టమర్లు యాప్‌లో బుక్ చేస్తారు; మీరు కౌంటర్‌లో అమ్మొచ్చు.',
  ]),
  '/biz/:id/seats/gate': _H('Ticket check at the gate', 'గేట్ దగ్గర టికెట్ చెక్', [
    'Photograph the QR on the customer\'s phone. ASKODOX shows the show, seats and time.',
    'Say yes to let them in. A used, cancelled or another venue\'s ticket is refused.',
  ], [
    'కస్టమర్ ఫోన్‌లోని QR ఫోటో తీయండి. ASKODOX షో, సీట్లు, సమయం చూపిస్తుంది.',
    'లోపలికి పంపాలంటే అవును అనండి. వాడేసిన, రద్దైన లేదా వేరే వ్యాపారం టికెట్ లోపలికి రానివ్వదు.',
  ]),
  '/biz/:id/seats/repeat': _H('Daily shows in one go', 'రోజూ షోలు ఒకేసారి', [
    'Pick the screen or bus, write the show and its times (like 11, 2, 6, 9) and the price.',
    'Pick how many days; ASKODOX makes them all and skips any already there.',
  ], [
    'స్క్రీన్ లేదా బస్ ఎంచుకుని, షో పేరు, సమయాలు (ఉదా: 11, 2, 6, 9), ధర రాయండి.',
    'ఎన్ని రోజులో ఎంచుకోండి; ASKODOX అన్నీ పెడుతుంది, ఇప్పటికే ఉన్నవి వదిలేస్తుంది.',
  ]),
  '/biz/:id/seats/:show': _H('Sell seats', 'సీట్లు అమ్మండి', [
    'Tap the seats the customer wants, add a name or phone if you like, then Sell.',
  ], [
    'కస్టమర్ కోరిన సీట్లు తాకి, కావాలంటే పేరు / ఫోన్ రాసి, అమ్ము నొక్కండి.',
  ]),
  '/me/bookings': _H('My bookings', 'నా బుకింగ్స్', [
    'Every room, chair, slot or hall you booked. Cancel one that has not started yet.',
  ], [
    'మీరు బుక్ చేసిన రూమ్‌లు, కుర్చీలు, సమయాలు, హాల్స్. ఇంకా మొదలు కానిది రద్దు చేయొచ్చు.',
  ]),
  '/me/jobs': _H('My jobs', 'నా జాబ్స్', [
    'What you gave a shop to repair, stitch or make: its token, where it is, and what is left to pay.',
  ], [
    'రిపేర్ / కుట్టడం / తయారు కోసం షాప్‌కి ఇచ్చినవి: టోకెన్, ఎక్కడి వరకు వచ్చింది, ఇంకా ఎంత కట్టాలి.',
  ]),
  '/shops/:id/service': _H('Send work to the shop', 'షాపుకి పని పంపండి', [
    'Pick the work: laundry, ironing, stitching, printing, a repair or a vehicle service.',
    'Say what it is and add a photo (for printing, the file). For stitching, pick your measurements.',
    'Choose: the shop collects it, or you bring it. The shop sends a price; nothing starts until you say yes.',
  ], [
    'ఏ పని: లాండ్రీ, ఇస్త్రీ, కుట్టు, ప్రింట్, రిపేర్ లేదా బండి సర్వీస్ ఎంచుకోండి.',
    'ఏమిటో రాసి ఫోటో పెట్టండి (ప్రింట్‌కి ఫైల్). కుట్టుకి మీ కొలతలు ఎంచుకోండి.',
    'షాపు తీసుకెళ్ళాలా, మీరే ఇస్తారా చెప్పండి. షాపు ధర పంపుతుంది; మీరు అవును అనే వరకు పని మొదలవదు.',
  ]),
  '/me/ondc-orders': _H('My ONDC orders', 'నా ONDC ఆర్డర్లు', [
    'Orders from shops on the government ONDC network: the shop, the items, the total you pay when it comes.',
    'Tap "Where is it now?" to ask the shop. Cancel works while the shop allows it.',
  ], [
    'ప్రభుత్వ ONDC నెట్‌వర్క్ షాప్‌ల ఆర్డర్లు: షాప్, సరుకులు, వచ్చినప్పుడు కట్టే మొత్తం.',
    '"ఇప్పుడు ఎక్కడ ఉంది?" నొక్కితే షాప్‌ని అడుగుతాను. షాప్ ఒప్పుకునే వరకు రద్దు చేయొచ్చు.',
  ]),
  '/me/service-orders': _H('My work at shops', 'నా పనులు (షాపుల్లో)', [
    'Every piece of work you sent: token, where it is, and the price.',
    'When a price comes, answer yes, change or no. Before the shop has it, you can cancel the work.',
  ], [
    'మీరు పంపిన ప్రతి పని: టోకెన్, ఎక్కడి వరకు వచ్చింది, ధర.',
    'ధర వస్తే అవును / సరిచెయ్యి / కాదు చెప్పండి. షాపుకి చేరక ముందు పని రద్దు చేయొచ్చు.',
  ]),
  // Marketplace wave 2B (owner 2026-12-11): prescriptions, people's posts, the shops directory.
  '/me/prescriptions/new': _H('Send a prescription', 'ప్రిస్క్రిప్షన్ పంపండి', [
    'Take a photo of the prescription (up to 3 pages).',
    'Turn on location; the 3 nearest medical shops are picked. Change them if you like, then send.',
    'The shop\'s pharmacist checks it and sends the items and the price. ASKODOX never picks or doses medicines.',
  ], [
    'ప్రిస్క్రిప్షన్ ఫోటో తీయండి (3 పేజీల వరకు).',
    'లొకేషన్ ఆన్ చేయండి; దగ్గర 3 మెడికల్ షాపులు ఎంచుకుంటాను. కావాలంటే మార్చి పంపండి.',
    'షాప్ ఫార్మసిస్ట్ చెక్ చేసి మందులు, ధర పంపుతారు. ASKODOX మందులు ఎంచుకోదు, డోస్ చెప్పదు.',
  ]),
  '/me/prescriptions': _H('My prescriptions', 'నా ప్రిస్క్రిప్షన్లు', [
    'Each shop\'s answer: the items and the price, or not available.',
    'Answer yes, change or no. Yes sends a normal order to that shop; pay the shop directly.',
    'Schedule H / X medicines: go to the shop with the original prescription. Photos are deleted after 30 days.',
  ], [
    'ప్రతి షాప్ జవాబు: మందులు, ధర, లేదా "లేవు".',
    'అవును / సరిచెయ్యి / కాదు చెప్పండి. అవును అంటే ఆ షాపుకి మామూలు ఆర్డర్ వెళ్తుంది; డబ్బు నేరుగా షాపుకే.',
    'షెడ్యూల్ H / X మందులు: అసలు ప్రిస్క్రిప్షన్‌తో షాపుకి వెళ్ళండి. ఫోటోలు 30 రోజుల్లో తీసేస్తాము.',
  ]),
  '/biz/:id/rx': _H('Prescription photos', 'ప్రిస్క్రిప్షన్ ఫోటోలు', [
    'Buyers nearby send prescription photos. Tap Check and answer, look at the photo.',
    'Names the AI read are only a start: check each one, write the quantity and price.',
    'Tick that the pharmacist checked it, mark Schedule H / X if needed, then send, or tap Not available.',
  ], [
    'దగ్గర కొనేవారు ప్రిస్క్రిప్షన్ ఫోటో పంపుతారు. "చూసి జవాబు ఇవ్వండి" నొక్కి ఫోటో చూడండి.',
    'AI చదివిన పేర్లు మొదలు మాత్రమే: ప్రతిదీ చెక్ చేసి ఎన్ని, ధర రాయండి.',
    'ఫార్మసిస్ట్ చెక్ చేశారని టిక్ పెట్టి, అవసరమైతే H / X గుర్తు పెట్టి పంపండి, లేదా "లేవు" నొక్కండి.',
  ]),
  '/posts': _H('Buy / rent near me', 'దగ్గర్లో కొను / అద్దె', [
    'Used items, houses for rent, property for sale and vehicles posted by people near you.',
    'Pick the kind and the distance, set a top price, then tap a post.',
    'Tap Post mine to sell or rent out your own.',
  ], [
    'దగ్గర్లో వాళ్ళు పెట్టిన వాడిన వస్తువులు, అద్దె ఇళ్ళు, అమ్మకానికి స్థలాలు, వాహనాలు.',
    'రకం, దూరం ఎంచుకుని, గరిష్ఠ ధర పెట్టి, పోస్ట్ నొక్కండి.',
    'మీది అమ్మాలన్నా అద్దెకివ్వాలన్నా "నేను పోస్ట్ చేస్తా" నొక్కండి.',
  ]),
  '/posts/new': _H('Post it', 'పోస్ట్ చేయండి', [
    'Pick what it is: used item, rent, property sale or vehicle.',
    'Add photos and the area; ASKODOX fills the title and details.',
    'Check them, set the price, then say yes, change or no. It shows for 30 days; your phone number stays hidden.',
  ], [
    'ఏమిటో ఎంచుకోండి: వాడిన వస్తువు, అద్దె, అమ్మకం లేదా వాహనం.',
    'ఫోటోలు, ఏరియా పెట్టండి; పేరు, వివరాలు ASKODOX నింపుతుంది.',
    'సరిచూసి ధర పెట్టి అవును / సరిచెయ్యి / కాదు చెప్పండి. 30 రోజులు కనిపిస్తుంది; మీ ఫోన్ నంబర్ కనిపించదు.',
  ]),
  '/posts/mine': _H('My posts', 'నా పోస్ట్‌లు', [
    'Your posts with how many people asked.',
    'Tap one to answer messages, mark it sold or rented, renew it or remove it.',
  ], [
    'మీ పోస్ట్‌లు, ఎంత మంది అడిగారు.',
    'ఒకటి నొక్కి మెసేజ్‌లకు జవాబు, అమ్మేశా / అద్దెకిచ్చేశా, ఇంకో 30 రోజులు లేదా తీసేయండి.',
  ]),
  '/posts/:id': _H('A post', 'ఒక పోస్ట్', [
    'Photos, price and details. Message the owner here; phone numbers stay hidden.',
    'For a house or property, pick a day and a time to see it and ask the owner.',
    'Looks fake? Tap Report. After 3 reports the ASKODOX team checks it.',
  ], [
    'ఫోటోలు, ధర, వివరాలు. ఇక్కడే ఓనర్‌కి మెసేజ్ చేయండి; ఫోన్ నంబర్లు కనిపించవు.',
    'ఇల్లు / స్థలం అయితే చూడటానికి రోజు, సమయం ఎంచుకుని ఓనర్‌ని అడగండి.',
    'నకిలీ అనిపిస్తే రిపోర్ట్ నొక్కండి. 3 రిపోర్ట్‌లు వస్తే ASKODOX టీమ్ చూస్తుంది.',
  ]),
  '/posts/:id/talk/:thread': _H('Messages', 'మెసేజ్‌లు', [
    'Talk about the post here. Phone numbers and links are hidden for safety.',
  ], [
    'పోస్ట్ గురించి ఇక్కడే మాట్లాడండి. భద్రత కోసం ఫోన్ నంబర్లు, లింకులు కనిపించవు.',
  ]),
  '/shops/directory': _H('Shops near me', 'దగ్గర షాపులు', [
    'Every kind of shop on ASKODOX near you, nearest first, with open now and the rating.',
    'Pick a kind and the distance, or search by name or area. Tap a shop to open its page.',
  ], [
    'మీ దగ్గర ASKODOX లో ఉన్న అన్ని రకాల షాపులు, దగ్గరివి ముందు, తెరిచి ఉందా, రేటింగ్‌తో.',
    'రకం, దూరం ఎంచుకోండి, లేదా పేరు / ఏరియాతో వెతకండి. షాప్ నొక్కితే దాని పేజీ తెరుచుకుంటుంది.',
  ]),
  '/me/measurements': _H('My measurements', 'నా కొలతలు', [
    'Write measurements once (one per line, like chest 36) and use them for stitching and size charts.',
    'They are yours: they go only to a shop you pick, and you can delete them any time.',
  ], [
    'కొలతలు ఒకసారి రాయండి (ఒక్కో లైన్‌కి ఒకటి, chest 36 లా); కుట్టుకి, సైజు చార్ట్‌కి వాడతాం.',
    'ఇవి మీవే: మీరు ఎంచుకున్న షాపుకే వెళ్తాయి; ఎప్పుడైనా తీసేయొచ్చు.',
  ]),
  '/shops/:id/products/:pid/size': _H('My size', 'నా సైజు', [
    'From your own measurements and the shop\'s size chart, ASKODOX says which size fits.',
    'Say yes to take it, change to see the whole chart, or no.',
  ], [
    'మీ కొలతలు, షాపు సైజు చార్ట్ చూసి ఏ సైజు సరిపోతుందో ASKODOX చెబుతుంది.',
    'అవును అంటే అదే, సరిచెయ్యి అంటే మొత్తం చార్ట్ చూపిస్తాం, లేదా కాదు.',
  ]),
  '/shops/:id/compare': _H('Compare items', 'పోల్చి చూడండి', [
    'Tick 2 or 3 items and tap Compare.',
    'Their specs come side by side; the lines that differ are coloured.',
  ], [
    '2 లేదా 3 వస్తువులు ఎంచుకుని పోల్చు నొక్కండి.',
    'వివరాలు పక్కపక్కన వస్తాయి; తేడా ఉన్న లైన్లు రంగులో ఉంటాయి.',
  ]),
  '/shops/:id/exchange': _H('Exchange your old item', 'పాతది ఇచ్చి కొత్తది', [
    'Type the model and add photos of the old phone or item.',
    'Answer four quick questions (switches on, screen, body, battery).',
    'You see a rough price from the shop\'s own table; the shop then sends its price for you to say yes or no.',
  ], [
    'మోడల్ రాసి పాత ఫోన్ / వస్తువు ఫోటోలు పెట్టండి.',
    'నాలుగు ప్రశ్నలకు జవాబు (ఆన్ అవుతుందా, స్క్రీన్, బాడీ, బ్యాటరీ).',
    'షాపు పట్టిక ప్రకారం సుమారు ధర కనిపిస్తుంది; తర్వాత షాపు ధర పంపుతుంది, మీరు అవును / కాదు చెప్పండి.',
  ]),
  '/me/exchange': _H('My exchanges', 'నా మార్పిడులు', [
    "Your requests to exchange old items, and the shops' prices.",
    'Answer yes, change or no. The price is taken off your new bill at the shop; no money moves here.',
  ], [
    'మీ పాత వస్తువు మార్పిడి అడిగినవి, షాపుల ధరలు.',
    'అవును / సరిచెయ్యి / కాదు చెప్పండి. ఆ ధర షాపులో కొత్త బిల్లులో తగ్గిస్తారు; ఇక్కడ డబ్బు కదలదు.',
  ]),
  '/biz/:id/jobs/:job': _H('A service job', 'ఒక సర్వీస్ పని', [
    'See the customer\'s photos or file, then type the price (and warranty days) and send it.',
    'After they say yes: add a before photo when it comes in and an after photo when it is done.',
    'Move it along: received, working, ready, drop, delivered. For laundry the before photo counts the clothes.',
  ], [
    'కస్టమర్ ఫోటోలు / ఫైల్ చూసి ధర (వారంటీ రోజులు) రాసి పంపండి.',
    'అవును అన్నాక: వచ్చినప్పుడు ముందు ఫోటో, అయ్యాక తర్వాత ఫోటో పెట్టండి.',
    'ముందుకు జరపండి: చేరింది, పని, రెడీ, తీసుకెళ్తున్నారు, ఇచ్చేశాం. లాండ్రీకి ముందు ఫోటో బట్టలు లెక్కపెడుతుంది.',
  ]),
  '/biz/:id/size-charts': _H('Size charts', 'సైజు చార్ట్‌లు', [
    'Name the chart, list the measures (chest, length) and pick inches or cm.',
    'Type one line per size: S 38 27. Buyers then see which size fits them.',
  ], [
    'చార్ట్ పేరు, కొలతలు (chest, length), అంగుళాలా సెం.మీ.నా ఎంచుకోండి.',
    'ఒక్కో సైజుకి ఒక లైన్: S 38 27. కొనేవారికి ఏ సైజు సరిపోతుందో కనిపిస్తుంది.',
  ]),
  '/biz/:id/exchange': _H('Old item exchange', 'పాత వస్తువు మార్పిడి', [
    'Buyers\' old phones / items with photos and answers. Type your price and send; they say yes or no.',
    'In the price table, write what you give for a model in good shape; the app shows buyers a rough range.',
  ], [
    'కొనేవారి పాత ఫోన్లు / వస్తువులు ఫోటోలు, జవాబులతో. మీ ధర రాసి పంపండి; వాళ్ళు అవును / కాదు చెబుతారు.',
    'ధరల పట్టికలో మంచి స్థితిలోని మోడల్‌కి ఎంత ఇస్తారో రాయండి; యాప్ కొనేవారికి సుమారు ధర చూపిస్తుంది.',
  ]),
  '/me/monthly': _H('My monthly plans', 'నా నెలవారీ', [
    'Plans you pay every month (milk, tuition, gym, PG) and what is left to pay this month.',
  ], [
    'ప్రతి నెల కట్టేవి (పాలు, ట్యూషన్, జిమ్, PG), ఈ నెల ఇంకా ఎంత కట్టాలి.',
  ]),
  '/biz/:id/bookings': _H('Bookings', 'బుకింగ్స్', [
    'Pick the day on the chips (today and the next six days). Tap a booking: arrived, done, no show, cancelled, or UPI QR.',
    '"Add a booking" = 3 steps: what and when (the time, or nights for a room), who (name, phone, people), done.',
    'What can be booked (rooms by day, chairs / OP by time, how many people, the price) is in the top ⋮.',
  ], [
    'చిప్స్ మీద రోజు ఎంచుకోండి (ఈ రోజు, తర్వాతి ఆరు రోజులు). బుకింగ్ నొక్కండి: వచ్చారు, అయిపోయింది, రాలేదు, రద్దు, లేదా UPI QR.',
    '"బుకింగ్ చేయి" = 3 స్టెప్స్: ఏది, ఎప్పుడు (సమయం, రూమ్ అయితే రాత్రులు), ఎవరికి (పేరు, ఫోన్, ఎంత మంది), అయింది.',
    'బుక్ చేసేవి (రూమ్‌లు రోజుల ప్రకారం, కుర్చీలు / OP సమయం ప్రకారం, ఎంత మంది, ధర) పైన ⋮ లో.',
  ]),
  '/biz/:id/jobs': _H('Job cards', 'జాబ్ కార్డ్స్', [
    'Chips: open, delivered, cancelled. "New job" = 3 steps: what came in (what to do, ready by), the estimate and any',
    'advance, done (you get a token number). Tap a job: its details, advance and balance, Working / Ready / Delivered,',
    'or UPI QR to take the balance (money goes to the owner\'s UPI).',
  ], [
    'చిప్స్: జరుగుతున్నవి, ఇచ్చేశాం, రద్దు. "కొత్త జాబ్" = 3 స్టెప్స్: ఏం వచ్చింది (ఏం చేయాలి, ఎప్పటికి రెడీ), అంచనా, అడ్వాన్స్',
    'ఉంటే, అయింది (టోకెన్ నంబర్ వస్తుంది). జాబ్ నొక్కండి: వివరాలు, అడ్వాన్స్, మిగతా, పని జరుగుతోంది / రెడీ / ఇచ్చేశాం,',
    'లేదా మిగతా డబ్బు కోసం UPI QR (డబ్బు ఓనర్ UPI కే).',
  ]),
  '/biz/:id/monthly': _H('Monthly members', 'నెలవారీ సభ్యులు', [
    'The big number is what is still to come this month. Tap who paid, type how much, done (UPI QR and WhatsApp reminder there).',
    '"Add a member" = which plan (or a new plan with its monthly price), who and the pay day, done.',
    'Tap a paid or paused member (or "Let this month go / pause") to let a month go, pause, start again or stop for good — each asks yes / change / no.',
  ], [
    'పెద్ద నంబర్ = ఈ నెల ఇంకా రావాల్సింది. ఎవరు కట్టారో నొక్కండి, ఎంతో రాయండి, అయింది (అక్కడే UPI QR, WhatsApp గుర్తు).',
    '"సభ్యుడిని చేర్చు" = ఏ ప్లాన్ (లేదా నెల ధరతో కొత్త ప్లాన్), ఎవరు, కట్టే తేదీ, అయింది.',
    'కట్టిన / విరామంలో ఉన్న సభ్యుడిని నొక్కండి (లేదా "ఈ నెల వదిలేయి / విరామం"): నెల వదిలేయడం, కొన్నాళ్లు విరామం, మళ్ళీ మొదలు, పూర్తిగా ముగించడం — ప్రతిదానికీ అవును / సరిచెయ్యి / కాదు.',
  ]),
  '/shops/:id': _H('Shop page', 'షాప్ పేజీ', [
    'Photos, rating, hours, address and the shop\'s own Instagram / Facebook / YouTube links.',
    'Follow to get the shop\'s news in ASKODOX. Following on other apps you tap there yourself.',
    'Items show stars only. After you have bought here you can write one review of the shop with up to 3 photos; the owner can reply.',
  ], [
    'ఫోటోలు, రేటింగ్, సమయం, అడ్రస్, షాప్ వాళ్ళ ఇన్‌స్టాగ్రామ్ / ఫేస్‌బుక్ / యూట్యూబ్ లింకులు.',
    'ఫాలో నొక్కితే షాప్ వార్తలు ASKODOX లో వస్తాయి. ఇతర యాప్‌లలో ఫాలో మీరే అక్కడ నొక్కాలి.',
    'ఐటమ్స్‌కి నక్షత్రాలు మాత్రమే. ఇక్కడ కొన్న తర్వాత షాప్ గురించి ఒక రివ్యూ (3 ఫోటోల వరకు) రాయవచ్చు; ఓనర్ జవాబు ఇవ్వవచ్చు.',
  ]),
  '/desk/:id': _H('Incoming orders', 'వచ్చిన ఆర్డర్లు', [
    'The number on top is new orders waiting for you; new ones come first in the list.',
    'A new order: tap the minutes (5, 10, 15 ...). That accepts it and the customer knows when. Then one button on the same row: Ready, Given + cash, Served, Delivered. Tap the order itself to reject it or see more.',
    'Bill it with cash, UPI, later, or part / card (the rest stays as balance). Some items not there? "Some are not there" turns them off and tells the customer. Delivery orders ask who will take it (or type a name); Open in Maps and Call are on the order. Table requests show on top.',
    'New order opens the counter bill; Menu, Sales, QR and alerts are in the three-dot menu.',
  ], [
    'పైన ఉన్న సంఖ్య మీ కోసం వేచి ఉన్న కొత్త ఆర్డర్లు; కొత్తవి లిస్ట్‌లో ముందు ఉంటాయి.',
    'కొత్త ఆర్డర్‌కి నిమిషాలు నొక్కండి (5, 10, 15…). ఒప్పుకున్నట్టే, ఎప్పుడు రెడీనో కస్టమర్‌కి తెలుస్తుంది. తర్వాత అదే వరుసలో ఒక్క బటన్: రెడీ, ఇచ్చాను + క్యాష్, వడ్డించాను, డెలివరీ అయింది. వద్దు అనడానికి, వివరాలకి ఆర్డర్ మీద నొక్కండి.',
    'క్యాష్, UPI, తర్వాత, లేదా కొంత / కార్డ్ అని బిల్లు చేయండి (మిగిలింది బాకీ). కొన్ని ఐటమ్స్ లేవా? "కొన్ని లేవు" నొక్కి తీసేయండి, కస్టమర్‌కి చెబుతాం. డెలివరీకి ఎవరు తీసుకెళ్తారో అడుగుతుంది (పేరు రాయొచ్చు); మ్యాప్, కాల్ ఆర్డర్ మీదే. టేబుల్ దగ్గర అడిగినవి పైన కనిపిస్తాయి.',
    'కొత్త ఆర్డర్ కౌంటర్ బిల్లు తెరుస్తుంది; మెనూ, అమ్మకాలు, QR, అలర్ట్స్ మూడు చుక్కల మెనూలో ఉన్నాయి.',
  ]),
  '/desk/:id/menu': _H('Menu', 'మెనూ', [
    'The number on top is how many items are on your menu. Tap an item: finished for today (comes back tomorrow), today only, change name or price, section / veg mark / photo, remove.',
    'Fastest: hold the mic and say "tea 10, coffee 15", "tea 12" (a new rate) or "samosa is over today", then let go. It is done, with 5 seconds to change or cancel.',
    'The button adds items: type them with prices (Idli 30), or take a menu photo, a shelf photo, a shop video or your website link. Check the list, then Save.',
    'AI sections and veg / non-veg are in the three-dots menu.',
  ], [
    'పైన ఉన్న సంఖ్య మీ మెనూలో ఎన్ని ఐటమ్స్ ఉన్నాయో. ఐటమ్ నొక్కండి: ఈ రోజు అయిపోయింది (రేపు మళ్ళీ వస్తుంది), ఈ రోజు మాత్రమే, పేరు / రేటు మార్చు, విభాగం / వెజ్ గుర్తు / ఫోటో, తీసేయి.',
    'అన్నిటికన్నా వేగం: మైక్ పట్టుకుని "టీ 10, కాఫీ 15", "టీ 12" (కొత్త రేటు) లేదా "సమోసా ఈరోజు లేదు" అని వేలు తీయండి. అయిపోతుంది, మార్చడానికి 5 సెకన్లు ఉంటుంది.',
    'బటన్ ఐటమ్స్ చేరుస్తుంది: రేటుతో రాయండి (ఇడ్లీ 30), లేదా మెనూ ఫోటో, షెల్ఫ్ ఫోటో, షాప్ వీడియో, మీ వెబ్‌సైట్ లింక్. లిస్ట్ చూసి సేవ్.',
    'AI తో విభాగాలు, వెజ్ / నాన్-వెజ్ మూడు చుక్కల మెనూలో ఉన్నాయి.',
  ]),
  '/desk/:id/settings': _H('Order alerts', 'ఆర్డర్ అలర్ట్స్', [
    'Four steps of an order (new, kitchen, ready, delivery): tap one and choose who is told. Nobody chosen = the people of that role.',
    'The big button opens Staff, where you add people with a phone number and a role.',
    'When you get the money: on arrival, or first. With first, the customer pays to your UPI after you accept, then you start; the customer sees this before ordering.',
    'The menu (three dots) has what a table can ask for (water, gravy, the bill) and your welcome and thank-you words.',
  ], [
    'ఆర్డర్ నాలుగు స్టెప్స్ (కొత్త, వంటగది, సిద్ధం, డెలివరీ): ఒకటి నొక్కి ఎవరికి చెప్పాలో ఎంచుకోండి. ఎవరినీ ఎంచుకోకపోతే ఆ పాత్ర ఉన్నవాళ్ళకి.',
    'పెద్ద బటన్ సిబ్బంది పేజీ తెరుస్తుంది; అక్కడ ఫోన్ నంబర్, పాత్రతో మనుషులను చేర్చండి.',
    'డబ్బు ఎప్పుడు: అందినప్పుడే, లేదా ముందే. ముందే అంటే మీరు ఒప్పుకున్నాక కస్టమర్ మీ UPI కి కడతారు, తర్వాత మీరు మొదలుపెడతారు; కస్టమర్‌కి ఆర్డర్ ముందే కనిపిస్తుంది.',
    'మూడు చుక్కల మెనూలో టేబుల్ దగ్గర అడిగేవి (నీళ్లు, గ్రేవీ, బిల్), స్వాగతం / ధన్యవాదాల మాటలు ఉన్నాయి.',
  ]),
  '/desk/:id/sales': _H('Sales', 'అమ్మకాలు', [
    'The number on top is the sales of today, this week or this month ("Change period"); below: returns / cancelled, how it was paid, best sellers, day by day (week / month) and the latest bills (tap one to open the bill).',
    'All numbers come from the bills you made. Cancelled bills are not counted.',
  ], [
    'పైన నంబర్ ఈరోజు / ఈ వారం / ఈ నెల అమ్మకం ("కాలం మార్చు"); కింద రిటర్న్ / రద్దు, ఎలా చెల్లించారు, ఎక్కువ అమ్మినవి, రోజు వారీ (వారం / నెల), ఇటీవలి బిల్లులు (నొక్కితే ఆ బిల్లు).',
    'అన్ని లెక్కలు మీరు చేసిన బిల్లుల నుంచే. రద్దు చేసిన బిల్లులు లెక్కలో లేవు.',
  ]),
  '/desk/:id/qr': _H('Shop / table QR', 'షాప్ / టేబుల్ QR', [
    'The shop QR is on top; tap a table to see its own QR. Print them and stick one on each table and one at the shop door.',
    'The big button sends the order code to your customers on WhatsApp. More tables and Copy are in the menu ⋮.',
  ], [
    'పైన షాప్ QR; టేబుల్ నొక్కితే దాని QR. ప్రింట్ చేసి ప్రతి టేబుల్ మీద, షాప్ గుమ్మం దగ్గర అతికించండి.',
    'పెద్ద బటన్ ఆర్డర్ కోడ్‌ని కస్టమర్లకు WhatsApp లో పంపుతుంది. ఇంకా టేబుల్స్, కాపీ ⋮ మెనూలో.',
  ]),
  '/pos/:id/stock-setup': _H('Stock setup', 'స్టాక్ సెటప్', [
    'Step 1: choose the item and write (or say) the stock you have now.',
    'Step 2: choose per kg (shop) or recipe (hotel) and write your own selling rate.',
    'Step 3: set your closing time. These are your own entries; change them any time.',
  ], [
    '1వ స్టెప్: ఐటమ్ ఎంచుకోండి, ఇప్పుడు ఉన్న స్టాక్ రాయండి లేదా చెప్పండి.',
    '2వ స్టెప్: కేజీ రేటు (షాప్) లేదా రెసిపీ (హోటల్) ఎంచుకుని, మీ స్వంత అమ్మకం రేటు రాయండి.',
    '3వ స్టెప్: క్లోజింగ్ టైమ్ పెట్టండి. ఇవి మీ సొంత ఎంట్రీలు, ఎప్పుడైనా మార్చుకోవచ్చు.',
  ]),
  '/me/interview': _H('About you', 'మీ గురించి', [
    'Answer a few questions by voice, typing or a tap: what you do, your shop, staff, your day, vehicle and family.',
    'The strip on top shows what is being filled for Me and My Business. "Enough, show" shows what was built.',
    'Tap ✕ on anything you do not want, then Yes saves it all. Change = change something; No = later.',
  ], [
    'మాటతో, టైప్ చేసి లేదా ఒక టచ్‌తో చెప్పండి: మీరు ఏం చేస్తారు, షాప్, పనివాళ్ళు, మీ రోజు, బైక్, కుటుంబం.',
    'పైన పట్టీలో నేను, నా బిజినెస్ కోసం ఏమి నిండుతోందో కనిపిస్తుంది. "చాలు, చూపించు" అంటే తయారైనది చూపిస్తుంది.',
    'వద్దనిదాని మీద ✕ నొక్కండి, తర్వాత "అవును" అంటే అన్నీ సేవ్. "సరిచెయ్యి" = మార్చండి; "కాదు" = తర్వాత.',
  ]),
  '/me/auto-setup': _H('Shop setup', 'షాప్ సెటప్', [
    'Say your shop\'s name, or take a photo of the name board. Nothing to type.',
    'ASKODOX fills the kind of shop, description, hours, place and State, and shows one preview.',
    'Tap the mic beside any line to change it, then say Yes. Anything filled can be undone with one tap.',
  ], [
    'మీ షాప్ పేరు చెప్పండి, లేదా బోర్డ్ ఫోటో తీయండి. టైప్ చేయక్కర్లేదు.',
    'షాప్ రకం, వివరణ, సమయం, చోటు, రాష్ట్రం ASKODOX నింపి ఒకేచోట ముందుగా చూపిస్తుంది.',
    'ఏ లైన్ మార్చాలన్నా పక్కన మైక్ నొక్కి చెప్పండి, తర్వాత అవును. నింపినవి ఒక్క నొక్కుతో వెనక్కి తీసుకోవచ్చు.',
  ]),
  '/skills': _H('My auto jobs', 'నా ఆటో పనులు', [
    'Tell ASKODOX a job once and it does it by itself every day or when you ask: reminders, prices, lists.',
    'Tap an example (or say your own job in the mic); you see what it will do and say yes, change or no.',
    'Every auto job has its on / off switch here; "Ready for everyone" ones start with one tap.',
  ], [
    'ఒక్కసారి చెప్పిన పని ASKODOX రోజూ లేదా మీరు అడిగినప్పుడు తనే చేస్తుంది: గుర్తు చేయడం, ధరలు చెప్పడం, లిస్టులు.',
    'ఒక ఉదాహరణ నొక్కండి (లేదా మైక్‌లో మీ పని చెప్పండి); ఏం చేస్తుందో చూసి అవును / సరిచెయ్యి / కాదు చెప్పండి.',
    'ప్రతి ఆటో పనికి ఇక్కడ ఆన్ / ఆఫ్ ఉంటుంది; "అందరికీ రెడీ" ఉన్నవి ఒక్క నొక్కుతో మొదలవుతాయి.',
  ]),
  '/skills/:id': _H('Skill', 'Skill', [
    'This is what ASKODOX made for you, step by step, from the skill itself.',
    'Yes = it starts now. Change = say what to change, or see the next guess. No = not now, nothing lost.',
    'It never pays, never asks for an OTP and never sends a message by itself; a message is only a draft for you.',
  ], [
    'ASKODOX మీ కోసం తయారు చేసింది ఇదే, ఒక్కో అడుగుగా.',
    'అవును = ఇప్పుడే మొదలవుతుంది. సరిచెయ్యి = ఏం మార్చాలో చెప్పండి, లేదా తర్వాతి అంచనా చూడండి. కాదు = ఇప్పుడు వద్దు, ఏదీ పోదు.',
    'ఇది ఎప్పుడూ డబ్బు కట్టదు, OTP అడగదు, తానే మెసేజ్ పంపదు; మెసేజ్ మీ కోసం డ్రాఫ్ట్ మాత్రమే.',
  ]),
  '/meeting': _H('Today\'s meeting', 'ఈ రోజు మీటింగ్', [
    'Your agents (orders, bills, family list, usual order) say what happened and what is waiting.',
    'Each one asks ONE question: Yes opens the page where it is ready; No hides it for today.',
    'Tap the mic and tell any agent a new job; ASKODOX does it in the chat and asks you to confirm.',
  ], [
    'మీ ఏజెంట్లు (ఆర్డర్లు, బిల్లులు, ఫ్యామిలీ లిస్ట్, మామూలు ఆర్డర్) ఏమైందో, ఏం మిగిలిందో చెబుతాయి.',
    'ప్రతి ఏజెంట్ ఒకే ప్రశ్న అడుగుతుంది: అవును = అది సిద్ధంగా ఉన్న పేజీ తెరుచుకుంటుంది; వద్దు = ఈ రోజుకి దాచేస్తుంది.',
    'మైక్ నొక్కి ఏ ఏజెంట్‌కైనా కొత్త పని చెప్పండి; ASKODOX చాట్‌లో చేసి, సరేనా అని మిమ్మల్ని అడుగుతుంది.',
  ]),
  '/pos/:id/meeting': _H('Today\'s meeting', 'ఈ రోజు మీటింగ్', [
    'The shop\'s agents (accounts, stock, marketing, orders, staff) report from your own bills, baaki, stock and staff.',
    'Each asks ONE question: Yes opens the page where that step is ready to approve; nothing is sent from here.',
    'Staff see only their own work. Tap the mic to give a new job; it goes to the chat.',
  ], [
    'షాప్ ఏజెంట్లు (బాకీ, స్టాక్, మార్కెటింగ్, ఆర్డర్లు, స్టాఫ్) మీ సొంత బిల్లులు, బాకీ, స్టాక్, స్టాఫ్ నుంచి చెబుతాయి.',
    'ప్రతి ఏజెంట్ ఒకే ప్రశ్న అడుగుతుంది: అవును = ఆ పని సిద్ధంగా ఉన్న పేజీ; ఇక్కడి నుంచి ఏదీ పంపదు.',
    'స్టాఫ్‌కి వాళ్ళ పనే కనిపిస్తుంది. కొత్త పని మైక్‌లో చెప్పండి; అది చాట్‌కి వెళ్తుంది.',
  ]),
  '/reels/auto': _H('Auto reels', 'ఆటో రీల్స్', [
    'Say when and which reel you want, for example: every Monday at 6 pm, a new items reel.',
    "ASKODOX makes the reel from your shop's own items and prices (or your photos) before the time you set.",
    "You watch it and say yes: your phone's share menu opens (WhatsApp status etc.); change = fix this reel, no = drop it.",
  ], [
    'ఎప్పుడు, ఏ రీల్ కావాలో చెప్పండి, ఉదాహరణకు: ప్రతి సోమవారం సాయంత్రం 6 కి కొత్త ఐటమ్స్ రీల్.',
    'ఆ టైమ్‌కి ముందే మీ షాప్ ఐటమ్స్, ధరలతో (లేదా మీ ఫోటోలతో) రీల్ తయారవుతుంది.',
    'చూసి అవును అంటే మీ WhatsApp స్టేటస్ లాంటి షేర్ తెరుచుకుంటుంది; సరిచెయ్యి = ఈ రీల్ మార్చండి, కాదు = ఈ రీల్ వద్దు.',
  ]),
  '/me/payments/notice': _H('Notification', 'నోటిఫికేషన్', [
    'The payment notification you tapped: how much, whose, and the message it was read from.',
    'A bill or a reminder asks "already paid?": yes = no more reminders, change = fix the date or amount, no = reminded again on the day.',
  ], [
    'మీరు నొక్కిన పేమెంట్ నోటిఫికేషన్ ఇదే: ఎంత, ఎవరిది, ఏ మెసేజ్ నుంచి చదివామో ఉంటుంది.',
    'బిల్లు లేదా గుర్తు అయితే "కట్టేశారా?" అని అడుగుతుంది: అవును = ఇక గుర్తు చేయను, సరిచెయ్యి = తేదీ / మొత్తం మార్చండి, కాదు = ఆ రోజు మళ్ళీ గుర్తు చేస్తాను.',
  ]),
  '/me/payments/mail': _H('ASKODOX payment mail', 'ASKODOX payment mail', [
    'Your own ASKODOX mail address (a random name, not your number). Bank mails sent here are matched with the SMS and the notification: one payment is said once.',
    'Say yes, pick your banks, then follow the Gmail steps: add the address, ASKODOX confirms it after your yes, then a filter sends ONLY bank mails.',
    'A mail without the bank\'s signature is never counted; it is shown as fake and you can block its sender.',
  ], [
    'మీ సొంత ASKODOX మెయిల్ అడ్రస్ (ఏదో ఒక పేరు, మీ నంబర్ కాదు). ఇక్కడికి వచ్చిన బ్యాంక్ మెయిల్స్‌ని SMS, నోటిఫికేషన్‌తో కలిపి చూస్తాను: ఒక పేమెంట్ ఒక్కసారే చెబుతాను.',
    'అవును అనండి, మీ బ్యాంకులు ఎంచుకోండి, Gmail స్టెప్స్ చేయండి: అడ్రస్ చేర్చండి, మీ అవును తర్వాత ASKODOX ఓకే చేస్తుంది, తర్వాత ఫిల్టర్ బ్యాంక్ మెయిల్స్ మాత్రమే పంపుతుంది.',
    'బ్యాంక్ సంతకం లేని మెయిల్‌ని డబ్బుగా లెక్కించను; నకిలీ అని చూపిస్తాను, పంపినవారిని బ్లాక్ చేయవచ్చు.',
  ]),
  '/phone-os': _H('ASKODOX phone setup', 'ASKODOX phone setup', [
    'One-time setup: each row says what it is for. Say yes and ASKODOX opens the phone\'s own page; you only press Allow there.',
    'Default assistant: then your phone\'s assistant gesture opens ASKODOX from any app, already listening.',
    'The ASKODOX home screen is your choice and can be turned off any time. Say "Hey Asko" while ASKODOX is open.',
  ], [
    'ఒక్కసారే సెటప్: ప్రతి వరుస ఎందుకో చెబుతుంది. అవును అంటే ASKODOX ఫోన్ సొంత పేజీ తెరుస్తుంది; అక్కడ Allow మాత్రమే నొక్కండి.',
    'Default assistant: తర్వాత ఫోన్ అసిస్టెంట్ గెస్చర్‌తో ఏ యాప్‌లో ఉన్నా ASKODOX వింటూ వస్తుంది.',
    'ASKODOX హోమ్ స్క్రీన్ మీ ఇష్టం, ఎప్పుడైనా ఆఫ్ చేయవచ్చు. ASKODOX తెరిచి ఉన్నప్పుడు "Hey Asko" అనండి.',
  ]),
  '/launcher': _H('ASKODOX home screen', 'ASKODOX home screen', [
    'Your phone\'s home screen, by ASKODOX: today\'s brief, your usual apps, all apps and a big Ask button.',
    'Turn it off any time from "ASKODOX home screen settings".',
  ], [
    'ASKODOX చేసిన మీ ఫోన్ హోమ్ స్క్రీన్: ఈరోజు ముఖ్య విషయాలు, మీ మామూలు యాప్స్, అన్ని యాప్స్, పెద్ద "అడగండి" బటన్.',
    '"ASKODOX home screen settings" నుంచి ఎప్పుడైనా ఆఫ్ చేయవచ్చు.',
  ]),
  '/write-for-app': _H('Write for another app', 'వేరే యాప్‌కి రాసి ఇవ్వడం', [
    'Opened by the ASKODOX bubble. Say what to write; ASKODOX writes the message.',
    'Then "Copy and go back" (long-press the box there and tap Paste), or WhatsApp / SMS: the message is filled in, you press Send.',
    'ASKODOX never sends it by itself.',
  ], [
    'ASKODOX బుడగ నుంచి వస్తుంది. ఏం రాయాలో చెప్పండి; ASKODOX మెసేజ్ రాస్తుంది.',
    'తర్వాత "Copy చేసి వెనక్కి" (అక్కడ బాక్స్‌ని నొక్కి పట్టుకుని Paste), లేదా WhatsApp / SMS: మెసేజ్ నింపి ఉంటుంది, మీరు పంపు నొక్కండి.',
    'ASKODOX తనంతట తాను ఎప్పుడూ పంపదు.',
  ]),
  '/mentor': _H('ASKODOX Mentor', 'ASKODOX మెంటార్', [
    'Pick a side (my business, start a business, work / jobs, my money) and tap a topic, or ask in the bar below.',
    'The mentor reads your own numbers and gives a few lines of advice with ONE ready setup.',
    'Say yes to open the setup, change to see other ways, no to close it. Nothing is sent or paid from here.',
  ], [
    'ఒక వైపు ఎంచుకోండి (నా బిజినెస్, కొత్త బిజినెస్, పని / ఉద్యోగం, నా డబ్బు), ఒక టాపిక్ నొక్కండి, లేదా కింద బార్‌లో అడగండి.',
    'మెంటార్ మీ సొంత లెక్కలు చూసి కొన్ని లైన్లలో సలహా, దానికి ఒక రెడీ సెటప్ ఇస్తుంది.',
    'అవును = సెటప్ తెరుచుకుంటుంది, సరిచెయ్యి = వేరే దారులు, కాదు = మూసేస్తుంది. ఇక్కడి నుంచి ఏదీ పంపదు, డబ్బు కట్టదు.',
  ]),
  '/pos/:id/mentor': _H('ASKODOX Mentor', 'ASKODOX మెంటార్', [
    'Advice for THIS shop from its own week: sales, baaki, stock, orders and staff.',
    'Tap a topic (this week\'s review, more sales, prices, dues, staff) or ask in the bar below.',
    'Each answer ends with ONE ready setup: yes opens it, change shows other ways, no closes it.',
  ], [
    'ఈ షాప్ సొంత వారం లెక్కలు (అమ్మకాలు, బాకీ, స్టాక్, ఆర్డర్లు, స్టాఫ్) చూసి సలహా.',
    'ఒక టాపిక్ నొక్కండి (ఈ వారం రివ్యూ, అమ్మకాలు, ధరలు, బాకీలు, స్టాఫ్) లేదా కింద బార్‌లో అడగండి.',
    'ప్రతి జవాబు చివర ఒక రెడీ సెటప్: అవును = తెరుచుకుంటుంది, సరిచెయ్యి = వేరే దారులు, కాదు = మూసేస్తుంది.',
  ]),
  '/pos/:id/desk-phone': _H('ASKODOX Desk', 'ASKODOX డెస్క్', [
    'Keep this phone or tablet on the entrance desk. Customers tap, talk or pick items; the order reaches your counter with a token.',
    'They pay by your own UPI QR shown here, or cash at the counter. The money never comes to ASKODOX.',
    'Tap the lock and set a PIN once; long-press ⋮ and type the PIN to take the phone out of desk mode.',
  ], [
    'ఈ ఫోన్ / ట్యాబ్లెట్‌ని ఎంట్రన్స్ డెస్క్ మీద పెట్టండి. కస్టమర్ నొక్కి, మాట్లాడి ఐటమ్స్ ఎంచుకుంటారు; టోకెన్‌తో ఆర్డర్ మీ కౌంటర్‌కి వస్తుంది.',
    'ఇక్కడ చూపించే మీ సొంత UPI QR తో కడతారు, లేదా కౌంటర్‌లో క్యాష్. డబ్బు ASKODOX కి రాదు.',
    'లాక్ నొక్కి ఒక్కసారి PIN పెట్టండి; ఫోన్ బయటికి తీయాలంటే ⋮ ని నొక్కి పట్టి PIN రాయండి.',
  ]),
  '/pos/:id/camera': _H('Camera', 'కెమెరా', [
    'Tap "Turn the camera on" and point this phone at your shop. I tell you what I see, you say yes or no, then you tell me what to watch. You can also say it on the mic below. What it caught is listed here.',
    'For a camera that stays in the shop all day: open "CCTV, an old phone, the report". Step 1: tap Start; I watch for a few days and give one report. Not needed? Tap "Not needed".',
    'Step 2, with that part open: say on the mic below what the camera should do, for example "tell me when people wait at the counter". Yes, then choose this phone, an old phone or CCTV / DVR.',
    'Moments: what happened comes as small pictures with the time. Tap one to play it. They stay on the phone that watches.',
    'How to put a camera that stays: higher than a hand can reach, two cameras seeing each other, the wire in a pipe, the recorder locked away, a battery (UPS) for power cuts. If a camera is covered or turned, the phone that watches tells you.',
  ], [
    '"కెమెరా ఆన్ చెయ్యి" నొక్కి, ఈ ఫోన్‌ని షాప్ వైపు పెట్టండి. ఏం కనిపిస్తుందో నేను చెప్తాను, మీరు అవును, కాదు అనండి, తర్వాత ఏం చూడాలో చెప్పండి. కింద మైక్‌లో కూడా చెప్పొచ్చు. పట్టుకున్నవి ఇక్కడే కనిపిస్తాయి.',
    'షాప్‌లోనే ఉండి రోజంతా చూసే కెమెరా కావాలంటే "CCTV, పాత ఫోన్, రిపోర్ట్" తెరవండి. స్టెప్ 1: మొదలుపెట్టు నొక్కండి, కొన్ని రోజులు చూసి ఒక రిపోర్ట్ ఇస్తాను. వద్దంటే "అవసరం లేదు" నొక్కండి.',
    'స్టెప్ 2, ఆ భాగం తెరిచాక: కెమెరా ఏం చేయాలో కింద మైక్‌లో చెప్పండి, ఉదా: "కౌంటర్ దగ్గర జనం వేచి ఉంటే చెప్పు". అవును అని, ఈ ఫోన్, పాత ఫోన్ లేదా CCTV / DVR ఎంచుకోండి.',
    'మూమెంట్స్: అక్కడ జరిగినవి టైమ్‌తో చిన్న బొమ్మలుగా వస్తాయి. నొక్కితే ఆడుతుంది. అవి చూస్తున్న ఫోన్‌లోనే ఉంటాయి.',
    'షాప్‌లోనే ఉండే కెమెరా: చేతికి అందనంత ఎత్తులో, రెండు కెమెరాలు ఒకదాన్ని ఒకటి చూసేలా, వైర్ పైపులో, రికార్డర్ తాళం వేసిన చోట, కరెంట్ పోతే బ్యాటరీ (UPS). కెమెరాకి అడ్డం వచ్చినా, ఎవరైనా తిప్పినా చూస్తున్న ఫోన్ చెప్తుంది.',
  ]),
  '/pos/:id/cameras': _H('Shop cameras · AI', 'షాప్ కెమెరాలు · AI', [
    'Add each camera and what it looks at: the door, racks (type the rack names) or the counter.',
    'On a spare phone on the shop Wi-Fi, type the DVR address and password (kept only on that phone) and tap Read.',
    'Today shows the busy hour beside your bills and racks that looked empty. No faces identified, no video kept.',
  ], [
    'ప్రతి కెమెరా ఏం చూస్తుందో కలపండి: దారి, ర్యాక్స్ (ర్యాక్ పేర్లు రాయండి) లేదా కౌంటర్.',
    'షాప్ Wi-Fi లో ఉన్న పాత ఫోన్‌లో DVR అడ్రస్, పాస్‌వర్డ్ రాసి (ఆ ఫోన్‌లోనే ఉంటాయి) చదువు నొక్కండి.',
    'ఈ రోజు: బిల్లుల పక్కన రద్దీ గంట, ఖాళీగా కనిపించిన ర్యాక్స్. ముఖాలు గుర్తించం, వీడియో ఉంచం.',
  ]),
  '/pos/:id/camera-jobs': _H('Camera jobs', 'కెమెరా పనులు', [
    'Owner / manager: the page suggests who gets which camera job (billing counter, goods in, filling racks). Agree and the work goes to their phones. You can also pick other people.',
    'Staff: your work comes as an alert. Tap "On my way", then "Done". For racks and the DVR counter the camera marks it done by itself.',
    'A phone camera alone is enough for the counter alert: set the counter spot and the staff spot in camera eyes. No face, no name, no picture is kept.',
    'Owner / manager: "Today\'s camera team" shows each camera like a helper with whole-shop numbers, and asks one question at a time (for example goods came, no supplier bill yet).',
  ], [
    'యజమాని / మేనేజర్: ఎవరికి ఏ కెమెరా పని (బిల్లు కౌంటర్, సరుకు దించడం, ర్యాక్ నింపడం) అనేది పేజీ సూచిస్తుంది. ఒప్పుకుంటే పని వాళ్ళ ఫోన్‌కు వెళ్తుంది. వేరే వాళ్ళని కూడా ఎంచుకోవచ్చు.',
    'స్టాఫ్: మీ పని అలర్ట్‌గా వస్తుంది. "వెళ్తున్నా", తర్వాత "అయింది" నొక్కండి. ర్యాక్, DVR కౌంటర్ పనిని కెమెరానే చూసి అయింది పెడుతుంది.',
    'కౌంటర్ అలర్ట్‌కు ఫోన్ కెమెరా ఒక్కటి చాలు: కెమెరా కళ్ళలో కౌంటర్ చోటు, స్టాఫ్ చోటు పెట్టండి. ముఖం, పేరు, ఫోటో ఏదీ దాచం.',
    'యజమాని / మేనేజర్: "ఈ రోజు కెమెరా టీమ్" ప్రతి కెమెరాను ఒక సహాయకుడిలా షాప్ మొత్తం లెక్కలతో చూపిస్తుంది, ఒక్కో ప్రశ్న అడుగుతుంది (ఉదా: సరుకు వచ్చింది, సప్లయర్ బిల్లు ఇంకా లేదు).',
  ]),
  '/pos/:id/camera-trial': _H('Camera trial', 'కెమెరా ట్రయల్', [
    'Say yes only if you want it: for 2-3 days ASKODOX counts people, empty racks and bills from your phone camera or your CCTV. No face is identified; only up to 8 small pictures of busy or empty-rack moments are kept, with faces and writing blurred, for you and managers, deleted after 30 days.',
    'When the days are over you get a report with graphs and the monthly cost (if it is not decided yet, the report says so).',
    'Pick a plan and the setup steps come. If you do not want it, what the trial added is deleted.',
  ], [
    'మీకు కావాలంటేనే అవును అనండి: 2-3 రోజులు మీ ఫోన్ కెమెరా లేదా CCTV నుంచి ASKODOX మనుషులు, ఖాళీ ర్యాక్‌లు, బిల్లులు లెక్కిస్తుంది. ఎవరి ముఖమూ గుర్తించం; రద్దీ / ఖాళీ ర్యాక్ సమయాల చిన్న ఫోటోలు 8 వరకు మాత్రమే, ముఖాలు, రాతలు మసకబారి, మీకు, మేనేజర్లకు మాత్రమే, 30 రోజులకు తొలగిస్తాం.',
    'రోజులు అయ్యాక గ్రాఫ్‌లతో రిపోర్ట్, నెల ఖర్చు వస్తాయి (ఇంకా నిర్ణయించకపోతే అదే చెబుతుంది).',
    'ప్లాన్ ఎంచుకుంటే సెటప్ స్టెప్స్ వస్తాయి. వద్దంటే ట్రయల్ కోసం కలిపినవి తొలగిస్తాం.',
  ]),
  '/pos/:id/camera-eyes': _H('Camera eyes', 'కెమెరా కళ్ళు', [
    'Unloading now? "Use my phone" records with your own phone. For a camera that watches all day, keep a phone at the shop. No CCTV? Place the phone where it sees the unloading and the scale (it tells you how). More old phones on the same Wi-Fi become more cameras; this phone keeps the recording. With a DVR: yes, password once, then yes / no to each camera\'s job.',
    'After you place the phone it says what it sees from there, what it can and cannot catch, and asks what you want to know. If another place is better it shows a drawing and tells you which way to move until it is right.',
    'Scan the QR on that phone from your own phone. Only the counts come to you, encrypted; photos, video and faces stay at the shop.',
    'Each delivery comes as one line: yes saves the lot on the yield page, change corrects the count (ASKODOX learns from it), no hides these lines.',
  ], [
    'ఇప్పుడు దింపుతున్నారా? "నా ఫోన్‌తో చూపిస్తాను" నొక్కండి. రోజంతా చూసే కెమెరాకి, షాప్‌లో ఉంచే ఫోన్‌లో: CCTV లేదా? దించే చోటు, కాటా కనిపించేలా ఫోన్ పెట్టండి (ఎలాగో అదే చెబుతుంది). అదే Wi-Fi లో ఇంకా పాత ఫోన్లు ఉంటే అవీ కెమెరాలు; రికార్డింగ్ ఈ ఫోన్‌లోనే. DVR ఉంటే: అవును, పాస్‌వర్డ్ ఒక్కసారి, ప్రతి కెమెరా పనికి అవును / కాదు.',
    'ఫోన్ పెట్టగానే అక్కడి నుంచి ఏం కనిపిస్తుందో, ఏం చూడగలదో, ఏం చూడలేదో చెప్పి, మీరు ఏం తెలుసుకోవాలో అడుగుతుంది. వేరే చోటు కావాలంటే బొమ్మలో చూపించి, సరిపోయేదాకా ఎటు జరపాలో చెప్తుంది.',
    'ఆ ఫోన్‌లోని QR ని మీ ఫోన్‌తో స్కాన్ చేయండి. లెక్కలు తాళం వేసి మీకు వస్తాయి; ఫోటో, వీడియో, ముఖాలు షాప్‌లోనే.',
    'ప్రతి సరుకు ఒక లైన్‌గా వస్తుంది: అవును = యీల్డ్ పేజీలో లాట్, సరిచెయ్యి = లెక్క నేర్పు, కాదు = ఈ లైన్లు వద్దు.',
  ]),
  '/pos/:id/unload-live': _H('Live camera', 'లైవ్ కెమెరా', [
    'The camera is on: hold it at your shop. It tells what it sees and marks each thing in red with a number: 1 scale, 2 cash box, 3 people. Say yes, or touch the wrong one and give its right name.',
    'Then it asks what to watch. Hold the button and say it in your own words: "write down every weight", "tell me when the cash box is opened", "is anybody waiting". It does that from then on, shows it on the picture and tells you.',
    'What it catches is written below with its time and a picture. These pictures stay on this phone only, for 7 days. Change alters what you asked it to watch; No stops it.',
    'For this, small pictures go to the AI; faces are blurred on this phone first, and no picture is kept there. A weight shown here is not a bill. Something very quick can be missed.',
    'The screen stays bright until nobody has touched it for 5 minutes; one touch brings the light back. Keep this page open and the phone on a charger.',
    'The small Video button records with sound into your phone gallery, and the camera goes on watching. The speaker button on the picture turns the voice off and on.',
    'Opened for unloading: for each trip tap the count, then the weight, then "Add the trip"; "Undo last" takes one back. "All unloaded": enter the rate and the lot is saved on Yield & rates.',
  ], [
    'కెమెరా ఆన్‌లో ఉంటుంది: షాప్ వైపు పెట్టండి. ఏం కనిపిస్తుందో చెప్పి, ప్రతిదానికీ ఎరుపు గుర్తు, నంబర్ వేస్తుంది: 1 కాటా, 2 గల్లా పెట్టె, 3 మనుషులు. సరైతే అవును అనండి; తప్పైతే దాన్ని తాకి, సరైన పేరు చెప్పండి.',
    'తర్వాత ఏం చూడమంటారో అడుగుతుంది. బటన్ నొక్కి పట్టుకుని మీ మాటల్లో చెప్పండి: "ప్రతి బరువు రాయి", "గల్లా పెట్టె తెరిస్తే చెప్పు", "ఎవరైనా ఎదురు చూస్తున్నారా". అప్పటి నుంచి అదే చూసి, ఫోటో మీద చూపించి, మీకు చెప్తుంది.',
    'పట్టుకున్న ప్రతిదీ టైమ్‌తో, ఫోటోతో కింద రాస్తుంది. ఆ ఫోటోలు ఈ ఫోన్‌లోనే 7 రోజులు ఉంటాయి. సరిచెయ్యి = చెప్పిన పని మార్చడం, కాదు = ఆ పని వద్దు.',
    'దీనికోసం చిన్న ఫోటోలు, ముఖాలు ఈ ఫోన్‌లోనే మసక చేసి, AI కి వెళ్తాయి; అక్కడ దాచదు. ఇక్కడ కనిపించే బరువు బిల్లు కాదు. చాలా వేగంగా జరిగింది ఒక్కోసారి తప్పిపోవచ్చు.',
    '5 నిమిషాలు ఎవరూ తాకకపోయేదాకా స్క్రీన్ వెలుగులోనే ఉంటుంది; ఒక్కసారి తాకితే మళ్ళీ వెలుగు వస్తుంది. ఈ పేజీ తెరిచే ఉంచండి, ఫోన్‌ని ఛార్జింగ్‌లో పెట్టండి.',
    'చిన్న "వీడియో" బటన్ శబ్దంతో వీడియో తీసి మీ ఫోన్ గ్యాలరీలో దాస్తుంది; కెమెరా చూడటం మాత్రం ఆగదు. ఫోటో మీద స్పీకర్ బటన్‌తో మాటలు వద్దనొచ్చు, మళ్ళీ తెప్పించొచ్చు.',
    'సరుకు దింపడానికి తెరిస్తే: ప్రతి ట్రిప్‌కి ఎన్ని, తర్వాత బరువు నొక్కి "ట్రిప్ చేర్చు" నొక్కండి; తప్పైతే "చివరిది తీసేయి". "దింపడం అయింది" నొక్కి రేటు నొక్కితే, యీల్డ్ & రేట్లు పేజీలో సేవ్ అవుతుంది.',
  ]),
  '/pos/:id/camera-work': _H('Do it with the camera', 'కెమెరాతో పని', [
    'Show a packet, shelf, menu board, a supplier bill, your own sale bill or hand slip, or a bill a customer brought back. Low light? Take it closer.',
    'ASKODOX says what it saw and what it will do: add items, fill in the purchase bill, bill the sale, or record the return. "Yes" does it, "Change" changes it, "No" leaves it.',
    'A shop video gives the items, then asks: a video with voice, without voice, or none. You share the video yourself.',
  ], [
    'ప్యాకెట్, షెల్ఫ్, మెనూ బోర్డు, సప్లయర్ బిల్లు, మన బిల్లు / చిట్టీ, లేదా కస్టమర్ తెచ్చిన బిల్లు కెమెరాకు చూపించండి. వెలుతురు తక్కువైతే దగ్గరగా తీయండి.',
    'ఏం కనిపించిందో, ఏం చేస్తానో ASKODOX చెబుతుంది: ఐటమ్స్ జోడించడం, కొనుగోలు బిల్లు నింపడం, అమ్మకం బిల్లు, రిటర్న్. అవును = చేస్తుంది, సరిచెయ్యి = మారుస్తుంది, కాదు = వదిలేస్తుంది.',
    'షాప్ వీడియో చూపిస్తే ఐటమ్స్ తీసి, వాయిస్‌తో వీడియో / వాయిస్ లేకుండా / వద్దు అని అడుగుతుంది. వీడియో మీరే షేర్ చేయాలి.',
  ]),
  '/pos/:id/camera-ai': _H('Camera AI', 'కెమెరా AI', [
    'Pick one job and tap Yes: count at the gate, ripe / raw count, while driving, baby / elder at home, birth watch, exercise, or the night guard (in camera eyes). Everything runs on this phone; no photo, video or sound is sent.',
    'Answer the yes / no cards (what to count, which vehicle and limit, which sounds), point the phone and tap Start. Keep the page open; it slows down when the phone is hot or the battery is low.',
    'Alerts are spoken and, for home and farm, sent to your other phones and to phones you paired with the 6-digit code. They are only an aid, not a guarantee: the driver stays responsible, and in an emergency call 112.',
  ], [
    'ఒక పని ఎంచుకుని అవును నొక్కండి: గేటు దగ్గర లెక్క, పండినవి / పచ్చివి, బండి నడిపేటప్పుడు, ఇంట్లో పాప / పెద్దవాళ్ళు, పశువు ఈనే సమయం, వ్యాయామం, రాత్రి కాపలా (కెమెరా కళ్ళలో). అంతా ఈ ఫోన్‌లోనే; ఫోటో, వీడియో, శబ్దం ఎక్కడికీ వెళ్ళవు.',
    'అవును / కాదు కార్డులకు జవాబు ఇవ్వండి (ఏమి లెక్కించాలి, ఏ బండి, హద్దు, ఏ శబ్దాలు), ఫోన్ పెట్టి మొదలుపెట్టు నొక్కండి. పేజీ తెరిచే ఉంచండి; ఫోన్ వేడైతే, బ్యాటరీ తక్కువైతే నెమ్మదిస్తుంది.',
    'అలర్ట్‌లు వాయిస్‌లో చెబుతుంది; ఇల్లు, పొలం అలర్ట్‌లు మీ వేరే ఫోన్లకి, 6 అంకెల కోడ్‌తో జత చేసిన ఫోన్లకి వెళ్తాయి. ఇది సహాయం మాత్రమే, గ్యారంటీ కాదు: బండి నడిపేవారే బాధ్యులు, అత్యవసరమైతే 112 కి కాల్ చేయండి.',
  ]),
  '/pos/:id/camera-study': _H('Camera setup', 'కెమెరా సెటప్', [
    'Allow the study, then record 1-3 minute videos while work goes on. Clips from another phone or CCTV can be sent with the code.',
    'Tap "Show me the setup": ASKODOX proposes your menu, steps, staff and pages from what it saw.',
    'Answer the few questions the video could not show, then tap OK. Videos are deleted after reading; no faces are recognised.',
  ], [
    'అనుమతి ఇచ్చి, పని జరుగుతున్నప్పుడు 1-3 నిమిషాల వీడియోలు తీయండి. వేరే ఫోన్ లేదా CCTV క్లిప్‌లు కోడ్‌తో పంపొచ్చు.',
    '"సెటప్ చూపించు" నొక్కండి: చూసిన దాన్ని బట్టి మెనూ, పని స్టెప్స్, స్టాఫ్, పేజీలు ASKODOX సూచిస్తుంది.',
    'వీడియోలో కనిపించని కొన్ని ప్రశ్నలకు జవాబు ఇచ్చి సరే నొక్కండి. వీడియో చదివిన వెంటనే తొలగిస్తాం; ముఖాలు గుర్తించం.',
  ]),
  '/pos/:id/live-stock': _H("Today's live stock", 'ఇవాళ లైవ్ స్టాక్', [
    'Write what came this morning, then add each sale as it happens, by typing or by voice.',
    'It works out at once how many kg should be in the shop now.',
    'Set your own level: when stock falls under it, this page tells you to order. These are your own entries.',
  ], [
    'ఉదయం వచ్చిన సరుకు రాయండి, తర్వాత ప్రతి అమ్మకం టైప్ చేసి లేదా చెప్పి కలపండి.',
    'ఇప్పుడు షాప్‌లో ఉండాల్సిన kg వెంటనే వస్తుంది.',
    'మీ స్వంత కనిష్ట స్థాయి పెట్టండి: స్టాక్ అంతకంటే తగ్గితే, ఆర్డర్ చేయమని ఈ పేజీ చెబుతుంది. ఇవి మీ సొంత ఎంట్రీలు.',
  ]),
  '/trend': _H('Rate trend', 'రేటు ట్రెండ్', [
    'The lines show the real cost of a kg and your selling rate for the last 7 days, from your own day ends.',
    'Set your minimum profit on the Yield page: days that fell below it are shown here.',
    'These are rough figures from your own entries.',
  ], [
    'గీతలు గత 7 రోజుల కిలో అసలు ఖర్చు, మీ అమ్మే రేటు చూపిస్తాయి; మీ సొంత డే ఎండ్‌ల నుంచే.',
    'కనిష్ట లాభం యీల్డ్ పేజీలో పెడితే, అంతకంటే తగ్గిన రోజులు ఇక్కడ చెబుతాం.',
    'ఇవి మీ సొంత ఎంట్రీల నుంచి వచ్చిన ఉజ్జాయింపు లెక్కలు.',
  ]),
  '/weekly': _H('This week', 'ఈ వారం రిపోర్ట్', [
    'Pick an item: the stock that was not accounted for this week, and its value are shown at the top.',
    "The bars show, day by day, the stock not accounted for; below, the cost share for each of your shops and the supplier's last two rates.",
    'It reads only the lots and day ends you entered on the Yield & rates page. Nothing is sent anywhere.',
  ], [
    'ఒక వస్తువు ఎంచుకోండి: ఈ వారం లెక్కలో లేని స్టాక్, దాని విలువ పైన కనిపిస్తాయి.',
    'బార్లు రోజు వారీ లీక్ చూపిస్తాయి; కింద మీ ప్రతి షాప్ కాస్ట్ %, సప్లయర్ చివరి రెండు రేట్లు ఉంటాయి.',
    'యీల్డ్ & రేట్లు పేజీలో మీరు రాసిన సరుకు, రోజు ముగింపులు మాత్రమే చదువుతుంది. ఎక్కడికీ పంపదు.',
  ]),
  '/pos/:id/plans': _H('Shop plans', 'షాప్ ప్లాన్‌లు', [
    'What you do by hand is free for ever: typed bills, dues, reports, stock and payment voice. A plan is for the online orders customers send from their own phones. Its credits come with it.',
    'Pick the card that fits your orders in a month and tap "Take it". If you need only credits, a recharge is enough.',
    'A plan is for 30 days. The bars show what is left. Nothing is taken from you by itself when it ends.',
  ], [
    'మీరు చేత్తో చేసేవన్నీ ఎప్పటికీ ఫ్రీ: టైప్ బిల్లు, బాకీ, రిపోర్టులు, స్టాక్, పేమెంట్ వాయిస్. కస్టమర్లు తమ ఫోన్ నుంచి పెట్టే ఆన్‌లైన్ ఆర్డర్లకి ప్లాన్. దానితో క్రెడిట్స్ కూడా వస్తాయి.',
    'నెలకి మీకు వచ్చే ఆర్డర్లకి సరిపోయే కార్డులో "తీసుకోండి" నొక్కండి. క్రెడిట్స్ మాత్రమే కావాలంటే రీఛార్జ్ చాలు.',
    'ప్లాన్ 30 రోజులకి. ఎంత మిగిలిందో బార్లు చూపిస్తాయి. అయిపోయాక దానంతట అదే డబ్బు కట్ అవ్వదు.',
  ]),
  '/pos/:id/yield': _H('Yield & rates', 'యీల్డ్ & రేట్లు', [
    'The card on top always says the next job: buy, weigh, set the rate, day end. For chicken it asks one question at a time.',
    '"New lot came in": enter the weight you bought, the rate, transport and unloading. The total shows at once.',
    'After dressing / cleaning, weigh what is left to sell: you see your yield % and the real cost of each sellable kg.',
    'Enter your selling rate: the profit per kg shows. "Day end" compares the stock that should be there with the scale. All numbers are your own.',
  ], [
    'పైన ఉన్న కార్డు తర్వాత పని ఏమిటో ఎప్పుడూ చెబుతుంది: కొనడం, తూకం, రేటు, రోజు ముగింపు. చికెన్‌కి ఒక్కొక్క ప్రశ్న అడుగుతుంది.',
    '"కొత్త సరుకు వచ్చింది": కొన్న బరువు, రేటు, రవాణా, కూలి రాయండి. మొత్తం ఖర్చు వెంటనే కనిపిస్తుంది.',
    'డ్రెస్ / శుభ్రం చేశాక అమ్మడానికి మిగిలింది తూకం వేయండి: మీ యీల్డ్ %, అమ్మే ప్రతి కిలో అసలు ఖర్చు కనిపిస్తాయి.',
    'మీ అమ్మే రేటు రాయండి: కిలోకి లాభం కనిపిస్తుంది. "రోజు ముగింపు" ఉండాల్సిన స్టాక్‌ని తూకంతో పోలుస్తుంది. సంఖ్యలన్నీ మీవే.',
  ]),
  '/pos/:id/tables/watch': _H('Table watch', 'టేబుల్ వాచ్', [
    'Each table shows who is sitting and for how long. The time starts when the table\'s QR is scanned; no camera.',
    'A table nobody has gone to for 5 minutes comes on top and the staff get a notification.',
    'Tap a table: "I am going", "Take the order", or "They left". A table with an order opens that order.',
    'A billed table shows "Clean it": tap it once the table is cleaned. Add waiting people with "Add"; when a table that fits them is free, it asks "Call them?".',
  ], [
    'ప్రతి టేబుల్‌లో ఎవరు కూర్చున్నారు, ఎంతసేపైంది కనిపిస్తుంది. టేబుల్ QR స్కాన్ చేసినప్పటి నుంచి సమయం; కెమెరా అవసరం రాదు.',
    '5 నిమిషాలుగా ఎవరూ వెళ్ళని టేబుల్ పైన వస్తుంది, సిబ్బందికి నోటిఫికేషన్ వెళ్తుంది.',
    'టేబుల్ నొక్కండి: "నేను వెళ్తున్నా", "ఆర్డర్ తీసుకో", "వెళ్ళిపోయారు". ఆర్డర్ ఉన్న టేబుల్ నొక్కితే ఆ ఆర్డర్ తెరుచుకుంటుంది.',
    'బిల్లు అయిన టేబుల్ "శుభ్రం చేయాలి" అని చూపిస్తుంది: శుభ్రం చేశాక దాన్ని నొక్కండి. వేచి ఉన్నవాళ్ళను "చేర్చు"తో రాయండి; సరిపోయే టేబుల్ ఖాళీ అయితే "పిలవాలా?" అని అడుగుతుంది.',
  ]),
  '/pos/:id/tables/report': _H('Table report', 'టేబుల్ రిపోర్ట్', [
    'Today or 7 days: how many times the tables filled, how long people sat, how fast tables were cleaned.',
    'The bars show the busiest hours; below, each table and the waiting list.',
  ], [
    'ఈ రోజు లేదా 7 రోజులు: టేబుల్స్ ఎన్నిసార్లు నిండాయి, ఎంతసేపు కూర్చున్నారు, ఎంత త్వరగా శుభ్రం చేశారు.',
    'బార్లలో ఎక్కువ రద్దీ గంటలు; కింద ప్రతి టేబుల్, వెయిటింగ్ లిస్ట్.',
  ]),
  '/pos/:id/tables': _H('Tables', 'టేబుల్స్', [
    'The number on top is busy tables. Tap a green (free) table to start an order, an orange one to open its order.',
    'The big button is Takeaway. Open takeaway / delivery orders are listed below the tables. Add a table and reservations are in the three-dot menu.',
  ], [
    'పైన సంఖ్య నిండిన టేబుల్స్. ఆకుపచ్చ (ఖాళీ) టేబుల్ నొక్కితే ఆర్డర్ మొదలవుతుంది, నారింజ నొక్కితే ఆ ఆర్డర్ తెరుచుకుంటుంది.',
    'పెద్ద బటన్ పార్సెల్. తెరిచి ఉన్న పార్సెల్ / డెలివరీ ఆర్డర్లు టేబుల్స్ కింద. టేబుల్ చేర్చడం, రిజర్వేషన్లు మూడు చుక్కల మెనూలో ఉన్నాయి.',
  ]),
  '/pos/:id/order/:oid': _H('Table order', 'టేబుల్ ఆర్డర్', [
    '3 steps: 1 Add items (search the menu, quantity + note) -> 2 Send to kitchen -> 3 Bill. The big button is always the next step.',
    'Tap an item to take it out; an item already in the kitchen needs a reason (manager).',
    'Bill only some items (tick them), Move table and Close without a bill are in ⋮.',
  ], [
    '3 స్టెప్స్: 1 ఐటమ్స్ జోడించు (మెనూలో వెతికి, సంఖ్య + నోట్) -> 2 వంటగదికి పంపు -> 3 బిల్లు. పెద్ద బటన్ ఎప్పుడూ తర్వాతి స్టెప్.',
    'ఐటమ్ నొక్కితే తీసేయొచ్చు; వంటగదికి వెళ్ళినదానికి కారణం కావాలి (మేనేజర్).',
    'కొన్ని ఐటమ్స్ మాత్రమే బిల్లు (టిక్ చేసి), టేబుల్ మార్చు, బిల్లు లేకుండా మూసేయి ⋮ లో.',
  ]),
  '/pos/:id/kitchen': _H('Kitchen (KOT)', 'వంటగది KOT', [
    'The number on top is new tickets. Tap a ticket to see the items, then the big button: Ready, then Served.',
  ], [
    'పైన సంఖ్య కొత్త టికెట్లు. టికెట్ నొక్కి ఐటమ్స్ చూసి, పెద్ద బటన్: రెడీ, తర్వాత వడ్డించాం.',
  ]),
  '/pos/:id/print': _H('Print orders', 'ప్రింట్ ఆర్డర్లు', [
    'Three steps. 1: say or type your page rates (B&W 2, colour 10, both sides 3), check them, then yes / change / no.',
    '2: print the QR stand for the counter. It needs your UPI and the shop link; with payment voice on, paid orders come ready to print.',
    '3: a shop computer (optional): open askodox.com/print there and type its 6 digits. Orders show in Live orders: Print, Money in, Printed.',
  ], [
    'మూడు స్టెప్స్. 1: పేజీ రేట్లు చెప్పండి / రాయండి (B&W 2, కలర్ 10, రెండు వైపులా 3), చూసి అవును / సరిచెయ్యి / కాదు.',
    '2: కౌంటర్ కోసం QR స్టాండ్ ప్రింట్ చేయండి. దానికి మీ UPI, షాప్ లింక్ కావాలి; పేమెంట్ వాయిస్ ఆన్ అయితే డబ్బు రాగానే ప్రింట్‌కి వస్తుంది.',
    '3: షాప్ కంప్యూటర్ (ఉంటే): అక్కడ askodox.com/print తెరిచి 6 అంకెలు రాయండి. ఆర్డర్లు "వచ్చిన ఆర్డర్లు" లో: ప్రింట్ చేయి, డబ్బు వచ్చింది, ప్రింట్ అయింది.',
  ]),
  '/pos/:id/printer': _H('Printer', 'ప్రింటర్', [
    'The top shows the printer in use. The big button does a test print, or finds a printer when you have none.',
    'Finding one: choose how it connects (Bluetooth search, Paired in phone settings, or USB with an OTG cable), then tap your printer in the list.',
    'The menu (three dots) has another printer and the paper size (58 / 80 mm).',
  ], [
    'పైన వాడుతున్న ప్రింటర్ కనిపిస్తుంది. పెద్ద బటన్ టెస్ట్ ప్రింట్ చేస్తుంది; ప్రింటర్ లేకపోతే వెతుకుతుంది.',
    'వెతకడం: ఎలా కనెక్ట్ అయిందో ఎంచుకోండి (బ్లూటూత్ వెతుకు, ఫోన్ సెట్టింగ్స్‌లో జత చేసినవి, లేదా OTG కేబుల్‌తో USB), తర్వాత లిస్ట్‌లో మీ ప్రింటర్ నొక్కండి.',
    'మూడు చుక్కల మెనూలో వేరే ప్రింటర్, పేపర్ సైజు (58 / 80 mm) ఉన్నాయి.',
  ]),
  '/pos/:id/advance': _H('Shop advance', 'షాప్ అడ్వాన్స్', [
    'Read the terms, tick to accept, set the limit and turn it on.',
    'ASKODOX keeps the record only; the money stays with you.',
  ], [
    'నిబంధనలు చదివి టిక్ చేసి, పరిమితి పెట్టి ఆన్ చేయండి.',
    'ASKODOX రికార్డు మాత్రమే ఉంచుతుంది; డబ్బు మీ దగ్గరే ఉంటుంది.',
  ]),
  '/pos/:id/suppliers': _H('Purchases', 'కొనుగోళ్లు', [
    'The number on top is what you owe suppliers. Tap a supplier for bills and payments.',
    'The big button records a purchase bill. "New supplier" adds one: name, phone, GSTIN (the State comes from it) or the State.',
  ], [
    'పైన సంఖ్య సప్లయర్లకు మీరు ఇవ్వాల్సింది. సప్లయర్ నొక్కితే బిల్లులు, చెల్లింపులు.',
    'పెద్ద బటన్ కొనుగోలు బిల్లు నమోదు చేస్తుంది. "కొత్త సప్లయర్" తో చేర్చండి: పేరు, ఫోన్, GSTIN (రాష్ట్రం దాని నుండే) లేదా రాష్ట్రం.',
  ]),
  '/pos/:id/suppliers/:sid': _H('Supplier', 'సప్లయర్', [
    'The number on top is what you owe this supplier, with the month\'s lines. Paid them? Tap "Paid": 1 how much, 2 how paid, 3 done.',
    'The month starts with the opening line; the supplier\'s purchase bills are listed below. Other months: ⋮. A UPI ref / cheque no. can go with a payment.',
  ], [
    'పైన నంబర్ ఈ సప్లయర్‌కి ఇవ్వాల్సింది, ఈ నెల వరుసలతో. చెల్లించారా? "చెల్లించాం" నొక్కండి: 1 ఎంత, 2 ఎలా, 3 అయింది.',
    'నెల మొదటి బాకీ పైన, సప్లయర్ కొనుగోలు బిల్లులు కింద. ఇతర నెలలు: ⋮. చెల్లింపుతో UPI నం. / చెక్ నం. రాయవచ్చు.',
  ]),
  '/pos/:id/purchase/new': _H('Record a purchase bill', 'కొనుగోలు బిల్లు నమోదు', [
    '1 Pick the supplier, or "New supplier" (or photograph the bill — everything fills by itself). 2 The bill number, and the printed total to check.',
    '3 Add each item that came: tap a line for quantity, cost before GST, GST %, pack, batch / expiry or serials. The number on top checks against the printed total.',
  ], [
    '1 సప్లయర్ ఎంచుకోండి, లేదా "కొత్త సప్లయర్" (లేదా బిల్లు ఫోటో — అన్నీ దానంతట అదే నిండుతాయి). 2 బిల్లు నంబర్, సరిచూడటానికి బిల్లుపై మొత్తం.',
    '3 వచ్చిన ప్రతి సరుకు చేర్చండి: లైన్ నొక్కి పరిమాణం, GST ముందు ధర, GST %, ప్యాక్, బ్యాచ్ / ఎక్స్‌పైరీ, సీరియల్స్. పైన నంబర్ బిల్లు మొత్తంతో సరిచూస్తుంది.',
  ]),
  '/pos/:id/purchase-orders': _H('Purchase orders', 'కొనుగోలు ఆర్డర్లు', [
    'The number on top is the orders waiting for goods. Tap "New order" to make one; tap an order to send it or receive the goods (in parts if needed).',
  ], [
    'పైన నంబర్ సరుకు రావాల్సిన ఆర్డర్లు. "కొత్త ఆర్డర్" నొక్కి ఆర్డర్ చేయండి; ఆర్డర్ నొక్కి పంపండి లేదా సరుకు తీసుకోండి (కొంచెం కొంచెం అయినా).',
  ]),
  '/pos/:id/stock-report': _H('Expiry & stock value', 'ఎక్స్‌పైరీ & స్టాక్ విలువ', [
    'The number on top is your stock value at cost (average recorded purchase cost before GST); the line under it says how many items have no recorded cost. Below: batches expiring in 60 days.',
    'The bottom button finds a serial / IMEI.',
  ], [
    'పైన నంబర్ ఖర్చు ధరలో స్టాక్ విలువ (బిల్లుల్లో రాసిన కొన్న ధర సగటు, GST లేకుండా); కింద లైన్ ఎన్ని సరుకులకు కొన్న ధర తెలియదో చెప్తుంది. కింద 60 రోజుల్లో ఎక్స్‌పైర్ అయ్యే బ్యాచ్‌లు.',
    'కింద బటన్‌తో సీరియల్ / IMEI వెతకండి.',
  ]),
};

/// The help for a router path pattern ('/pos/:id/items'), or null.
AskodoxScreenHelp? askodoxScreenHelpFor(String pattern) => askodoxScreenHelp[pattern];

/// True when a screen deliberately has no guide button.
bool askodoxScreenHelpIsExempt(String pattern) =>
    askodoxScreenHelpExempt.containsKey(pattern) || pattern.startsWith('/admin');

// Owner 2026-12-07 (Screen Auditor eye checks: 37 pages where the eye had nothing to say): pages that only forward to
// a shop's tool, message screens and team tools still get a line from the eye. The guide BUTTON keeps
// [askodoxScreenHelpFor]; the eye bar and its Ask sheet use [askodoxEyeHelpFor].
const _shopToolHelp = _H('Your shop', 'మీ షాప్', [
  'This opens the page for your shop. One shop: it opens by itself. Several: tap the shop you mean.',
  'No shop yet: make it here in one step -- name and town, then yes.',
], [
  'ఇది మీ షాప్ పేజీని తెరుస్తుంది. ఒక్క షాప్ ఉంటే అదే తెరుచుకుంటుంది. ఎక్కువ ఉంటే, కావాల్సిన షాప్ నొక్కండి.',
  'ఇంకా షాప్ లేకపోతే ఇక్కడే ఒక్క స్టెప్‌లో చేసుకోండి: పేరు, ఊరు చెప్పి అవును అనండి.',
]);

const _messageHelp = _H('A message', 'ఒక సందేశం', [
  'This page only shows a message. Read it, then tap back or Home to go on.',
], [
  'ఈ పేజీ ఒక సందేశం మాత్రమే చూపిస్తుంది. చదివి, వెనక్కి లేదా హోమ్ నొక్కి ముందుకు వెళ్ళండి.',
]);

const _teamToolHelp = _H('Team tool', 'టీమ్ టూల్', [
  'A tool page for the ASKODOX team to check the app. Customers do not need it: tap back to return.',
], [
  'ఇది ASKODOX టీమ్ యాప్‌ని చూసుకునే టూల్ పేజీ. కస్టమర్లకి అవసరం లేదు: వెనక్కి నొక్కండి.',
]);

/// The help the EYE uses: the page's own help, else a short line for shop-forwarding pages, message screens and team
/// tools (never null for a screen route, so the eye can always say something).
AskodoxScreenHelp? askodoxEyeHelpFor(String pattern) {
  final own = askodoxScreenHelpFor(pattern);
  if (own != null) return own;
  if (pattern.startsWith('/my-shop/') || pattern.startsWith('/catalog-')) return _shopToolHelp;
  if (const {'/account-status', '/forbidden', '/product-not-found'}.contains(pattern)) return _messageHelp;
  if (askodoxScreenHelpIsExempt(pattern)) return _teamToolHelp;
  return null;
}

/// Owner 2026-12-19: light / dark / same as phone.
const _themeHelp = _H('Theme', 'థీమ్', [
  'Tap Light, Dark or Same as phone. The whole app changes at once and stays that way on this phone.',
  'Same as phone: dark when your phone is in dark mode, light when it is not. The ☰ menu has the same three buttons.',
], [
  'వైట్, డార్క్, ఫోన్ లాగా: వీటిలో ఒకటి నొక్కండి. యాప్ మొత్తం వెంటనే మారుతుంది, ఈ ఫోన్‌లో అలానే ఉంటుంది.',
  'ఫోన్ లాగా: మీ ఫోన్‌లో డార్క్ మోడ్ ఆన్ అయితే డార్క్, లేకపోతే వైట్. ☰ మెనూలో కూడా ఇవే మూడు బటన్లు ఉన్నాయి.',
]);
