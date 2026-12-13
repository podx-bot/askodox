# Payment voice FIRST after sign-in (owner 2026-12-13)

## The ask (owner, Telugu, 2026-12-13)
ASKODOX goes to Play closed testing: every tester must use the app for 14 days. Right after login, BEFORE the
"నేను / నా బిజినెస్" introduction (the sign-up interview, `/me/interview`), ASKODOX walks the person through the
payment voice setup ("press this, press this") so the phone speaks every payment for 14 days and the use is counted.

## What exists (code on main)
- Sign-up finish: `lib/features/auth/presentation/onboarding_screen.dart` `_finish()` -> new person: `context.go('/me/interview')`;
  returning number: `context.go('/')` with `AskodoxStartupHint.checkInterview`; Home (`ask_everywhere.dart`
  `_interviewFirst`) opens the interview once when the server says it is not done / skipped.
- "My phone" payment voice (no shop needed, any person): `AskodoxMyPhoneAlerts` (`pos_payment_alerts.dart`, kept on the
  phone) + screen `/me/payments/phone` (`my_phone_payments_screen.dart`) with a checklist: notification access, battery,
  Autostart (makers that have it), SMS app (added by itself), each app's notifications (folded), sound test.
- Native bridge `AskodoxPaymentAlertsBridge`: `status()` (listenerDeclared / listenerAllowed / personalEnabled /
  batteryUnrestricted / autostartPage / smsApp / maker / ttsReady / unavailable off-Android), `configurePersonal`,
  `installedApps`, `openListenerSettings`, `openBatterySettings` (Android's one-tap Allow dialog on Play builds),
  `openAutostartSettings`, `speakTest`, `showVolume`.
- Staff phones join their shop's voices by themselves at app start (`askodoxAutoJoinStaffVoices`): nothing to set up.

## Design
A NEW full-screen guided setup, `/me/payment-voice-start?next=<route>` (`AskodoxPayVoiceFirstScreen`), shown:
1. right after sign-up / sign-in finishes (new AND returning numbers: the setup is per PHONE), before the interview;
2. on Home at app start when this phone's payment voice is not set up or has BROKEN (permission taken away, voice off)
   -- at most once a day, and never inside a day after the person pressed ఆపు.

ONE step per screen, the step's line SPOKEN (guide speaker, the app language), the taps written as numbered lines
with the exact button words Android shows, and three buttons only: **అవును** (do it / open the page),
**కాదు** (this step later -> next step), **ఆపు** (stop now; nothing lost; asked again tomorrow; the same setup stays at
/me/payments/phone). Steps the phone can check are re-checked when the person comes back from Android settings
(app resume) and move on BY THEMSELVES with a spoken "అయింది ✓".

Steps (pure, `pay_voice_first_logic.dart`, only the ones this phone needs):
1. `on` -- switch My phone voice on: the money / bank / SMS / mail apps found on THIS phone are added, the voice language
   = app language / region (existing `askodoxSuggestedVoiceLanguage`), `enabled = true`, `configurePersonal`. Done when
   `personalEnabled`.
2. `access` -- notification access (skipped when `listenerDeclared == false`). Opens the list. Taps: 1 find "ASKODOX"
   2 tap it 3 switch "Allow notification access" on 4 "Allow" 5 back. Maker words for Samsung / Xiaomi-Redmi-POCO /
   Vivo-iQOO / Oppo-Realme-OnePlus / Motorola-others. Not allowed after coming back twice -> the grey-switch help
   ("App info -> ⋮ -> Allow restricted settings", Android 13+ sideloads) is shown and spoken.
3. `battery` -- Android's own Allow dialog (Play builds) or the maker's battery page; done when `batteryUnrestricted`.
4. `autostart` -- only when `autostartPage` (Xiaomi, Vivo, Oppo ...); counts as done once opened (phone cannot check).
5. `sound` -- plays the test payment ("100 రూపాయలు అందింది"), asks "వినిపించిందా?" అవును / కాదు; కాదు -> volume panel
   (`showVolume`) + the three checks (media volume, Bluetooth speaker, Google speech engine), then again.
Done screen: "అయిపోయింది ✓ ఇక ప్రతి పేమెంట్ ఈ ఫోన్ చెబుతుంది" + అవును = continue to `next` (interview for a new
person, Home otherwise).

Who / what cases:
- Not Android (web / iPhone, `status.unavailable`): never shown; goes straight on.
- No business: works (My phone voice needs no shop). Shop money apps go to the shop side by the existing
  `destinationOf` rule once a shop exists. Staff: their shop's voice joins by itself; this setup is the phone's own
  permissions, which staff phones need too.
- Permission refused / skipped: కాదు moves on; the step stays open; Home asks again next day; the open checklist on
  /me/payments/phone still has it.
- Breaks later (Android removed access after an update, battery saver turned on, voice switched off): Home re-opens the
  setup at the first broken step, once a day, with "పేమెంట్ వాయిస్ ఆగిపోయింది -- మళ్లీ ఆన్ చేద్దామా?".
- The person said ఆపు: no auto-open that day; tomorrow once more (closed testing needs it); "ఆపు" 3 days in a row ->
  only once a week (never nagging).
- Kept on the phone: `askodox.payvoice.first.v1` {done_at, stopped_at, stops, asked_day, opened_steps}.

Gates: `askodoxPayVoiceFirstOn` (true in main.dart, false in widget tests, like the interview flag) and
`askodoxPayVoiceFirstSpeaks` (true in main.dart). Dart only: no Kotlin, no manifest, no new icons (Shorebird patch).

## Tests
- `test/features/money_home/pay_voice_first_logic_test.dart`: steps per status (off-Android none, listener not
  declared, autostart only when the page exists, all done -> empty), next step + put-off, maker tap lines name the
  exact buttons, broken detection, when Home opens it (once a day, ఆపు -> not today, 3 stops -> weekly, done & healthy
  -> never).
- Widget test: the screen shows one step with అవును / కాదు / ఆపు; ఆపు goes to `next`; status that is all done ->
  done screen.
