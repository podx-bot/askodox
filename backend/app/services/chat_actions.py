"""Chat actions: open any ASKODOX feature by talking (owner vision 2026-10-30:
"any option buried in Profile should open from the main chat").

ONE catalog of app destinations. The brain picks at most one by MEANING (no
keyword rules -- the model reads the catalog), and only when the user asks to
DO or OPEN one of these things. The app shows a button under the reply; the
user taps it to open the real screen (never an automatic jump), so nothing
happens without the user's tap and every save still goes through that
screen's own API and checks.

Old APKs never see this: the catalog goes into the prompt only when the app
sends the ``app_actions`` capability.

A destination is added HERE (one row) -- never as per-screen chat code.
"""
from __future__ import annotations

import re
from typing import Any, Optional

from app.services.paymail import bank_mail_on

CAPABILITY = "app_actions"

WRONG_PAYMENT = "wrong_payment"  # the key, and the capability of the apps that have the page
SHOP_READY = "shop_ready"  # the same: the page that fills a whole shop (owner 2027-01-01)

# key, app route, English label, Telugu-English label, what it is for (for the brain)
CATALOG: tuple[tuple[str, str, str, str, str], ...] = (
    # Shop tools, straight to the page (the app finds the person's shop). Owner 2026-11-19.
    ("shop_new_bill", "/my-shop/sale", "Counter bill", "కౌంటర్ బిల్లు",
     "counter bill / కౌంటర్ బిల్లు / new bill / కొత్త బిల్లు / bill వేయి: start a new bill for a shop customer right now"),
    ("shop_agents", "/my-shop/agents", "My team", "నా టీమ్",
     "my team / నా టీమ్ / ai agents / my ai agents: the shop's own AI helpers (sales, stock, accounts agents) and what waits for the owner's OK -- open them, never explain what AI agents are"),
    ("shop_items", "/my-shop/items", "Stock & barcodes", "స్టాక్ & బార్‌కోడ్",
     "my items / stock / menu / products / prices of my shop: add, edit, stock count"),
    # Agents instead of pages (design agents-chat-first section 13.5): these two open as chat cards on new apps.
    ("shop_prices", "/my-shop/prices", "Change prices at once", "ధరలు ఒకేసారి మార్చు",
     "change the selling price of my own items (some items to a new rate, or all / a group up or down by a percent or rupees)"),
    (SHOP_READY, "/my-shop/ready", "Fill my shop", "షాప్ అంతా నింపు",
     "ASKODOX fills the person's whole shop by itself: every item of their kind of shop with its unit, a rate estimate and details, also the "
     "empty rates / details of items already there; they only say yes or change a rate. For: I have a chicken shop, put all the items and "
     "rates; I cannot type each item; fill my shop. Never make them list their items one by one when they ask for this"),
    ("shop_stock_in", "/my-shop/stock-in", "Stock & barcodes", "స్టాక్ & బార్‌కోడ్",
     "stock that came into my shop now (enter received quantities), or what is running low and needs ordering"),
    # Owner 2026-12-04: one shop video in the chat -> every product in it with photo + price, ready to confirm.
    ("shop_catalog_video", "/catalog-video", "Items from your video", "వీడియో నుండి ఐటమ్స్",
     "the person sent a VIDEO of their shop / products and wants them listed or sold: 'ఇవన్నీ అమ్మాలి', 'మొత్తం "
     "పెట్టేయ్', 'make a catalogue from this video', 'put all these items in my shop' -- reads every product, photo "
     "and price from that video"),
    # Owner 2026-12-04: the shop's own website (no API) -> its items in ASKODOX, read again every day.
    ("shop_catalog_site", "/catalog-site", "Items from your website", "వెబ్‌సైట్ నుండి ఐటమ్స్",
     "the person gives the link of THEIR OWN shop website and wants its items in ASKODOX: 'naa website idi, items "
     "anni pettu', 'my online store items here too', 'sync my website products' -- reads every item from that site"),
    # Owner 2026-12-04 (Skill Engine, after Meta's Muse agent): no page does it -> ASKODOX makes the tool itself.
    ("skill_make", "/skills", "New skill", "కొత్త స్కిల్",
     "the person wants ASKODOX to do something for them AGAIN AND AGAIN or WHEN something happens, and no other key "
     "here does it: 'tomato kg 30 kanna takkuva aite poddunne cheppu', 'tell me every morning if gold price falls', "
     "'remind me on the 5th of every month', 'check this every day and tell me', 'alert me when ...', 'make a tool "
     "that works out ...'; ANY reminder the person asks for, once or again and again, also from dates found on the "
     "web: 'reminder pettu', 'గుర్తు చేయి', 'share market holidays ki reminder pettu', 'festival mundu roju cheppu' "
     "-- ASKODOX makes a new skill for it and the person only says yes / change / no (అవును / సరిచెయ్యి / కాదు, no ఆపు). Never say a reminder is set: "
     "it is set only after their yes"),
    ("kit_make", "/me/auto-setup", "Business kit", "బిజినెస్ కిట్",
     "the person runs or starts an UNUSUAL kind of business or service (not an ordinary shop) and wants ASKODOX set "
     "up for it: 'nenu drone tho polalaki mandu kotte service chestanu', 'I run a mobile car wash van', 'I do "
     "event drone shoots' -- ASKODOX makes a business kit (pages, item details, customer questions) for it"),
    ("my_skills", "/skills", "My auto jobs", "నా ఆటో పనులు",
     "my skills: the skills / tools / reminders ASKODOX made for me, 'show my reminders', 'naa reminders chupinchu', "
     "'which reminders did I set', ready skills, pause / stop / remove one"),
    # Owner 2026-12-22: "I bought goods, upload this bill in my chicken shop" was only talked about. The newer app answers
    # this key with a card in the chat; an older one opens the camera page, which reads the same photo.
    ("shop_purchase_bill", "/my-shop/camera-work", "Do it with the camera", "కెమెరాతో పని",
     "enter / upload / save a bill of goods the person BOUGHT for their shop (supplier's bill or slip photo, sent now or "
     "earlier in this chat) into the shop's purchases and stock; not a bill they give a customer, not a bill for home"),
    ("shop_suppliers", "/my-shop/suppliers", "Purchases", "కొనుగోళ్లు",
     "see suppliers, old purchase bills, stock bought, supplier ledger"),
    ("shop_expiry", "/my-shop/expiry", "Expiry & stock value", "ఎక్స్‌పైరీ & స్టాక్ విలువ",
     "items expiring soon, stock value"),
    ("shop_customers", "/my-shop/customers", "Customer list", "కస్టమర్ల లిస్ట్",
     "my shop's customers, baaki / credit / dues, who owes me"),
    # Owner 2026-12-30: asked where his kept bill is, the chat named the page of what customers owe, the nearest name it had.
    ("to_pay_list", "/me/due-reminders", "Reminders", "గుర్తులు",
     "the page of everything ASKODOX reminds THIS person of: tablets, a visit, a service, and what they have to PAY (supplier's bill, rent, EMI, fee); "
     "never what customers owe the shop (that is shop_dues)"),
    ("shop_dues", "/my-shop/dues", "Baaki reminders", "బాకీ గుర్తులు",
     "remind customers who owe me (baaki / credit due date), send baaki reminder on WhatsApp, overdue credit"),
    ("shop_bills", "/my-shop/bills", "Bills", "బిల్లులు",
     "bills / invoices my shop issued, today's bills, reprint or share a bill"),
    ("shop_day", "/my-shop/day", "Close the day", "రోజు ముగింపు", "today's sales total, cash count, close the day"),
    ("shop_gst", "/my-shop/gst", "GST report", "GST రిపోర్ట్", "my shop's GST summary / report"),
    ("shop_staff", "/my-shop/staff", "Staff & roles", "సిబ్బంది & పాత్రలు", "add or change my shop staff and their roles"),
    # Owner canvas 2026-11-29 (StaffAdd): "Sujatha came today, mark attendance" opens today's attendance.
    ("shop_attendance", "/my-shop/attendance", "Today's attendance", "ఈ రోజు హాజరు",
     "mark today's staff attendance: a worker came today, who is absent, half day, staff present list"),
    ("shop_salary", "/my-shop/salary", "Salary & advance", "జీతాలు & అడ్వాన్స్",
     "salary / advance given to my shop's worker, how much salary to give this month"),
    # Owner phone test 2026-12-18 (tailoring shop, milk booth): the answer named Job cards / Monthly members but the
    # button opened Bills -- there was no button for the kit's ways 3-5.
    ("shop_jobs", "/my-shop/jobs", "Job cards", "జాబ్ కార్డ్స్",
     "job cards: clothes / items taken in for stitching, repair or service, token number, ready date, tell the "
     "customer when it is ready (tailor, repair shop, laundry, service centre)"),
    ("shop_bookings", "/my-shop/bookings", "Bookings", "బుకింగ్స్",
     "appointments and bookings: who comes when, chairs / rooms / slots, beauty parlour, salon, clinic, lodge rooms"),
    ("shop_monthly", "/my-shop/monthly", "Monthly members", "నెలవారీ సభ్యులు",
     "monthly customers and their dues: milk booth (daily litres, monthly bill), tiffin / mess, newspaper, water can, "
     "tuition fees, who paid this month"),
    # Owner canvas 2026-11-29 (Order): a spoken order split among the staff (each part -> a task to its usual person).
    ("shop_order_split", "/my-shop/split", "Split an order", "ఆర్డర్ పంచు",
     "split a spoken order among my staff: which worker makes / packs which item, send each part as a task to them"),
    ("shop_printer", "/my-shop/printer", "Printer", "ప్రింటర్", "connect or test the bill printer"),
    # QR print (owner 2026-12-13): customers send files by the shop's print QR; the shop prints and gets paid to its own UPI.
    ("shop_print", "/my-shop/print", "Print orders", "ప్రింట్ ఆర్డర్లు",
     "my xerox / print shop takes print orders from customers' phones: set page rates, print QR stand, connect the "
     "shop computer, see and print the files customers sent"),
    ("shop_orders", "/my-shop/orders", "Incoming orders", "వచ్చిన ఆర్డర్లు",
     "orders customers placed at my shop (table, parcel, delivery): accept, kitchen, ready"),
    ("shop_send", "/my-shop/send", "Send delivery", "డెలివరీ పంపు",
     "send a parcel / item from my shop to a place with my own delivery person, ask who is free to go"),
    ("shop_tables", "/my-shop/tables", "Tables", "టేబుల్స్", "restaurant tables, KOT, table bills"),
    ("shop_kitchen", "/my-shop/kitchen", "Kitchen (KOT)", "వంటగది KOT", "kitchen display of running orders"),
    ("shop_collect", "/my-shop/collect", "Collect by UPI", "UPI తో కట్టించుకోండి", "show my QR / ask a customer to pay by UPI"),
    ("shop_advance", "/my-shop/advance", "Shop advance", "షాప్ అడ్వాన్స్", "customer advances kept with my shop"),
    ("shop_selfshop", "/my-shop/selfshop", "Self-shopping", "సెల్ఫ్ షాపింగ్", "customers scan and shop by themselves in my shop"),
    # Owner 2026-12-04: a phone / tablet on the entrance desk takes orders, shows the owner's UPI QR, gives a token.
    ("shop_camera_eyes", "/my-shop/camera-eyes", "Camera", "కెమెరా",
     "set up a camera for my shop: put a camera, look what happens and give a report, or tell what work a camera must do "
     "with this phone, an old phone or CCTV / DVR, and see the moments; my shop CCTV / DVR counts goods unloaded, birds, people at the door, reads the scale, night guard alert; "
     "camera phone: pick back / front / both camera, keeps recording with the screen off or phone locked, "
     "hide the picture to save battery, flash light turns on by itself at night"),
    # Owner 2026-12-11: show it to the camera -> the page's work is done (items, supplier / our / customer bill, return,
    # a shop video's best scenes as a voice video). Design: docs/designs/camera-work/design_draft.md.
    ("shop_camera_work", "/my-shop/camera-work", "Do it with the camera", "కెమెరాతో పని",
     "show a product, shelf, menu board, our own sale bill / hand slip, a bill a customer brought back "
     "for a return, or a shop video to the camera and it is entered; best scenes made into a video with voice"),
    # Owner 2026-12-11: camera + on-phone AI jobs for the shop (line / gate count, ripe / raw, night guard holds back
    # cats and dogs). Design: docs/designs/camera-ai-modes/design_draft.md.
    ("shop_camera_ai", "/my-shop/camera-ai", "Camera AI", "కెమెరా AI",
     "count people / customers / goods / animals passing a line or gate with the phone camera, ripe / raw tomato or "
     "mango count by colour, night guard that no longer rings for a cat or dog"),
    ("shop_desk_phone", "/my-shop/deskphone", "ASKODOX Desk", "ASKODOX డెస్క్",
     "Desk పెట్టు / entrance desk phone / kiosk / tablet at the counter where customers read the menu, talk, order, "
     "confirm and pay by UPI or cash by themselves and get a token"),
    ("shop_payment_alerts", "/my-shop/payment-alerts", "Payment alerts", "పేమెంట్ అలర్ట్స్",
     "payment voice for the shop: who hears it, voice, quiet time"),
    ("pos_bill", "/pos", "Billing / POS", "Bill వేయండి (POS)",
     "the shop counter home (list of my shops, set up a shop): open the shop counter, stock, GST bills, KOT for a restaurant"),
    ("pos_payment_alerts", "/me/payments/phone", "Payment voice alerts", "Payment voice alerts",
     "UPI payment sound alerts for the shop (soundbox on the phone): turn payment-app / bank SMS alerts on, set up notification access"),
    # Owner 2026-12-16: one switch, no Gmail connect, no forwarding (the phone reads its own mail app's notification).
    ("payment_mail", "/me/payments/phone", "Bank mails in payment voice", "బ్యాంక్ మెయిల్స్ వినిపించు",
     "say bank alert e-mails (Gmail, Outlook ...) as payments: one ON / OFF switch on My phone payments, no Gmail "
     "connect, no forwarding, no password; only bank mails are read, from the phone's own mail notification"),
    # Owner 2026-12-08: ASKODOX as the phone's digital assistant + optional ASKODOX home screen (one-time setup).
    ("phone_os_setup", "/phone-os", "ASKODOX phone setup", "ASKODOX phone setup",
     "make ASKODOX the phone's default / digital assistant (open it from any app with the assistant gesture or power "
     "button), Hey Asko, ASKODOX launcher / home screen, one-time permissions setup (notifications, battery, mic, camera)"),
    ("crm", "/crm", "Customers & leads (CRM)", "Customers & Leads (CRM)",
     "business customers, leads, follow-ups, quotations, complaints"),
    ("my_listings", "/listings/mine", "My listings", "నా Listings",
     "the user's own items / products / property / vehicles they are selling or renting out"),
    ("orders_mine", "/orders/mine", "My orders", "నా Orders",
     "requests / orders the user sent as a buyer"),
    ("orders_incoming", "/orders/incoming", "Incoming orders", "వచ్చిన ఆర్డర్లు",
     "orders / requests customers sent to the user as a seller or provider"),
    ("rides_parcels", "/mobility", "Rides & parcels", "Rides & Parcels",
     "book a ride, send a parcel or courier, goods transport (mini truck, tempo, lorry, packers and movers), "
     "or register / work as a driver or delivery partner"),
    ("upload_video", "/videos/native", "ASKODOX videos", "ASKODOX Videos",
     "post / upload a video to ASKODOX, watch ASKODOX videos, manage the user's own videos"),
    ("business_creations", "/business/creations", "My Creations", "నా Creations",
     "write a social post, offer text, product description, poster text or reel script for the business"),
    ("business_promotions", "/business/promotions", "Promotions", "Promotions",
     "run an offer / promotion / discount campaign for the business"),
    ("business_hub", "/business", "My Business", "నా Business",
     "the user's business dashboard, analytics, business settings"),
    ("ai_credits", "/me/ai-credits", "AI Credits", "AI Credits",
     "AI credit balance, recharge, usage history"),
    ("payment_methods", "/me/payment-methods", "My payment methods", "నా Payment methods",
     "add or change the user's own UPI ID / QR / bank details to receive money"),
    ("finance", "/me/finance", "Tax & money tools", "Tax & Money tools",
     "income tax / GST calculators, personal money tools"),
    ("roles", "/profile/roles", "My roles", "నా Roles",
     "become or change role: seller, service provider, job seeker, employer, buyer"),
    ("verification", "/verification", "Verification (KYC)", "Verification (KYC)",
     "verify identity / business documents, KYC, GST / PAN verification"),
    ("opportunities", "/opportunities", "Opportunities", "Opportunities",
     "demand near the user that their business could serve, leads for sellers"),
    ("profile_memory", "/profile/memory", "What ASKODOX remembers", "ASKODOX గుర్తుంచుకున్నవి",
     "see or delete what the assistant remembers about the user, personalization"),
    ("notification_settings", "/settings/notifications", "Notification settings", "Notification settings",
     "turn notifications / alerts on or off"),
    ("rights_help", "/rights", "Rights help", "హక్కుల సహాయం",
     "police / traffic police / arrest / FIR / complaint not taken / government officer inspection: open the law points "
     "page (your rights, what the officer may do, what you must do, never do)"),
    # Owner 2026-12-07: money study library (pictures + rules). The chat answers the question itself first; the button
    # only opens the topic to read.
    ("money_study", "/learn/money", "Money study", "డబ్బు చదువు",
     "learn insurance (term / health / motor / claim ratios / claims), loans (EMI, APR, gold / home / personal / "
     "business loans, loan apps, EMI trouble), credit cards, CIBIL score, money frauds, savings: topics with "
     "pictures, rules and a loan offers comparison"),
    ("agent_study", "/learn/agents", "Agents study", "ఏజెంట్ల చదువు",
     "for insurance / policy agents (POSP), loan agents (DSA) and real estate agents / brokers, mutual fund "
     "distributors: what they need, what to ask customers, documents, loan processing steps, comparison, care"),
    ("follow_ups", "/me/follow-ups", "My follow-ups", "నా ఫాలో-అప్",
     "the user's follow-up steps from shops / doctors: medicines to take today, exercise, service due, how they are "
     "doing; tick done or say why not"),
    ("face_talk", "/face-talk", "Face to face", "ఫేస్ టు ఫేస్",
     "talk face to face with someone who speaks another language: the phone sits between two people and ASKODOX "
     "translates both ways, then summarises the talk"),
    ("ask_links", "/ask-links", "AI links", "AI లింక్స్",
     "ask someone something without calling (confirm an order / time / visit / payment): send them an AI link; they "
     "answer in any browser and ASKODOX replies from the user's facts"),
    # Owner 2026-12-03: any Bluetooth glasses / earbuds / neckband play-pause key = the ASKODOX listen button.
    ("glasses_mode", "/glasses", "Glasses Mode", "గ్లాసెస్ మోడ్",
     "smart glasses / AI glasses / Bluetooth earbuds / neckband / headset: talk to ASKODOX hands-free, press the "
     "play-pause button or touch area to ask, connect glasses / గ్లాసెస్ కనెక్ట్"),
    ("privacy", "/privacy", "Privacy & data", "Privacy & Data",
     "export or delete the user's data or account"),
    ("watchlist", "/watchlist", "Watchlist", "Watchlist",
     "items the user is watching / waiting for price drop or availability"),
    ("updates", "/updates", "Updates", "Updates",
     "status of the user's requests, notifications inbox"),
    ("my_money", "/money", "My money", "నా Money",
     "money in and out: payments received / paid, bank debit and credit alerts seen on this phone, bills paid "
     "(current / electricity bill, recharge, EMI, premium), bills that came and upcoming dues"),
    # Camera cash counting was REMOVED (owner 2026-12-07: slower than counting by hand; keep only if faster than a
    # counting machine). The chat never sends anyone to it.
    # Owner 2026-12-03: record a video / reel with a frame guide -- no motor tripod needed.
    # Owner 2026-12-12: the talking friend (docs/designs/askodox-buddy).
    ("buddy", "/me/buddy", "My talking friend", "నా బొమ్మ",
     "a cute talking friend to play with: a chick, calf, puppy or baby elephant that says the person's words back in a funny voice, eats, laughs when tickled and makes a 10 second video to share"),
    # Owner 2026-12-11: Camera AI for everyone, on the phone (no shop needed).
    ("camera_ai", "/me/camera-ai", "Camera AI", "కెమెరా AI",
     "count cattle / buffaloes / sheep / hens at the farm gate and say which did not come back, ripe / raw tomato count, "
     "while driving say slow down / red signal / vehicle close ahead / sleepy, baby crying or elder fell alert to my "
     "other phone, animal close to giving birth, exercise / skipping count"),
    ("creator_camera", "/me/creator-camera", "Creator Camera", "క్రియేటర్ కెమెరా",
     "record a video / reel / vlog / product video by myself, selfie or back camera, am I in the frame, tripod that "
     "follows me: the phone tells where to stand, pauses when you leave the frame and goes on when you are back, "
     "earbuds button pauses, pinch to zoom, then the video is saved inside ASKODOX (my videos, not the gallery), post "
     "in ASKODOX or share"),
    # Owner 2026-12-01: count ANY thing from a phone photo (bricks, bottles, sacks, eggs, items on a counter /
    # shelf / basket); a dot on each one to fix by tapping. Lengths = Photo measure in the same Tools page.
    # Owner 2026-12-04: the shop's name alone -> ASKODOX fills the whole shop setup; the person only says yes.
    ("auto_shop_setup", "/me/auto-setup", "Shop setup", "షాప్ సెటప్",
     "start / register / add / open my shop or business on ASKODOX, new shop, షాప్ పెట్టాలి, my shop name is X: say the "
     "name (or a board photo) and ASKODOX fills kind, description, hours, place; the user only says yes"),
    # Owner 2026-12-06: the sign-up interview can be (re)started any time, also by people who signed up before it.
    ("about_me_interview", "/me/interview", "Tell ASKODOX about you", "నా గురించి చెబుతాను",
     "tell ASKODOX about me / introduce myself / set up my app for me / interview / నా గురించి చెబుతాను / నా వివరాలు "
     "చెప్పాలి / మళ్లీ సెటప్ చేయి: a short talk (what I do, my shops, staff, my day, vehicle, family) fills Me + My "
     "Business, shows it, saves only after one yes, then names the features that fit"),
    # Owner 2026-12-07: ASKODOX Mentor -- business / job / money mentor that reads the person's real facts and ends
    # every answer with ONE ready setup (yes / change / no).
    ("mentor", "/mentor", "Mentor", "మెంటార్",
     "mentor / సలహా ఇవ్వు / guide me / how to grow my shop, more sales, pricing, collect baaki, manage staff, this week's "
     "review, start a new business, licences, first customers, find a job, resume, interview, hire a worker, save money: "
     "advice from the person's own numbers + one ready setup, yes / change / no"),
    # Owner 2026-12-07: Reel Machine -- reels made on a schedule from the shop's own items (or the person's photos),
    # ready by themselves at the time, out only after the person's yes.
    ("reel_machine", "/reels/auto", "Auto reels", "ఆటో రీల్స్",
     "auto reel / రీల్ చేయి ప్రతి వారం / schedule reels / reel machine / make reels of my items every day or Monday / "
     "offer reel / new items reel / WhatsApp status video of my shop / ప్రతి రోజు రీల్ / వీడియోలు ఆటోమేటిక్‌గా: reels from the "
     "shop's own items and prices, ready at the set time, the person only says yes / change / no"),
    # Owner 2026-12-04: the person's agents report what happened and ask one yes / no each (like a team meeting).
    ("agents_meeting", "/meeting", "Today's meeting", "ఈ రోజు Meeting",
     "meeting / మీటింగ్ పెట్టు / what did my agents do / today's update / team update / report of my work, orders, "
     "bills, baaki, stock, staff: each agent says what happened and asks one yes / no"),
    ("photo_count", "/tools/count", "Count from photo", "ఫోటోతో లెక్క",
     "count these / ఇవి లెక్కపెట్టు / ఎన్ని ఉన్నాయి / how many bricks, bottles, bags, eggs, pipes, boxes, items on the "
     "counter or shelf: one photo -> how many, a dot on each, add more photos"),
    # Owner 2026-12-11 ("AI decides every action"): the phone's own measuring / checking tools open only when the
    # AI picks them by meaning -- the app's old word router acts alone only when the AI gave no answer.
    ("smart_level", "/tools/level", "Level", "లెవెల్",
     "is this shelf / wall / photo frame / floor / table straight or tilted, spirit level, bubble level, slope of a "
     "surface: the phone itself shows how level it is"),
    ("smart_protractor", "/tools/protractor", "Angle", "కోణం",
     "measure an angle / slope / bend: what angle is this pipe / roof / ladder -- the phone itself measures it"),
    ("smart_area", "/tools/calc/area", "Area", "వైశాల్యం",
     "work out the area of a room / plot / wall / floor from its lengths: square feet, square metres, gajam"),
    ("smart_inspect", "/tools/inspect", "Photo check", "ఫోటో చెక్",
     "look at THIS thing in a photo and tell its condition: is this chicken / fish / fruit fresh, is this leaf "
     "diseased, is this crack serious, how is this animal -- one photo, a careful look, never a certificate"),
    ("vehicle_report", "/tools/vehicle-report", "Vehicle walk-around", "వాహనం చెక్",
     "walk around a car / bike / scooter with the phone and get a photo report of dents, scratches, tyres before "
     "buying, renting or handing it over"),
    ("smart_devices", "/devices", "My devices", "నా డివైసులు",
     "connect a Bluetooth weighing scale, thermometer, printer or other device to the phone, see the connected "
     "devices and their live readings"),
    # Owner 2026-12-07: a seller is a buyer too -- the home side's pages, so the chat (and the sign-up interview's
    # "way out" for a home problem) can open them.
    ("family_list", "/me/family-list", "Family list", "కుటుంబ లిస్ట్",
     "one shopping list on every phone at home: someone writes milk / rice, whoever buys ticks it, nothing bought "
     "twice; family members added by their number"),
    ("kitchen_stock", "/me/kitchen", "Kitchen stock", "వంటగది స్టాక్",
     "what is left at home (rice, dal, oil...), each with its own low level; the buy list of what is low or over; "
     "the month's grocery spend"),
    ("bills_vault", "/me/vault", "Bills & warranty", "బిల్లులు & వారంటీ",
     "photo of a bill / warranty card of a bike, car, fridge, phone: purchase date and warranty end read and kept on "
     "the phone, reminder before the warranty ends, show it at the service centre"),
    (WRONG_PAYMENT, "/me/wrong-payment", "Write the complaint", "ఫిర్యాదు రాసిపెట్టు",
     "money the person SENT that went to a wrong number / wrong person / as a wrong amount, a payment they were cheated "
     "into or never made, or money cut but not received. NOT opened by itself: give the full steps in the reply as "
     "usual (never one line); the button under it writes the bank complaint from the phone's own payment message"),
    ("my_home", "/me/home", "My home", "నా ఇల్లు",
     "home in one place: kitchen stock, bills & warranty, month groceries, family list, what is due this week"),
    ("my_bills", "/me/bills", "My bills", "నా Bills",
     "my bill / నా బిల్లు: bills sent to the user by shops, pay or settle a bill later"),
    ("my_returns", "/me/returns", "My returns", "నా రిటర్న్స్",
     "return / రిటర్న్ / తిరిగి ఇవ్వాలి / వాపస్ / exchange / damaged or wrong item / refund from a shop: ask the shop to "
     "take back items from a bill at ANY hour, pickup from home or bring it, track it, refund"),
    ("shop_returns", "/my-shop/returns", "Returns", "రిటర్న్స్",
     "shop returns / customer wants to return / రిటర్న్ వచ్చింది / return rules (\"7 రోజుల్లో రిటర్న్\", \"no returns on "
     "vegetables\"): returns customers asked, yes / no, send pickup, received + refund"),
    ("product_check", "/me/product-check", "Product check", "వస్తువు చెక్",
     "is this product original / duplicate / అసలా నకిలీనా / fake cosmetic / expired / check label, batch, expiry, seal: "
     "photos of the pack -> what looks off + how to verify with the brand (never says genuine or fake)"),
    ("group_buy", "/group-buy", "Buy together", "కలిసి కొనుగోలు",
     "buy together / group buy / కలిసి కొందాం / wholesale price for families or neighbours / join a group code: "
     "groups that reach a shop's bulk quantity get the bulk price each"),
    ("shop_bargains", "/my-shop/bargains", "Bargain requests", "బేరాలు",
     "shop price asks / bargaining / బేరం / discount rule (\"5% వరకు తగ్గించు\", \"10 kg పైన 8%\", \"బేరం లేదు\"): buyers' "
     "price offers, yes / no / my price, the shop's own discount rule"),
    ("my_payments", "/me/payments", "Payments", "Payments",
     "payments hub: phone payments, own payment methods, bills"),
    # QR print (owner 2026-12-13): a customer wants a file / photo / document printed at a shop.
    ("print_files", "/order-desk/print", "Send a file to print", "ప్రింట్‌కి ఫైల్ పంపు",
     "get a file, PDF, photo or document printed / xerox at a nearby shop: send it from the phone, see the price, "
     "pay the shop, collect it"),
    ("order_with_code", "/order-desk/enter", "Order with shop code / QR", "Shop code / QR తో Order",
     "order at a table or counter by entering a shop's order code or scanning its QR"),
    ("send_offer", "/notices/new", "Send an offer", "ఆఫర్ పంపు",
     "tell MANY people at once about my shop's offer: 'ఆఫర్ అందరికీ పంపు', 'daggarlo vallaki offer cheppu', 'notify my "
     "customers', 'send a notification to people nearby', 'advertise today's price' -- ASKODOX writes it with a picture, "
     "counts the people and the price, and sends it only after their yes"),
    ("following_shops", "/me/following", "Shops I follow", "నేను Follow చేసే Shops",
     "shops the user follows, their posts and offers"),
    ("buyer_agent", "/me/agent", "My shopping assistant", "నా Shopping assistant",
     "ask about the user's own orders, bills and spending in one place"),
    ("report_problem", "/me/ideas", "Report a problem / feedback", "Problem report / Feedback",
     "report a bug, send feedback or an idea to the ASKODOX team"),
    ("talk_rooms", "/talk", "Talk", "Talk",
     "anonymous topic rooms to chat with other people (18+)"),
    ("profile", "/profile", "Profile", "Profile",
     "the user's profile, addresses, phone numbers, staff workspace, settings"),
    # Owner 2026-12-19: light / dark / same as phone. The app SETS the asked one when the page opens (it can be
    # changed back there, nothing else changes), so the reply may say it is set.
    # Owner 2026-12-19: the today board (shop time, today's numbers, month target mountain, savings jar, attendance garden).
    ("shop_today_board", "/my-shop/today", "Today board", "ఈ రోజు బోర్డు",
     "the shop's today board: 'ee roju board', 'today board', 'how is today going', 'naa target entha ayindi', "
     "'savings jar', 'who came on time this week', 'live work' -- shop time, today's sales / cash / UPI / low stock, "
     "the month's target, the savings jar and the attendance garden on one page"),
    ("theme_dark", "/me/theme/dark", "Dark theme", "డార్క్ థీమ్",
     "the person wants the app DARK: 'dark theme pettu', 'night mode', 'black screen kavali', 'eyes are hurting at "
     "night, make it dark' -- sets the dark look"),
    ("theme_light", "/me/theme/light", "Light theme", "వైట్ థీమ్",
     "the person wants the app LIGHT / white again: 'white theme', 'light mode', 'dark theesey' -- sets the light look"),
    ("theme_phone", "/me/theme/phone", "Theme like the phone", "ఫోన్ లాగా థీమ్",
     "the person wants the app to follow the phone's own dark mode setting: 'phone lage', 'same as phone', "
     "'automatic theme' -- dark when the phone is dark, light when it is not"),
    ("theme", "/me/theme", "Theme", "థీమ్",
     "the person asks about the app's colours / theme without saying which one: 'theme marchali', 'colours change "
     "cheyyali' -- opens the three choices"),
)

