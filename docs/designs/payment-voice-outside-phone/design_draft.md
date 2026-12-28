# Payment sound on an ordinary ("outside") phone (owner 2026-12-27)

> Three fresh reviewers read the first draft (below, "First draft"). **V2 is what was built; where the two differ, V2 wins.**

## V2 -- BINDING
A1. New person: the setup opens on the router that is live AFTER the session change, straight from sign-up, so Home (its
    location question, its greeting) never comes first. The page's own router is read before the first wait of `_finish`.
    "Onboarding complete" is written only AFTER `completeOnboarding`: main's 1-second timer used to finish the sign-up
    itself now and then, and the typed name, language and roles were lost. A staff number joins its shop's voice there too.
A2. `main.dart` second branch raises both flags. NO second timer / notifier (a second copy of the checks lost the
    introduction or opened it instead of the setup).
A3. ONE runner in the ask layer (`_homeChecks`): setup, then introduction, never two at once. A check that could decide
    nothing (no answer from the phone / server, another page came in front) puts its flag back for the next time Home opens.
A4. Ordinary start (= no sign-in in this app run, `AskodoxStartupHint.signedInNow` false; `justOnboarded` is no use here, the help button clears it on the first frame of Home): the introduction only when it
    was never begun (`none`).
A5. Ordinary start: the setup only when a MAIN step is missing. Never:
    - on a phone that only HEARS a shop (joined by itself, or hear-only) -- owner 2026-11-18 / 11-20: it needs no setup;
    - when the person switched the voice or the one sound switch OFF by hand -- owner 2026-12-14: OFF means OFF.
A6. Only when nobody is using Home: keyboard down, nothing written, no question asked and no mic pressed in this run. No
    re-tries: the flag waits for the next opening of Home or the next start.
A7. The setup's memory, the strip's "later", hear-only and joined belong to the ACCOUNT (sign-out puts them away, account
    deletion removes them).
A8. ONE no: కాదు in the setup also puts the Home strip away (a day; a week after three); X on the strip counts as one కాదు.
A9. Android may close ASKODOX behind its own settings page (small phones). The setup notes when it opened such a page
    (`away_at`); a start within 30 minutes goes on where it stopped although it was asked today.
A10. The end line no longer promises "I will ask again tomorrow" for steps that are never asked again.
B.  "A payment was not said?" says only what is ALWAYS true (the first draft guessed from the rows; the rows cannot tell
    "said" from "sound was off", and several cases leave no row): (1) the phone whose SMS / UPI app gets the message says it;
    (2) money SENT is not said unless switched on -> button to "What to say"; (3) a shop's money on another phone = that
    number in the shop's staff list; and, when the phone itself reports it, (4) "the phone stopped ASKODOX" -> battery page.
C.  One log line per app start `ASKODOX PAYALERT HEALTH: user=..1234 state=<word> sound=<on|off|?> shops=<n>` (last 4 like the
    ACK line; no amount, no payer, no app). Sent also while the strip is hidden.

### After the review of the built code (three fresh reviewers, each finding checked by another one; all real ones fixed)
- A phone that only hears a shop is never asked at an ordinary start, not even for the battery limit.
- The staff phone joins its shop when the sign-in TOKEN is back (main.dart); Home is built earlier, from the saved person.
  While nobody could say yet whether it is a staff phone (no net), nothing opens on a guess. The strip waits for the token too.
- Switched off by hand before this version (not written down then) = setup finished once + switch off now. A page that was only
  opened (`setup_done`) proves nothing: that phone is asked. The shop's own switch turned off by hand counts too.
- "Home is in use" also means: a sheet, a page opened by hand, the camera, a photo waiting to be sent, an opened card.
- The shop of an install link never opens on top of the setup; it waits for the next start.
- What an older version left of another number on this phone is removed at sign-in (`askodoxPayVoiceAccountKeys`).
- A second no never brings the strip back earlier. A staff phone that speaks is reported 'ok', not 'off'.
- "A payment was not said?": the battery advice was wrong there (the limit is already off when that part shows): ASKODOX switch
  off and on once. The line about money sent only while it is off.
