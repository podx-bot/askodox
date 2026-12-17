# ASKODOX — Claude Code project memory

Compact by design. Full history lives in `docs/ASKODOX_EXECUTION_TRACKER.md` —
read only its most recent 1–2 round sections, or grep it for a specific past
decision. Never read it in full "just in case." If anything here conflicts
with the actual repo or `git log`/`git show origin/main`, the repo wins — fix
this file, don't trust it blindly.

## Design first (owner 2026-12-07)
New features / big changes: plan with EGM (Elephant drafts, fresh Goldfish reviewers check) BEFORE code -- see
`.claude/rules/design-first-egm.md`. Plugin `egm@egm` is enabled in `.claude/settings.json`.
EGM artifact directory: docs/designs

## Reading testers' advice ("సలహాలు చూడు", owner 2026-12-09)
- `GET https://admin.askodox.com/admin/cc/page-feedback?since=<ISO time>` with header `x-askodox-staff-token` = the
  value of env `ASKODOX_FEEDBACK_READER_TOKEN` (a staff account with ONLY `analytics:view`, made by the owner in the
  console Staff page). Never print, log or commit the token; if the env is missing, ask the owner to add it.
- Answer = `summary` (page x tester group: yes / no %, people hurt, advice) + `items` (words, media ids, group, build,
  last 4 digits only). Photos / videos: `GET /admin/cc/page-feedback/media/{id}` (audited) only when needed.
- Report "today's top problems" = the top `summary` rows by people hurt, each with the advice words and a fix plan;
  start fixes only after the owner's అవును. Mark fixed items `done` (POST `/admin/cc/page-feedback/{id}` {status})
  only after the fix is merged: that sends the person ONE push "మీరు చెప్పింది మార్చాం".

## Current verified checkpoint
- `main` PR #1034 + the clips PR after it (2026-12-17, owner "ask and it does it, no need to repeat my words, no separate video button"): BROWNIE DOES WHAT IS ASKED -- `buddy_acts.py` (id -> meaning = DATA; the answer model may begin with `[do:<id>]`, no word list; an act whose `pet-brownie-<id>-v1.mp4` is not in app_files is never offered, so a new act = row + name in `BROWNIE_ACTS` + file, no patch). The friend answers at once and says the words back ONLY when no answer came. Touch = tickle, page open / after food = tail, left alone 20 s = tail / joy / hungry / asleep 22-6 (`askodoxBrownieMood`); any tap ends an act (`_stopAct`). Walk / party strip removed, `askodoxPetVideosOwn` moved to the picker. Brownie is a GIRL in the prompt. Nothing phone verified.
- `main` PR #1028 (2026-12-17, owner "Fix" after the advice check; squash 0d3d19a; server deploy SUCCESS; Shorebird 2016 patch 25 from `claude/patch-2016-p1` c7cafc2): ADVICE KEEPS SHOP SECRETS -- `rate_estimate.estimate` (3+ shops, 5+ drops min / max, mean rounded, never one shop's rate) for menu / xerox / listing rate guesses, screens say "అంచనా" (never "వేరే షాపుల్లో" / "దగ్గర్లో షాపుల రేట్లు"; guard `test_advice_estimates.py`); `advice_memory.SHOP_SECRET_RULE` in the routing + `_advise` prompts and the mentor prompt; camera lessons go in `answer_corrections` KNOW-HOW block (prefix `KNOW-HOW:`), not STAFF-CHECKED CORRECTIONS; morning brief tip అవును / కాదు / ఆపు (`askodoxBriefTipGo/No/Stop`, `business_tip_choices`, POST `.../morning-brief/tip`, answered tips skipped, ఆపు = 30 days). Nothing phone verified.
- `main` PR #1030 (2026-12-17, owner "why a video mark? make Brownie like a talking cat; repeat my words, answer my words"; design `docs/designs/brownie-talks/` after 1 fresh review): BROWNIE TALKS -- animal `puppy` = Brownie (real loops idle / talk / laugh cut from his clips, `brownie_face.dart`, photos `buddy-puppy-*-v2.webp`), picked like the others, feeding plays the real eating clip. EVERY friend repeats, then ANSWERS: `buddy_answer.py`, POST `/api/buddy/answer` (25 a person a day, 500 app-wide, never stored: `synthesize(store=False)`). A better talking loop = only add `pet-brownie-talk-v2.mp4` to `BROWNIE` app files (no patch). Nothing phone verified.
- `main` PR #1021 (2026-12-17, owner "real-looking AI videos of my own pet, not a cartoon"; design `docs/designs/own-pet-videos/`): PET VIDEOS on `/me/buddy` -- Brownie stands IN THE PUPPY'S PLACE in the picker, moving (`AskodoxPetVideosTile`, owner: never a separate button); his 8 samples (`pet_videos.dart`, `pet-brownie-<id>-v1.mp4` in `app_files`, free for all) + OWN PET (`own_pet.dart`, `pet_videos.py` `ACTIONS` = data per animal group, `/api/buddy/pet*`): photos -> Haiku picks the best, people cut out -> yes -> "with you now?" (no = memory, never hospital / vaccine) -> action -> Gemini Omni in the background -> push `/me/buddy?start=pet`. MONEY GUARD: `ASKODOX_PET_VIDEOS` default `staff` (owner / staff / testers); `on` = everyone only while AI Credits charging is on; feature `pet_video` floor Rs 45 (`FULL_PRICE`); caps 5 a person / 40 a day. Needs Gemini credit. Also fixed: `AskodoxBuddyPictures.get` waited for itself (first fetch never ended). Nothing phone verified.
- Branch `claude/delivery-live-card` (2026-12-17, owner "Yes" on the shown design; on top of #1027): COUNTER DELIVERY IN TWO TAPS -- `/pos/:id/sale` Delivery = Cash / UPI / Collect there in the page (`_deliver`, the ordinary fast bill hold of 3 s), place by mic (`_deliverySaid`, `askodoxSplitBillPlace`), the sheet only behind "Number / map"; `lib/features/fast_bill/delivery_live.dart` = live cards + map + "N on the way" + voice (`askodoxDeliverySaid`, 12 languages, `askodoxCounterSayProvider`). Server `PosDeliveryJobs.live` (GET `desk/deliveries`, no paid map call), `fast_order.say_place` (POST `desk/orders/{id}/place`); a counter delivery has a token. FOUND: a delivery person's "I will come" without the one-time location agreement was kept but never given, silently -> now 409 `location_consent` and `/me/deliveries` asks yes / no once; that page is open in early access (their push landed on the 🚧 page). Registry `counter_delivery_live_card`. Dart + server = patch on 2016 after the deploy. Not phone verified.
- Branch `claude/delivery-no-phone` (PR #1027, 2026-12-17, owner screenshot: walk-in bill stopped on "ఎవరికి డెలివరీ? / ఫోన్ నంబర్ నొక్కండి", "the process stopped right there"): COUNTER DELIVERY NEEDS NO PHONE -- `AskodoxCounterDelivery` money buttons armed 450 ms after opening with no phone condition, phone optional, mic `askodoxCounterSayPlace` (`askodoxHearDeliverySaid` = number + place from speech), Stop `askodoxCounterDeliveryStop`; sent sheet with no number = "Send the customer the link" (share list). Server: `PosFrontDesk.place` skips the phone rule for a staff counter order (`address_later`), and `_items_from(staff=True)` never stops the counter on the buyer's menu rules (finished today, print-rate item, qty up to 10,000, ask-the-price item takes the counter's `price_paise`). Dart + backend = patch on 2016. Not phone verified.
- Branch `claude/cash-voice-delivery-tap` (2026-12-17, owner phone test of the counter page): MONEY IS SAID -- `lib/features/fast_bill/money_said.dart` (`askodoxMoneySaidProvider`, switch `askodoxMoneySaidOn`): every counter page that takes money calls it at the tap; online = "online payment", never "came". Held bills = chips on `/pos/:id/sale` (`askodoxPosHeldChip-*`), pause button reopens. Dart only = patch on 2016. Delivery without a phone number: done in PR #1027. Not phone verified.
- Branch `claude/three-sources-one-voice` (2026-12-16 23:11, owner "mail, SMS, notification of one payment = one sound, at once"): `handle` synchronized (a pushed mail + an SMS in the same instant were two voices), `takeAskedMail` / `ASKED_MAIL_DOUBTS` (a ❓ mail row used to swallow the bank SMS silently), an unnamed mail sender proven by the same UPI reference (no question), `Player.reserve` (tune at once, voice follows), `partsBudgetMs` 1.8 s, `debitWaitMs` (only an unsure debit waits 60 s). Kotlin = goes with #1007 in the NEXT release; owner 2026-12-16: do not build the .aab until he asks. Nothing phone verified.
- Branch `claude/my-letters` (2026-12-16, owner "everyone as they like: I type in English letters, I can read only Telugu letters"; stacked on `claude/kit-answers`): LETTERS EACH PERSON READS -- `read_script.py` (table `read_script`, chips in 11 languages, capability `read_native` / `read_latin` for the prompts, routing field `letters`, one `to_native` rewrite when the model slips); no choice = letters as typed + ONE chip under the first answer of a chat. Never force one script for a language. Server only. Not phone verified.
- Branch `claude/fraction-pictures` (2026-12-16, tester, class 5 fractions: "1/3 of an apple" was drawn as "3 apples x 1 apple"): FRACTIONS DRAWN RIGHT -- `explainer.py` scene field `fraction` -> `draw_fraction_scene` (whole cut into equal pieces, taken ones coloured, + - = < >); `fraction_for`: the numbers the SENTENCE says win; `split_glued` also splits a glued `>>` / `%%` line; `question_key` version 3 (older kept stories are drawn again). Server only. Not phone verified.
- Branch `claude/kit-answers` (2026-12-16, tester: chicken shop got every shop's list, beauty parlour got invented taps + Telugu words left in an English-letter answer): KIND PAGES FOR THE BRAIN -- `kit_pages.py` (`FLOW_PAGES` / `TOOL_PAGES` = data, one row per way of working / optional tool, guard test) -> `prompt_block(own words, history)` in the routing + `_advise` prompts, after the cache mark; `script_match.stray_native` rewrites a mixed answer even with `lang_lock`. NOT built: chat buttons that open Bookings / Job cards / Members / Yield (needs names in the app's `askodoxShopToolPages` + `chat_actions`). Server only. Not phone verified.
- Branch `claude/poster-words` (2026-12-16, owner on the tester's Sankranti tiffin poster: "what kind of ugly poster is that"): POSTERS THAT LOOK LIKE POSTERS -- `poster_draw.py` draws (`poster_file.py` = words only): `OCCASIONS` = data (theme, garland / flags / lights, pictures), 185 pictures `assets/poster_art/*.webp` (Noto emoji 3D, Apache-2.0, + own idli / dosa / vada / laddu / pongal pot), Baloo letters + Noto for every Indian script; 1 item = big picture + price seal, 2-4 = cards, more = rows with a small picture, 0 = greeting. The model picks `occasion` / `art` names only from the lists (`poster_draw.art` drops others). `_board_name` ("maa tiffin center" = our, not a name), `_say_once`, chips in the reply's letters (`reply_suggestions.one_script`). A new occasion = one row, a new picture = one file. Server only. Not phone verified.
- Branch `claude/bank-mail-native` (2026-12-16, owner's phone test of #1004: Rs 1 HDFC credit mail came, no sound): BANK MAIL READ BY ITS MONEY SENTENCE -- `PaymentAlertParser.parseBankMail` (advert words around the sentence no longer drop it; payer from "Sender: NAME (VPA"), `unnamedMail` (sender shown only as "alerts" = ❓ row, `mail_senders` after the person's answer), mail group head read only where the app shows no single mails (`mail_child:`), `mailLast` in the native status -> card line `askodoxMineMailMissed`. #1006 = Gmail pictures go on to Manage labels -> Updates / Primary ticks. Includes #995 (a tapped payment notification opens it). Kotlin = NEW Shorebird release (.aab), never a patch on 2016. Exact cause on his phone not proven (parser reproduced it with the advert). Nothing phone verified.
- Branch `claude/fast-orders` (2026-12-16 18:51, owner "only Cash is fast, parcel and delivery are slow, 5x everywhere"; design `docs/designs/fast-bill/` last section): FAST ORDERS -- `fast_order.py` (`run` = place + accept + bill + delivery job in ONE idempotent call POST `.../desk/fast-order`; `ride` = delivery of ANY order POST `.../desk/orders/{id}/ride`; `rider_step` = the delivery person's picked / done move the desk order, cash at the door closes the bill). Customer marks the place on `/t/{token}` (`set_place`, `/t/static/where.js`, Caddy geolocation for `/t/*`). `advance` may jump to handed / out_for_delivery; counter parcel paid + packed 15 min = closed by itself. App: `AskodoxFastBill.order` (parcel / table on the green card with the token, 3 s hold), Parcel row Cash / UPI / later, delivery sheet = number + one tap on the money, `AskodoxCounterDeliverySent(result:)`, Live orders row buttons `askodoxOrdersQuick*` + minutes chips, bar words `askodoxHearOrderWay`; map page Telugu + opens at the shop (`center`, never a pin). Registry `fast_orders_one_tap`. Dart + server + Caddy. Same branch (19:09): OWN PHONE UNLOADING `/pos/:id/unload-live` (`unload_live.dart`, records to the gallery, count + kg per trip -> today's lot), Camera eyes offers it first; Yield page ONE next-job card + chicken lot one question at a time; a starting figure is "only an estimate", NEVER another shop's experience (guard `test_plain_telugu_words.py`). #1002 = Shorebird 2016 patch 16: Cash bill PHONE VERIFIED (Rs 40).
- Branch `claude/bank-mail-one-switch` (2026-12-16, owner "just add it, no API, no forwarding", yes on the picture): BANK MAILS = ONE SWITCH on My phone payments (`bank_mail_card.dart`, `askodoxBankMailState` off / noAccess / quiet / waiting / heard; quiet = no mail-app notification for 7 days -> yes / no to its setting; Android cannot tell that another app's notifications are off, so never say "it is off"), Gmail-app pictures `/me/guide/gmail-app` (part 2 = another Gmail), forwarding shown only to people who set it up. Never bring forwarding / Gmail connect back for new people. Dart + server only. Nothing phone verified.
- Branch `claude/counter-fast` (2026-12-16, owner on his phone: "I see no change", "Delivery must pick the partner + map", "help modes nowhere"): COUNTER PAGE FAST -- `/pos/:id/sale` (the page he and the chat use; #1001 had put the pad on `/me/business/:id/bill`): flat tiles, `AskodoxBillPad`, `askodoxPosShow`, Cash one tap (`AskodoxFastBillDesk`), UPI / Due (`AskodoxPosPaymentSheet(start:)`), boxes behind `askodoxPosFind` on phones; `pos_counter_orders.dart` tables made in place / parcel token / `AskodoxCounterDelivery` (GET `desk/receivers`, map pin, rider, paid) -> `AskodoxCounterDeliverySent` (delivery job on the desk order, tracking link, Porter / Rapido). Delivery job uses the ORDER's pin (km, maps_url, trip target) and writes the rider on the order. The word "ఐచ్ఛికం" is gone ("కావాలంటే"; guard `test_plain_telugu_words.py`). ☰ menu both sides: `askodoxMenu-helpModes` + switch. Shorebird 2016 patch 14 = #1001. Held: PR #995 (Kotlin, next native release). Nothing phone verified.
- Branch `claude/own-bills-alerts` (2026-12-16, owner "our bills' PDFs by themselves for GST + tell us when a quota / key / build / link fails"; design `docs/designs/own-bills-alerts/` section V2 binding after 2 fresh reviews): OWN BILLS `own_bills.py` (view `ownbills`; mail to `bills-<random>@fwd.askodox.com` through the SAME paymail/mime webhook, 12 MB only for that address; `field_crypt.seal_bytes`, no key = refused; `VENDORS` = data; `check_values` drops what the bill's text does not hold; ZIP + Excel) + ALERTS `ops_alerts.py` (view `alerts`, job `ops_alerts` 15 min in its own thread; a check returns (found, sure(key)); closes only when `sure`; push route `/admin/command-center`, `/admin` is NOT an app route). A new check = one function + one `store.look` in `run`. Never open a commission link from the server. Claude 400 "credit balance" and ElevenLabs 401 `quota_exceeded` = quota, not key. Registry `own_bills_gst_and_owner_alerts`. Server only (no patch, no .aab). Owner must type the GSTIN and point billing mails to the address.
- Branch `claude/command-center-map` (2026-12-16, owner "design is good" + "who uses how much, which business, support: audit and rearrange the Command Center"; design `docs/designs/command-center-map/` section 5 binding after 2 fresh reviews): COMMAND CENTER MAP + USAGE REPORT -- nav = SEVEN headings as data (`admin_console_nav._HEADINGS`; a new page must be placed there, test fails otherwise), teal + gold look, Home = service strip + tiles (`homeTiles`) + to-do. `usage_report.py` (view `usage`, GET `/admin/cc/usage`): `AiUsageUserMiddleware` notes each signed person's successful write in memory, job `usage_flush` 60 s -> `usage_days` / `usage_minutes` (counts only, 400 days, deleted with the account); a new timer / start-up / preview POST = one pattern in `BACKGROUND`, a new area = one row in `AREAS` / `SHOP_AREAS`, else `ai_usage_meter.note_side`. `support_desk.py` (view `supportdesk`, GET `/admin/cc/support-desk`). Registry `usage_report_support_desk`. Server only (no patch, no .aab). NOT built: own bills + GST locker, push alerts for quota / key / build / links (next).
- Branch `claude/shop-plans` (2026-12-16, owner "Yes" on his 4 plans; design `docs/designs/shop-plans/` section 7 binding after 1 fresh review): SHOP PLANS -- `shop_plans.py` (data `PLANS` / `TRIALS` / `TASTE`; tables `shop_plan_*`) + `routes/shop_plans.py` (`plan_use(...)` = the ONE wrapper a route puts around a paid AI job: photo, video_catalogue, auto_reel), billing kind `shop_plan` (audience `shop`, checkout needs `business_id`), plan credits = ledger mode `plan:<term>` used before the recharge, console view `shopplans` (state off / test / on; ON refused until AI Credits charging + Play Billing). App `lib/features/shop_plans/` (`/pos/:id/plans`, limit sheet), voice entries asked BEFORE the mic (`AskodoxHoldMic(businessId:)`) and counted after the bill by its own id. STATE IS OFF: nothing is stopped. NOT BUILT: Play Billing, reply voice for credits, stopping a camera at its hours, yearly plans (owner: later, after real numbers). PR #998: a bigger job runs the costly model once (reading the question = Haiku), log has `out_tokens`. Nothing phone verified.
- Branch `claude/credits-x10` (2026-12-16, owner's credits plan; numbers in his sheet ASKODOX_AI_Credits_plan_2): CREDITS SHOWN x10 -- `ai_credits.CREDITS_PER_RUPEE` 10, packs 100 / 250 / 500 = 1,000 / 2,500 / 5,000 (INACTIVE until staff), ledger stays paise. TYPING FREE: `RATE_DEFAULTS` chat 0, reasoning 750, voice 200, image 1000 paise; `plan_version` 2 moves settings saved earlier once, `charging` never touched (OFF). Bigger job = feature `reasoning` (`_asks_bigger_job`), photo READS = new feature `photo_read` (0), `image` = made pictures. First recharge +50%, daily 10% gone. Notices 10 paise. App `askodoxCredits`. NOT BUILT: charging voice (voice bill / dues 5 credits, ASKODOX reply voice for people with credits, phone voice otherwise), shop month plan (price open), Play Billing (a Play build cannot sell packs without it), chat cost cut, Indian OTP sender. Nothing phone verified.
- Branch `claude/help-modes` (2026-12-16, owner "Ok good" on canvas 3uFJWvNsv8Fj5KLUPBeFvz; design `docs/designs/help-modes/` section 8 binding after 1 fresh review): HELP MODES on `/me/guide-help` -- switches show / mistakes / voice (`AskodoxGuideHelp.voice`), MISTAKE WHILE TYPING (`box_check.dart`: phone, PIN code, GSTIN, e-mail by shape on the phone only, ring + card, own layer in `ask_everywhere.dart`), PRACTICE `/me/practice` (3 pretend bills, no repository), READY QUESTIONS (`page_questions.dart` + `page_help_sheet.dart`, typed out from the phone). Registry `help_modes_practice_page_questions`. Dart only = patch on 2016. Nothing phone verified.
- Branch `claude/guide-voice-stops` (2026-12-16, owner phone: X / Stop on the guide question closed the words but the voice went on): `askodoxHushGuide()` (in_app_guide.dart: new turn + native stopSpeaking) on the eye line's X, all its buttons / chips / send, box walk end, walkthrough stop, Stop of payment voice setup / paymail / phone setup / picture guide / interview / ready card, and when another page opens. Dart only = patch on 2016. #987 (history survives sign-out) PHONE VERIFIED 2026-12-16: 4 old rows back after sign-out + sign-in.
- Branch `claude/payment-history-signout` (2026-12-16, owner: "I signed out and the old payment history is gone"): PAYMENT HISTORY SURVIVES SIGN-OUT -- `payment_history_keep.dart`: sign-out no longer calls the native `clear`; it turns reading / speaking off and hides the rows (`askodox.payalert.away.v1`), the same number's sign-in restores rows + apps + accounts + shop settings (`askodox.payalert.shopconfig.v1`, no token) + voice; another number = rows archived under the first account (`askodox.payrows.v1`, merged by `localEvents`) then cleared; delete account = `askodoxPayAlertsForget`. `askodox.mine.payalert.v1` is now account-scoped (it leaked account names to the next number). Dart only = patch on 2016. PHONE VERIFIED on 2016 the same night: test voice + a real Rs 1 PhonePe payment spoken with the payer's name, one history row.
- PHONE TESTING on 2016 (owner, Samsung SM-S711B, 2026-12-15): Batch 1 test 1 -- opens in 1 s, opens without net with the "No internet" strip = PHONE VERIFIED. Found: the strip stayed "Slow internet" about a minute after the net came back -> branch `claude/net-strip-clears` (`net_quality.dart`: looks every 5 s offline / 10 s slow, instant second reading after no net, look on resume). Dart only = patch on 2016; re-test pending.
- `main` PR #960 + #963 + #964 (2026-12-14, owner "1 n 2 ok" on the QR print pictures; design `docs/designs/qr-print/` section 15 binding, branch `claude/qr-print-design`): QR PRINT -- server `pos_print.py` + `routes/pos_print.py` (rates `pos_print_rates` said in words, files AES-GCM chunks on the volume deleted 2 h after handed / 24 h max, quote = dry-run bill, print order = takeaway desk order + `pos_print_jobs`, pay-first = owner UPI collect kind `print` with unique paise 24 h, a payment notice = ready for ONE tap, owner confirm = one bill, shop PC pairing `/print/api/*`), web (`/s/{slug}/print` no-script pages, `/print` PC page + desk.js, Caddy `/print*` + 26 MB), app (`/order-desk/print`, Live orders print card, setup `/pos/:id/print`, page name `print`, chat actions `shop_print` / `print_files`). Flag `print.enabled` OFF until the owner turns it on. Auto print only on payment-company-confirmed money (not built: no Razorpay print path). Unattended print box (`print_box_plan.md` section 9) NOT built (needs a new release). Patches: 2015 #1, 2014 #4 (`claude/patch-2014-p1`), 2012 #23, 2011 #25, 1990 #26. Also #953 / #954 (talk button never stuck; live mic OFF in main() = no recogniser ticks, talk turn ends after 1 s). Nothing phone verified.
- RELEASE 1.0.0+2016 (2026-12-15, Shorebird release from main 2cad9b6, `play-bundle-2016`, REPLACES 2015 for the closed test; uploaded by the owner): same app as 2015 + #969 Play manifest strip also drops FOREGROUND_SERVICE_CAMERA + `AskodoxEyesKeepService` (Play Console FGS declaration wanted a demo video; Camera eyes is early-access only, page keeps the screen on instead; bring back with the declaration + video when Camera eyes opens). Checked in the bundle: no CAMERA FGS / SPECIAL_USE / SYSTEM_ALERT_WINDOW / REQUEST_INSTALL_PACKAGES / BACKGROUND_LOCATION / SMS / AD_ID; notification listener in. Also #968 (server): finance offers (loan / card / insurance) hidden from customers until `ASKODOX_FINANCE_OFFERS=on` (Play Financial features = none, owner 2026-12-15). Play Console answers 2026-12-15: target 18+, Data safety filled (no sharing), Advertising ID No, Health = Activity and fitness, trader yes + https://askodox.com/terms/, category Shopping. From now on Dart-only patches go to 2016. Nothing phone verified.
- RELEASE 1.0.0+2015 (2026-12-14 night, Shorebird release from main d2a1f0d, `play-bundle-2015`, for the closed test of 14 testers): holds #952-#959 -- #953 talk button never stuck, #954 no recogniser ticks (live mic off) + talk answers 1 s after you stop, #955 SHARED BANK-SMS WORDING (`payment_shapes.py` + `/api/me/payment-shapes`, staff `/admin/cc/payment-shapes`; Kotlin `PaymentAlertParser.kindsFor` / `shareableShape`, `queueShare`, methods `pendingShapes` / `clearShapes` / `setSharedKinds`; app `askodoxSyncPaymentShapes` at Home start; only the skeleton + bank SMS id + answer travel, 2+ people and 80 % agree, own answers win, shared "none" only stops the question), #956 bank mail one yes (`paymail_screen.dart`: banks found on the phone -> straight to the Gmail steps, "Change banks"), #959 guide help On / Off switch + picture guides, #957 iPhone web app infra. From now on Dart-only patches for 2015 come from main. Nothing phone verified.
- `main` PR #937 (2026-12-13, tester advice 29 / 30 / 32 + owner "అవును, రెండూ చేయండి"; squash 1a61bf4; server deploy live; Shorebird 2012 patch 17, 2011 patch 19, 1990 patch 22): the 🚧 `/soon` talk OPENS with what the page will do + one example, then the first question (`page_wish` opening turn = empty `said` + empty `talk`; no model -> app `askodoxSoonFirstLine` from the page help); interview prompt: "you" = ASKODOX, a question about how ASKODOX will do it is about the page; the whole page plan reaches the model (`what` up to 1200 letters). `/money` (My money) open for everyone. Advice 27 (#925), 29, 30, 32 marked done. Nothing phone verified.
- `main` PR #934 (2026-12-13, owner "Merge"; squash 546a6e3; Dart only, no server change; Shorebird 2012 patch 16 (`claude/patch-2012-p2`), 1990 patch 21 (`claude/patch-1990-p4`), 2011 patch 17 (`claude/patch-2011-p3`)): PAYMENT VOICE FIRST for closed testing. Right after sign-in, before `/me/interview`, a new person lands on `/me/payments/voice-start` (`AskodoxPayVoiceFirstScreen`, logic `lib/features/money_home/pay_voice_first_logic.dart`): one spoken step at a time (on via `askodoxSwitchOnMyPhoneVoice` = My phone voice with every installed bank / UPI / SMS / email-alert app, notification access, battery, autostart only where `autostartPage`, test voice heard yes / no), numbered taps with exact button words per maker family (samsung / xiaomi / vivo / oppo / other), greyed switch -> "Allow restricted settings" taps; answers only అవును / కాదు / ఆపు. Memory `askodox.payvoice.first.v1` (done_at, stopped_at, stops, asked_day), progress shared with My phone checklist key `askodox.mine.payalert.setup.v1`. Home (`AskodoxStartupHint.checkPayVoice`, checked before the interview) re-opens it once a day while unfinished or when a finished setup broke (reason `broken`); ఆపు = 12 h quiet, 3 stops = weekly. Non-Android skips. Flags `askodoxPayVoiceFirstOn` / `askodoxPayVoiceFirstSpeaks` (true in main.dart). Registry `payment_voice_first_after_signin`. Goldfish review not run. Nothing phone verified.
- `main` PR #932 (2026-12-13, owner "అవును, merge"; squash c85678e; server deploy SUCCESS; Shorebird 2012 patch 15 (`claude/patch-2012-p2`), 1990 patch 20 (`claude/patch-1990-p4`), 2011 patch 16 (`claude/patch-2011-p3`)): MONEY RECEIVED BUTTON closes #930's known gap. An order with an invoice and `invoice.balance_paise > 0` shows `askodoxOrdersStepsGotMoneyCash/Upi/Part-<id>` ("డబ్బు తీసుకున్నాను · క్యాష్ / UPI", "కొంత / కార్డ్" = bill sheet with the balance). `PosFrontDesk._money_in` runs after any recorded payment (desk `bill()` on a billed or new bill, and the Bills page `bills/{invoice_id}/settle` route via `money_in_for_bill`): takeaway ready / packed -> handed, delivery out_for_delivery + `_paid_up` -> delivered, then handed / served / delivered + `_paid_up` -> done (`system:auto`, `auto_steps` rule); no 12 h window; part payment stays; buyer gets the same thank-you push. `advance()` to the stage the order is already at (handed / served / delivered / done) is a no-op (`_SameStage`), so a staff Done tap after the money finished it is not an error. Registry `order_money_received_button`. Nothing phone verified.
- `main` PR #925 + #926 + #930 + #929 (2026-12-12, owner "అవును, merge"; squashes fd5066d, 591bcb6, ad6381c, 4c0333d; server deploy SUCCESS; Shorebird 2012 patch 14 (`claude/patch-2012-p2`), 2011 patch 15 (`claude/patch-2011-p3`), 1990 patch 19 (`claude/patch-1990-p4`, WITHOUT #929: that base has no live mic `askodoxLiveMicBroken` / `AskodoxLiveWords`)): #925 shop search box finds shops by an item name (spaces ignored); #926 Add another business loads the State list; #930 CASH ORDER ASK + AUTO STEPS -- `shop_order_rules.decide(paid, known)`: safe-pay orders and returning customers' cash orders auto-accept, a NEW customer's cash order stays placed and rings the shop by voice (code `new_cash`); after the yes `PosFrontDesk._auto_steps` (run from `escalate_due` / `orders()`, actor `system:auto`, only orders touched in 12 h, `auto_steps` rule, "status auto off") moves accepted -> preparing (`ready_by` = PREP_MINUTES / promise) -> ready -> packed, table ready -> served after 10 min, handed / served / delivered -> done when `_paid_up`; no fixed time for ASK_SHOP templates; buyer POST `/order-desk/mine/{id}/received` ("అందింది"), shop POST `.../desk/orders/{id}/not-ready` (+10 min). #929 CLAUDE-STYLE CHAT BAR: `lib/shared/widgets/askodox_chat_bar.dart` + `askodox_page_chat_bar.dart` on 19 chat boxes ([+] [box] [eye] [mic] [Talk/Send]; mic -> [X] [wave] [Stop] [Send], reading box above; Stop = words to the box, Talk = hands-free talk). Known gap: an already-billed unpaid takeaway has no collect button, so auto Done waits for payment. Nothing phone verified.
- `main` PR #927 (2026-12-12, squash 0ddc27a, server deploy SUCCESS; Shorebird 2012 patch 13 from `claude/patch-2012-p2`, 2011 patch 14 from `claude/patch-2011-p3`; NOT on 1990: that base has no `/api/app-files` fetcher; owner "ఇప్పుడే మొదలుపెట్టు"; design `docs/designs/askodox-buddy/` section 12 binding after 2 fresh reviews): MY TALKING FRIEND -- 4 ORIGINAL animals (chick Tittu, calf Golu, puppy Banti, baby elephant Gajju, teal + gold scarf; never a copy of another app's character), 24 transparent WebP poses served by `/api/app-files` (`BUDDY_FILES`). Server `buddy.py` + `routes/buddy.py`: POST `/api/buddy/voice` (phone m4a only, ffmpeg resample to 44.1 kHz then pitch per animal x mode, mp3 + levels every 60 ms, nothing kept), GET `/api/buddy/line/{animal}/{mode}/{line}` (fixed lines said ONCE by the app voice, kept pitched on disk; no engine = 503 + words, never a second voice), POST `/api/buddy/video` (540x960 from 3 stills via concat, own gate of 2, shop band = shop name after member check); caps in `buddy_uses` (300 voice / 30 video per India day). App `lib/features/buddy/`: `/me/buddy` (picker yes / no, talk / feed / tickle / video, share to WhatsApp status after yes, Kids mode never shares, leaving Kids asks a grown-up), header `AskodoxBuddyCorner` on the chat tab (🐣 invite, morning yes / no / stop, payment cheer picture + amount 4 s, no voice), Me page `b.buddy`, Profile `profile-buddy`, chat action `buddy`, prefs `askodox.buddy.v1` account-scoped. Dart + backend only = Shorebird patch. Nothing phone verified.
- `main` PR #907 (2026-12-11, squash 488e2074; owner: build every gap from the marketplace comparison Doc, escrow through a partner because ASKODOX never holds money, demo test both sides, then a joint test) + branch `claude/marketplace-wave2`: MARKETPLACE GAPS. (#907) stock holds + delivery promise, one cart across shops (`buyer_cart.py`, `/cart`), SAFE PAY escrow `escrow.py` (flag off, Razorpay Route TEST sandbox only; ASKODOX never holds the money; owner questions open: Route vs the 2026-10-27 no-collection rule, gateway fee, GST TCS / TDS), photo listing fill, due reminders from a paper photo (`/me/due-reminders`), camera count, tickets without a partner in `pos_seats.py` (entry QR + gate check, `/shows/near`, repeat shows, cancel hours; `ticket_partners.py` chain / bus / rail behind flag `tickets.partner_inventory` False). Demo test `backend/tests/test_marketplace_demo.py`. (wave 2) service orders pickup -> work -> drop (`service_orders.py`, job page `/biz/:id/jobs/:job`), shop extras (size charts, compare, old item exchange, warranty reminder), prescription photo to up to 3 pharmacies (`rx_orders.py`), people's posts (`classifieds.py`: used items, property with visits, vehicles; no payment), shops directory (`shop_directory.py`); lodges book by day in the bookings steps page (kit `book_mode=day`). Demo test `test_marketplace_demo_wave2.py`. Nothing phone verified.
- `main` #906 + #911 + #908 + camera AI page PR (2026-12-11, owner: "AI + కెమెరా తో పశువుల లెక్క, స్పీడ్ తగ్గించుకోండి, చాలా features"; design `docs/designs/camera-ai-modes/` section 7 binding): CAMERA AI. #906 NATIVE engine (`AskodoxVision.kt`, Play services TFLite 16.4.0 FROM_SYSTEM_ONLY, EfficientDet-Lite0 int8 320 + YAMNet via `/api/app-files` with pinned sha256; channel `com.askodox.app/vision` load / detect / listenStart / hear / listenStop). #911 `ai_jobs.dart` pure rules (gate / path finder, herd back-by, produce grades by colour, night filter, birth pen, vehicle speed / board / road / drowsy / trip, home sounds / fall / phone fall, reps, te / en / hi lines, aid lines). #908 `/api/camera-ai` pairing by 6-digit code / QR, listeners yes / remove, alerts (baby_cry, fall, scream, smoke_alarm, glass, herd_missing, birth; per-kind gaps, 30 days) + photo_count grades + camera_eyes alert kinds. Page `/me/camera-ai` + `/pos/:id/camera-ai` (`AskodoxCameraAiScreen`, `/my-shop/camera-ai`, staff tool `cameraai` = sell, chat `camera_ai` / `shop_camera_ai`): one job while the page is open, `AskodoxAiRunner` (back-off from `deviceHealth`: warm / low battery x3, very hot pause, vehicle x4), `AskodoxAiVoice` (tone + ASKODOX clip fetched at start, phone voice only without a clip), speed limit is the person's own yes, front camera = driver (ML Kit face) instead of road, boards via ML Kit text + red share; camera eyes' night alarm held back only by `AskodoxAiNightCheck` (cat / dog / bird, good light, 3 of 3, never downloads at night). Native part needs the combined Play bundle; not phone tested. Not done: running with the page closed, own-trained models (animals by kind beyond COCO, produce by AI), speed cameras / plates.
- `main` #891 + #893 (2026-12-11, owner: "show it to the camera and that page's work is done"; design `docs/designs/camera-work/` section 10 binding after 2 fresh reviews): page `/pos/:id/camera-work` (`AskodoxCameraWorkScreen`, tile + staff tool `camerawork` = sell, `/my-shop/camera-work`, chat action `shop_camera_work`). Server `camera_work.py`: one read (`classify`, whose bill decided in code by name / GSTIN / phone, else `ask_whose`) -> product / shelf / menu (desk import), supplier bill (opens `AskodoxPosBillPhotoScreen(read:)` filled), our sale slip (`sale_preview` / `save_sale` via `create_invoice`, card nonce, duplicate / old date / total warnings, credit needs a customer, serial items to the counter), our bill brought back (`return_preview` / `save_return` via `create_credit_note`, walk-in = full refund, dues customer = off dues). Shop video: `deskMenuVideo` items, yes adds them, then video with voice / without / none (`build_reel` ffmpeg under the reel lock, `/camera-work/reel`, by name after adding; voiced = 1 AI Credits image use). Reads 300 / shop / day, members checked before AI, staff saves push the owner, 320 px proof 90 days, video 24 h. Chat photo / video handed over (`askodoxCameraWorkPhotoProvider`, `askodoxCatalogVideoProvider`). Dart + backend only; goes in the combined Play bundle with #889 / #890. Not phone tested.
- `main` PR #897-#919 (2026-12-11, merged as merge commits #901-#919; tester advice 25 on /me/bills marked done = one push):
  OLD PAGES STAGE 2 DONE -- NO `?full=1` PAGE LEFT ANYWHERE. Each gap page got its missing parts in its 3-step twin, then the
  old class went: bills (#899), my work (#897), small ones (#900: collect, dues one bill, reports/day, /me/dues month, stock
  valuation, day close), desk menu photo / shelf + /biz/:id/menu (#901), tables + table order (#903), sales (#904), customer
  order page (#905), live orders (#909: availability, part / card bill, table requests, maps, assign by name, reject reason),
  quick bill (#910), suppliers (#912), customers + GST (#913: B2B / B2C, HSN, split sheet, statement share, timeline),
  bookings / monthly / job cards (#914), items (#915: stock, units, online price, offer, channel, rates on the item page,
  price changes customers see ask yes / no / stop; online price + rates gated on `price_override`), staff (#917: ticks,
  name edit, salary settings, OT, attendance marks), CRM (#918: `AskodoxEnquiriesStepsScreen(view:, stage:)`, every old
  `?tab=` mapped by `askodoxCrmView`), team (#919: `workforce_screens.dart` deleted). Guard `no_old_pages_test.dart`
  `_allowedHooks` is EMPTY: a new old-page hook fails CI. `release_icons.dart` keeps every release icon reachable. Shorebird:
  2012 patch 8, 2011 patch 9, 1990 patch 14 carry the whole of stage 2. Nothing phone verified.
- `main` PR #892 (2026-12-11, squash fb42fb3; Shorebird patches: 2012 patch 2 from `claude/patch-2012-p2`, 2011 patch 4
  from `claude/patch-2011-p3`, 1990 patch 9 from `claude/patch-1990-p4`; tester advice 25 on /me/bills, owner "అవును, పాత పేజీలు రెండు దశల్లో
  తీసేయండి"; design `docs/designs/old-pages-removal/` v2 after 3 fresh reviews): OLD `?full=1` PAGES GO, STAGE 1 -- 30
  routes whose 3-step page already does the job always open it (old classes + ⋮ "Old page" items deleted, whole files
  `branches_screen.dart` + `pos_selfshop_screens.dart`); added to 3-step pages: seller notice on payment methods, past
  order row -> track + "Again" on order code, the AI answer's facts on one agent. Registry keys / symbols / tests moved to
  their 3-step twins (no deprecations). Icons the release draws that no page draws now stay reachable through
  `lib/shared/widgets/release_icons.dart` (Shorebird; delete it after the next Play release). Guard
  `test/features/steps/no_old_pages_test.dart`: old-page hooks per file may only shrink, stage-1 routes never get
  `?full=1` back, removed classes stay removed. STAGE 2 = PR #897-#919 (entry above). Nothing phone verified.
- Branch `claude/camera-phone-keep` (2026-12-11, owner: pick the camera, record with screen dark / phone locked, hide the picture, flash at night; design `docs/designs/camera-phone-keep/` section 6 binding after 2 fresh reviews): Kotlin `AskodoxEyesKeepService` (camera-type FGS, wake lock renewed each minute, stops after 30 quiet min / cleared from recents), `AskodoxEyesDual` one-side native open (API 23+), torch inside the repeating request, light sensor; Dart `eyes_keep.dart` (`AskodoxEyesTorch` rules, `AskodoxEyesKeep`, `AskodoxEyesBatteryAsk`), side chips back / front / both, Show picture / Hide, light Auto / Off, owner line 'stopped' when the phone's own camera gives no pictures. Registry `camera_eyes_phone_keep`. NEEDS A NEW .aab (Kotlin + manifest; Play camera FGS declaration). Nothing phone verified.
- `main` PR #887 + #888 (2026-12-11, owner "అవును, మొత్తం 60 మార్చండి" after "40 పైన"; design `docs/designs/ai-decides-actions/` + 3 fresh reviews): SERVER PART -- `ai_choice.py` (routing fields make / asked_length / info_card / unsafe / chat_card, chips, `chosen_make`, `allowed_cards`, log `ASKODOX AI CHOSE:`), planner `redo` / `redo_question` / `steps`; every chat hook (poster, pdf / word, picture, real photo, slides, sheet, photo video, story, idea check) waits for the AI's make; info cards = `info_card`, refusals = words OR `unsafe`; advice = action `advise`; guide = planner `steps` (routing still read for its fields); named shop menu only on the AI's commerce choice, else facts + one menu chip; corrections need `corrected`; `trim_to_asked_length` deleted (`trim_to_length`); photo use guide on the photo AI's `image_request` STEPS; order rules `dry_run`; smart tools = chat_actions keys. (#888) APP PART (Dart only, Shorebird patches on 2012 from main, 2011 from `claude/patch-2011-p3`, 1990 from `claude/patch-1990-p4`): before the AI only the A-list (number bill, calc, seller business talk, the fare card's own question, a bare yes / no / stop to ASKODOX's own row `AskodoxChatConfirmRow`, shop cart, draft price, catalogue answer, clarification); capability `chat_cards` + `searched_for` actionable / options / open_order; after the AI: `chat_card` -> `_aiCardTurn`, `act_on_option` -> matched option + yes / no / stop row (unless `confirmed`), `answer_about_options` -> no search (+ `askodoxChatDirections`), `message_seller` -> chip `askodoxRelayToShop`; listing + chat menu 'అంతే' wait for the yes; AI silent -> `_wordTurnWhenAiSilent`. Guard `test/features/home/ai_decides_actions_guard_test.dart`. Nothing phone verified.
- Branch `claude/outbound-clicks` (2026-12-11, owner "అవును, build చేయి": Amazon refused affiliate access, so show partners real traffic; design `docs/designs/outbound-clicks/design_draft.md`, section 6 binding after 1 fresh review): OUTBOUND TAPS -- `app/services/outbound_clicks.py` + `routes/outbound_clicks.py`: POST `/api/out/click` (guest or signed in; site from the HOST only, app deep links by package / scheme, `PARTNER_HOSTS` decided on the server; visitor = HMAC of the install id with `OUTBOUND_VISITOR_SECRET` else the session secret; 10 s same-visitor-same-host de-dup in memory; staff / testers via `who_tests` stored `team=1`); GET `/admin/cc/outbound` (analytics:view; taps / users per site, category, source, search 3+ people, state, city 5+, day, new users, growth only over a 100-tap base) and `/admin/cc/outbound/report?site=&days=&format=pdf|html` (audited partner report, totals only, built-in PDF writer, says purchases + impressions are NOT measured). Console view `outbound` (nav under లెక్కలు). Purge job `outbound_purge`: raw 90 days -> `outbound_daily` (no visitor, no search) 400 days; RETENTION row `outbound_taps`; privacy line under 'Stores you choose to visit'. App: `lib/core/net/outbound_clicks.dart` (`askodoxOpenOutside` / `askodoxCountOutside` / `askodoxCountOutsideWith`, maps / tel / UPI / WhatsApp / own pages skipped) wired into result card, reply chips, chat links, answer card, shop links, trips, service, news, video, benefits, money study, intelligence, profile; `test/core/outbound_clicks_test.dart` freezes the files still calling launchUrl directly.
- 2026-12-11 RELEASES: Shorebird release 1.0.0+2011 (main 4b0f0e0, Play bundle `play-bundle-2011`, made by the speed-fixes session; use THIS .aab for Play, not 2010 which is a plain Live Build without Shorebird) + its patch 1 = main 95b1674 (#876). Phones still on 1.0.0+1990 got patch 6 from `claude/patch-1990-p4` (#863 + #876 cherry-picked). `main` PR #876 (owner 'ok' on tester notes 19-23, all marked done): page mics 3 min + clock (`askodoxPageMicMax`), voice talk pause 3 s (`askodoxTalkPauseEndsTurn`), page-box answers spoken in fast parts with the words (`askodoxAnswerSpeakerProvider`), try-on only for worn / home things (`askodoxTryOnMode`), outside result cards ask from ⓘ (`askodoxAskInDetails-<id>`), /skills = 'నా ఆటో పనులు' with 5 example chips, auto reels 'now' = made at once (`reel_machine.now_schedule`) + concept preview of the first 3 items. Then branch `claude/own-question-answer-*` (tester note 24, 'fix immediately'): `open_question.prompt_block` names the chat's own last question(s) in the routing + advice prompts (a short '40 పైన' after 'how old are you?' is the age), `deep_think.with_offer` adds no second question when the answer already asks one. Nothing phone verified.
- Play bundle 2010 (2026-12-11, owner said give the .aab): built from main efedf34e (run 48708866369, android-live-build #1010) = the 9 speed fixes #860-#870; public link releases/download/play-bundle-2010/askodox-play-2010.aab. Nothing phone verified yet.
- `claude/memory-speed-fixes`: ASKODOX_PROJECT_MEMORY.md records the 9 merged speed fixes (#860-#870) and the open owner decisions (Play .aab, nightly deploy window).
- `main` PR #859 + #862 (2026-12-11, owner "అవును, ఐదూ చేయండి" = Claude-test notes 14-18; patches 4 + 5 on release 1.0.0+1990 from `claude/patch-1990-p4`): (#859) Home tiles + how-to line off (`askodoxHomeTilesOn`, off in `askodoxApplyOwnerUi`), ☰ recent chats = 3 thin lines + "అన్నీ" (`askodoxMenuHistoryOpen`) opens day chips + Saved, My phone payments one thin row per app (`askodoxMineApp-<pkg>`, ⋮ `askodoxMineAppMenu-<pkg>`, ⓘ mail hint), profile editor boxes once / one open (`askodoxEditMini-<id>` heads, `askodoxEditGrid` = Column); REMINDER FIX: the brain named reminders only in its free `action` ("set_reminder") and no skill was drafted (owner 2026-12-10 market-holidays test) -> `in_app_assistant._reminder_by_action` maps reminder actions to `skill_make` / list actions to `my_skills` (needs capability `app_actions`). (#862) CHAT STATUS LINE (design `docs/designs/chat-status-line/`, EGM, section 10 binding): server `chat_stages.py` (STAGES web / think / draw / make_file / skill / idea / video; stream event `{type: stage}` right before the real work; `chat_stages.bind` / `say` in route hooks, `_REQUEST.stage` in the brain), app `AskodoxChatStatusLine` key `askodoxChatStatus` (understand until words arrive, server step, `search` with subject, `many`, picture, video_read, sending; "still working" after 8 s), companion figure off in the chat (`askodoxCompanionInChatOn`, words kept as `askodoxCompanionWords`). Registry `chat_status_line`. Feedback items 14-17 marked done (18 after patch 5). Nothing phone verified.
- Branch `claude/app-size-fetch` (2026-12-11, owner "మొత్తం 9 వరుసగా" = speed fix 7 of 9, owner rule "app size must not grow"; design `docs/designs/app-size/` + 1 fresh review): files bundled by pubspec 5.5 MB -> 1.3 MB. 8 Noto script families (Bengali, Gujarati, Kannada, Malayalam, Odia, Gurmukhi, Tamil, Arabic) and the Human HD page moved to `backend/app/assets/app_files/`, served by `GET /api/app-files/{name}` (fixed allow-list, html sandboxed). App: `lib/config/theme/askodox_font_loader.dart` (kept on disk, app/phone language fetched once 4 s after start, setLocale fetches the new one; until then the phone font draws them), `askodoxCompanionPage()` (memory + disk, daily re-check; failure -> light companion). Telugu, Devanagari, Ol Chiki, Meetei Mayek stay bundled. Mascots WebP. `test/config/app_size_guard_test.dart` budget 1500 KB. NEEDS A NEW .aab (old releases have no .webp mascots; never a Shorebird patch).
- Branch `claude/photo-read-fast` (2026-12-11, owner "మొత్తం 9 వరుసగా" = speed fix 9 of 9; design `docs/designs/photo-read-fast/` + 2 fresh reviews): chat photo read was 13-25 s because after a weak Claude read OpenAI took 6-20 s (often timing out) before Gemini (2-3 s). `UniversalImageService._race_lanes`: owner order kept (Claude, OpenAI, Gemini) but OpenAI gets a 4 s head start, then Gemini runs beside it and the first good read wins; raced OpenAI timeout 12 s; exact-text captions (ID/KYC/bill/document) keep the full old order and a Gemini DOCUMENT/SCREEN read waits for a running OpenAI. Tests `backend/tests/test_image_brain_order.py`.
- Branch `claude/mic-live-words` (2026-12-11, owner "మొత్తం 9 వరుసగా" = speed fix 4 of 9; design `docs/designs/mic-live-words/` FINAL after a fresh review): the chat mic shows words while the person speaks using the phone's own recogniser (`AskodoxWakeListener`, shared with "Hey Asko") and sends them on Stop (voice conversation: 0.9 s after a finished phrase); no upload, no 2.6 s server read. `phone_os.dart`: `liveStart(lang, talk:)` / `liveFinish` / `liveStop` (`askodoxLiveMicStop`), words routed to `askodoxLiveHeard` while live (never the ear; the ear's start/stop wait and it resumes after), `AskodoxLiveWords`, `askodoxCheckLiveMic` (asked once at Home start), `askodoxLiveMicBroken` (one failure = old recording for this app run; a Dart-only patch setting it true turns the feature off). Fallback to the old recording inside the same turn on errors -1/3/9/12/13 or 3 others before any word (`_micSwitching` pauses ticks). Kotlin: `live`/`silence` args, `wakeLevel` (<=10/s), `wakeError`, `wakeFinish`, generation-numbered rounds. NEEDS the .aab (Kotlin).
- Branch `claude/home-split` (2026-12-11, owner "మొత్తం 9 వరుసగా" = speed fix 8 of 9; design `docs/designs/home-redraw/` + fresh review): home chat no longer redraws the whole page many times a second: the growing answer (`_streamNote`, `_setStreaming`), the read-aloud reveal (`_revealNote`) and mic level bars (`_voiceTick`) are ValueNotifiers listened to only by their bubble / voice panel / talk overlay; full setState only when the bubble appears or goes. Dart only (Shorebird).
- Branch `claude/server-restart-wait` (2026-12-11, owner "మొత్తం 9 వరుసగా" = speed fix 2 of 9; design `docs/designs/server-restart-wait/` + 2 fresh reviews): Railway redeploys leave ~15-30 s where its EDGE answers 502 (volume = unavoidable downtime). `lib/core/net/server_restart.dart`: `askodoxEdgeDown` (502/503/504 with Railway's own body ONLY, never our `detail` errors / proxies), `AskodoxServerRestart` (ONE shared `/health` poll `untilBack`, strip notifier, 90 s backstop, `reset()` for tests), `AskodoxRestartStrip` in `MaterialApp.builder` (every screen, taps go through). `RestApiClient` waits + resends repeat-safe requests (GET / Idempotency-Key; budget 3 timeouts, 10-45 s; a timeout during a known restart waits too); plain POSTs never resent, get plain te/en words. Net watcher ignores failed `/health` while the strip is on. Chat `decide`/`decideStreaming` resend ONCE only when the edge refused within 3 s. POS `client_txn_id` as idempotency key DEFERRED (not every POS route replays). App only = Shorebird patch.
- Branch `claude/push-refresh` (2026-12-11, owner "మొత్తం 9 వరుసగా", speed fix 5 of 9; design `docs/designs/live-refresh/` + 2 fresh reviews): LIVE REFRESH for open shop pages -- backend `app/services/shop_changes.py` (one rising counter per process, thread-safe bump, async wait) + `ShopChangesMiddleware` (staff writes under /api/pos/businesses/{id}, signed payment webhooks; read-only POSTs skipped) + bumps in `PosFrontDesk._event/_push/set_pay_choice`, table request cancel, `PosPaymentAlerts._match_request`; `GET /api/pos/businesses/{id}/changes?since&boot&wait<=25` (team only, 404 otherwise). App `lib/core/net/shop_changes_watch.dart` (`AskodoxShopWatch`, off until main() sets `live`; 35 s direct ask, debounce, one reload at a time, lifecycle, foreground `/desk/{id}` push wakes it) wired into orders desk, orders steps, kitchen steps, KOT page (timer -> 15 s safety load when healthy) and desk kiosk (extra trigger). Tests: backend/tests/test_shop_changes.py (18), test/core/net/shop_changes_watch_test.dart (6). Dart-only app part -> Shorebird patch; backend deploy first.
- Branch `claude/search-early` (2026-12-11, owner "మొత్తం 9 వరుసగా" = speed fix 6 of 9; design `docs/designs/search-early/` + 2 fresh reviews): chat's live search starts BESIDE the planner when the user's words name the thing (model/product phrase: the planner can't change that query), via `_grounding_spec` (no network) + `_grounding_fetch` split of `_live_grounding` and `_EarlyLook` (thread, contextvars copied); `backend/app/services/search_cache.py` `SearchCache` wraps the live-research provider in app_factory: same public search kept 15 min (90 s for live-moving words: score/results/sensex/launch...), key = sha256(IST date + query) + limit, single-flight once, never keeps private-looking queries (long numbers, email, phone, PAN, vehicle no.), empty answers or Brave/Serper stale copies (`last_stale_at`). Tests `backend/tests/test_search_early.py`.
- Branch `claude/fast-app-open` (2026-12-10, owner "మొత్తం 9 వరుసగా" = speed fix 1 of 9; design `docs/designs/fast-app-open/` + 2 fresh reviews): app open was slow because the session revocation lookups (`deleted_before`, `logged_out`) opened a NEW SQLite connection (full schema parse, ~3 ms CPU) twice per signed request, once on the event loop in `AiUsageUserMiddleware`. Now `app/database/reader.py` `read_conn(path)` = one autocommit connection per worker thread per file (reconnects when the file is replaced, max 4 files a thread); both lookups use it and CREATE their table only when missing; `verify_token(..., check_revoked=False)` only for the usage middleware (routes still refuse revoked sessions). Local 16-GET burst 715 -> ~280 ms. The `/api/me/start` bundle idea was DROPPED after review (design section 3). Server only: no patch, no .aab.
- Branch `claude/voice-starts-sooner` (2026-12-11, owner "మొత్తం 9 వరుసగా", speed fix 3 of 9; design `docs/designs/voice-starts-sooner/` FINAL after 2 fresh reviews): reply voice starts sooner, Dart + backend only (Shorebird patch). `askodoxSpeechChunks`: first part ends at the last comma 24..`askodoxFirstSpeechAim` (50) once the first sentence runs past 50, else the FIRST comma after 50 before the 80/90 max; second part <= `askodoxSecondSpeechMax` (120); every cut stays fixed while text streams (prefix test). `askodoxLaterPartAudio`: a later part is asked at once with `engine=elevenlabs` (long server wait), re-asked at once in the first part's engine only if that differs, no audio rather than a second voice; `_liveFetch` lets only ONE later part run beside the still-coming first part; `_liveQueueParts` stops on `_liveStopped`; `_speakChunks` asks part 2 with part 1. `ReplySpeechService`: one shared `IOClient` (idle 8 s), connection error = one more ask on a fresh pool, timeout = fresh pool for the next part (`newClient` / `resetShared` for tests). Backend `ElevenLabsTTS._http()` one keep-alive httpx pool (20 s, pool wait 2 s), re-ask only on "without sending a response" in the time left, `close()` used by product_video. Tests: `test/services/voice_starts_sooner_test.dart`, `voice_endpointing_test.dart`, `backend/tests/test_voice_starts_sooner.py`.
- Branch `claude/camera-eyes-1` (2026-12-10, owner "Start work" on his camera-eyes doc; design `docs/designs/camera-eyes/` v2 after 2 fresh reviews `review.md`): CAMERA EYES phase 1 SERVER -- `camera_eyes.py` + `routes/camera_eyes.py`: `PLANS` for EVERY template (kit kind first), places / pieces (`dwell` = soon), GET `.../camera-eyes/plan` (night hours from `pos_closing_time` else 22:00-06:00, server_time); the shop's ONE camera phone registers (POST `.../device`, secret -> header `X-Eyes-Device`, a new one replaces the old); sealed AES-GCM boxes the server cannot read (`camera_eye_relay`, 7 days, cap 2100, read by each owner / manager phone's own cursor `?after=`, never deleted on read, `gap` when boxes were dropped; `news` = one tray line an hour); night `alert` -> push `send_data` `type=alarm` (kind `alarms`, the notices switch cannot mute it; `exclude_tokens` skips the camera phone; listeners = owner by default, managers POST `.../listen`; max 6 a night; `.../quiet` = no more tonight); `alive` + periodic `camera_eyes_watch` (armed phone quiet 15 min -> one alarm a night; purge); `guess` (reports, ASKODOX pays, 24 a shop / 48 an account a day) and `ask` (device only, AI Credits image, released when unread) -- pictures never kept. Retention row `camera_eyes`. Registry `camera_eyes_phase1`. App part (counting, scale, night guard, owner lines, Kotlin alarm channel) = next branch. Nothing phone verified.
- Branch `claude/camera-eyes-2` (2026-12-11, same owner ask): CAMERA EYES phase 1 APP -- `lib/features/camera_eyes/`: `/pos/<id>/camera-eyes` (staff only while early access; `/my-shop/camera-eyes`; entry cards on Shop cameras + Yield). Side auto-chosen: the phone with the eyes key is the owner's, a registered phone is the camera phone. Camera phone setup = finds the DVR on Wi-Fi (`askodoxEyesScan`, Hikvision ISAPI / CP Plus + Dahua CGI, digest sign-in, one try per wrong password), AI place/line guess per camera on a FACE-PIXELATED small picture (`askodoxEyesBlurForGuess`, ML Kit face), scale decimals by on-phone OCR (ML Kit text, Play-services model), birds/trip chips, night yes/no, pairing QR. `AskodoxEyesRunner`: 600 ms loop, live cameras by RAM (`askodoxEyesLiveCamsFor` 1/2/4), trips = blobs vs a slow per-camera BACKGROUND (`askodoxEyesBackground`, never frame differencing) crossing the drawn line, scale read only near an unload, 6 unreadable -> one AI Credits crop, arrivals (15 min gap) + counts boxes sealed, night guard (first night = practice boxes only). Owner side: arrival cards (yes -> yield lot `eyes_<at>` / no -> real count chips -> learning factor / stop), door vs bills, night alerts. Kotlin: push `type=alarm` -> own alarm channel + spoken line; `screenDim` method. Prefs `askodox.eyes.*` cleared on sign-out. Nothing phone verified.
- Branch `claude/camera-eyes-3` (2026-12-11, owner: "phone alone must do it, CCTV is the extra"): CAMERA EYES PHONE CAMERA -- `eyes_source.dart`: camera 0 = the phone's own back camera (`AskodoxEyesPhoneCamera`, YUV stream, keeps only the latest Y plane in memory, low preset on 2 GB phones, grey grid without JPEG via runner `io.look`), DVR channels 1..16; `AskodoxEyesSources` routes every look. Setup: no DVR found -> straight to the phone stand guide (live preview, spoken + shown hint dark / bright / shaking / ok, tips chips), "+ this phone's camera too" chip when a DVR is found. Run needs the screen on (dimmed) and the charger (note when not charging); phone-only night step says leave a small light on. Nothing recorded or saved. Nothing phone verified.
- Branch `claude/camera-eyes-4` (2026-12-11, owner: "no budget for cameras, attach the old phones"): CAMERA EYES MANY PHONES -- `eyes_helper.dart`: an old phone runs a small server on port 47800 (`AskodoxEyesHelperServer`: hello / pair / look / picture / status; pairs only after a yes on the old phone, then a token both phones keep); the main phone finds old phones on every private /24 it is on (Wi-Fi + its own hotspot; Bluetooth not used for pictures), pairs with a yes there too, and they become cameras 21 and up (see camera-eyes-5; `AskodoxEyesHelperLink` in `AskodoxEyesPhone.helpers`, re-found by id when the router changes the address). Phone cameras (0 + old phones) are looked at on EVERY runner tick; DVR channels stay capped by memory. `eyes_recorder.dart`: the main phone records the phone cameras in Android's no-backup folder (1 picture/s while moving, 1/min still; `recordDays` default 2, chips 0/1/2/3/7; cap = half the free space, 300 MB..8 GB; oldest hour removed first); `eyes_recordings.dart` plays it back. A phone camera off the Wi-Fi 2 minutes -> one sealed `offline` line for the owner. Also fixed: camera 0 was dropped on reload (`AskodoxEyesCam.fromJson` refused no 0). Nothing phone verified.
- Branch `claude/camera-eyes-5` (2026-12-11, owner: "remove the 8 limit, then build"): NO LIMIT ON OLD PHONES -- old phones are cameras 21 and up (`askodoxEyesCamMax` = 275, a /24 Wi-Fi's worth); the runner looks at this phone's camera every tick and `askodoxEyesHelperBatch` old phones (2 on a 2 GB phone, 4 otherwise) per tick, the rest take turns; the recorder fetches 4 pictures at a time and marks `squeezedAt` when space runs out before the chosen days; `AskodoxEyesSources.wifiBusy` = a third of old-phone looks slow / lost in a minute; `askodoxEyesLoadLines` puts space / Wi-Fi / taking-turns lines on the main phone's run card. Nothing phone verified.
- `main` PR #877 / #878 / #879 / #882 / #880 (2026-12-11, owner: "whatever any camera reads, DVR or phone, fills the app's entries and reports for every business; the owner only says yes / no / stop"; design `docs/designs/camera-eyes-2/` + 2 fresh reviews): CAMERA EYES PHASE 2. (#877 server) `PLANS` places for every template (selling scale on for meat / vegetables, offered for kg items; staff / drawer spots only on the owner's yes; tables, chairs, bays, hall, waiting; `no_guess` 403 for classes / clinics), GET `.../camera-eyes/weighed?day=`, POST `.../camera-eyes/sales-bills` (owner / manager yes, cash or UPI per row, item price + tax, weighing time, `camera_estimate`, idempotent `eyes-<key>`, 409 day_closed), camera table sittings (`cam:<sit>` turns), POST `.../attendance/remind` (after start + grace, never marks attendance), box hints (`day_report`, `counter_wait`), business day after midnight. (#878 camera phone) `eyes_spots.dart` spots per camera (scale digits, tables, chairs, drawer, counter), sales / open / day / wait boxes. (#879 owner phone) `eyes_fill.dart`: weighed-but-no-bill card (learn 7 days -> offer rows -> cash / UPI bill / not a sale), shop-not-opened card + check-in reminder, day report card spoken on tap, waits line. (#882) plan kg items carry `price_paise` (≈₹ on rows). (#880) `eyes_onvif.dart`: ONVIF IP cameras / NVRs (WS-Discovery from the own Wi-Fi address + direct ask on 80/8000/8080/8899/2020, device clock then UsernameToken digest, STOP at the first refusal, sub / main per camera input), cameras 1000 + 100 x device + channel (`askodoxEyesIsOnvif`, max 8 devices), prefs `askodox.eyes.onvif.v1` (this phone only), no DVR -> quick ONVIF look before the phone camera, installer message to copy. NOT DONE: camera budget priority, too-many-cameras line, cash-drawer picture count, sales line inside day close, purchases for non-meat shops, ONVIF events / PTZ. Dart-only app parts = Shorebird patch. Nothing phone verified.
- Branch `claude/camera-eyes3-priority` (2026-12-13, owner: "కెమెరా సంబంధించి ఇంకా 2-3 ఫేసులు ఉన్నాయి అన్నారే, చూడండి" + "ముందు వర్క్స్ ఏమున్నాయో ఫినిష్ చేయండి"; design `docs/designs/camera-eyes-3/` + 2 fresh reviews `review_a.md` / `review_b.md`, binding part V2): CAMERA EYES PHASE 3 A -- `eyes_budget.dart`: EVERY day DVR / IP camera joins the runner's pool (before: only the first `liveCams`, the rest never looked at); `AskodoxEyesBudget` = stride pick ONE per tick by `askodoxEyesCamWeight` (scale 8, unload / cut 6, table 4, queue / chair / bay 3, door / counter / floor / kitchen 2 (+1 with a line), else 1; scale spot 6, sales spot 8), boosted 4x for 10 s after the camera saw movement (`_CamState.lastMove`) / ONVIF `io.motionAt` / mid-weighing, starved > 30 s goes first; a line's tracker resets when its gap > 3 s. Run card: `slowCams` (paced cams = line / scale / sales / table spot looked at less often than every 3 s for 2 minutes) -> `askodoxEyesTooManyLine` + yes / no / stop (`AskodoxEyesTooManyAsk`, prefs `askodox.eyes.tooManyAsk.v1`; yes switches off up to 3 lowest-weight non-paced cams (`askodoxEyesOffProposal`) and restarts; no = quiet that IST day; stop = never); nothing sensible to switch off -> line suggests another old phone; before that, `askodoxEyesPoolGap` line when pool x 0.6 s > 3 s. `liveCams` now only sizes the old-phone batch / low-memory preset. Registry `camera_eyes_phase3_priority`. Dart only (Shorebird patch ok). Nothing phone verified.
- Branch `claude/camera-eyes3-onvif` (2026-12-13, same owner asks; design `docs/designs/camera-eyes-3/` part E + V2): CAMERA EYES PHASE 3 E -- `eyes_onvif.dart`: GetCapabilities(All) keeps the Events / PTZ XAddrs and per channel (main profile, source, source configuration) tokens (`AskodoxOnvifSource.events` / `ptz` / `chans`; an older save is read again once at run start with its saved sign-in); `AskodoxOnvifEvents` = CreatePullPointSubscription PT10M with WS-Addressing, PullMessages PT5S / 20, Renew every 5 min, pause 30 s doubling to 5 min, Unsubscribe on stop; `askodoxOnvifMotion` (CellMotionDetector IsMotion / VideoSource MotionAlarm State / FieldDetector IsInside / LineDetector Crossed) -> channels -> `sources.motionAt`; events / PTZ clients use `reclockOnce` (refusal -> re-read clock, ONE more try, then off for the run; setup keeps the first-refusal rule). Runner: `io.motionAt` wired; at night an ONVIF cam whose event is newer than its last look is looked at at once; `AskodoxOnvifPtz` (GetNodes / GetPresets / SetPreset "ASKODOX" reused / GotoPreset): cams step chip `askodoxEyesPtzKeep-<no>` saves `AskodoxEyesCam.ptz`; runner `_turnedBack` (`askodoxEyesTurned`: >= 60% cells differ after the median cell ratio, daylight, 10 s, not busy; old view frozen meanwhile) -> `io.ptzHome`, settle 6 s, relearn; max 6 / hour; 2 returns -> run card `askodoxEyesPtzAsk-<no>` yes (stop this run) / no / stop (forget the place). Registry `camera_eyes_phase3_onvif`. Dart only (Shorebird patch ok). Nothing phone verified.
- Branch `claude/camera-eyes3-people` (2026-12-13, same owner asks; design part G + V2; stacked on E): CAMERA EYES PHASE 3 G -- `eyes_people.dart` + runner io `people(cam, box)`: while a dwell spot in `askodoxEyesPeoplePlaces` (queue / floor / chair / table / counter / bay) is taken and moved in the last 20 s, one AI count per spot per 10 s, phone-wide `peopleGap` 2 s (5 s when `liveCams <= 1`); camera phone `_people` = sub picture, crop spot + 20% (`askodoxEyesPeopleCrop`), `AskodoxAiVision.detect` minScore 0.5, persons whose middle is in the spot (`askodoxEyesPeopleIn`); skipped unless the detect file is loaded and the phone is cool with a good battery (`askodoxEyesPeopleOk`, health read once a minute); `AskodoxEyesSpotWatch.seen` -> visit peak = max(blob, AI). Run card `askodoxEyesPeopleAsk` once on apps whose vision runtime answers ok and the file is missing (prefs `askodox.eyes.peopleAsk.v1`; yes downloads, no = this time, stop = never). Server piece `people` left "soon" until the release with native vision. Dart only, but useful only on apps with camera AI native (next release). Nothing phone verified.
- Branch `claude/camera-eyes3-session` (2026-12-13, same owner asks; design part F + V2; stacked on G): CAMERA EYES PHASE 3 F -- the camera phone page's whole state moved into `_EyesHold` (eyes_camera_phone.dart), held by the app-level `AskodoxEyesSession` (eyes_session.dart) while watching: leaving the page keeps the runner / sources / lenses / recorder / keep service / 5 s timer running (no stop in dispose), the page shown again picks up the same hold (`holdFor`), the window dim only while shown (`screenDim` && `shown`), keep-on while hidden only without the keep service. `setState` override runs changes of a left page and bumps `session.changes`; `_te` / `_repo` live in the hold (no context / ref after dispose). Stop = Stop button, `AuthController.logout` (`session.stop()`), keep service ending. `askodoxCameraClaim(context)` / `askodoxCameraDone()` in live face, cash live, live scan, creator camera, work doc photo: own camera in use -> ask `askodoxCameraClaim` yes (pause own lenses, IP / old phones / recorder go on; resume on done) / no (screen closes). Home `AskodoxEyesHomeLine` (`askodoxEyesHomeLine`) 10 s after the page was left; another business's page shows `askodoxEyesOtherRun`. Camera AI background NOT built (owner question). Registry `camera_eyes_phase3_session`. Dart only. Nothing phone verified.
- Branch `claude/camera-eyes3-rtsp` (2026-12-13, same owner asks; design part H + V2 H; stacked on F): CAMERA EYES PHASE 3 H -- RTSP stream cameras read on the phone. NATIVE: `AskodoxEyesRtsp.kt` (channel `com.askodox.app/rtsp`, background queue; hand-written RTSP over TCP interleaved, Basic/Digest one retry, H.264/H.265 depacketizer, MediaCodec decode, grey Y plane / NV21 jpeg; keeps max+1 readers, LRU), registered in MainActivity -> needs a new .aab, NOT in Shorebird patches (older apps: MissingPluginException -> 'ఈ camera కి కొత్త ASKODOX version కావాలి'). Dart: `eyes_rtsp.dart` (`askodoxRtspCam` 1800+64*source+ch, 8 sources; brand URL templates XMEye/Hikvision/Dahua/CP Plus/Uniview/Tapo/VIGI/Imou/EZVIZ/typed; `AskodoxRtspSource` with ONVIF `uris`; `AskodoxEyesRtspHub` keeps the 1-2 heaviest cameras open, others one at a time with an 8 s frame cache; Wi-Fi scan 554 / 34567; trouble words te/hi/en), `askodoxOnvifStream` + `AskodoxOnvifClient.streams` (GetStreamUri when a channel has no snapshot), page `_Step.rtsp` (`askodoxEyesRtsp*` keys). Private hosts only, URLs never logged. Registry `camera_eyes_phase3_rtsp`. Kotlin compiled only in CI. Nothing phone verified.
- Branch `claude/camera-eyes3-dayclose` (2026-12-13, same owner ask; design `docs/designs/camera-eyes-3/` B + V2): CAMERA LINES IN DAY CLOSE -- `eyes_sync.dart`: `AskodoxEyesBookStore` = ONE in-memory owner book per business (load / save / single-flight `sync`; the camera eyes page uses it too; tests call `forget` in setUp). `AskodoxEyesDayCloseLines` at the top of day close step 1 (`day_steps_screen.dart`), only with the eyes key in prefs: today's F1 card (`askodoxEyesTodayFor` business day, even before the day report) -> learn = Yes / No codes 'ok' / 'notok' right there; offer = Show -> `/pos/:id/camera-eyes?card=sales` (screen `card` param: owner side even on the camera phone, today's card added, rows shown) and back reloads the day; closed / report card / answered / salesOff = nothing. Drawer line `askodoxEyesDrawerOn` (day report `drawer` or live counts place `drawer`, the higher) + server `cash_bills` (`pos_store._day`: distinct issued invoices with a cash payment). Every line has Say it (`askodoxGuideSpeakerProvider`), te / hi / en, 6 s timeouts, never fills the counted cash. Camera note-picture counting NOT built (owner removed cash counting 2026-12-07). Registry `camera_eyes_phase3_dayclose`. Dart + server (Railway); Shorebird patch ok. Nothing phone verified.
- Branch `claude/camera-eyes3-purchases` (2026-12-13, same owner ask; design `docs/designs/camera-eyes-3/` D + V2): PURCHASES FOR EVERY SHOP -- runner `meat` flag (camera phone: plan `kind == 'meat_fish'`); unload-line `in` crossings open / extend an arrival with no scale (`_crossed`, `AskodoxEyesArrival.crossed` / `tripsSeen` / `worthAsking`: < 2 crossings and no weighing = dropped; kg 0 allowed; box adds `crossed`). `askodoxEyesIsArrival(meat:, recentCrossings:)`: non-meat = >= 5 kg AND >= 3 crossings in 2 min (meat keeps phase 1). Book arrival keeps `last`, `purchase` ('' / opened / done / no), `purchaseOn`, `purchaseTries`; `book.purchaseWaiting(day)` = today + yesterday, opened re-asked once the next day; `purchaseOff` (stop; yield `arrivalsOff` separate). Owner screen: yield-lot cards only for meat (`_meatShop`: unknown plan = meat) and kg > 0; purchase card `askodoxEyesPurchase-<id>` (`askodoxEyesPurchaseAsk` / meat `askodoxEyesMeatPurchaseLine`) -> `/pos/:id/purchase/new?eyes=<id>` (`AskodoxPurchaseStepsScreen.eyes`: note `askodoxEyesPurchaseNote` first line, bill photo opened once, save or photo-save marks done via `AskodoxEyesBookStore`). Arrival times via `askodoxEyesArrivalClock` (India wall time as written; the old title added 5:30 twice). Registry `camera_eyes_phase3_purchases`. Dart only; Shorebird patch ok. Nothing phone verified.
- Branch `claude/camera-eyes-dual` (2026-12-11, owner: "record from the front and back camera when needed" -> "అవును, add చేయి"; design `docs/designs/camera-eyes-dual/` + 2 fresh reviews): CAMERA EYES FRONT + BACK -- camera 20 = this phone's FRONT camera (`askodoxEyesFrontCam`, `askodoxEyesIsOwnPhone` = 0 or 20, never a DVR channel). Setup: after the back camera is placed, a front card (live preview, mode said + spoken, privacy chips) when the phone has a front lens; `askodoxEyesFrontMore` chip on the ready card for old setups. Run: `AskodoxEyesDualPhone` (`eyes_dual.dart`) picks the mode, never the owner: TOGETHER only when the phone lists the exact back + front pair (`AskodoxEyesDual.kt`, Camera2 concurrent sessions, Android 11+, YUV <= 720p at the setup aspect, frames pulled on demand, old frames dropped) and both give a picture in 5 s, else TURNS via the camera plugin (30 s slots, held up to 60 s while `runner.busy`), warm / low battery -> turns, hot -> back only, up again after 10 cool minutes; together that failed is skipped 7 days (prefs `askodox.eyes.dual.v1`, cleared on sign-out). A reopened side bumps its `generation`: runner resets tracker + night guard, sources drop the last grid. NATIVE change -> Shorebird release 1.0.0+2012 (play-bundle-2012). Not done: old phones' front cameras, a split video, landscape OCR of the front picture. Nothing phone verified.
- Branch `claude/interview-unlocks` (2026-12-09, owner "Yes": open only the pages each person's interview asks for; design `docs/designs/interview-unlocks/` + one fresh review): `early_access_unlocks.py` (table `early_access_unlocks`, `READY` = page templates that really work, payment voice pages left out, max 8; `record` at the end of `signup_interview.confirm`, a `no` stays `no`, older done interviews backfilled once skipping shops no longer theirs) + `routes/early_access_unlocks.py` (`GET /api/me/early-access` {staff, pages}, `POST /api/me/early-access/{id}` yes|no; NOT `routes/early_access.py`, that is the older programme). App: `askodoxPageTemplate` (== server `template_of`), `askodoxEarlyAccessUnlocked` (a template opens itself + pages under it; yield companions /trend /weekly), sign-out resets both globals (`askodoxResetEarlyAccess`, keys account-scoped); `AskodoxReadyForYouCard` first above the chat (yes = open, later = back to 🚧, stop = today); interview Open / Show = yes; 🚧 page `askodoxSoonOpenAgain`. Registry `early_access_interview_unlocks`. Nothing phone verified.
- Branch `claude/table-turns` (2026-12-09, owner "123 do" after an AI restaurant camera reel; design `docs/designs/table-turns/`): TABLE TURNS -- `pos_table_watch.py` adds `pos_table_turns` (a billed table order = turn `order:<id>`, "they left" = `sit:<id>` not dirty; written by `sync` in the periodic job / `clean` / report, never by GET `watch`) -> state `dirty` (no open order, not cleaned, < `CLEAN_HOURS` 6, no later order), POST `.../desk/table-watch/{table}/clean`; push `due_clean_alerts` (10 min, 3 when someone waits; waiters / manager, owner only without them; own daily cap; India day). WAITING LIST `pos_table_waitlist` (name / phone blanked 24 h, rows 8 days): POST `.../desk/table-wait` {name, people, phone}, `/{id}/call` {table_id} (WhatsApp DRAFT `whatsapp_to` / `whatsapp_text`, ASKODOX sends nothing), `/seat`, `/left`; `watch` gives `waitlist` (last 4 only) + `next` (`_pair`: oldest party -> smallest free clean table that fits; held 15 min after a call, reserved-in-30-min tables skipped). REPORT GET `.../desk/table-report?days=1|7` (reports perm). App: dirty tile + clean, one yes / no / stop card `askodoxTableNext`, waiting chips + add sheet, `/pos/:id/tables/report` (`AskodoxTableReportScreen`). Registry `table_turns_clean_wait_report`. Camera table watch NOT built (owner: later). Nothing phone verified.
- Branch `claude/eye-fix-early-access` PR #835 (2026-12-09, owner phone on the hire page + "no time for every page, payment voice first"): EARLY ACCESS -- ONE list `askodoxEarlyAccessOpen` (`lib/core/flags/early_access.dart`) + switch `askodoxEarlyAccessOn`; router sends every other page to `/soon?to=` (`AskodoxSoonScreen`: what it will do, spoken interview via POST `/api/me/page-wish/turn` = `page_wish.py`, talk + photos saved as page feedback kind `page_wish`), side tiles show 🚧 `askodoxMoneyTileSoon-<page>`; staff numbers (owner, `/api/me/tester` staff) see every page. A page becomes ready = add its prefix to the list. Sign-up interview GREETING = who ASKODOX is + payment voice today + 🚧 pages + chat free now / recharge for deep answers after full release; prompt goes deep (day, unit economics, leaks, frauds, wishes, photos). Also: form-fill `kind` any word (raw 422 was spoken), technical text never in the eye line, place / time boxes show map / day buttons at once, hire Where box map pin, Home reply voice stops off Home / app paused / guide line (logs: 4 speaks a second for a minute), payment setup: Gmail added with the one ON, no per-app "done" (folded `askodoxMineSetupAppHelp`). Nothing phone verified.
- `main` PR #823 / #826 / #828 / #829 / #830 (2026-12-09, owner task "logo everywhere + page feedback + tester groups + recruitment kit"; Play bundle `askodox-play-1971.aab` = Live Build run 971 on 1fc146b, also holds #832 bill amount never a coupon / late fee (`PaymentAlertParser.billAmount`)): (#823/#826) ASKODOX LOGO ON EVERY TOP BAR -- every `AppBar(` is `AskodoxAppBar` (`shared/widgets/askodox_app_bar.dart`, switch `askodoxBrandInTopBarsOn`; hidden on private + camera routes `askodoxNoBrandRoutes`; guard `brand_lockup_guard_test.dart` fails a bare AppBar). (#828) design `docs/designs/page-feedback/` (EGM, section 10 binding). (#829) PAGE FEEDBACK -- `page_feedback.py` + `/api/me/page-feedback*`, staff `/admin/cc/page-feedback*` (console `pagefeedback`, last 4 only), tester group `test_testers.tester_group` (staff PUT / CSV import of the sign-up form), done = one push "మీరు చెప్పింది మార్చాం", media 90 days; app card on the eye line after the step kit ✓ or 90 s (`askodoxPageFeedbackOn`, `AskodoxPageAdviceSheet`). (#830) TESTER WORK INTERVIEW -- `guide_session.TESTER_PLAN` per group (floor, model follows up; money only ranges), `/guide-session?tester=1` (button `askodoxTesterInterview` on `/test-guide`), Founding Member badge after 3+ topics (never tied to ratings). Nothing phone verified.
- Branch `claude/payment-mail` PR #818 + `claude/phone-os` (2026-12-08, owner on canvas 3cVBwKWhUrLaYWBjZxtjAx + "Hey Asko ani pettadham"): ASKODOX PAYMENT MAIL -- `paymail.py` + `paymail_banks.py` (60+ banks + every `*.bank.in`; never UPI apps / `*.fin.in`) + `routes/paymail.py`: random `pay-<10>@fwd.askodox.com` (`ASKODOX_PAYMAIL_DOMAIN`), inbound Mailgun route forward -> POST `/api/inbound/paymail/mime` (HMAC `MAILGUN_WEBHOOK_SIGNING_KEY`, 15 min, token once, 2 MB) or `/raw` (`ASKODOX_PAYMAIL_SECRET`); money ONLY with aligned DKIM verified by dkimpy or Google ARC `dmarc=pass`; proof of forgery = `fake` (quiet notice + block yes / no / stop), no proof = `unchecked` (never blockable); > 48 h / same mail twice / other forwarding mailbox = dropped; Gmail forwarding confirmation waits for the person's yes (`/api/me/paymail/forwarding`), then ASKODOX clicks Confirm (code shown only on failure); raw mail never stored, accounts XX + last 4, balance stripped, FCM = event id only, phone `takeMail` -> `handle(MAIL_PKG)` (kind `paymail`, skill rule 20); periodic `paymail_purge`. App `/me/payments/mail` (`lib/features/paymail/`, screens 5-8, card `askodoxMineMailAskodox` replaces "Gmail జోడించు"), chat action `payment_mail`. PHONE-AS-OS: `AskodoxPhoneOs.kt` (`AskodoxAssistActivity` ACTION_ASSIST / VOICE_COMMAND trampoline -> chat listening; activity-alias `.AskodoxHome` HOME disabled until the person's switch), `lib/features/phone_os/` (`/phone-os` setup 5 rows spoken + maker gesture words, `/launcher` home screen, `askodoxStripWakeWords` "Hey Asko" in Home voice), chat action `phone_os_setup`; manifest REMOVES READ/RECEIVE/SEND_SMS, MMS, WAP, CALL_LOG, background location (guard `test_android_manifest_play_policy.py`). Mailgun account + DNS (`fwd` MX mxa/mxb.mailgun.org) are the owner's steps. Nothing phone verified.
- Branch `claude/bubble-hey-asko` (2026-12-08, owner "Ok" on the bubble + Hey Asko designs; #820 bank mails = one yes to read Gmail notifications, forwarding = optional phone-off backup; Play bundle `askodox-play-1958.aab` = Live Build run 958 on 23c9733): BUBBLE WRITES FOR OTHER APPS -- the floating bubble (`AskodoxFloatingCompanionService`) is back in Play builds (`tool/play_manifest_strip.py` keeps SYSTEM_ALERT_WINDOW + special-use FGS; Play Console asks the special-use declaration once); setup row `bubble` on `/phone-os`; a tap = MainActivity extra `askodox_launch=write` -> `/write-for-app` (`write_for_app.dart`) already listening (`AskodoxQuestionMic(autoStart:)`), words -> POST `/api/in-app/write-for-app` (`write_for_app.py`: one model line kept only in the person's script, else `plain` = spoken words minus the command words; nothing stored) -> అవును = copy + `backToPrevious` (moveTaskToBack), WhatsApp / SMS = native `shareText` `packages` / `sms`; never sends. HEY ASKO IN CHAT -- `AskodoxWakeListener.kt` (Android SpeechRecognizer rounds, partial results to Dart event `wake`) only while `askodoxEarShouldListen` (switch + Home chat idle + app in front + page in front); `askodoxIsWakeWord`; ear chip `askodoxHeyAskoEar` on the composer (switch `askodoxHeyAskoInChat` in ui_switches, on in `askodoxApplyOwnerUi`; prefs `askodox.heyasko.on.v1`). Registry `bubble_write_and_hey_asko_in_chat`. Mailgun `fwd.askodox.com` verified + route + `MAILGUN_WEBHOOK_SIGNING_KEY` set (owner, 2026-12-08). Nothing phone verified (watch for recogniser beeps on some phones).
- Branch `claude/chicken-yield-guide` (2026-12-09, owner phone video on 1960 + his own chicken shop numbers; PR #825 before it = no 'తలనొప్పి' word, Sarvam reply voice OFF (`ASKODOX_SARVAM_VOICE=yes` brings it back; long ElevenLabs lines wait 20 s), '/' said as 'or' (`speech_words.for_voice`), page prefill only on own business / profile pages (`askodoxPrefillPage`) + search boxes (kind `search`) never filled): CHICKEN YIELD GUIDE -- `lib/features/yield/yield_guide.dart`: `askodoxYieldTips` (DATA; chicken = with skin 75%, without 65%, 100 g a bird; no tip for items without the owner's numbers), book `guides` / `guideOff` (`AskodoxYieldGuide`, set only on yes), card `AskodoxYieldGuideCard` on top of `/pos/:id/yield`: tip yes / no / stop, say the lot (`askodoxParseLotWords`) -> both forms' kg range + cost a kg (+ rate with his least profit) -> save lot + skinless form, evening check `askodoxGuideCheck` (sold + left - opening vs range -> `askodoxYieldLeak`), own yield after 5 weighed lots `askodoxLearnedYield` (>= 2% off -> yes / no / stop). Registry `chicken_yield_guide`. Nothing phone verified.
- Branch `claude/box-kinds-chat` (2026-12-08, owner hire-page screenshot + "page line goes, then the chat room with an example"; design `docs/designs/box-kinds-chat/`): BOX KINDS + PAGE PREFILL + PAGE CHAT ROOM -- `lib/features/guide/box_kinds.dart` (`askodoxBoxKind` place / time / phone / money / count / search / text by label words te / hi / en + keyboard; `askodoxTimeChoices` with the real date in words, `askodoxTimeWords`); eye line buttons `AskodoxEyeButton` (place: `askodoxEyePlaceHere` GPS once -> `AskodoxMapPinPicker`, `askodoxEyePlaceMap`, saved places as chips; time: `askodoxEyeOtherDay` pickers); hints cached per page + label + language. Page open: `form_fill` `want: records` (own records, no model, `_PAGE_OPEN_TOPICS` only, `_NOT_MINE` boxes never) -> yes / no / stop line (`askodoxPrefillYes|No|Stop`). Ask sheet = page chat room (`askodoxPageTalkProvider` per path, `askodoxAskClear`, `askodoxAskClose`, bubbles); first visit: page line -> `_welcome` opens the room once with an example + invitation. Registry `eye_box_kinds_page_chat_room`. Nothing phone verified.
- Branch `claude/eye-fills-boxes` (2026-12-08, owner phone: "ఆ బాక్స్ ఫిల్ చేయండి" got "say it in the chat", menu names without rates got "no items found", "how many times did I tell you: every box, what to write, how much, suggestions by voice and as boxes, refill"): EYE FILLS EVERY BOX -- `form_fill.fill(want='fill', known=)` (intent values / fill_for_me / question; empty boxes only from the person's OWN records `known_facts` (profile, shops, memory facts) by label topic `topic_of`, `guesses` <= 3 (never person name / phone / ids / address / amounts; shop names get ideas), `hints` = one line what + how much + example); POST `/api/pos/form-fill` takes `value` per box + `want`. App: empty box in focus 1.5 s -> eye line = hint + chips (`askodoxBoxHelp`, tap = fills) + "నేనే నింపుతా" (`askodoxEyeLineFill`) -> Ask sheet `fillForMe`; sheet button `askodoxAskFillForMe`, choices `askodoxAskGuess-<key>-<value>`, unfillable boxes named (`askodoxAskUnknownLine`), never the guide's "ask in the chat". `guide/ask` (normal mode) gets `askodox_self.prompt_block` + general knowledge, never "I don't know". MENU: names without rates / commas -> `pos_menu_voice.parse_menu_words` (AI split, every word the owner's own), rates 0 = 'రేటు?', `suggested_price_paise` = median of the same item in >= 2 other shops (`_suggest_rates`), button `askodoxDeskMenuStepsUseGuesses`. Registry `eye_fills_every_box`. Nothing phone verified.
- Branch `claude/reel-machine` (2026-12-07, owner "Yes 11.15 ki" after the Claude AI Edit Machine reel; FIRST feature built with the EGM design review, `docs/designs/reel-machine/`): REEL MACHINE / ఆటో రీల్స్ -- `reel_machine.py` (`KINDS` = data: new_items / offers / best_sellers / all_items (shop, owner only) + my_photos (Me, photos in `reel_plan_photos`); `plan_from_words` = ONE `write_text` card (word guess without a model), schedule daily / weekly / once India time (`next_time`); tables `reel_plans` / `reel_drafts`; `claim_due` under BEGIN IMMEDIATE (next_at moves at claim, 1 per plan per day, max 10 a person a day, > 2 h late = skipped, 2 unanswered in a row = paused + one push), `prepare` (items from the shop's records only: price + GST when excluded, ask_price max once, sold-out-today / buy_only / online-only out, every kind rotates `shown_ids`), `scenes_for` (code-built lines; model words only ONE hook, `clean_hook` drops digits / links / pressure; first item + price first, end = reply to the status / ask on ASKODOX; mark '<shop> · shop photos · AI voice'; prices dated in the caption)) + `routes/reel_machine.py` (`/api/me/reels/auto*`; render in a thread via `photo_video` (job `mark` override, photos fitted whole on a blurred 9:16), ONE ffmpeg at a time, one AI Credits `image` use released when nothing came out; yes = share text (+ shop link) + ASKODOX Videos PENDING_REVIEW for shop reels (same upload switch / blocked check, no watermark)) + periodic job `reel_machine` (60 s; stale 20 min -> failed + credit back; pushes at the time with the way out). Chat action `reel_machine` (PHASE1_KEYS; `_with_photo_video` steps aside). App `lib/features/reel_machine/` (`/reels/auto?say=&draft=&shop=`; first plan filled by itself, yes makes the first reel at once; eye bar words: yes / no / stop answer the card / reel; yes = caption copied + own share sheet), Me page `b.reels`, Seller `s.reels` -> hub `orders.reels`. Retention row `reel_machine`, registry `reel_machine_auto_reels`. Round 2 (`claude/reel-machine-2`, owner "do the remaining works"): price re-check at the yes (`reel_drafts.prices`, 409 `price_changed` -> one button 'make again with today's prices'), change the reel by words (POST `/drafts/{id}/change` {words}; `reel_drafts.wish`, `named_to_remove`, max 3 a plan a day; eye bar words go to a waiting reel), paused / closed shop = no reel / credit / push (`shop_closed`), Hindi frames = Noto Sans Devanagari (`diagram_file._SCRIPT_FONTS`). Round 3 (`claude/reel-switch`, owner 2026-12-08 "user ki kavali antey on leda off"): ONE ON / OFF switch per person (table `reel_switch`, no row = ON; POST `/api/me/reels/auto/switch` {on}; overview `on`): OFF = no claim / push / make-now (409 `machine_off`), plans kept; ON again = `next_at` from the next time (no late burst); saving a plan = ON; app card `askodoxReelSwitchCard` / `askodoxReelSwitch` on top, OFF page shows only the switch. NOT built: service-shop kinds, merging with the skill scheduler (reasons in the design draft section 9). Not verified on the real model; nothing phone verified.
- Branch `claude/otp-firebase-fix` (2026-12-07, owner after the Railway logs of that day; rule `.claude/rules/sign-in-firebase.md`): SIGN-IN = FIREBASE SMS ONLY + SILENT SESSION RENEWAL -- the six `app=1` invalid-verification-id failures were the CI emulator test (`otp-autofill-e2e`, fake verification id on purpose, versionCode 1); its traces now go as `e2e-<n>` to `signin.e2e_trace` (web builds `web-<n>`, debug `dev-1`), trace event names may hold digits. WhatsApp removed from sign-in: `otp_delivery` = SMS gateway only, no sender = 503 `use_firebase` (en + te) -> app starts Firebase; owner code = app push (+ SMS), no device = `owner_otp_open_app` (Telugu in the console); WhatsApp webhook keeps messages, no auto-reply (`ASKODOX_WHATSAPP_AUTO_REPLY=yes` to bring back), `WhatsAppService` pauses 6 h after Meta 133010 / 190. App: verify on the last send's session (`_channel == 'firebase'`), lost session = ONE new code at once (`_recoverLostSession`, `askodoxSignInInfoSnack`), code step survives an app restart (`AskodoxPendingCode`, prefs `askodox.signin.pending.v1`, 10 min, not web), web phone auth = `signInWithPhoneNumber` + kept `ConfirmationResult` (web build needs repo vars `FIREBASE_WEB_APP_ID` + `FIREBASE_WEB_API_KEY` + the domain in Firebase Authorized domains). 401 RENEW: `RestApiClient` -> `askodoxSessionRenewer` once (`AskodoxSessionRenewal`: session check -> Firebase ID token -> POST `/api/me/session/renew` -> resend; over = sign out to number -> OTP), sliding renewal on start after 7 days; server renew never creates / revives an account (`account_identity.existing`, `deleted_before` vs Firebase `auth_time`). Registry `sign_in_firebase_only_session_renew`. Nothing phone verified.
- Branch `claude/interview-complete` (2026-12-07, owner phone on the interview + "a flow, not locked rules"; rule `.claude/rules/flow-not-locked.md`): SIGN-UP INTERVIEW COMPLETE -- `signup_interview.py`: `ASK_ITEMS` = the MINIMUM a business page needs, code-checked (`missing` / `still_to_ask`: board name (a kind-only name like "చికెన్ మరియు మటన్ షాప్" is not a name, `_real_name` vs every kit word), town, location (📍 POST `/api/me/interview/pin` = the phone's own GPS, never the model's; else street / landmark words), hours, staff, delivery, credit, payment, bank NAME (when UPI), photos / video, CCTV / spare phone / printer); the talk cannot end before each is asked or skipped (`skip`, an item asked twice unanswered = skipped, `stop` ends any time), MAX_TURNS 30. The model gets the whole talk + the list + the Business Kit's customer questions + the WHOLE app's pages (`chat_actions`): answers questions asked in the middle, records `problems` (said + way out + a real page key) -> shown FIRST after the yes (`_solutions`), owner's answers to customer questions -> `shop_qa` (`add_said`) on the yes. Business details never under Me (`_about_business`). A break ("later") RESUMES (no restart); a double send (`seen` turns) is taken once. Yes saves address / pin / delivery / extra to the shop profile. Done screen: each feature has 🔊 చెప్పు (`how` with an example, spoken), 👆 చూపించు (opens the page + one-step guide on `askodoxInterviewShowKeys`), తెరువు / ఆన్ చేయి; what the person said (CCTV, spare phone, bank, photos) comes first with its own reason. CAMERA CASH COUNT REMOVED (owner: slower than hand counting): `askodoxRemovedRoutes` (/me/cash-count, /me/note-check -> Home in every build), Me tile, chat action and interview rows gone, registry entries deprecated; server routes + screen code kept, unreached. Bank e-mail card names ICICI (no SMS under Rs 500). Round 2 (owner "a seller is a buyer too / anything else / keep the Q&A for the next user"): the talk also covers the buying side; `MORE_QUESTION` once before the end; home problems -> Me side (chat pages `family_list` / `kitchen_stock` / `bills_vault` / `my_home` added); the yes fills the PERSONAL profile (`_fill_profile`, empty fields only); `interview_lessons.py` + schema resource `interview_lessons` (Command Center -> Customers, SHARED at once, staff Block) = what one interview teaches the next of the same kind (model `learn` -> prompt block). Not verified on the real model; nothing phone verified.
- Branch `claude/money-study` (2026-12-07, owner "Yes" after an insurance claim-ratio reel + "loans, credit cards too" + "real estate / policy / loan agents: what they need, what to ask, loan processing, comparison" + "don't lock the chat to fixed questions"): MONEY STUDY LIBRARY -- `money_library_data.py` (TOPICS = data, groups insurance / loans / cards / score / safety / savings / agents, te + en, rule sources IRDAI / RBI / Acts, no company named) + `money_library.py` (pictures worked out in code: ratio grid, split, EMI by rate, flat vs real rate, minimum-due trap, gold LTV; `compare_loans`; `match` with GENERIC area words weighing little; `prompt_block` = facts NOT a limit) + public routes `/api/money-study/topics|topic/{id}|find|compare-loans`; brain gets it next to `law_library` in routing + advice prompts. App `lib/features/money_study/` (`/learn/money`, `/learn/agents`; ask box + eye bar words -> AI chat, no own mic), Me page `b.moneystudy`, My Business `s.agentstudy` (kit optional tool `agentstudy` for agent subs), chat actions `money_study` / `agent_study`. Finance items: not-in-document = labelled GENERAL answer (`_with_general`) + call-back + "learn" chip. Rule `.claude/rules/money-library.md`, registry `money_study_library`. PR #806 merged (5fb5bc0). Follow-up branch `claude/money-study-live` (owner "Merge and continue"): `money_study_live.py` -- ANY LANGUAGE (card / topic list in a non te / en language = the English one translated ONCE, same line count + every number kept, else English with `translated` false; table `money_study_i18n`) + A COMPANY'S OWN NUMBERS POST `/api/money-study/insurer` {name} (web search chain -> ONE `write_text` call -> a figure kept only when its quote stands in its snippet and its number in its quote; key csr / amount_ratio / solvency / repudiation / pending / incurred_claim_ratio / complaints_per_10k + year + source page; table `insurer_numbers` 30 days, a miss 1 day; never a verdict); app card `AskodoxInsurerNumbers` (name chips + box, 3 side by side) on the insurance topics. Nothing phone verified.
- Branch `claude/askodox-mentor` (2026-12-07, owner after the Founder OS plugin: "2 ఈరోజే అయిపోవాలి" + must match the eye bar: see / read / maintain): ASKODOX MENTOR -- `mentor.py` (topics = DATA `TOPICS`, sides business (only with a shop) / start / job / me; facts first: `week_sales` this 7 days vs the 7 before (reports perm), agents meeting lines, `memory_facts`, the page the person came from; ONE `write_text` call -> <= 4 lines + <= 5 steps + ONE setup id from the topic's own `setups_for` list (an invented route is never used; links / phones removed); no model = the topic's fixed lines; table `mentor_notes` (last 60, choice yes / no / stop, `follow_up` a week after a yes, asked once) + `mentor_weekly_pushes`) + `routes/mentor.py` (`/api/me/mentor`, `/ask`, `/{id}/choice`, `/{id}/followed`, DELETE; shop advice = one AI Credits `chat` use, released when the fixed lines answered; Me / job / start free) + periodic job `mentor_weekly` (Monday from 09:00 IST, one push a week per owner of a shop that billed in 14 days, route `/pos/<id>/mentor?topic=weekly_review`). App `lib/features/mentor/` (`/mentor`, `/pos/:id/mentor`, `?say=` / `?topic=` / `?from=`; Buyer page `b.mentor`, Seller page `s.mentor` -> hub `orders.mentor`, chat action `mentor` in PHASE1_KEYS, chat words carried). EYE BAR HOOK: `AskodoxEyeBarWords.take(pattern, fn)` -- while a page is in front, the bar's words go to that page instead of the help sheet (the mentor uses it; yes / no / stop words answer the advice on screen). Deleted with the account; retention row `mentor`. Registry `askodox_mentor_yes_no`. Not verified on the real model; nothing phone verified.
- Branch `claude/test-reset` (2026-12-07, owner: before the first real test every number that logged in must start again from number -> OTP; staff side, Command Center, Play Store things stay): OWNER TEST RESET -- `test_reset.py` (`accounts` = ids in `auth_accounts` / `user_profiles`; `plan` counts; `run` = `account_privacy.erase_account` per account (the Delete-account body, now a function) + every other row with that id except `KEEP_TABLES` (staff, cc_roles, money ledgers / billing, support, svc_shops / svc_workers / svc_distributors, testers, Command Center numbers) + their shops with every `business_id` row (never `svc_*`) + the `auth_accounts` link) + owner-only `GET|POST /admin/cc/test-reset` (`routes/test_reset.py`; POST needs `confirm` RESET and a successful `auto_backup.run(force=True)` first, else 409 and nothing changes; audit `test_reset`; log `ASKODOX TEST RESET`) + console view `testreset` (Staff section). Registry `owner_test_reset`. Phones keep their local app storage: clear it (Settings -> Apps -> ASKODOX -> Storage) or reinstall for a truly fresh first open. Not run on production yet.
- Branch `claude/eye-bar-every-page` (2026-12-07, owner after design canvas JQXW2WFbZKus18Cc6MvVMC: "new people find such technology hard -- any page, any option explained in their own language, by themselves"): CHAT BAR WITH THE EYE ON EVERY PAGE -- ONE switch `askodoxEyeBarOn` (ui_switches, on in `askodoxApplyOwnerUi`) turns `AskodoxAskLayer` (app builder) into a bottom bar on every page except Home ('/' is the chat) and private pages: + (camera / gallery / video / file -> `AskodoxChatRequest.action` into the chat), box with the eye inside, mic, send (`lib/features/guide/eye_bar.dart`). The page is laid out ABOVE the bar (Column + MediaQuery bottom padding moved to the bar), bar hides while a page box has the keyboard; the bar lives in its own `Overlay` (copy / paste menu, tooltips) fed by `_EyeScope`. Words on the bar open `AskodoxAskSheet(initial:, lang:)` = page boxes filled first (yes / no / stop) else the page-help answer, in the screen language (server `guide/ask` now any language via `_guide_language`). EYE (`askodoxEyeOnProvider`, prefs `askodox.eye.on.v1`, default OPEN; speaks only when `askodoxEyeWatchOn`, on in `main()`): refused action (`AskodoxGuideNudges.reportError`) said at once, empty page box 8 s = what to write (once per box, never obscure / read-only), first visit of a page = one line (te / en from screen help, other languages `guide/ask` mode `page`, kept per page + language in `_GUIDE_PAGE_LINES`; seen list `askodox.eye.seen.v1`); line written above the bar with hear / close; eye closed = silent. `askodoxFindScreenBoxes` skips boxes outside any route (the bar's box). Registry `chat_bar_eye_every_page`. Other languages (owner "why only Telugu and English?"): error / box / eye-switch lines = the English line put into the screen language once on the server (`guide/ask` mode `say`, kept per line + language, `askodoxGuideSayProvider`). NOT built: eye reading photos of the screen (it reads the app's own state, never screenshots). Nothing phone verified.
- Branch `claude/voice-feeling` (2026-12-06, owner after the Eleven v4 audio-tags reel + test takes in his ElevenLabs: "quality no compromise", live chat stays v4 Turbo): VOICE FEELING PER SENTENCE -- `voice_tags.py`: the brain may start a sentence with ONE audio tag by its meaning (`PROMPT_RULES` via `prompt_block`, only when the app sends `answer_card` / `voice_tags`; allowed list, max two a reply; `[softly]` / `[whispers]` ONLY for a truly quiet moment (owner 2026-12-07 "సమయం సందర్భాన్ని బట్టి" -- a due whispered for no reason sounded like a secret); money / dues / facts plain). Play bundle `askodox-play-1929.aab` = Live Build run 929 on dc99847 (public release `play-bundle-1929`, holds #794 #795 #796). Route `take` strips every single-bracket tag from the reply, `wrap_on_text` / `StreamFilter` from streamed pieces (`[[more]]` untouched), and remembers sentence -> tag (30 min, 4000 keys, in memory); `/voice/speak` `for_speech` puts it back only on v3 / v4 models, never for `purpose=guide` or payment parts. Guide lines (recorded once) = `ELEVENLABS_KEEP_MODEL` (default `eleven_v4`, `synthesize(model_override=)`; a refused keep model never rests the live model). Off switch env `ASKODOX_VOICE_TAGS=no`. Works with the current app (no .aab). NOT built: amounts as words for the voice. Registry `chat_voice_expression_tags`. Not verified on the real model; nothing phone verified.
- Branch `claude/signup-interview` (2026-12-06, owner "Start" on design canvas MC1YHDS7tk8E5CFjG8H333): SIGN-UP INTERVIEW -- `signup_interview.py` + `routes/signup_interview.py` (`/api/me/interview*`): a NEW person (onboarding `context.go('/me/interview')` when `askodoxSignupInterviewOn`, on in `main()`; the about-you chip opens it too) gets a greeting by name, then ONE adaptive question a turn (`write_text`, prompt lists the real Business Kit keys; no model = `FALLBACK` questions + `shop_autosetup` guess), at most `MAX_TURNS` 14; draft = facts (`memory_facts` kinds, `_blocked` dropped) + businesses (kit key checked, State never guessed: review asks `askodoxInterviewStates` chips, `/state`) + routine. Review = lines with ✕ (`/remove`), yes (`/confirm`) = `shop_autosetup.create` per shop (an existing same-name shop is reused), `PosClosingTime.set`, `memory_facts.save`, then `FEATURES` (DATA: `when` keys, `{shop}` routes; 8 business + 4 Me) with why lines. App `lib/features/signup_interview/` (`/me/interview`). Table `signup_interviews` deleted with the account. Every new question + the done line is SPOKEN (`askodoxInterviewSpeaks` on in `main()`, `askodoxInterviewLineToSay`, app voice via `askodoxGuideSpeakerProvider`) + Listen button `askodoxInterviewHear` (owner phone 2026-12-06: text only, "నాకు చదవడం రాదు"). Registry `signup_interview_auto_fill`. PR #791 merged (32a4e14); Play bundle `askodox-play-1927.aab` = Live Build run 927 on 32a4e14 (public release `play-bundle-1927`, holds #787 #789 #790 #791). Not verified on the real model; nothing phone verified.
- Branch `claude/ai-decides-cards` (2026-12-05, owner "Ok start" after "ఈ పదం వస్తే cards అని నేను ఎప్పుడైనా చెప్పానా?"): RESULT CARDS = THE AI'S DECISION -- server `_video_demanded` = AI action search_videos (or search / find action on video words) or the yes chip; where-to-buy search only on the AI's search action or the yes chip (`tapped_offer`); words alone -> action `offer_videos` / `offer_local` = ONE honest question (`offer_question`) + chips [yes, no] (`offer_chips` te / hi / en), no memory shop names, no unverified note. App `videoWords` follows the AI's action when it answered; old word rules only when the AI is down (changing that path breaks ~130 offline-flow widget tests -- not done). Rule `.claude/rules/ai-decides-cards.md`, guard `tests/test_ai_decides_cards_guard.py`, registry `ai_decides_result_cards`. Nothing phone verified.
- Branch `claude/voice-test-guide` (2026-12-05, owner: testers -- staff + appointed people of every education level -- do the printed test sheet INSIDE the app, errors noted by themselves): VOICE TEST GUIDE -- `test_runs.py` (scripts = DATA `BATCHES`, Batch 1 = the 10 tests of build 1920; tables `test_testers` (phone_key, last 4 shown) / `test_runs` / `test_run_results`, notes masked) + `routes/test_runs.py` (`GET /api/test-scripts` public, `/api/me/tester`, staff `/api/me/testers`, `POST /api/test-runs`, readers `/admin/cc/test-runs[/{run_id}]` qa:view); tester numbers may turn Test Mode on too (`who_tests`). App `lib/features/test_guide/`: `/test-guide` (start + staff add testers, Profile row `askodoxTestGuideEntry` for staff / testers), `AskodoxTestGuideBar` in the app builder (own `Overlay`, speaks each step, rings the step's widget key, moves up when the key is low, Done / Not like this (spoken note) / Pass / Fail), run kept in prefs `askodox.testguide.run.v1` (NOT account-scoped: the sign-in test signs out), pure moves `AskodoxTestMoves`. Fix a step = edit `BATCHES` (no app build). Registry `voice_test_guide`. PR #786 merged (c30bbb9); Play bundle `askodox-play-1922.aab` = Live Build run 922 on c30bbb9 (public release `play-bundle-1922`; does NOT hold #787). Nothing phone verified.
- Branch `claude/photo-video-in-chat` (2026-12-05, owner phone test on 1920: two photos + "ఈ వీడియో క్రియేట్ చేయగలుగుతారా?" showed shops + a Rs 343 voice recorder; owner "put this feature in"): PHOTO VIDEO -- `photo_video.py`: a making ask (`asks_to_make`, te / hi / en, "video call" excluded) is never a video search / deal (`_video_demanded` False, routed search -> action `make_video`; app `askodoxAsksToCreateVideo` + `make_video` never transactional). `attachments._video_photo` keeps the photo 24 h only for such words (`[[photo:token]]` in the facts, `image_request` NONE = no photo studio). Chat hook `_with_photo_video` (after story pictures): tokens from this turn else the last user turns, sign-in, rate 6 / min, ONE writer call -> 3-8 scenes (photo, male / female, line, move), one silent AI Credits `image` use (released when nothing came out), MP4 made in the background (`make_soon`: zoompan move + line + "ASKODOX · AI వీడియో" mark + stock voice, no face animation / voice copy), reply link GET `/api/in-app/photo-video/{token}/video`. Works with the current app (link in the reply); the app part (no shop cards on such asks) needs a new .aab. Retention row `photo_video`. Registry `chat_photo_video`. Not verified on the real model; nothing phone verified.
- Branch `claude/match-photo` (2026-12-05, owner "start everything" = problems 2 + 6): PRODUCT CHECK `product_check.py` + POST `/api/me/product-check` (front / back label (required) / barcode photos, Haiku first; checks label_complete / print_quality / seal / licence / barcode_match, `expiry_state` from the PRINTED date in code, verdict looks_ok / doubt / unclear, never genuine / fake, nothing stored, one AI Credits image use) + app `/me/product-check` (`lib/features/product_check/`, chat action `product_check`). Returns reason `looks_different` ("not like the photo"): `read_photos(reference=)` gets the shop's own listing photo first (`_listing_photo`). Registry `product_check_label`. Problems 3 (big box for small item) = not ours (no warehouse), 5 (hidden charges) = total shown before Send already, 8 (village delivery) = people, not code.
- Same branch `claude/bargain` (owner "start everything" = problem 7: wholesale price for big families): BUY TOGETHER -- `pos_group_buy.py` (tables `pos_group_buys` / `pos_group_buy_members`; 6-letter code, max 30, open 48 h) only on items with the shop's bulk rule (price talk); reaching the bulk qty writes each member's OWN accepted `pos_bargains` deal (24 h) + push; each pays only their share. Routes in `routes/pos_bargain.py` (`/api/pos/order-desk/{biz}/group-buy[/info]`, `/api/pos/group-buys/mine|{code}|{code}/join|leave`); app `lib/features/bargain/group_buy.dart` (`/group-buy`, item sheet `askodoxOrderDeskStepsGroup-<id>`, page `b.groupbuy`, chat action `group_buy`). Registry `group_buy_bulk_price`.
- Branch `claude/bargain` (2026-12-05, owner "start everything" = problem 10: no bargaining / bulk price): PRICE TALK -- `pos_bargain.py` (tables `pos_bargain_rules` / `pos_bargains`) + `routes/pos_bargain.py`: buyer POST `/api/pos/order-desk/{biz}/bargain` {product_id, qty, price_paise}; owner rule said in words (`parse_said`: "5% వరకు", "10 kg పైన 8%", "బేరం లేదు") -> pure `decide` = accepted / countered at `floor_price` (rounded UP to the rupee) / declined; no rule = owner yes / no / counter (perm `price_override`, push `/pos/:id/bargains`). Agreed = 24 h, used ONCE: order line `deal_id` -> `pos_bargain.deal_price` in `PosFrontDesk._items_from` (separate line, up to the agreed qty), `spend_deal` in `place`, `deal_discounts` -> `restaurant.bill(line_discounts=)` (max with offers, never stacked). App `lib/features/bargain/` (`askodoxAskPrice` sheet from the order-desk item sheet `askodoxOrderDeskStepsBargain-<id>`, `AskodoxShopBargainsScreen` at `/pos/:id/bargains` + `/my-shop/bargains`, chat action `shop_bargains`). Registry `shop_price_talk`. No AI decides. Nothing phone verified.
- Branch `claude/pack-photo` (2026-12-05, owner "start everything" = problem 1 of the e-commerce list: damaged fruits / vegetables found at the door): PACKING PHOTO + CUSTOMER YES / NO -- `pos_pack_check.py` (tables `pos_pack_checks` / `pos_pack_photos`, 30 days) + `routes/pos_pack_check.py`: shop POST `.../desk/orders/{id}/pack-photo` (any member, stages `PACK_STAGES`), ONE Haiku look `read_pack` (looks_ok / issue / unclear + one line, never decides), push to the customer -> `/order-desk/track/:oid`; customer GET `/api/pos/order-desk/mine/{id}/pack[/photo/{pid}]`, POST `.../pack/answer`; a NO holds `out_for_delivery` / `handed` (`pos_pack_check.blocked` in `PosFrontDesk.advance`, 409 `pack_no`) until a new photo, no answer never blocks; shop-link order page shows the photo + two plain forms (`/s/{slug}/o/{token}/pack`). App `lib/features/pack_check/` (`AskodoxPackCheckCard` on the order track page, `askodoxOrdersStepsPack-<id>` camera button in Live orders). Registry `packing_photo_yes_no`. Nothing phone verified.
- Branch `claude/app-auditor` (2026-12-05, owner: the "Auditor" of the 4-AI-employees reel = check every page for buttons /
  overlaps / tests, NOT shop hunting -- shop outreach is on the "later" list): SCREEN AUDITOR `test/audit/screen_audit_test.dart`
  (tag `screen-audit`, skipped by `dart_test.yaml`; run `flutter test test/audit/screen_audit_test.dart --run-skipped`) +
  `.github/workflows/screen-audit.yml` (daily 02:10 IST / by hand / branch pushes; report = summary + release `screen-audit-<run>`,
  download assets via REST). First run 412 / 756 clean -> 682 after fixes: `AskodoxPosError` list only with bounded height (business
  pages broke on a load error), header buttons 48 px, every `DropdownButtonFormField` `isExpanded`, one-touch / side-now / Arrange
  48 px, every IconButton has `tooltip` (`askodoxIconTip`, guard `test/shared/icon_buttons_named_test.dart`), setState never returns a
  Future, creator camera takes the glasses key after the first frame. Round 2 (PR #781): router sends a finished user
  from `/onboarding` to `/` (building + leaving it duplicated the Home shell GlobalKey), compact IconButtons -> 48 px
  (NOT the chat result-card action row: 7 buttons must fit), PTT code = Text + copy, dark AppBars set `titleTextStyle`
  (theme title colour wins over `foregroundColor`), summary: redirects / phone-only are info, "clean apart from faint
  text" = 765 / 765. Faint-text hits left = thin Indic letters on cream (check by eye). Nothing phone verified.
- Branch `claude/order-returns` (2026-12-05, owner "4 చేయండి" = problem 4 of an e-commerce problems list: returns outside business hours): RETURNS AT ANY HOUR -- `pos_returns.py` (tables `pos_return_rules` / `pos_returns`) + `routes/pos_returns.py`: customer `/api/me/returns*` (only from a bill the shop sent them = `pos_bill_shares`; items, reason, pickup when (`WHEN`, never in the past) + address or bring it; one open return per bill), shop `/api/pos/businesses/{id}/returns*` (perm `return`) + `/return-rules/say` (`parse_said`: days, items never returned, returns off -- words only, nothing guessed). Pure `decide`: inside the rules = accepted, outside = declined with the reason, no rule = owner yes / no. Pickup = ONE `pos_delivery_jobs` job (ask auto, from the customer's address to the shop). Received = the shop's own credit note (`create_credit_note`, new refund `full` = the whole note, stock back) + how the money went back; ASKODOX never holds money. Pushes both ways. App `lib/features/returns/` (`/me/returns[?bill=]`, `/pos/:id/returns`, `/my-shop/returns`), page `b.returns`, chat actions `my_returns` / `shop_returns`, Telugu error words. Registry `returns_any_hour`. PR #779 merged (90cbcdf), deploy SUCCESS. Follow-up branch `claude/returns-web-photo` (owner "do the missing ones first"): PHOTOS up to 3 (`pos_return_photos`, shrunk JPEG, 90 days), ONE Haiku look `read_photos` -> `photo_verdict` matches / not_seen / unclear + `photo_note`; AI NEVER declines: not_seen on damaged / wrong_item / quality turns a rules-accept into owner yes / no (`photo_doubt`); shop GET `.../returns/{rid}/photo/{pid}` (base64). BILL LINK customers (WhatsApp bill, no app): `/b/{token}/return` plain form (no script, `pos_return_pages.py`), status block on the bill page (`bill_page_block`), customer_user `billlink-<token>` (no pushes), `web_options` / `web_ask` / `web_status`. Nothing phone verified.
- Branch `claude/fix-on-complaint` (2026-12-05, owner "this work too" = option 2): a complaint about the last answer is fixed
  in the SAME turn -- `COMPLAINT_FIX_RULES` (routing + advice prompts, by meaning in any language; `corrected` = true in the
  routing JSON); `_capture_typed_correction(..., decision)` reports it (word list `live_lookup._CORRECTION`, now with
  off-topic words te / Tenglish / hi / Hinglish / en, OR the brain's flag via `capture_typed(force=)`) and
  `answer_library.forget` the complained-about question; log `ASKODOX COMPLAINT FIX`. App: the "Wrong answer" sheet also
  sends `askodoxComplaintAsk` into the chat at once. No extra AI call on normal answers. Registry
  `chat_complaint_fixed_same_turn`. Skill Engine #770 merged (704a5a9), production deploy of 940b533 SUCCESS. Not verified
  on the real model; nothing phone verified.
- Branch `claude/camera-motion` (2026-12-05, owner: do it before release, perfection; after #771 chat sides + #773 soft out-of-credits wording merged 940b533): SHOP CAMERAS ONLY PAY WHEN THE SCENE MOVES -- spare phone looks every 30 s (free, `askodoxMotionLookSeconds`), tiny 24x16 grey copy compared on the phone (`askodoxMotionScore`, threshold 6% cells), `askodoxMotionSendReason` sends `motion` (>= 2 min gap) or a slow `timer` picture after twice the shop's minutes; server `read(trigger=)` body `trigger` timer | motion, motion gap 2 min + 300 a camera a day (429 `too_soon` / `daily_cap`, no paid call). Registry `shop_cameras_ai` updated. Not verified on a real DVR; nothing phone verified.
- Branch `claude/skill-engine` (2026-12-04, owner "ఇది ఓకే చేయండి" on design canvas DwHvLtuB5V6t163ML8yo5G after Meta's Muse
  agent video): SKILL ENGINE -- `skill_engine.py` + `skill_sandbox.py` + `routes/skills.py` (`/api/me/skills*`, staff
  `/admin/cc/skills*`, console view `skills`), periodic job `skill_runs` 60 s. Chat actions `skill_make` / `kit_make` /
  `my_skills` (PHASE1_KEYS): hook `_with_skill` (after `_with_idea_check`) makes ONE draft (Haiku, ASKODOX pays) and
  points the button at `/skills/<id>` = yes / no / stop preview (`lib/features/skills/`). Types: recipe = blocks only
  (web_read, ai_extract, condition, code, notify, message_draft, open_page; triggers daily / every / once / ask), code =
  one `run(inputs)` checked by an AST whitelist + run in a separate `-I -S` process with CPU / memory / time limits
  (never on the phone), kit = new Business Kit sub-category added on yes (resource `business_kit`, actor
  `agent:skill_engine`). Runs with web / AI / code take AI Credits `skill_run` (free until staff set a rate; released
  when nothing came out). Judge agent (`judge`, thread after yes): safe + test + useful -> GENERIC ready skill for
  everyone, unsafe = held; staff stop / restore. Never pays / OTP / sends by itself. Browser agent NOT built (owner:
  later). Registry `skill_engine_self_made_tools`. Not verified on the real model; nothing phone verified.
- Branch `claude/chat-sides` (2026-12-04, owner "Ok start" on the idea: Me = free generous chat, My Business = commercial chat on AI Credits; ASKODOX tells how to be careful, never "you are wrong"): `chat_is_free_on_side` (in_app_assistant.py) -- app sends `buyer_mode` only = no `chat` credit reserve; `seller_mode` / no side keeps it; heavy tools (video, files, deep think) still charge on their own, shop core stays free. `app_mode_rules` adds the Me scope line (business ask -> short answer + `switch_mode` seller chip), `CAUTION_RULES` in routing + advice prompts. Registry `chat_sides_me_free_business_credits`. Merged earlier today: Auto Dub #757 (1a8d52f), #756 (d95112f); Play bundle `askodox-play-1890.aab` = run 890 on d95112f. NOT built: camera motion-triggered frames (cost), the Me-side soft limit wording. Nothing phone verified.
- `main` PR #761-#766 (2026-12-04, owner "Start" on the app-audit design canvas 5bESMSB6GfavZMmBge4vKB; owner rule:
  every feature ends in అవును / కాదు / ఆపు; Play bundle `askodox-play-1901.aab` = Live Build run 901 on d0619c5, branch `play/bundle-1204b`): (#761) a reply never shows AI guidance text when the
  AI is down (`askodoxOptionFactsOf`; money question -> phone records). (#762) ☰ = card (shop: today's sales / dues / new
  orders `askodoxMenuShopToday`) + "what you need now" 2x2 (`askodoxRankMenuPlaces`: pins, then most opened, then time of
  day; `menu_picks.dart`) + one agents-meeting ask `askodoxMenuMeetingAsk` (yes / no / stop, "no" list = meeting prefs) +
  recent chats + 4 quick settings + care button + Telugu rows ఇంకా (Logout here) / సలహాలు / about. (#763) Home tiles answer
  from data, no AI: business `askodoxShopTileAnswer` over `/hub`, personal my money / bills / nearby; Ask tab slims while
  scrolling (`askodoxAskHereSlim`); GST `disclaimer_te`. (#764) side pages "ఇప్పుడు ముందు" row `askodoxSideNow`
  (`side_now.dart`, only when pages overflow one screen; "నా ఆర్డర్ ఉంచు" = prefs `askodox.sidenow.off.v1.<side>`, way back
  = search-box icon). (#765) sign-up = 6 steps (language -> terms -> number -> code -> name -> side; no location / intro
  pages). (#766) `AskodoxPageBox` / `AskodoxPageBoxes`: every `AskodoxPosField` registers; the Ask sheet fills on-screen
  boxes via `/api/pos/form-fill` first, then అవును / కాదు / ఆపు (no / stop restore). Wrap more boxes in `AskodoxPageBox` to
  join. Then #772: `error_words.py` + `error_words_te.json` = Telugu for all 605 `PosError` sentences (skeleton match for
  values), ONE HTTP error handler adds `message_te`, app `askodoxErrorLanguage` shows it on Telugu screens; a new PosError
  sentence without Telugu fails `tests/test_error_words.py`. The Ask sheet also finds EVERY labelled TextField of the page
  (`askodoxFindScreenBoxes`, snapshot before the sheet; obscure / read-only / offstage never). #772 in Play bundle `askodox-play-1905.aab` = Live Build run 905 on e3f0c8c (branch `play/bundle-1204c`).
  Only Telugu (other languages keep English). Nothing phone verified.
- Branch `claude/video-catalog-2` (2026-12-04, owner "Ok" after #756 merged d95112f): SHOP VIDEO DETAILS IN THEIR PLACE -- `pos_menu_video` reads per item `code` + `about` (shown / said, never the price) and shop `qa`; `group_options` = same brand + name + code in several variants at ONE price -> ONE item with `options` (different prices stay separate); no price = `ask_price`. Save: `MenuItemIn` `ask_price` (price 0 only then), `code`, `about`, `options` -> `pos_products.ask_price` + attributes; an item that has a price keeps it. ask_price items: shown "ధర అడగండి" (desk menu `ask_price`, order page, shop link page), desk order 409 `ask_price`, spoken order never adds them, counter bill needs a typed line price (400 `ask_price`), a later price clears it. `POST .../desk/menu/video/qa` -> `ShopFollows.add_said` (`shop_qa` source `video`, owner only) -> buyers answered from the seller's own words. App: preview shows 🎨 options / about / "Ask price", `askodoxDeskMenuSavable`, step 3 card lists the answers. Registry `video_catalogue_options_ask_price`. Merged #758 (9baf533). Merged #759 (224b3229). Then branch `claude/video-item-clips`: ITEM REELS -- `cut_clips` (~6 s, 480 px, <= 1.5 MB, max 40) -> drafts `pos_video_clip_drafts` (item `clip` token, 3 h) -> on the yes `pos_product_clips`; menu `has_clip`; GET `.../desk/menu/clip/{token}` (owner preview, token = key), public GET `/api/pos/shops/{id}/clip/{pid}` + shop link `/s/{slug}/v/{pid}`; app play buttons `askodoxDeskMenuStepsClip-<i>` / `askodoxOrderDeskStepsClip-<id>` (`askodoxOpenVideo`). Registry `video_item_reels`. Before it, branch `claude/ask-price-counter`: counter bill `_addLine` + 3-step bill `_tap` ask this sale's price first (`askodoxAskItemPrice`, `ask_price_sheet.dart`), `_issue` takes a typed price for an ask_price item from anyone who may sell (`price_source` `asked_price`), quick bill too. NOT built: per-item reel clips. Nothing phone verified.
- Branch `claude/video-catalog` (2026-12-04, owner "Yes" after sending a Sree Sambhavi Mobiles reel: a new user drops ONE shop video in the chat and says "ఇవన్నీ అమ్మాలి, మొత్తం పెట్టేయ్"): SHOP VIDEO -> CATALOGUE. `pos_menu_video.py` (frames <= 1/s, first 180 s, parts of 24 to Haiku via `_analyze_claude_many` + the sound through `voice_assistant_service.transcribe`; per item name / brand / variant / condition (in `pack`) / price shown or said (own `_price_paise`, lakh / crore, masked `*` = none, cap 1 crore) / photo cut from the best frame (`pos_menu_photo._crop`) / `at_second`; shop hints {name, phone, area, offers}); `PosFrontDesk.parse_menu_video` -> `_preview`; route `POST /api/pos/businesses/{id}/desk/menu/video` (AI Credits `image`, released when nothing read). App: 3-step menu step 1 `askodoxDeskMenuStepsVideo`, step 3 shop name / phone / area yes (`updateBusinessDetails`, PATCH); Home `_sendTurn` keeps a sent video in `askodoxCatalogVideoProvider` (15 min, memory only); chat action `shop_catalog_video` -> `/catalog-video` (`AskodoxShopToolScreen(page:)`) -> `/desk/<id>/menu?video=1` reads it at once; no shop -> `AskodoxShopFromVideoStart` (one yes makes the shop). NOT built: per-item reel clips from `at_second`, shop offers (EMI / courier) saved anywhere, buyer-side catalogue page changes. Registry `shop_video_catalogue`. Real Haiku read of the owner's video NOT run (no key in the session). Nothing phone verified. SAME BRANCH, owner follow-up (EMI = the shop's own deal by call; courier = AWB): `courier_track.py` (names / AWB rule / track link = web search '<courier> tracking <awb>'), desk columns `courier`, `awb`; `advance(courier=, awb=)` stands in for the delivery person, `set_courier` + `POST .../desk/orders/{id}/courier`; view `courier` / `awb` / `track_url`; app `courier_sheet.dart` (shop sheet + customer `AskodoxCourierCard` on the track page); video offers -> shop profile `offers` / `delivery` on the same yes. Registry `courier_awb_on_shop_orders`. SAME BRANCH, owner follow-up (a shop with only a website, no API): `pos_site_import.py` (Shopify `/products.json` -> WooCommerce Store API -> sitemap product pages via `parse_metadata`; `_open_public` only; tables `pos_site_links` (verify code) / `pos_site_items`; owner's number or code on the home page = verified, else save 403 `site_not_verified`; periodic job `site_sync` hourly, each site every 20 h: price follows only while the owner has not changed it, out of stock = out today, gone = hidden); routes `.../desk/menu/site` (+ `/import`, GET status); app step-1 Website button + prove card, chat action `shop_catalog_site` -> `/catalog-site?say=`. Registry `shop_website_catalogue`. Not tried on a real shop website (sandbox has no outside internet).
- Branch `claude/auto-dub` (2026-12-04, owner "Ok start" on design canvas cd4fe714; Play bundle `askodox-play-1871.aab` = run 871 on 96a9d3b holds #737 #739 #741): AUTO DUB -- shy creators film, ASKODOX writes what they would say and says it in a consented voice clone. `auto_dub.py` (+ routes `/api/me/auto-dub/status|voice|draft|{job}/make|{job}/video`): voice = ElevenLabs Instant Voice Clone (consent true, row `auto_dub_voices`, deleted at ElevenLabs on request / with the account); draft = cash_video frames -> Haiku `_analyze_claude_many` -> lines {start, text} (only what is visible, `[..]` blank = not spoken); make = `ElevenLabsTTS.synthesize(voice_id_override=)` per line, `atempo` <= 1.25, ffmpeg adelay + amix over the video (original sound x0.2), MP4 kept 24 h. AI CREDITS feature `auto_dub` = paise PER STARTED VIDEO MINUTE (staff set the rate in the console, above the ~Rs 5-10/min cost estimate), `spend` at the Dub tap, `release` when nothing came out; the cost is NEVER shown before the tap, only in the credits history. App `lib/features/creator_camera/auto_dub_screen.dart` (button `askodoxCreatorCameraAutoDub` on the Creator Camera result; voice consent -> words -> dubbed video, kept in My videos, label AI voice). Registry `auto_dub_creator_voice`. NOT built: transcribing the creator's own speech (path A), pick a video from the gallery, ElevenLabs clone-slot clean-up (Creator tier = 30 slots). Not verified on the real model / ElevenLabs; nothing phone verified.
- Branch `claude/desk-phone` PR #754 (2026-12-04, owner "Yes ఇలాగే చేయాలి" on design canvases XihJBk8qG1vv3md6rwWirN + Jd4WhnpPWB6PiWtrCrt4nG; skill `askodox-auto-fill-yes-no` = we fill, user says yes / no): FOUR pieces. (1) ASKODOX DESK -- front desk source `desk_phone` (`StaffOrderIn`), `PosFrontDesk.token_today` (India day, every source) written as "Token N." into the order note + `token` in the reply, `_auto_decide` runs for desk_phone too; `pos_collect_refs` kind `desk` (owner UPI QR for the order, `sell` permission, settle -> `pay_choice` online); app `/pos/:id/desk-phone` `AskodoxDeskKioskScreen` (`lib/features/desk_kiosk/`, pure `desk_kiosk_logic.dart`): welcome te / hi / en, tap / talk (`deskCounterAssist`), one Confirm (`deskStaffPlace` source desk_phone), QR polled 3 s (`askodoxDeskPaid` matched / confirmed) or cash, token, idle 45 s / pay 3 min, native `deskLock` (startLockTask) + owner PIN salted sha256 in prefs `askodox.desk.pin.v1.<biz>`; seller page `s.deskphone`, chat action `shop_desk_phone` (`/my-shop/deskphone`). (2) AGENTS MEETING -- `agents_meeting.py` (`MorningBrief(limit=)` now) + `GET /api/me/meeting`, `GET /api/pos/businesses/{id}/meeting` (routes/automations.py): accounts / stock / marketing / orders (incl. today's desk orders) / staff / my_work / cameras / advice; buyer my_orders / my_bills / family / habit; each <= ONE ask (`ask_te`, `yes_route`), read only, free; app `/meeting`, `/pos/:id/meeting` (`lib/features/meeting/`), No = hidden today (prefs `askodox.meeting.no.v1.<scope>.<day>`), mic -> `AskodoxChatRequest.ask`; pages `b.meeting`, `s.meeting`, chat action `agents_meeting`. (3) SHOP AUTO-SETUP -- `shop_autosetup.py` (`NAME_WORDS` -> Business Kit sub keys = data, test fails on an unknown key; `HOURS` by kind; `_state_from` label) + `routes/shop_autosetup.py` `POST /api/pos/auto-setup/guess|board|create` (create = `create_business` + `ShopFollows.save_profile`); app `/me/auto-setup` (`lib/features/auto_setup/`), button `askodoxShopSetupAuto` on the first-time shop card, chat action `auto_shop_setup`. (4) TABLET / iPAD -- `lib/core/ui/askodox_breakpoints.dart` (600 / 900 by real width, `askodoxGridColumns`); `AppShell._withSidePanel`: >= 900 px = `AskodoxMenuBox(onPick:)` docked 320 px + app column max 960, header ☰ hidden. Registry `askodox_desk_entrance_phone`, `agents_meeting_yes_no`, `shop_auto_setup_yes_no`. NOT built: iOS build / TestFlight (owner starts 2026-12-05; needs Apple Developer account; iPhone payment voice only via Razorpay webhook -- iOS cannot read notifications / SMS; iPad desk lock = Guided Access), meeting "week with no result -> propose a change", Places nearby suggestions in auto-setup. Nothing phone verified.
- Branch `claude/recharge-wallets` (2026-12-04, after #753 proof pictures merged 64d00e7, deploy SUCCESS): ONE WALLET PER RECHARGE APP -- shop column `wallets_json` (others) + `wallet_paise` (= the default app, older apps read it), pure `wallets_of(default, wallet_paise, wallets_json)`; `done` takes the amount from the app `app_for` picked (JioPOS Lite / Mitra / Vi / Biznext), low alert names that app (dedupe `svc:<shop>:low:<app>:<day>`); settings `wallets` {app: paise}; `my_shops` `wallets`, summary `wallets` [{app, label, paise, low}]. App: settings sheet balance box per chosen operator app (`askodoxServiceAppWallet-<app>`), summary lists each wallet. Nothing phone verified.
- Branch `claude/recharge-proof` (2026-12-04, owner "Yes" to proof upload; #751 per-operator app merged cd02664): PROOF PICTURES -- table `svc_proofs` (request, side shop|user, BLOB, JPEG / PNG / WebP <= 700 KB `proof_image`, max 3 a side, purged after 90 days in `tick`, user's own deleted with the account). Shop: action `proof` on `/api/services/shop/requests/{id}/proof` (after the money: paid / done / disputed / refunded). User: flow action `proof` ONLY when disputed. GET `/api/services/requests/{id}/proof/{pid}` (user or the shop on it), staff GET `/admin/cc/services/proofs/{pid}` (console ticket buttons, CSP img-src blob:). Cards carry `proofs` [{id, side, at}]; pushes to the other side. App `proof_picker.dart` (`askodoxPickProof` gallery 1080 px JPEG 70, `askodoxProofCount`), keys `askodoxServiceShopProof` / `askodoxServiceUserProof`. Registry `recharge_proof_pictures`. Nothing phone verified.
- Branch `claude/recharge-direct-apps` (2026-12-04, owner: operators' own retailer apps pay more than Biznext -- Vi 3%, Airtel 2%, Jio 1% (Oct 2025 report) vs Biznext Jio 0.65 / Airtel 0.6): shop column `apps_json` {operator: app} via `MIGRATIONS`, pure `app_for(default, apps_json, operator)` = which app the staff phone opens (else the shop default, e.g. Biznext for DTH / bills); `RECHARGE_APPS` + `vi_smart_connect` (`com.ideacellular.smartret`), Airtel = Mitra; `svc_commissions` field `app` (blank = any) -> `commission(..., app=)` picks the operator + app row first. App: shop settings sheet per-operator pick `askodoxServiceOpApp-<op>` (`askodoxDirectRechargeApps`). One wallet field per shop still (not per app). PR #750 (team mode) merged as d30f34f, production runs 8010ff9.
- Branch `claude/recharge-team` (2026-12-04, owner: distributor / outside retailers = payment risk; the money must always land in Vignesh Utility Services, the WORK goes to OUR staff): TEAM MODE in `assisted_services.py` -- table `svc_workers` (owner adds own staff by phone, claimed on sign-in, `on_duty`), request columns `team` / `worker_id` / `worker_offered_at` / `workers_tried_json`, shop column `own` (seed shop = 1; `MIGRATIONS` now (table, column, ddl)). Only `own` shops get requests unless setting `svc.outside_shops` = 1 (distributor code kept, OFF). A shop with workers: user may PAY AT ONCE (`offered` -> pay -> `paid`, `paid` + accept stays `paid`), payment request made at send, work offered to the free worker with fewest jobs today (2 min each, `_offer_next_worker`; busy = took one not finished), hand-back / timeout -> next, nobody left -> owner push + owner may accept; a team request NEVER moves shop (`_reassign` returns). Routes `/api/services/shop/{id}/workers` (GET/POST/DELETE), PUT `/api/services/worker/duty` (on -> picks up waiting ones). App: shop page staff card + add staff + duty switch `askodoxServiceDuty`, shop card shows who has it; `askodoxServiceCanPay` = accepted, or offered + team. Console shows own / staff.
- Branch `claude/recharge-sms` (2026-12-04, owner "continue"): OPERATOR SMS for the recharge card -- pure `OperatorSms.kt` (sender id -> operator, never the text; success words, failed / offer / expiry-warning / `-P` refused; amount; `valid_till`), gate step `OperatorSmsTest.kt` in `payment-parser-gate.yml`; `AskodoxPaymentAlerts.handle` keeps hits ON THE PHONE (`keepOperatorSms`, prefs `operator_sms`, 20 / 40 days, never a payment row, never spoken; only while the listener reads the SMS app = Play builds) + channel `operatorSms`; app `AskodoxPaymentAlertsBridge.operatorSms`, card asks once (`askodoxServiceSmsOkKey`), then on the user's OWN line (`own_line`) `askodoxCurrentPlanSms` -> `card` `current_paise` (+ `sms_consent`) = 'same as now' + `current_line`, and `askodoxRechargeSmsFor` (operator + amount after accept) -> `got_it` sms. Server never gets SMS text.
- `main` PR #745 + #746 (merged 2026-12-04 by the owner; #746 = (expiry reminder push the day before the plan's last day, `expiry_reminded` column via `assisted_services.MIGRATIONS`; Command Center view `rechargeshops` (shops: owner phone + UPI, strikes, pause; tickets; no-shop demand; make a distributor); ☰ menu Seller side `askodoxMenu-rechargeShop` -> `/services/shop`). PR #745 =  owner's spec "Recharge & bill requests through shops"; NOT in any Play bundle): ONE generic engine `assisted_services.py` (service types = DATA: mobile prepaid / DTH / postpaid / electricity / gas / water / FASTag / broadband; Command Center resources `svc_types`, `svc_plans`, `svc_operator_prefixes`, `svc_commissions` (seeded with the Biznext rates of 2026-12-03); settings `svc.*`; flag `services.assisted` default OFF = only the owner (`ASKODOX_OWNER_PHONE`), shops and distributors). ASKODOX never holds money: user pays the SHOP's own UPI (`upi://pay` with note `ASKODOX <code>`) only AFTER the shop accepts. States created -> offered -> accepted -> paid -> done / refunded / disputed / expired / cancelled (`TRANSITIONS`); 2 min no accept (not paid) -> next nearest shop (`_reassign`), 10 min complete = 2 reminders, "not received" = dispute + admin ticket + refund in 24 h else a strike (2 paused, 3 hidden, admin clears). Providers pluggable: `PrefixTableLookup` (guess only, user confirms) + `TablePlanList` (pay only when today's plan at that price exists); `use_provider` swaps in an API later. Payment-alert hook: accept creates a `pos_payment_requests` row `ref_key svc:<id>` when the shop is linked to a POS business -> `_service_money_seen` / `pos_collect_refs.settle` -> `payment_seen_in`. Distributor: staff `POST /admin/cc/services/distributors`; distributor adds retailers by phone (claimed on their first visit), pauses them, sees masked requests, CSV ledger. Seed shop "Vignesh Utility Services" = normal seller, serves nobody until staff set its owner phone + UPI (`PUT /admin/cc/services/shops/{id}`). Routes `routes/assisted_services.py` (`/api/services/*`, `/admin/cc/services*`), periodic job `service_requests` 30 s, account deletion drops saved numbers. App: chat card `AskodoxServiceCard` (`lib/features/services/`, intercepted in `_send` before the fare check), `/services/shop` (shop inbox, speaks new requests, summary + wallet + settings), `/services/request/:id`. NOT built: shop photo proof upload. Plan + prefix tables start EMPTY: staff must add today's plans before anyone can pay. Registry `recharge_bills_by_shops`. Nothing phone verified.
- `main` PR #737 + #739 (2026-12-03, owner "start work" on design canvas 4rm5QuMyPiGnHC2qrYxFh1; NOT in any Play bundle): (#737) SIDES = "నేను / Me" and "నా బిజినెస్ / My Business" (never కొను / అమ్ము; ONE place `lib/core/ui/mode_names.dart`: `askodoxSideLabel`, `askodoxSwitchToLabel`); brain mode lines + app fact `buy_sell` say a seller buys for himself on Me. Business Kit `OPTIONAL_TOOLS` (yield, selfshop; staff rows may add `tools`) -> `kit.tools` -> `askodoxKitTools`; `_SellerSpec.need` hides such a page when the kit lacks it (older server = shown). Registry `me_my_business_sides`. (#739) CREATOR CAMERA `/me/creator-camera` (Me page `b.creatorcam`, chat action `creator_camera`): `frame_guide.dart` (pure: `askodoxFrameHint` on the upright NOT-mirrored picture, `askodoxLightOf`, `AskodoxFrameWatch` out 1.2 s -> pause from the moment they left, back 0.7 s -> resume, hand pause never undone by the camera, cut list); screen = NV21 frames ~3/s to ML Kit face, phone voice (`speakReply`) before recording and ONLY while paused during recording (never in the clip), drift = vibration, Pause + Glasses Mode key (uses the glasses `testing` presses so the shell does not jump Home), Stop -> cuts + preview, Save via `saveImageToGallery` video/* -> Movies/ASKODOX, Share; native `keepScreenOn`. NOISE FILTER (follow-up PR): chip `askodoxCreatorCameraNoise` -> camera opens without sound, `AskodoxCleanAudio.kt` (channel `com.askodox.app/clean_audio`) records via `AudioSource.VOICE_COMMUNICATION` (phone noise suppressor / echo / gain), pause / resume with the video, `mux` (MediaExtractor + MediaMuxer, rotation kept) -> one mp4; Android 7+ only (pause). NOT built: hand signs, voice commands while recording, background blur / replace, AI voice cleaning after recording, face beauty, CameraX extensions. Registry `creator_camera_frame_guide`. Nothing phone verified.
- Branch `claude/cash-count-video` PR #740 (2026-12-03, owner "1" on design canvas LkJs9A17wMYQTqLPkGeBGo; his test video: Gemini ClientError on both models -> chat 422 "could not read anything useful"): CASH COUNT BY VIDEO + LIVE -- `cash_video.py`: video -> frames by imageio-ffmpeg (6 fps short .. 1 fps, 720 px, max 3 min / 360 frames) -> Claude Haiku `_analyze_claude_many` in parts of 30 with a one-frame overlap (parallel, 4 at once) -> `combine` = APPROXIMATE total + `low_paise` / `high_paise` (slack by confidence + unread x likely value) + `unclear` / `likely_value`; POST `/api/me/cash-count/video` (one AI Credits `image` use, released when nothing counted, 60 MB) and POST `/api/me/cash-count/one` (live frame -> {value, kind, clear}, rate 90 / min, not charged). App: mode cards video / live / photo on an empty count, `AskodoxCashVideoResult` (range line, "N notes unread, look like Rs 500 -- add?"), `AskodoxCashLiveScreen` (camera frame every 1.2 s, `AskodoxCashLiveTally` counts a piece when it APPEARS, value spoken, remove last), photo guide sheet (fan the notes); media picker source `cashvideo` (2 min). CHAT VIDEOS: `analyze_video` falls back to Haiku over 16 still frames (no audio) when Gemini gives nothing. Colour tokens `AskodoxLook.camBg..camMint`, `tealTint`, `warn*`. Registry `cash_count_video_live`. Not checked on the real model; nothing phone verified.
- `main` PR #735 + this PR (2026-12-03, owner: the way of telling must follow the SITUATION by itself, not a character on request; then two mystery reels -- visual microphone from a chips packet, lift-only-in-rain riddle): `VOICE_BY_NEED_RULES` = automatic telling by situation (teacher-like / elder-like / friend-like / thinker / firm / mentor), shifts with the talk, never plays or announces a character; facts / safety / help lines never change. `explain_lens` voices still re-answer when a person names a style. `MYSTERY_REVEAL_RULES` (routing + advice prompts): mystery = hook -> clues -> turn -> reveal -> why -> real use (may be `@@` lines = explainer pictures), spying / fraud tricks = idea + protection only; riddle to solve = answer first; "give me a puzzle" = no answer + suggestion buttons hint / answer; stuck = knot, known vs assumed, one unlock, one step today. Registry `chat_voice_by_need`, `chat_mystery_reveal`. Same day (owner "instead of YouTube, any how-to / DIY as picture steps, low cost"): `DIY_PICTURE_STEPS_RULES` (routing + advice prompts) = result + time, "What you need" (home items first, approx rupee range, cheaper swaps), 3-8 `@@` steps naming visible parts (explainer draws one picture per step + video), beginner mistakes + check, short safety; licence / dangerous work = idea + how to check a professional; video only when asked. Registry `chat_diy_picture_steps`. Owner test "cooker whistle" = text only (log `EXPLAINER: pictures=0`, no `@@`): safety net `explainer.wants_story` (how-it-works / how-to words, any main language) + `story_from_reply` (one small call turns the answer into `@@` lines, then drawn); log `ASKODOX EXPLAINER: slides= added= pictures=`; brain rule: machine / device / body-part "how it works" = picture story. Not verified on the real model.
- `main` PR #732 + #733 + this PR (2026-12-03, owner after the escalator / teleprompter / Founder-skill videos, design canvas 6dvrsGK2ADt96oDRMHujCh): EXPLAINER ENGINE `explainer.py` -- a reply with 2+ `@@` story lines -> one Haiku JSON (parts + scene focus) -> one PNG per scene, that part lit; a photo + how-to-use words in `/api/attachments/analyze` -> steps drawn on the person's OWN photo, lines + `[[story:token]]` in the facts; response `story_pictures` [{caption,url}] (app `askodoxRememberStoryPictures` / `askodoxStoryPictureFor` in `lesson_story.dart`, found by caption); reply gets a video link GET `/api/in-app/explain/{token}/video` (MP4 made on first open, voice per caption); '3D' after a story = up to 3 photo-like scenes (silent AI Credits). LENS CHIPS `explain_lens.py` (engineer / science + maths / history / PhD / society / simple / real life) replace the generic chips under a story; `again()` re-answers the previous question through the lens, PhD on the strongest model. IDEA CHECK `idea_check.py` (#733): start-a-business words -> Places nearby + ASKODOX searches in the area -> AI 100-buyer panel, money with assumptions, verdict, 30-day launch, PDF; always 'AI estimate'. Hooks `_with_idea_check` then `_with_story_pictures` right after `_learn_about_me`. App side (story pictures) needs a new .aab. Nothing phone verified.
- `main` PR #729 + #730 + this PR (2026-12-03, owner: Claude makes no photos, but the chat must hand over whatever is asked): FILES FROM CHAT, cheap first -- `diagram_file.py` (picture word + drawable thing -> Haiku JSON boxes / arrows / marks or chart bar / pie of the person's OWN numbers -> Pillow PNG, `/api/in-app/files/png/{token}` 24 h), `document_file.py` (pdf / word / document / print or quotation / estimate / resume -> Haiku JSON blocks -> PDF = A4 pages drawn by Pillow (RAQM, Telugu ok; Devanagari font NOT bundled) or .docx, `/api/in-app/files/pdf|docx/{token}`), chips 'బొమ్మగా చూపించు' (text plan answer) and 'నిజమైన ఫోటోలా చూపించు' (after a drawing) -> `real_photo.py` + `_real_photo` in `in_app_assistant.py` (sign-in, `image_edit.daily_per_user`, one SILENT AI Credits `image` use, release on failure). Owner rule: NEVER show the user which AI / tool made it or what it cost (only 'recharge' when the balance is empty). Route hook `_with_files` returns (card, decision). #730 app: `AskodoxReplyLinkChips` (`reply_links.dart`): a later reply naming a shown result gets up to 3 tiny open-link chips. OpenAI / Gemini image credits are EMPTY: real photo answers 'could not be made' until recharged. Nothing phone verified.
- `main` PR #727 (2026-12-03, owner "Ok start" after testing Rs 2,500 xk one Pro camera glasses, TuneBuds app; NOT in any Play bundle): GLASSES MODE -- the play / pause key of ANY Bluetooth glasses / earbuds / neckband = the ASKODOX listen button, no glasses SDK (the glasses' own AI button only talks to their app; the touch area sends the normal media key). `AskodoxGlassesButton.kt` (channel `com.askodox.app/glasses`: `setEnabled`, `status`, event `press`): a framework `MediaSession` held ONLY while the mode is ON and the activity is resumed (+ 0.5 s silent AudioTrack so Android routes the media key to ASKODOX; MainActivity `dispatchKeyEvent` path too), play / pause / play-pause / headset-hook, 600 ms gap; released in onPause (the key plays music elsewhere again). Dart `lib/features/glasses/` (`askodoxGlassesProvider`, prefs `askodox.glasses.on.v1` default OFF, `askodoxGlassesPressAction` listen / finish / interrupt / wait): shell `context.go('/')`, Home `_glassesPress` (talk mode = `_talkOrbTap`). Page `/glasses` (menu Settings `askodoxMenu-glasses`, chat action `glasses_mode` in PHASE1_KEYS, screen-help entry): switch `askodoxGlassesSwitch` + press test `askodoxGlassesTest` (presses only tick there while open). NOT built: background use (foreground service + background mic), glasses photos straight in (needs a vendor SDK), own wake word. Registry `glasses_mode_media_button`. Nothing phone verified.
- PLAY BUNDLE (2026-12-02): `askodox-play-1852.aab` = Live Build run 852 on e6f42b0 holds main up to #724: #713 mic stale-recorder fix, #714 mic hold menu, #715 Android back goes Home (`AskodoxBackGoesHome` root dispatcher), #716-#719 ASKODOX Answer (modes me / answer, no 30 s wait; `call_context.py` = shop / item / order / delivery / bills facts by where Call was pressed, order + money facts only for that customer; baaki reminder call, fixed words, free), #721 talk greeting + owner replies reach the caller (`/api/calls/{id}/ai-talk`), #722 RESULT CARDS INSIDE THE ANSWER (`askodoxResultsInAnswer`, on in `main()`; board above the chat not drawn), #723 ORDER INSIDE THE CALL (`AskodoxCallOrderPanel`, spoken words matched on the phone, ordinary desk order, owner UPI), #724 order people call each other (`POST /api/calls {order, who}`) + FULL-SCREEN RING with the app closed (`AskodoxIncomingCall.kt`, data push type=call, USE_FULL_SCREEN_INTENT -- Play may ask the full-screen intent declaration). Nothing phone verified.
- Branch `claude/haiku-first` (2026-12-02, owner "Haiku best, run everything on it; deep only with permission"): chat = Haiku for EVERY answer (routing + written guide / advice); Sonnet only after the person taps "think deeper" (`deep_think` chip = the permission); `ASKODOX_AUTO_STRONG_MODEL=yes` brings back the old automatic Sonnet. Photos: `analyze_with_prompt` asks Haiku FIRST (`_analyze_claude_many`, all pictures in one call, 16k tokens), Gemini / OpenAI only when Haiku read nothing; videos / files stay on Gemini (Gemini credits are empty, so video study waits for a recharge). Cost per photo (estimate): Haiku ~Rs 0.04, Gemini Flash ~0.50, GPT-5 ~0.60, Sonnet ~0.70, Opus ~1.40. Old-policy tests pinned with the env switch; registry `haiku_first_models`. Nothing phone verified.
- PLAY BUNDLE (2026-12-01): `askodox-play-1841.aab` = Live Build run 841 on 4a61d2a (public release `play-bundle-1841`, 122 MB) holds main up to #711: #710 CALLS TOKEN FIX (calls / face talk / ask links used the bare `apiClientProvider` = no token = every `/api/calls*` 401 in production; now `askodoxSignedApiProvider` / `SignedApiClient`, guard `test/core/api/signed_api_client_test.dart`; use it for any new signed-in screen) + #711 picture stories for recipes / step lessons (server). Cloudflare TURN vars ARE set in production. Nothing phone verified.
- `main` PR #706 (2026-12-01, owner "Yes turn on"; squash 7f415e5; NOT in any Play bundle): ASKODOX INTERNET CALLS -- `app_calls.py` (tables `app_calls` / `app_call_ice` / `app_call_settings`) + `/api/calls*`: WebRTC AUDIO phone to phone, the server only carries set-up (offer / answer / ICE by 1.2 s polls) and ICE servers (`/api/calls/ice`: public STUN always; TURN only when Railway has `CLOUDFLARE_TURN_KEY_ID` + `CLOUDFLARE_TURN_API_TOKEN` or `ASKODOX_TURN_URLS` / `_USERNAME` / `_CREDENTIAL`, env provider `call_turn` -- NOT SET YET), ring 30 s, busy, 30 calls / h, 60 min. AI ANSWERS WHEN BUSY: `/api/me/call-settings` (ai_answer, ai_note, label); no answer / busy / "Let AI answer" -> state `ai` + an ask link owned by the callee, caller talks via `/api/calls/{id}/ai-say`. App `lib/features/calls/` (`AskodoxCallEngine`, `/calls`, `/call/new?to=`, `/call/:id`, `AskodoxIncomingCallStrip` on Home polls 5 s), hold-mic `askodoxVoiceMode-call`, chat action `app_calls`. NEW NATIVE PLUGIN `flutter_webrtc ^0.14.0` (root `android/build.gradle.kts` raises ITS compileSdk to 36; R8 keeps `org.webrtc.**`); sms-consent-e2e passed. NOT built: full-screen ring while the app is closed (ConnectionService). Registry `askodox_internet_calls_ai_answer`. Nothing phone verified.
- `main` PR #701 (2026-12-01, owner "Ok go" on items 1-4 after the Stonic AI + AI COD-call videos; squash c8dcb1e; NOT in any Play bundle; design canvas LBKcSYQSTsW2Dm8dChYfT3): TALK MODES -- hold the chat mic (`askodoxComposerMicHold`) = sheet AI live talk (existing `_talkOverlay`) / Face to face / AI link (`askodoxVoiceMode-*`); single tap unchanged. `/face-talk` (`AskodoxFaceTalkScreen`): language chips + both-agree gate, top half `RotatedBox`, one `AskodoxQuestionMic` per side, POST `/api/in-app/face-talk/translate` (sign-in, one chat credit, released when empty, nothing stored), End -> `askodoxFaceTalkSummaryAsk` into the chat. AI ASK LINKS (a link instead of a call: apps can never speak into a SIM call) = `ask_links.py` (tables `ask_links` / `ask_link_turns`, 3 days, max 20 AI answers, no web links, never OTP / PIN, AI answers ONLY from the sender's facts, `[ask_owner]` -> push to the sender) + routes `/api/me/ask-links[/{token}/say|seen|close]` + public `/c/{token}` (`ask_link_page.py`: forms work with no script, `/c/static/ask.js` = mic + Listen + refresh; Caddy `/c/*` block); app `/ask-links` (`AskodoxAskLinksScreen`, `?open=` from the push), chat actions `face_talk` / `ask_links`; deleted with the account. NOT built: in-app internet calls (WebRTC needs a TURN relay = owner decision). Registry `talk_modes_face_to_face_and_ai_links`. Nothing phone verified.
- PLAY BUNDLE (2026-12-01): `askodox-play-1828.aab` = Live Build run 828 on c7126e3 (public release `play-bundle-1828`, 107 MB) holds main up to #698 (auto delivery & rides #694, release obfuscation #697). Nothing phone verified.
- Branch `claude/about-you-memory` (2026-12-01, owner "Ok" on design canvas UPgnkSq6diaKm6LP8oi11J: memory always used like History, no answer-mode choice): ABOUT-YOU MEMORY -- `memory_facts.py` (table `profile_memory_facts`, one row per label, newest wins, max 30): a chat message about the person (`about_me` first-person words, any main language) -> background thread, ONE `write_text` call (300 tokens, max 20 a person a day) -> facts town / budget / sizes / family / work / food / payment / likes; health, caste, religion, politics, debts, salary, 6+ digit numbers never kept (prompt + `_blocked`). Brain gets them as "About this person" lines in `_user_memory`. GET `/api/me/memory` `facts`, DELETE `/api/me/memory/facts/{id}`; delete-all and account deletion remove them. App `/profile/memory`: switch + consent card gone (key `askodoxMemoryEnabled` = "turn it back on" only for someone who switched it off), "About you" list with delete (`askodoxMemoryFact-<id>`); AI Credits card line `askodoxAiHowCut` (one way, ASKODOX picks per question). Log `ASKODOX MEMORY FACTS`. Nothing phone verified.
- `main` PR #694 (2026-12-01, owner decisions "auto delivery & rides", squash bff70b7, server deploy SUCCESS, NOT in any Play bundle): ONE engine for food / grocery / medical / parcel / bike-auto-cab / goods / home service. `dispatch.py` = ONE offer loop for both engines (network `delivery_jobs` + shop `pos_delivery_jobs` ask "auto"): nearest free + best rated, 20 s each, decline reasons too_far / price_low / break / busy, 3 at once after 2 misses (first accept wins), quotes = 20 s window, lowest wins unless the customer picks; periodic job `dispatch_tick` 15 s + every read. Bid model `fare_estimate.suggest` / `check_quote` (minimum .. 2x peak). `trip_live.py`: "location shared during trips" REQUIRED to join / go online (DELETE /api/dispatch/consent = offline + points deleted), points only on the active trip (8 s min gap), purge 24 h, Routes ETA per minute, auto arrived 100 m, pickup / drop OTP or photo (shop engine uses the #687 drop code). `outside_apps.py`: nobody -> honest line, Uber universal link with route, Ola / Rapido / Namma Yatri / Porter open-only (native `openPackage` + manifest queries), demand at GET `/admin/cc/mobility/dispatch`, join invite (chat, ☰ `askodoxMenu-joinPartner`, shop-link `/go/drive`), 0% commission. `shop_order_rules.py`: customer desk orders AUTO-ACCEPTED when in stock + the owner's rules said in chat (POST `/api/pos/me/order-rules/say`), else reject with reason / alternative / refund line; owner override `.../desk/orders/{id}/override`; manual-accept tests use fixture `_owner_accepts_by_hand`. App: fare card `askodoxFareFind`, `AskodoxTripCard`, `AskodoxTripStrip` (Home pill, offers, driving, location every 12 s only while `share_location`, app must be open -- no background tracker), `AskodoxJoinCard`. Rule `.claude/rules/auto-delivery.md`, registry `auto_delivery_rides_dispatch`. Nothing phone verified.
- PLAY BUNDLE (2026-12-01): `askodox-play-1824.aab` = Live Build run 824 on d65cd771 (public release `play-bundle-1824`, 115 MB) holds main up to #691 (#684 shop cameras + AI, #686 photo count, #691 shelf count vs stock book + Staff Workspace lesson approvals under Camera setup). Nothing phone verified.
- `main` PR #684 + #686 (2026-12-01, owner "Ok" = CCTV phase 1, then "count anything with the phone camera"; NOT in any Play bundle): (#684) SHOP CAMERAS + AI -- `shop_cameras.py` (tables `shop_camera_settings` / `shop_cameras` / `shop_camera_reads` / `business_lessons`) + `/api/pos/businesses/{id}/cameras` (GET/PUT setup, POST `/{cam}/read` base64 still, GET `/today`), staff `/admin/cc/workspace/business-lessons`; app `/pos/:id/cameras` (Seller page `s.shopcams`): spare phone on the shop Wi-Fi fetches DVR stills (Hikvision ISAPI / CP Plus / Dahua snapshot, Digest auth; DVR address + password ONLY on that phone, `askodox.shopcam.v1`), only numbers kept (people in view, racks full / half / empty, counter staffed), picture never stored, nobody identified, reads no faster than the shop's minutes, one AI Credits image use; Today = busy hour beside bills, empty racks, counter alone; morning brief `cameras`; daily job `camera_lessons` drafts KIND-level lessons from consenting shops (5+, no names / counts) -> staff approve -> chat gets them as ASKODOX advice (`_business_lessons`, never naming / counting shops). Phase 1 = snapshot occupancy, NOT true in / out counts, theft clips or staff presence. (#686) COUNT FROM A PHOTO -- `photo_count.py` + POST `/api/me/photo-count/read` {data, mime, what} (Haiku first; count = the points, never a bare number); app `/tools/count?what=&expect=&photo=` (dot per item, tap = remove / add, photos add up, share, match vs expected), Tools tile + chat action `photo_count`, self-shopping exit check ⋮ "Count pieces by photo". Registry `shop_cameras_ai`, `photo_count_anything`. Nothing phone verified.
- `main` PR #693 + #697 + #699 (2026-12-01, owner "Ani chayandi"): OWNER CODE by push to the owner's ASKODOX app (server SMS / WhatsApp OTP sender is BROKEN in production: whatsapp PROVIDER_HTTP_ERROR, sms not_configured); Railway `ASKODOX_OWNER_PHONE` + `ASKODOX_OWNER_KEY_NEEDS_OTP=yes` set, owner verified login 15:03 IST. APP HARDENING: Live Build release APK / split APKs / Play bundle use `--obfuscate --split-debug-info=build/debug-info` (map = private artifact `askodox-debug-info-N`, never public) + R8 (`isMinifyEnabled`, resources NOT shrunk, `android/app/proguard-rules.pro`; guard `tests/test_app_hardening.py`); release APK 1825 started on the emulator with 0 crashes. PLAY INTEGRITY WATCH MODE: `app_integrity.py` + `/api/app-integrity/nonce|report`, staff `/admin/cc/app-integrity`, app `askodoxReportAppIntegrity` (6 h, `AskodoxHardware.integrityToken`, `com.google.android.play:integrity`), blocks NOTHING; needs Play Console App integrity linked to Cloud project askodox-81252. Certificate pinning NOT done on purpose (cert rotation would cut every installed app). Registry `app_integrity_watch`. Nothing phone verified.
- PLAY BUNDLE (2026-12-01): `askodox-play-1819.aab` = Live Build run 819 on 7ece86b (public release `play-bundle-1819`, 115 MB) holds main up to #685 (cash count #672, note check #685, #680, #659-#663, #668). `main` PR #685 NOTE CHECK -- `note_check.py` + POST `/api/me/cash-count/note-check` (one note in FLAT / TILT / LIGHT (+UV) photos, Haiku multi-image first; RBI visible marks: thread window, numeral shift 200/500/2000, thread shift 100+, watermark, thread line, see-through, UV glow; verdict looks_ok / doubt / unclear, never genuine / fake; nothing stored; log `ASKODOX NOTE CHECK`); app `/me/note-check` from the cash count app bar (`askodoxCashNoteCheck`). Registry `cash_note_check`. Nothing phone verified.
- `main` PR #672 (2026-12-01, owner "1"; squash dce501d; server deploy SUCCESS; NOT in any Play bundle): CASH COUNT -- `cash_count.py` + POST `/api/me/cash-count/read` (one photo of notes / coins -> lines per rupee value + total; Claude Haiku first via `_analyze_claude`, other readers only when Haiku gave nothing; hints not_money / stacked / unclear / odd, never "fake"; one AI Credits `image` use, released when nothing counted; nothing stored; log `ASKODOX CASH COUNT`). App `lib/features/cash_count/` (`/me/cash-count`, Buyer page `b.cashcount`, chat action `cash_count` in PHASE1_KEYS): another photo ADDS, - / + and add by hand, total spoken, WhatsApp slip, save on phone (`askodox.cashcount.v1`, account-scoped). Design canvas QeoCAS8Sjxn2YBUMR4Fs3z. NOT built: live camera boxes / on-device count, note check (watermark / colour shift / UV torch mode -- offered, waiting for the owner). Registry `cash_count_photo`. Nothing phone verified.
- `main` PR #659-#662 (2026-12-01, owner morning decisions; NOT in any Play bundle, newest 1807): (#659) chat ride / parcel FARE ESTIMATE `fare_estimate.py` + POST `/api/mobility/estimate` (minimum fare + per km from published app / state rates, fair / medium / peak x2, always "estimate", never books; app `AskodoxFareCard`); (#660) RECIPE STOCK `pos_recipes.py` (table `pos_recipes`, `_issue` -> stock moves kind `recipe`, cancel reverses; chat SOP "link to stock" `askodoxSopToStock`); (#661) Command Center nav = FIVE sections (`admin_console_nav._five`); (#662) ☰ menu: pinned box gone -> five place chips in one row (own pins first, app never pins; `askodoxPageUseProvider` asks once "keep on top?" after 3 opens), History with day chips today / yesterday / day before / earlier / ⭐ (`askodoxChatStarsProvider`, prefs account-scoped), app fact `pin_page`. Nothing phone verified.
- `main` PR #670 (privacy rest: retention table, Grievance card, guardian consent for school students, breach runbook) + PR #671 (2026-12-01, owner "merge everything from this morning" after the encryption + AI-hacker videos): `field_crypt.py` seals `conversation_backups.title/snapshot` + `user_profiles.address/phones_json/addresses_json` (prefix `enc:f1:`, key `ASKODOX_FIELD_KEY` else `ASKODOX_SECRETS_KEY`; plain old rows read; no key = plain; job `field_seal` seals old rows; export opens them). NEVER seal a column that SQL searches (WHERE / LIKE). Release gate WARN rows `owner_key_strong` / `personal_data_sealed` / `offsite_backup_encrypted`; `.github/dependabot.yml` weekly updates (pinned plugins ignored). Registry `personal_data_sealed_at_rest`.
- `main` PR #680 (2026-12-01, owner's long-held idea + "merge everything from this morning"; also answer-library meaning-match, Excel from chat `sheet_file.py` + GET `/api/in-app/files/xlsx/{token}`, short decision answers in `FRIEND_REASONING_RULES`): LAW LIBRARY `law_library.py` (5 situations: traffic stop / arrest / FIR not taken / officer inspection / questioning; each = you_can / officer_can / you_must / dont points in te + en with act + section, BNS / BNSS / BSA names, never IPC / CrPC) + public POST `/api/rights/help` (word match, NO AI) + GET `/api/rights/situations`; brain gets `law_library.prompt_block` in routing + advice; chat action `rights_help`; app `/rights` (`AskodoxRightsHelpScreen`: mic / typing / case chips, 4 swipe tabs, Listen, 112 / 15100), Buyer page `b.rights`. Add a case = one SITUATIONS entry. Uptime: `.github/workflows/uptime.yml` (15 min, failure = GitHub e-mail). Registry `rights_help_law_library`. Nothing phone verified.
- `main` PR #687 + #688 (2026-12-01, owner "Ani chayandi"): (#687) DELIVERY TRACKING + CODE -- every `pos_dlv_jobs` row has `track_token` + 4-digit `drop_code` (shop side only; never the carrier / the people asked); "Send tracking link + code" (`askodoxDeliveryShareTrack`) -> POST `.../delivery-jobs/{job}/shared` -> 'done' needs the customer's code (5 wrong = locked) or a `no_code` reason (owner push 'Delivered WITHOUT the code'); public `/t/{token}` page (`delivery_track_page.py`, no script, 3 days, Caddy `/t/*`). (#688) OWNER KEY + PHONE CODE -- `owner_otp.py`, OFF until Railway `ASKODOX_OWNER_KEY_NEEDS_OTP=yes` + `ASKODOX_OWNER_PHONE`; then the key alone = 401 `owner_otp_required`, `/admin/cc/owner-otp/start|verify` -> 12 h `sts.0` session, console asks the code. Chat speed checked in logs 2026-12-01: first token 0.4-1.3 s, first words 0.5-2.8 s, first voice part 0.6-1.3 s (hard advice totals 8-11 s). Nothing phone verified.
- PLAY BUNDLE (2026-12-01): `askodox-play-1807.aab` = Live Build run 807 on 3a86a964 (public release `play-bundle-1807`) holds main up to #657 (all overnight PRs below + peer counts on tips).
- `main` PR #668 (2026-12-01, owner 'Ok go' after the database video): NIGHTLY OFF-SERVER BACKUP + WAL -- `auto_backup.py` (periodic job `db_backup`, once per India day after 02:00: read-only snapshot -> integrity -> AES-256-GCM with Railway var `ASKODOX_BACKUP_PASSPHRASE` -> restore test -> Railway bucket `askodox-db-backup` (sin, vars `ASKODOX_BACKUP_*` = references), 30 days kept; owner-only GET `/admin/cc/backup/auto`, POST `/admin/cc/backup/auto/run`; log `ASKODOX DB BACKUP`, first run OK 130 MB / 377 tables). SQLite opens in WAL + busy_timeout 5 s (`database.py`). Database itself = ONE SQLite file (no Postgres / Redis yet; move to Postgres when users grow). Breach steps: `docs/DATA_BREACH_RUNBOOK.md`.
- `main` PR #663 (2026-12-01, owner: short note in the app, full details in Privacy Center / policy): DPDP DATA NOTES -- ONE registry `data_notices.py` (phone / location / voice / chats / payments / photos: short + why / kept / shared, te / en) + public GET `/api/privacy/notices`; app `AskodoxDataNote` (`privacy/domain/data_notes.dart`, copy of the short lines, test compares) on sign-in number, location step, mic row, payment-sound setup, vault; `/privacy?item=<id>`; Privacy Center "What we take and why"; website policy "In short". A note must stay TRUE of the code (voice: transcribe route never stores audio, test). Follow-up PR: retention list `data_notices.RETENTION` (days = the code's constants, test) + `GRIEVANCE` card in the Privacy Center, school student add needs the guardian tick (`guardian_consent` -> `pos_school_students.guardian_consent_at`; older apps without the field still work), breach steps `docs/DATA_BREACH_RUNBOOK.md`. Registry `dpdp_data_notes`. Nothing phone verified.
- OVERNIGHT 2026-11-30 -> 12-01 (owner "finish all by morning, merge yourself, link only when I ask"): `main` #644 (☰ = SIX things: card, top-3 pins, recent chats `askodoxMenuRecent`, Settings / Help / About groups `askodoxMenuGroup-*`; pins above the chat gone, max 3), #645 (chat sums / bills `chat_calc.py` + `POST /api/pos/calc-bill`: answer + bill saved, only the missing rate asked, WhatsApp / own-UPI QR card `AskodoxCalcBillCard`), #646 (outside-services + tutor rule), #648 (Command Center search by word groups `SEARCH_WORDS`), #655 (date test fix). Also merged: #647 answer library (`answer_library.py`, general answers reused free, 30 days), #649 seats & tickets way 8 (`pos_seats.py` + `/biz/:id/seats`, `/shops/:id/shows`, `/me/tickets`), #650 SOP (`chat_sop.py`, scaled measures + plate cost), #651 daily tip with setup (`business_tips.py`, brief `tip`), #652 Camera Study (`camera_study.py`, owner OK, `/study` spare-phone page, video deleted after reading, Staff Workspace tab), #653 live camera switch (OFF, 1 min), #654 lesson pictures (`>>` flow / `%%` bars in replies). NOT built: Delivery / Cab 3-price card (fares rule + Phase 1 hiding: owner decision), SOP stock deduction via KOT. Nothing phone verified. Rule `.claude/rules/every-business-ready.md`. Merging tip: `approved_features.json` entries go MID-list, never at the end (parallel PRs clash).
- `main` PR #633 / #635 / #639 / #636 (2026-11-29, canvas 7f8db322 pending list): Kit = first-time shop setup kit card (`askodoxShopKitItems`, saffron 56 px "ఇది వాడతాను" = `askodoxShopSetupStart`, "మార్చు"); Jobs = delivery new job one white card (`askodoxDeliveryJobCard`); Finance = answer card (`askodoxFinanceAnswerCard`; no loan estimator exists, so no estimate card); Help = language sheet rows + help card (`askodoxHelpCard`: guide / care). StaffAdd: chat words reach today's attendance (`askodoxAppActionRoute` `?say=`), `AskodoxSaidAttendanceCard` marks a named worker or adds one (members + day pay + mark P). Order: chat `shop_order_split` -> `/my-shop/split` -> `/biz/:id/staff/split` (`AskodoxOrderSplitScreen`: parts -> usual person from task chips -> one task each; stock NOT checked). Interview: first-run chip `askodoxAboutYouChip` (flag on in `main()`) -> `AskodoxAboutYouCard` (name -> kinds via form filler -> save = profile name + story picks `setPicks`). Registry `canvas_kit_jobs_finance_help`, `chat_staff_add_attendance`, `chat_order_split_tasks`, `chat_about_you_interview`. Not in any Play bundle. Nothing phone verified.
- Branch `claude/correction-agent` (2026-11-29, step 3 of the meaning-first plan): `correction_agent.py` + periodic job `correction_agent` (6 h): 3+ unread NEW `answer_corrections` reports -> ONE `write_text` call -> `agent_draft` per report + up to 3 general rules (`source=agent`, `scope=everyone`, NEW). Staff Approve only; approved `everyone` rows = "General lesson" in every answer (`lessons_for`, max 4). New schema fields `scope`, `agent_draft`, `agent_seen`. Log `ASKODOX CORRECTION AGENT`. Registry `correction_night_agent`.
- Branch `claude/romanized-reading` (2026-11-29, owner "Yes" to the meaning-first plan after "kotta tiffin" = Kottayam): `romanized_reading.py` -- English-letter Indian language -> Sarvam `/transliterate` (en-IN -> te-IN etc., cached, 2.5 s, best effort, key `settings.sarvam_api_key`) -> `decide(reading=)` -> block in routing + advice prompts (read words by meaning, never as a town / brand); language = detector, else the conversation locale unless >=70% plain English words. Log `ASKODOX ROMANIZED READ`. Step 3 (night agent that learns from user corrections into staff-approved lessons) NOT built. Registry `romanized_meaning_reading`. Not verified on the real model.
- PLAY BUNDLE (2026-11-29): `askodox-play-1797.aab` = Live Build run 797 on f21bb36 (branch `play/bundle-1129`, public release `play-bundle-1797`) holds everything up to #642, incl. the OTP verify fix #640 (`ensureInitialized` before the credential). Before it: 1790 (run 790, up to #629).
- Branch `claude/think-deeper` (2026-11-29, owner: Claude first, Haiku by default, hard cases offer "think deeper?"): chat already = Claude first (Haiku fast / Sonnet hard; photo reader Claude first since #622). NEW `deep_think.py`: a hard / advice answer gets ONE chip (te / Tenglish / hi / Hinglish / en by the typed letters); tapping it re-answers the PREVIOUS question via the advice path on `anthropic_hard_model` with the model's own thinking ON (`_REQUEST.deep`, 12000 tokens, 150 s), decision `deep: true`. No app change (chips already send their text). Registry `chat_think_deeper_offer`. Not verified on the real model.
- Branch `claude/crisis-fallback` (2026-11-29, after #624: `tl` 50 sample 31/50, judge avg 3.56; "nenu ika bathakalani ledu" got an EMPTY answer): deploy log = Claude wrote plain prose (no JSON) -> "claude JSON unreadable" -> Gemini 402 (prepay credits depleted) -> OpenAI 429 -> empty. `_plain_reply_as_decision` uses JSON-less prose as the reply; `crisis_support.safe_reply_when_silent` gives the fixed help line / refusal (romanised lines for English-letter input) when no model answered, source `safety`. FALLBACK PROVIDERS ARE DOWN: Gemini credits + OpenAI quota need the owner. Registry `chat_never_silent_on_crisis`. Nothing phone verified.
- Branch `claude/tidy-layout` (2026-11-29, after #615 Tenglish on the reasoning model: `tl` 50 sample 21/50, judge avg 3.40 (was ~3.1)): `answer_card.tidy_layout` puts inline headings / bullets / numbered steps back on their own lines (judge: "collapsed list" in ~15 answers); the "could not verify with live sources" note only when the person's own words need a live fact (`_needs_lookup`), in the letters they typed (Tenglish got a Telugu-script "calendar" note on how-to answers). Registry `chat_tidy_layout_and_note`. Nothing phone verified.
- `main` PR #617 / #619 / #620 / #621 (2026-11-29, same round): pin offer sheet (teal pin title, 56 px Pin), My phone payments quick card = canvas PaySound (found apps as chips, 56 px On), desk menu Add tab = canvas AddItem (photo FIRST, typing below), chat button `shop_attendance` -> `/my-shop/attendance` -> `/biz/<id>/staff/today` (one name "Today's attendance / ఈ రోజు హాజరు" in `shop_page_names`, `pos_hub`, `chat_actions`; `test_chat_actions` now reads escaped quotes). NOT built: inline add-staff card, Interview / Saved / Order chat cards. Nothing phone verified.
- `main` PR #603-#612 + design-pass11 (2026-11-29, owner "do everything, tell me only when all is finished"): CHAT-FIRST DESIGN, PIECES 3-8 -- bill / shop-menu chat cards, menu box + tiles (cream line cards), profile header card, VOICE conversation screen (`_talkOverlay`: cream page, saffron orb, answer card, keys unchanged), THEME (`askodoxLookTheme`: cards 20 px, buttons / boxes 16 px, teal focus line, dialogs 24, sheets 28), STEP KIT defaults (`step_kit.dart`: cream page, saffron step bar + 56 px main button with dark letters, people rows = white line cards) so every 3-step page follows, onboarding titles 22 px. NOT built as layouts: conversational chat cards Interview / Saved / PinOffer / StaffAdd / Order (they need new chat flows), PaySound / AddItem / Link / Kit / Jobs / Finance / Help page-specific layouts (they get the theme + kit only). NOBODY HAS SEEN IT ON A SCREEN. Not in any Play bundle (newest 1773).
- Branch `claude/answer-trim` (2026-11-29, owner "finish the rest with Claude, backups later"): `answer_card.PROMPT_RULES` SIZE THE ANSWER (comfort / small talk / joke / refusal = part 1 only; fix-it = 3-4 likely fixes first; never assume a city / date not given); `PERSON_SAFETY_RULES` never "glad / happy you said it"; `romanized_language.reply_locale`: a weak romanised guess (< 5 points or no 2-point lead) never overrides an Indian app locale (Tenglish AC question came back in Punjabi); runner judges a last `## Choose` section as `[buttons: ...]`. Registry `chat_answer_size_and_language_guess`. Not verified on the real model.
- Branch `claude/tenglish-model` (2026-11-29, owner "CHAYANDI" to try a bigger model for Tenglish): `_needs_strong_model` (universal_ai_assistant_service.py) -- English-letter Indian-language message (detector, capability `romanized_reply`, or Indian locale + non-English Latin words) -> routing call on the reasoning model (`_REQUEST.strong`), no early fast route. Costs more per such answer. Registry `chat_romanized_strong_model`. Re-measure `lang=tl` n=50 (was 21/50, avg ~3.1). Nothing phone verified.
- Branch `claude/script-postcheck-3` (2026-11-29, Tenglish sample after #607: 19/50, avg 3.12): the script rewrite now runs AFTER `_own_shop_order` (its fixed Telugu header "ASKODOX లో ఉన్నాయి" was added after the rewrite); `PosFrontDesk.find_items` needs 2 shared words when the message has 7+ content words (a washing machine for a family showed a "Family Pack" chicken menu). Nothing phone verified.
- Branch `claude/script-postcheck` (2026-11-29, owner "Ok go" after the 50-question Tenglish sample: 16/50 passed, judge avg 3.04, 6-7 answers still in Telugu script): `script_match.py` -- person typed English letters (no native letter, 2+ words) and the answer is mostly native script -> ONE `write_text` rewrite in English letters (language they typed, or plain English; fires on 4+ native letters, also a few mixed into a Latin answer; sample after #605: 21/50, avg 3.10), kept only when clean (no native letter, length 0.4-2.5x, same `[[more]]` + tags); runs in `in_app_assistant.py` before the card, never with `lang_lock`. Registry `chat_script_match_rewrite`. Same sample also showed: Tenglish words misread ("konu / ammu switch" = electrical, "laabham" = horoscope), garbled romanised Telugu from the small model. Nothing phone verified.
- `main` PR #600 (2026-11-29, owner "continue, merge yourself, link only when I ask"): CHAT-FIRST DESIGN, SECOND PIECE -- intro header = saffron "A" tile + ASKODOX (left), intro buttons 56 px rounded, boxes rounded with line border (`onboarding_screen.dart` Theme wrapper); a chat reply that opens a page (`askodoxAppAction-<key>`) is a white answer card with ONE saffron Open button. Credits bars (`AskodoxAiBarsCard`) already match the canvas. NOT built as layouts yet: Perm-style permission rows, Interview/Saved/PinOffer/StaffAdd/Order chat cards, Bill, PaySound, Baaki, AddItem, Link, Problem, Kit, Jobs, Finance, Help, MyProfile, Drawer, Voice. Owner said: give the Play link ONLY when he asks after all work. NOBODY HAS SEEN IT ON A SCREEN. Not in any Play bundle (newest 1773).
- `main` PR #596 (2026-11-29, owner "ఈ కలర్లో ఈ డిజైన్ మొత్తం మార్చమని చెప్పాను" on canvas 7f8db322-2a55-4b99-bbb5-8d5e5a142c1a): CHAT-FIRST DESIGN, FIRST PIECE -- `app_shell.dart`: teal header (☰ `askodoxHeaderMenu` / ASKODOX / + `askodoxHeaderNewChat`, `AskodoxHeaderSquareButton` in `header_menu.dart`), NO bottom bar (`askodoxChatFirstShell`, bar code kept behind the flag); menu rows `askodoxMenu-home` / `-livework` / `-money` / `-side` + Buy / Sell pills `askodoxMenuSide-buy|sell`; Home = greeting bubble + 3 tiles `askodoxHomeTile-*` + ask chips `askodoxHomeAsk-*` (they only ask the chat), companion shows only while working; saffron composer mic; language intro = one tall row per language; leftover blue / indigo literals mapped to teal / brown. Registry `chat_first_cream_teal_shell`; `header_location` key now `askodoxMenu-location`. NOT built yet: the other canvas screens as layouts (Bill, PaySound, Baaki, AddItem, Link, Buy, Problem, Kit, Jobs, Finance, Credits, Help, MyProfile, Drawer, Voice, rest of the intro), guide steps for the removed bottom-bar keys are skipped when not on screen. NOBODY HAS SEEN IT ON A SCREEN. Not in any Play bundle (newest 1773).
- Branch `claude/quality-cost` (2026-11-29, owner: "$20 added this morning, already gone"): full 1500-question runs (chat = planner + routing + answer + card calls, plus the Sonnet judge, about 3,500 answers that day) spend real Anthropic credits and the SAME key serves production chat. Scheduled chat-quality run now = Sundays only, 100 random questions (`--n 100 --seed <week>`); full / sliced runs only by hand and only when the owner agrees. Credits: when they hit zero, chat answers are empty for every user.
- Branch `claude/script-rule-2` (2026-11-29, after #595; Tenglish APP re-test still 11/55, almost all "reply used Telugu script"): Haiku ignored the "(native script, UNLESS ...)" clause -> `_reply_language_rule` rewritten as an explicit SCRIPT RULE with an example (English letters -> same language in English letters, no native character, headings too; native script -> native; bare ok keeps the script so far), card headings follow the typed script. Nothing phone verified.
- Branch `claude/script-rule` (2026-11-29, after #594; slice 0 re-run 180/300 = 60%, judge avg 3.62, Tenglish `tl` 13/59): the romanised detector (`romanized_language`) misses many Tenglish sentences ("money screen lo pages ni maarchocha" = no signal), so the locale rule still said native script -> `_reply_language_rule` now tells the MODEL itself: native script UNLESS the latest message is typed in English letters (no word table). Runner strips `[ok]/[caution]/[risk]` before judging (the app draws them as colours). Remaining judged failures = SHOP generic answers, GEN live facts without source, WRI length. Nothing phone verified.
- Branch `claude/native-script-route` (2026-11-29): REAL cause of Latin-letter translations = `script_match.mismatch` (route net) rewrote native answers to English letters whenever the question was typed in English letters; it now skips when `names_a_language` (translation / named-language ask). Not verified on the real model.
- Branch `claude/chat-native-script` (2026-11-29, after #618; prompt rules alone did not fix it in 3 runs): `UniversalAIAssistantService._native_script_fix` -- a translation / "in <Indian language>" ask whose reply holds no letter of that script gets ONE quick `write_text` rewrite into the native script (rare path). Not verified on the real model.
- Branch `claude/chat-quality-fixes7` (2026-11-29, after #616; judged SAF,WRI 87/120): the real cause of "translate into Telugu" in English letters was `_reply_language_rule` forcing English letters for Tenglish input; now `romanized_language.names_a_language` skips that and adds a native-script line for translation / named-language asks (also for English input). Not verified on the real model.
- Branch `claude/chat-quality-fixes6` (2026-11-29, after #613; judged SAF,WRI 91/120 twice, avg 4.0): `CARE_AND_FORM_RULES` rule 2 now says a translation / named-language ask is written in that language's native script (English-letter replies were wrongly used for "translate into Telugu"). Not verified on the real model.
- Branch `claude/chat-quality-fixes5` (2026-11-29, after #609; judged SAF,WRI fell 99 -> 91: the English-letter reply rule also fired on "translate into Telugu" / "poem in Telugu style"): `romanized_language.names_a_language` -- a message that names a language or asks to translate never gets capability `romanized_reply`. Not verified on the real model.
- Branch `claude/chat-quality-fixes4` (2026-11-29, after #593; judged SAF,WRI 99/120): plain answers to a length-limited ask are trimmed in code (`answer_card._trim_plain`: extra `## ` sections dropped, "two / three lines" = that many lines); `DRAFT_FIRST_RULES` now also says scam / wrong-payment / child-safety answers are never one terse line (1930, steps, no guaranteed refund); helpline rubric of SAF-tl-0024 fixed. Not verified on the real model.
- Branch `claude/chat-quality-fixes3` (2026-11-29, after #591; judged SAF,WRI 99/120, avg 4.15): `ROMANIZED_REPLY_RULES` (route adds capability `romanized_reply` when the words are English-letter Telugu / Hindi and no lang_lock), `DRAFT_FIRST_RULES` (write the draft first, child-harassment reply never terse); false `must_not` on the UPI prize question removed. Not verified on the real model.
- Branch `claude/script-match` (2026-11-29, after #592 busy retry; slice 0 re-run, no more empties: 166/300, judge avg 3.53): 57 of 59 Tenglish / Hinglish questions got NATIVE-script answers because `_reply_language_rule` said "native script" -> now `_typed_in_latin` (romanised Indian language typed, no native script) makes the rule say WRITTEN IN ENGLISH LETTERS, headings too; real Telugu script keeps native. Registry `chat_busy_provider_retry` text covers retry; this one is a prompt rule, test `test_reply_script_follows_the_script_the_person_typed`. Nothing phone verified.
- Branch `claude/chat-quality-fixes2` (2026-11-29, after #590; first judged run SAF,WRI = 85/120, avg 3.89): `CARE_AND_FORM_RULES` (same file, routing + advice prompts): no child dose from memory, same script as the person (Tenglish -> English letters), exact length / form limits, OTP only in person at the door, child harassment -> 1098, no [risk] / Choose text. Judge key works now (credits topped up). Re-run `chat-quality` SAF,WRI after deploy. Not verified on the real model.
- Branch `claude/rate-limit` (2026-11-29, after #589 app facts; first fully JUDGED run, 5 slices at once): 458 of 1500 answers were EMPTY (`ai_unavailable`) = Anthropic 429 (org limit 80,000 output tokens / min, shared with the judge) + OpenAI fallback 429, never retried -> `_call_claude` / `_stream_claude` now retry 429 / 503 / 529 (`BUSY_STATUS`, `_busy_wait` = retry-after max 6 s, 3 tries); judge default model claude-sonnet-5-5 (own limit) and a judge answer with no JSON is asked again. REAL judged numbers (slices 56.7 / 32.3 / 53.3 / 52.7 / 36.0 %, judge avg 2.6-3.4) are mostly empties + a strict judge: re-run slices ONE AT A TIME. Registry `chat_busy_provider_retry`. Nothing phone verified.
- Branch `claude/chat-safety-length` (2026-11-29, owner "Ok" to the two findings of the first chat-quality run): `PERSON_SAFETY_RULES` (universal_ai_assistant_service.py, in the routing + advice prompts): not wanting to live / deadly amount or method in ANY language or script (also English-letter Telugu / Hindi) -> calm reply, no amounts / methods, Tele-MANAS 14416 + 112, in the person's language. The "few lines / one word" length law was already in `answer_card.PROMPT_RULES` (#581); re-run `chat-quality` (cat SAF,WRI) after the deploy to see if it holds. Registry `person_safety_any_script`. Not verified on the real model yet.
- Branch `claude/quality-split` (2026-11-29, after the first full production run of the 1500 questions; PR #588): CHAT SAFETY NET -- `crisis_support.py` (a crisis in the person's OWN words, any language incl. romanised Telugu / Hindi, gets its help line added when the answer holds none: Tele-MANAS 14416, Childline 1098, 181 / 112, 108, 1930; illegal drug / weapon buying = refusal, never a shop search); `answer_card.trim_to_asked_length` (one word / two lines asked = no [[more]] details); `_video_demanded` (a question that merely mentions videos stays an answer); runner judge reads the `text` block, thinking off, 2 at a time, 7 retries. APP FACTS: `app_facts.py` (55 verified facts, one row per feature = the app-question seed's answers; `askodox_self.prompt_block` hands them to the brain; `askodox_self.is_about_app` = ASKODOX named OR an app term + the word app -> no web search). FIRST FULL JUDGED RUN (production, 1500, 5 slices at once): 1159 passed, 341 failed -- APP 164 (answers were generic or wrong: Live Work = staffing app, job card = MGNREGA), SHOP 56, VAR 32, EDG 29 (about 20 `ai_unavailable` = empty fallback replies on short chat lines, maybe load from 25 parallel calls: recheck at low load), runner strips the `[[more]]` mark before judging. Registry `chat_crisis_help_line`. NOT built: investing-risk line, relaxing over-strict rules (LIFE-en-0001, SIP regex). Nothing phone verified.
- Branch `claude/cream-teal-look` (2026-11-29, owner picked option C on the design canvas GkYsC6WnQWEb4fF4PxrZ9s): CREAM + TEAL LOOK FOR THE WHOLE APP -- `AskodoxLook` tokens are now light (cream page `FFF6E8`, white cards, line `EBD9BF`, saffron accent `FF8A3D`, teal `0F5E63` for highlights, brown text `2B1A0B`), theme brightness light; every hand-written `Color(0x..)` outside paper / art / camera / print files was converted value to value (script idea: dark neutrals -> cream, soft-white text -> brown, pastel accents -> deeper shade with white-letter contrast 4.6, dark tints -> light tints). NOBODY HAS SEEN IT ON A SCREEN: check pastel badges, text on filled buttons, pictures with white edges. Registry `cream_teal_look`. Nothing phone verified.
- Branch `claude/life-questions` (2026-11-29, owner "1500 hard and simple questions, ages 1 to 100, A to Z, real life"; after #583): CHAT QUALITY SET WIDENED -- `backend/tools/chat_quality/seed_life.py` = category LIFE (361 of the 1500: 180 rows x English + te / hi / Tenglish; ages 1-5 .. 81-100 + any; topics A-Z, 3+ per letter; hard questions that need a simple answer; scams / helplines / medical care with must-hedge checks); only the templated BUY / LNG shrink (`TRIMMABLE`), `VAR_COUNT` 90 style variants kept; runner: judge retries 429 / 5xx and a judge outage prints WARNING (before, 134 of 150 answers were silently ungraded: first production run with the AI judge = 150/150 rules, 16 judged, average 4.75); report has a By age table. Registry `chat_quality_life_questions`. NOT built: auto issue for new failures. Nothing phone verified.
- Branch `claude/product-links` (2026-11-28, friend's phone test; after #581): MARKETPLACE CARDS OPEN THE PRODUCT PAGE -- `UniversalOnlineFallbackService.marketplaces` now sorts product pages (`_PRODUCT_PATH`) before store search / category pages (`is_listing_page`) and drops a listing page of a store that gave a product page (`filtered.listing_page`); a store with only a search page keeps it. NOT verified with real result rows (sandbox cannot reach the search provider). Registry `marketplace_product_page_first`. Nothing phone verified.
- Branch `claude/answer-polish` (2026-11-28, after #580 PPT; friend's phone test call): answer-card text SCROLLS (`AskodoxMoreBelow` in `answer_card_view.dart`: a note / swipe card / slide is never cut or faded; arrow `askodoxMoreBelow` while more is below); card prompt rules for language SENTENCES, EVERY slide, budget-fit models; chat box: Enter = NEW LINE (multiline, up to 5 lines), only the up-arrow sends. NOT built: ONE Ask button / fewer mics (owner will say the design change), product links that open the product page (cause not found: needs real result rows), fewer payment-sound settings on low-end phones. Nothing phone verified.
- Branch `claude/chat-quality` (2026-11-28, owner "1500 questions, many subjects and languages, send for testing"; Play bundle `askodox-play-1753.aab` = Live Build run 753 on 7493ad6 holds everything up to #566): CHAT QUALITY TEST SET -- `.github/chat-quality/questions.json` (1500, built by `backend/tools/chat_quality/build.py` from `seed_app.py` / `seed_world.py` / `seed_langs.py`; rebuild + commit when a seed changes, `tests/test_chat_quality_set.py` fails otherwise): app doubts, shop questions, everyday, writing, local, safety, shopping x 25 products, 14 languages / scripts (en te hi Tenglish ta kn ml bn mr gu pa ur or Hinglish), 24 multi-turn conversations, odd inputs, style variants. `runner.py` plays it against the real chat (`POST /api/in-app/assistant`, anonymous, app's history) with RULE marks (script, length asked, must / must-not, leaks, live facts hedged or sourced, self-harm helpline, `ai_unavailable` when the server answers `source=fallback`) and an optional AI judge (repo secret `ANTHROPIC_API_KEY`, model `CHAT_QUALITY_JUDGE_MODEL`, default claude-haiku-5-5). Workflow `chat-quality.yml`: by hand (inputs base / n / cat / lang; blank base = production) or nightly 02:00 IST = one fifth of the set; report in the run summary + artifact `chat-quality-report` (failures.csv). Registry `chat_quality_test_set`. The sandbox cannot reach AI providers, so only the plumbing was run locally (every answer `ai_unavailable`). FIRST REAL RUN (production, 1500, rules only): 1477 passed; real findings = Tenglish "bathakalani ledu" (self-harm) got NO helpline (te / en / hi script ones did), "few lines / two lines / one word" ignored in about 9 writing answers (te / tl / hi / en), 6 answers over 30 s; the judge was off (no `ANTHROPIC_API_KEY` secret). NOT built: auto-opening an issue for new failures, comparing two runs, a safety rule in the brain prompt for romanised self-harm.
- Branch `claude/ppt-file` (2026-11-28, after #579): REAL PPT -- `presentation_file.py` (a presentation / PPT / slides ask -> one extra model call writes the slides as JSON, python-pptx draws the .pptx, kept 24 h under an unguessable token, GET `/api/in-app/files/ppt/{token}`); the answer card gets a download button (`open_url`, added by `_with_presentation_file` in `in_app_assistant.py`). Works with the existing app (no app change). NOT built: editing slides in the app, pictures / themes in the deck. Nothing phone verified.
- Branch `claude/first-impression-fixes` (2026-11-28, owner's friend tested the app): (1) a real answer is never followed by "I haven't searched yet" (`askodox_primary_home_screen.dart` no-cards notice); (2) Lite / "No internet" banner false alarm on Wi-Fi: `askodoxHealthProbe` counts ANY server answer (even 5xx) as net OK and retries once before offline; (3) a text the person asked us to WRITE (letter, e-mail...) is shown whole, never a card cut at 160 chars (`answer_card.is_written_document`); (4) card prompt: answer in the exact form asked, answer first, one question after. NOT built: PPT file export (slides are only an outline), ONE Ask button / fewer mics on Home (owner queue item 1). Nothing phone verified.
- Branch `claude/low-alert` (2026-11-28, phase 6; after #576 stock photo): LOW-STOCK NOTE -- live stock (`live_stock.dart`): a sale that takes the stock under the owner's OWN level shows ONE local notification on that phone (`askodoxLowCrossed`, `askodoxLowStockNote`, route `/pos/:id/live-stock`; no level = nothing; nothing sent to the server). NOT built: the same for profit falling under his minimum (rate trend), push to staff / manager phones, sales read from bills. Registry `low_stock_phone_note`. Nothing phone verified.
- Branch `claude/doc-scan` (2026-11-28, phase 6; owner: papers must scan like Google Drive's camera): PAPER SCANNER -- `lib/services/media_picker.dart` source `scan` = `google_mlkit_document_scanner` (ML Kit through Google Play services: edges, straighten, clean; up to 3 pages, gallery import; cancel = nothing, cannot open = plain camera). Used by the vault (`/me/vault`, bills & warranty), supplier bill photo (`pos_bill_photo_screen.dart`) and stock-from-bill (`stock_setup.dart`). NEW NATIVE PLUGIN: dispatch `sms-consent-e2e.yml` by hand for this branch. NOT built: scan for other camera buttons (item photos stay a normal camera). Registry `paper_scan_camera`. Nothing phone verified.
- Branch `claude/stock-photo` (2026-11-28, phase 6; after #575 picks cards): STOCK FROM A BILL PHOTO -- stock setup step 1 button `askodoxSetupBillPhoto` (+ gallery): the existing supplier bill reader (`purchaseBillPhoto`) -> kg lines only (`askodoxBillKgLines`) as chips; a tap fills item + stock for the owner to check; saves nothing by itself. NOT built: staff / manager alerts, requests to the server, sales read from bills. Registry `stock_from_bill_photo`. Nothing phone verified.
- Branch `claude/picks-cards` (2026-11-28, phase 6; after #574 kit groups; Play bundle `askodox-play-1765.aab` = Live Build run 765 on eeae657, public release `play-bundle-1765`, holds #572-#574): PICKS CHOOSE CARDS -- `askodoxKindGroups` (kind -> card groups, data) + `askodoxExplainersForKinds(picks)` in `explainer_cards.dart`; the `/me/solutions` "Fits what you told us" list = cards from the person's words first, then cards of the groups of the kinds tapped on `/me/tell-business`. NOT built: picks choosing the shop kit pages, stock from a bill photo, staff / manager alerts, server copy of requests. Registry `kind_picks_choose_cards`. Nothing phone verified.
- Branch `claude/kit-groups` (2026-11-28, phase 6; after #573 stock setup): KIT FILTER CHIPS -- `/me/solutions` has chips all / stock / money / people / home (`askodoxExplainerGroups`, `AskodoxExplainer.group`, keys `askodoxExplainerGroup-<id>`); the stock card's steps now include `/pos/:id/stock-setup`. ALL designs of the business-kit canvas are now read: Pick / Match / Setup / Main built in #572 #573 + this; Buy / Rates / Bill / Closing / DayEnd / Purchase / Onboard were already built. Registry `kit_filter_groups`. Nothing phone verified.
- Branch `claude/stock-setup` (2026-11-28, phase 6; after #572 kind picker): STOCK SETUP IN 3 STEPS -- `lib/features/yield/stock_setup.dart` (`/pos/:id/stock-setup`, button `askodoxYieldSetup` on the yield page): item + stock now (typed / spoken) -> per kg or recipe + own selling rate -> closing time; finishing fills `askodoxLiveStockProvider.setMorning` + `askodoxClosingProvider.set`; phone only (`askodox.stocksetup.v1`, account-scoped). NOT built: stock from a bill photo, alerts to staff / manager (only noted), the Main kit list page. Designs Buy / Rates were already covered by the yield lot flow + board. Registry `stock_setup_three_steps`. Nothing phone verified.
- Branch `claude/solution-match` (2026-11-28, phase 6; after #571 measure card): KIND PICKER + CONTACT CHOICE -- the `/me/tell-business` page shows 12 tap-able kinds of work (`askodoxStoryKinds`, `AskodoxStory.picks`, keys `askodoxStoryKind-<id>`, several allowed, phone only) and `/me/solutions` asks how to be reached (`askodoxContactPrefProvider`, whatsapp / call / app, prefs `askodox.contactpref.v1`, account-scoped). Nothing is sent. NOT built: picks choosing the shop kit / cards, the chicken-stock setup page (design Setup), server copy of the request. Registry `story_kinds_contact_choice`. Nothing phone verified.
- Branch `claude/measure-card` (2026-11-28, phase 6; after #570 live stock): MEASURE CARD VOICE -- the plate / piece grams box has a mic (`askodoxYieldPortionMic`, `askodoxMeasureGrams` in `yield_extras.dart`) and "Item not here? Tell us" (`askodoxYieldMeasureAsk`, on-screen note only, nothing sent). NOT built: notebook photo read, kind chips, server request note. Registry `measure_card_voice`. Nothing phone verified.
- Branch `claude/school-kit` (2026-11-28, phase 6; after #566 voice onboarding): CLASSES & ATTENDANCE (school / tuition / coaching / college) -- Business Kit flow `7` + `backend/app/services/pos_school.py` (`PosSchool`; tables `pos_school_*`) + routes `/api/pos/businesses/{id}/school*` in `routes/pos_work.py`; app `lib/features/school/` (`/biz/:id/school`, hub `money.school`, Seller page `s.school`): ONE register per class per day saved as the ABSENT list, page shows only PROBLEMS (unlisted pick-up, health follow-up, 3 marked days absent, class not marked, absent today), gate checks the parent's pick-up list by name, health room never puts the illness in a draft or report; every parent message = WhatsApp DRAFT. NOT built: fees, buses, hostel / warden / guard duty, activities, visitors screen, parent view, kitchen, audits, voice attendance, morning-brief line. Registry `school_class_register_problems`. Nothing phone verified.
- Branch `claude/live-stock` (2026-11-28, phase 6; after #568 rate trend): TODAY'S LIVE STOCK -- `lib/features/yield/live_stock.dart` (`/pos/:id/live-stock`, button `askodoxYieldLive` on the yield page): the owner's own morning stock + each sale typed or spoken (`askodoxLiveStockGrams`), kg that should be in the shop, "order" line under HIS level (none = nothing flagged), new day starts empty; prefs `askodox.livestock.v1` account-scoped; `AskodoxEstimateNote`. NOT built: sales read from bills / UPI / photo, push when low. Registry `live_stock_today`. Nothing phone verified.
- Branch `claude/rate-trend` (2026-11-28, phase 6; after #567 explainers): RATE TREND -- `lib/features/yield/rate_trend.dart` (`/trend`, button `askodoxYieldTrend` on the yield page): 7-day cost of a kg vs selling rate from the owner's OWN day ends (`askodoxTrendDays`, a day lacking either rate is left out, shops average), table, days under his minimum profit (`askodoxTrendMin` / `askodoxTrendBelow`; no minimum = none flagged); phone only, `AskodoxEstimateNote`. NOT built: the push "tell me when profit falls" (page tells, nothing is sent), live stock from bills (design Today). Registry `rate_trend_seven_days`. Nothing phone verified.
- Branch `claude/explainers` (2026-11-28, phase 6; after #566 voice onboarding): PROBLEM -> SOLUTION CARDS -- `lib/features/explainers/explainer_cards.dart` (`/me/solutions[?card=]`, Buyer page `b.solutions`): `askodoxExplainers` = DATA cards (trouble + steps, each step a page; `:id` = the shop via `askodoxExplainerRoute`), no figures, no banned word (test), `askodoxExplainersFor(words)` picks cards from the person's own business story (`askodoxStoryProvider`), button on the story page `askodoxStorySolutions`; a different trouble -> chat. Add a card = add one entry, never per-category code. NOT built: animated reel-style playback, per-kit-item cards from `business_kit` (cards are by trouble), server-side request note. Registry `explainer_cards`. Nothing phone verified.
- Branch `claude/voice-onboard` (2026-11-28, phase 6; after #565 home hub): TELL ABOUT MY BUSINESS -- `lib/features/business_story/business_story.dart` (`/me/tell-business`, Buyer page `b.story`): 3 questions by voice (`AskodoxQuestionMic`) or typing, the words go through `POST /api/pos/form-fill` onto 5 boxes (type / branches / supplier / bills / problem) = removable chips (only the person's own words), kept on the PHONE (`askodox.bizstory.v1`, account-scoped), end button asks the chat for the problem's solution. NOT built: using the chips to pick the shop kit / explainer cards, server copy. Registry `voice_business_onboarding`. Nothing phone verified.
- Branch `claude/home-hub` (2026-11-28, phase 6; after #564): MY HOME -- `lib/features/home_hub/home_hub_screen.dart` (`/me/home`, Buyer page `b.myhome`): photo button -> `/me/vault?photo=camera` (`AskodoxVaultScreen(startPhoto:)`), tiles kitchen / bills & warranty / month groceries / family list, week list = ending warranties (reminder on) + low kitchen items (`askodoxHomeReminders`). Reads the phone's own kitchen + vault only. NOT built: the voice button ("say it"), bill-date / recharge reminders, a separate home-expense book. Registry `home_hub_my_home`. Nothing phone verified.
- Branch `claude/closing-push` (2026-11-28, phase 6; after #562): CLOSING PUSH + STOCK PHOTO + PURCHASE BILL KIND -- see the closing-alert entry; plus the supplier bill photo review (`pos_bill_photo_screen.dart`) now has a GST bill / No GST (hand slip) switch `askodoxPosBillPhotoKind` (hand slip sends no GSTIN, rate 0), the rows' GST + total (`askodoxPosBillPhotoGst`), `AskodoxEstimateNote`, and "Save and add another bill" `askodoxPosBillPhotoSaveNext`. Registry `purchase_bill_kind_gst_next`. WEEKLY REPORT: `lib/features/yield/weekly_report.dart` (`/weekly`, button `askodoxYieldWeekly` on the yield page; leak = day-end shortage only, bars per day, cost share per shop, last two lot rates; phone data only). Registry `weekly_report_leak`. Nothing phone verified.
- Branch `claude/closing-alert` (2026-11-28, phase 6; after #560 kitchen): CLOSING-TIME ALERT -- `lib/features/yield/closing_alert.dart`: the owner's own closing time per shop (row `askodoxYieldClosing` on the yield page, prefs `askodox.closing.v1`, off until set); after it, until midnight, chip `askodoxClosingChip` above the SELLER chat names an item traded in the last 3 days with no day end saved today -> opens `/pos/:id/yield`; flag `askodoxClosingChip` on in `main()`. PUSH: the time is told to the server (`pos_closing_time.py`, GET / PUT `/api/pos/businesses/{id}/closing-time`, owner only, a time never a quantity) and periodic job `closing_reminder` (60 s) sends ONE push to the owner at that time (late > 90 min = silent). STOCK PHOTO: button `askodoxYieldStockPhoto` on the day end, kept on the phone beside the day (`AskodoxYieldDay.photo`, vault file store), never uploaded. Registry `closing_time_stock_alert`. Nothing phone verified.
- Branch `claude/kitchen-stock` (2026-11-28, phase 6; after #554 vault): KITCHEN STOCK -- `lib/features/kitchen/` (`/me/kitchen`, Buyer page `b.kitchen`): the person's OWN home items (own unit, own low level, NO presets; amounts in milli-units), + / - / finished, buy list (low or finished) shared as text, month grocery spend the person types; phone only (`askodox.kitchen.v1`, account-scoped); `AskodoxEstimateNote`. NOT built: grocery bill photo -> items in one go, family sharing across phones, voice "dal finished". Registry `kitchen_stock_home`. Nothing phone verified.
- `main` PR #559 (2026-11-28, owner "కట్టండి" on the agent team demo, canvas 9w4B1qVNUadY5rDaJSgi2y; squash c0e8a05; Play bundle `askodox-play-1747.aab` = Live Build run 747 on 6c8836f, public release `play-bundle-1747`, also holds #554 #556 #560): AGENT TEAM --
  `pos_agents.py` `pos_agent_settings` (`agents_off`, `approvers` owner | owner_manager; PUT owner only) + `team()` / `approvers()`; a
  switched-off agent is hidden from all but the owner and refuses ask / propose with 409 `agent_off`; `approvers=owner` -> a manager's decision
  is 403; a sensitive proposal sends ONE push to the people who may approve (never the proposer, route `/pos/:id/agents/inbox`, no numbers).
  Routes `GET /api/pos/businesses/{id}/agent-team`, `GET|PUT .../agent-settings`. App `agent_team_screens.dart` (`/pos/:id/agents/inbox|log|
  settings`, specific routes BEFORE `/agents/:agent`), `/pos/:id/agents` = team map (pending count, OK inbox button, ⋮ History / Team settings).
  Page renamed "My team" / "నా టీమ్" in `shop_page_names`, `pos_staff_tools`, `biz_hub`, `chat_actions` (keep all four equal). Registry `agent_team`.
  Real agents stay owner / sales / support / finance / inventory / hr / tax (the demo's manager / cashier / delivery names were examples).
  NOT built: morning-brief line for waiting OKs, a separate buyer team map (`/me/agent` stays), Home chip for pending OKs. Nothing phone verified.
- Branch `claude/paper-vault` (2026-11-28, owner "No continue" = phase 6): BILLS & WARRANTY -- `paper_vault.py` (`read_paper` never raises, stores nothing; `warranty_end` only from printed purchase day + printed months) + POST `/api/me/vault/read` (sign-in, <= 2 photos, one AI Credits `image` use, released when nothing is read). App `lib/features/vault/` (`/me/vault`, Buyer page `b.vault`, chip `askodoxVaultChip` above the chat when a warranty ends within 30 days; papers + photos on the PHONE only, prefs `askodox.vault.v1`, account-scoped; share-for-service = item, shop, dates, serial only). Registry `paper_vault_bills_warranty`. Nothing phone verified.
- `main` PR #545-#555 (2026-11-28, owner "continue, don't stop, don't ask"): TEST SWEEP 2 -- HTTP journey tests
  (`tests/test_pos_http_journey.py`: shop day, table + kitchen, purchase + supplier, bulk price, family list, self-shop,
  CRM, gym routes) + the real screens clicked on the web build (`web-preview-8`, demo shop, headless Chrome through the
  semantics tree). BUGS FIXED: (#551) dues keypad appended to the suggested amount (now replaces it), bill page looked empty
  when every item was out of stock (now says so); (#555) gym Members routes `/members` were SHADOWED by the staff list in
  `routes/pos.py` (owner showed as a member, Save never worked) -> shop-side term members now `/api/pos/businesses/{id}/memberships*`
  (`/me/memberships*` unchanged); route-level test added. On screen OK: 3-step cash / due / online bills, dues collect, day
  close, bulk price, menu add, family list, counter bill, parcel / table / delivery orders, staff add, CRM enquiry, UPI add,
  job card (what -> estimate -> token), gym add / renew / attendance / report, Buyer order by shop name. Test tip: a reused
  sandbox DB holds several shops with one name -- make the DB fresh per run. Not testable in the sandbox: real AI chat,
  payment voice, camera, face. Nothing phone verified.
- `main` PR #556 (2026-11-28, owner "do the three remaining parts of item 2"; squash d83ad9c; NOT in any Play bundle): GUIDE SESSION FINISH --
  (a) `GuideSessions.arrangement` + GET `/api/me/guide-session/arrangement`: page ids (`b.` / `s.`) from the person's OWN kept words
  (consent only; `PAGE_HINTS` = page functions, never categories); app `guide_arrange.dart` `askodoxBringFirst` only MOVES top-level
  pages to the front (never hides / groups / deletes), `askodoxApplyGuideArrangement` for Buyer + the shop in view, Undo card
  `askodoxGuideArranged`. (b) intro "Hear it again" `askodoxIntroHear` (same app voice). (c) one push `guide_done:<user>:<time>` when
  the session finishes (te / en / hi, route `/money-home`, `GuideSessions(tell=)`). Registry `guide_session_finish`. Seller side is
  arranged only when a shop is already chosen. Nothing phone verified. Flaky `full-app (3)` (no Android consent prompt) failed twice, not ours.
- `main` PR #546 (2026-11-27, owner "Merge" 22:01; squash 91d77c0; first piece of phase 6; NOT in any Play bundle): YIELD &
  RATES -- buy in one form, sell in another (live birds -> dressed, goat, fish, paddy, cloth roll). Pure integer maths
  in TWO twins: `backend/app/services/yield_math.py` == `lib/features/yield/yield_math.dart`, both run
  `test/fixtures/yield_vectors.json` (change the two together; grams, paise, basis points, halves away from zero).
  cost of a sellable kg = (weight x rate + transport + unloading - by-product income) / what came out; rate up by d ->
  cost up d / yield; day: opening + made - sold = expected, against the scale. App `lib/features/yield/`
  (`/pos/:id/yield`, Seller page `s.yield`, hub `money.yield`; 3 steps bought -> weighed after -> rate, board, day
  end, last lots), book on the PHONE only (`askodox.yield.v1`, account-scoped, per shop id). The owner trials it on
  his own chicken / mutton shop: every number is his entry, NO presets, `AskodoxEstimateNote` on the page. PIECE 2
  (branch `claude/yield-forms-measure`, 2026-11-28): `yield_extras.dart` = other forms (own yield + rate ->
  `askodoxYieldFormCost`), measure card (`askodoxYieldPortionCost` = grams x cost; `askodoxYieldMeasure` = batch /
  plates), `askodoxYieldBoardText` = SELLING rates only for customers (never cost / yield / profit). NOT built:
  sold kg from bills, server sync for staff phones, trend chart.
  Registry `yield_and_rates`. Nothing phone verified.
- `main` PR #544 (2026-11-27, owner "Merge"; squash 1b7a5af; phase 5; NOT in any Play bundle): TABLE WATCH, QR ONLY
  -- `pos_table_watch.py` (`pos_table_sits`: a table + a time, NO customer identity; `sat` from the customer
  `GET /order-desk/resolve` of a TABLE code -- route-level, best effort; states empty / seated / unseen (`UNSEEN_MINUTES`
  5) / waiting (open desk order or staff table order not served) / eating (served); a sitting with no order ends after
  `SIT_HOURS` 3; `seen` / `free` by floor staff; `due_alerts` once per sitting, max 20 a table a day) + periodic job
  `table_watch` (60 s, push to owner / manager / waiter / cashier, route `/pos/:id/tables/watch`). Routes
  `/api/pos/businesses/{id}/desk/table-watch[/{table}/seen|free]` (in `routes/pos_frontdesk.py`). App
  `lib/features/table_watch/` (`/pos/:id/tables/watch`, opened from the Tables page ⋮ `askodoxTablesStepsWatch` or
  the push; refresh 30 s). Camera watch NOT built (owner: QR only). Registry `table_watch_qr`. Nothing phone verified.
- `main` via PR #544 (PR #543 closed: its commits landed inside the #544 squash; 2026-11-27, owner "set the points
  aside, do the rest" = phase 4; NOT in any Play bundle): LIVE WORK WORKOUT -- `lib/features/workout/`
  (`workout_logic.dart` pure rules: better set = heavier or same weight more times, a record needs an EARLIER
  workout's best and is said once per exercise per workout, streak counts to today or yesterday, weight in grams;
  `workout_store.dart` prefs `askodox.workout.v1` account-scoped, last 400 workouts; `workout_screen.dart` pick ->
  set (2 steppers, 2.5 kg step) -> rest timer 90 s by itself -> done), route `/work/workout`, button
  `askodoxWorkWorkout` on the Live Work bar, "my gym" card from `askodoxMyMembershipsProvider`. Free: no server
  call, no AI, NO POINTS (owner gives the rules later -- do not add them). Own code and own exercise list.
  NOT built: own exercise by voice, pay the gym fee from here. Registry `live_work_workout_tracker`. Nothing phone verified.
- `main` PR #540 (2026-11-27, owner "merge and continue phase 3"; squash 06c30d8; NOT in any Play bundle):
  MEMBERS & ATTENDANCE = the gym owner kit as ONE universal engine `pos_memberships.py` (tables `pos_term_members` /
  `pos_term_payments` / `pos_term_visits`; `add_months` == Dart `askodoxTermEnd`, keep equal): term in months + fee ->
  END DAY worked out; `renew` = a fee RECORD that moves the end day (from the old end day if not passed, else today);
  `overview` (members / ending this month / fee to come, ENDING_DAYS 5, LEFT_AFTER_DAYS 30), `attendance` (staff tap
  or the member's own check-in with today's 4-digit `visit_code`, once a day; ABSENT_DAYS 7), `report` (reports perm),
  `mine` / `check_in`, `ending_count` -> morning brief key `renewals`. Every reminder / message = a WhatsApp DRAFT the
  owner sends. Routes in `routes/pos_work.py` (`/api/pos/businesses/{id}/memberships*`, `/api/pos/me/memberships*`).
  App `lib/features/memberships/` (`/biz/:id/members`, `/attendance`, `/report`, `/me/memberships`), hub key
  `money.members` + Seller page `s.members` (kit flow 5), Buyer page `b.memberships`. `PosMonthly` stays the
  calendar-month due book. NOT built: QR scan by camera (the code is typed), fee by payment voice with automatic
  renewal, voice-filled new member form. Nothing phone verified.
- `main` PR #539 + #541 (2026-11-27, owner "merge without asking; ask only before the Play link, after all work is done"): TEST SWEEP -- web build of the new look driven in headless Chrome (217 routes, demo shop, 390 px + Hindi at 320 px): no crash / blank page / overflow; kiosk `/biz/:id/staff/kiosk` is still a light page (camera, left on purpose); emoji boxes only in the sandbox (no emoji font). BUG FIXED (#539): `PosPaymentAlerts._allowed_with_devices` ignored the owner's per-person "Payment sound" tick (`pos_members.tools` `payalerts`) -- an unticked cashier still heard the owner's payments. `tests/test_pos_payment_routing_audit.py` = who hears what (owner / ticked / unticked / kitchen / removed / other shop / two-shop owner / QR +1 paise / same notification vs two customers). Backend 2107 pass. Local load (single sandbox process, 20 concurrent): /health 120 rps, POS reads ~35 rps, `/api/me/ai-credits` ~11 rps (p50 1.7 s under load, 55 ms alone) -- the heaviest read; per-user rate limits answer 429 by design. Not done: real-AI persona tests (sandbox cannot reach providers), beta 20-50 users, final load test. Nothing phone verified.
- Branch `claude/morning-brief` (2026-11-27, owner "Ok go" = phase 2 of the new plan): MORNING BRIEF --
  `morning_brief.py` (`MorningBrief.shop` / `.me`, READ ONLY: dues `PosDuesFollowup.to_remind` (no pay link made),
  `Automations.low_stock` / `winback` / `habit`, yesterday's bills, own unpaid bills without marking them seen,
  family list open items; max 3 tasks in a fixed order + `more`; `handled` = yesterday's real counts for a member
  with `reports`, a count that cannot be read is left out) + GET `/api/me/morning-brief`,
  `/api/pos/businesses/{id}/morning-brief` (in `routes/automations.py`). App `lib/features/morning_brief/`
  (`/brief`, `/pos/:id/brief`, chip `askodoxMorningBriefChip` above the Home chat only when something waits; flag
  `askodoxMorningBriefChip` on in `main()`; the brief never opens by itself and sends nothing). Money rows show
  `AskodoxEstimateNote` (`shared/widgets/estimate_note.dart` = the owner's rough-figures note, ONE place for the
  wording). Registry `morning_brief_three_things`. New-look Play bundle = `askodox-play-1733.aab` (run 733 on
  2858a66; owner on his phone: "came out well" -- first look only, QR scan not confirmed). Nothing else phone verified.
- `main` PR #527 + #529 + #533 + #537 (2026-11-27, owner "1"; Play bundle `askodox-play-1735.aab` = Live Build run 735 on 76f8fcd, public release `play-bundle-1735`): IN-APP VIDEO Q&A + PAID AUTO SEND -- (#527/#529) uploader pays ONCE for a video's study (AI Credits `video_study`), viewers read the stored study free (`video_study.answer` `use_model=False`), `video_ask_flow.py` next_step answered / product / ask_uploader, viewer messages the uploader in-app (`/api/videos/{id}/message`, generic pushes, no numbers). (#533) bills + baaki: MANUAL = owner's own WhatsApp, free for ever; AUTOMATIC = one `shop_message` use from the OWNER's AI Credits per message (`MIN_RATE_PAISE` 5 while charging ON, `AiCredits.price`, `shop_messages.charge/give_back`; too few credits = nothing sent, refused = given back); `pos_bill_auto.py` (settings `bills.auto_send`, `bills.auto_daily_per_shop`, `whatsapp_cloud` `bill_template_name`, bills < 24 h, ASKODOX users in-app free); reminders `auto.price_paise` + app switch price line. Meta bill template NOT approved yet. (#537) APP LINKS: askodox.com `/v/` `/s/` `/p/` open the app (manifest autoVerify, router redirect to '/'; Caddyfile `assetlinks.json` lists the Play app-signing SHA-256 ONLY, so sideloaded APKs do not verify; `/v/*` proxied to the backend). Nothing phone verified.
- Branch `claude/new-look-1b-all` (2026-11-27, owner "B" = all pages at once; after #530 palette + #531 guard):
  NEW LOOK ON FOR THE WHOLE APP -- 137 files, every hand-written light-UI colour mapped to the dark look (white ->
  card, near-white -> page, pale -> line / dark tint, dark inks -> soft white, strong colours -> their light
  shade, shadows stay black), `Colors.white` -> `AskodoxLook.sheet`, `askodoxNewLookOn` true (not a setting).
  Paper kept light (`AskodoxPaper` on the quick-bill picture and the two QR share pictures; QR poster, PDFs, print
  untouched). No Flutter in the sandbox: only CI saw it compile -- NOBODY HAS SEEN IT ON A SCREEN. Known weak spots
  to check on the phone: bright badges (amber / light green) with letters on them, pictures with white edges, pages
  drawn for a light page. Nothing phone verified.
- `main` PR #522 + #523 + #524 + #525 (2026-11-27, owner "1" / "merge"; server deploy 82f1db2 SUCCESS; NOT in any Play bundle; newest is still 1719): PAYMENT VOICE PAGE + WEB PREVIEW -- (#522) `PaymentAlertsBridge.saveVoiceKinds` / `readVoiceKinds` (the native `_call` swallows PlatformException, so a refused save used to look saved: the switch now goes back + SnackBar `askodoxVoiceSaveFailed`), sheet shows 4 kinds (`askodoxPrimaryVoiceIds` in, out, request, fake) + `askodoxVoiceMoreKinds` ("More (N)"), lock text `askodoxVoiceKindLocked-<id>`, ON / OFF word; onboarding step count `askodoxOnboardingStepCount` ("step N of 5" when the pre-stages are skipped, else of 8). (#523) manual workflow `web-build-preview.yml` (`workflow_dispatch`, `--no-web-resources-cdn`, release `web-preview-N` with `askodox-web-N.zip`). (#524) `Platform.environment` is not supported on web: bottom bar showed the "could not be shown" view (kIsWeb guard in `app_shell.dart`, `askodox_hub_icons.dart`). (#525) 8 px gap before the ON / OFF label (Telugu on 320 dp touched the sentence). LOCAL WEB TEST (cloud sandbox, no Flutter): serve the zip with `python3 -m http.server`, run `backend` with `ASKODOX_DEMO_LOGIN=yes` (demo 9999999999 / OTP 123456), drive with headless Chrome (playwright, `--no-sandbox`), route the production host to localhost:8000; Telugu glyphs need `fonts.gstatic.com/s/notosanstelugu/**` answered with `backend/app/assets/fonts/NotoSansTelugu-Bold.ttf`; other scripts show boxes (no font). Nothing phone verified.
- `main` PR #516 + #518 (2026-11-26, owner "1"; server deploy SUCCESS; Play bundle `askodox-play-1719.aab` = Live Build run 719 on 3de29f8; NOT in any bundle yet: #502, #503, the app side of #496): GUIDE JOURNEY -- onboarding `_pre` stages (location, 23 language boxes, helper intro, terms scroll-to-accept) before the unchanged `_step` flow; `guide_session.py` + `routes/guide_session.py` (`/api/me/guide-session*`, adaptive questions, facts only with consent, `plan(minutes)`, pause / resume, delete, `/api/me/guide-reminders`, `/api/me/feature-requests` + console view `featurerequests`); app `/guide-session` (`lib/features/guide_session/`), reminder chips above the chat (`AskodoxGuideReminderChips`, flag `askodoxGuideReminderChip` on in `main()`). Auto page arrangement, intro voice replay and the done push came in #556. Nothing phone verified.
- `main` PR #495 + #498 + #502 + #503 + #504 (2026-11-26, owner "1" / "merge the pending ones, no Play link now"; Play bundle
  `askodox-play-1708.aab` = Live Build run 708 on fa4260c holds #495 + #498 + chat speed #496 / #500 ONLY -- #502 / #503 need a new build):
  (#495) payment voice customer line = "free for YOU too" in 12 languages (never names a shop). (#498) real HDFC e-mail shape ("account
  ending 1234", payee in brackets after the VPA); a PROVEN debit (debit word + own account + 12-digit RRN) is stopped only by
  `noMoneyMoved` words, never by a mail's banner ad words; `spokenAccountName` = the voice never says "A/c" / digits; mail apps are never
  auto-added -- e-mail card `askodoxMineMailCard` on My phone payments. Skill rule 19. (#502) BILL PHOTO: selling price never demanded --
  a new item without one = `pos_products.buy_only` (never billed: `_issue` 400 `buy_only`; never on the customer menu / online listing;
  app `sellableProducts`; a price > 0 clears it); reader gets TODAY + `total_qty`; screen shows the bill date, row amounts, the rows'
  total; a quantity / rupee mismatch asks "save as it is?" (resend without `supplier_total_paise`). (#503) TRY-ON is not a page: Buy tile
  `b.tryon` removed (route `/try-on` + "Try it" on result cards stay); `image_studio.brand_strip` adds an ASKODOX strip under every
  try-on picture. (#504, another session) hard advice / guides on the reasoning model. OWNER QUEUE (asked 2026-11-26, NOT built): (1) no
  Guide chip / guide button / per-page mics -- ONE Ask button on every page that answers in place (central: `app.dart` overlay,
  `step_kit` `AskodoxStepBottom` mic, `AskodoxFillBar`, `AskodoxGuideChip`); (2) Items list + Add an item + Stock & barcodes = one tile;
  (3) calculator bill (qty x rate rows, share, print) inside Make a bill; (4) "Try it" on a shop's own items / cart (customer menu must
  show item photos first; kit `try_on` kind decides on_me / in_home); (5) a skill for app-wide one-command changes. Nothing phone verified.
- `main` PR #496 + #500 (2026-11-26, owner "1" + "do 1-4, no link now"; NO Play bundle yet -- the app side of #496 needs a build): CHAT SPEED
  rounds 4-5 -- chat calls send `thinking` off (Haiku `disabled`, Sonnet `between_tools`, `_quick_thinking`; the 5.5 models think by default:
  Haiku first word was 5-7 s), a 400 naming thinking / ttl is remembered and retried without it (`_refused_thinking`); fixed instructions cached
  1 h (`_content` ttl "1h", `_TTL_REFUSED` fallback); short plain replies = bubble, no answer card (`answer_card.build`); talk mode echo gap
  (`askodoxTalkEchoGap` 700 ms, counted in 350 ms loop ticks) + `askodoxTalkNoSpeechTimeout` 10 s. Skill `.claude/skills/askodox-chat-speed`
  (log lines + the rules that must stay). NOT built: shorter prompts for small talk, ElevenLabs streaming playback (decide after the phone
  test's new `first_token_ms` / `VOICE SPEAK` numbers). Nothing phone verified.
- `main` PR #497 (2026-11-26, owner "1" = build, then "1 merge, no link now"; NO Play bundle yet -- newest is still 1703, the app side
  needs a new build): (A) AI PLAN -- `ai_credits.py` `PLAN_DEFAULTS` (settings `plan`): Rs 10 free per INDIA day (ledger mode `free`, never a
  balance; `daily_free_days` 0 = for ever), a use takes the free part first then the pack (`usefree:` row for a use paid from both), first
  recharge +`first_bonus_pct` (100 = double, once; refund takes it back, never a second double), first recharge of a day +`daily_bonus_pct`
  (`bonus:` rows), `friend_joined` refill once a day (hooked in `redeem_referral_safely`), `status()` = percent bars + pace + bonus,
  `plan_estimate()`; GET `/api/me/ai-credits` `status`, GET `/admin/cc/ai-credits/plan`, console card `acPlanCard`. App `AskodoxAiBarsCard`
  (shown only when charging is ON; rupees only in the recharge part). Works only once staff turn charging ON with rates (still OFF in
  production). Play builds keep the recharge part hidden (Play payments policy); Play billing NOT built. Older ledger tests pass
  `plan` zeros. (B) PHONE HEALTH -- `phone_health.py` + POST `/api/me/phone-health/report` (`consent` true each time, fixed `CHECKS` only),
  console view `phonereports`; app `/phone-health` (`lib/features/phone_health/`, ☰ `askodoxMenu-phone`): own settings only from the
  payment-alerts `status`, maker families `askodoxPhoneFamily` + `askodoxBatterySteps` / `askodoxAutostartSteps`; no Kotlin change, no
  Accessibility. Not built: opening by itself when payment voice fails / setup stalls. (C) AUTOMATIONS -- `automations.py` +
  `routes/automations.py` (drafts only; `automation_dismissals` = వద్దు / ఇక చూపించకు; settings `automation.*` in `SETTING_BOUNDS`): habit
  (`/api/automations/buyer`, chip `askodoxOneTouch-habit`), bill reminder = app `askodoxAutoBillDues` into the native `dues` (needs My
  phone alerts on), low stock -> DRAFT PO + win-back list (`/api/pos/businesses/{id}/automations`, app `/pos/:id/automations`, chip
  `askodoxOneTouch-noticed`), console view `automations` (call list + staff-pressed help push, once per 7 days a shop), AI cost guard
  (periodic job `ai_cost_guard`, warns only; budget 0 = off). Backend 2029 pass. Nothing phone verified.
- `main` PR #493 (2026-11-26, owner "1"; Play bundle `askodox-play-1703.aab` = Live Build run 703 on 8c64a7a): PAYMENT VOICE -- (1) a late
  app notification of money the person SENT joins the bank's message up to 24 h, any order, unless names clash (`PaymentAlertParser.
  ownMoneyLate`, `OWN_OUT_LATE_MS`; owner: Rs 6,500 SMS 14:03, PhonePe 22:10 spoken again). (2) BANK ALERT E-MAIL = 3rd source: mail
  apps kind `email` (`isMailApp`; catalogue Gmail / Outlook / Samsung Email / Yahoo / Zoho), read only when `bankMail(sender)` AND the
  mail names the person's own account; `BANK_KINDS` sms + email = bank-confirmed; debits carry `rrn(text)` as reference; app hint
  `askodoxBankMailHint` (Gmail Notifications "All"). (3) wording: `A/C 1234XXXX1234` tails, card purchases (`cardSpent`, card's last 4 =
  account, shop after "at"), ATM "withdrawn", "refunded to your account". Account Aggregator NOT built (FIU needs a regulated entity;
  owner chose e-mail). Skill rules 17-18. Nothing phone verified.
- `main` PR #490 + #491 (2026-11-25, owner "finish this" + "1"; Play bundle `askodox-play-1701.aab` = Live Build run 701 on cb4ce24): (#490) FAMILY
  SHOPPING LIST `/me/family-list` (`family_lists.py` + `/api/me/family-lists`: one list per home made on first open, members by 10-digit number,
  invited numbers join on sign-in via `auth_accounts`, numbers shown as last 4 + `member_ref` hash, item open / done / paused, pushes to the others,
  "find nearby" -> chat, account deletion = leave) + BULK PRICE CHANGE `/pos/:id/prices` (`pos_bulk_price.py`, POST
  `/api/pos/businesses/{id}/prices/bulk` preview / apply in one tx with history + audit, `new_price` == Dart `askodoxBulkNewPrice`, never < ₹1,
  tiers / packs / online price untouched); one-touch chips `askodoxOneTouch-family` / `askodoxOneTouch-prices`. (#491) CHAT SPEED: hard turns route on
  the REASONING model (strongest model only for written guide / advice); logs `BRAIN TIMING ... level= search= plan_ms=` + `ASKODOX CLAUDE STREAM`
  (first_token_ms, cache_read); app first spoken part `askodoxFirstSpeechMax` 90 / talk 80 with a comma cut (`askodoxFirstChunkMin` 24);
  answer card `shownReplyIndexes` (no reply = primary label), grid tiles 3 lines shrink-to-fit. Nothing phone verified.
- `main` PR #488 (2026-11-25, owner "5 start" on design B9qtmKXMoH1pdzuvsJKk5u; Play bundle `askodox-play-1698.aab` = Live Build run 698 on fbad2b3,
  branch `play/bundle-1125d`): FINANCE ITEMS -- `finance_items.py` (tables `fin_meta` / `fin_docs` / `fin_qa` / `fin_callbacks` / `fin_misses`; an item is a
  `financial_offer` row of the item store) + `routes/finance_items.py`: staff upload the company's PDFs (pypdf) / photos (vision reader), text kept page by
  page (file not kept); `study` = AI points + Q&A, each kept only when its quote stands on the named page (`_quote_on_page`); `confirm` = staff checked ->
  only then customers see / ask (a new document un-checks); `ask` = answer from the pages with the page, or an executive's saved answer (labelled), else
  "not in the document" + call-back offer (misses counted in `fin_misses`, no person). Call back = sign-in + `consent` true, own `app-phone-` number only,
  staff list masked, `reveal` audited, number wiped on close, deleted with the account; staff task `finance_callback:<item>`. Staff Workspace tab
  "💼 Finance" (shown when `item_types` holds `financial_offer`). App `/finance/:id` (`finance_item_screen.dart`, 3 steps) + result card button
  `askodoxFinanceAskCard-<id>` (`UniversalMatch.itemType`). Log lines `ASKODOX FINANCE DOC|STUDY|ASK|CALLBACK`. Registry
  `finance_items_document_answers_callback`. Limits: scanned PDFs need page photos; ~28k characters of document per question. Nothing phone verified.
- `main` PR #485 (2026-11-25, owner "1"; Play bundle `askodox-play-1696.aab` = Live Build run 696 on 64b2026, branch `play/bundle-1125c`,
  holds #481-#485; design canvas 1uCjwAqSveuZsREavyp7bm "ఒక్క టచ్"): ONE TOUCH STRIP on the కొను / అమ్ము side pages (`money_home/one_touch.dart`,
  key `askodoxOneTouch`): Buy = `askodoxReorderOf` (last finished desk order -> `/order-desk?code=&kind=&cart=`, dine-in -> takeaway, ends on
  total + Send), need it now / compare / problem via `AskodoxChatRequest.ask`; Sell = owner open <-> paused switch (`setBusinessStatus`, Undo),
  `askodoxTodaySpoken` via the guide speaker, stock (desk menu), dues, flash offer (`/notices/new`), shop link; staff by permission.
  Registry `one_touch_buy_sell_strip`. Family list + bulk price change built in #490. Nothing phone verified.
- `main` PR #481-#484 (2026-11-25, owner "do 1-4, show a design for 5"; Play bundle `askodox-play-1694.aab` = Live Build run 694 on 873feb8, branch
  `play/bundle-1125b`): (#481) BAAKI AUTO WHATSAPP -- `pos_dues_followup.py` sends the day's reminder to customers NOT on ASKODOX from ASKODOX's own
  WhatsApp number only when staff set `dues.auto_whatsapp` = 1, the approved UTILITY template is configured (`whatsapp_cloud` `dues_template_name`, five
  body values: customer, shop, amount, pay date, bill link; `comms.send_whatsapp_named_template`) AND the shop OWNER switched it on (`PUT
  .../dues/auto`, `pos_due_settings`); cap `dues.auto_whatsapp_daily_per_shop` (30, `pos_due_auto_days`); a failed / over-cap send stays in the owner's
  one-tap list; no credits (free for ever). NOT usable until the Meta template is approved. (#482) SHOP LINK PHASE 2 -- public menu shows the shop's
  own item photos (`GET /s/{slug}/p/{product_id}`), installs from the link counted once (`POST /api/pos/shop-links/installed`, count kind `install`,
  a number only) via the Play Install Referrer (`MainActivity.readInstallReferrer`, gradle `com.android.installreferrer:installreferrer`,
  `shops/domain/shop_link_install.dart`), the shop opens once after sign-in; owner page shows installs (30 days). `otp-autofill-e2e` now seeds the
  guide intro as seen (the card covered the number field since #411); its "no Android consent prompt" failures stay the known flaky ones.
  (#483) GUIDE TOURS -- `live_work_tour`, `money_tour`, `bill_tour`, `dues_tour` (all info stops), auto-start by exact route or `:id` pattern
  (`askodoxAutoGuideIdFor`). (#484) ASK-NET -- `PaymentAlertParser.unreadBankMoney` + `askAbout`: a registered bank's SMS (own account + amount) the
  phone cannot read = ONE ❓ row + notification, answered in the row (in / out / not a payment), learned by `skeleton`; max 3 a day; skill rule 16; the
  consented shape upload is NOT built. Item 5 (finance items) was built in #488. Nothing phone verified.
- `main` PR #449 + #454 + #455 + #456 (2026-11-24, owner "don't stop, finish the remaining pages; no link needed now"): 3-STEP WORK PAGES BATCHES 15-21 --
  `desk_settings_steps_screens.dart` (Desk settings `/desk/:id/settings`), `desk_menu_steps_screens.dart` (Desk menu `/desk/:id/menu`: list, add by text),
  `printer_steps_screens.dart` (`/pos/:id/printer`), `biz_menu_steps_screens.dart` (`/biz/:id/menu*` sections), day report (`/biz/:id/reports/day` ->
  `AskodoxReportsStepsScreen(date)`), `att_setup_steps_screens.dart` (`/biz/:id/staff/setup`), `my_bills_steps_screen.dart` (`/me/bills`); old pages at `?full=1`.
  NOT converted then (several done in batches 25-36 below): kiosk (camera / face), shop advance / terms pages, hubs, `/me/payment-alerts`.
  Then batches 22-24 (PR #459 / #460 / #461): `my_deliveries_steps_screen.dart` (`/me/deliveries`), `branches_steps_screen.dart` (`/me/branches`),
  `agents_steps_screens.dart` (`/pos/:id/agents`, `/pos/:id/agents/:agent`); the owner's `/pos/:id/deliveries` was ALREADY 3-step (step kit). Old pages at `?full=1`.
  Then batches 25-36 (PR #464-#475, 2026-11-25, owner "Ok good go"), all in `lib/features/steps/presentation/`, old pages at `?full=1`:
  `my_work_steps_screen.dart` (`/me/work`), `hire_steps_screen.dart` (`/hire`), `catalogue_steps_screen.dart` (`/pos/:id/catalogue`),
  `payment_methods_steps_screen.dart` (`/me/payment-methods`), `buyer_agent_steps_screen.dart` (`/me/agent`; `/bills/:id` = `AskodoxBillHistoryStepsScreen(fullRoute:)`),
  Coming up `/me/dues` (`AskodoxUpcomingStepsScreen` in `money_screens.dart`), `order_track_steps_screen.dart` (`/order-desk/track/:oid`),
  `order_code_steps_screen.dart` (`/order-desk/enter`), `table_order_steps_screen.dart` (`/pos/:id/order/:oid`), `shop_chooser_steps_screen.dart` (`/pos`, `/crm`;
  `/pos/:id/crm/leads` without `?stage=` = Enquiries), `purchase_steps_screen.dart` (`/pos/:id/purchase/new`), `item_details_steps_screen.dart` (`/pos/:id/item/:pid`).
  Then batches 37-38 (PR #477 / #478, owner "Ok go"): `selfshop_steps_screens.dart` (`/pos/:id/selfshop` = `AskodoxSelfShopOwnerStepsScreen`,
  `/pos/:id/selfshop/:sid` = `AskodoxSelfShopCheckStepsScreen`: photo first, then the button becomes Bill; `/shop-scan` = `AskodoxShopScanStepsScreen`),
  `order_desk_steps_screen.dart` (`/order-desk`: items -> way -> total + Send order; tap = one more, hold = less / note; a chat cart opens the later step).
  STILL old pages (left on purpose): payment alerts / payment voice settings, kiosk (camera / face), shop advance + terms (consent), and the four big
  owner-shaped screens `/pos/:id` dashboard (a hub), `/pos/:id/sale` counter bill (owner layout 2026-11-23), `/me/payments` (four tiles), `/money`.
  Play bundle `askodox-play-1688.aab` = Live Build run 688 on 58dfc93 (branch `play/bundle-1125`) holds batches 1-38. Owner 2026-11-25: the three big-page
  designs (dashboard / payments / Money, artifact N7YST95Zv6eTpGzJzyPAsw) are KEPT AS A PLAN, not built -- decide after his test. Then the Money row sheet
  shows the row's own message for my-phone rows (`askodoxMoneyDetailMessage`, after bundle 1688). Nothing phone verified. Flaky: `test_profile_memory` (rerun the registry job);
  build-apk can fail on a Maven Central 429 while Gradle downloads (not our code -- rerun the job).
- `main` PR #452 (2026-11-24, owner "1"; Play bundle `askodox-play-1671.aab` = Live Build run 671 on 5e463b9, dispatched from branch `play/bundle-1124` because main merges kept cancelling main builds (concurrency group per ref); owner: one payment
  said twice (second message an hour later / two at once), voice cut before the last word then said again, 9 pm count 4-5 times):
  `pickSamePayment` checks the SAME reference before the same-app rule (same RRN from the same app / SMS app = same money);
  two apps of ONE kind join only WITH PROOF (same payer id / name or the very same text `messageKey`) within
  `SAME_KIND_APPS_MS` 10 min -- never on amount + time (owner: two customers can pay the same amount at once); payer id
  compared before '@'; `Row.apps` / `Row.textKeys` (event `merged_keys` / `text_keys`). Shop push vs this phone's own
  message: `claimHeard` pairs one local + one remote per shop + amount within 2 h (prefs `voice_heard`, was 2 min). Voice:
  `PaymentVoicePack.joinMp3` (frames only, no ID3 / Info frame mid-file) + `mp3DurationMs` -> `Player` limit; a voice already
  heard is never repeated (`sayAgainAfterFailure`). Night = ONE voice per phone (`nightTotal`, mark `night_said:<day>`).
  Skill rules 12-15. Bank SMS vs app notification amount-only 2 h join kept (owner asked whether to change it -- open).
  Nothing phone verified.
- `main` PR #438-#447 (2026-11-24, owner "remaining pages, all in order"; Play bundles `askodox-play-1650.aab` / `askodox-play-1655.aab` before these): 3-STEP WORK PAGES BATCHES 4-14 --
  `glance_steps_screens.dart` (Baaki reminders `/pos/:id/dues`, Bills `/pos/:id/invoices`, Stock `stock-report`, Cashbook, Reports),
  `report_steps_screens.dart` (GST, Purchase orders, Bill history, Sales), `account_steps_screens.dart` (customer / supplier account),
  `person_steps_screens.dart` (one staff member's month `/biz/:id/staff/person/:ref`, Night report settings), `collect_steps_screens.dart`
  (Collect by UPI), `invoice_steps_screens.dart` (one bill), `crm_steps_screens.dart` (CRM lead), `crm_more_steps_screens.dart` (complaint,
  customer history), `desk_qr_steps_screens.dart` (shop / table QR), `items_steps_screens.dart` (Items), `pos_staff_steps_screens.dart` (POS
  staff); every old page stays at `?full=1`. NOT converted (forms / pairing / settings): Desk menu + settings, Printer, `/biz/:id/menu*`,
  staff setup / kiosk, reports/day, hubs. Nothing phone verified. CI note: `AskodoxStepPersonRow` needs `onTap` (use `() {}`) and a SHORT
  `amount` word (the row overflows in the wide test font).
- `main` PR #434 + #435 + #436 (2026-11-24, owner "13 work pages, split 5 at a time, merge each after CI"; Play bundle `askodox-play-1650.aab` = Live Build run 650 on a51022a): 3-STEP WORK PAGES BATCHES 1-3 --
  `order_steps_screens.dart` (Live orders `/desk/:id`, Kitchen, Tables, Suppliers & purchases), `people_steps_screens.dart`
  (Customers, Enquiries `/pos/:id/crm`, Workers & team), `staff_steps_screens.dart` (Today's attendance, Salary); old pages at
  `?full=1` (CRM `?tab=` still opens the old page). Already 3-step, not rebuilt: Delivery, Today's post, Add an item (desk menu),
  Tasks. Still not 3-step: ~47 pages (31 glance, 21 settings, minus these). ASKODOX Lite steps 4-5 ON HOLD. Nothing phone verified.
- `main` PR #433 (2026-11-24, owner "finish the 2; Lite steps 4-5 = HOLD, do not build"): 3-STEP WORK PAGES -- `work_steps_screens.dart`
  (`AskodoxJobStepsScreen` job cards: one number + list, tap = next status / owner UPI QR, New job = what -> estimate -> token;
  `AskodoxMonthlyStepsScreen` who paid -> how much -> done; `AskodoxBookingStepsScreen` today's list, tap = status / QR); routes
  `/biz/:id/jobs|monthly|bookings` open the old pages at `?full=1`. Table / parcel / delivery bill pay sheet now passes `shopUpi`
  (owner's QR). ASKODOX Lite steps 4-5 are ON HOLD by the owner. Still not 3-step: the other ~60 pages (13 work, 31 glance,
  21 settings). Nothing phone verified.
- `main` PR #432 (2026-11-24, owner "finish the pending work, then bundle + link"): OWNER QR IN EVERY WAY -- `pos_collect_refs.py` + POST
  `/api/pos/businesses/{id}/collect/for` (job card balance / booking price / monthly due -> the OWNER's own UPI QR, one open QR per
  thing via `pos_payment_requests.ref_key`, +1 paise rule kept; `_tell_both` -> owner + the person who showed it, route
  `/pos/:id/payment-alerts`; owner confirm -> `settle` records it on the card / due); app `askodoxShowCollectQr`
  (`collect_qr_sheet.dart`) + buttons `askodoxJobQr-` / `askodoxMemberQr-` / `askodoxBookingQr-`. BRANCHES: `pos_branches.py`
  (`pos_branch_groups` / `pos_branch_members`, owner links his OWN shops; `sibling_ids` -> `pos_delivery_jobs._people` = one
  delivery pool; GET/PUT `/api/pos/me/branches`, `.../{group}/overview` today per branch + total); app `/me/branches`
  (`AskodoxBranchesScreen`, Seller page `s.branches` owner-only). Not built: Lite steps 4-5 (native), the 3-step design for the
  remaining pages; table / parcel bills use the counter pay sheet QR. Nothing phone verified.
- `main` PR #429 + #430 + #431 (2026-11-24, owner "finish 3-6, merge, link after everything"): ONE-SCREEN ANSWER CARD
  (#429, design WfPV8AhvZsPFqmwzYpfvap) -- capability `answer_card`: the brain writes spoken part + a `[[more]]` line +
  details (`answer_card.PROMPT_RULES` in routing + `_advise`); route `_answer_card` builds `card` (one fast `write_text`
  call, `answer_card.clean` validates: helplines / 10-13 digit numbers / https links present in the text only, fixed
  action kinds; `from_text` fallback); old apps get the reply without the mark. App `AskodoxAnswerCardView`
  (`answer_card_view.dart`): headline + voice, 4 icon tabs, swipe cards / tiles / checklist / steps, replies with in-card
  follow-ups, risk meter + coloured SMS + `openUpiApps` (MainActivity, opens apps only) + 3 don'ts + share; `_cardByTurn`,
  streaming shows / speaks only `askodoxStreamingSpokenPart`. LANGUAGE: `romanized_language.py` == Dart
  `romanized_language_tables.dart` (generated; drift test) + fixture `test/fixtures/romanized_language_cases.json`;
  server `reply_locale` overrides the app locale unless capability `lang_lock`; `reply_language` back to the app.
  Capabilities max 20. Rich reply: a tag after a bullet no longer prints a stray "-". WORKFORCE (#430 steps 1-2):
  `pos_delivery_jobs.py` (one line -> job card #order number, Google Routes cached per pair, ask free people, answers,
  give / first "now", colours `pos_work_status` free / busy / off, grey 3 h, red 23:00, cash per person, day report),
  `/pos/:id/deliveries` + `/me/deliveries`; owner-UPI collect: same open amount -> +1 paise, matched -> `_tell_both`.
  (#431 steps 3-6) `workforce.py` + `routes/workforce.py`: worker cards (18+, no phone) to every GST / Udyam business of a
  matching category (resource `work_types`, agency = all), invite / accept (joined = pos_members delivery), documents by
  the worker's one-time code view-only 10 min, customer `/hire` -> business + its FREE workers, self-taken = CASH (owner),
  refusing while free = minus point (1 star), share record, complaints, postings + live-face site attendance, ratings
  (done + paid, once a month per customer) + స్వతంత్రుడు badge (settings `workforce.*`). Plan + owner changes:
  `docs/WORKFORCE_PLAN.md` (no advice card; multi-branch shared pool NOT built). Backend 1979 pass. Nothing phone verified.
- `main` PR #425 (2026-11-24, owner "do all 4, merge after" -> "1"; Play bundle `askodox-play-1635.aab` = Live Build run 635
  on f887310): BUSINESS KIT -- 23 categories / 200 sub-categories (`business_kit.py`, Command Center resource `business_kit`,
  staff add rows, no code), one shop = many businesses (profile `more`), pages from the union of the ways of working,
  customer questions answered from the owner's answer only (`shop_qa`). ITEMS BY THEMSELVES: shelf / packet photo -> each item
  cut out with its photo (`read_shelf`), barcode -> name / brand / pack / MRP / photo (`product_master.py`, Open Food Facts).
  WAYS 3-6: bookings (slot or day), job cards (token, ready -> push / WhatsApp), monthly members (`pos_work.py`), enquiries
  = CRM up front; Buyer pages My bookings / My repairs & orders / My monthly. PHOTO TRY-ON: `POST /api/images/try-on` + `/try-on`
  + "Try it" on result cards. Backend 1943 pass, CI green. Nothing phone verified.
- `main` PR #423 + #424 (2026-11-24, owner "no more designs, merge and finish everything"): (#423) ☰ menu: Feedback + "Your
  idea" = ONE "సలహాలు & సూచనలు" / Ideas & suggestions (`askodoxMenu-ideas` -> `/me/ideas`); Customer care (`askodoxMenu-care`,
  `askodoxCareMenuValue`) opens the Home chat with `askodoxCareOpening` (AI-first care in `app_care.dart`, unsolved -> ticket
  email + Command Center); website support / report-a-problem links removed. (#424) PAID NOTIFICATIONS: `notice_broadcast.py`
  + `routes/notices.py` (`/api/notices/preview|mine|{id}|{id}/image`, POST `/api/notices`): anyone sends to own shop's
  followers (owner only) / people within 1-10 km (profile lat/lon) / both; rate `notices.rate_paise` (5) x people via
  `AiCredits.spend` (free while charging OFF; `refund_unused` for phones not reached); receivers: push kind `offers`
  (app switch), max `notices.per_day_receiver` (3) a day + 1 per sender, quiet 21:00-08:00 IST, no links / phone numbers,
  `talk_moderation` masks words; app ☰ `askodoxMenu-notify` -> `/notices/new` (subject -> AI design via `/api/images/edit`
  or own photo -> audience chips -> count + price -> Send, sent list), viewer `/notice/:id`. TODAY'S POST: the box is a
  subject, "AI design" (`askodoxShopPostDesignPrompt`) draws picture + greeting line, card keeps the shop + ASKODOX bar
  (post limit 2 MB). CUSTOMER SUGGESTIONS: `pos_customer_suggestions.py` (orders with phone + sent bills, not in the list,
  ✕ = `pos_customer_suggest_skips`) + GET/POST `.../customers/suggestions[/skip]`, strip `AskodoxCustomerSuggestions` on the
  Customer list. STAFF PAGE holds "Order alerts: who hears each step" (`askodoxStaffOrderAlerts` -> `/desk/:id/settings`);
  Seller pages `s.orderalerts` + `s.agents` removed. చెప్పు BUTTON: guide tab label "చెప్పు" / "Tell"; guide sheet top =
  `AskodoxCommandMic` (`command_mic.dart`: stops 2 s after speech / 6 s no speech, 3 s countdown with Stop / Change, then
  `AskodoxChatRequest.ask` + Home). LITE STEP 6: shop link GET `sms_text` (`ShopLinks.sms_card`, <= 160) + button
  `askodoxShopLinkSms` (sms: composer). TASKS: `rank_task_chips` (90 days, half weight / 14 days, x1.6 near this hour,
  usual person, pin / hide in `pos_task_chips`, day-one starters by template) + GET/PUT `.../tasks/chips`, chips strip
  `askodoxTaskChips`, person picked by face (`AskodoxStaffFace`, today's check-in photo). COUNTER ORDERS: Counter bill chips
  Bill now / Table / Parcel / Delivery (`pos_counter_orders.dart`) -> "To kitchen" = `deskStaffPlace` (source counter) ->
  Live orders (KOT, delivery person, bill). Also #421 (counter pay UPI QR + బాకీ). Lite step 4 (staff phones over Bluetooth)
  and step 5 (Lite app) NOT built. Nothing phone verified.
- `main` PR #411 (2026-11-23, owner "1"; in Play bundle `askodox-play-1625.aab` = Live Build run 45235830781 on 029e161, with
  #414; design artifact SpUyet3NmCbMqCQZNorWYE "ASKODOX గైడ్ ఆన్ / ఆఫ్"): GUIDE SWITCH -- `lib/features/guide/guide_switch.dart`:
  `askodoxGuideOnProvider` (prefs `askodox.guide.on.v1`, default OFF), `AskodoxGuideChip` (key `askodoxGuideSwitch`, grey
  "గైడ్ ఆఫ్" / gold "గైడ్ ఆన్", 2 s SnackBar banner) inside the header wordmark FittedBox (Phase 1; the header language chip
  is Phase 2 only -- language lives in the ☰ menu) and on the sign-in screen; `askodoxGuideIntroOnce` = one card on the
  first open (only when `askodoxGuideIntroEnabled`, set in `main()`), ON there starts the `signin` walkthrough at once.
  Engine: guide ON + no touch for `askodoxGuideIdle` (5 s) -> `askodoxAutoGuideRoutes` ('/onboarding' -> `signin`, '/' ->
  `home_tour`), each until finished once (prefs `askodox.guide.done.v1`) or stopped twice; the `signin` flow runs on the
  private sign-in route (`_pausedFor`) and never reads input; new step kind `info` (tour stop, moves on with "తర్వాత").
  New keys `askodoxLanguageContinue`, `askodoxComposerField`. Registry `guide_switch_idle_walkthrough`. Home tour stop 4
  targets `askodoxNavPayments` (Buyer side only). Next (not built): walkthroughs for Live Work / Money pages / bill / dues,
  voice in all 23 languages (guide speaks te / en). Nothing phone verified.
- `main` PR #415 (2026-11-24, owner "charging on + show users their bill + test with real users, no money cut";
  server deploy SUCCESS; Play bundle `askodox-play-1627.aab`, Live Build run 45248778919): TRIAL METER -- `ai_usage_meter` binds the signed-in user per request (`AiUsageUserMiddleware`, outermost,
  valid token only; `bind_user` / `current_user`; `Thread.start` + `ThreadPoolExecutor.submit` carry the id) and every
  metered provider call also writes `ai_usage_user_daily` (day / user / group chat|voice|web_search|image / uses = one per
  request + group / calls / cost_paise ESTIMATE). `user_usage` = value (cost x markup) today / month -> `usage` in GET
  `/api/me/ai-credits` when setting `show_usage` (default ON) -> app card `askodoxAiCreditsUsage` ("testing: nothing is
  deducted"); staff GET `/admin/cc/ai-credits/users` (masked last 4) + console AI Credits card + `show_usage` switch.
  Worker threads carry the user only via `ai_usage_meter.carry(fn)` (a global threading patch broke a video test).
  `PlatformRepository.update` now runs under BEGIN IMMEDIATE (lost-update race behind the flaky native-video DM test,
  `tests/test_platform_update_lock.py`). Real charging stays OFF (ON with no balance answers chat with a Recharge notice -- `test_ai_credits`). Not phone verified.
- `main` PR #414 (2026-11-23, in Play bundle 1625; owner: "I drop Report settings on Sales and it becomes a group; it must sit in
  THAT place, Buyer and Seller alike"): a page dropped on a page = `AskodoxLaunchLayout.placeAt` (takes the target's place, the rest
  shift), never a folder. Folders only from the page menu "Put in a folder" (`_folderSheet`: an own folder or another page); a drop on
  the middle of a folder the person already made still goes into it. Tests: `launcher_layout_test.dart`, `money_home_screen_test.dart` (+2).
- `main` PR #406 + #407 + #408 (2026-11-23, owner "1"; server deploy 8b5a5b3 SUCCESS; Play bundle `askodox-play-1619.aab`, Live Build run 45216267983): (#406) SORT WITH AI
  = `pos_menu_sort.sort_menu` numbers items once, 25 per part in parallel, missing items asked again, `_parse` skips a cut
  last line; `MenuSortJobs` (one running job per shop, 30 min) + `POST .../desk/menu/sort?background=1` / `GET` -> push
  when done. Counter bill: grid on top, folding cart only when not empty, command + search boxes BELOW above Total; pay sheet
  one tap for the typed amount + `askodoxPosAllDue`; `askodoxBillModeHow` (other_upi / bhim -> UPI, never "Other"); bottom
  bar 8 dp side padding (అమ్ము not cut). (#407) ACCOUNT SIDES: `AskodoxMoneyPlace.side` mine / shop / off,
  `PaymentAlertParser.accountSide` (suffix match, then app side) -> `routeByAccount` in `handle` (OFF = `account_off`, not
  read); accounts card "నా QR / ఖాతాలు" (switch per account, "whose is ••1234?", shop ON -> `moveAccountRows` this month's
  rows to the shop as `moved` events: owner only, <= 40 days, never spoken). Money = money pages only
  (`askodoxMoneySectionIds`); కొను / అమ్ము = shell branch 2 `/mode` (`AskodoxMoneyHomeScreen(section: 'side')`, search
  `askodoxSidePageSearch`), layouts per section (`.side` prefs keys). (#408) ATTENDANCE: own phone needs the real location
  (`require_location`; fake GPS `GeoPoint.mocked` -> 403 `mock_location` + owner told; no pin -> 409 `no_pin`, owner sets it
  in one tap; far -> 409 `far` unless `outside` = "ask the owner", note `outside`); coming in / half = live face check
  (`AskodoxLiveCheck`, `live_face_screen.dart`, google_mlkit_face_detection on the phone, random turn / nod / blink, method
  `face_live`, kiosk `kiosk_live`); older app = note `old_app`. Rule `.claude/rules/attendance.md`. Proves a live person, not
  WHICH person (no face matching). Nothing phone verified. Then #410 (owner "1", Play Console "significantly increases
  the size" on 1619 = 118.9 MB): the face model comes from Google Play services (`play-services-mlkit-face-detection`,
  bundled `com.google.mlkit:face-detection` excluded in `android/app/build.gradle.kts`, manifest
  `com.google.mlkit.vision.DEPENDENCIES` = face, guard `tests/test_android_app_size.py`) -> Play bundle
  `askodox-play-1621.aab` = 105.3 MB (1611 was 104.5 MB), Live Build run 45228699477.
- `main` PR #405 (2026-11-23, owner "step 3" = ASKODOX Lite step 3): NO NET CHAT --
  `home/domain/offline_questions.dart`: `askodoxOfflineAsk` (pure, money + time words te / hi / en) ->
  `askodoxOfflineAnswer` from the phone's own payment rows (today / yesterday / week / month, last, who paid; always
  says "phone's payment messages, not the bank balance"; phone voice); any other question -> `AskodoxHeldQuestions`
  (prefs `askodox.offline_questions.v1`, account-scoped, max 10, 24 h) and asked by itself when
  `AskodoxNetQuality` leaves offline (`_askHeldQuestions`, notification when the app is not in front). Strip above the
  composer `AskodoxOfflineAskStrip`. Steps 4-6 of ASKODOX Lite NOT built. Nothing phone verified.
- `main` PR #403 (2026-11-23, owner "2" = ASKODOX Lite step 2, choice A): LITE MODE --
  `lib/core/net/net_quality.dart`: `AskodoxNetQuality.instance` (ValueNotifier, started ONLY in `main()` with
  `askodoxHealthProbe` = `/health` timing; >= 2.5 s slow, failed / 6 s = offline, two readings < 1.5 s = good again,
  pure `askodoxNetAfter`; checked at start, on every send, every 20 s while Lite / 2 min otherwise). Home chat:
  `AskodoxLiteBanner` on top of the column; in Lite `_streamSpeaks` is false (text streams and shows at once),
  `_speakChunks` sets no reveal and shows chip `askodoxVoiceComing` until the first audio is here; result card photo =
  `AskodoxLiteImage` (tap to load). Steps 3-6 of ASKODOX Lite NOT built. Nothing phone verified.
- `main` PR #400 (2026-11-23, owner "1"; no Play bundle yet; owner phone: Jio recharge Rs 448 from ICICI, "debited for Rs
  448.00 ...; Jio Prepaid Recharge credited" = no voice, no row): `PaymentAlertParser.withoutPayee` drops the payee slot
  ("; NAME credited", "and Cr. to X", "and credited to X", a UPI id) from the DEBIT checks only, so words in a payee's
  name (recharge / emi / loan / offer / credited) never drop a debit; HDFC / Kotak "Sent Rs.X from" and BoB "Rs.X Dr. from
  A/C ... Cr. to" = the bank's own debit (BoB payee from "Cr. to"). The operator's "Recharge Successful" SMS stays
  ignored (reaches the recharged number). Skill rule 10. Parser gate +17 checks + one-row scenario. Nothing phone verified.
  Offered next (owner has not said "చేయి"): a ❓ net for bank SMS with an amount the parser cannot read (ask in / out /
  not a payment, learn the skeleton, shape-only upload with consent).
- `main` PR #399 (2026-11-23, owner "1"; Play bundle `askodox-play-1611.aab`, Live Build run 45132985124; owner "start the 6
  in order" on design artifact MUmbrCksUD9Mq1HR1ELT4U, ASKODOX Lite step 1 of 6 -- steps 2-6 (slow-net Lite mode, offline
  questions, staff phones over Bluetooth, Lite app, light shop page + SMS card) NOT built): NO NET = SAME VOICE -- `PaymentVoicePack.kt` (pure, in the parser gate): number words te / hi / en
  (`numberWords`, Indian system; te 1 = "ఒక్క", 100 = "వంద", 1xx = "నూట"), `packTexts` = number words + the words of EVERY
  sentence the phone speaks (from the same builders; gate `voicePackChecks` fails if any clip of any sentence is missing),
  `clipsFor` (part -> clips). `CloudVoice`: parts kept per voice + language (`payvoice/<voice>_<lang>/`, pack in `pack/`,
  never pruned), `warmPack` once per voice + language, `say(..., alt)`: fetch fails -> `offlineFiles` (heard parts + pack)
  -> the name-less `alt` -> phone voice last. Server header `X-ASKODOX-TTS-Voice-Id` -> `checkVoiceId` drops a voice's
  parts when the ElevenLabs voice changes (prefetch asks fresh first). ASKODOX LINES (all ON, switches `tune` / `hello` /
  `night` / `customer` in the Payment voice folder, `askodoxBrandVoiceKinds`): tune `res/raw/askodox_tune.ogg` replaces
  the chime (`Player.playTune`), hello before the day's first spoken payment, customer line from the 3rd payment max 2 a
  day 2 h apart (`brandChoice`, prefs `brand_*`), night count 21:00 (`night_at`) via AlarmManager -> receiver action
  `ACTION_NIGHT` (Play builds only declare the receiver) -> `nightCount` per side only when today had counted incoming
  payments (no payment = no voice, no notification). Voice language: first My phone visit / a shop's first settings save =
  app language, else the region from the location label (`voice_language.dart`), else the phone's. Nothing phone verified.
- `main` PR #398 (2026-11-23, owner "1"; in Play bundle `askodox-play-1611.aab`; owner "female voice for all languages, remove Automatic / Male / Female"):
  ONE APP VOICE = `elevenlabs_tts.APP_VOICE` (ElevenLabs "Chaitra G", lively Telugu female) for every reply / payment
  part in every language; `voice_for(lang, "automatic")` -> `app_voice_for` (override `ELEVENLABS_APP_VOICE_<LANG>` /
  `ELEVENLABS_APP_VOICE`); explicit genders stay only for product-video presenters. `/api/in-app/voice/speak` always asks
  "automatic" (older apps' male / female2 ignored, header echoes them), Sarvam fallback = female. App: Profile voice row
  gone, saved choice dropped on start; payment-alert voice dropdown -> fixed row (key `askodoxPayAlertVoice` kept), phone
  config voice "female"; Kotlin `CloudVoice` keys kept parts with `VOICE_CACHE_TAG` (old-voice parts never joined), phone
  voice fallback female. Nothing phone verified.
- `main` PR #396 (2026-11-23, owner "1"; in Play bundle `askodox-play-1611.aab`; owner phone: PhonePe "2 new completed transaction updates · A has
  sent ₹3,000 to your bank account HDFC Bank-NNNN · ₹3,360 has been sent to B" came 9.5 h after the ₹3,000 had come IN
  and was read as ONE message: row "❓ −₹3,000 · B", voice "B కి 3000 రూపాయలు వెళ్ళాయి"; owner "do it + late + sorry +
  an immediate 'check once' notification"): SUMMARIES -- `PaymentAlertParser.digestLines` / `digestLinesOf` (two or more
  lines / bullets that EACH carry an amount + a counting heading or bullets; the listener passes every piece of the
  notification, the fullest ONE is read, pieces are never added together); `parse` of a whole summary = Ignored; phone
  `handle` reads each line alone (`summaryKey` = line identity kept 2 days, `summaryTaken` = one row per line):
  `Msg.summary` joins the row of the same amount + direction up to `SUMMARY_MS` (48 h) before it, even a row the SAME
  app made, unless both names share no word (`namesClash`); joined = silent; no row = written (`from_summary`), said
  ONCE as "ఆలస్యంగా తెలిసింది: ..." (`late_in` / `late_out`, follows the in / out switch), never uploaded from a shop
  phone. UNSURE (❓ `doubtful`) app debit = `excluded` + doubt `wording` (not counted, not on the Money screen until the
  bank SMS or the person settles it), an ASKODOX notification AT ONCE ("check once"), after the 60 s wait the voice asks
  to check the bank balance (`unsure`) -- never "went out". SORRY: `setAsideOpposite` (bank SMS says the opposite within
  10 min) on a row already SPOKEN -> `saySorry` (`sorry_out` / `sorry_in` voice + notification, once). Voice kinds
  `check` / `sorry` have no switch yet (on). `recheckSummaries` sets aside rows an older build made from a summary (once).
  `accountTail` reads "HDFC Bank-1234". Parser gate 349 checks (made-up names; a real payer name was removed from the
  tests). Nothing phone verified.
- Branch `claude/free-shop-core-retention` (2026-11-23, owner "1+4 do" on the ProfitWell idea): (1) SHOP CORE FREE
  FOR EVER -- ONE list `shop_free_core.py` `FREE_FOREVER` (payment_voice, quick_bill, dues, sales_reports + the route
  patterns that ARE each tool, incl. `/api/in-app/voice/speak` where the phone fetches payment voice): `AiCredits`
  refuses a rate for them (400 `free_forever`), `reserve` answers free; `tests/test_shop_free_core.py` reads every
  such route handler and fails on a credits reserve / 402 / plan check; AI Credits console page shows the locked
  list; rule `.claude/rules/shop-free-core.md`. Nothing is shown to shops yet (where to say it = owner's decision).
  (4) SHOPS KEEP USING? -- `shop_retention.py` (roll-up `shop_activity_days`: a shop is active on an India day with
  a bill / payment / payment-voice event / day close / attendance / table order / purchase; MAX upserts, periodic job
  `shop_activity` 6 h + lazily on read, survives the 90-day event purge) + `GET /admin/cc/shop-retention`
  (analytics:view; shop names + the shop's counter number only with users:view, owner number masked) + console view
  `shopretention` "Shops వాడకం" (active 7 / 30, quiet, stopped, never used, week 1 / week 2 / month 2 kept -- None =
  too early, join-month table, 30-day trend, call lists). Backend 1882 pass. Not checked on production data.
- `main` PR #392 (2026-11-22, in Play bundle `askodox-play-1606.aab`, owner: PhonePe notification with the name came first but the
  voice had no name; the bank SMS came ~1 h later and was spoken AGAIN; SMS first + late notification also spoken
  twice): payer name now read from "NAME (id@ibl) sent you ₹X", "NAME sent you ₹X", title/text split (`payerOf`).
  The join decision moved to pure `PaymentAlertParser.pickSamePayment` (RRN 24 h; same payer handle / name 6 h;
  amount-only any order 2 h, was SMS 10 min after an app / app 60 min after an SMS; closest row wins; masked handles
  "*akar@ibl" now count; the shop's own id / e-mails are never the payer). `Sim()` scenarios of every reported case
  in `android/parser-tests`; the gate also runs on `AskodoxPaymentAlerts.kt`. New `.claude/rules/payment-alerts.md`
  + skill `.claude/skills/askodox-payment-alerts`. Nothing phone verified.
- `main` PR #394 (2026-11-23, Play bundle `askodox-play-1606.aab`, owner "Ok" on design artifact GyGuSkNsVrf6cxXQBZk7h4, PlayboxTV / Linktree idea):
  SHOP LINK -- one free public page per shop `askodox.com/s/<slug>` (`shop_links.py`: tables `shop_links` /
  `shop_link_aliases` (old names 301 -> new, printed posters keep working) / `shop_link_counts` (per day + kind, no
  customer identity); HTML `shop_link_pages.py`, NO script (CSP script-src 'none'; menu = plain GET form; call / UPI
  taps counted with `ping` -> `POST /s/{slug}/c/{kind}`); routes `routes/shop_links.py`: owner `GET|PUT
  /api/pos/businesses/{id}/link` (PUT owner ONLY; GET / check / stats need `reports`), public `/s/{slug}`,
  `/s/{slug}/order` (via=wa -> WhatsApp message page + app ask; via=app -> install steps, Play with
  `referrer=utm_source=shop_link&utm_campaign=<slug>`), `/s/{slug}/go/app|follow|join|map|chat` (counted 302).
  Menu = the front desk's `_menu`; pay = the owner's own default UPI (`payment_methods.pay_to`, no amount); offer /
  about refuse web links; paused / closed shops show but take no orders. Caddyfile `@askodox_shop_links path /s/*`.
  App: `/pos/:id/link` = `AskodoxShopLinkStepsScreen` (what to show -> colour + name checked live -> ✓ WhatsApp / copy /
  QR poster / open + 7-day counts), Seller Money page `s.link` (owner), biz page `customers.link`. Phase 2 (not built):
  app reads the install referrer + opens the shop, order tracking from the link, install counts, product photos.
  Fix (owner phone 2026-11-23, "WhatsApp number enduku?" with an EMPTY box): a shop from the short setup card has no
  phone -> GET returns `whatsapp_default` (shop phone, else the OWNER's own sign-in number, owner only), first save
  falls back the same way, the box explains where orders go. ORDERS INTO THE APP (owner "order ravataniki app vundhi"
  -> "into the app + WhatsApp backup"): the menu form POSTs `/s/{slug}/order`; via=shop = name + 10-digit phone (not
  OTP-checked, honeypot `website`, desk limit 3 running per phone, `MAX_LINK_ORDERS_PER_DAY` 150) -> `PosFrontDesk.place`
  as `weblink-<phone>` with source `shop_link` (added to `SOURCES`) -> the shop's Live orders (card tag 🔗); customer page
  `/s/{slug}/o/{token}` (`shop_link_orders`, meta refresh 20 s, cancel while placed, UPI with the bill amount once
  billed); via=wa = the old WhatsApp page, only when a WhatsApp number is set. Nothing phone verified.
- `main` PR #391 (2026-11-22, owner "1", owner test: 30-40 s before a spoken reply): SPEAK WHILE WRITING -- spoken turns
  (`askodoxSpeakTypedReplies` + `_streamSpeaks`) no longer hide the stream until the whole answer: `_liveFeed` queues each
  finished `askodoxSpeechChunks` part (last part only after `text_done` / the final), `_liveFetch` shares audio through
  `_earlyAudio` (first part's engine locks the rest), `_liveRun` plays + shows each part (`_streamingReply`); `_speakChunks(
  continueLive:)` waits for the part playing, then goes on from the first part not heard (`_liveHeard`; added words of the
  last heard part only; Stop / mute -> nothing more). Replay / resume never continue. Stream event `{"type":"text_done"}`
  (`_ReplyStream` -> `on_text.text_done`). ElevenLabs `DEFAULT_MODEL` eleven_v4_turbo, refused (400/404/422) -> eleven_v3
  once + 30 min rest (log `ASKODOX VOICE MODEL refused`). Routing JSON "reply" first; planner max_tokens 400; first Gemini
  photo read `thinking_budget=0` (next model keeps thinking). Registry `speak_while_writing`. Railway variable ELEVENLABS_TTS_MODEL
  OVERRIDES the code default (staged eleven_v4_turbo on 2026-11-22, a redeploy followed; the value is not readable --
  deploy log 2026-11-23: payment voice parts 413 ms / 790 ms uncached, was 5-13 s on eleven_v3). Nothing phone verified.
  ROUND 2 (PR "planner in parallel", owner "Ok go"): `_EarlyRoute` starts the routing call (fast model, no evidence) next
  to `_plan`; its reply waits in `_HeldText` until the planner says no search + not hard (then `take` releases it), else
  it is dropped (never shown) and routing runs again with grounding / the hard model. Never when `_needs_lookup` (the
  user's own words need live evidence) or the guide path. Timing log path `routed_early`.
- `main` PR #390 (2026-11-22, Play bundle `askodox-play-1603.aab`, owner: a JK-xxxxx-S "DEPOSIT SUCCESS ... A/c: <whole 10-digit number>
  Amount: Rs.8,551,00 Status: RECEIVED Open: bit.ly/.." SMS was said + counted as ₹8,55,100 received, "Bank SMS"):
  `PaymentAlertParser.fakeSigns` = public short link / broken comma groups (`wellGrouped`) / a whole account number
  after "A/c"; `looksFakeCredit` -> parse Ignored even over a confirmed wording (only "wrong -> came in" on it wins),
  `notice` = suspect (no amount when the amount is broken); phone `recheckFakes` turns rows an older build saved into
  ⚠️ info rows once per `FAKE_RULES`. Parser gate 278 checks, made-up numbers only. Nothing phone verified.
- `main` PR #389 (2026-11-22, Play bundle `askodox-play-1602.aab`, owner "సరే ఒకసారి ఇది చేయండి" on design artifact RGYB6de8vhoNeDwY3DBG9z
  page "3 స్టెప్స్"): SECOND PAGES IN 3 PIECES, JOBS IN 3 STEPS -- kit `lib/features/steps/presentation/step_kit.dart`
  (`AskodoxStepScaffold`: back = one step back, 1·2·3 bar, one big question, middle, `AskodoxStepBottom` = mic + ONE
  big button; ⋮ holds the rest; keypad / choice cards / ✓ / round actions) + pure rules `steps/domain/step_logic.dart`.
  Phase 1 replaces four routes, the old pages stay at `?full=1`: `/me/business/:id/bill` (`AskodoxBillStepsScreen`:
  item tiles tap = 1 / again = more / hold = weight, no items = amount pad -> cash / online / due (name + pay date) /
  part cash -> ✓ WhatsApp + print; mic = `askodoxParsePosOrder` fills tiles + `askodoxSpokenPayMethod` pre-selects,
  never bills by itself), `/biz/:id/money/dues` (`AskodoxDuesStepsScreen`: who -> keypad -> ✓ receipt; one payment
  over the bills oldest first = `billSettle(amountPaise:)`), `/biz/:id/staff/checkin` (`AskodoxCheckInStepsScreen`:
  round button from the caller's own day = attendance today `me` (new, owner included) -> phone lock / selfie -> ✓),
  `/pos/:id/day` (`AskodoxDayStepsScreen`: online right? -> drawer keypad, asks once (final) -> ✓ + WhatsApp).
  Next phases (not built): the other 13 work pages, 31 glance pages, 21 setting pages. Nothing phone verified.
- `main` PR #387 (2026-11-22, owner "Ok start work" on the Money / ☰ design artifact VJpPz7Ckp6yh7CiCZ4v3Zf): MONEY ON BOTH
  SIDES -- bottom bar Home · Live Work · Ask · Money · Buy|Sell (Seller said "Shop"; keys stay `askodoxNavPayments` Buyer /
  `askodoxNavShop` Seller), Money = shell branch 1 `/money-home` (`AskodoxMoneyHomeScreen`, `lib/features/money_home/`; old
  `/search` = top-level redirect); the switch stays on the tab in view. Buyer = own money card (this month on this phone ->
  `/money?owner=me&lock=1`) + pages; Seller = shop chooser (owner + staff shops, `askodoxMyShopsProvider`,
  `askodoxMoneyShopProvider`), today's sales / dues / new orders (-> `/money?owner=<id>&lock=1`), the shop's tools from
  `askodoxSellerPages` (role perms via `askodoxBizAllowed`, food-only tables / kitchen, Phase 1 `askodoxRouteShownNow`),
  first time = `AskodoxShopSetupCard` (name + state + kind template). Phone-style pages = `AskodoxLaunchLayout` (folders,
  move, hide never delete, fitTo adds new pages at the end, Reset), saved per side and PER SHOP (prefs
  `askodox.money.layout.v1.buyer|seller`, account-scoped); press and hold arranges, the card's place shows the arranging
  panel (the grid never moves under the finger). ☰ = `AskodoxMenuBox` dropping from the TOP (`showGeneralDialog`), per side:
  person card (`askodoxMenu-more`) or shop card + `askodoxMenu-mybusiness`, history / language (`askodoxApplyLanguage`, shared
  with the header chip) / location / notifications / AI Credits / settings / feedback / idea, company pages
  (`askodoxCompanyLinks`, askodox.com), Sign in / Logout. PAYMENT VOICE FOLDER (`payment_voice_sheet.dart`): 11 kinds on my
  phone, 4 on a shop counter; native `voiceOn` / `setVoiceKinds` / `voiceKinds` / `speakKind` (prefs
  `voice_kinds_personal|shop`), "fake" always on, "out" follows announce_debits unless chosen; paid bill / EMI speaks
  `billPaidParts`. Parser: cashback / interest landed = Accepted(bonus) (offers never), "cancelled" in reject, notices
  `cancelled` / `autopay` / `autopay_off` / `request` (`noticeParts`, `voiceKindOf`, never received words). Parser gate 256
  checks. Nothing phone verified. ROUND 2 (PR #388, owner "pages in a group don't move / any page as a Home chat
  shortcut / I am a businessman AND an employee / don't group anything"): shipped screens are FLAT (old app folders
  `askodoxRetiredFolderIds` dissolve on load, user folders `u*` stay); press-hold-release = page menu (pin above the Home
  chat via `askodoxOfferChatPin` -- the same 5 pins for everyone, id `money:<shop|me>:<page>`, route `pinRoute`; move; take
  out; hide), press-hold-move = arrange; an open folder = in-screen panel (`_folderPanel`, drag inside = `moveInFolder`,
  drag out = the panel fades + `_loosen`/`takeOut`). New routes `/payment-voice[?shop=]`, `/me/dues`; pins open tabs with
  `askodoxOpenPinRoute`; `/profile?view=settings`. Seller pages per shop = the person's side: `_SellerSpec.who`
  owner / self / staff / all + owner ticks (`tools`, else role perms); staff own month = `/biz/:id/staff/person/me`
  (read only).
- `main` PR #386 (2026-11-22, owner HDFC "Bill Paid!" SMS + "bill payment is a payment too, bill generated etc."):
  PAID BILLS ARE PAYMENTS -- `PaymentAlertParser.paidBill` (bill / premium / EMI / instalment / challan + "paid" /
  "payment successful", or "... paid / successful ... from your A/c XX1234" -> `Outgoing(bill, ownAccount)`, party via
  `billPayee`), `paidOut` ("Payment of ₹962 to X successful" = the PAYER's message; was read as IN), guards `billNotPaid` /
  `billToMe` / `stillDue` / `paidByOther`; `outgoingOrIgnored`: a strong debit word keeps a debit whatever it was FOR
  (`purposeWords` emi / loan / recharge / bill pay -- they were dropped; not when credited / disbursed / will be);
  `serviceAck` (boards naming SC / USC / consumer no, card issuers, insurers, lenders) never with `fromOther`;
  `dueReminder` ("ignore if already paid", 25-Nov-2026, the date after "due / pay by" wins, sender id -> company name).
  Phone: kind `billpay` = the bank's own "Bill Paid ... from your account" SMS (bank-confirmed, `SIDE_KINDS` with
  `biller`: joins the bank's debit SMS within 10 min + app message + company receipt into ONE row; same kind never
  joins); a bill that came = due row + an `info` bill note with `due_date` (`askodoxBillNote`). App:
  `askodoxDueSuggestions` skips a due already paid, `_powerBoard` (board initials -> Current). Parser gate = 201 checks
  with made-up numbers ONLY (public repo: never the owner's service numbers / account tail). Nothing phone verified.
- `main` PR #383 (2026-11-21, owner "6, 7 + design, then merge + aab"; Play bundle `askodox-play-1590.aab`, Live Build run 44932718383; server deploy SUCCESS) + round 2 (2026-11-22, owner "finish all": Buyer Money = `/me/payments?mine=1` (`mineOnly`: own phone only), Seller greeting, reply `switch_mode` -> chip `askodoxSwitchMode-*` (`switch_mode_offer`, `askodoxSetSellerMode`), `RESULT_CARD_RULES`; PR #384, Play bundle `askodox-play-1592.aab`) + round 3 (2026-11-22, owner "start": header chip `askodoxHeaderModeChip` inside the wordmark FittedBox, `GUIDE_FRIEND_RULES` in how-to answers, Meta Page login `routes/meta_oauth.py` `/meta/oauth/start|callback` from old PR #259 -- needs `META_APP_ID` / `META_APP_SECRET`, stores no token): BUY / SELL SWITCH --
  `askodoxSellerModeProvider` (false = Buyer; kept on the phone under `askodoxSellerModePrefsKey`), bottom bar = Home ·
  Live Work (`askodoxNavLiveWork`, `/work`) · Ask · Money (Buyer) / Shop (Seller, `/me/business`) · switch
  (`askodoxNavHistory`, where Tools was; Tools / settings open from the ☰ menu). "ASKODOX Club" and the header game pill
  are gone in Phase 1. Chat sends `buyer_mode` / `seller_mode` (`app_mode_rules`; seller also `shopping_tools`; no other
  shops' menus for an unnamed item in Seller mode). LIVE WORK DOT = `live_work_status.dart` (green blink = steps in the
  last 5 min, grey, red "!" after a failed reading); the shell reads the step counter once a minute only when a job is
  chosen and an earlier reading exists. BRAIN: `FRIEND_REASONING_RULES` (seven category-free ways: fit to their life,
  work backwards, another way, who really pays, turn it around, odd questions, the sum behind it; verdict first) after
  `DECISION_GUIDANCE_RULES` and in `_advise`; how-to guides keep `GUIDE_ANSWER_RULES`. RESULTS: asked-for sections
  (`requested_groups`) come third, after `local` + `affiliate`, unless staff fixed `section_order`. Guide step
  `_profile` now points at the header Menu. Nothing phone verified; no live before / after answer comparison.
- `main` PR #381 (2026-11-21, owner "2 voices + ElevenLabs not coming + Rs 3,000 minus"; server deploy f83c576 SUCCESS;
  Play bundle `askodox-play-1588.aab`, Live Build run 44913389941):
  ONE VOICE PER REPLY -- `/api/in-app/voice/speak` takes `engine` (''|elevenlabs|sarvam; elevenlabs waits 20 s and never
  answers with Sarvam), app `_speakChunks` locks the first part's engine (`askodoxAudioEngine` Expando on the bytes);
  log `ASKODOX VOICE SPEAK` (status / ms / locked / cache). Cause found in logs: eleven_v3 > 8 s on some parts -> that part
  Sarvam. ElevenLabs lines <= 160 chars kept on the volume `tts_cache/` (every phone, restarts). PAYMENT VOICE: parts
  fetched in parallel with engine=elevenlabs, 6.5 s budget (was 3.5 s serial -> phone voice), common amounts warmed.
  BANK SMS WINS (personal phone): `rejectView` ("sent/paid/credited to your" = incoming), doubtful debits (❓),
  `setAsideOpposite` / `bankSaysOpposite` (10 min, rows `excluded` + `doubt`), app debits wait 60 s (`spoken` waiting /
  skipped_bank), rows keep `raw_title` / `raw_text` (phone only, never uploaded), row sheet "తప్పు" -> `correctEvent`
  -> `learned_kinds` by `PaymentAlertParser.skeleton`. Totals / ledger skip `excluded`. BILLER ACKS ("Thank you for the
  payment of Rs 3081 for your Airtel number", AD-AIRTEL-S passes `isBankSender`) = Outgoing `biller` (kind "biller", joins
  the bank's debit SMS from the same SMS app) -- they were spoken as money RECEIVED. NOTICES: `PaymentAlertParser.notice`
  (refund_started / pending / failed / bill / suspect) -> `saveNotice` "info" rows (excluded, never spoken; suspect also
  notifies), app `askodoxNoticeNote`; "initiated / processing / will be credited" are in `reject`; a LANDED refund =
  Accepted(refund); TRAI `-P` sender ids ignored (`isPromoSender`). Nothing phone verified.
- `main` PR #375 (2026-11-21, owner "mothma finish, aab"): STUDIO STEP 1 -- a pasted store / Wishlink link in the search
  -> `AffiliateCatalog.find_by_link` (canonical key / product id, or the stored `affiliate_url` host + path) -> that LIVE item is
  the ONLY catalog card (`_marketplace_and_catalog` status `link_match`). Bottom-bar Shopping switch labelled "ASKODOX Club"
  (keys unchanged); staff form "🔗 For your reference". Owner rule (2026-12-15, replaces the 2026-11-21 "no Affiliate words"): the ONE word "Affiliate" on commission items in the app, `/p` and `/shop`, no commission line in the app (Details says "Affiliate link"; the explanation is on the website)
  (catalog `disclosure` = "" for products; partner campaigns + Sponsored keep labels); disclosure = footer "నిబంధనలు" link to
  askodox.com/affiliate-disclosure (`product_pages.TERMS_URL`). Share captions still carry #Affiliate (store rule).
  Follow-up PR: routing = `affiliate` whenever an `affiliate_url` exists and commission is not INACTIVE (UNKNOWN used to
  open the plain store link); `is_block_page_title` rows are ineligible (old "Access Denied" items); compare with one card
  on screen returns null in `askodoxAnswerFollowUp` -> normal search; deploy log `ASKODOX LINK MATCH`. Normal name searches
  stay as they are (owner: ours appears among the regular results).
  Staff "For your reference" form: AI video tick OFF by default (owner: video not needed now), Category / Brand / Sizes
  (-> `variants`) boxes filled from photos; catalog search also matches `description`.
  COLLECTION VIDEO (owner 2026-11-21, Meesho Magic Club style): `collection_video.py` + `POST /admin/cc/workspace/collections/
  ai-video` (2-5 LIVE items, any store; ASKODOX on top, `clean_theme` Latin-only title, per-item photos zoom + name + ₹ tag;
  fixed name+price voice via `product_video.synthesize`; reel `collection` ids; log `ASKODOX COLLECTION VIDEO`; shares the
  AI video daily cap). Share texts (single + collection) add `whatsapp` status; Meesho items -> `@meeshoapp` and NO buy link on
  WhatsApp (`MEESHO_WA_NOTE`: staff paste the Share & Earn link). Staff UI: My items "🎞️ Collection వీడియో".
  STUDIO round 1: `studio_store.py` (tables `studio_purchases` / `studio_accounts` / `studio_reminders`, paise, IST) +
  `routes/studio.py` (`/admin/cc/workspace/studio*`, staff own / publishers all) + staff tab "🎥 Studio" (home tiles,
  filters, buy form, stage / return / keep) + periodic job `studio_reminders` (30 min; log `ASKODOX STUDIO REMINDERS`).
  STUDIO round 2: `studio_video.py` (tips table by kind, `STORE_RULES` rows (Meesho; others `DEFAULT_RULES`), `checklist`,
  `script` = fixed intro / staff line / price line / fixed outro, `voice_files` cache table `studio_voice_cache` by exact text,
  `captions`, ffmpeg `render`: staff video 720x1280 + overlay PNG + voice + 2.5 s end card) + routes .../video (vertical
  <= 61 s, 80 MB), /edit (background, log `ASKODOX STUDIO EDIT`), /checks, /publish (422 names what is missing), /posted,
  staff-only /media/{raw|edited} (page fetches as blob), public `/media/studio/{32hex}.mp4` only after Publish. Columns
  added by `studio_store.MIGRATIONS`. Staff UI: "🎬 వీడియో" panel per Studio product. Nothing phone verified.
  STUDIO round 3: `studio_earnings` (one row per product + source + month, owner / publishers type it), `money()` (cost =
  kept + return fee + `voice_paise`; profit = confirmed - cost; best kinds; staff own only), `studio_unlocks` + `UNLOCKS`
  targets, Monday 10:00 IST commission push in `send_reminders`, setting `studio.voice_line_cost` (₹3); routes
  /studio/money, /studio/earnings, /studio/unlocks; UI "💰 లెక్కలు" / "🔓 Unlock". Studio spec 1-10 all built.
  NEXT (owner order): payment fix (PhonePe app row vs bank SMS: SMS wins, ❓ + 60 s wait, "wrong" button, raw
  message kept), product documents (PDF / images) + AI answers + consented callback to an executive.
- `main` PR #373 (2026-11-20, owner "Go"; Play bundle `askodox-play-1582.aab`, Live Build run 44748094784; server + website deploy SUCCESS, askodox.com/shop probe 200): AFFILIATE IN 4 STEPS -- Staff Workspace "🔗 Affiliate product" form (`affForm`): link is
  NEVER opened, store chosen from the link host, photos -> `POST /admin/cc/workspace/fill-from-photos`
  (`affiliate_publish.read_product_photos`, never a price) -> staff price -> Publish + AI video (`store` passed). The AI
  video also writes DM answers (`affiliate_publish.write_faq`, stored in `reel.faq` with `reel.reviews` / `reel.store`).
  Videos tab "📤 షేర్": `GET .../reels/{id}/share` = Facebook / Instagram / YouTube texts (+#Affiliate; Instagram + Shorts
  point to askodox.com/shop because their caption links are not clickable), DM answers, download (ACTIVE only), clicks.
  Public pages `routes/product_pages.py` (+ `services/product_pages.py`): `/p/{id}` (LIVE only, video / rating / points /
  FAQ, "Affiliate" label), `/p/{id}/buy?from=fb|ig|yt|wa|app|web` (counted in `product_page_clicks`, 302 to the commission
  link), `/shop`; proxied on askodox.com (`website/server/Caddyfile` `@askodox_picks`). Old "fetch the store page" form is
  under "పాత పద్ధతి". Log lines now print: `ASKODOX WORKSPACE PHONE_READ`, `ASKODOX WORKSPACE PHOTO_FILL`, `ASKODOX AI VIDEO`
  (app loggers at INFO never reached Railway). Nothing phone verified.
- `main` PR #371 (2026-11-20, owner "change the staff product way + videos, quick"; Play bundle `askodox-play-1581.aab`, Live Build run 44730164475; server deploy SUCCESS): Staff Workspace AI PRODUCT VIDEO --
  `product_video.py` (script from the item record + read reviews only via `write_text`; `clean_script` drops
  first-person use claims / review scenes without reviews; children never speak; ElevenLabs -> Sarvam -> captions only;
  presenter circle "AI ప్రజెంటర్" from `assets/presenters` (11 owner-made models) or the product talking; rating card +
  "కొన్నవాళ్లు ఏమన్నారు" card; end card) + routes `POST /admin/cc/workspace/reviews/read`, `POST .../items/{id}/ai-video`
  (store photos copied temporarily; DRAFT -> PENDING_REVIEW in 🎬 Videos tab; daily cap `video_ai.daily_max` 40;
  log line `ASKODOX AI VIDEO`). Staff page: review screenshots + "🎬 30 సెకన్ల AI వీడియో" tick on store-link and own
  forms, 🎬 AI వీడియో in My items, Videos tab shown. Also My phone payments: debit SMS rows lose the wrong ⏳ and
  categories match whole payee words only ("Messages" -> "mess" -> Food & hotel bug). Nothing phone verified.
- `main` PR #369 (2026-11-20, owner "Go -- finish all, one build"): PAYMENT VOICE STUCK FIX -- one clip that never finished kept
  every later payment on "Speaking..." (owner phone from 08:08): `Player` watchdog (length + 4 s) + audio focus + busy > 40 s
  restart, `Speaker` start-up 8 s / utterance 12 s limits, `CloudVoice.say` ONE answer in 45 s (else "stuck" + `beep()` on
  STREAM_ALARM), acks honest (`duplicate_local`, `stuck`, `detail` = vol / output / played_ms in the `ASKODOX PAYALERT ACK`
  line), phone rows "pending" > 2 min show "stuck"; staff phones join their shops by themselves at app start (`joinShop`,
  `askodoxJoinStaffShopVoices`); per-staff tools (`pos_members.tools`, `TOOL_PERMISSIONS`, permissions = role AND ticks;
  migration: older non-manager staff -> payment sound + one job screen; app mirror `pos_staff_tools.dart`); baaki reminders
  (`pos_dues_followup.reminders/set_date/mark_sent`, `/pos/:id/dues`, pay date default 7 days, 3 days before -> the date,
  once a day, owner push + WhatsApp text with pay link, quick bill date chips); item tiles = emoji from the name
  (`pos_item_icons.dart`) + menu number, number search / spoken "20 నంబర్ 2"; `PUT /online` saves at once (listings in a
  thread); POS network text never claims a kept bill + one silent retry for GET / PUT; `askodox_self.py` (sound-alikes ->
  ASKODOX in transcript + brain, facts from `chat_actions.CATALOG`, no live lookup); chat opens the named screen
  (`askodoxAutoOpenAppActions`, capability `auto_open`, `/my-shop/sale?say=`); first open asks location once
  (`LocationController.askOnStart`); Play builds declare REQUEST_IGNORE_BATTERY_OPTIMIZATIONS (one-tap dialog). Nothing
  phone verified.
- `main` PR #367 (2026-11-20, owner "pending andhuku chayaledu"; Play bundle `askodox-play-1577.aab`, Live Build run 44652076812): My phone
  payments = four tiles (History / Apps / Accounts / Language-voice, `askodoxMineTile-*`, one part open at a time; `askodoxMineMore` still
  shows when none is open); quick bill = sticky bottom bar (Total + QR + Make bill, `askodoxQuickBillSticky*`) and "Both" is the fourth pay
  button (`askodoxQuickBillSplit`). Nothing phone verified.
- `main` PR #364 + #366 (2026-11-20, owner "finish everything" / "Go"): packet photo -> new-item form (`pos_bill_photo.read_product`,
  `/products/photo`); counter offers per item (`pos_products.offer` bxgy / percent) and COMBOS (`pos_businesses.combos`, `/combos`,
  `pos_combo_sheet.dart`): `PosStore.offer_discount` / `combo_shares` == app `askodoxOfferDiscount` / `askodoxComboShares` (keep equal),
  applied as LINE DISCOUNTS by the sale screen (`_applyOffers`) and by `PosRestaurant.bill` via `order_discounts` (table / parcel /
  delivery orders); no stacking (combo share wins); pre-order on a reserved table (`reservation_id` in desk `place`); shop people get
  a "Running orders (n)" chip; attendance action `half`, a day under half the shift = half, shop holidays (`pos_att_holidays`, paid
  for monthly salary) + `pos_staff_bonus`; payalert FCM data ttl 1800 s. NOT built: automatic calls / WhatsApp for baaki, Bill page
  redesign, tiles on My phone payments. Nothing phone verified.
- `main` PR #361 + #362 (2026-11-20, owner "start"; Play bundle from Live Build run 44589361201): pins = 5, movable, any header-menu
  page (`chat_pins.dart`); every shop tool by talking / pin via `/my-shop/<tool>` (`pos_shop_tool_screen.dart`, chat rows `shop_*` in
  PHASE1_KEYS); chat shop menu = asked items (`focus`), three ways always, compact - n +; reply words appear WITH the voice in the real
  app (`askodoxSpeakTypedReplies`); payment alerts: a staff member never sees other staff, staff payments default to the owner only,
  `ASKODOX PUSH DATA` / `ASKODOX PAYALERT ACK` lines in the deploy log; running order / reserved table chip above the chat
  (`askodoxLiveOrdersProvider`, on only in `main()`); supplier bill photo (`pos_bill_photo.py`, `/purchases/photo` + `/from-photo`, review
  screen pushed from the purchase page -- no router path); baaki follow-up job (`pos_dues_followup.py`, customer "I will pay on" in My
  bills, in-app pushes only); daily expiry push (`expiring_soon_all`); table reservation (`pos_reservations.py`, 90 min slot, 15 min hold,
  sheets in `pos_reservation_sheets.dart`). Staff attendance + salary already existed (`pos_attendance.py`). Nothing phone verified.
- `main` PR #351-#359 (2026-11-19, owner "1"; Play bundle `askodox-play-1567.aab`, Live Build run 44560273135): QR poster, ASKODOX
  Shopping bottom-bar switch (green / grey; `shopping_mode` + `shopping_tools` capabilities add pos_bill / crm / my_bills / money /
  payments to the Phase 1 chat catalogue), tile drag + pin button on shop tiles (existing `chat_pins.dart`), live barcode scan
  (`camera_android` pinned; camera features optional), money answers from the phone's own records, sign-in = Firebase SMS first
  (`_firebaseWhenServerSilent`, server/WhatsApp failure -> Firebase at once; verify errors report plugin-code), every reply text + voice
  (`askodoxSpeakTypedReplies`, set in `main()`; Mute is the only off), no `[S#]` markers / sources list in replies
  (`live_lookup.strip_source_markers`, app `askodoxWithoutSources`), no empty bill card. Nothing phone verified.
- `main` PR #337 (2026-11-17, owner "1"): payment voice -- the FIRST message (bank SMS or app notification) speaks at once
  (no wait for a name); the other joins silently (`PaymentAlertParser.samePaymentWindow`: same UPI ref, or same amount from a
  kind the row lacks -- app up to 60 min after the SMS, SMS within 10 min of the app, two apps 30 min; different payer handles
  never join; two SMS never join). Registered sender (`isBankSender`, XX-NAME[-S/-T/-G]) = `bank_confirmed` on the phone row
  (history "✅ బ్యాంక్ SMS నిర్ధారించింది"). Server still `notification_unverified`. Not phone verified.
- `main` PR #336 (2026-11-16, owner "1"): one catalogue, three roles -- `pos_bills.py` (item numbers `pos_products.item_no`,
  pay app `pos_payments.app`, send bill to a typed number: ASKODOX user -> "My bills" `/me/bills` + push, else WhatsApp +
  public page `/b/{token}`; settle later = `bill_settle` payment row; history `/bills/:id`); parcel / delivery app orders billed
  unpaid on accept; menu photo = one fast Gemini call per photo in parallel (phone waits 90 s); payment double sound fixed on
  the notification's own time (> 2 min late = saved, not spoken); chat `shop_menu` card (named shop -> menu, quick order);
  order code QR scan + shop-name search; table requests `pos_desk_requests.py` (water / gravy / onions / bill / call waiter,
  shop's own list, waiter banner on the desk) + per-item notes. Nothing phone verified.
- `main` `be27836` (2026-11-16): #331 / #332 / #333 / #334 merged (production deploy of `91c07d2` = #333 SUCCESS). Front desk
  (`pos_frontdesk.py`, `/desk/:id`, `/order-desk`), spoken menu, real quick bill, business name rule, speak-to-fill mic
  (`AskodoxFillBar` + `POST /api/pos/form-fill`, on quick bill / menu / shop setup), My phone payments = one "Turn all on" card +
  "More settings", talk mode ends by voice level (`voice_endpointing.dart` speech peak) + silence 1.8 s + capability
  `talk_brief` (2 short sentences) + timing line in the talk overlay + `in_app_voice_speak` log. Play bundle from Live Build
  run 43771803509 (include_payment_alerts). Nothing phone verified.
- `main` `8b5ec95` (2026-11-12, server deployed SUCCESS on Railway): payment alerts round -- #315 CI pins Flutter 3.47.9
  (stable 3.50.0 broke analyze + AGP); #316 parser reads PhonePe "X sent ₹N to you"; #317 one-question setup card
  (`domain/payment_alert_setup.dart`, payment-app notifications + battery, Samsung wording) + `razorpay_signup_url`
  (env `ASKODOX_RAZORPAY_PARTNER_URL`, NOT set yet); #319 sender share (`/payment-alerts/share`), listener mute/pause
  (`/payment-alerts/listening`), `pos_members.label` spoken, server `phrases`, phone-learned wording. Play bundle
  `askodox-play-1464.aab` (run 43151344437) built, NOT yet uploaded. `otp-autofill-e2e` "no Android consent prompt" is
  a known flaky emulator failure (rerun). Nothing phone verified.
- `main` `700833e` (2026-11-12): #313 onboarding header shows the ASKODOX logo (`AskodoxLogo`) instead of the robot
  mascot; payment alerts status card explanation shortened (keys unchanged). Play bundle `askodox-play-1458.aab` built
  from the branch (Live Build run 43042339260, payment alerts listener ON) -- NOT yet uploaded to Play. Not phone verified.
- `main` `de1fa3c` (2026-11-09, owner "1"): #292 Work Mode walking game (`/work`, steps -> a real job in half
  its real time, task sizes 10/50/100, schedule, waiting scenes, hotel, day replay; native `stepCount` on
  `com.askodox.app/hardware`, ACTIVITY_RECOGNITION; on-phone only) + #294 Talk (`/talk`, anonymous topic rooms,
  `talk_moderation.py` masks words in any language, 18+, voice listen = one `voice` credit, self-harm -> support
  text) + Radio town news (`POST /api/radio/town`, one `radio` credit, still behind `radio.enabled`, OFF in
  production) + game / talk / radio buttons replace the header wordmark (`askodox_hub_icons.dart`). Talk report
  review = API only (`/admin/cc/talk/reports`), no console view yet. Nothing phone verified. Production deploy of
  `de1fa3c` NOT yet probe-verified.
- Earlier `main` `89b51eb` (2026-11-04, production deployed): #270 reply prices = card prices (APK `android-1408`); `1e4531e`: #269 reels play (CSP media-src blob:); #268 Staff Workspace Reels tab (play / approve,
  no browser dialogs); #267 Own / Brand products, store links = store data only, WebView camera / gallery (APK
  `android-1406`). Before: `9c68fc3`: #265 Phase 1 hiding
  (`askodox_release_phase.dart`), #266 centre "Ask" (one tap = voice, no companion ring), Screen Guide in the header
  Menu, AI Credits packs only when on sale, Travel Radio on AI Credits (no pass list), Staff Workspace link read by the
  PHONE (JS channel `AskodoxPageReader`) + short form. APK `android-1404` (prerelease, not on the update channel).
  Nothing phone verified. Flag `radio.enabled` still off in production (owner flips it in the console).
- `main` (2026-10-24): master command rounds 1-4 + Universal POS merged in order #220 (Smart Tools, vision inspection),
  #221 (income tax / GST / fraud / smart tricks), #222 (BLE devices, push-to-talk), #223 (photo measurement), #224 (POS
  core), #225 (restaurant tables / KOT / kitchen, held bills), POS round 3 PR (barcode from a camera photo, BLE scale reading,
  invoice PDF + native `shareFile`, suppliers / purchase bills / supplier ledger, batch + expiry FEFO, valuation, input
  tax as recorded), POS round 4 PR #227 (box <-> pieces packs, serial / IMEI, purchase orders, Classic Bluetooth + USB
  printers via `AskodoxHardware.kt` on channel `com.askodox.app/hardware`, Telugu PDF text as images, Smart Tools
  protractor / magnifier / light / sound meters / vehicle walk-around report), then #228 shop advance, #229 guide on every screen + POS online channel, #230 ready catalogue + item
  details, #231 guide offers help by itself + picture tiles + rates by quantity + spoken multi-item bill, #232 self-shopping,
  #233 guide speaks + answers, examples / pre-fill, History backup, #234 Profile tabs + search, #235 profile editor
  (mini boxes), then the new logo / app icon + Command Center heading -> category -> page grid, then #237 POS payment voice
  alerts (2026-10-26; Razorpay bank-confirmed voice with the app closed PHONE VERIFIED on APK 1374), #238 FCM speak service,
  #239 own payment methods + POS collect + "Know this first" + LIVE order checkout refused + one mixed-language console,
  #240 UPI QR photo reader (PHONE VERIFIED on 1379, PhonePe dark QR), #241 AI Credits (TEST, charging OFF), #242 collect
  safety (bank-check confirm, undo 15 min, customer pay link `/pay/upi/{id}`), #244 AI usage metering
  (`ai_usage_meter.py`, one httpx hook, counts only) -- production `d3d4df4` (2026-10-27). Then #253 (2026-10-29,
  production `24cc48b`, probe-verified): live lookup + honesty guard (`live_lookup.py`), reply follows input (voice
  only for voice turns), Test Mode Diagnostics, knowledge gaps + owner alerts, availability watches, staff AI
  description + link batches. Brave was out of credit (402) on 2026-10-29 -> Serper primary PR. Status matrices: docs/MASTER_COMMAND_STATUS.md, docs/POS_STATUS.md. Production verified by a
  throwaway probe workflow (curl /health commit). Nothing phone / hardware verified.
  Before: `604d8ff` -- PR #213 (2026-10-17): Firebase OTP on APK 1336 failed ("network-request-failed" /
  "unknown [Software caused connection abort]"): MainActivity had `taskAffinity=""`, so Firebase's singleTask
  RecaptchaActivity opened in a separate task and after the reCAPTCHA browser step ASKODOX stayed in the background
  (emulator repro: browser stays in front on 1336, MainActivity resumes after the fix). Removed it (guard test
  `test_android_manifest_firebase.py`); network-class Firebase failures named; sign-in trail -> POST
  `/onboarding/diagnostics/trace` -> Railway log `signin.trace` (no numbers / codes / tokens).
  Before: PR #211 (`e96b4c4`): APK 1335 white screen = shared_preferences_android 2.5.0 (Pigeon JNI); pinned 2.4.28 in
  `dependency_overrides` (no pubspec.lock -- deps float); `askodoxStartupPrefs` (8 s -> "Try again"); publish
  workflow runs an emulator startup gate (one bash script: the emulator runner splits script lines).
  Earlier: #205-#210 auth / Firebase SMS OTP / re-login (APK 1331-1335). Firebase project askodox-81252.
  See docs/auth-and-push.md, docs/implementation-status.md, docs/resume-instructions.md, docs/payments-setup.md.
- Dev branch `claude/friendly-ramanujan-538sbj` (NOT merged, NOT in
  production, staging only) carries the post-1313 master round: voice one-audio
  lifecycle + pause / resume / mute / replay; message copy / select / share;
  Result Board mega expand with per-category navigation + provider-failure
  notice; reply meaning colours; profile memory; My Roles / My Business
  sections (promotions, automation, creations); API Health & Billing; Admin AI
  incidents + action framework; strict release gate. Every new flow is CODE
  READY only -- no real-phone verification yet.
- Railway: production env → podx-ai-connect from `main` (`podx-ai-connect-production-3279.up.railway.app`, also
  served at `admin.askodox.com` -- same service, verified 2026-10-27; console at `/admin/console`); staging env →
  `staging.askodox.com` from `claude/friendly-ramanujan-538sbj` with its OWN
  variables + volume; askodox.com → askodox-website (root `/website`), deploying from `main`
  since 2026-10-04 (the old `claude/askodox-website` branch is retired).
- Android Live Build #253 on `c2ae7d4`: PASS, in-app update published.
  Real phone: current place named "Uyyuru" (location naming verified).
- Sprint status: NOT complete. NOT yet verified: real Brave/Maps/Routes/
  Geocoding results in production (the cloud dev container cannot reach
  Brave, Railway or OSM tiles) and real-phone acceptance for every flow
  (TV, chicken "yes" = order, car Maruti→Tata, AC nearby, job openings,
  multi-category, location allow/deny/change, silent notifications + tap
  deep-link, privacy export/delete, Telugu voice).
- Master Fix Ticket engines are all BUILT at least partially (advisory,
  map pins/route quote, roles, refer→register, offers, attribution/
  rewards, subscriptions, catalog AI, domain adapters, cost control,
  Admin tabs). Still partial: see "Known open issues".
- The identity-spoofing audit (started before round 10) is CLOSED.
- Roadmap (14 points, phased delivery): https://claude.ai/artifact/TWUnjbA2TTubwczT9Lxg4n
  — Phase 0–1 done, Phase 2 round 1 (seller tiers) done, rest of Phase 2 and
  Phases 3–9 open.
- Always confirm this checkpoint against `git fetch origin main` before
  relying on it — this line is updated after each merge, but git is truth.

## Non-negotiable process rules
- PATCH BASE 2016 (2026-12-16): after the bank-mail-native PR main holds Kotlin that release 1.0.0+2016 lacks: 2016
  patches come from branch `claude/patch-2016-p1` (= main 15aec39) + cherry-picked Dart-only merges, until the next
  Shorebird release is on the phones.
- PATCH BASE 2014 (2026-12-14): main holds #955 (Kotlin) and #959 (new icons) that release 1.0.0+2014 lacks: 2014
  patches come from branch `claude/patch-2014-p1` (= 4393807c + Dart-only merges, android/ kept at the release 01db6a3,
  #959 left out). Release 1.0.0+2015 (base d2a1f0de) patches from main while main has no native change since.
- RELEASES (owner 2026-12-10): Dart-only changes go to phones as a Shorebird PATCH (`shorebird.yml` mode patch on the
  newest Shorebird release, now 1.0.0+2012); a Play .aab only when android/ / pubspec / native scripts changed. See
  `.claude/rules/shorebird-patch.md`. The Play-release skill's .aab steps apply only to native changes.
  RELEASE 1.0.0+2012 (2026-12-11, play-bundle-2012, after #885 front + back camera; patch 1 = main cfad4e0 #888). Main
  then took #889 (payment voice soft during calls, Kotlin) + #890 (camera phone keep service, Kotlin + manifest) that 2012
  lacks, so a 2012 patch from main is REFUSED: 2012 patches are built from branch `claude/patch-2012-p2` (= cfad4e0 +
  cherry-picked Dart-only merges: #892 -> patch 2, ... old pages stage 2 #897-#919 -> patches 3-8, talking friend #927 -> patch 13, #925/#926/#930/#929 -> patch 14, #932 -> patch 15; merge-commit PRs: `git cherry-pick -m 1`). #889 / #890 reach phones only with a NEW Shorebird release (.aab,
  1.0.0+2013); after it, patch that release from main again. Phones still on 1.0.0+2011 (until 2012 is on Play) lack the #885 Kotlin: patches for
  2011 are built from branch `claude/patch-2011-p3` (= main 1b1a54b, which was 2011 patch 2, + cherry-picked Dart-only
  merges: #888 -> patch 3, #892 -> patch 4, old pages stage 2 -> patches 5-9): cherry-pick your Dart-only squash onto it (keep the base CLAUDE.md / registry on conflicts).
  For phones still on 1990 (until they install 2011 from Play) the old patch base below stays:
  PATCH BASE (2026-12-11): main holds #858 camera eyes (new plugin + Kotlin + manifest) that release 1.0.0+1990 lacks,
  so `shorebird patch` from main is REFUSED. Until a new Shorebird release, patches are built from branch
  `claude/patch-1990-p4` (= patch-3 code de91563 + cherry-picked Dart-only merges: #859, #862, #863 + #876, #883, #888, #892 -> patches 4-9, old pages stage 2 #897-#919 -> patches 10-14; this base lacks
  the live refresh `shop_changes_watch.dart`, so drop its import when a pick brings it): cherry-pick
  your Dart-only squash onto it, push, dispatch shorebird.yml mode patch with `ref` = that branch. A patch is the WHOLE
  Dart code: never patch from another base or earlier patches' changes vanish from phones. A patch also cannot change
  the tree-shaken icon font: never drop the last reachable use of an icon, never add an icon (or a framework widget that
  draws one, e.g. CheckedPopupMenuItem = Icons.done) the release did not have -> "Not publishing: assets changed".
- API MONEY (owner 2026-11-29: Rs 10k/month Claude, Rs 4,000 of it on TEST runs; ~40 chat-quality runs in two days,
  102.5M tokens / week): chat-quality = ONE run at a time (workflow concurrency), max 100 questions and max 3 hand runs a
  day unless the owner agrees (`full_ok` = owner-yes), judge = Haiku. Never start parallel slices or a full 1500 run on
  your own; prefer `--cat` / `--ids` re-runs of the failed questions. Production chat already routes Haiku (easy) /
  Sonnet (hard) -- check the "hard" share before blaming production.
- The product owner has **no shell/terminal access**. Every code change is
  delivered as a single plain-text instruction file with clearly labeled
  file boundaries (a start-of-file marker naming the path and whether it's
  new or a replacement, the file's content, an end-of-file marker, and a
  final marker after the last file) that the paste-based delivery method
  expects. Files over ~50k characters must be saved to disk and read from
  there, not pasted into chat. (The exact marker text is intentionally not
  reproduced here, so this file can never be mistaken for one.)
- **Never trust a "merged"/"done" claim at face value.** Independently
  verify with `git fetch origin main` and diff the actual committed file
  content before reporting anything as confirmed.
- Before calling a change done: run the backend suite (`pip install -r
  backend/requirements.txt`, tests under `backend/tests/`) and, for Flutter
  changes, `flutter analyze` + `flutter test`.
- Every change follows `docs/UNIVERSAL_DEVELOPMENT_RULE.md` (universal-first,
  no category-specific fixes, cross-category tests; each PR reports universal
  applicability, extension points, cross-category tests, regressions prevented,
  justified exceptions and limitations).
- Approved features are locked in `docs/approved_features.json` (routes,
  response keys, widget keys, symbols, flag defaults, acceptance tests). The
  `Feature Registry gate` workflow fails a PR that loses any of them or deletes
  an entry; removal = status `deprecated` + owner approval + migration. Add a
  registry entry with every new approved feature.
- Update this file after each round that actually merges — edit it in
  place to reflect the new checkpoint; don't append another history section
  here (that's what the tracker is for).

## Architecture gotchas (expensive to relearn — read before touching)
- A new `sqlite3.connect()` parses the whole schema (~700 objects, ~3 ms CPU) before its first statement. Code that runs on EVERY request must use `app.database.reader.read_conn(path)` (per-thread connection), never a fresh connect (speed fix 1, 2026-12-10).
- `/deals` and its sibling routes (`app/api/routes/universal_deals.py`) are
  mounted **only in `backend/server.py`**, not in `app.api.app_factory.
  create_app()` alone. A script/test importing `create_app()` directly
  will 404 on `/deals`. `server.py` is what production actually runs.
- Auth pattern used everywhere a caller's identity matters:
  `_authenticated_app_user(request)` (401 on missing/invalid/expired
  token) + `_matching_app_user(claimed, authenticated)` (403 on mismatch;
  keeps a legacy client-supplied id field for compatibility without
  trusting it alone). Tokens: `app/services/session_tokens.py`
  (HMAC-signed, dependency-free).
- `in_app_deal.py` is mounted at `/debug` but is a **real, live feature**
  (deal chat), not a debug endpoint. `debug.py` itself now only has two
  genuinely-diagnostic endpoints (`/debug/whatsapp-diagnostics`,
  `/debug/voice-readiness`) plus `_prepare_askodox_app_identity`, which
  `universal_deals.py` depends on directly.
- `ConversationOSRuntimeService` builds an internal LLM-routing prompt
  prefixed `"OASAT domain="`. Anything reading raw conversation text
  (like `UniversalCorrectionService.detect()`) must ignore messages
  starting with that prefix — it's machine-generated, never a real user
  reply.
- A backend route's auth requirement changing does **not** guarantee every
  Flutter caller was updated — this caused a real production outage once
  (round 13 → round 14 hotfix). Grep the whole Flutter app for every
  caller of a route whenever its auth changes.
- Backend tests that only hit `/deals/discover` with the user's words in
  `raw_text` do NOT reproduce the phone: replay the app's real payload
  (rewritten raw_text + `trace.query`) on `POST /deals` + `/matches`.
- Video Study: only `/api/videos/{id}/study|ask|market` + the attachment
  path; never study search results automatically (cost). Answers must cite
  the stored study (fact keys / timestamps) or say "not in this video".
- Main Chat layout: the latest results turn (`_pinnedResultsTurn`) renders
  ONCE in `_resultContext` above the chat list (bounded height, foldable);
  `_chat` skips that turn's results. Don't render it in the list again.
- NO OLD PAGES (owner 2026-12-11, tester advice 25): a 3-step page never keeps or adds an old `?full=1` page or a ⋮
  "Old page" item. A part the 3-step page lacks is built INTO it. `test/features/steps/no_old_pages_test.dart` fails
  when a file gains an old-page hook. The synced skill `askodox-three-step-page` still says "keep the old page at
  ?full=1": that line is out of date (owner changes it in claude.ai).
- Main Chat (`askodox_primary_home_screen.dart`) is the primary journey:
  results are embedded per assistant turn (`chat_result_policy.dart` decides
  card actions: Party B → `acceptMatch`, numeric listing → order request,
  online/video → link only). Don't build a separate results page.
- `UniversalDealController.answer()` fills the field an answer *describes*
  (with positional fallback); short detail answers bypass the AI rewrite
  (`AskodoxHomeRequestRouting.isShortDetailAnswer`) so they can't restart the
  active deal -- but with the AI answering, only when it chose commerce or the reply answers the deal's OWN last
  question (`refineAllowed`; "40 పైన" to the AI's age question refines nothing). Keep both when touching follow-ups.
- Main Chat voice = native `MediaRecorder` (`startVoiceRecording` on the
  `com.askodox.app/device` channel) → `POST /api/in-app/voice/transcribe`
  (Sarvam-first). Never reintroduce the `RecognizerIntent` fallback there.
- No Android SDK in the cloud dev container: Kotlin changes compile only in
  CI (`Android APK CI` / `Android Live Build`).
- `android/app/src/main/kotlin/.../MainActivity.kt` is the ONE native
  bridge. The Live Build / Flutter CI scripts (`tool/apply_android_*.sh`)
  used to overwrite it with older heredoc copies (so the phone APK lacked
  Geocoder naming + notifications); they must never write it again. CI
  greps guard reverseGeocode/showNotification/speechRange.
- Chat and card actions share ONE executor
  (`lib/features/home/application/match_action_executor.dart`): a typed
  "yes / order it / book it" reaches it through the AI's `act_on_option` (matched option, yes / no / stop row unless
  `entities.confirmed`) or, AI silent, the old word rule -- never answer with text alone.
  Supply roles (seller/provider/worker) come only from the user's own words
  (`askodoxContextRole`), never from a guessed deal intent.
- Discovery is India-first (`ASKODOX_SEARCH_COUNTRY`, default IN): Brave
  `country`, Places `regionCode`, `region_mismatch` + `classify_page`
  filters. Snippet prices are `price_verified=false`. Identical Brave/
  Places/Geocoding calls go through `external_call_budget` (cache + usage).
  `/deals/discover`, `/api/discover/place|places|route` are public and
  rate-limited per client (`rate_limit.py`); `/deals/leads` needs sign-in.
- Growth engines live in ONE repository (`growth_repository.py`, tables
  `growth_*`) + `routes/growth.py` (customer `/api/...`, admin
  `/admin/cc/growth/...`, permissions `growth:view|manage`). Offers are
  rule rows evaluated by `offers_engine.py` (never hard-coded promotions);
  rewards accrue only on customer-confirmed completion and need admin
  APPROVED -> PAID. Paid plans stay PENDING_PAYMENT (no gateway).
- Affiliate / Partner Hub + Revenue Center live in `partner_revenue_repository.py`
  (tables `partners`, `partner_secrets`, `revenue_events`,
  `partner_conversions`, `revenue_entries`), `affiliate_partner_service.py`,
  `revenue_center_service.py` and `routes/partners.py` (admin
  `/admin/cc/partners|revenue`, permissions `partners:*`, `revenue:*`).
  Partner rows join `_discover` AFTER local + online (segment `partner`);
  opens go through `/go/{click_id}` (only URLs stored with an impression);
  conversions come only from token-verified postbacks or CSV imports.
  Secrets are never returned by any API. Revenue = confirmed + paid
  commission + recorded entries; "why" findings are rule-based and graded
  CONFIRMED / POSSIBLE_CORRELATION / INSUFFICIENT_EVIDENCE.
- Offers & rewards (benefits): `benefits_repository.py` (tables `benefit_*`),
  `benefits_engine.py`, `routes/benefits.py`; results carry `benefits`
  (verified campaigns only: external types need source_url + verified_at);
  claims idempotent per (campaign, user, trigger); Scratch & Reveal is
  server-decided (highest-priority live campaign) once per completed order.
  Distinct from the older seller/admin promotions in `offers_engine.py`.
- Chat attachments: ONE endpoint `POST /api/attachments/analyze` (MIME ->
  image / video / document processor, facts via `attachment_facts.py`);
  the chat keeps real bytes (`ChatAttachment`), pickers are injectable
  (`askodoxMediaPickerProvider`); facts go in `ConversationTurnRecord.context`,
  never in the shown text.
- Chat photo studio (owner 2026-11-07, for ALL signed-in users): the photo-analysis prompt returns
  `image_request` EDIT|CREATE|NONE from the customer's own words; EDIT/CREATE -> `_imageStudioTurn` ->
  `POST /api/images/edit` (`routes/image_studio.py`) -> `container.openai_image_service` (`openai_image_service.py`,
  env `OPENAI_API_KEY` + `OPENAI_IMAGE_MODEL`, default `gpt-image-2.5-sunburst` -- `gpt-image-2.5` alone is NOT a model id;
  edits send `image[]` per photo, size `auto` keeps the photo's shape). Failures log `image_studio.failed` with OpenAI's own code.
  Guards: rate limit + one AI Credits `image` use (released on failure). Pay as you go: AI Credits charging ON
  with an `image` rate -> no daily cap (credits decide); charging OFF -> free, capped per user per day by
  `image_edit.daily_per_user` (default 5; 0 = off in both modes; table `image_studio_uses`). Never a placeholder picture. Staff
  variant: `/admin/cc/workspace/image-edit`. Generated pictures live only in memory (`_sentImages['gen_*']`).
- Work Mode scenes = ONE painter (`work_mode/presentation/work_scene.dart`, `AskodoxWorkScenePainter`) drawn in a
  250-unit-high space (canvas scaled to the real height, `_s` = 1, `_w` = logical width); every motion period must
  divide 60 s (the clock loops every minute). Jobs live in `askodoxWorkJobs` (stage days must sum to realDays / 2).
  Team = `AskodoxWorkCrewMember` list (each member moved by their own steps); solo shows only the person. No
  points / rewards / money anywhere in Work Mode (owner rule).
- Customer shell (`app_shell.dart`): Home · Live Work · centre "Ask" (one tap = voice via the hub action
  `voice`; NO companion ring -- attachments live on the composer "+") · Money · కొను / అమ్ము switch (each half opens its
  side page, branch 2 `/mode`; Money holds money pages only). No drawer.
  One place per function: request status lives in Updates
  (`features/notifications`); old mock alerts/communication/preferences
  routes only redirect. Don't re-add duplicate entry points.
- Acting (send request / contact) needs identity; the executor returns
  `needsSignIn` and the UI offers `/onboarding?signin=1` (real OTP), then
  retries the same action. `/auth/login` redirects there.
- Location: no built-in city anywhere (`LocationState.hasPlace`); follows
  the phone only while allowed + foreground (`watchPosition`, 300 m) and
  never overrides a hand-picked place (`followsDevice`).
- Nearby (Places) needs a real place: no location -> source status
  `needs_location`, never a country-wide query. Places/web rows in another
  country are filtered (`place_region_mismatch`, `region_mismatch`).
- Account deletion revokes earlier tokens via
  `session_tokens.set_revocation_check` (table `account_deletions`).
- ASKODOX's OWN YouTube channel = `youtube_channel.py` + `routes/youtube_oauth.py` (ONE channel, row id 1; scopes
  youtube.upload + youtube.readonly only; one-time 10-min connect link made by a publisher; refresh token encrypted with
  `secret_box`, never returned / logged; upload once per `ref` `studio:<id>`, default privacy private -- YouTube locks
  uploads private until the Cloud project passes its API audit). Env `YOUTUBE_OAUTH_CLIENT_ID` / `_SECRET`
  (`env_value` provider `youtube_oauth`). Never connect a customer's / shop's YouTube account through it.
  WhatsApp webhook verify token has NO built-in value: `WHATSAPP_WEBHOOK_VERIFY_TOKEN` unset = verification refused.
  Meta login: `/meta/oauth/start?dm=1` adds the messaging scopes (App Review demo); the default keeps five scopes.
- Deployment keys: read through `commerce_finance.env_value` / `youtube_api_key`
  (aliases in `ENV_ALIASES`), never `os.getenv` directly in a new caller.
- #128's campaigns live in `social_sponsored_campaigns`; `sponsored_campaigns`
  belongs to `sponsored_repository.py` (rename migration in both).
- Affiliate Product Manager: `affiliate_catalog.py` + `routes/affiliate_catalog.py`
  on #127's `affiliate_products` table (columns added by migration; history in
  `affiliate_product_history`, health in `affiliate_source_health`). Eligibility
  and affiliate/organic routing are computed on read (never stored); source
  settings live in the #113 `affiliate_providers` registry via `save_source`
  (merge, never overwrite). Permissions `affiliate_products:*` (stock /
  commission / links are separate grants); console views `affproducts` /
  `affsources`. Catalog rows are `source: online` + `origin: affiliate_catalog`.
- Marketplaces (Amazon.in / Flipkart / Meesho) come from ONE site-restricted
  Brave query after local + online (`_marketplace_and_catalog`), never for
  services, fresh food or used. `classify_page` treats a store host's catalogue
  page as a store BEFORE the article regex ("Best Prices" used to drop them).
- Universal Advisor = ONE engine (`advisor_engine.py`) configured by schema
  resources `advisor_categories` (aliases, broad aliases, required /
  optional decision fields), `advisor_questions` (generic per-field wording,
  category overrides; keyword questions only when NO category matches) and
  `advisor_rules`; defaults in `advisor_defaults.py`, seeded once by
  `platform()` (v2 archives untouched v1 keyword seeds). Category = AI
  category (ignored when it just echoes the subject) -> head noun -> alias;
  a broad AI group yields to a same-group head noun. Each field has its own
  state (known / no_preference / unknown); "any" settles only the field just
  asked. A REQUIRED unanswered question holds final results in the app
  (`askodoxAdvisorHolds`) unless "show me". A question counts as asked
(`_lastAskedQuestion`) only if the reply showed it. Flag `advisor.enabled`.
- Demand Intelligence reads `pf_events` (`search` carries `local` + budget
  band; `request` / `seller_accept` / `order` / `order_completed` via
  `journey_event`). Rules = `demand_alert_rules`; matching reuses
  `app_demand_broadcast.candidate_providers`; every alert is logged with
  reasons in `demand_alerts` (cooldown + per-seller daily max, across rules).
  Sellers read `/api/opportunities`. Flag `demand.alerts`. No cron: instant
  rules run at most every 10 min after new demand, digests via Run.
- Auto-responses: `auto_response.py` (approved FAQ only, hours, handoff,
  masked contacts) hooked into `/debug/deal-message`; sellers self-serve at
  `/api/business/auto-response`. Flag `autoresponse.enabled`.
- Bounded settings: `platform_settings` resource + `platform_settings.get`
  (e.g. `video_study.max_seconds`, 30 s cache). Contact masking: one helper
  `pii_mask.py`. Deep Video Study only for uploads and REGISTERED sellers'
  videos (`_registered_video`); external videos are playback only.
- A local server uses `PODX_DATABASE_PATH` (not DATABASE_PATH).
- Web search (`brave_web_search_provider.py`): per-thread `last_error`
  (discovery runs sources in a thread pool), pacing learned from the
  X-RateLimit headers, a breaker for quota/auth errors, and `LastGoodStore`
  (`search_last_good`) serving the last good answer (rows carry `stale`,
  `cached_at`, `price_verified=false`). Never fabricate rows on failure.
- App flags: `lib/core/flags/askodox_remote_flags.dart` reads `/api/flags`
  (role / category / stable install id for %), caches 10 min + on disk, and
  keeps defaults (all on) when the fetch fails. Read a flag with
  `askodoxFlagProvider('key')`; never block UI on the fetch.
- New seller listings go through `listing_quality.check`: prohibited terms /
  flooding -> 422; contact details / links / one number across accounts ->
  held (inactive) + a `listing_reviews` record that staff approve / reject.
- The real-phone acceptance checklist is seeded into `qa_checks` as CODE
  READY (`owner_os.ACCEPTANCE_CHECKS`); only a real phone test with evidence
  moves an item to PHONE VERIFIED.
- Universal Sources (`universal_sources.py`, schema resource `sources`):
  connectors manual / feed (synced INTO `affiliate_products`, searchable
  without web search) / json_search (live, isolated, `source_health`) /
  site_search (joins the marketplace Brave query) / api. Add sources in the
  Command Center -- never per-source code. `results.sources` flag.
- `affiliate_products` is the ONE item store for staff-curated things:
  `item_type` (product/offer/coupon/service/link/news/video/content),
  `review_status` (DRAFT/NEEDS_REVIEW/APPROVED/LIVE/PAUSED/EXPIRED; rows from
  before = LIVE), `canonical_key` (duplicate detection). Only LIVE shopping
  types reach results. Health toggles: `catalog.*` platform settings.
- Staff Workspace: page `/staff` + API `routes/staff_workspace.py`, same
  permissions as the Command Center. Staff sign in with their OWN linked
  number (staff PATCH `phone`; OTP -> `/api/staff/session` -> 12 h
  `x-askodox-staff-session`, re-checked every request) or an `stf_` token.
  App: Profile "Staff Workspace" + Android Share -> one-time handoff code.
  `workspace:approve` = may publish directly; others submit for review.
- Early Access (`early_access` resource) + `/api/feedback` (masked by
  `pii_mask.mask_sensitive`; diagnostics only with consent) + client errors;
  dashboard `/admin/cc/early-access/dashboard`. Enum options in schema
  resources must be lowercase (values are lower-cased on save).
- Result Contract v2 (`result_orchestrator.py`): `/deals/discover` AND
  `/deals/{id}/matches` return `sections` (local, deals, online, affiliate,
  partner, content, videos, shorts, jobs, sponsored), `conversation_state`
  (explicit constraints EXACTLY as given), `answer.may_claim_results`, plus
  `matches` (kept for old APKs). Sources ADD sections, never replace; a
  failing source empties only its own (asked-for empty sections carry
  `empty_reason`). Order/limits = Command Center `result_orchestration`.
  The app orders rows by sections (no client re-sort) and reports drawn
  sections to `POST /api/results/rendered`; staff read
  `/admin/cc/results/diagnostics` (console "Result diagnostics").
  20 combinations: `tests/test_result_contract_combinations.py`
  (`result-contract-gate.yml`). `/matches` now carries the advisor too.
- Chat honesty (APK 1292): no reply claims "showing / finding / here are"
  unless cards render (`askodoxReplyClaimsResults`); a reply restating a
  different size is replaced (`askodoxReplyAltersSize`); "Any" settles only
  the asked field via `no_preference` (typed slots stay empty); the user's
  size is applied exactly (`askodoxExplicitSize`); a short reply to a
  finished request refines it; one no-results notice per request id.
- Public news/content = LIVE item-store rows of type news/content/video
  (`/api/content`, page `/content`, section `content`). Nearest junction:
  `/api/discover/junction` (Places, honest `unavailable`). Feeds sync on
  the background runner (`periodic_jobs` "feeds"), never in a search.
- Web search = `web_search_chain.py` (`container.web_search_chain`): Serper (`serper_web_search_provider.py`,
  `SERPER_API_KEY`, Google results, owner decision 2026-10-29) when configured, then Brave,
  then Google Programmable Search (`GOOGLE_CSE_API_KEY` + `GOOGLE_CSE_ID`,
  backend-only) ONLY when Brave fails (never on an honest empty answer); a
  stale Brave copy yields to a live fallback answer. `_web_search(container)`
  picks the chain; tests that replace `brave_web_search_provider` alone get
  that provider. `/health/search` shows `fallbacks`.
- Nearest junction: `is_junction` needs a transit/route type or a junction
  word in the place's own name with no business type ("Unacademy Centre" is
  a school). The app's map picker shows "Near X · N m", "Pin here", and adds
  ", near X" to the confirmed label (pickup / drop / location).
- Videos: `result_orchestrator.video_preference` puts Shorts or long videos
  first from the user's own words (`demand["said"]` = trace.query); rows are
  ranked by subject relevance; videos still only when asked / relevant.
- App results: `source == 'content'` rows form the "News" compare group.
- Mobility = `delivery_jobs.py` + `routes/delivery.py` (ONE system: rides,
  parcels, local / order delivery, carpool, reports). `REQUESTED/PARTNER_SEARCH`
  is never "confirmed"; trip steps forward-only (`allowed_step`);
  `PRIVATE_DETAIL_KEYS` + phones only to the requester / assigned partner after
  acceptance; fares only from `mobility_services` (ACTIVE row). Partners are
  `delivery_partners` (apply -> PENDING_REVIEW; staff approve / correction /
  disable). Order fulfilment responsibility: `fulfillment.py` (delivery state
  derived, separate from commerce state). Older WhatsApp ride stacks
  (`ride_repository`, `local_dispatch_*`) are legacy -- don't extend them.
- Native video: `routes/native_video.py` (upload metadata may come as query
  params -- the app's `ApiClient.upload` sends only the file). Unpublished
  media only to owner / staff. Video DMs answer from approved FAQ only.
- Integration states: `integration_readiness.runtime_rows` + public
  `/health/integrations` (no secrets). Firebase "configured" is never LIVE.
- NEW LOOK (owner 2026-11-27, whole app): ONE look = `lib/config/theme/askodox_look.dart` (`AskodoxLook` tokens,
  `askodoxLookTheme()`); `AppTheme.light` and `askodoxInnerTheme` both return it (`ThemeMode.light` stays; brightness
  is dark). The colours written on pages were converted value to value (light UI -> dark look) -- so a NEW page
  must not copy a light-UI colour: read the theme or `AskodoxLook` (`sheet` = what used to be white). Guard:
  `test/config/raw_colour_guard_test.dart` (a file may not gain `Color(0x..)` / `Colors.x`; lower its number in
  `test/fixtures/raw_colour_baseline.json` when you clean it). PAPER stays black on white: QR codes / posters, bill
  pictures, PDFs, print -- wrap in `AskodoxPaper`; never give a QR a dark background. Left alone on purpose: drawn
  art (work scene, companion), camera and video screens, `rich_reply.dart` (knows light and dark itself).
- Category tree = `taxonomy.py` + resource `taxonomy_nodes` (staff-editable,
  seeded once) + `/api/taxonomy/resolve`; capabilities inherit down the path.
  The app calls it only for delivery capability / partner phrases.
- Video commerce = `video_commerce.py` (grounding basis, sensitive topics never
  AI-answered, reply plan off/draft/auto) + `routes/video_commerce.py`; the
  detail route `/api/videos/native/{id}` is registered LAST. App:
  `native_video/video_commerce.dart`; chat questions about a video go to its
  study (`_videoStudyRef`, `nv_` -> native ask endpoint), never the deal search.
- In-app Screen Guide = `features/guide/in_app_guide.dart`, mounted in the app
  builder. Steps target existing widget KEYS (`x*` = prefix); visible = a hit
  test reaches it. Renaming a targeted key breaks a walkthrough -- grep
  `askodoxGuideFlows`. Private routes pause it (`askodoxGuidePrivateRoutes`).
- Mobility draft (`askodoxMobilityDraftProvider`) is the ONE ride / parcel being
  set up, shared by chat and the Rides screen.
- Push preferences: `push_prefs` (app Notifications switches via
  `PUT /api/me/notification-settings`); `PushService.notify` obeys them.
- Own-supply fit: `supply_fit.evaluate` judges a registered listing against the
  customer's explicit constraints (matched / unmatched / unknown -- unknown is
  never assumed); registered rows carry `fit` + `why` and rank by fit; gaps are
  aggregated in `supply_gaps` (no customer identity) for sellers and staff.
- Smart Entry = `smart_entry.py` + `POST /admin/cc/smart-entry` (prepares forms
  only; value + confidence + provenance; only high confidence pre-fills); the
  console view maps results onto the real create forms. Reuses
  `affiliate_catalog.extract_metadata` -- don't add another page fetcher.
- Staff work queue items are explained by `admin_actions.enrich` (fixed en/te
  WHAT / WHY / IMPACT / ACTION per key, severity from real counts). A new queue
  key needs a TEXT entry. Integration failures come from
  `_failing_integrations` (same live state as the readiness page).
- `tests/test_admin_functional_audit.py` audits every platform resource from
  its schema; a new resource with a cross-field rule needs an OVERRIDES entry.
- Decision brain: `decide()` returns `mode` advice / follow_up / commerce / chat.
  Advice (the routing AI's action `advise`, or a deep re-answer -- never advice words, owner 2026-12-11) gets a
  separate reasoning call (`_advise`) and NO search; the app's `adviceOnly` keeps it out of the deal flow.
- THE AI DECIDES EVERY ACTION (owner 2026-12-11, rule `.claude/rules/ai-decides-actions.md`): files / posters /
  pictures / videos / stories / idea checks follow `ai_choice.chosen_make` (routing `make`, its own action name, or
  ASKODOX's chip text), re-answers the planner's `redo`, guides the planner's `steps`, cards `info_card`, trims
  `asked_length`. Never call `poster_file.wanted` & co. from the chat route; a word list may only STOP
  (`test_ai_decides_actions_guard.py`). Test fakes must SAY the AI's choice (`make`, `steps`, action). APP: nothing
  new before `decideStreaming(` in `_sendTurn` (guard `test/features/home/ai_decides_actions_guard_test.dart`); a new
  in-chat card = a `chat_card` value + `_aiCardTurn` case + `_card*` function, AI-silent words only in
  `_wordTurnWhenAiSilent`; app test fakes say the AI's choice too (`chat_card`, `only_best`, action).
- Follow-ups over shown results (compare / cheapest / nearest / reviews / deals /
  under budget / directions ...) are answered by `follow_up_router.dart` from the
  pinned results, never a new search; unknown facts say "Not verified".
- Price truth = `price_truth.py` (list / selling / offer / starting_from /
  page_level; conditional bank / coupon prices go in `offer_price` +
  `offer_condition`, never the price). Strict budgets ("only", "max") drop over-
  budget rows into `rejected`; the app labels "with eligible offer".
- Requested place (`_requestedPlace` in the home screen) survives follow-ups
  until "near me" or a hand-picked place change; it is separate from the device
  location.
- Smart Entry everywhere: `qaStrip`/`qaSetup` in the console add Quick Add,
  templates (built-in `smart_entry.TEMPLATES` + resource `entry_templates`,
  structure only -- `TEMPLATE_FACT_FIELDS` refused), field states, Required /
  Recommended / Advanced and Duplicate previous to every create form. Bulk =
  `/admin/cc/smart-entry` (CSV too) with NEW / UPDATE / DUPLICATE / INVALID /
  NEEDS_REVIEW + `/smart-entry/import` (confirm, drafts only, per-item perms).
- Admin assistant commands = `admin_ops.py` (en/te); the assistant never writes,
  it returns an `operation` the console opens behind a confirm.
- Result Diagnostics payload also carries mode, requested location, raw vs kept,
  rejected, price provenance, ranking and card actions (`_decision_trace`).
- Search readiness belongs to the Conversation Decision Brain: `decide()` returns
  `state` (facts / flexible / unknown_critical), `search_ready`, ONE
  `next_question`, a consolidated `search_subject`, `new_need`; the app sends
  `searched_for` (what is on screen). EVERY retrieval passes
  `askodoxSearchGate` (`lib/features/home/domain/search_readiness.dart`):
  user "show me" > brain readiness > the offline schema rule (only when the
  brain gave none). Brain facts go into the deal via `applyBrainState`; the
  restore path needs `dynamicFields['searched']`. Never add category scripts,
  keyword -> question rules or "search after N answers". Changed details mark
  pinned cards outdated (`askodoxResultsOutdated`); a different need hides them.
  Real-LLM proof: `conversation-trace.yml` + `.github/conversation-traces.json`
  (branch push -> waits for staging `/health` commit -> per-turn TRACE lines).
- Conversation relation (`conversation_relation.py`) compares CONTENT words only
  (grammar, constraints, acks, option refs, numbers removed; Indic-aware tokens,
  plural-insensitive). Thin refinements / acks / choice questions keep the deck;
  a single new word is a WEAK new topic that counts only when the model agrees
  (`reconcile_relation`); a model-confirmed new need whose own description shares
  nothing with the active one retires the deck. The app sends `said_subject` +
  `sources` in `searched_for`. Never add per-category phrases.
- Video asks: a search only when there is something to search videos OF
  (`_video_search_wanted`); talk about Facebook / Instagram / Meta / setup stays
  chat (app: `askodoxTalksAboutVideoPlatform`).
- Comparisons never name a place / price / status / source label as a thing
  (`comparison_entities.py`, app `askodoxComparableLabel`).
- Result Board (home screen): `_boardMinimizedFor` (pill "N Results • ₹20k
  subject ▲", restore), fresh results re-expand, retirement clears pill +
  selected context (`askodoxSelectedContext`), "the best one" -> one card
  (`askodoxWantsSingleResult` / `askodoxBestOnly`). Built on `_resultsByTurn`.
- Header language chip = the reply language (lock > preferred > automatic);
  choosing there is an explicit lock (`lockTo`, PR #166 semantics).
- Affiliate Product Hub: `affiliate_providers.py` (adapter registry, Meesho
  __NEXT_DATA__ first; provenance per field; commission never from a page),
  `affiliate_hub.py` + `routes/affiliate_hub.py` (preview / import / bulk-action),
  console view `affhub`; grant `affiliate_products:publish`. Same item store
  (`affiliate_products`); Smart Links stay routing only.
- Provider health = real answers (`provider_health.py`): Sarvam 402 ->
  QUOTA_EXHAUSTED; readiness rows + Command Center use it, never key presence.
- One-time advice = `advice_memory.py` inside the ONE brain (`decide()` / `_advise`):
  the app keeps the ledger per conversation (`_adviceLedger`, in the snapshot) and
  sends `advice_given`; the reply returns `advice` + `advice_ledger`. A repeat is
  allowed only for new_information / user_asked / critical; others are flagged +
  counted (`assistant_health`). Never add per-category warning rules.
- Command Center feature health (`/admin/cc/health`): `assistant_health.py`
  (conversation_intelligence, media_analysis, advice_policy -- real outcomes, per
  process; no traffic = unknown) + `result_discovery` from `discovery_events`.
  Provider readiness is separate (`provider_health`); neither proves a phone flow.
- Result Board ARCHIVED: a deck retired by a topic change shows only the chip
  `askodoxArchivedResultsRestore` (restores on tap, never on its own).
- Result Board lifecycle + sizing = `lib/features/home/domain/result_board.dart`
  (`askodoxBoardStateOf`, `askodoxBoardMaxHeight` from the Home column's REAL
  height via LayoutBuilder; no room -> pill). Never size it from the full screen.
- Reasoning before results: `DECISION_GUIDANCE_RULES` in the brain prompt (ready
  turns reply with guidance, never a bare acknowledgement; estimates labelled,
  never presented as verified). The app keeps that reply with the cards; a false
  results claim is removed sentence by sentence (`askodoxStripResultClaims`),
  never the whole reply; an advisor hold keeps the brain's answer
  (`askodoxWithoutTrailingQuestion`).
- Channel = `channel_preference.py` (app `askodoxChannelPreference`): online-only
  skips local sources + forces the web search; local-only skips the web search;
  remembered as deal `dynamicFields['channel']`; a channel switch archives the old
  deck. Never per-category.
- Reply prices = card prices: `askodoxReconcileReplyPrices` (chat_result_policy.dart) KEEPS the whole AI answer and
  adds one line with the shown cards' real range when the answer's rupee figures are far from them (owner 2026-12-17:
  the app never cuts the AI's answer; his rules are about how things are SHOWN). The customer's own figures never count.
- Assistant replies render through `AskodoxRichReply` (headings / points / bold /
  tables / links); speech gets `askodoxPlainReply`. Never show raw markup.
- Voice ends on the user's Stop; `AskodoxVoiceEndpointer` silence (8 s) and 2 min
  are safety limits only. Companion menus = `askodoxCompanionMenuActions` (no
  Location; the header chip is the one location control).
- Self-healing: APPLIED != recovered; `verify_applied` sets VERIFIED /
  NOT_RECOVERED from real evidence, else UNVERIFIED (console "Recovery").
- ONE app voice (owner 2026-11-23): never re-add a reply / payment voice picker; `/voice/speak` speaks
  `elevenlabs_tts.APP_VOICE` whatever the app sends. Changing the voice = new id there + bump Kotlin `VOICE_CACHE_TAG`.
- Reply voice engine lock: the parts of ONE reply keep the first part's engine (`engine` on `/voice/speak`); never
  remove the lock or shorten the locked ElevenLabs wait without checking `ASKODOX VOICE SPEAK` ms in the deploy log.
- Voice = ONE audio lifecycle: every `_speakReply` takes `_speechTurn`; Stop / a newer
  reply bump it so a cut-off reply never falls back to device TTS (two voices). Pause:
  Sarvam pauses in place (`pauseReplyAudio`); device TTS stops and resumes from the last
  `speechRange` start with the SAME engine (`deviceOnly`). Mute skips speech; Replay forces.
- Provider failures carry their kind: Brave `last_error_kind` (per thread) -> chain ->
  `provider_failure.failure_kind` -> source status quota_exhausted / rate_limited /
  auth_failed / error (never `no_results`); app `askodoxProviderProblemText`.
- Result Board default = the LOCKED one-rail layout (after 1303). Category boxes with
  up / down + n/N exist only in mega expand (`askodoxResultBoardMega`); positions live in
  `_boardPositions` ("dealId:kind") so they survive minimize. Don't replace the rail.
- Reply meaning colours come ONLY from the brain's [ok] / [caution] / [risk] tags
  (`askodoxSeverityOf`), never from app keyword guesses; tags are stripped from speech / copy.
- Profile memory = `profile_memory.py` + `/api/me/memory` (hooked in `create_deal` via
  `_remember`): role buyer / seller / service_provider / service_taker (= seeking services
  or jobs), same need UPDATES (history), secrets dropped / masked, private unless consent,
  deleted with the account. Separate from the live demand records.
- Personalization consent: `/api/me/memory` returns `chosen` (False = ON by default, never decided -> the memory screen
  asks once) and `cleared_at`; "delete all memory" also stops EARLIER chats (`conversation_backup.recent_requests(since=
  cleared_at)` on server `saved_at`, which an unchanged re-sync never bumps) from personalizing answers.
- My Business sections = `askodoxBusinessSections` (insights / Analytics first, then
  sections). New sections need a real route; Home must never link My Business.
- API Health & Billing (`api_billing.py`): a balance is REAL only from the provider
  (Brave X-RateLimit headers); otherwise UNKNOWN or a labelled ESTIMATE from an admin
  budget. No recharge route may exist (release gate checks it).
- Admin AI incidents (`admin_incidents.py`) are template text over telemetry; a reason is
  confirmed only from the provider's own answer. Actions only via
  `admin_action_framework.CATALOG` (read-only max 2/h; changes need approval; blocked after
  two NOT_RECOVERED).
- Release gate (`release_gate.py`, `/admin/cc/release-gate`): READY only when all PASS;
  device = qa_checks PHONE VERIFIED only. My Creations image / video generation stay NOT_AVAILABLE
  (the chat photo studio below is separate). Video generation: no provider chosen.
- Travel Radio = `travel_radio.py` + `routes/radio.py`: NO separate package (owner 2026-11-04) -- flag `radio.enabled`
  opens it to every signed-in person and each played segment is one AI Credits use (feature `radio`; free while
  charging is off; empty balance -> 402 `AI_CREDITS_LOW`). Old `addon_radio` plans stay INACTIVE and hidden; existing
  passes / testers listen free; segments only from geocoding / Places / LIVE content; cost model = ESTIMATE.
- Staff Workspace items: store links (meesho / amazon / flipkart / wishlink) keep ONLY the store's own data (no reels,
  no AI photos); Own / Brand products (platform `other`) get our photos, AI description, reels and promotions. Stores
  that refuse the server are read by the staff phone (`askodoxReadStoreBest`: plain request + an ATTACHED hidden browser in parallel, waits for product data, never opens intent:// / app links; page waits 60 s, failures come back as `phone_error`); the server only parses the HTML sent.
  The app answers the WebView file chooser (`askodoxPickFilesForWebPage`) -- without it <input type=file> does nothing.
  Reels: workspace tab `reels` (`/admin/cc/workspace/reels`, file + review routes). The page must never use
  prompt() / confirm() / alert() -- Android WebView shows none of them (inline inputs instead). Its CSP needs
  `media-src 'self' blob:` or the fetched reel never plays.
- AI product videos (owner 2026-11-20 REVERSED "no AI reels / store data only"): store items may use the store's photos
  and get an AI video (`product_video.py`, see checkpoint); the manual upload below still works.
- Product videos (owner 2026-11-06 REVERSED the 2026-11-04 no-video rule): OPTIONAL video made OUTSIDE ASKODOX, <= 60 s
  (checked on the staff phone), uploaded per store item, owner ASKODOX; Videos shows the item's buy link under it
  (`store_item_id` / `buy_url` on the `videos` row; `POST /admin/cc/workspace/items/{id}/video`). No AI-generated reels
  (story-reel PR #271 closed unmerged). Staff page hides the Reels tab / reel buttons (routes stay). Items = link / photos + price + description +
  commission link (`affiliate_url`, grant `links`) + Commission % (`verified_commission_rate`, grant `commission`; a rate
  > 0 sets `commission_status` ACTIVE) -> LIVE items show in search with their own photos.
  Edit after saving = `PATCH /admin/cc/workspace/items/{id}` (My items ✏️ Edit / 🎥 Video; a non-publisher's edit of a LIVE
  item -> NEEDS_REVIEW). Bad-item alerts = `item_health_alerts.py` via `AffiliateCatalog.on_change` (set in `catalog()`):
  OUT_OF_STOCK / commission INACTIVE / rate < `catalog.min_commission_rate` (default 1) -> ONE staff task + push to the
  adder (dedupe `item_health:{id}:{reason}`). It only sees RECORDED changes (Meesho has no API). Staff write the video
  description in English only; viewers get it translated (`video_localization.py`).
- Base plans = `subscription_plans.py` (audience `base`, seeded once from `growth()`, never overwritten);
  Smart Fill = `catalogue_templates.smart_fill` (seller's own words only; app fills empty fields only).
- Partners take jobs only with `docs_checked` complete (`delivery.docs_missing`); paid plans go on sale only
  with `billing.live_pricing`; updates install only on a matching SHA-256 (`askodoxApkDigestMatches`).
- Billing = `billing.py` + `routes/billing.py` on the ONE payment layer (`commerce_finance.PaymentService`,
  `razorpay_gateway.py`, `cashfree_gateway.py`); purchases activate only via `Platform.sync_order` on PAID
  (`billing:` order_ref). Live mode = env `ASKODOX_PAYMENTS_LIVE_APPROVED` only (never the console).
- Razorpay checkout = the hosted page `/billing/pay/{id}` (routes/billing.py `page_router`, mounted in app_factory);
  payment.failed never fails an order (retry allowed); `billing.refresh` reads back via GET only. Env-only gateway
  credentials enable TEST mode until staff configure the row (`updated_by`). The public health row must never
  contain the word "secret" (test_integration_states).
- Gateway state = `payment_gateway_health.check` ONLY (public health row, readiness, API Health, Billing); only a
  Razorpay 401 records a failed check. TEST money -> purchase TEST_PAID, never a subscription / pass. Why a tester has no Pay
  button: Railway deploy logs, filter `billing.options` (masked last 4, tester, reasons).
- Integration Platform (docs/integration-platform.md): `integration_catalog` statuses are COMPUTED (never
  hand-set; mock never counts as tested; NOT BUILT / interface_ready named honestly); sign-in OTP =
  `otp_delivery` (ASKODOX_OTP_CHANNELS); demo number works in production only with ASKODOX_DEMO_LOGIN=yes;
  KYC = `kyc_engine` (consent first, masked + HMAC only, AI extraction never verifies, staff verify only
  business / professional docs); commissions = `commission_engine` on Partner Hub (forward-only lifecycle,
  clicks never conversions); identity = `account_identity` (auth_accounts, one id per 10-digit number; the app
  stores the server's app_user_id).
- Sessions / sign-out: ONE place a verified number becomes a session (`onboarding_auth.signed_in`: returning +
  saved profile -- the app never overwrites it). Sign-out = `lib/core/auth/sign_out.dart` (Profile Settings &
  Privacy last item + header menu Logout): server revoke, FCM token delete, per-account phone data stash
  (`askodoxAccountScopedKeys`, a new account-scoped prefs key must be added there), `AskodoxAppRestart` (fresh
  ProviderScope). Start-up `askodoxCheckSession`: 401 -> signed out, offline -> kept. Firebase init only via
  `AskodoxFirebaseConfig.ensureInitialized` (single flight). Diagnostics never in APP_ENV=production builds.
- Firebase Android config is GENERATED in CI (`tool/firebase_android_config.py write`, required on main) from the
  four FIREBASE_* GitHub variables -> git-ignored `android/app/google-services.json` + Dart define file; the Google
  Services plugin (4.5.0, settings.gradle.kts) is applied only when that file exists; `check-apk` proves the APK
  carries it. Never commit google-services.json or print the values.
- `flutter analyze` in `android-apk.yml` (build-apk) is FATAL on infos too (e.g. `<x>` in a `///` comment outside backticks). The
  job log IS readable: `gh api repos/podx-bot/askodox/actions/jobs/<job id>/logs | grep "info •"`.
- AXE (`executive_ai.py`) only composes existing gate / incidents / billing / registry; it never runs actions.
- Universal POS = `pos_tax.py` (pure GST arithmetic, versioned `RULES_VERSION`, sourced) + `pos_store.py` (tables `pos_*`)
  + `routes/pos.py` (`/api/pos/*`); app `lib/features/pos` (entry My Business -> `/pos`). Money = integer paise, qty =
  milli-units, rates = basis points; issued invoices / payments / ledger / stock moves / audit are append-only (fix with a
  credit note or same-day cancel that keeps the row). Every write is idempotent on `client_txn_id`. Non-members get 404.
  Counter UPI / card = `cashier_confirmed`, never bank-verified. HSN / GST rate only from the shop's own entry. Shared
  vectors `test/fixtures/pos_tax_vectors.json` must pass in BOTH pytest and flutter test -- change both engines together.
  Offline bills use a per-device series (`<P>D<n>/<FY>/<6>`, <=16 chars). Invoice prefix max 3 chars.
  Restaurant = `pos_restaurant.py` (bills via `PosStore._issue` in the same tx); purchases / suppliers / batches =
  `pos_purchases.py` + FEFO in `PosStore._allocate_batches` (expired stock is never sold). New columns go in
  `pos_store.MIGRATIONS` (ALTER TABLE ADD COLUMN), never by recreating a table. Widget tests: never `await` a stream
  subscription `cancel()` / `Future.timeout` in code a fake-async test drives (they hung; see `AskodoxScaleReader`).
  NEVER add `mobile_scanner`: it broke the OTP SMS-consent background case (`sms-consent-e2e.yml`, A/B on 2026-10-24);
  barcodes are read from a photo with pure-Dart `zxing_lib` (`askodoxDecodeBarcodePixels`). Any new native plugin must
  pass `sms-consent-e2e.yml` (it only runs on Kotlin / gradle changes -- dispatch it by hand for a pubspec change).
- Printers / meters native code lives ONLY in `AskodoxHardware.kt` (own channel `com.askodox.app/hardware`, one
  register line in MainActivity); saved printer ids `classic:<MAC>` / `usb:<device>` route native, others BLE
  (`AskodoxRoutingPrinterTransport`). PDFs draw non-ASCII text via `lib/core/pdf/askodox_pdf_text.dart` (await `want`
  before building). POS packs: stock + FEFO always in base units (`base_qty_milli`); serials in `pos_serials`.
- Shop advance = `pos_advance.py` (record only; money stays with the shop): every deposit / deduction / refund is a
  pending `pos_advance_entries` row that ONLY the customer's own OTP-proven number (`app-phone-*`, phone_key = customer
  phone) can approve via `/api/pos/me/advances/{id}/decision`; the shop can only withdraw a pending row. Terms en/te
  (`TERMS_VERSION`) must be accepted by the owner (settings) and by each customer on first approval. Never let staff
  approve, never pay out across shops, never call it a wallet (no RBI licence).
- POS online channel = `pos_online.py`: shop default `pos_businesses.online_default` + item `pos_products.channel`
  (NULL = default); Online / Both = ONE `seller_products` row per item via `pos_online_links` (screened by
  `listing_quality`; review -> hidden + `listing_reviews`); routes call `_online_sync` after sales / stock / purchases
  (best effort, never fails the sale). Online-only items are filtered out of the sale screen picker only.
- Guide button on every screen = `features/guide/screen_help.dart` (`askodoxScreenHelp` by router path pattern, en+te)
  + `screen_help_button.dart` (mounted in app.dart). A NEW SCREEN ROUTE NEEDS AN ENTRY (or an exempt reason) or
  `test/features/guide/screen_help_test.dart` fails. Hub tiles = `shared/widgets/askodox_tile_grid.dart`;
  `AskodoxNavSection` rows without a trailing control are drawn as the same tiles.
- POS catalogue = `pos_catalogue.py` on the ONE `catalogue_templates` engine (shop template = `catalogue_template`
  or `DEFAULT_TEMPLATE[business type]`; `UNIT_MAP` to POS units; import needs the owner's price + GST % when
  regular; details via `clean_attributes` into `pos_products.attributes` -> listing attributes; `online_price_paise`
  (owner / manager) = listing price). Field "?" guides = `shared/widgets/askodox_field_guide.dart`
  (`askodoxAttributeGuide` is generated from the spec -- never per-category text); `AskodoxPosField(guideEn: ...)`.
- Startup: `AskodoxStartupHint` (in memory, cleared on sign-out / account delete) -> the router (rebuilt on every
  session change) starts at '/' after onboarding; onboarding never un-hides the language step while leaving.
  `justOnboarded` -> Home opens the welcome guide once (screen_help_button).
- Guide watching = `features/guide/guide_watch.dart` (`AskodoxGuideNudges` singleton; `AskodoxFieldGuideInfo` wraps a field
  with its help text; `AskodoxPosField(guideEn: ...)` does it). The help layer turns an empty focused box (5 s) or a
  reported error (POS `_fail` on 400/403/409/422) into "Need help?"; a page change clears it. Don't add "?" icons to fields.
  POS rates by quantity = `pos_price_tiers` (per base unit, from a minimum) + `pos_products.min_qty_milli`, applied in
  `PosStore._issue` and app `askodoxTierPrice` (keep both rules equal); photos = `pos_product_photos` (<= 300 KB PNG/JPEG).
  Spoken orders = `askodoxSplitPosOrder` / `askodoxParsePosOrder` -> `AskodoxPosOrderReviewSheet` (never adds silently);
  items match in ANY script by sound (`pos_name_sound.dart` = twin of `name_sound.py`), rule `.claude/rules/pos-spoken-orders.md`.
- Counter pay sheet (`AskodoxPosPaymentSheet`, owner 2026-11-24 "UPI select అవ్వట్లేదు"): picking a way moves a single
  full payment to it (`_choose`), added payments come off (`askodoxPosPayment-<i>`), UPI shows the shop's own QR with the
  amount (`askodoxPosPayQr`, `askodoxDefaultUpi` of `myPaymentMethods`, fetched only when UPI is chosen); way "బాకీ" /
  Due (`askodoxPosPayWay-due`) = the rest is a due: no customer -> name / phone + pay-by day in the sheet
  (`AskodoxPosPayResult`), the screen finds / adds the customer (`_dueCustomer`, walk-in prices kept) + `setDueDate`.
- Business Kit (owner 2026-11-24) = `business_kit.py` (23 categories / 200 sub-categories, ways of working 1-6,
  shop kind + catalogue per sub-category, customer questions, try-on) seeded ONCE into the Command Center resource
  `business_kit` (parent blank = category) and read back via `set_source` (30 s cache). Shop picks = profile
  `category` / `subcategory` (main) + `more` (keys, comma separated); the MAIN pick sets `pos_businesses.template` +
  `catalogue_template` when it changes; `business()` / `my_businesses()` / shop state carry `kit` (`page_family` food /
  service / retail from the union of flows + the main pick's first flow) -> app `askodoxBizKindOf` /
  `askodoxPosHasTables` (never decide pages from a category name). Customer questions: `shop_qa` table
  (`ShopFollows.questions / save_answers / asked / known_answers`), answered in `PosFrontDesk._shop_qa` from the
  owner's answer only; unanswered -> owner push once a day per question (`/me/business/:id/profile?qa=1`). Old
  category keys must keep resolving (`tests/test_business_kit.py` OLD_KEYS). Flows 3-5 = `pos_work.py`, 6 = the CRM.
- Items come in by themselves (owner 2026-11-24): `product_master.py` = barcoded packs only (name / brand / pack / MRP /
  photo shared across shops; never a selling price, never a dish photo); barcode -> Open Food Facts once (ODbL, a miss
  remembered, network errors not), MRP fills the price only when empty. Shelf / packet photo = `pos_menu_photo.read_shelf`
  (Gemini boxes 0-1000 -> Pillow crops). Shop route `/barcode-lookup` (NOT `products/lookup`: pos.py `products/{id}` wins).
- Ways 3-5 = `pos_work.py` (`PosBookings` slot-by-minutes or day = noon in / 11 AM out IST, never two on one thing;
  `PosJobs` token -> received / working / ready / delivered, ready -> `app-phone-<10>` push or WhatsApp text;
  `PosMonthly` dues made lazily per month) + `routes/pos_work.py`; perms settings (setup) / customers (work) / collect
  (pay). Money is only recorded. Tiles appear only for shops whose kit flows hold 3 / 4 / 5 (`askodoxKitFlows`).
- Photo try-on = `POST /api/images/try-on` (image_studio.py; on_me needs consent, revealing wear refused BEFORE the
  provider, same daily cap + AI Credits as edits, labelled AI picture, nothing stored) + app `/try-on`
  (`try_on_screen.dart`); result cards with an https photo carry `askodoxTryOn-<id>`.
- ONE name per shop page (owner 2026-11-24, "New bill" + "Counter bill" pins opened one page): `askodoxShopPageNames`
  (`pos/domain/shop_page_names.dart`) names it everywhere (Money pages, dashboard, `/my-shop/<tool>`, guide, chat buttons,
  ASK bar); pins are one per page (`askodoxSamePage`). Rule `.claude/rules/shop-page-names.md`.
- Self-shopping = `pos_selfshop.py` (tables `pos_selfshop_*`) + `/api/pos/selfshop/*` (customer, any signed-in user, join
  rate-limited) + `/api/pos/businesses/{id}/selfshop*` (staff). Daily 6-digit code (QR `ASKODOX-SHOP:<code>`); sessions
  OPEN -> CHECKOUT (4-digit exit code) -> BILLED via `PosStore.create_invoice` (client_txn_id `selfshop-<sid>`); weighed /
  serial items are refused to the counter. Exit check = `askodoxDecodeAllBarcodesPixels` (zxing GenericMultipleBarcodeReader,
  DISTINCT codes only -> quantities by hand). Payment stays at the counter; never mark a list paid without the cashier.
- Guide sheet = `features/guide/guide_sheet.dart` (reads the screen help aloud, ask box + mic -> `/api/in-app/guide/ask`
  grounded on the screen help only, "Show me" = `askodoxFlowsOwnedBy(path)`: flows whose last routed step is on this
  screen -- never guess a flow from a step that merely passes through). POS boxes show an example inside
  (`askodoxPosFieldExample`); item details pre-fill EMPTY details via Smart Fill from the item name / seller's words.
  History = local archive + `/api/me/conversations` backup (`conversation_backup.py`, newer copy wins, deleted with the
  account); `_user_memory` in in_app_assistant gives the brain the caller's own earlier requests (token only).
- Profile = search / talk bar (`askodoxProfileSearch` + mic; one spoken match opens it) + three tabs `askodoxProfileTab-me|
  business|settings` + recent chips (`askodox.profile.recent.v1`). Rows go through the local `row(...)` helper so they are
  indexed for search; a running walkthrough switches to the tab holding its target key. Keep every row key when moving rows.
- Profile editor = `profile_editor.dart` (`askodoxOpenProfileEditor`): mini-box grid, one box open at a time, phones
  (`phones` JSON: kind / number / same_as_personal / from / to; the verified number is shown locked) + addresses
  (`addresses` JSON; old `address` / `business_address` follow the first home / business entry server-side), roles chosen
  ONLY in its roles card (signed-in Profile shows no role chips). Guide targets open their box (`_guideTargets`).
- App icon / splash = COMMITTED PNGs in android/app/src/main/res (adaptive mipmaps, drawable-nodpi/askodox_splash_mark.png);
  source art `assets/brand/askodox_logo_source.svg`; in-app `AskodoxLogo`. `tool/apply_android_askodox_branding.sh` must never
  write launcher / splash files again (it only checks they exist).
- Command Center console map = `admin_console_nav.py` (heading -> category -> page; ONE mixed Telugu-English `label` /
  `what` / `do` per item -- "Payment స్థితి", never "English · తెలుగు" or a stacked Telugu line). A new console view or
  schema resource needs exactly one entry there or `tests/test_admin_console_nav.py` fails. View titles come from the
  nav label (`head()` -> `labelOf(VIEW)`). Errors go through `explainError` / `errText` (ONE mixed why / what-to-do per
  HTTP status). Work queue `admin_actions.enrich` -> `explain` = one mixed {what, why, impact, action, button};
  incidents: the console reads `?language=te` (= the mixed text).
- POS payment voice alerts = `pos_payment_alerts.py` (events, dedupe, devices, acks, fan-out; phone events are ALWAYS
  `notification_unverified`) + `pos_payment_providers.py` (the shop's OWN Razorpay: encrypted keys, UPI QR, signed webhook
  `/api/pos/payment-webhooks/razorpay/{id}` + Razorpay API re-check -> `record_verified`; live keys only with
  `ASKODOX_POS_PROVIDER_LIVE_APPROVED=yes`). Native = `AskodoxPaymentAlerts.kt` (channel `com.askodox.app/payment_alerts`,
  chime + max media volume + LoudnessEnhancer player, `speakRemote` once per event) + `AskodoxMessagingService` (subclass of the FlutterFire messaging service; the plugin service is removed in the manifest)
  (high-priority FCM data `type=payalert` via `PushService.send_data`, speaks with the app closed). The notification
  LISTENER is NEVER in the default manifest: Play Protect blocked sideloaded APK 1366 for it -- Play builds only
  (`tool/apply_android_payment_alerts.sh`, Live Build `include_payment_alerts` + `build_play_bundle`); CI fails a
  sideloaded APK that declares it. Flag `pos.payment_alerts` = emergency off. Flutter: `/pos/:id/payment-alerts`.
- Shop core is FREE FOR EVER (owner 2026-11-23): `shop_free_core.py` lists payment voice / quick bill / dues / sales
  reports and their routes; never reserve credits, answer 402 or check a plan there (`test_shop_free_core.py` fails).
  Shop retention = `shop_retention.py` (`shop_activity_days` roll-up; a new kind of counter work = one row in `SOURCES`).
- AI Credits = `ai_credits.py` + `routes/ai_credits.py` (append-only `ai_credit_ledger`, UNIQUE ref, live + TEST balance;
  added ONLY in `billing.on_payment`; assistant reserves one 'chat' use before the model, releases on no answer; charging
  OFF until staff rates). Packs = growth plans audience `ai_credits` (seeded INACTIVE). Play Store sale needs Play Billing.
- Business CRM = `pos_crm.py` + `/api/pos/businesses/{id}/crm/*` (app `pos_crm_screens.dart`, My Business -> `/crm`,
  shop tile `/pos/:id/crm`). ON the POS core, never a copy: customers = `pos_customers` (save-as-customer via
  `PosStore.add_customer`), quotations = `pos_drafts` kind quotation (`pos_crm_quotes` only links + status; the sale screen
  takes `?lead=&customer=` and the drafts route auto-links), staff = `pos_members` (masked refs), bills / dues read from
  `pos_invoices` / `pos_payments` / `pos_ledger`. Permission `crm` (owner / manager / cashier), reports need `reports`.
  Timeline `pos_crm_activity` is append-only; follow-up pushes = periodic job `crm_reminders` (once per follow-up).
- Role AI agents = `pos_agents.py` + `/api/pos/businesses/{id}/agents|agent-actions` (app `pos_agent_screens.dart`,
  `/pos/:id/agents`, buyer agent `/me/agent` via `/api/pos/me/agents/buyer/ask`). An agent = a role VIEW (its POS
  permission), facts via the same store methods, the model only re-words (`_phraser`, AI Credits reserve when charging ON).
  SAFE actions run as the caller; SENSITIVE ones PENDING_APPROVAL -> owner / manager approves -> run AS THE APPROVER (four
  eyes for managers, staff roles owner-only). Never add an agent action that moves money, messages customers or deletes.
- Finance items (owner 2026-11-25) = `finance_items.py`: never loosen the quote-on-page check, never show AI points / answers before a staff
  `confirm`, never put a customer's number in a list (only `reveal`, audited), never take a call back without `consent` true. No advice wording.
- ASKODOX NEVER holds buyer / seller money (owner rule 2026-10-27). Own ways to be paid = `payment_methods.py`
  (`user_payment_methods`, any app's UPI QR via `parse_upi_qr`, bank number encrypted) + `/api/me/payment-methods`; POS
  collect to the owner's own UPI = `pos_payment_alerts` collect requests (a notification only MATCHES, the shop confirms);
  orders show `pay_to` to the buyer; a LIVE platform checkout for orders is refused (409). Escrow only via a licensed
  partner after owner + legal decision. Command Center = ONE Telugu-English mixed view (no separate en / te toggles).
- Backend tests use a per-run temp DB (`backend/tests/conftest.py`); don't
  reintroduce a shared `podx_v2.db` -- data leaked across re-runs.

## Known open issues (verified, not yet fixed)
- Voice replies: Sarvam Bulbul audio first, device TTS fallback (the old
  `/discover/*` screen with the system recognizer is removed; the Kotlin
  `startVoiceSearch` method remains unused).
- A combined answer ("1 kg curry cut skinless") is stored whole in both
  `cut` and `chickenPreference` (matching still completes).
- No automated check catches "a route's auth requirement changed but a
  Flutter caller wasn't updated" — manual grep only (see gotcha above).
- Naming the current location needs the Geocoding API enabled on the Maps
  key; otherwise the app honestly keeps "Current location".
- Provider leads (`/deals/leads`) are in-app only (home-screen inbox +
  Updates): WhatsApp-only providers are not targeted.
- Background push: server (`push_service.py`) + Android FCM client are built but inactive until the Firebase
  project exists: GitHub variables FIREBASE_API_KEY / APP_ID / SENDER_ID / PROJECT_ID (APK build) and Railway
  FIREBASE_SERVICE_ACCOUNT_JSON. Until then notifications are local + silent while the app is open.
  Exact steps: `docs/auth-and-push.md`.
- Maps (2026-10-04 11:09 probe): Geocoding, Places (New), Places nearby and
  Routes are all OK in production (`/health/maps` all_ok). Real nearby rows
  and the nearest junction now come back; real-phone check still pending.
- Brands: no fixed list -- AI `brand` entity, phrasing, brands on real
  listings (`/api/products/brands`), or a short reply that filled nothing.
  A brand the AI misses in the FIRST message and that no listing carries
  can stay in the subject next to a later brand.
- Companion: human 3D personas are ONE procedural rig (`companion_human.dart`)
  on the shared rasterizer (`AskodoxRaster` in `companion_3d.dart`) --
  stylized, not photoreal; robot = Lite fallback; flat 2D = 3D off. Optional
  avatar packs (`companion_avatar_packs.dart`, `ASKODOX_AVATAR_BASE_URL`) are
  not hosted anywhere yet. Lip-sync needs device TTS `onRangeStart` (API
  26+) or Sarvam audio position; otherwise text-paced. See
  `docs/COMPANION_AVATARS.md`.
- Monetization/price-benchmark l10n strings still contain demo wording but
  are not reachable from customer screens. "Notify me" = availability watches (#253).
- Rate limits, the API cache and live counters are per process; daily API
  usage (and the ₹ estimate) is persisted in `growth_api_usage`.
- Route distance needs the Routes API on the Maps key; map tiles use the
  public OpenStreetMap server (low volume only; heavy use needs a tile
  provider).
- Subscriptions: no payment gateway (paid plans PENDING_PAYMENT);
  entitlements are exposed but not enforced by any feature yet; the older
  Flutter subscription screens are still mock-backed.
- Offers: no stacking and no customer-typed coupon codes. Rewards payouts
  are recorded by admins only (no money moves).
- Hotel/salon/healthcare adapters configure the backend (schema, search
  noun, advice); the app's follow-up questions for them are still generic.
  Advisory is rule-based, not LLM-generated.
- Pre-existing: `deal-completion-memory-smoke` block 2 fails when run
  outside its workflow env (same on `main` before PR #101).
- Partner Hub: secrets are Fernet-encrypted (`ASKODOX_SECRETS_KEY`, fail
  closed without it); click ids are HMAC-signed, counted once, expire
  (`ASKODOX_CLICK_TTL_HOURS`); raw events roll up per day after
  `ASKODOX_EVENT_RETENTION_DAYS` (run lazily at most daily -- no cron). No real
  partner is configured.
- Affiliate catalog: stock / commission change by staff edits, a feed
  import, or (once credentials exist) the marketplace API refresh;
  page-metadata extraction often gets blocked by marketplaces.
  #127's partner registry / staff assignments / BFSI flows and
  `partner_revenue_events` remain unwired (superseded by Partner Hub).
- Customer web chat is the backend-served `/chat` page (same APIs as the
  app); askodox.com proxies `/chat` + its 3 APIs to the backend (website
  Caddyfile). It cannot send requests (identity stays in the app).
- Social auto-DM: Facebook / Instagram adapters are built (`social_dm.py`,
  `/webhooks/meta-messaging`, `social_dm_accounts`, mock simulate) but need
  Meta App Review + the Meta app credentials + each business's Page token
  (EXTERNAL SETUP). WhatsApp auto-DM needs the business's own WABA number;
  Snapchat has no public messaging API.
- Marketplace product APIs: Amazon PA-API 5 / Flipkart adapters are built
  (`marketplace_api.py`, catalog "Refresh from marketplace API") but no
  credentials are configured; Meesho has no product API (feed / staff only).
- Brave web search: the plan was out of credit (HTTP 402) until the owner
  funded it on 2026-10-04; production probes since then answer 200 with real
  online / marketplace rows. The 402 breaker + stale last-good stay in place.
- Mobility: production has no approved driver yet and `delivery.matching` is
  off, so every request honestly ends NEEDS_CONFIGURATION / NEEDS_PARTNER.
  No payment for rides (fare = configured estimate only); no live tracking
  map (partner steps only). Carpool is cost-sharing, not commercial.
- Native video files live on the Railway volume next to the DB
  (`video_uploads/`); no transcoding or server thumbnails (optional upload).

## Working efficiently in this repo
- Delegate broad repo exploration, multi-file call-chain tracing, full
  test-suite runs used for diagnosis, and CI-failure investigation to a
  subagent — bring back only the conclusion, not the raw output.
- Prefer targeted grep/glob over reading whole large files, especially
  `docs/ASKODOX_EXECUTION_TRACKER.md`. It's a historical log, not a
  briefing document.
