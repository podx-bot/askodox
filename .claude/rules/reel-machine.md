# Reel Machine (owner 2026-12-07)

- ONE engine `reel_machine.py` for every scope: `biz:<id>` (any of the 23 kit kinds, OWNER only -- a yes spends the
  owner's AI Credits) and `me:<user>` (job seeker, worker, creator). Angles / call to action come from the kit WAY of
  working (`ANGLES` by flow), never per-category code. Festivals = DATA (`FESTIVALS`, add next year's rows in one place).
- ASKODOX never posts or DMs anywhere. Yes = gallery + the person's own share sheet (WhatsApp / Instagram / YouTube).
- The model writes words only. Any sentence with a number (any script), number word, link, phone or claim word is
  dropped (`clean_line`). Prices, offers, links are drawn by code from records (`price_label`: unit + "+GST").
  Regulated kinds (`REGULATED_CATEGORIES` / `REGULATED_SUBS`, unknown kinds) never show product prices;
  `NEVER_SHOWN` items (liquor / tobacco) never appear. Never add fake stock counts, sales counts or urgency.
- Charged only on YES (`reel:<id>`), the month's free reels first (`reel.free_per_month`); making / redos / previews /
  skipped reels are free. The yes button shows its price before the tap.
- Rendering runs in a SEPARATE low-priority process (`render_in_child` -> `python -m app.services.reel_animator`),
  never inside the periodic-job thread or the web process. Made overnight from 00:30 IST, ONE push at the hour.
- Files live in `<db dir>/reel_machine/` (never `/media`), served only by the owner-only routes with
  `Cache-Control: private, no-store`. Guard: `backend/tests/test_reel_machine.py`.