- Left for the owner: a phone with ONLY the battery limit left is asked once a day until three no's, then weekly.

Left: see "Not in this round".

# First draft

## The ask
Owner, on release 1.0.0+2018: "the sound came only on my staff phone, it does not come on the outside phone"; after he
opened the payment page there himself and pressed Test, the test voice was heard. Then: "yes, start the work on the payment
sound for the outside phone". Outside phone = an ordinary person's phone, not a staff number.

## What was found (code read + production log of 2026-12-27; nothing seen on his phone)
- The phone that spoke read its OWN notification: no payment was sent to the server, no push went out.
- A phone speaks only after two things: payment voice ON + Android's notification access. A fresh number has neither.
  The guided setup (`/me/payments/voice-start`, owner 2026-12-13 "payment voice FIRST") is what asks for both.
- That setup does not come:
  - (a) A NEW number: `_finish` (`onboarding_screen.dart`) clears `AskodoxStartupHint.checkPayVoice` and
    `checkInterview`, then `context.go(setup)` on the router that is being replaced in the same turn
    (`appRouterProvider` watches status + user id). The page is lost with the old router. The person lands on Home,
    nothing is checked any more: neither the setup nor the introduction ever opens. Reproduced with the real router.
  - (b) EVERY app start: the saved session has no token, so `main.dart` `_restoreOnboardingIdentity` takes its second
    branch, which never sets `checkPayVoice`. "Ask again tomorrow" (design 2026-12-13) has never happened. In the log
    the second phone was cold-started twice (05:34, 05:42 UTC) and nothing opened.
  - (c) ANOTHER number on the same phone: the setup's memory (`askodox.payvoice.first.v1`: asked today, no, done) and
    the Home strip's "later" (`askodox.payalert.banner.snooze.v1`) are kept for the phone, while the voice itself is
    switched off with the sign-out. The second person is treated as already asked.
- Staff / early access / server flags do not block an ordinary person (checked).
- Two other readings of the owner's words are possible and are NOT bugs: the outside phone PAID the Rs 1 (money sent is
  silent unless switched on), or it was to hear a SHOP's money (only that shop's staff list hears it). The page tells
  neither today: "A payment was not said?" only shows the setup steps.

## Design (Dart + one server log line; no Kotlin, so a Shorebird patch on 2018)
### A. The setup really comes
1. `_finish`, new person: open the setup on the router that is LIVE after the session change:
   `ref.read(appRouterProvider).go(askodoxPayVoiceFirstLocation('/me/interview'))` (reading the provider after
   `completeOnboarding` builds the new router; `go` before it is on screen is kept as its first page). Flags are cleared
   only there, as today. Not `context.go`. The same for the introduction when the payment part is off, and for Home.
   A test router (widget tests that mount their own GoRouter) keeps working: when the live app router is not the one this
   page stands in and was not replaced, `context.go` is used. Decide by: `identical(before, after)` of
   `ref.read(appRouterProvider)` read before and after `completeOnboarding` -- only when it WAS the page's own router.
2. `main.dart` second branch: `checkPayVoice = askodoxPayVoiceFirstOn` (and `checkInterview`, see 4) before
   `completeOnboarding`.
3. The check no longer depends on a 1.5 s race: Home's timer runs once when '/' opens; on a slow phone the flags are set
   later. `AskodoxStartupHint.wanted` (ValueNotifier<int>) is bumped when the flags are set; the ask layer listens and
   runs the same two checks 1.5 s later when '/' is in front.
4. Introduction (`checkInterview`) at an ordinary start: only for an account that never began it (server status `none`),
   so somebody whose introduction was lost by (a) gets it once; one that was begun and left is never forced open again.
   After sign-up it works as before (open unless done / skipped).
