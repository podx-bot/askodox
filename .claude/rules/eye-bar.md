# Chat bar on every page, NO EYE (owner 2026-12-07; eye removed 2026-12-25)

- NO EYE (owner 2026-12-25, "take it off every page, I see no use"): `askodoxEyeShown` = false in `askodoxApplyOwnerUi`.
  No eye button in any bar, and ASKODOX says nothing by itself on a page. Every "the eye ..." line below describes the
  code kept behind that switch; do not bring it back or build on it unless he asks. What stays: the bar answers, fills and
  opens pages when ASKED; a place box shows its map and a time box its day buttons, written, never spoken; sign-up is spoken.
- THE ONE PAGE THAT SPEAKS BY ITSELF (owner 2026-12-27, his own ask): the live camera `/pos/:id/unload-live?look=1` ("this is the scale, right?",
  "come a little closer"). It obeys `askodoxGuideHelpProvider.voice`, has its own speaker button, is silent while recording and for 6 s after a payment. No other page may copy this.
- WHAT CAN BE SAID HERE (owner 2026-12-28, `docs/designs/page-says/`): the page's small jobs as chips at the gold SIDE TAB
  over the page (owner 2026-12-30, the Home chat's own `AskodoxSideChips`; before: a row above the bar), an answer's choices there too; drawn ONLY by
  `AskodoxAskLayer` from `page_says.dart` (data: route pattern -> a sample to say, questions the shop talk answers, pages to open; a page
  without a line shows its ready questions). A tap never writes: a sample only fills the box, a question only asks, and nothing leaves
  the page by itself. A new page = its line there (guard `test/features/guide/page_says_test.dart`). Never on phones that stand before
  customers. New look only until he says everyone.
- ONE BRAIN (owner 2026-12-25, `docs/designs/one-brain-bar/`): the bar's words go to the Home chat's brain
  (`page_brain.dart`, `/api/in-app/assistant` with `page`), never to a new helper with its own prompt. What a bar cannot draw
  (results, a card, a file) comes back `to_chat`. Anything else that answers on the bar clears `_barTalk`, or a later అవును
  would confirm the older question.
- ONE switch: `askodoxEyeBarOn` in `lib/core/ui/ui_switches.dart` (on in `askodoxApplyOwnerUi`). Never add a bar, ask
  button or mic to a single page: the bar comes from `AskodoxAskLayer` in the app builder for every page.
- A page's own bottom buttons stay ABOVE the bar (the page is laid out above it). Never paint the bar over a page.
- The eye watches ONLY the ASKODOX app's own state (refused actions, the box in focus, the page opened) -- never
  screenshots, never other apps, never password / OTP / payment boxes, never private routes.
- Eye closed = nothing is said by itself. A new thing the eye should catch = report it through
  `AskodoxGuideNudges.instance.reportError(...)`, not new watcher code.
- Spoken lines are plain: say what went wrong and the next step, in the screen's language.
- EVERY BOX (owner 2026-12-08, said many times): an empty box never waits for the person to know what to write. The
  eye says what to write + how much + one example, and shows tap-to-fill answers (`askodoxBoxHelp` -> form-fill
  `want: fill`): the person's own records first, then likely choices. "I will fill it" fills the whole page. A fill
  request never answers "ask in the chat"; the eye never answers "I do not know" (whole-app facts + general knowledge).
  Never guess a person's name, phone, ids, addresses or amounts (`form_fill._NO_GUESS`).
- HELP MODES (owner 2026-12-16, `docs/designs/help-modes/`): show / mistakes / voice switches, practice, ready questions on
  `/me/guide-help`. MISTAKE WHILE TYPING = `box_check.dart` ONLY (the one exception to "no new watcher code"): phone, PIN
  code, GSTIN, e-mail by shape, on the phone, never sent / logged / spoken back, never UPI / bank / OTP boxes, never blocks
  Save. A new shape = one kind there + every real label in its table test. A line the help says by itself obeys
  `askodoxGuideHelpProvider.voice`; the speaker button always speaks. A page's ready questions = `page_questions.dart`
  (change the page = change its help and its questions); the sheet opens only when the person asks.
- BOX KINDS (owner 2026-12-08): `box_kinds.dart` `askodoxBoxKind` decides by the label words + keyboard: place = map /
  "where I am now" (GPS once, never changes the app location) / saved places; time = dated chips + "another day";
  search = left alone. A new kind = one regex + one branch in `_focusMoved`, never per-page code.
- PAGE PREFILL: `form_fill` `want: records` = own records only, no model, business topics only (`_PAGE_OPEN_TOPICS`),
  never another person's / OTP / amount / search box; the eye asks yes / change / no (అవును / సరిచెయ్యి / కాదు).
- PAGE AI BOX (owner 2026-12-09, design "పేజీ AI బాక్స్", replaces the page chat room sheet): the small box above the
  bar IS the page's chat room. First visit = ONE question "ఈ పేజీ గురించి చెప్పనా?" (yes = the page line once, no =
  nothing more); a sheet / room NEVER opens by itself and nothing is said twice. Words on the bar fill the page boxes
  (yes / change / no (అవును / సరిచెయ్యి / కాదు)) or are answered in that box; no answer = one "ask in the chat" button. The round AI button on the
  box explains the page, or fills its empty boxes. The bar is the only text box: never add a second one.
- X = STOP (owner 2026-12-16): X, కాదు / ముగించు and any answer to a spoken line call `askodoxHushGuide()` first, so the voice is silent at
  once (also audio still loading). A new speaking page: its Stop button calls it too. Closing only the words is a bug.
- SPOKEN WORDS GO TO THE CURSOR (owner 2026-12-16): the bar's mic puts the words into the page box that holds the cursor
  (`focused_page_box.dart`, every page at once); no page box in focus = the bar answers / fills as before. Never add a
  second mic beside a box for this.
- An "Add ..." button opens the adding step itself, never a list whose own "Add ..." must be tapped again.
- THE BAR OPENS PAGES (owner 2026-12-16): "open the bill page" / "show me how to make a bill" on any page opens that page.
  The app sends the pages this person really has (`askodoxGuidePagesProvider`, shop in view first), the guide's AI picks
  one by meaning (`page` in `/guide/ask`), never a word list. Never answer "look in Profile / the three lines".
- BILL PAGES (owner 2026-12-16, `docs/designs/fast-bill/`): `AskodoxEyeBarWords.takeQuick` = the bill page takes the bar's words
  FIRST (before the cursor box and the help, no server call); a question still goes to the help. The hold-to-talk button on
  `/me/business/:id/bill` is the owner's exception to "no mic inside a page": it is that page's whole job. The second and last one:
  the live camera (`/pos/:id/unload-live?look=1`, owner 2026-12-28 "like a man standing there doing what I tell him"): its hold-to-talk
  button is the page's one mic, so the app's bar is not drawn there (`AskodoxEyeBarAway.away(page, pattern)`, never per-page code
  in the layer).