# Owner 2026-12-20: bank mails in the payment voice are hidden for now (env ASKODOX_BANK_MAIL=on brings them back): the
# chat never offers or explains them while off.
if not bank_mail_on():
    CATALOG = tuple(row for row in CATALOG if row[0] != "payment_mail")

_BY_KEY = {row[0]: row for row in CATALOG}

# Which of the 7 groups (+ the manager) looks after each chat key (owner 2026-12-22, design
# docs/designs/agents-chat-first/ section 11). GROUPS, not agents: permissions still come only from
# pos_agents.AGENTS and the POS roles. A page with a button in the app has the SAME group as its button there
# (lib/features/agents/agent_pages.dart; test_chat_actions compares the two, owner 2026-12-26).
# A new CATALOG key needs a group here (test_chat_actions fails otherwise).
AGENT_GROUPS: tuple[str, ...] = ('shop', 'money', 'people', 'orders', 'camera', 'marketing', 'me', 'manager')
AGENT_OF: dict[str, str] = {
    # shop
    'shop_prices': 'shop',
    'shop_ready': 'shop',
    'shop_stock_in': 'shop',
    'shop_purchase_bill': 'shop',
    'shop_new_bill': 'shop',
    'shop_items': 'shop',
    'shop_catalog_video': 'shop',
    'shop_catalog_site': 'shop',
    'kit_make': 'shop',
    'shop_suppliers': 'shop',
    'shop_expiry': 'shop',
    'shop_bills': 'shop',
    'shop_printer': 'shop',
    'shop_print': 'shop',
    'shop_selfshop': 'shop',
    'shop_desk_phone': 'shop',
    'pos_bill': 'shop',
    'business_hub': 'shop',
    'auto_shop_setup': 'shop',
    'my_listings': 'shop',
    'shop_jobs': 'shop',
    'shop_tables': 'shop',
    'shop_kitchen': 'shop',
    'shop_bookings': 'shop',
    'shop_monthly': 'shop',
    # money
    'shop_day': 'money',
    'shop_gst': 'money',
    'shop_dues': 'money',
    'to_pay_list': 'money',
    'shop_collect': 'money',
    'shop_advance': 'money',
    'shop_payment_alerts': 'money',
    'pos_payment_alerts': 'money',
    'ai_credits': 'money',
    'payment_methods': 'money',
    'finance': 'money',
    'my_money': 'money',
    'my_bills': 'money',
    'my_payments': 'money',
    'bills_vault': 'money',
    'wrong_payment': 'money',
    # people
    'shop_agents': 'people',
    'shop_staff': 'people',
    'shop_attendance': 'people',
    'shop_salary': 'people',
    'opportunities': 'people',
    'roles': 'people',
    'verification': 'people',
    'shop_order_split': 'people',
    # orders
    'shop_send': 'orders',
    'shop_returns': 'orders',
    'shop_orders': 'orders',
    'orders_mine': 'orders',
    'orders_incoming': 'orders',
    'rides_parcels': 'orders',
    'my_returns': 'orders',
    'group_buy': 'orders',
    'shop_bargains': 'orders',
    'print_files': 'orders',
    'order_with_code': 'orders',
    'following_shops': 'orders',
    'follow_ups': 'orders',
    'updates': 'orders',
    # camera
    'shop_camera_eyes': 'camera',
    'shop_camera_work': 'camera',
    'shop_camera_ai': 'camera',
    'camera_ai': 'camera',
    'creator_camera': 'camera',
    'photo_count': 'camera',
    'smart_level': 'camera',
    'smart_protractor': 'camera',
    'smart_area': 'camera',
    'smart_inspect': 'camera',
    'vehicle_report': 'camera',
    'smart_devices': 'camera',
    'product_check': 'camera',
    'glasses_mode': 'camera',
    # marketing
    'crm': 'marketing',
    'shop_customers': 'marketing',
    'upload_video': 'marketing',
    'business_creations': 'marketing',
    'business_promotions': 'marketing',
    'reel_machine': 'marketing',
    'send_offer': 'marketing',
    'talk_rooms': 'marketing',
    # me
    'money_study': 'me',
    'phone_os_setup': 'me',
    'profile_memory': 'me',
    'notification_settings': 'me',
    'rights_help': 'me',
    'face_talk': 'me',
    'ask_links': 'me',
    'privacy': 'me',
    'watchlist': 'me',
    'buddy': 'me',
    'about_me_interview': 'me',
    'family_list': 'me',
    'kitchen_stock': 'me',
    'my_home': 'me',
    'buyer_agent': 'me',
    'report_problem': 'me',
    'profile': 'me',
    'theme_dark': 'me',
    'theme_light': 'me',
    'theme_phone': 'me',
    'theme': 'me',
    # manager
    'shop_today_board': 'manager',
    'agent_study': 'manager',
    'skill_make': 'manager',
    'my_skills': 'manager',
    'mentor': 'manager',
    'agents_meeting': 'manager',
}

