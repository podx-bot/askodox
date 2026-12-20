# Three answers: అవును / సరిచెయ్యి / కాదు -- there is NO "ఆపు" (owner 2026-12-20)

Owner's words: "ఆపు అనే పదం లేదు ... సరిచెయ్యి లేదా దాన్ని ఎడిట్ చేయడం అంతే తప్ప ఆపు అనే పదం లేదు ఎక్కడ. కాదు అన్నా అదే అర్థం".
This replaces every older "yes / no / stop" / "అవును / కాదు / ఆపు" line in other rules, skills and CLAUDE.md.

- Every choice a person sees or hears ends in exactly: అవును (Yes) / సరిచెయ్యి (Change) / కాదు (No); Hindi हाँ / बदलें / नहीं.
  Buttons, chips, spoken lines, chat replies, pushes, help texts, error words, AI prompts: never the word ఆపు.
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
