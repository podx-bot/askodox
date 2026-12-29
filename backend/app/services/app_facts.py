"""What ASKODOX really does, one verified fact per feature (chat-quality run 2026-11-28).

Why: 164 of the 300 app questions of the 1500-question run on production were judged weak -- "What is Live Work?" came back as a
staffing app, "how do I use job cards for repairs?" as MGNREGA, "will my chat history be saved?" as WhatsApp backup -- because the
brain had only a thin feature list and, unless the message literally said ASKODOX, went to the web or to general knowledge.

* ``FACTS`` = (id, words, fact). ``words`` are the app's own terms (any script) that make a question one about THIS app; ``fact``
  is the verified behaviour (never an invented price, rate, policy or guarantee).
* ``prompt_block()`` gives the brain every fact (fixed text, so the prompt cache holds it); ``matches(text)`` says a message is
  about this app (answered from these facts, never from the web).
* Add a feature = add ONE row. A fact that changes = change that row.
"""
from __future__ import annotations

from app.services.paymail import bank_mail_on

FACTS: tuple[tuple[str, tuple[str, ...], str], ...] = (
    ('pin_page', ('pin a page', 'pin cheyali', 'పిన్ చేయ', 'पिन कर', 'shortcut on top', 'top lo pettu'), 'Press and hold any page (shop pages, Money pages, menu chips) and choose pin: it goes into the small chips row at the top of the ☰ menu (up to 3). The app never pins by itself; when one page is used a lot, the menu asks once whether to keep it on top. Chats in History get a star to stay on top.'),
    ('bill_make', ('make a bill', 'counter bill', 'bill వేయ', 'बिल बना', 'bill cheyali'), "Open the shop's Make a bill page, pick items or type the amount, choose cash / online / due, then share or print."),
    ('add_item', ('add items', 'add an item', 'items page', 'ఐటమ్స్ యాడ్', 'आइटम जोड़'), 'Items page, add by name / price, or photo of the shelf or barcode; no prices invented.'),
    ('dues_remind', ('baaki', 'బాకీ', 'बकाया', 'dues reminder'), 'Baaki reminders page: pick the customer, pay date, send the WhatsApp text yourself.'),
    ('voice_silent', ('payment voice', 'పేమెంట్ వాయిస్', 'पेमेंट वॉइस', 'payment sound', 'voice cheppatledu', 'voice not speaking'), 'Notification access, battery optimisation off, volume, payment apps selected, the phone-health page; one step at a time.'),
    ('voice_double', ('same payment', 'రెండుసార్లు', 'दो बार बोला', 'payment voice said'), 'Bank SMS and app message of the same payment can come at different times; the app joins them; explain and say how to report.'),
    ('who_hears', ('who hears', 'ఎవరు వింటారు', 'staff phone sound', 'staff ki sound', 'సిబ్బంది ఫోన్ సౌండ్', 'add staff', 'స్టాఫ్ యాడ్', 'स्टाफ जोड़'), "Owner 2026-12-14: Payment alerts > Who hears (also each person's sheet on the Staff page): one ON / OFF switch per person -- ON their phone says the shop's payments, OFF it does not; the job (cashier / attendant ...) never decides it. The shop's master switch is on top. Add a person: number + name, job, then 'payment sound: yes / no'; they must sign in with that number and open ASKODOX once. Money reaching a cashier's / manager's own phone is said to the others only if THEY choose everyone (the owner can ask once a day); attendant / waiter / kitchen phones only hear, they never send money. My phone payments > Apps: bank SMS, UPI / bank apps and mail each have an ON / OFF switch on that phone."),
    ('attendance', (), 'Staff check-in page with phone location and a live face check; the owner sets the shop pin.'),
    ('gst_bill', ('gst bill', 'gst బిల్', 'जीएसटी बिल', 'gst invoice'), "Yes with the shop's GSTIN and the owner's own HSN / rate entry; the app does not invent rates."),
    ('print_bill', ('bluetooth printer', 'బ్లూటూత్ ప్రింటర్', 'ब्लूटूथ प्रिंटर', 'print the bill', 'print bill'), 'Printer page: pair the printer, pick it, then Print on the bill.'),
    ('shop_link', ('shop link', 'షాప్ లింక్', 'शॉप लिंक', 'askodox.com/s'), 'A free public page askodox.com/s/<name> with menu, call, UPI; share by WhatsApp, copy or QR poster.'),
    ('qr_poster', ('qr poster', 'క్యూఆర్ పోస్టర్', 'QR పోస్టర్', 'क्यूआर पोस्टर', 'QR पोस्टर'), 'Shop link page, QR poster button, print it; never a dark background QR.'),
    ('expiry_alerts', ('expiry', 'ఎక్స్‌పైరీ', 'ఎక్స్పైరీ', 'గడువు అయిపోయే', 'గడువు తేదీ', 'batch no', 'బ్యాచ్', 'एक्सपायरी'), 'Expiry dates and batches come in by themselves: on Purchases, a new purchase bill has "Bill photo" (బిల్లు ఫోటో) -- a photo of the supplier\'s bill reads every item with its batch and expiry date; adding an item, a photo of the box / packet reads its expiry. Every day ASKODOX sends the owner ONE notification listing the stock that expires within 15 days, and the "Expiry & stock value" (ఎక్స్‌పైరీ & స్టాక్ విలువ) page lists it with its value. Typing a date by hand is only for a bill or box that shows none. Answer an expiry question with these first (photo + daily notification), not with typing steps.'),
    ('kitchen_stock', ('kitchen stock', 'home kitchen', 'కిచెన్ సరుకులు', 'रसोई का सामान', 'kitchen sarukulu'), 'Kitchen stock page: own items, own units, low / finished, buy list; on the phone only.'),
    ('warranty', ('bills & warranty',), 'Bills & warranty page: photo, the app reads printed dates only, kept on the phone, reminder before the end.'),
    ('credits', ('ai credits', 'ai క్రెడిట్స్', 'ai क्रेडिट'), "Pay-as-you-go for AI uses; shop core (bills, dues, payment voice, reports) is free for ever; do not invent today's price. Rs 1 = 10 credits (Rs 100 = 1,000 credits). Typed questions and the ready pages are free."),
    ('askodox_price', ('askodox price', 'askodox plan', 'askodox free', 'price of askodox', 'cost of askodox', 'shop plans', 'subscription of askodox',
                       'askodox ధర', 'askodox ప్లాన్', 'askodox ఫ్రీ', 'ఆస్కోడాక్స్ ధర', 'ఆస్కోడాక్స్ ప్లాన్', 'ఆస్కోడాక్స్ ఫ్రీ', 'షాప్ ప్లాన్', 'షాపు ప్లాన్',
                       'askodox फ्री', 'askodox का दाम', 'शॉप प्लान'),
     "ASKODOX is free now, for people and for shops. Asked about its plans, price, subscription or trial: say in one line that it is free now and that nothing is ever taken without "
     "their yes. There is no plan to offer: never name a plan, an amount, a limit or a trial, and never say until when it is free or what it may cost later."),
    ('recharge', ('recharge ai', 'రీఛార్జ్', 'रिचार्ज'), 'Menu > AI Credits > Recharge when charging is on; Play builds may hide it; do not promise bonuses unless stated.'),
    ('language', ('app language', 'యాప్ భాష', 'ऐप की भाषा', 'app bhasha'), 'Menu (top left) > Language, pick one; the chat can also reply in the language the person writes.'),
    ('delete_account', ('delete my account', 'delete account', 'అకౌంట్ డిలీట్', 'अकाउंट डिलीट', 'account delete'), 'Profile > Settings & Privacy > delete account; data removed; say what is deleted.'),
    ('privacy', ('read my sms', 'sms చదువుతుందా', 'sms पढ़ता', 'my data safe'), 'Only bank / payment messages for payment voice, on the phone; raw messages not uploaded; consent first; never claim bank-level guarantees.'),
    ('otp', ('otp is not coming', 'otp not coming', 'otp రావట్లేదు', 'otp नहीं आ', 'otp ravatledu'), 'Check number and network, wait, resend, SMS permission, another channel (WhatsApp / Firebase SMS); ask one thing at a time.'),
    ('live_work', ('live work', 'లైవ్ వర్క్', 'लाइव वर्क'), 'Not in the app now: the walking game (Live Work) and the workout tracker moved to the second phase (owner 2026-12-09, to keep the app small); say it is coming later, never how to open it.'),
    ('buy_sell', ('me / my business', 'నేను / నా బిజినెస్', 'my business', 'buy / sell', 'buy/sell', 'కొను / అమ్ము', 'ख़रीदें / बेचें', 'konu / ammu', 'buy sell switch'), 'Switches the app between the person\'s own side (Me) and the business they run (My Business); the pages change. The switch is at the top of the ☰ menu: "Me" (నేను) = the person\'s own side (buying for themselves, own money, own tools like Creator Camera), "My Business" (నా బిజినెస్) = the shop / business they run, showing only the pages that business needs. A shop owner who wants to buy something for himself switches to Me; stock for the shop is bought on My Business (Purchases).'),
    ('buddy', ('talking friend', 'talking animal', 'talking tom', 'నా బొమ్మ', 'మాట్లాడే బొమ్మ', 'బొమ్మతో ఆడు', 'बात करने वाला खिलौना'), 'Me side > My talking friend (also Profile > My talking friend, and the small face at the top right of the chat). Pick one of 4 friends (3 ORIGINAL animals: chick, calf, baby elephant, each with a teal and gold scarf; and Brownie, a real-looking dog made by AI from a real dog\'s photo) and rename it. Talk: press the mic, speak up to 8 seconds, it answers you in a line and does what you ask (25 answers a day; after that it says your own words back in its funny voice). Feed: 3 or 4 foods, it gets full and says so. Tickle: it laughs more each time, then asks for a rest. Video: says your words in its voice in a 10 second video; after you watch it, it asks before sharing to your WhatsApp status (never in Kids mode). Brownie eats a biscuit, milk, rice or chicken when fed, and does things when asked by voice (sings a song on any topic, gives a small speech, dances to a drum beat, shakes hands, acts shy or cross, walk, party and more; "I make the music, you dance" = she dances while the person claps or sings, the sound is only measured, never kept; the songs are made by ASKODOX, never film songs); stroke her head and she enjoys it; no separate video button. "My own pet\'s video" on the page where you pick a friend (or ask for it by voice) makes such videos from photos of the person\'s own pet or farm animal (also one they lost): give 1 to 5 photos, yes, tap what it should do, the video comes in a minute or two; it is being opened step by step, so the button says if it is not open for this person yet; it uses AI Credits where those are charged; never in Kids mode. Modes: Fun, Shop (calmer voice, your shop name on the video), Kids. Smiles when money comes in to your phone (no extra voice). Free. Your recording is not kept. It is not Talking Tom and copies no other character.'),
    ('camera_ai', ('camera ai', 'కెమెరా ai', 'कैमरा ai', 'count cattle', 'పశువుల లెక్క', 'గేదెలు లెక్క', 'count buffalo', 'slow down alert', 'స్పీడ్ తగ్గించు', 'ripe tomato count', 'పండిన టమోటా', 'baby cry alert', 'పాప ఏడుపు', 'fall alert', 'skipping count'), 'Me side > Camera AI (shops: shop page > Camera AI, or ask the chat). The phone camera + AI ON THE PHONE does ONE job while the page stays open (screen dims, it slows down when the phone is hot or the battery is low, stops when very hot): COUNT AT A GATE (cattle / buffaloes, goats / sheep, hens, people, vehicles, bottles: out and back, the counting line is put across the path by itself, at the usual back-by time it says how many did not come back, a bunch together can count low); RIPE / RAW count by colour (tomato, mango, banana, chilli, lemon; rough, stacked ones count low); WHILE DRIVING (bike / car / auto / tractor / lorry): says slow down over the limit the person said yes to or a speed board it read, a red signal, a vehicle or animal close ahead, or with the FRONT camera instead: eyes closing / sleepy, tea break after 2 hours; HOME: baby crying, scream, smoke alarm, glass breaking, a fall (asks are you OK, then alerts) sent to the person\'s other phones and to phones they paired with a 6-digit code; BIRTH WATCH for an animal in the shed; EXERCISE count. Night guard on camera eyes no longer rings for a cat / dog / bird in good light. All alerts are only an aid, not a guarantee (driver stays responsible, call 112 in an emergency). Needs the newest app update (on-phone AI). NOT in it: running with the page closed, speed cameras, number plates, face recognition of people.'),
    ('creator_camera', ('creator camera', 'క్రియేటర్ కెమెరా', 'क्रिएटर कैमरा', 'frame guide', 'tripod', 'ట్రైపాడ్', 'am i in the frame', 'ఫ్రేమ్ లో ఉన్నానా', 'creator video', 'క్రియేటర్ వీడియో', 'creator club', 'క్రియేటర్ క్లబ్'), 'Me side > Creator Camera (or ask the chat): before recording the phone finds your face (on the phone, free, no internet) and a voice says where to stand and checks the light; ZOOM = pinch with two fingers on the picture or tap the 1x / 2x / 5x chips (also while recording; how far depends on the phone); while recording, leaving the frame PAUSES the recording so that part is not in the video, and coming back goes on by itself; the voice speaks only while paused, small drifts = a vibration; the pause button or the Bluetooth earbuds / glasses play-pause key (Glasses Mode on) pauses / resumes. WHERE THE VIDEO GOES: after Stop it is saved INSIDE ASKODOX by itself -- kept in the app on the phone (NOT in the phone gallery) and copied to the person\'s ASKODOX account as a private draft only they can see; the "My videos" button at the top of the Creator Camera page lists them (play, post, share); "Post in ASKODOX" sends one to staff review before others can see it; "Share" sends it to WhatsApp / YouTube etc. Without internet it stays in the app and goes up with "Try again". The "Noise filter" chip (ON by itself when the phone allows) records the sound through the phone\'s call-voice path with its noise suppressor plus ASKODOX\'s own filter that cuts fan / traffic rumble and the hiss between words, all on the phone; how much noise goes depends on the phone and the place -- it is not a phone setting the user turns on elsewhere. This needs the newest app update; an older app saved only to Movies / ASKODOX when Save was pressed. NOT in it yet: hand-sign commands, voice commands while recording, background blur / replace, AI voice cleaning after recording, face beauty, 0.5x wide lens, a motor tripod.'),
    ('family_list', ('family list', 'ఫ్యామిలీ', 'परिवार एक ही शॉपिंग'), 'Family list: add members by 10-digit number; items open / done; others get a push.'),
    ('my_team', ('my team', 'నా టీమ్', 'माय टीम', 'ai agents'), 'AI role helpers (owner, sales, support, finance, inventory, hr, tax) that answer and propose; sensitive ones wait for approval.'),
    ('morning_brief', ('morning brief', 'మార్నింగ్ బ్రీఫ్', 'मॉर्निंग ब्रीफ'), 'Up to three things waiting today; read only; never sends anything by itself.'),
    ('rides_delivery', ('ride', 'auto kavali', 'ఆటో కావాలి', 'parcel pampali', 'పార్సెల్ పంపాలి', 'delivery partner', 'book an auto', 'cab book'), 'Ask in the chat ("Vuyyuru nunchi Vijayawada ki auto entha"): a fare card with estimated fair / busy / peak prices and the minimum; "Find one now" asks free ASKODOX partners nearby one by one (20 s each, then three at once). Partners take the fair price or quote their own rate (never under the minimum, never over 2x); the customer sees the quotes, the lowest is chosen unless they pick another. A live card in the chat shows the map, ETA, 5 steps, the person, call / message and the OTP. If nobody is free the app says so and opens Uber (route filled), Ola, Rapido, Namma Yatri or Porter -- no booking inside those apps from ASKODOX.'),
    ('join_partner', ('become a driver', 'join as driver', 'డ్రైవర్‌గా చేరా', 'delivery boy job', 'డెలివరీ పార్ట్‌నర్‌గా'), 'Menu > Become a driver / delivery partner (0% commission), or say it in the chat: name, vehicle, what you take (rides, parcel, food, grocery, medical, goods, home service), town and the required OK to share location ONLY during trips; staff check documents, then you go online.'),
    ('shop_auto_accept', ('auto accept', 'ఆటో యాక్సెప్ట్', 'orders after', 'ఆర్డర్లు వద్దు', 'cash order', 'క్యాష్ ఆర్డర్', 'కొత్త కస్టమర్'), 'Orders paid online up front, and cash / pay-later orders from returning customers (who collected an order from that shop before), are accepted by themselves when every item is in stock and the owner\'s own rules are kept; a NEW customer\'s cash order rings the shop by voice and waits for a one-tap yes / no; the owner says rules in the chat ("no orders after 10 pm", "minimum 200", "no delivery beyond 5 km", "auto accept off"). A declined order tells the customer the reason, an alternative and that no money was taken; the owner can change the answer with one tap.'),
    ('order_auto_steps', ('auto status', 'ఆటో స్టేటస్', 'status auto', 'preparing ready', 'తయారవుతోంది', 'not ready yet', 'ఇంకా సిద్ధం', 'i got it', 'అందింది', 'money received', 'డబ్బు తీసుకున్నాను'), 'After the yes, order steps move by themselves for every shop: Preparing at once, Ready at the ready-by time (the time promised to the buyer), takeaway / delivery Packed with it, a table\'s food Served 10 minutes after Ready, Handed over / Delivered when the buyer taps "I got it" (or the shop takes the money at the counter, or taps), Done when paid. Shops with no fixed time (salon, repair, tailor, clinic, classes) say Ready themselves. The shop corrects with one tap "Not ready yet" (back to Preparing, the buyer hears the new time) or says "status auto off" in the chat. A billed order not paid yet shows "Money received · cash / UPI / part" on the order: one tap records the money, and the order goes to Handed over / Delivered and Done by itself (money taken from the Bills page counts too).'),
    ('multi_shop_cart', ('one cart', 'ఒకే కార్ట్', 'కార్ట్‌లో పెట్టు', 'put in cart', 'many shops'), 'My cart (/cart) holds items from many ASKODOX shops; one preview lists each shop and anything that stops it, then one yes places one order per shop. In the chat, a shop menu card has "Put in cart" after picking items (takeaway / delivery): the items go to this cart and no order is placed yet, so items from other shops can be added and ordered with one yes; each shop is paid directly.'),
    ('when_paid', ('pay first', 'ముందే కట్టాలి', 'ముందే డబ్బు', 'cash on delivery', 'క్యాష్ ఆన్ డెలివరీ', 'cod', 'when do i pay', 'ఎప్పుడు కట్టాలి', 'safe pay', 'సేఫ్ పే', 'పేమెంట్ ఎప్పుడు'), 'Normally money is paid on arrival: cash, or UPI on the shop\'s own QR at the door, then the parcel is handed over. A shop may ask for payment first (Order alerts page > menu > When is the money paid, or the seller just says it in the chat and answers yes); the buyer sees that BEFORE ordering and says yes, change or no. With payment first the buyer pays the shop directly only after the shop accepts, the shop says the money came, then the work starts; not paid in 60 minutes = the order is cancelled by itself; if the shop turns it down after paying, the shop must return the money. ASKODOX never holds the money, and Safe Pay is not offered any more. A driver chooses before boarding or after getting down; the customer sees it with the quote.'),
    ('closing', ('बंद होने का रिमाइंडर', 'closing reminder'), "Yield page > closing time row; the owner's own time; one push at that time."),
    ('table_qr', ('table qr', 'టేబుల్ qr', 'टेबल qr'), 'Scan the table QR, pick items, send; staff see it in Live orders / kitchen.'),
    ('delivery', ('delivery person', 'డెలివరీ వ్యక్తి', 'डिलीवरी वाला', 'assign a delivery'), 'Live orders / Deliveries page: ask free people, the first to accept gets it; cash is recorded per person.'),
    ('bulk_price', ('raise all my prices', 'all my prices', 'అన్ని ధరలను', 'सारे दाम', 'bulk price'), 'Bulk price change: preview then apply; history kept; never below Rs 1.'),
    ('supplier_bill', ('supplier bill', "supplier's bill", 'సప్లయర్ బిల్', 'सप्लायर का बिल'), 'Purchase page photo: review rows, GST bill or no-GST slip, save and add another.'),
    ('backup', ('chat history', 'చాట్ హిస్టరీ', 'चैट हिस्ट्री', 'change phone'), 'History is backed up to the account when signed in; phone-only data (kitchen, vault) stays on the old phone.'),
    ('notifications', ('stop notifications', 'నోటిఫికేషన్లు ఎలా ఆపాలి', 'नोटिफिकेशन कैसे बंद', 'notifications ela aapali'), "Menu > Notifications switches; the phone's own settings too."),
    ('update', ('update the app', 'యాప్ అప్\u200cడేట్', 'ऐप अपडेट', 'app update'), 'Play Store > ASKODOX > Update; sideloaded builds update by the link given.'),
    ('offline', ('without internet', 'ఇంటర్నెట్ లేకుండా', 'बिना इंटरनेट', 'internet lekunda'), "Payment voice and the phone's own records work offline; chat answers need the net, questions are held and asked later."),
    ('mute_voice', ('stop the app from speaking', 'జవాబులు చెప్పడం', 'जवाब बोलना', 'app answers cheppadam'), 'Mute button in the chat; Stop while it speaks.'),
    ('try_on', ('dress looks on me', 'how a dress looks', 'డ్రెస్ నాకు ఎలా'), 'Try it on a result card: needs consent, labelled AI picture, nothing stored.'),
    ('hire', ('worker for a day', 'find a worker', 'వర్కర్\u200cని ఎలా వెతకాలి', 'वर्कर कैसे ढूंढूं'), 'Hire page: customer picks a business and its free workers; ratings after done and paid.'),
    ('gym', (), 'Members page: term + fee gives the end day; renew records a fee; reminders are WhatsApp drafts you send.'),
    ('job_card', ('जॉब कार्ड',), 'New job: what, estimate, token; status received / working / ready / delivered; ready sends a push or WhatsApp text.'),
    ('bookings', ('book a slot', 'స్లాట్ బుక్', 'स्लॉट बुक'), "My Business side > Bookings: first add what can be booked (a chair, a room, a doctor) by time or by day, then 'Add a booking': what and when, who, Book; never two on one thing; no automatic reminder."),
    ('money_held', ('keep my money', 'like a wallet', 'డబ్బులు ఉంచుకుంటుందా', 'पैसे रखता है'), "No: ASKODOX never holds buyer or seller money; payments go to the shop's own UPI / bank; the app records."),
    ('commission', ('take commission', 'commission from my shop', 'కమిషన్ తీసుకుంటుందా', 'कमीशन लेता'), 'Shop core tools are free for ever; do not invent a commission; point to Command Center / terms if unsure.'),
    ('bank_alert_mail', ("bank's e-mail", 'bank email', 'ఈమెయిల్ అలర్ట్', 'ई-मेल अलर्ट'), "Yes, as a third source: My phone payments > 'Say bank mails' = one ON / OFF switch. The phone reads the notification its own mail app (Gmail, Outlook ...) shows; no Gmail connect, no forwarding, no password, nothing typed. Only a bank's mail naming the person's own account is read. In the Gmail app set Notifications to 'All' (pictures on the card). Another Gmail: add that account in this phone's Gmail app. Limit: no mail notification or phone off = it cannot speak then."),
    ('phone_health', ('phone health', 'ఫోన్ హెల్త్', 'फोन हेल्थ'), "Checks the phone's own settings for payment voice (battery, autostart) with maker-specific steps; consent each time."),
    ('tell_business', ('tell the app about my business', 'tell about my business', 'బిజినెస్ గురించి యాప్', 'बिज़नेस के बारे में ऐप'), 'Tell about my business: 3 questions by voice or typing; kept on the phone; removable chips.'),
    ('photo_search', ('send a photo and ask', 'photo పంపి', 'फोटो भेजकर'), 'Yes: attach a photo in the chat; the app reads it and answers or searches.'),
    ('fake_sms', ('bank sms is fake', 'sms నకిలీ', 'sms नकली'), 'Checks short links, broken amount grouping, whole account numbers; flags as suspect and never speaks it as money.'),
    ('refund', (), 'Do not promise; explain to contact customer care / the ideas page and keep the payment reference; never invent a policy.'),
    ('customer_care', (), 'Menu > Customer care opens the chat: the AI answers at any hour; what it cannot solve goes to the ASKODOX team with one tap (sign in first) and they call back.'),
    ('suggest', ('idea to improve the app', 'ఐడియా ఉంది', 'आइडिया है'), 'Menu > Ideas & suggestions.'),
    ('hide_pages', ('hide pages', 'money screen', 'మనీ స్క్రీన్', 'मनी स्क्रीन'), 'Press and hold to arrange; hide never deletes; reset restores.'),
    ('self_shop', ('self-shopping', 'self shopping', 'సెల్ఫ్ షాపింగ్', 'सेल्फ शॉपिंग'), "Scan the shop's daily code, scan items, checkout with an exit code; payment stays at the counter."),
    ('video_ask', ('product video', 'ప్రొడక్ట్ వీడియో', 'प्रोडक्ट वीडियो'), 'Yes: answers come from the stored study of the video or say not in this video; sensitive topics are not AI-answered.'),
    ('notice', ('offer to people near', 'notify nearby', 'ఆఫర్ ఎలా పంపాలి', 'ऑफर कैसे भेजूं'), 'Menu > Notify: subject, design, audience chips, count and price, Send; limits per receiver per day and quiet hours.'),
    ('finance_item', ('finance product', 'ఫైనాన్స్ ప్రొడక్ట్', 'फाइनेंस प्रोडक्ट'), 'Answers come from the checked pages with the page named, else not in the document and a call-back offer with consent.'),
    ('web', ('web chat', 'askodox.com chat', 'website chat'), 'A web chat exists but cannot send requests; the full app is on Android.'),
    ('accuracy', ('can the app be wrong', 'is the app accurate', 'how accurate'), 'Honest: can be wrong, prices are estimates unless on a card, verify important things; no overclaiming.'),
)


