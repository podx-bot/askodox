# Reel Machine for users -- design draft (Elephant, 2026-12-07)

Owner ask (2026-12-07): any ASKODOX user (shop owner, service, creator, job seeker -- every Business Kit, not one)
gets short reels made by themselves on a schedule. Each morning ASKODOX shows the ready reel; the user only says
అవును / కాదు / ఆపు. No auto-posting anywhere (skill `askodox-auto-fill-yes-no`, rule `every-business-ready`,
owner rule 2026-10-31: no automation on public Facebook / Instagram / YouTube).

## 1. What already exists (reuse, do not duplicate)
- `reel_maker.py`: staff product reel = photos + slow zoom + title / price card + logo + voice (ffmpeg). Kept as is
  for the Staff Workspace; its helpers `price_text`, `_font` (Telugu via RAQM), `video_watermark.ffmpeg_exe` /
  `LOGO` are reused.
- `staff_workspace.py` `_reel_audio`: ElevenLabs voice through `in_app_assistant._elevenlabs(container)` -> reused
  (same app voice, owner choice "Chaitra G").
- `business_creations.py` `reel_script` kind + `draft_prompt` truth rules (only the owner's facts, missing fact =
  never invented). The new script prompt follows the same rules; the user's approved reel script is ALSO saved as a
  `business_creations` row (kind `reel_script`, source `reel_machine`) so "My Creations" shows it.
