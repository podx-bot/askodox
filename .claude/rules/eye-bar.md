# Chat bar with the eye on every page (owner 2026-12-07)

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
- BOX KINDS (owner 2026-12-08): `box_kinds.dart` `askodoxBoxKind` decides by the label words + keyboard: place = map /
  "where I am now" (GPS once, never changes the app location) / saved places; time = dated chips + "another day";
  search = left alone. A new kind = one regex + one branch in `_focusMoved`, never per-page code.
- PAGE PREFILL: `form_fill` `want: records` = own records only, no model, business topics only (`_PAGE_OPEN_TOPICS`),
  never another person's / OTP / amount / search box; the eye asks yes / no / stop.
- PAGE CHAT ROOM: the Ask sheet is the page's chat room (`askodoxPageTalkProvider`, per real path, Clear). First visit:
  page line -> it goes -> the room opens once with an example + "say anything here". Never on Home or private pages.
