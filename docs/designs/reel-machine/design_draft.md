# Reel Machine (ఆటో రీల్) -- design draft

Owner ask (2026-12-07, after a "Claude AI Edit Machine" autopilot reel): ASKODOX makes reels for its users the way they
want, on a schedule: **schedule -> it gets ready by itself -> the person says yes -> it goes out.** Same model wherever it
fits later. Sales psychology is central (ASKODOX = AI e-commerce): the reel must make a NEW customer understand and trust
the shop, never pressure them.

## 1. What the person does (yes / no / stop only)
1. Says / types in the chat or on the page: "ప్రతి సోమవారం ఉదయం 9 కి మా కొత్త items తో రీల్ చేయి".
2. ASKODOX shows ONE plan card it filled itself: what (kind), which shop, when, language, voice. Buttons అవును / కాదు / ఆపు.
   Anything wrong -> say it again in words (the card is filled again); no form to type.
3. At the time, the reel is already made. Push: "మీ రీల్ రెడీ -- చూసి అవును చెప్పండి". The page shows the video + the
   caption + where it will go. అవును = it goes out. కాదు = this one is dropped, the plan stays. ఆపు = the plan stops.
4. After yes: the share sheet opens with the video + caption + shop link (WhatsApp status, Instagram, YouTube, Facebook --
   the person's OWN apps; ASKODOX never posts on outside accounts by itself) AND the reel is sent to ASKODOX Videos
   (normal staff review, as every user video). Kept in "My reels".

## 2. Kinds (DATA, one table `KINDS`; a new kind = one row, never new code paths)
| key | side | what goes in | needs |
|---|---|---|---|
| new_items | shop | items added / changed since the last reel of this plan (else the newest) | item photos |
| offers | shop | items with an offer (bxgy / percent) or a combo | item photos + an offer |
| best_sellers | shop | most sold items of the last 7 days (bills) | item photos + bills |
| all_items | shop | rotates through the shop's items with photos, oldest-shown first | item photos |
| my_photos | me | the person's own photos kept for the plan (max 6) + their topic words | photos |

Shop kinds read ONLY the shop's own records: item name, the shop's own price (or "ధర అడగండి" for ask_price), offer as
recorded. No invented price / discount / claim, no "only 2 left", no timer, no fake count (sales psychology rule: trust,
not pressure). The reel script = per item ONE line from the record + ONE opening line (who the shop is, where) + ONE
closing line (how to order: "ASKODOX లో <shop> అని అడగండి"). The model only words those lines; numbers come from code.

## 3. When
- `daily` HH:MM, `weekly` day + HH:MM, `once` date + HH:MM, India time (Asia/Kolkata). Max 5 plans a person, 1 reel per
  plan per day.
- Made 20 minutes BEFORE the time (`LEAD_MINUTES`) so it is ready at the time; the push goes at the time (or when ready,
  whichever is later). A draft not answered in 24 h expires (file kept 24 h only) -- the plan moves on.
- Nothing to show (no item with a photo, no offer, no bills): no reel, no charge, ONE push that says what is missing and
  opens its setup page (tell, show, do): add item photos -> `/desk/<shop>/menu`, offers -> item page.

## 4. Engine (server)
- `reel_machine.py`: tables `reel_plans` (id, user, side shop|me, business_id, kind, words, schedule json, lang, voice,
  status on|paused|stopped, next_make_at, last_item_ids, created/updated) and `reel_drafts` (id, plan, user, token,
  caption, item_ids, status making|ready|yes|no|expired|failed|empty, ready_at, answered_at, credit_ref).
  `plan_from_words` (ONE write_text call -> JSON, cleaned in code; no model = a word-rule guess; nothing saved), `save_plan`,
  `set_status`, `due`, `make_draft`, `answer`.
- Video = the existing `photo_video` pipeline (item photos saved as its 24 h photos, scenes with a line each, zoompan,
  ASKODOX mark, app voice via `product_video.synthesize`). No new renderer.
- Periodic job `reel_machine` (60 s): plans with `next_make_at <= now` -> make (background thread, one at a time per
  person), then push. Rate: 1 reel / plan / day, 10 reels / person / day.
- Cost: a SHOP reel = one AI Credits `image` use (My Business side is paid; owner 2026-12-04), reserved at making,
  released when nothing came out. Me side (my_photos) also one `image` use (same as chat photo video). Free while charging
  is OFF. Price never shown before (owner rule); only "recharge" when empty -> push says so, plan stays.
- Routes `routes/reel_machine.py` (`/api/me/reels/auto*`), all signed in: GET overview (plans + drafts), POST
  `plan/words` (draft plan card), POST `plans` (save = the yes), POST `plans/{id}/status` (on / paused / stopped), DELETE
  `plans/{id}`, POST `plans/{id}/photos` (me side, max 6, JPEG), GET `drafts/{id}`, POST `drafts/{id}/answer` {yes|no|stop}.
  A shop plan needs the shop OWNER (followers / customers are the shop's face). Deleted with the account.
- On yes: draft -> `yes`; the MP4 is copied to the native video folder and a `videos` record is created PENDING_REVIEW
  (relationship merchant for shop, creator for me) -- same as a phone upload; answer returns `video_path`, `caption`,
  `share_text` (caption + `askodox.com/s/<slug>` when the shop has a link).

## 5. App
- Page `/reels/auto` (`lib/features/reel_machine/`): talk / type box at top ("what reel, when?") -> plan card yes / no /
  stop; list of plans (on / pause / stop); "ready now" draft card with the video (opens via `askodoxOpenVideo`), caption,
  three buttons; after yes the phone's share sheet with the MP4 + caption.
- Entry points: chat action `reel_machine` (PHASE1_KEYS), Seller page `s.reels`, Me page `b.reels`, push route
  `/reels/auto?draft=<id>`, screen help entry (eye bar line).

## 5b. A flow, not a locked list (rule `flow-not-locked.md`)
- `KINDS` is a floor: the words decide the kind AND the extra wish ("only biryani items", "say our Sunday offer",
  "in Hindi"), kept as the plan's `words` and handed to the script writer each time (the writer may only use the shop's
  records + those words, never invent facts).
- Middle questions on the page / eye bar ("why no reel today?", "change time to 7", "add my shop phone") are answered and
  the plan card is filled again from the new words -> yes / no / stop.
- Every problem has its way out, said in one line + the page that solves it: no photos -> item photos page; no offer ->
  offers on the item page; credits empty -> AI Credits page; no shop link -> shop link page; not the owner -> ask the
  owner.
- Tell / show / do: the page's first line (spoken) says what the machine does with one example; "show me" opens the shop
  menu photo step when photos are missing; the rest is yes / no / stop.

## 6. Not in this round (written down, not promised)
- Posting straight to the person's Instagram / YouTube / Facebook (needs each user's own OAuth + platform review).
- Festival / greeting kinds, music, face animation, own voice clone (Auto Dub exists separately).
- The same schedule -> ready -> yes model for reports, posters, notices (next rounds; this engine's plan table is reusable).

## 7. Risks checked
- Wrong price in a reel = trust lost: price text comes only from `pos_products` in code, never from the model.
- A follower / stranger making reels for a shop: owner only.
- Server load: ffmpeg one reel at a time per person, job lock; 10 / person / day.
- Phones that never open the app: the push still says ready; draft expires in 24 h, no charge for an unanswered reel
  beyond the one making use (made = cost happened).

## 8. After the Goldfish review (see consolidated_review_report.md)
Built with the fixes marked FIXED / DONE there. Changes to the text above: no voice choice on the card (one app voice);
5 items max (~30 s); the first scene is the first item with its price and why to look (not a shop intro); the end line
says "reply to this status, or ask for the shop on ASKODOX" (works without the app); prices are dated; a reel waits
23 h; two unanswered reels pause the plan; Me reels are shared only, never published.

## 9. Round 2 (2026-12-08, owner "do the remaining works")
- Price re-check at the yes: each ready reel keeps the price it showed per item (`reel_drafts.prices`); a yes is
  refused (409 `price_changed`) when a price / ask-price changed, or an item went off sale / sold out today. The app
  says so and offers ONE button: make it again with today's prices (`/drafts/{id}/change` with no words).
- Change the reel by words (typed, spoken on the eye bar while a reel waits, or the "change it" box): a new reel of
  the same plan with those words for THIS reel only (`reel_drafts.wish`): a named item comes first, an item named with
  a removal word in the same clause is left out (`named_to_remove`, te / hi / en). Max 3 changes a plan a day, each a
  new reel = one AI Credits use (same day cap). A reel that already went out is never changed.
- Paused / closed shop (`pos_businesses.status` != open): no reel, no credit, no push.
- Hindi lines on frames: Noto Sans Devanagari Bold (OFL) through `diagram_file._SCRIPT_FONTS`.
- Still not built, on purpose: reel kinds for service shops (a service with a photo already reels under "all items";
  a separate kind waits for the owner's word on what a service reel should show), and merging with the Skill
  Engine's scheduler (two engines with different money / safety rules; merging them risks both -- revisit when a third
  scheduled feature arrives).
