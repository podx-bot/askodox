# Store compare -- consolidated review (2026-12-10)

Two fresh reviewers (never saw the chat) read only `design_draft.md` + the code.

Reviewer A (what breaks): lowest badge on accessories / EMI amounts (high), new stores fail the global product-path
check (high), call cap does not hold (high), duplicates from split queries (medium), tests pinning call counts
(medium), sort must reach `matches` for old apps / follow-ups (medium), blocked stores silently vanish (medium),
advisor floor could force questions (medium), no-kind fallback (low), pharmacy Rx (low), voice wording (low).
Verdict: finishes with taps / yes / no / stop; no pressure if badge wording is neutral; ~Rs 0.15 an ask if capped.

Reviewer B (fit): `sources` resource already holds site_search stores -- do not add `store_directory` (high);
taxonomy.py has no product kinds (high); advisor has no CCTV / electronics category (medium); section order vs
affiliate / deals (high); UI wording vs the real `askodoxRail-all` widget (high); contract field for lowest (medium);
health table for new keys (medium); where the call counter lives (medium); 2-question counter + "just show me" gate
(low); settings bounds + ai-decides-cards statement (low).

All findings are fixed in `design_draft.md` section 11. None left open.