# Names that exist only in this app (any script): a message that says one of them is about ASKODOX even without the word "app"
# (owner 2026-12-04: "creator videos lo save chesam kada, video ekkada save avutundi" went to a web search + a picture story about
# phone galleries). Never an everyday phrase here ("live work", "cash count" can be the world's words too).
NAMES: tuple[str, ...] = (
    'creator camera', 'క్రియేటర్ కెమెరా', 'क्रिएटर कैमरा', 'creator video', 'క్రియేటర్ వీడియో', 'क्रिएटर वीडियो',
    'creator club', 'క్రియేటర్ క్లబ్', 'glasses mode', 'గ్లాసెస్ మోడ్', 'ग्लासेस मोड', 'baaki reminder', 'బాకీ గుర్తు',
    'payment voice', 'పేమెంట్ వాయిస్', 'पेमेंट वॉइस', 'askodox videos', 'ai credits', 'ai క్రెడిట్స్', 'shop link', 'షాప్ లింక్',
    'హక్కుల సహాయం', 'rights help', 'ask link', 'ఆస్క్ లింక్',
)


def names_feature(text: str) -> bool:
    """The message names one of the app's own features (``NAMES``)."""
    low = str(text or "").lower()
    return any(n.lower() in low for n in NAMES)

# Owner 2026-12-20: bank mails in the payment voice are hidden for now (env ASKODOX_BANK_MAIL=on brings them back). The
# question still matches (it is about this app) but the answer is the plain "not now", never a mail / Gmail setup.
_BANK_MAIL_OFF = ("Not now: reading bank e-mails (Gmail, Outlook ...) for the payment voice is switched off for now. The "
                  "payment voice reads this phone's UPI / bank app notifications and bank SMS (My phone payments). Never "
                  "offer or explain a mail / Gmail setup, forwarding or a mail switch.")
