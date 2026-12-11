# Chat photo read: a slow provider no longer holds the photo up (speed fix 9)

Owner ask (2026-12-10, analysis item 9): "Chat లో photo చదవడం వేగంగా" (photo read median 13 s, max 25 s).

## What the logs show (Railway, 4-10 Dec, `ASKODOX IMAGE BRAIN` lines)
- Claude Haiku often gives no usable read ("no json") or confidence 0.50-0.60, under the 0.65 bar.
- OpenAI (second, owner order 2026-11-29) then takes 6-20 s and often times out at 20 s.
- Gemini (third) then answers in 2-3 s with confidence 0.80-0.95.
So a slow photo is Claude (~5 s) + OpenAI (up to 20 s) + Gemini (~3 s).

## Change (backend only)
- Owner order kept: Claude first; then OpenAI; then Gemini.
- OpenAI gets a head start of 4 s. If it has a good read by then, Gemini is never asked (same as today).
- If OpenAI fails, gives a weak read, or is still running after 4 s, Gemini starts beside it; the first good
  read (confidence >= 0.65) wins. A still-running lane finishes on its own and its answer is dropped.
- If no read is good, the best read among all finished lanes is used (same rule as today).
- Lanes run in a 2-thread pool with the request's contextvars.
- Expected: worst case ~Claude + 4 s + 3 s instead of Claude + 20 s + 3 s.

## Not changed
Claude call, prompts, thresholds, Gemini's fast-then-thinking order, video, PDF, vision inspect.

## Cost
Extra Gemini calls only when OpenAI is slower than 4 s (Gemini flash is the cheapest of the three).

## Tests
`tests/test_image_brain_order.py`: old order tests unchanged + slow OpenAI doesn't hold the photo up,
weak OpenAI read brings Gemini in at once, best read used when none is good.

## Change (FINAL after 2 fresh reviews)
A. In practice OpenAI rarely answers inside 4 s, so for ordinary photos the effective order becomes Claude, then
   Gemini, with OpenAI still running as a backup. Stated plainly for the owner.
B. Text-heavy reads keep the full old order: when the caption asks for exact text (ID / KYC / bill / invoice /
   receipt / document / "read every field"), Gemini starts only after OpenAI finishes; and a Gemini read whose
   domain is DOCUMENT or SCREEN is held back while OpenAI is still reading, so OpenAI's high-detail read wins
   there when it is good (review 2, high).
C. The raced OpenAI call has a 12 s timeout (was 20 s), so a dropped lane frees its thread and connection sooner.
   Exact-text reads keep the old timeout (review 1 + 2, medium).
D. When both lanes finish together, OpenAI's read is looked at first (owner order).
E. No pool when neither OpenAI nor Gemini is configured; test time margins widened.
Deferred: log how often each provider wins for a week, then decide whether OpenAI stays in this path or uses a
lower reasoning effort; a Gemini client timeout.
