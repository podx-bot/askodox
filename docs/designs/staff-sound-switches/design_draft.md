# Staff + payment sound: clear ON / OFF (design draft)

Owner 2026-12-14: "add staff clearly; ON means ON, OFF means OFF; this person off, that person on; cashier or
attendant must not matter; mail IDs and SMS also clear ON / OFF." Brief: `concepts_brief.md`.

## 1. Words used everywhere (te / en)

- **వింటారు / Hears** — this person's phone speaks the SHOP's payments. Only the owner decides this.
- **చెప్తుంది / Tells** — when shop money reaches THIS person's phone (SMS / app / mail), the phone sends it to
  the shop's other phones. The person decides this on their own phone, because it is their phone.
- **చదువుతుంది / Reads** — which SMS app, payment apps and mail apps this phone reads. Decided on each phone.

A role (cashier, attendant, waiter ...) is only the job: what screens they open. It never decides sound.

## 2. One people list: `AskodoxPaymentSoundPeople`

A single widget is used in two places, so there is only one truth:
- the top of the Staff page (`/pos/:id/staff`, owner and manager see it);
- Payment alerts → "who hears" (`/me/payment-alerts/:id/who`, and the old `staff` view shows the same thing).

Top row: **షాపుకు పేమెంట్ సౌండ్ ON / OFF** (master `enabled`). Only the owner can switch it. Others see "యజమాని ఆఫ్
చేశారు — యజమాని ఆన్ చేయాలి" with the owner's name.

One row per person (owner first, then active staff, including those who have not signed in yet):

```
[name]  · role · ••3096                          [🔊 switch]
✅ ఫోన్‌లో సౌండ్ పనిచేస్తోంది | ⚠ ఆ ఫోన్‌లో అనుమతి ఆఫ్ | ⏳ ఇంకా ASKODOX లో సైన్ ఇన్ కాలేదు | 🔕 వాళ్లే ఆపారు
📤 వీళ్ల ఫోన్ డబ్బు: అందరికీ | మీకు మాత్రమే | ఎవరికీ కాదు          [అడుగు]
```

- The 🔊 switch is the owner's choice. It is greyed for everyone else. The owner's own row switch means "my phone
  hears the staff phones' payments" (the owner's own listen mute `*`).
- Flipping a switch saves at once. A SnackBar names the person and the new state, with **Undo** (8 s). No dialog: the
  switch itself is the yes / no, and Undo is the stop.
- Line 1 = the real phone state (from `phone_status`). A person not signed in shows ⏳ with "ఈ నంబర్‌తో ASKODOX లో సైన్
  ఇన్ చేయమనండి". A person who muted their own phone shows 🔕 వాళ్లే ఆపారు (the owner cannot override it).
- Line 2 (staff rows only) = their Tells choice. **అడుగు / Ask** is shown when it is not "అందరికీ" and the person is
  signed in. It sends ONE push to that person (at most one per person per day). The button then reads "అడిగారు ✓".
- Bottom: **వ్యక్తిని చేర్చు / Add a person** → the Staff page add flow (`/pos/:id/staff?add=1`).

On a staff phone the same widget shows only two rows: the owner and themselves.
- Their own row: the 🔊 state as text ("యజమాని ఆన్ చేశారు" / "ఆఫ్"), plus their own **ఈ ఫోన్‌లో వినిపించాలి** switch
  (their own mute).
- A **Tells** card with three big choices:
  - **అవును — అందరికీ** = mode `all`
  - **కాదు — యజమానికి మాత్రమే** = mode `some` with [owner]
  - **ఆపు — ఎవరికీ వద్దు** = mode `none`
- When the owner asked, the card sits on top: "యజమాని అడుగుతున్నారు: …".

## 3. Server

`PosPaymentAlerts` new methods, using existing tables plus one new table:

- `sound_people(business_id, user)` → `{enabled, feature_on, can_edit, my_role, people: [...]}`. Each person:
  `{key, name, role, last4 (owner / manager view only), me, is_owner, signed_in, hears, hears_by ("tick" | "role" |
  "owner"), muted_self, tells ("all" | "owner" | "none" | "some"), asked_at, phone: {state, reason}}`.
  - Owner / manager see everyone. Other roles see only the owner and themselves.
  - `key` = `owner`, or the member's `phone_last4`. The same key is used by the existing `/members/{last4}` edit.
  - Members whose role cannot open the page today still appear in the owner's list.