_KEY = re.compile(r"^[a-z_]{2,40}$")

# Release phase (owner decision 2026-11-04). A Phase 1 app sends the capability
# PHASE1_CAPABILITY; it hides the Phase 2 screens (business tools / POS, rides,
# roles, KYC, money tools, own video uploads), so the brain is offered -- and may
# return -- only these destinations. Old APKs and Phase 2 builds get the whole catalog.
PHASE1_CAPABILITY = "phase1_only"
SHOP_TOOL_KEYS = frozenset(row[0] for row in CATALOG if row[1].startswith("/my-shop/") and row[0] != SHOP_READY)
PHASE1_KEYS = SHOP_TOOL_KEYS | frozenset({
    "pos_bill", "pos_payment_alerts", "crm", "my_bills", "my_money", "my_payments",
    "ai_credits", "payment_methods", "profile_memory", "notification_settings",
    "privacy", "watchlist", "updates", "profile", "family_list", "kitchen_stock", "bills_vault", "to_pay_list", "my_home", "creator_camera", "camera_ai", "buddy", "rights_help", "photo_count", "face_talk", "ask_links",
    "smart_level", "smart_protractor", "smart_area", "smart_inspect", "vehicle_report", "smart_devices",
    "follow_ups", "glasses_mode", "agents_meeting", "auto_shop_setup", "shop_catalog_video", "shop_catalog_site",
    "skill_make", "kit_make", "my_skills", "my_returns", "group_buy", "product_check", "about_me_interview", "mentor",
    "money_study", "agent_study", "reel_machine", "send_offer", "payment_mail", "print_files",  # phone_os_setup out: owner 2026-12-08 23:41
    "theme", "theme_dark", "theme_light", "theme_phone",  # owner 2026-12-19
}) & frozenset(_BY_KEY)  # a key hidden from CATALOG (bank mails, owner 2026-12-20) is never offered