5. At an ordinary start the setup opens only when a phone really cannot speak: a MAIN step is missing (on / access /
   battery). A missing sound test or Autostart alone never opens it (today `first` would). After sign-in: as before.
   Limits stay: once a day, 12 h after కాదు, weekly after three.
6. Never pulled from under the person: when the keyboard is up in a box, wait 15 s and look again (at most 4 times,
   then the next opening of Home).
7. `askodoxPayVoiceFirstKey` and the strip's snooze key join `askodoxAccountScopedKeys`. `askodox.mine.payalert.setup.v1`
   (Autostart opened, sound heard) stays with the phone: those are the phone's own facts.

### B. "A payment was not said?" answers by itself
A pure function `askodoxWhyNotSaid(status, mine, rows, now)` -> one reason + one button, shown as the first card inside
"పేమెంట్ చెప్పలేదా?" and, while a step is left, nothing new (the setup card already says what is missing). Reasons, first
that fits:
| case | line | button |
|---|---|---|
| one sound switch OFF | "ఈ ఫోన్‌లో పేమెంట్ సౌండ్ మొత్తం ఆఫ్‌లో ఉంది" | On |
| newest row of the last 24 h is money SENT and not said | "₹1 ఈ ఫోన్ నుంచి వెళ్లింది. పంపిన డబ్బు చెప్పడం ఆఫ్‌లో ఉంది" | "పంపినవి కూడా చెప్పు" (voice kind `out` on) |
| newest row was not said for a reason (quiet hours, late, kind off, voice failed, bank said otherwise) | that reason with the amount and time | the page part that changes it |
| newest row was said | "₹1 11:05 కి చెప్పింది. వినపడకపోతే వాల్యూమ్ / Bluetooth చూడండి" | volume panel |
| no row in 24 h | "24 గంటల్లో ఈ ఫోన్‌కి ఏ పేమెంట్ మెసేజ్ రాలేదు. డబ్బు ఏ ఖాతాకి వచ్చిందో ఆ ఖాతా SMS / UPI యాప్ ఉన్న ఫోనే చెబుతుంది. షాప్ డబ్బు మరో ఫోన్‌లో వినాలంటే ఆ నంబర్‌ని షాప్ సిబ్బందిలో చేర్చాలి" | with a shop: "సిబ్బంది పేజీ" |
The line is written; it is spoken only when the person taps Hear (page rule: nothing talks by itself).
No new icon. The page part is open by itself? No: one tap as today.

### C. What the server log can say next time
`heartbeat` prints one line `ASKODOX PAYALERT HEALTH state=<word> shops=<n>` (no user, no number, no device id), so the next
"no sound" report can be read from the log: off / needs_access / ok.

## Not in this round
- Shop money kept as "my own" on a phone that has both sides on (nothing uploaded, other phones silent): the join in
  Kotlin swallows a shop message that meets a personal row, so a Dart switch alone would be half a fix. Next native
  release, after the owner says this is what he meant.
- Owner's second phone on the SAME number is left out of the shop push (server excludes the person, not the phone).
- Listener stopped by the maker's battery saver: the page does not say so; needs a grace time to be right.
- "Money sent" voice stays off by default (owner rule).

## Tests
- Whole app (`PodxApp`, `askodoxApplyOwnerUi`, real router): sign up with a new number -> the setup is the page in front
  -> కాదు -> the introduction opens. FAILS on today's code.
- Whole app, cold start with a saved session without a token: setup opens once; again the same day: not; all main steps
  done but no sound test: not; keyboard up: later.
- Another number on the same phone: asked although the first person said no a minute ago; the first person's memory
  comes back with them.
- `askodoxWhyNotSaid`: one test per row of the table + the setup-left case.
- Existing `pay_voice_first_test.dart`, `onboarding_flow_test.dart`, sign-out tests unchanged.
