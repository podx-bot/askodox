# Three answers: అవును / సరిచెయ్యి / కాదు -- there is NO "ఆపు" (owner 2026-12-20)

Owner's words: "ఆపు అనే పదం లేదు ... సరిచెయ్యి లేదా దాన్ని ఎడిట్ చేయడం అంతే తప్ప ఆపు అనే పదం లేదు ఎక్కడ. కాదు అన్నా అదే అర్థం".
This replaces every older "yes / no / stop" / "అవును / కాదు / ఆపు" line in other rules, skills and CLAUDE.md.

- Every proposal a person approves ends in exactly: అవును (Yes) / సరిచెయ్యి (Change) / కాదు (No); Hindi हाँ / बदलें / नहीं.
  Buttons, chips, spoken lines, chat replies, pushes, help texts, error words, AI prompts: never the word ఆపు.
- WHERE they belong (owner 2026-12-28, "ఈ పేజీ మీకు అర్థమైందా? is a question, not something to approve"): the three answers stand
  ONLY under something the app made or proposes and the person can approve, change or refuse (a bill, a price, a filled box, a
  guess about a photo). A question of fact, a choice, an offer or plain information gets its OWN words: "డబ్బు వచ్చిందా?" = వచ్చింది /
  బిల్లు మార్చు / ఇంకా రాలేదు; "ఈ పేజీ మీకు అర్థమైందా?" = అవును / అర్థం కాలేదు (explains at once) / ఇక చూపించకు (never again, on any page);
  an offer = చూపించు / తర్వాత. Test: could someone who sees only the button say what it does? A middle button that does the same as
  another one, or nothing, is left out (`noEdit: true`). `AskodoxYesNoStop`, `askodoxAskYesNoStop`, `AskodoxChatConfirmRow` and
  `AskodoxEyesAsk` take `yesLabel` / `editLabel` / `noLabel`; in a chat card saying the button's own words presses it.
- WORDS THAT ONLY EXPLAIN (owner 2026-12-29, "not the camera alone: everywhere such a card is used"): a card or paragraph that
  teaches (how it works, a tip, what one can do here) stands in `AskodoxTeach` (`lib/shared/widgets/teach_card.dart`): "అర్థమైందా?" =
  అవును (folds into one small line) / అర్థం కాలేదు (the page is explained) / ఈ కార్డ్ తీసేయి (gone for good). One id a page, one `ask`.
  A card that comes back after "later" gets `AskodoxCardAway` (`card_away.dart`). Never on money, consent, privacy, law, safety,
  errors, a live state or an empty page's only words: split such a text and leave that part outside.
- One example from the owner = look for EVERY place that uses the same thing, and set what fits each place.
- The question itself never explains the buttons ("అవును అంటే ...", "సరిచెయ్యి = ..."): the button says it.
- సరిచెయ్యి is a REAL edit, never a dead button: another guess, the editable values / count with - / +, the box or mic to
  say the change, the existing edit screen. కాదు = no / stop, nothing lost (it took over what ఆపు did).
- A long quiet ("never ask again", "30 days") is not one tap of కాదు unless that is the only meaning; prefer "not now" +
  the existing escalation (3 no's in a row = weekly) or its own off switch with plain words.
- A control that ends something RUNNING (recording, live mic, read-aloud, a walk) says ముగించు; pause = పాజ్ / విరామం;
  hold a bill = బిల్లు పక్కన పెట్టు; stop reminders = ఇక గుర్తు చేయొద్దు.
- Parsers keep HEARING ఆపు / stop (= కాదు) and hear సరిచెయ్యి / సరిచేయి / మార్చు / edit / change / बदलो as the change
  answer. Such a line carries a `heard-word` comment.
- Shared rows: `AskodoxYesNoStop` (onYes / onEdit / onNo; keys `<p>Yes` / `<p>Edit` / `<p>No`, old `<p>Stop` on కాదు),
  `askodoxAskYesNoStop` returns 'yes' | 'edit' | 'no'; `AskodoxChatConfirmRow` (yes / edit / no). Server API values
  (yes / no / stop) stay accepted for older phones.
- Guard: `backend/tests/test_three_answers_guard.py` fails on a bare ఆపు (not on a heard-word line) or the old
  "అవును / కాదు / ఆపు" in lib/, backend/app/ and android/app/src/main/.