# ASKODOX Shopping switch ON in a Phase 1 build (owner 2026-11-19): a registered business person can ALSO open the
# shop tools (counter / new bill, payment alerts, customers, bills, money, payments) by talking. Only routes that
# exist in a Phase 1 app (POS routes ship there since 2026-11-18) -- never a button to a screen the build lacks.
SHOPPING_CAPABILITY = "shopping_tools"
SHOPPING_KEYS = PHASE1_KEYS | frozenset({
    "pos_bill", "pos_payment_alerts", "crm", "my_bills", "my_money", "my_payments",
})


def keys_for(capabilities) -> Optional[frozenset]:
    """None = the whole catalog (Phase 2 / old builds); else the keys this build may open."""
    caps = capabilities or ()
    if PHASE1_CAPABILITY not in caps:
        return None
    keys = SHOPPING_KEYS if SHOPPING_CAPABILITY in caps else PHASE1_KEYS
    # A page of this release only: the app says it has it, and that it is open for this person (staff / testers first).
    return keys | {k for k in (WRONG_PAYMENT, SHOP_READY) if k in caps}


def _rows(phase1_only=False):
    allowed = PHASE1_KEYS if phase1_only is True else (phase1_only or None)
    return [row for row in CATALOG if not allowed or row[0] in allowed]


