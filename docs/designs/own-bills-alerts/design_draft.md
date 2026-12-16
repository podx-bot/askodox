# Our own bills + GST file, and alerts that reach the owner's phone

Owner 2026-12-16 (Telugu, shortened): "every bill WE pay: its PDF uploaded by itself into its own paper, ready when we pay
GST. Tell us when a quota runs out, an APK build fails, a key must change, affiliate links expire, errors come." Design
pictures approved the same day. Command Center only (server), no app change.

## A. Own bills (services/own_bills.py, routes/own_bills.py, view `ownbills`, heading money)
WHAT: bills ASKODOX itself pays (Claude, Google, Railway, GitHub, ElevenLabs ... any company). Not shops' purchase bills.
HOW A BILL COMES IN
1. By mail: one private address `bills-<10 random>@fwd.askodox.com`. The Mailgun route already sends every mail of that
   domain to POST /api/inbound/paymail/mime; that handler gives recipients starting `bills-` to own_bills.receive (same
   signature + replay check; size limit 12 MB for this recipient only, 2 MB stays for payment mail). Keep attachments that
   really are PDF / JPEG / PNG (magic bytes), max 5 a mail, 60 mails a day. No attachment but bill words -> a row "link only"
   with the vendor's billing page button; links inside a mail are never opened. Gmail's forwarding confirmation -> shown on the
   page, staff say yes, ASKODOX presses Confirm (paymail.gmail_confirmation / click_confirm).
   Sender proof = paymail.check_authentic; not proven = kept, marked "check who sent this", never "ready".
2. By hand on the page: PDF or photo (camera), same reader.
READING: PDF text (pypdf) or the photo reader -> ONE model answer {vendor, bill_no, date, currency, total, gst, our_gstin,
kind bill|receipt}. A value is kept only when it stands in the text (amount, number, date checked in code); the GSTIN is
found by pattern in code. Photos have no text to check: every read field is marked "please look". Nothing read -> file kept,
fields empty, "fill by hand". Every field can be corrected by staff.
STATE: ready (vendor, number, date, amount known, sender proven or uploaded, our GSTIN on it) / check (says what is
missing) / same bill twice (same file hash, or same vendor + number) kept once.
Our GSTIN is typed once on the page (sealed); no GSTIN in code or logs.
RUPEES: a foreign bill keeps its own currency; "rupees the bank cut" is typed by staff, never guessed.
TAX WORDS: a foreign company's bill without Indian GST gets the note "ask the CA: reverse charge may apply". No tax is
calculated and nothing is filed.
MISSING: a company that billed in each of the last 2 months and has no bill this month 5 days after its usual day -> "not
come yet" + its billing page button. No company is assumed before it has billed.
MONTH FILE: ZIP = the PDFs named `2026-12-05_Claude_<number>.pdf` + one Excel list. Download, or the phone's share sheet so
the owner sends it to the CA himself. ASKODOX sends nothing.
STORAGE: file bytes sealed (field_crypt) in table own_bill_files in the main database (so the nightly backup holds them).
PERMISSIONS: finance:view sees and downloads (audited); finance:manage adds, corrects, removes (remove = archived, file
kept 8 years because tax papers must be kept; a wrong non-bill file can be deleted for good with a confirm, audited).

## B. Alerts (services/ops_alerts.py, job `ops_alerts` every 15 min, view `alerts`, heading today)
One table ops_alerts(key unique, kind, level red|orange, title, what to do, view or https link, first / last seen, state
open | later | done, pushed_at). A check reports what is wrong NOW; a key no longer reported closes itself ("fixed").
Checks, each isolated (one failing check never stops the others, and never closes its own alerts when it could not look):
- quota / keys (hourly): api_billing.scan; providers added: Claude (from recorded real calls), ElevenLabs (recorded calls +
  its own subscription answer for characters used / limit; a key not allowed to read it = unknown, not an error).
- builds: GitHub's public API, newest finished run on main of a data list of workflows (APK CI, Live Build, Shorebird, web app,
  uptime); failed -> alert with the run link; next success closes it. 403 / limit = could not look.
- affiliate items (6 hourly): LIVE items whose expires_at passed or comes in 3 days; store PRODUCT pages answering 404 / 410 on
  two looks a day apart (20 items a run). The commission link itself is NEVER opened by the server: programs treat automatic
  clicks as fraud. Blocked / odd answers = unknown. Nothing is switched off by itself.
- errors: client errors in the last hour: same error >= 5 times or >= 3 people.
- own bills: not come yet; day 1-10 of a month: last month's file ready / what is missing.
PUSH: once per alert to active staff with health:view (bills: finance:view) with a linked app number; orange waits from 22:00 to
07:00 India time; more than 3 new at once = one combined push. Later = 24 h quiet. A push opens /admin (existing route).
Home shows open alerts first. No automatic fixing, paying or recharging.

## V2 (binding, after 2 fresh reviews 2026-12-16; overrides the text above)
- Same webhook URL (a second Mailgun route would be one more owner step): body streamed with a 12 MB stop, then 2 MB kept
  for every address that is not `bills-`.
- Sender: DKIM proves only the From domain. Ready needs a domain in `VENDORS` or one staff yes (`trust_sender`).
  Same number in another file = both kept, both asked. A receipt of a listed bill is not counted.
- Files: AES-GCM as bytes, refused without a key, 5 MB a file, 1 GB in all, 20 unproven mails a day; PDF text in a separate
  limited process; Excel words never formulas; file names from safe letters.
- Alerts: `/admin/command-center` route; pushed_at only when a phone took it; a restart closes nothing; downtime needs several
  looks in a row; cancelled builds say nothing; Live Build + Shorebird count on any branch; on / off again is told once in 6 h.
- Errors: server 500s and app screens that failed, counted by PLACE in memory. No error words, no person, so no consent needed.
- "Remove" hides and keeps the file; "this is not a bill" deletes it for good after a confirm.
- Not done: phone share sheet for the ZIP (browsers refuse zips; it is downloaded), bills read from inside mail links.
