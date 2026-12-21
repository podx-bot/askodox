# Help modes (సహాయ మోడ్స్)

Owner 2026-12-16: show ASKODOX's help as ON / OFF modes (a trading app's Practice mode / guided tour / page AI sheet was
the UI reference), catch a mistake at once on every page, and answer like very fast typing. Mockup approved ("Ok good"):
canvas 3uFJWvNsv8Fj5KLUPBeFvz, six screens.

## 1. What exists and stays
- `/me/guide-help` (`guide_help_screen.dart`), state `AskodoxGuideHelp` (`guide_help.dart`, prefs `askodox.guide.help.v1`).
- The eye (`askodoxEyeOnProvider`) is the master switch. The box walk (`box_walk.dart`) = "చూపించే మోడ్".
- The eye's small box above the bar is the page's chat room; the bar is the only text box (`.claude/rules/eye-bar.md`).
- Nothing opens or speaks by itself beyond what it does today.

## 2. Modes page (`/me/guide-help`, title "సహాయ మోడ్స్" / "Help modes")
- Card 1, three switches: చూపించే మోడ్ (kind boxes), తప్పు చెప్పే మోడ్ (kind mistakes), వాయిస్ (new `voice`).
  With the eye closed all three read OFF; turning a mode ON opens the eye too. Voice alone never opens the eye.
- Card 2, two rows: ప్రాక్టీస్ మోడ్ -> `/me/practice`; ఈ పేజీ గురించి అడగండి -> the page-questions sheet for the page the
  person came from (else this page).
- Below "ఇంకా": the master switch, page explanation switch, stopped pages, app tour, picture guides (all old keys kept).

## 3. Voice switch
- `AskodoxGuideHelp.voice` (default true, absent in old prefs = true). OFF = eye lines, box walk, walkthrough and picture
  guides are shown, not spoken. 🔊 / వినిపించు still speaks (the person asked). Turning it OFF hushes at once.
- Not touched: payment voice, chat voice, pages whose whole job is speech (payment voice setup, interview, face talk).

## 4. Mistake while typing (`box_check.dart`, pure + on the phone)
- Watches only the box in focus on the page in front; the typed value never leaves the phone and is never logged.
- Checks only shapes that are certain: mobile number, PIN code, GSTIN, IFSC, UPI ID, e-mail. No guess about names, prices.
- Kind from the box's own label words (te / hi / en); a phone keyboard alone is not enough. Never: obscured, read-only,
  search boxes, boxes that accept two things ("name or phone"), the eye bar, private pages, OTP / PIN boxes.
- When: 2.5 s after the last key while the value is still wrong, or at once when the person leaves the box.
- Line: "ఇలా కాదు" + what is wrong in one sentence ("10 అంకెలు కావాలి, మీరు 9 రాశారు, ఒకటి తక్కువ"), red border, red ring
  on the box. Buttons: సరిచేస్తా (back to the box), నా నంబర్ వాడు (only on the person's OWN shop / WhatsApp number box, when the
  app knows the signed-in number), ఆపు (this box is not checked again on this visit).
- Same box + same value is said once. The line goes away by itself when the value becomes right.
- It never blocks Save. Landlines (0 + STD, 11 digits), 1800 / 1860 numbers, +91 / 0 prefixes are right.

## 5. Page questions (`page_questions.dart` + `page_help_sheet.dart`)
- Data: `askodoxPageQuestions[pattern]` = question + lead + steps + optional example (te + en), written only from the
  page's own checked help; every other page gets two general questions from its help (what is this page / how do I do it).
- Opens only by the person: eye long press -> first row, the modes page row, and a "ప్రశ్నలు" button in the small box when
  they tap the empty bar.
- A tap on a question types the answer word by word from text already on the phone (about 1 s in all; instant with the
  phone's "remove animations"). Buttons: చూపించు (walkthrough or box walk when the page has one), వినిపించు, వేరే ప్రశ్న.
- "వేరే ప్రశ్న రాయండి" closes the sheet and puts the cursor on the bar: still one text box.
- Other languages: each text goes once through the existing `askodoxGuideSayProvider`; English shows until it comes.

## 6. Practice mode (`practice_screen.dart`, `/me/practice`)
- A pretend shop: three lessons (cash, UPI, baaki), each: tap the items -> tap how the customer paid -> done.
- No repository, no network, no prefs: nothing can be saved. A band on top says "ప్రాక్టీస్ · ఏదీ సేవ్ కాదు" + బయటికి.
- A wrong tap says why and what to tap; nothing is counted against the person. After lesson 3: నిజమైన బిల్లు చేయి
  (`/my-shop/sale`) or మళ్ళీ.

## 7. Limits
- Dart only, icons already in release 2016 (Shorebird patch).
- Switch `askodoxHelpModesOn`? Not added: each mode has the person's own switch.

## 8. Review changes (binding)
(after one fresh reviewer, 15 findings; these win over the sections above)
1. Practice is in `askodoxEarlyAccessOpen`, says nothing by itself besides its own steps (`askodoxEyeQuietOn`), and uses
   its own tick (the step kit's tick counts uses and asks for feedback). It ends on `/me/business` (the 3-step bill),
   not `/my-shop/sale` (the counter bill).
2. The mistake has its OWN layer, not the eye line: the card sits above the box when there is room, never on it. It
   waits while the eye line holds an unanswered question; box help waits while it is up.
3. UPI ID and IFSC are NOT checked (rule: never payment boxes). Phone needs its word AND a number keyboard; labels with
   "/", a list, "last", "rate" ... are never checked; every real label is in the table test. Boxes inside
   `AskodoxGuidedField` or showing their own error are skipped.
4. "నా నంబర్ వాడు" is NOT built: almost every phone box is a customer's or a worker's, one tap would save the wrong number.
5. Voice always shows its own value. A mode turned on from all-off starts alone (`onlyKind`).
6. The voice gate is per call site (eye line, box walk, walkthrough, picture guides), never in the speaker provider
   (kiosk, face talk, rights help use it). Voice off also means answers on the bar are shown only; the speaker speaks.
7. The box walk runs the same check on Next and in its read-back; the same value again goes on.
8. The modes page carries `?from=`; "show me" and "type" appear only on the page itself.
9. One word everywhere: "సహాయం" (the header chip of the older guide switch keeps its words, it is off).
10. Other languages: the fixed sentence only (no count), and it is re-checked after the translation arrives.