AUTO_OPEN_CAPABILITY = "auto_open"


def prompt_block(phase1_only=False, auto_open: bool = False) -> str:
    lines = "\n".join(f"- {key}: {about}" for key, _route, _en, _te, about in _rows(phase1_only))
    if auto_open:
        # Owner 2026-11-20: the app opens the named screen by itself -- the reply never asks for a tap.
        return (
            "APP ACTIONS: if (and only if) the user asks to DO, OPEN, MANAGE or SET UP one of these ASKODOX features "
            "(not just to find or buy something -- searches stay searches), also return app_action = "
            '{"key": "<one key below>"}. The app OPENS that screen by itself at once: reply with ONE short line '
            'naming it (e.g. "Opening a new bill." / "కొత్త బిల్లు తెరుస్తున్నాను."). Never tell the user to tap a '
            'button. A bare feature name or "my <feature>" (e.g. "new bill", "cash bill", "my ai agents", "stock", '
            '"staff") IS a request to open it; do not explain the general concept and do not ask which kind. '
            "Pick by meaning in any language; if none fits clearly, omit app_action. Never claim anything was saved. "
            "A thing to buy or find whose name only SOUNDS like a feature (a CCTV / CC camera is not the Creator "
            "Camera) is a search: no app_action.\n"
            + lines + "\n"
        )
    return (
        "APP ACTIONS: if (and only if) the user asks to DO, OPEN, MANAGE or SET UP one of these ASKODOX features "
        "(not just to find or buy something -- searches stay searches), also return app_action = "
        '{"key": "<one key below>"} and keep the reply to one short line saying what they can do there. '
        'A bare feature name or "my <feature>" (e.g. "new bill", "my ai agents", "stock", "staff") IS a request to '
        "open it: return the app_action; do not explain the general concept and do not ask which kind. "
        "Pick by meaning in any language; if none fits clearly, omit app_action. Never claim the screen was "
        "opened or that anything was saved -- the user taps a button to open it.\n" + lines + "\n"
    )