- `periodic_jobs.py` runner -> new job `reel_machine` (300 s).
- `morning_brief.py` + `agents_meeting.py` = the morning command center -> a ready reel is a task / marketing ask.
- `ai_credits.py` -> new feature `reel` (free until staff set a rate, like every feature).
- App: `saveImageToGallery` (mime video/* -> Movies/ASKODOX) and `shareFile` (video/mp4) already exist natively:
  NO new native code, NO new plugin. `video_player` already in pubspec.

## 2. Scope: every role, one engine
One service `reel_machine.py`, one table set, a `scope` string:
- `biz:<business_id>` -- any shop / service / business of any of the 23 kit categories. Routes
  `/api/pos/businesses/{biz}/reels/...`. Owner or manager only (role check via `store.role_of`); other staff 403.
- `me:<user>` -- a person without a shop: job seeker, worker, creator, tutor at home. Routes `/api/me/reels/...`.
  Facts = what they told ASKODOX (`memory_facts`: work, town, likes) + their name.

The angle of a reel comes from DATA, never per-category code:
- `ANGLES` keyed by the kit WAY OF WORKING (flows 1-9: counter sale, menu, booking, job card, monthly, enquiry,
  classes, seats, OP token) + `me` angles (job seeker "available for work", creator "tip of the day").
  Each angle = te / en / hi topic line + what facts it needs (product with photo / offer / slots / none).
- A shop with several ways picks the angle in rotation.
- `high_stakes` subs (health, finance, real estate, ...) get the SAFE line in the prompt: no cure / return /
  guarantee claims, no "best doctor", only timings, services offered, how to book.

## 3. Setup by talking (finishes with yes / no / stop)
`GET .../reels` returns `setup` when no schedule exists: ASKODOX's own guess, never empty boxes:
- `often`: `daily` (default), choices `daily | weekly | festival` (festival = only festival / offer days)
- `hour`: 7 (IST, ready time), choices 6 / 7 / 8 / 9
- `language`: the screen language (te default), choices te / en / hi
- `voice`: on (our ElevenLabs voice); off = captions + soft tone only
- `topics`: up to 5 lines filled from the facts (best sellers with photo + price, the shop's own `offers` text, new
  items of the last 7 days, the angle line, festival days ahead)
- `cost`: the price line BEFORE the first schedule (owner ask): "నెలకు N రీల్స్ ఉచితం; తర్వాత ఒక్కో రీల్ ₹X AI
  Credits" or, while charging is OFF, "ఇప్పుడు ఉచితం". N = `reel.free_per_month` (default 4, Command Center
  setting `settings` key, bounds 0..60). X = `AiCredits.price("reel")`.
- `say_te / say_en`: the one spoken line "రోజూ ఉదయం 7 కి ఒక రీల్ రెడీ చేయనా? ..." (Tell).

Answers: అవును -> `POST .../reels/schedule {often, hour, language, voice, topics}` (the guess as is).
కాదు -> the app opens the mic with ONE short question "ఏం మార్చాలి?" + chips (వారానికి ఒకటి / English లో / 8 గంటలకి /
మాట లేకుండా); the words go to `POST .../reels/setup/change {words}` = ONE small model call that returns the changed
setup (validated against the choices; no model = simple word rules for often / hour / language / voice) -> shown
again for yes. ఆపు -> nothing saved, page closes.

## 4. Make (scheduler)
Job `reel_machine` every 300 s:
1. For each ACTIVE schedule whose next ready time (today at `hour`, IST, only on its days) is within 90 min and no
   reel exists for that scope + day: pick a topic, make the reel, state `ready` by `hour`.
   `weekly` = Monday; `festival` = only days in the festival / offer triggers.
2. A reel that is `ready` at `hour` -> ONE push "ఈరోజు రీల్ రెడీ" (route `/pos/<biz>/reels` or `/me/reels`,
   event key `reel_ready:<id>`), never at night (21:00-07:00 IST pushes wait until 07:00).
3. At most ONE scheduled reel per scope per day, plus at most ONE trigger reel (section 5) per day. Max 2 reels
   being made at once on the server (semaphore), each with a 7 min timeout.

Topic pick order (first that has its facts): festival within 2 days -> new stock (item added last 3 days with a
photo) -> the owner's own offer text -> slow week (this 7 days < 80% of the 7 before, reports perm read the same way
as `mentor.week_sales`) -> best-seller spotlight (rotating, never the same product two days running) -> the angle
line. The pick is recorded (`topic_kind`, `product_id`) so rotation works.

Script: ONE `write_text` call (JSON). Input = facts lines only. Output = `{"hook", "scenes": [{"kind", "text",
"say"}], "end"}`, 4-6 scenes, kinds `hook | product | offer | count | steps | end`. Validation in code:
- a price shown = ONLY the product record's price (`price_text`), the model never writes a price; any digit run in
  `text` / `say` that is not in the facts is removed (no invented numbers, no fake "only 2 left", no fake counts);
- `count` scene only with a real number from the facts (bills this month, years open if the owner said it);
- links / phone numbers removed (the end card carries the shop name + the ASKODOX shop link, drawn by code);
- banned pressure words (last chance, hurry, only today unless the offer text says so) removed;
- no model / bad JSON = a fixed template per topic kind (te / en / hi) so a reel is still made.

Voice: the `say` lines joined -> ElevenLabs (te / en / hi) -> mp3; failure = no voice (captions + quiet tone) and the
card says "మాట లేకుండా వచ్చింది". Duration = voice length clamped to 25-60 s (no voice: 30 s).

## 5. Festival / offer / new stock / slow-day triggers
`FESTIVALS` = DATA (date, te / en / hi name, greeting line), Dec 2026 -> Dec 2027, dates from published 2027
calendars (Sankranti 15 Jan 2027, Ugadi 7 Apr, Ganesh Chaturthi 4 Sep, Dussehra 9 Oct, Diwali 29 Oct, Christmas,
New Year, Republic Day, Holi 22 Mar, Eid-ul-Fitr ~10 Mar, Independence Day). A festival 1-2 days ahead, new stock,
a new offer text or a slow week = a TRIGGER reel made the same way (kind `festival | new_stock | offer | slow`),
shown as an extra card "పండగ రీల్ కూడా రెడీ" with the same 3 answers. Only for ACTIVE schedules (a paused schedule
gets nothing). Greeting lines are neutral, never religious claims.

## 6. Render (animated, explainer style of 2026-12-07)
New `reel_animator.py`, Pillow frames piped into ffmpeg (720x1280, 25 fps, H.264 `-preset veryfast`):
- palette: dark scene `#0F1B1C`, cream card `#FFF6E8`, teal `#0F5E63`, saffron `#FF8A3D`, brown text `#2B1A0B`
  (the app look); fonts `NotoSansTelugu-Bold` / `NotoSans-Bold` (Devanagari: Noto Sans Devanagari if bundled, else
  Hindi is written in the reel as captions only through the Latin font -> NOT acceptable: Hindi reels need the
  Devanagari font; if it is not in `assets/fonts`, the language list offers Hindi only when the font exists).
- scenes: hook = dark, big caption TYPED letter by letter; product = cream card POPS in (scale 0.85 -> 1.0 ease-out)
  with the product photo (from `pos_product_photos`), name, price COUNTING up to the record's price; offer = teal card
  pop + the offer words typed; count = a number counting up; steps = 3 small cards popping one after another;
  end = shop name + "ASKODOX లో ఆర్డర్ చేయండి" + shop link `askodox.com/s/<slug>` + logo.
- bottom: the spoken line as BIG captions (2 lines max, wrapped), and a voice WAVE bar from the mp3's real loudness
  (ffmpeg decodes the voice to 8 kHz mono PCM once; RMS per frame). No voice -> a slow sine wave.
- scene times = each `say` line's share of the voice length (by letters), min 2.5 s.
- static layers pre-drawn once per scene; per frame only the moving part is drawn (target < 40 ms / frame).
- the file is kept 30 days (`REEL_KEEP_DAYS`), then deleted by the job; the row stays (history says "file gone").

## 7. Ready card + the 3 answers
`GET .../reels` -> `today` (ready / making / failed), `extra` (trigger reel), `schedule`, `history` (last 60),
`cost`, `free_left`, `first_time` (the explain line is spoken once).
- **అవును** `POST .../reels/{id}/choice {choice: "yes"}` -> state `approved`; the app downloads
  `GET .../reels/{id}/video`, saves to the gallery (Movies/ASKODOX), opens the phone share sheet with a caption
  (`caption` = shop name + link, no hashtags spam); then `POST .../reels/{id}/shared` records it (count, time). The
  user posts it themselves -- WhatsApp status / Instagram / YouTube Shorts. Nothing posted by ASKODOX.
- **కాదు** -> ONE short question by voice "ఏం మార్చాలి?" + chips (వేరే product / మాటలు తక్కువ / వేరే offer / English
  లో); `POST .../reels/{id}/choice {choice: "no", change: words}` -> a new version (`parent_id`, `version+1`) is
  made at once in the background, the old one `replaced`. Max 3 redos per scope per day (409 `redo_limit`).
- **ఆపు** `POST .../reels/{id}/choice {choice: "stop"}` -> the SCHEDULE is paused (nothing lost, the reel stays in
  history, a one-tap Resume on the page). `POST .../reels/schedule/resume` / `.../pause` too.

## 8. History
Last 60 rows per scope: day, topic, state, shared count, file present. Re-share = download + share again (records
shared). Delete one = file + row. `DELETE .../reels` = forget all (files + rows + schedule).

## 9. Credits
- `reel` added to `ai_credits.FEATURES` (rate 0 until staff set it).
- Each MADE reel (scheduled, trigger or redo) after the month's free quota = one `reserve(user, "reel", ref)`
  on the schedule OWNER's account (`biz` scope: the shop owner; `me` scope: the person). Released when the reel failed.
- Insufficient credits = the reel is not made, the card says "AI Credits అయిపోయాయి, recharge చేస్తే రేపు రెడీ" (soft
  wording, owner rule) and the push is not sent twice (one `credits_low` push per day).
- free quota counted per scope per calendar month (IST) on MADE reels.

## 10. App (Flutter)
- `lib/features/reel_machine/reel_logic.dart` (pure: parse overview, buttons per state, cost line, chips) +
  `reel_machine_screen.dart` (`/pos/:id/reels`, `/me/reels`): setup card (guess + 3 answers + mic), ready card
  (preview with `video_player` network + signed header, play, 3 big buttons), extra trigger card, history list.
- Opened from: chat actions `shop_reels` (`/my-shop/reels`, shop tool -> Phase 1 keys automatically) and `my_reels`
  (`/me/reels`, add to PHASE1_KEYS); Seller page `s.reels`; Buyer page `b.reels` (Me side); morning brief task key
  `reel` + agents meeting marketing ask "ఈరోజు రీల్ రెడీ, చూడనా?"; the push.
- First open: the page SPEAKS one line (Tell) through `askodoxGuideSpeakerProvider`; seen kept in prefs.
- Small phones (320 dp) to tablets: one column, max width 560, buttons 56 px, video 9:16 box with max height 55%.
- Eye bar: words said on the bar while the page is in front go to the page (`AskodoxEyeBarWords.take`): yes / no /
  stop words answer the card on screen, other words = the "what to change" answer.

## 11. Privacy, deletion, registry
- `data_notices.RETENTION` row `reels`: "రీల్ వీడియోలు 30 రోజులు; చరిత్ర లైన్లు 60 వరకు; అకౌంట్‌తో పాటు తొలగిస్తాం."
- Account deletion removes `me:<user>` rows + files and the schedules / reels of shops the person OWNS.
  `test_reset` already removes every `business_id` row of a shop -> reels use column `business_id` too.
- Registry entry `reel_machine_yes_no` in `approved_features.json` (mid-list).
- `CLAUDE.md` checkpoint line.

## 12. Tests
- engine: setup guess for EVERY kit category (23) + `me`, schedule -> tick makes one reel per day -> approve /
  redo (version 2, limit 3) / stop pauses, festival trigger, slow week trigger, credits reserve + release on failure,
  free quota, price never invented (model text with a fake price is cleaned), digits not in facts removed, night
  push held, retention clean-up, account deletion.
- renderer: a 6 s reel renders to a real mp4 with ffmpeg in the sandbox (Telugu caption), frame time measured.
- routes: owner / manager / staff 403 / stranger 404, me routes.
- Flutter: pure logic tests (buttons per state, cost line te / en, chips).

## Owner decision needed
None: the owner gave the full spec. Free quota N = 4 per month is a Command Center number (he can change it).

## Not built (say so)
- Posting / DM to Facebook / Instagram / YouTube (owner rule: never).
- AI video generation (realistic people). The reel is an animated card video from the shop's own photos.
- Music (no licensed library bundled).

## 13. Goldfish review fixes (3 fresh reviewers, 2026-12-07) -- these OVERRIDE the sections above
Reviews: (a) what breaks, (b) fit with code / rules, (c) buildable alone. Decisions:
1. **Render outside the server.** The job only claims rows; a worker thread runs `python -m app.services.reel_animator
   spec.json` (separate process, `nice 10`, ffmpeg 2 threads). Max 2 at once. Measured: 30 s reel = 6 s total,
   5.6 ms a frame in the sandbox. Claim = row `making` + `lease_until` (10 min); a stale lease = retry once, then
   `failed`. UNIQUE(scope, day, kind, version). Temp files swept by the job.
2. **Made overnight, pushed at the hour.** Due reels are made from 00:30 IST (earliest hour first); `hour` (6/7/8/9)
   = push time only. ONE push per scope per day (the extra trigger reel is named inside it). Global day cap
   `reel.daily_cap` (SETTING_BOUNDS) protects the server.
3. **Charged ONLY on అవును** (ref `reel:<id>`), on the shop OWNER's credits (biz) / the person (me). Making, redos,
   previews, failed and skipped reels are free. Free quota = `reel.free_per_month` (SETTING_BOUNDS 0..60, default 4)
   APPROVED reels a month per scope; staff keep `free_per_day["reel"]` at 0. The yes button shows its own price
   ("ఉచితం -- ఈ నెల 3 మిగిలాయి" / "₹X credits") so every charge is seen before the tap. Setup card shows the month
   estimate for the chosen `often`. Insufficient = 402, the card says recharge, nothing lost.
4. **Unanswered = skipped** at day end; 3 unanswered days in a row = schedule paused + one push.
5. **Owner only** for `biz` (Seller page `who: 'owner'`); no manager path (it would spend the owner's credits).
   A schedule runs only while the shop exists with its owner; else paused.
6. **Files** in `<db dir>/reel_machine/` (never `/media`), 32-hex names, served only by `(id, scope)` routes with
   `Cache-Control: private, no-store`. Replaced versions deleted at once, skipped after 3 days, approved after
   `REEL_KEEP_DAYS` 30. No render when free disk < 1 GB.
7. **Truth:** the model writes only the hook and spoken lines and may NEVER write a number (any digit, Telugu /
   Devanagari digits, number words, %): such a sentence is dropped. Prices, offers and the shop's details are DRAWN by
   code from records: price = `price_paise/100` + unit ("₹240 / kg") + "+GST" when not inclusive, shown with a pop
   (no counting-up for prices). The offer scene shows + speaks the owner's own offer text verbatim. Claim words
   (free / best / guaranteed / 100% / original / hurry / last chance ... te / hi / en) are removed unless the
   owner's own text has them. No `count` scene from sales (private). The slow-week trigger only changes the product
   pick; sales numbers never reach the model.
8. **Products picked** = active, sellable (not `buy_only`, not `ask_price`, price > 0, tracked stock > 0 when
   tracked). The product price + offer text are saved in the reel row; re-share checks them and says "ధర మారింది,
   కొత్తది చేయనా?" when changed.
9. **Regulated kits** (`REEL_RULES` data by kit category / sub): health, finance, real estate, farm chemicals,
   jewellery (daily rates) = no product price, safe lines only (timings, services, how to book / ask), festivals
   opt-in. Liquor / tobacco words in a product = never a product scene. Unknown / "other" kits = no prices.
10. **Thin data:** no usable photo -> `needs_photo` = the card asks for ONE photo (camera) saved as the scope's reel
    photo (`reel_photos`, max 6); after కాదు a text-only reel with a big first-letter card. `me` reels use only the
    lines the person confirmed on the setup card (never raw memory facts).
11. **End card:** the shop link only when the owner's shop link is ON (`shop_links`), else "ASKODOX లో '<name>'
    వెతకండి". Call to action by way of working (`ANGLES.cta`): visit / order, book a slot, ask, join, call me for work.
12. **Answers:** ఆపు on a ready card asks ONE confirm -- "ఈరోజుది వద్దు" (skipped) or "రోజూ ఆపు" (paused). ఆపు on the
    extra card = no more trigger reels. కాదు with no words = the next topic. Change words -> fixed delta
    `{topic: other_product|other_offer|null, shorter, language, voice}` (one small model call, word rules
    fallback); max 3 redos a day, then the last version stays with yes / stop. Failed = one automatic retry, then
    "మళ్ళీ చేయనా?". First open with no schedule: ONE free preview reel is made at once and plays on the setup card.
13. **App:** preview = download once with the signed client to the cache, play the file, reuse it for yes. Yes =
    save to the gallery (owner asked "save to their gallery"; Android 10+, else share only) + WhatsApp / Instagram
    / YouTube buttons (explicit package, normal sheet as fallback) + caption copied. Morning brief task `reel`
    (server tuples + app kinds + titles) and its own agent `reel` in the meeting. Chat actions `shop_reels`
    (`/my-shop/reels`, Dart shop page names) and `my_reels`. Body >= 18 sp, buttons 56 px with icon + word.
14. **Languages:** te / en / hi / ta / kn / ml / mr / bn / gu / pa / or -- fonts copied from the app's own bundled Noto
    fonts (OFL) into `backend/app/assets/fonts/`, picked by script. Fixed fallback lines only te / hi / en (other
    languages without a model use English lines).
15. **Festivals:** DATA with dates checked against published 2027 calendars; per schedule `festivals` on / off and
    `skip_festivals`; festival reels off for health / funeral kinds.
Not fixed: a staff-editable festival list (data in code for now, one place); a Command Center capacity view.