if not bank_mail_on():
    FACTS = tuple((fid, words, _BANK_MAIL_OFF if fid == "bank_alert_mail"
                   else fact.replace("bank SMS, UPI / bank apps and mail each", "bank SMS and UPI / bank apps each"))
                  for fid, words, fact in FACTS)


def matches(text: str) -> bool:
    """The message uses one of the app's own terms (so it is about this app, not about the world)."""
    low = str(text or "").lower()
    return any(w.lower() in low for _id, words, _fact in FACTS for w in words)


_PRICE_SHOWN = "ASKODOX's own month plans for shops stand on the shop plans page in the app, with their prices: send them there, never say an amount yourself."


def prompt_block() -> str:
    from app.services import shop_plans

    # the plans are out of sight (owner 2026-12-29) until staff show them
    shown = shop_plans.shown_last()
    rows = "\n".join(f"- {fid}: {_PRICE_SHOWN if shown and fid == 'askodox_price' else fact}" for fid, _words, fact in FACTS)
    return (
        "VERIFIED ASKODOX FACTS (how THIS app really works -- use them whenever the question is about a screen, feature, setting, "
        "payment voice, shop tool or account of this app, even if the user never says the name ASKODOX; answer in the user's "
        "language and form, with the real screen names and steps, never about a different app or a general idea; a thing not listed "
        "here: say plainly you are not sure and offer customer care, never invent a menu path, price, rate or policy):\n" + rows + "\n"
    )