def resolve(raw: Any, telugu: bool = False, phase1_only=False) -> Optional[dict[str, str]]:
    """The model's ``app_action`` -> a known destination, or None."""
    key = raw.get("key") if isinstance(raw, dict) else raw
    key = str(key or "").strip().lower()
    if not _KEY.fullmatch(key) or key not in _BY_KEY:
        return None
    allowed = PHASE1_KEYS if phase1_only is True else (phase1_only or None)
    if allowed and key not in allowed:
        return None
    _key, route, en, te, _about = _BY_KEY[key]
    return {"key": key, "route": route, "label": te if telugu else en}


def routes() -> list[str]:
    return sorted({row[1] for row in CATALOG})


_OPENING = re.compile(r"తెరుస్తున్నా|ఓపెన్ చేస్తున్నా|\bopening\b|खोल रह", re.IGNORECASE)


def promised(reply: Any, capabilities: Any, telugu: bool = False) -> Optional[dict[str, str]]:
    """The AI said "I am opening the <page>" and left the key out: the page it named is opened, so its words come true (owner 2026-12-30:
    "I tapped it, it must show"). Only one page fits = it; else None and nothing is guessed."""
    text = str(reply or "")
    if CAPABILITY not in (capabilities or ()) or not _OPENING.search(text):
        return None
    low, keys = text.casefold(), keys_for(capabilities)
    hits = [(max(len(n) for n in (row[2], row[3]) if n.casefold() in low), row[0]) for row in CATALOG
            if (not keys or row[0] in keys) and any(len(n) > 3 and n.casefold() in low for n in (row[2], row[3]))]
    best = [k for size, k in hits if size == max(h[0] for h in hits)]
    got = resolve(best[0], telugu, keys or False) if len({_BY_KEY[k][1] for k in best}) == 1 else None
    return {**got, "promised": "yes"} if got else None