- `set_hears(business_id, user, key, on)`: owner only (403 otherwise).
  - For a staff key: take the stored tools (or `role_tools(role)` when NULL), add or remove `payalerts`, then write
    `tools`. The person keeps every other permission they had.
  - For `owner`: write `pos_alert_listen` `*` muted = not on.
  - Audit `payment_sound.hears`.
- `ask_tells(business_id, user, key)`: owner only, staff must be signed in.
  - New table `pos_alert_share_asks(business_id, target, asked_at)`, one row per target, refreshed only when older
    than 20 h (else 429 `asked_today`).
  - Push to the target via `self.notify`: title the shop name, body "మీ ఫోన్‌కి వచ్చే షాపు డబ్బు షాపులో అందరికీ
    వినిపించాలా?", route `/me/payment-alerts/<id>/who`.
  - The row is deleted when the target saves any share choice (`set_share`).
- `phone` per person = the best state among that person's devices (working > not_answering > permission_off > unknown
  > off). No device = `none`.
- `muted_self` = that person's `pos_alert_listen` `*` row muted, or paused now.

Routes in `routes/pos.py` (same `_call` pattern):
- `GET /businesses/{id}/payment-sound`
- `PUT /businesses/{id}/payment-sound/people/{key}` `{hears: bool}`
- `POST /businesses/{id}/payment-sound/people/{key}/ask`

Effective `hears` uses the existing `_may_hear` (tick first, role list only when no ticks). So the list always matches
who really gets the push. `_rolesCard` leaves the UI. The server `roles` setting stays for old rows and old apps.

`members()` gains `hears_payments` (same rule: the alert settings roles are read in the same connection, defaulting to
`DEFAULT_ROLES`). The Staff page row then shows the true state, not the client's guess.

## 4. Add a person: one flow, three steps

