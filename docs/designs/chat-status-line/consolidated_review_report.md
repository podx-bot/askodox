# Consolidated review: chat status line (2 fresh reviewers, 2026-12-11)

Reviewer A (gaps) and reviewer B (fit / buildability / new-user reading) read only the draft and the code.

## Must-fix (both or one)
1. `voice_tags.wrap_on_text` copies only `text_done` / `hold`; `decide` re-wraps `on_text` in `_ResetFirst` → `stage`
   never reaches the service in production. (A, B)
2. `web` before `_live_grounding` would be untrue: most calls return without searching; late lookup is a second path. (A, B)
3. Hiding on `_streamingReply` hides the line during the hold line and every spoken part; post-answer stages invisible. (A, B)
4. Two indicators: `_companionStage` (above the exchange) + bottom spinner. Pick one place. (A, B)
5. "Comes back under the answer" untrue in typed turns (answer cleared at 2868 until results). (A, B)
6. Attachment steps: `_sending` is false then; a composer row with Cancel already exists. (A, B)
7. Hindi "रहा हूँ" breaks `companion_phase2_test.dart` and the female voice. (A)

## Should-fix
- Step leaks across the many `_sending` paths; one reset point. (A, B)
- Hook mapping: story pictures has no early return; files makes pictures too; missing idea check, photo video, picture
  studio, video answers, card actions in flight. (A, B)
- Search line wording not true for services / jobs / rides; set inside `_findUniversalMatches`; `many` must win. (A)
- "A little longer" reads as a promise; one-shot timer. (A, B)
- Companion words that point at the figure ("tap me"); registry `nav_ask_button` text. (A, B)
- Place refresh already has its own line. (B)

## Nits
- Odia strings missing, duplicate understanding label, vague skill label, `అవసరాలు` wording, colour token, maxLines,
  live region talking over the voice, ticker setState only on flip. (A, B)

All applied in draft section 10 except the four listed there as not fixed, each with its reason.
