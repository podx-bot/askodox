# QR print: customers send files, the shop prints (owner 2026-12-13)

## The ask
The owner sent a screenshot of "Svindo APM" (print.svindo.com, a Kurnool company): a QR stand on a xerox shop's
counter. The customer scans it, sends a file and pays. The file reaches the shop's computer, the printer prints it,
and the money lands in the shop's account ("+₹10 · Today ₹1,290"). Svindo sells shop software at ₹4,999 a year
(₹200 a month for billing only). The owner asked to read about it. After the comparison he said
"అవును, డిజైన్ రాయండి" (yes, write the design) for the one piece ASKODOX lacks: **send a file by QR, pay the owner's
UPI, the shop prints it**.

## Who uses it (every business of the kind, not one shop)
- Xerox / print shops (`printing_xerox`), stationery shops with a printer (kind `stationery`), Mee Seva / online
  service centres (`mee_seva_online_services`), library / reading rooms (`library_reading_room`), and photo studios
  that print photos (`photography`, `photo_videography`).
- Any other shop can switch it on (a staff row's `tools`, like every optional tool).
- Customers: mostly students and people with a form or certificate to print. Most have NO ASKODOX app, so the web
  page path (scan → askodox.com page) is the main path. App users get the same flow inside the app.
- Two cases. A customer standing at the counter (scan → send → pay → collect in minutes). Or one who sends before
  coming ("running late, it is ready when I arrive", like Svindo Print).

## What ASKODOX already has (reuse, never copy)
- Front desk orders `pos_frontdesk.py`: a desk order with stages, token of the day, Live orders page, pushes to
  staff, auto accept by the owner's rules, bill on accept, owner UPI pay link, "I got it", auto steps.
- Shop link page `shop_links.py`: public `askodox.com/s/<slug>`, plain HTML form, no app, no script; orders as
  `weblink-<phone>`, order page `/s/<slug>/o/<token>`.
- Owner UPI QR + payment voice: `pos_payment_alerts.py` collect requests (`ref_key`, +1 paise rule, `matched` by the
  shop phone's own payment notice, owner confirms), `pos_collect_refs.py` kind `desk`.
- Items + rates by quantity (`pos_price_tiers`), GST, bills, day close, reports: the POS core.
- Business Kit `OPTIONAL_TOOLS` (data table: a tool is on for kinds / subs / flows or a staff row's `tools`).
- pypdf, Pillow, cryptography on the server. `file_picker` + the paper scanner (`media_picker` source `scan`) in the
  app. NO print plugin in the app (no `printing` package, no Android PrintManager code).

## Hard limits found
- A browser cannot pick the printer, copies, colour or duplex by script. Chrome started with `--kiosk-printing` prints
  to the DEFAULT printer with no dialog: that is the only no-install "auto print".
- Printing straight from the phone needs native code (Android PrintManager) = a new .aab, not a Shorebird patch.
  Without it the phone can only open the file in its viewer (whose own Print goes to a Wi-Fi printer).
- Word / Excel / PowerPoint cannot be page-counted or turned into PDF on the server (no LibreOffice).
- The shop phone's payment notice is a NOTICE. Owner rule: money is "matched", never "confirmed", until the owner
  confirms. Printing on a notice is a business risk of a few rupees, not a money record.

## Decisions taken by the rules (no owner question needed)
- ASKODOX never holds the money: the customer pays the owner's own UPI.
- No AI anywhere (page count is code), so there is no AI Credits use. Free, like the shop core.
- Files are private papers (Aadhaar copies, certificates). They are kept encrypted on the volume, never in the DB or
  backups, never read by AI, and deleted soon after printing.
- Ends in yes / no / stop. Rates are said in words and confirmed with yes. The customer sees the total and says yes.
  Staff tap once.
- The 3-step design for the new screens.

## One real owner decision (asked at the end, yes / no)
Should printing start BY ITSELF as soon as the payment notice reaches the shop phone (small orders only)? Or only
after one tap at the shop?
