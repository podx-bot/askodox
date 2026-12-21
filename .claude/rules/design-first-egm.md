# Design first: Elephant plans, Goldfish review, then code (owner 2026-12-07)

The owner saw Google's Elephant-Goldfish Model (EGM) and said yes: every NEW feature or big change is planned and
checked by fresh eyes BEFORE any code. Plugin `egm@egm` (github google/elephant-goldfish-model, Apache 2.0) is
enabled in `.claude/settings.json`; its design files go in `docs/designs/`.

## When
- New feature, new page / flow, new engine, money / payment / alerts change, anything touching many files: YES.
- Small bug fix, wording, CI fix, one-line change, merge / build / hand-over work: NO, just do it.

## How (Claude runs it; the owner is NOT asked section by section)
1. Elephant (this session, full context): `/egm:egm-brainstorm <the owner's ask>` -> `docs/designs/<topic>/concepts_brief.md`,
   then `/egm:egm-draft` -> `design_draft.md`. Claude approves each section itself, using the owner's standing rules
   (CLAUDE.md, `.claude/rules/`, memory). Only a real owner decision (money, policy, what users see that he never said)
   goes to him as ONE question at the end, in Telugu, answerable with yes / no.
2. Goldfish (fresh reviewers that never saw the chat): `/egm:egm-review docs/designs/<topic>/design_draft.md`, step
   `uninterrupted` -> `consolidated_review_report.md`. Fix every real finding in the draft, then build.
3. Build to the draft. A finding you chose not to fix gets one line in the draft saying why.
4. Old drafts drift: `/egm:egm-drift-report docs/designs/` when a design is touched again.

If the plugin did not load in this session (no `/egm:` commands), do the same by hand: write the brief + draft,
then send 2-3 fresh `general-purpose` agents ONLY the draft path + the code paths (never the chat), each with one
job: (a) what breaks / what was missed, (b) does it fit the existing code and rules, (c) can someone build it from
this alone. Never let the drafting session grade its own draft.

## Extra Goldfish questions for ASKODOX (always ask the reviewers these too)
- Does it finish with the user's yes / change / no (అవును / సరిచెయ్యి / కాదు) only (skill `askodox-auto-fill-yes-no`)?
- Is it ready for ALL businesses of that kind, not just the one named (rule `every-business-ready.md`)?
- Buy / sell features: read it as a NEW customer who knows nothing -- is it clear, would I trust it, what doubt comes
  first, is the right thing said at the right time in the right way (sales psychology is central to ASKODOX)? No fake
  urgency, fake stock counts or pressure.
- Cost per use, phones from small to big, every Indian language on screen and in voice.
