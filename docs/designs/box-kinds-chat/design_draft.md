# Box kinds, prefill from the intro, chat room inside every page (owner 2026-12-08)

Owner canvas: https://claude.ai/artifact/JrKsK3XkRXHrHVepdy2CQT (5 boards). Owner said "బాగానే ఉంది" and added: on a page the
eye first tells what the page is, that line goes away, then the page's chat room shows with an example and the words
"anything else you need, say it here, we can talk, I collect the details".

## Problem
1. Every empty box got the SAME kind of help (one line + example). A place box ("ఎక్కడ") said "write Gandhinagar"
   instead of offering a map / current location / saved places. Time boxes, phone boxes, money boxes alike.
2. Boxes stay empty although the person already gave the facts in the sign-up interview (Me + My Business).
3. Inside inner pages the bar opens a one-question sheet; there is no running talk about the page.

## Design (universal: no page-specific code)
### A. Box kind (one Dart function, twin of server `form_fill.topic_of`)
`askodoxBoxKind(label, keyboardType)` -> place | time | phone | money | count | name | text.
Label words in te / hi / en (same lists as the server) + keyboard (phone, number, datetime, streetAddress).
The eye line for an empty box in focus (1.5 s) shows, by kind:
- place: chips = saved places (profile address, shop address from form-fill `values` / `guesses`, location
  controller saved locations), button "ఇప్పుడున్న చోటు" (location controller refresh -> displayLocation), button
  "మ్యాప్‌లో ఎంచుకో" (`AskodoxMapPinPicker.open` -> label). Tap = the label goes into the box.
- time: chips ఇప్పుడే / ఈ రోజు సాయంత్రం 6 / రేపు ఉదయం 9 / రేపు సాయంత్రం 6 / వేరే రోజు (date + time pickers),
  written as plain words in the screen language ("రేపు ఉదయం 9" / "Tomorrow 9 AM"), never a fixed date format the
  page did not ask for. A `datetime` keyboard box gets the same.
- phone / money / count / name / text: today's flow (server hint + own records first + choices). Phone shows the own
  number (records). Nothing ever guessed for a person's name, phone, ids, address or amounts (server `_NO_GUESS`).
### B. Prefill from the intro on page open
When a page with empty, visible, editable boxes opens (not private, not Home, eye open, signed in): ONE form-fill
`want: fill` call with the empty boxes; values that come ONLY from the person's records (`from_records`) are put in.
Search boxes (label / hint with search words) and obscure / read-only boxes are never filled. Then the eye line says
"మీ పరిచయం నుంచి N బాక్సులు నింపాను. సరేనా?" with అవును (keep) / మార్చు (undo all, restores old text). Once per page visit.
Boxes the person already typed in are never touched (value sent, server skips filled).
### C. Chat room inside the page (the Ask sheet becomes a talk)
The bar's words / mic open the sheet as a CHAT: a list of turns (person, ASKODOX answer, chips, filled-box card with
yes / no / stop). Kept in memory per page pattern until "క్లియర్" or app restart; ✕ closes and keeps it. Every turn
still goes through today's order: fill page boxes first, else the page answer (whole-app facts + general knowledge).
### D. First visit of a page
Today: first visit = one eye line (page summary). New: after that line has been shown (or tapped away), the chat
room opens ONCE for that page (same seen list) with a welcome turn: the page line + "ఉదాహరణ: <one example>" +
"ఇంకేమైనా కావాలంటే ఇక్కడే చెప్పండి, మాట్లాడుకుందాం, వివరాలు నేనే సేకరిస్తా." Example = the first empty box's
server hint, else the screen help's first step. Eye closed = nothing opens by itself.

## Limits / not built
- Kind from words is a guess; a page whose box label carries no kind word stays "text" (today's help).
- Date chips write words, not a picker value: pages that parse a strict date keep their own pickers.
- Chat turns are not stored on the server.

## Goldfish review (1 fresh reviewer) -> decisions
1. Prefill could put the owner's own name / phone / address into a CUSTOMER / staff / supplier box -> page-open prefill
   (`want: records`) fills ONLY shop name, shop kind, hours, town, shop address; never person name / phone / address /
   email / UPI / GST, never a box whose label names another person (customer, staff, supplier, delivery, recipient,
   కస్టమర్, సిబ్బంది ...), never OTP / PIN / code / password / amount / payment boxes, never search boxes.
   Own address / phone still come as TAP chips on the eye line (the person chooses).
2. Cost -> `want: records` runs NO model (pure `from_known`), so a page open costs nothing. Box hints are cached in
   memory per (page, label, language).
3. Race -> each value is put in only if that box is still empty at that moment.
4. Private routes + deny words above; boxes of the page in front only.
5. The sheet's own box never gets box help (`_focusMoved` returns while the sheet is open).
6. "Current place" never changes the app's location: it reads the phone's position once and opens the map picker at
   that point; the person confirms there (one tap).
7. The map picker opens on the router navigator's context.
8. Time chips write the real day in words ("రేపు 9 డిసెంబర్, ఉదయం 9") so a saved box stays right tomorrow.
9. Chat turns live in a Riverpod provider keyed by the real PATH (not the pattern), so they never mix shops and are
   gone after sign-out (the app restarts its ProviderScope).
10. The chat opens by itself only on the FIRST visit of a page, never on Home / private pages, not while a guide /
   test guide runs or the keyboard is up; it opens after the page line has stayed its time or was closed.
11. Prefill line offers అవును / కాదు / ఆపు (yes keeps, no and stop put the old text back; stop also hides it).
12. Not done: a shared fixture between `askodoxBoxKind` and `form_fill.topic_of` (they answer different questions:
   the input to offer vs which record to use). Kind words: te / hi / en; other languages fall back to text help.