Staff page add: (1) number + name → (2) job (role) → (3) **"డబ్బు వస్తే వీళ్ల ఫోన్ చెప్పాలా?" అవును / కాదు**
(big choice cards, default the answer from the role's start tools).
- Tools = `askodoxStaffStartTools(role)` ± `payalerts`.
- The done screen says "🔊 వింటారు" or "🔇 వినరు" and "వాళ్లు ఈ నంబర్‌తో సైన్ ఇన్ చేయాలి".
- `?add=1` opens step 1 directly.

The second add form on the payment alerts page (`AskodoxPayAlertStaffCard`) is no longer shown. The 'staff' view
shows the people list. Its two registry keys (`askodoxPayAlertStaffEditSave`, `askodoxPayAlertStaffRemoveYes`) move
to the people list's person sheet (rename / remove there), so the registry keeps passing.

The Staff page person sheet gets the 🔊 switch as its first item (same `set_hears`). Each list row's sub line ends
with 🔊 or 🔇. The "Payment sound" chip is no longer offered among the tool ticks, which avoids two controls for one
thing. Saving tools keeps `payalerts` exactly as it was.

## 5. Reads: SMS / apps / mail ON / OFF on this phone

My phone payments → Apps tile (`_appsCard`):
- Rows are grouped under three headings with one line each:
  - **బ్యాంక్ SMS** — "బ్యాంక్ పంపే SMS (ఈ ఫోన్ SIM కి వచ్చేవి)"
  - **UPI / బ్యాంక్ యాప్‌లు** — "PhonePe, GPay, బ్యాంక్ యాప్ నోటిఫికేషన్లు"
  - **మెయిల్** — "ఈ ఫోన్‌లోని మెయిల్ యాప్‌లో ఉన్న అన్ని ఖాతాలకు వచ్చే బ్యాంక్ మెయిల్స్ మాత్రమే. వేరే Gmail కావాలంటే
    Gmail యాప్‌లో ఆ ఖాతా కలపండి, లేదా ASKODOX మెయిల్."
- Each row gets a **Switch**. OFF keeps the app in the list but it is not read.
  - New field `AskodoxMyPhoneAlerts.appsOff` (Set, saved in the same prefs JSON as `apps_off`).
  - `nativeConfig` sends `apps` / `kinds` without them.
  - The shop config (`_configureNative` on the payment alerts page, and the Home-start shop configure) also drops
    them, so OFF is OFF for the shop side too. A helper `askodoxPhoneAppsOff()` loads the set.
- The ASKODOX mail row (`askodoxMineMailAskodox`) stays inside the Mail group.
- Accounts (••1234 → My own / Shop / Off) stay as they are. One heading line is added: "ఏ ఖాతా డబ్బు ఎవరిది".

No Kotlin change. Every switch is Dart config.

## 6. Safety / privacy

- A staff phone never lists other staff (as today).
- `last4` is only shown to owner / manager.
- `tells` stays the phone owner's own choice. The owner can only ask, once a day.
- No phone numbers in pushes.

## 7. Tests

- Backend (`tests/test_payment_sound_people.py`):
  - owner sees all incl. not-signed-in rows; staff sees owner + self;
  - `set_hears` off then on materialises tools and keeps other tools;
  - role-list fallback shows `hears_by` "role";
  - owner-row switch = listen mute;
  - the push (`_receivers`) follows the switch;
  - `ask_tells` push once a day, cleared by `set_share`;
  - non-owner `set_hears` 403;
  - `members()` `hears_payments`.
- Flutter:
  - the people widget draws states and the switch calls the repo with Undo;
  - the staff add step 3 sends tools with / without `payalerts`;
  - an app switch OFF drops the app from `nativeConfig` and from the shop config helper;
  - the staff-phone view shows the three Tells choices.

## 8. Not built (and why)

- Per-Gmail-address switch: needs Kotlin to read the notification's account line. The account side already decides
  whose money it is.
- Gmail connect (server reads mail): needs Google restricted-scope approval. Owner decision pending.
- "Account link" invite (owner names an account, ASKODOX invites the person whose SIM gets it): next round, after
  this list is clear.

## 9. After two fresh reviews (binding; supersedes the sections above where they differ)

- Tells (line 2, Ask, the staff Tells card) only for jobs that collect money (`reports_payments`). This keeps the
  owner's 2026-11-15 rule: a hear-only phone (attendant, waiter, kitchen, accountant, delivery) is never a money
  source. Those people get only their own mute.
- `set_share` / `set_listening` check only that the person is in the shop (`_in_shop`), so a person switched OFF
  can still answer or mute; they return the people list when settings would answer 403. `_member` itself is
  unchanged, because the collect / requests flows of an OFF cashier must keep working.
- A phone whose settings answer 403 `payment_alerts` turns its shop listening off (only when it listens for THIS shop)
  and shows the people list (`askodoxPayAlertSwitchedOff`).
- The row never shows ✅ when the switch or the master switch is OFF. Rows also show "ASKODOX must be opened once" for
  a signed-in person with no phone yet, and the owner's own "not to them" choice (`gets_owner_money`). Switching ON a
  person without a phone sends one push.
- Ask has these states: can / asked (20 h) / wait (a week after an answer) / no_more (two no's). The push key carries
  the person's ref and the day, never a number. The last 4 digits appear only on the owner's phone. A staff phone
  never gets the owner's phone state or choices. `muted_self` counts any mute or pause.
- The Staff page keeps ONE list. The 🔊 switch is the first item of the person sheet, and each row shows 🔊 / 🔇. The
  payalerts tick is no longer offered among the tools. A role change on a row with no ticks writes ticks that keep the
  sound as it is. The add flow has 3 steps (Next2 → sound yes / no → Add). `?add=1`. The page is open in early access
  with payment voice.
- `AskodoxPayAlertStaffCard` is no longer shown (the file stays for its test). Per-person pause (30 min / 1 h / today)
  went with the old share card. The owner's own switch = "my phone hears the others".
- Apps OFF: `apps_off` goes in the personal config. Kotlin `destination()` drops the app for BOTH sides (release 2014).
  `_configureNative` also filters the shop list. Turn-all-on clears it. Bank SMS OFF asks first and names what stops.
  ASKODOX mail has no switch (server side).
- Chat fact `who_hears` in `app_facts.py`.
- Release: Kotlin changed (`destination`), so this ships in the new Shorebird release with #948. Patch branches are
  not used for it.
- Owner follow-up 2026-12-14 ("తనకి కావాలనుకుంటే వింటాడు; ఆఫ్ చేస్తే సౌండ్ వినపడదు"): `AskodoxPhoneSoundSwitch` puts ONE
  switch for every payment sound on THIS phone at the top of My phone payments and of the who-hears list. Native
  `sound_all_off` keeps everything silent: cloud voice, device voice, tune and beep; other phones' payments are acked
  `muted`. Rows and notifications still go on. The switch is hidden on app versions without the native method.
