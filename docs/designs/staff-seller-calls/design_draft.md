# Staff seller calls (design draft v1)

Owner 2026-12-20: "మన ఆస్కోడెక్స్‌లో ఇంకా సెల్లర్స్ రిజిస్టర్ అవ్వలేదు ... గూగుల్‌లో వెంటనే వెతికి ఆ సెల్లర్‌కి ఫోన్ చేసి ..."
then "స్టాఫ్ కాల్ కట్టు" (staff call, NOT an automatic AI call: TRAI rules for unsolicited business calls; a
shop trusts a person more).

## 1. What happens
1. A signed-in buyer's search (a saved deal, `GET /deals/{id}/matches`) shows NO ASKODOX seller (no row with
   match_source interest / registered / askodox, no segment registered / individual / ondc) but shows nearby
   Google shops (`nearby_external` / `wider_local`) that have a public phone (Places `nationalPhoneNumber`, added in
   #1090).
2. The server makes ONE staff task (kind `seller_call`, role `seller_support`) for that item + area per India day
   (dedupe key `call:<item>:<area>:<day>`), with up to 3 nearest such shops not called recently, the item, the area,
   the deal id, and a short Telugu script. It is pushed to that role's staff phones by the existing
   `alert_new_task` ("ASKODOX: మీకు కొత్త పని"). Max 30 such tasks a day in total.
3. The staff member opens Staff Workspace -> Tasks (the existing web page in the app): each shop shows name,
   distance, address, a big "📞 కాల్" (tel: link = one tap, their own phone), the script, and outcome buttons:
   చేరారు (joined) / ఆసక్తి లేదు (not interested) / ఎత్తలేదు (no answer) / తప్పు నంబర్ (wrong number).
4. చేరారు asks for the shop's ASKODOX phone number (10 digits). If that number is an ASKODOX account
   (`app-phone-<digits>`), the buyer's request is sent to it as a normal lead (`reserve_notification` + `mark_sent`
   `staffcall:<deal>:<user>`, push on the leads switch). The shop then taps "I can do this" and the EXISTING buyer
   consent flow decides whether contact is shared. If the number has no account yet: 409 "ask them to sign in to
   ASKODOX first, then press చేరారు again".
5. When every shop in the task has an outcome, the task is marked done by itself.

## 2. Repeat calls (never pester a shop)
Table `staff_call_shops (place_id PK, name, phone, last_task_at, tries, outcome, outcome_at)`.
- A shop is put in a task only if: never called; or last outcome no_answer, older than 1 day, tries < 3.
- not_interested / wrong_number: not again for 90 days. joined: never again by this path.
- A shop already in an OPEN task is not put in another.

## 3. Privacy and rules
- Staff see the item, the area and the shops only; never the buyer's name or number (the deal id is internal).
- The script says a customer near <area> asked for <item>, and offers to join ASKODOX free. No promise of
  orders, no price.
- No automatic calls, SMS or WhatsApp from the server. Staff dial themselves.
- Flag `staff.seller_calls` (default on) stops new tasks when off.

## 4. Script (Telugu, shown to staff)
"నమస్తే, నేను ASKODOX యాప్ నుంచి మాట్లాడుతున్నాను. {area} దగ్గర ఒకరు మా యాప్‌లో '{item}' కావాలి అని అడిగారు.
మీ షాప్‌లో ఉంటే, ASKODOX యాప్‌లో ఫ్రీగా చేరండి. చేరాక ఈ కస్టమర్ అడిగింది మీకు నేరుగా వస్తుంది. యాప్ లింక్ పంపనా?"

## 5. Not built (and why)
- Giving the buyer's number to a shop on the phone: the buyer is never asked in chat in v1; the existing in-app
  consent flow shares contact after the shop says "I can do this".
- A join link sent by SMS / WhatsApp from the server (rules on unsolicited messages); staff may share it themselves.
- Automatic AI phone calls (owner chose staff calls).

## 6. Tests
Backend: queue rules (no task when an ASKODOX seller is shown / no phone rows / guest; one task per item+area+day;
3 nearest; cooldowns; daily cap; flag off), outcome endpoint (staff only, task shop only, joined -> lead SENT to
the app account + push, no account -> 409, all outcomes -> task done), script has no buyer data.

## 7. Binding (after 1 fresh review; this is what is built)
Changes from v1 above, from the review:
- WebView: the Staff Workspace page opens `tel:` links with the phone's dialer (`askodox_staff_access.dart`,
  `launchUrl` external). Needs a Shorebird patch.
- No task when the buyer is staff or a tester, a test record, a guest, a health / medicine search, a rude word,
  an ASKODOX seller (registered / individual / ONDC row, not demo) is already shown, or the flag is off.
- Atomic day key `call:<item>:<area>:<day>` (INSERT OR IGNORE); 30 tasks a day in total; one buyer 3 a day.
- Role: env `ASKODOX_STAFF_CALL_ROLE`, else first role with an active staff member of seller_support,
  demand_staff, supervisor, admin. Kind `seller_call` added to staff task kinds.
- Repeat rules: joined / not interested / wrong number = never again by this path; no answer = again after
  20 hours, 3 tries max; a shop already in an unanswered task is not added again.
- Staff answer yes / no (owner's 3 words): "చేరారా?" అవును -> ASKODOX number (prefilled with the Google number)
  -> joined; కాదు -> "ఫోన్ ఎత్తారా?" అవును, వద్దన్నారు (not interested) / కాదు, ఎత్తలేదు (no answer) /
  తప్పు నంబర్. Only staff who can see the task (its role or assignee, or tasks:manage) can answer; the first
  answer claims it. All shops answered -> task DONE.
- Joined with no ASKODOX account yet: kept 7 days; a job every 5 minutes sends the lead once that number signs in
  (instead of the 409 in v1). The account is found by `callee_for_phone`. An existing lead row is set SENT.
  Push key `order:staffcall-<deal>-<seller>:request` (leads switch). Shop daily lead cap counts these leads too.
- Staff push only 08:00-21:00 India time; the task text says call only 10:00-19:00.
- Script names the source honestly ("మీ నంబర్ Google లో చూశాము") and promises no repeat ("వద్దంటే మళ్ళీ కాల్
  చేయము").
- After 30 days a task keeps only Google place ids (names, phones, addresses blanked) -- Places terms.
Not built: per-staff call cap, automatic hour lock on the call button. Owner to check with an advisor that
staff calls from personal SIMs to businesses fit TRAI telemarketing rules before turning this on widely.
