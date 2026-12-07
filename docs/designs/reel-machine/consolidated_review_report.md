# Reel Machine -- Goldfish review (3 fresh reviewers, 2026-12-07)

The reviewers read only the draft and the code paths, never the chat. Each finding below says what was done.

## What breaks (reviewer 1)
1. Same reel made / charged twice (job re-picks while rendering, two containers during a deploy) -- FIXED: `claim_due`
   runs under BEGIN IMMEDIATE, sets `making_at` and moves `next_at` on at claim; one draft per plan per India day.
2. Credits leak / stuck drafts on restart -- FIXED: `fail_stale` (20 min) marks them failed and the job releases the
   credit; `_make` releases on every exception.
3. Me photos lost after 24 h -- FIXED: own table `reel_plan_photos`, copied into photo_video only at make time.
4. Two different 24 h clocks -- FIXED: draft waits 23 h; a yes also checks the video file still exists (410 expired).
5. Old / wrong prices -- PARTLY: prices only from records in code, `+ GST` when the price excludes tax, prices dated in
   the caption, out-of-stock today / buy-only / online-only left out. NOT done: re-checking prices at the yes, pausing a
   published video when a price changes (next round).
6. photo_video's comic script prompt is unsafe for shops -- FIXED: scenes built in code; only one hook line from the
   model, cleaned of digits / ₹ / % / links / pressure words.
7. Voice field + shop phone break rules -- FIXED: no voice choice on the card (one app voice); no phone number in the
   video; the shop link goes in the share text.
8. Server load at Monday 9:00 -- FIXED: one ffmpeg render at a time (semaphore), at most 3 claims a minute, a reel more
   than 2 h late is skipped (no catch-up burst).
9. Publishing skipped upload checks / double watermark -- FIXED: same `videos.upload` switch + blocked-account check +
   masked text + staff review, no second watermark; Me reels are never published, only shared.
10. Shop / owner / account changes -- FIXED: owner checked at plan save and again at make; tables use `user_id` so
    account deletion and test reset find them. NOT done: skipping a closed / paused shop (next round).
11. Endless pushes / silent charges -- FIXED: two unanswered reels in a row pause the plan with one push; plan-from-words
    limited to 20 a day.
12. Service shops have no item photos; square photos cropped; time math -- PARTLY: photos shown whole on a blurred 9:16
    background, times stored in one UTC shape, once-plans end. NOT done: kinds for service shops (posts / clips).

## Fit with code (reviewer 2)
- `user_id` column, data notice row, chat action + PHASE1_KEYS, periodic job registration, registry entry mid-list,
  screen help, Seller / Me pages, `?say=` words, `askodoxSignedApiProvider`, eye bar hook -- DONE.
- `_with_photo_video` stepping aside for `reel_machine` -- DONE.
- Reuse `skill_engine` scheduler -- NOT done: the reel plan needs a weekly day + a lead time; a small `next_time` with
  tests was kept. Merge the two schedulers later.
- Hindi on-frame text has no Devanagari font -- NOTED: Hindi reels speak Hindi; on-frame letters need the font (next).

## New-customer eyes (reviewer 3)
- First plan filled by itself + first reel made right after yes -- DONE.
- Scene order: first item + price + why to look first; where the shop is; end = reply to the status / ask on ASKODOX;
  honest top label "shop photos · AI voice" -- DONE.
- One-tap share with spoken "tap My status", caption copied -- DONE.
- About 30 s (opening + 5 items + where + end) -- DONE.
- Rotation for every kind -- DONE.
- Fix the reel with words ("remove the 3rd item", "price wrong") -- NOT done (next round; today no = drop, say it again).
