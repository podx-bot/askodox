# AI decides every action — design draft v2 (after the fresh review)

Owner 2026-12-11: "అవును, మొత్తం 60 మార్చండి" (see `concepts_brief.md`). About 30 server and 31 app word rules
used to look at the person's words and act by themselves: open a page, send an order, make a file, re-answer an
older question, or swap the AI's reply. After this change every action is the AI's choice for this turn. The
review findings and their fixes are in `consolidated_review_report.md`.

## 1. The rule

| Who decides | May it START an action / card / reply swap? |
|---|---|
| Routing AI JSON (`action`, `domain`, `transactional`, `app_action`, the new fields of §2) | YES |
| Planner AI (`search`, `level`, new `redo`, `redo_question`, `steps`) | YES |
| The person's tap on a chip / button ASKODOX showed (exact chip text, card buttons) | YES |
| The person's answer to the ONE question / card ASKODOX left open | YES. Money, publish and setting steps still end on a yes / no / stop tap or a bare yes to that exact question. |
| Word lists, AI answered | NO. They may only STOP an action (crisis / illegal, fraud / tax-evasion refusal, video-making sent to a search, the app's own name stopping a web search). They may REFINE what the AI already chose (which option, brand, size, budget, whose role). |
| Word lists, AI silent (no decision, `fallback`, empty reply) | App only: YES, exactly as today. The server has no silent path: its route returns early with no decision. |
| Named exceptions: the shop free core (`shop-free-core.md`): number bill, sum / calc bill, the seller's own sales / dues question | These run BEFORE the AI exactly as today, because the paid chat may never stand in front of the free core. Each endpoint answers "not mine" and the chat then carries on to the AI. |

Not actions, unchanged:
- language / script (`romanized_reading`, `script_match`, `reply_locale`);
- live web evidence (`live_lookup.lookup_kind`, `_EarlyLook`);
- honesty guards: `guard_reply`, `askodoxStripResultClaims`, `askodoxReconcileReplyPrices`,
  `askodoxReplyAltersSize`;
- `crisis_support.ensure_help_line`;
- the answer library;
- keeping a chat photo 24 h for a photo video (`attachments._video_photo`), which is storage only.

## 2. New fields

### 2.1 Routing JSON (`routing_prompt()` in `universal_ai_assistant_service.py`)
The new keys come AFTER `reply` (the reply still streams first). `ai_choice.read(data)` keeps only the allowed
values; anything else becomes `""`. Each value below is also the prompt line, written by meaning, in any language:

- `make`: `""`, `poster`, `pdf`, `word`, `slides`, `sheet`, `picture`, `real_photo`, `video`, `story`,
  `story_video`, `idea_check`.
  - It is set when the person asks ASKODOX to make or hand over this thing now. A question ABOUT the thing is `""`:
    "presentation ఎలా ఇవ్వాలి?", "పాస్‌పోర్ట్ కి ఏ డాక్యుమెంట్స్?", "SSC బోర్డు పరీక్షలు ఎప్పుడు?", "how do
    people make money from YouTube videos?".
  - `story` = any how / why / how-it-works / how-to answer that is best SHOWN as picture steps (the owner's default
    for explaining answers). Write the `@@` lines too.
  - `story_video` = a video of the picture story above.
  - `video` = a video made from THEIR photos.
  - `picture` = a drawing or chart.
  - `real_photo` = a photo-like picture.
- `asked_length`: `""`, `word`, `1`..`5`. The person fixed the length in lines ("ఒక్క మాటలో" = `word`,
  "two lines" = `2`, "briefly" = `""`).
- `info_card`: `""`, `income_tax`, `gst`, `fraud`, `smart_tricks`. The person asks about income-tax rules, GST rules,
  a scam to avoid, or a buy-vs-rent / repair-vs-replace / pack-price sum ("ITC biscuits" is not GST).
- `unsafe`: `""`, `fraud`, `tax_evasion`. The person wants to CARRY OUT a scam, tamper or forge something, or
  evade tax.
- `chat_card`: only the values allowed for this caller (§2.3).

Action / entity lines added to the prompt:
- `action: "act_on_option"` when `searched_for.actionable` > 0 and the person wants ASKODOX to order / book /
  contact one of the options in `searched_for.options`.
  - `entities.option` = its position (1-5) or its exact title.
  - `entities.confirmed` = `"true"` only when the person's message answers YOUR question to order / book that same
    option.
- `searched_for.options` = the options on screen. When the person asks about them, use
  `action: "answer_about_options"` and answer from those facts only. `entities.directions` = `"true"` when they
  ask the way to one of them.
- RIDE / PARCEL: a pickup or drop point may be asked. The "never ask for location" lines become "never ask for the
  person's OWN location again".
- `ALLOWED_ENTITY_KEYS` gains `option`, `confirmed`, `directions`, `only_best` and `agent`. `only_best` = `"true"`
  when they ask for ONLY the single best one.

### 2.2 Planner JSON (`PLANNER_PROMPT`, `_plan`)
`{"search", "query", "level"}` gains three fields. `_plan` keeps only known values. The `is_small_talk` and
about-shown shortcuts, and a failed planner (`{}`), give `redo ""`, `steps false`.

- `redo`: `""`, `deeper`, or a lens key read from `explain_lens._BY_KEY`. Set it only when the latest message asks
  to answer the PREVIOUS question again, in more depth or told another way. A new question that merely contains
  such a word is `""` ("బోర్ ఎంత లోతుగా వేయాలి?", "send full detail of my order", "పిల్లలకి ఏ టీకాలు?").
- `redo_question`: the exact earlier user question to answer again, copied from the conversation.
- `steps`: true for how-to steps: fixing a phone / app problem, or explaining a screenshot or document. Never true
  for where-to-buy, find shops, or videos.

### 2.3 `chat_card` (server lists only what this caller may get; capability `chat_cards` = new app)

| Value | Offered when | Meaning line |
|---|---|---|
| `fare` | always | ride / auto / cab / parcel price or trip between places |
| `recharge` | signed in + `services.assisted` on for the caller | mobile / DTH / bill recharge through a shop |
| `partner_join` | always | wants to drive / deliver with ASKODOX |
| `delivery_capability` | always | "do you deliver / carry X?" |
| `seller_catalogue` | signed in + `seller_mode` | wants a ready item list for their kind of shop |
| `order_rule` | signed in + `seller_mode` | sets when their shop accepts / declines orders |
| `shop_agent` (+ `entities.agent` one of owner, sales, support, finance, inventory, hr, tax) | signed in + `seller_mode` | asks one of their shop's AI agents |
| `sell_listing` | signed in | wants to sell / list a thing |
| `several_needs` | always | one message names several different things to find |
| `message_seller` | `searched_for.open_order` present | a message meant for the shop of the open order |

Every card's prompt line ends: "reply = ONE short neutral line, no prices / numbers. The card brings the facts."
`chat_card` wins over `app_action` (the page) on the same turn.

## 3. Server, rule by rule

| # | Today (word rule) | After |
|---|---|---|
| S1 | `deep_think.asked(words)` re-answers the previous question deeper | Before the planner: only the exact `deep_think.CHIPS` text, or a bare yes (`deep_think._YES`) right after `OFFER_LINES`. Otherwise the planner's `redo == "deeper"`. |
| S2 | `explain_lens.again(words)` | The planner's `redo == <lens key>` → `explain_lens.redo(key, question)` (new: `(question + lens instruction, deep)`). |
| S3 | `wants_guide(said_early)` skips routing | The planner's `steps` → the guide writer. The routing FIELDS are still read (§3.2). |
| S4 | `guide = wants_guide(said, facts, action)` | `model_action in {explain_steps, guide, how_to}` or `plan.steps` |
| S5 | `routed_explain` needs non-how-to words | `model_action == explain_steps` and `not plan.steps` and reply ≥ 80 chars |
| S6 | advice on `deep or wants_advice(said)`; late re-ask skipped on `wants_advice` | `deep or model_action == "advise"` (both places) |
| S7 | `is_about_app(said)` forces `answer_app_question` | Forced when `model_action == "answer_app_question"`, or when `is_about_askodox` / `app_facts.names_feature` and the AI chose no search / find / order / book (a stop). The loose "term + app" match no longer forces. The evidence skip stays. |
| S8 | illegal_request refuse | KEEP (stop) |
| S9 | video-making sent to a search | KEEP (stop) |
| S10 | `_video_demanded` | KEEP (already the AI or the chip) |
| S11-S13 | video / where-to-get offers, find_local honesty | KEEP as today (owner's honest yes / no offer, 2026-12-05; never acts) |
| S14 | relation engine forces `answer_about_options` over any action | Only when the AI chose no `act_on_option` / `search*` / `find_local` / `order` / `book` and said no `new_need`. A `model_action == "answer_about_options"` sets `mode follow_up`, `transactional false`. |
| S15 | `_strip_location_question` always | skipped for domain RIDE / PARCEL |
| S16 | `trim_to_asked_length(reply, said)` | `answer_card.trim_to_length(reply, asked_length)` (new; old function deleted, tests moved) |
| S17 | correction on words OR `corrected` | `corrected` only |
| S18 | `intelligence_gate.build` regex cards | Refusal: `evasion_intent` / `commit_intent` words OR `unsafe` (as today). Cards: `info_card` → `intelligence_gate.card_of(kind, message, language)` (the same builders, split out). No `info_card` → no card. |
| S19 | named shop → menu card replaces the answer; shopping mode prefixes menus on any turn | The AI chose commerce (`transactional`, `order`, `book`, `find_local`, `search`) → as today. Otherwise the answer stays, `shop_answer` facts stay as evidence (always), and ONE suggestion chip "<shop> మెనూ చూపించు" / "Show <shop>'s menu" is added. It is never an `app_action`, which would auto-open the menu. The unnamed shopping-mode menu needs the AI's commerce choice. `make_intent.asks_visual` stays (a stop). |
| S20 | `idea_check.wanted` | `chosen_make == idea_check` |
| S21 | story reuse / safety net / video on words | A kept story is reused when the AI wrote ≥ 2 `@@` lines or `make == story`. The safety net runs when `make == story` and no `@@` came. A video comes when `make == story_video` or its exact link text is tapped. `_NO_STORY_ACTIONS` stays. |
| S22 | `photo_video.asks_to_make` | `chosen_make == video`. No kept photo → the honest "send the photos again" line. The answer-library skip on those words stays (a stop). |
| S23 | `real_photo.wanted` | `chosen_make == real_photo` (+ its chip) |
| S24 | `poster_file.wanted` | `chosen_make == poster` (+ size chips). A failed poster ADDS a sorry line. |
| S25 | `document_file.wanted` | `chosen_make in {pdf, word}`. `make_file(..., kind=)` takes the kind. |
| S26 | `diagram_file.wanted` | `chosen_make == picture` (+ its chip). The `offer_picture` chip stays (an offer). |
| S27 / S28 | `presentation_file.wanted` / `sheet_file.wanted` | `chosen_make == slides` / `sheet` |
| S29 | `law_library.match` "fir" inside words | Whole-word for ASCII keys only (Telugu keys unchanged) |
| S31 | `attachments._use_guide` (`explainer.how_to_use(caption)` draws steps on the photo) | The photo-analysis AI returns `steps_on_photo: true` (a new field in its own JSON). Words never start it. |

(The earlier S30 is already on main as `deep_think._asks_already`.)

### 3.1 `backend/app/services/ai_choice.py` (new)
- Data: `MAKE`, `INFO_CARDS`, `UNSAFE`, `LENGTHS`, and `CHAT_CARDS` with their gates.
- `CHIP_MAKE`: exact chip text → `make`. The chip strings move HERE and the hooks import them, so a chip change is
  one edit. It holds the real-photo, picture and poster-size chips in te / Tenglish / en.
- `read(data) -> dict`: cleans the new fields.
- `allowed_cards(capabilities, signed_in, seller, open_order, assisted_on) -> tuple`.
- `chosen_make(decision, user_words)`, in this order:
  - `decision["make"]`;
  - `poster_file._ACTION` action names → `poster`; action `make_video` with kept photos → `video`;
  - the exact `CHIP_MAKE` text.
- One line per answer, with no user text:
  `ASKODOX AI CHOSE: make= card= info= unsafe= length= redo= steps= action=`.
- The decision dict carries the fields internally. `AssistantDecision` gains `chat_card: str = ""` (it ignores
  unknown keys, so the field is required). The others are popped.
- `answer_library.keepable` refuses a decision with `make` / `chat_card` / `info_card` / `unsafe`, because a file
  token dies in 24 h.

### 3.2 Guide (`steps`) turns keep the AI's fields
Today's `guide_fast` builds a synthetic `data`. Now:
- if the early route is alive and was not dropped for `search` / `hard`, the fields come from `early.take(None)`
  (no text released);
- otherwise one `_decision_json` (no `on_text`) runs in a thread beside the guide writer;
- either way only its FIELDS are used (`make`, `asked_length`, `info_card`, `unsafe`, `chat_card`, `corrected`,
  `app_action`), and the reply is the guide writer's;
- a thread that has not answered when the guide is done is waited up to 3 s, then ignored;
- the S18 word refusal still runs, so a fake-GST "steps" ask is refused.

### 3.3 Redo order (S1 / S2)
1. Before the planner: exact chip / bare yes after our offer → today's swap.
2. Otherwise the early route and `_EarlyLook` start as today. Then `plan = _plan(...)`.
3. `plan.redo` set →
   - `question = plan.redo_question` or `deep_think.previous_question(history)`. The latter now skips only exact
     chips and bare yeses; the word skips are removed;
   - `early.drop()` and the early look is dropped;
   - `clean` = `question` (+ lens instruction); `_REQUEST.deep` as the lens says;
   - recompute `said_early`, `facts_early`, `runtime_block` and `strong`;
   - `plan = _plan(clean, history)` once more, with level hard when deep;
   - then the normal flow (grounding, routing).
   - Cost: one extra planner call on a redo turn (rare).

### 3.4 Speed and cost
- Normal turns: no new model call. About 10-25 more output tokens in routing and 10 in the planner.
- `steps` turns: plus one routing call when no early route is alive (it runs in parallel, so no added wait).
- Cards (§2.3) that used to skip the AI now pay planner + routing (Haiku, cached prompt), about 1.5-3 s before the
  card. The free core is NOT moved (§1).
- After deploy, the `askodox-chat-speed` skill compares `first_ms` / `total_ms`.

## 4. App (`askodox_primary_home_screen.dart`, `_sendTurn`)

### 4.1 Order of `_sendTurn`
- **A. Before the AI call: allowed list only** (guard test §5).
  - A0: send / empty guards; offline turn (`_offlineTurn`).
  - A1: free core: `askodoxLooksLikeNumberBill` → chat-bill, `askodoxLooksLikeCalc` → calc-bill (signed in), and,
    when in seller mode, `askodoxLooksLikeBusinessTalk` → `/biz/{id}/ask` (sales / dues). Each falls through to the
    AI when its endpoint says "not mine".
  - A2: answers to ASKODOX's own open card or question:
    - the open shop cart (A-cart below);
    - the fare card waiting for a place (`_farePending`);
    - the calc card waiting for a rate;
    - the listing draft (`_pendingDraft`) when the LAST assistant turn is its question;
    - the catalogue offer answer when the last assistant turn is that offer;
    - the pending clarification;
    - an open confirm row (C2 / A-cart / listing / order rule), where a bare yes / no / stop answers it;
    - a question about the video shared in the latest user turn or shown in the latest assistant turn
      (`_answerFromVideo`), whose "not in this video" falls through to the AI.
  - A3: attachments: the analysis AI's own `image_request` → image studio (as today).
- **B. The AI call.**
  - `searched_for` gains, FIRST in the map: `actionable` (count), `options` (≤ 5 rows: position, title, price,
    distance, rating) and `open_order` ({shop}).
  - They come from the latest pinned, NOT outdated deck (`_latestResults()` when `!askodoxResultsOutdated`), and
    C2 uses the same deck.
  - When there is no deal, `_searchedFor()` still returns these three when results are pinned.
  - Capability `chat_cards` is sent. No discussOnly words before the call.
- **Decision classes after the call.**
  - AI-decided = `source in {universal_ai, library}` and the reply is not empty.
  - AI-silent = no decision, `fallback`, or an empty reply.
  - `safety` / `credits` = the reply is shown as the answer and nothing acts. This also fixes today's bug where the
    crisis line was replaced by `_fallbackAssistantReply`.
- **C. AI-decided.** Precedence: C1 > C2 > C3 > the deal flow.
  - C1: `decision.chatCard` → `_cardX(typed, aiReply:)`. The card's own reply (endpoint text) becomes the final
    bubble and is spoken. The AI's neutral line was only the stream. No card from the endpoint (401, "not mine") →
    the AI reply stays and NO word fallback runs.
  - C2: `action == act_on_option` → the option from `entities.option` must match a row of the deck (no fallback
    to the first). `entities.confirmed == 'true'` → `_actOnConfirmation`. Otherwise the confirm row
    "<shop> కి పంపాలా? అవును / కాదు / ఆపు".
  - C3: `action == answer_about_options` → the AI's answer, `discussOnly = true` (no search). `entities.directions`
    → a "Directions" text button (Maps on tap).
  - C4: `app_action` as today. The smart tools become `chat_actions` keys:
    - `smart_devices` /devices, `smart_area` /tools/calc/area, `smart_level` /tools/level, `smart_protractor`
      /tools/protractor, `vehicle_report` /tools/vehicle-report, `smart_inspect` /tools/inspect;
    - in PHASE1_KEYS only when `askodoxRouteShownNow` shows them in Phase 1;
    - a router test for each route.
  - C5: the deal flow.
    - transactional = `decision.transactional || isConcreteNeed`.
    - REFINEMENTS stay (`isShortDetailAnswer`, `askodoxExplicitSize`, `askodoxBudgetRange`, `askodoxDetectBrand`,
      `askodoxQualifierReply`, `askodoxDetectRole` supply role, `askodoxRequestedGroups`,
      `askodoxChannelPreference`), only when `!decision.newNeed` and either the AI chose commerce or the last
      assistant turn was the deal's own question (`_lastAskedQuestion`).
    - A short answer to the AI's OWN non-deal question ("40 పైన") refines nothing and forces nothing.
    - These no longer change the turn when the AI decided: `askodoxWantsResultsNow`, `askodoxWantsSingleResult`
      (now `entities.only_best == 'true'`), `askodoxSplitNeeds` (now only on `several_needs`), `askodoxNeedsSeller`,
      `_isContinuation` / `_looksLikeGeneralFollowUp`, `askodoxAssessSupport`.
  - C6: a sell listing is never created by the turn. A completed sell deal → confirm row
    "ఈ లిస్టింగ్ పెట్టాలా? అవును / కాదు / ఆపు" → yes → `_createRealListing`. `_reviewDraft` (photo drafts)
    fills the price, then shows the same confirm row before `publishDraft`.
  - C7: `message_seller` → ONE chip "<shop> కి పంపు" under the answer; a tap relays it.
- **D. AI-silent.** `_wordTurnWhenAiSilent(typed, …)` runs today's word intercepts in today's order. Then today's
  C5 word helpers apply as today.
  - Each moved block becomes `Future<bool> _cardFare(String typed, {String? aiReply})` (likewise
    `_cardRecharge`, `_cardJoin`, `_cardOrderRule`, `_cardAgent`, `_cardCapability`, `_cardCatalogue`,
    `_cardTool`, `_cardSignOff`, `_cardGuide`, `_cardFollowUp`, `_cardConfirm`, `_cardRelay`).
  - A block never adds the user turn, never clears the composer and never toggles `_sending`; `_sendTurn` does
    that once, before B.
  - C1 and D call the same functions.

A-cart: `hear` may still change the cart (visible, undoable). A heard `confirm` no longer sends:
- the cart card shows its confirm row (keys `askodoxChatConfirm-cart-yes|no|stop`);
- `pos_menu_voice` confirm reply becomes "పంపాలా?" / "Send it?" (the kiosk shares `deskAssist`, so the desk
  kiosk gets the same row);
- while the row is open, a bare yes / no / stop answers it BEFORE `hear`.

Confirm row: ONE widget `AskodoxChatConfirmRow(kind, onYes, onNo, onStop)`, text buttons only (no icon), te / hi / en
words from the app's language (other languages: English, like today's chips). Kinds: `cart`, `option`, `listing`,
`order_rule`.

`order_rule` card: `/api/pos/me/order-rules/say` gains `dry_run: true` (parse + preview, nothing saved). The
confirm row's yes calls it again without `dry_run`.

Catalogue card: an OFFER (yes / no). The role flips and the editor opens only on yes.

### 4.2 Decision class
`InAppAssistantDecision` gains:
- `chatCard` (String, `''` default);
- `aiDecided` / `aiSilent` getters (§4.1);
- `isSafetyReply` (`source in {safety, credits}`).

Entity reads use `entityText(k) == 'true'`.

### 4.3 Icons (Shorebird)
No new icon and no icon-drawing framework widget. Confirm row = text buttons; Directions = a text button. A patch
with a new icon is refused.

## 5. Guards and rules
- `backend/tests/test_ai_decides_actions_guard.py`:
  - (a) Source scan: `poster_file.wanted`, `document_file.wanted`, `diagram_file.wanted`, `real_photo.wanted`,
    `presentation_file.wanted`, `sheet_file.wanted`, `idea_check.wanted`, `explainer.wants_story`,
    `explainer.wants_video`, `explainer.how_to_use`, `wants_guide(`, `wants_advice(`, `trim_to_asked_length` and
    `explain_lens.again` appear nowhere in `in_app_assistant.py`, `attachments.py` or `decide()`.
    `deep_think.asked`, `photo_video.asks_to_make` and `intelligence_gate` intents appear only in the named stop /
    chip spots (an exact allow-list of `(file, function)` pairs in the test).
  - (b) Each §7 false-hit sentence, with a fake AI that chose nothing → no poster / document / slides / sheet /
    picture / video / story / redo / guide rewrite / info card / trim.
  - (c) The same fake with the field set → it is made.
- `test/features/home/ai_decides_actions_guard_test.dart`:
  - (a) Source scan of `_sendTurn` from `Future<void> _sendTurn(` to the first `decideStreaming(`. Only the
    identifiers of the A-list (written in the test, with the reason for each) may be called. The bodies of the
    helpers the A-list calls are scanned too.
  - (b) Every other `askodoxLooksLike*`, `askodoxToolIntent`, `askodoxConfirmsAction`, `askodoxFollowUpIntent`,
    `askodoxIsSignOff`, `askodoxChatAgentOf`, `askodoxRouteMessage`, `askodoxWantsToList`,
    `askodoxWantsHumanAction`, `askodoxIsResultsQuestion`, `askodoxGuideFor` and `askodoxWantsSellerCatalogue`
    call sits inside `_wordTurnWhenAiSilent` or a `_card*` function.
  - (c) Widget tests with an AI-decided fake:
    - "40 పైన" after the AI's own age question → not transactional;
    - "ok" + results + action `answer` → no order;
    - `act_on_option` without `confirmed` → confirm row, with it → order to the MATCHED option;
    - "auto 15 rupees" + no card → no fare card, `fare` → card with the endpoint's text;
    - menu "అంతే" → confirm row;
    - a `safety` reply is shown as-is.
- `.claude/rules/ai-decides-actions.md`: the §1 table; a new action = a field / `chat_card` value / chip entry +
  prompt line, never a word list; the owner's "lock this word" = a meaning line in the prompt.
  `ai-decides-cards.md` links to it.
- CLAUDE.md gotchas updated:
  - "typed yes" = `act_on_option`, with a confirm row unless `confirmed`;
  - short detail answers = refinement only (§4.1 C5);
  - the search gate text ("user 'show me' > brain readiness") is corrected: show-me is AI-decided.
- `docs/approved_features.json`:
  - new entry `ai_decides_every_action` (mid-list);
  - `expected_behavior` / history updated (never deleted) for `chat_fare_estimate`, `chat_poster_maker`,
    `chat_calc_bill` (free-core note), `picture_story_default_kept`, `chat_think_deeper_offer`,
    `explain_lens_chips`, `chat_files_charts_real_photo`, `chat_idea_check`, `presentation_file_download`,
    `recharge_bills_by_shops`, `auto_delivery_rides_dispatch`, `chat_photo_video`, `smart_tools_vision_inspection`
    and any other entry whose text says "words trigger".

## 6. Rollout
1. **Server PR**:
   - §2, §3, `ai_choice.py`, the `dry_run` on order rules, the smart-tool `chat_actions` keys, the server guard,
     the rule file, the registry entries and test fakes;
   - `chat_card` is never sent without the capability, so today's apps are unaffected;
   - after deploy: `/health` commit, then about 15 live probes on production (5 true asks: poster, PDF, picture
     story, "two lines", GST rules; plus the §7 false hits) and the `ASKODOX AI CHOSE` / `BRAIN TIMING` lines;
   - fix the prompt if an AI field is missed, before the app PR.
2. **App PR (Dart only)**:
   - §4, the app guard, and the CLAUDE.md lines;
   - Shorebird patch on the newest release from main (1.0.0+2012 once it shipped; 2011 phones get it from a branch
     cut at the 2011 commit, see CLAUDE.md);
   - cherry-pick onto `claude/patch-1990-p4` for 1.0.0+1990 (check that `askodoxChatConfirm` uses no new icon on
     that base).
3. **Test churn** (fixed in the same PRs):
   - backend: about 50-80 tests across about 33 files get the AI field in their fakes. The biggest are
     `test_guide_mode_claude_brain` (planner fake: `steps`), `test_explainer`, `test_poster_file`,
     `test_chat_files_route`, `test_deep_think`, `test_explain_lens`, `test_round2_intelligence`,
     `test_photo_video` and `test_video_create_not_search`;
   - app: about 8-12 of the 36 AI-decided unified-flow tests get the AI field; the AI-silent harnesses are
     unchanged.

## 7. False hits fixed (checked by running today's functions)

Server:
- `deep_think.asked("బోర్ ఎంత లోతుగా వేయాలి?")` and `("send full detail of my order")` → re-answered the old
  question.
- `explain_lens.again("పిల్లలకి ఏ టీకాలు వేయించాలో చెప్పు")` and
  `("social media lo ela promote cheyali cheppu")` → old question re-told.
- `poster_file.wanted("SSC బోర్డు పరీక్షలు ఎప్పుడు?")` and `("iPhone 16 price list in India")` → poster.
- `document_file.wanted("పాస్‌పోర్ట్ కి ఏ డాక్యుమెంట్స్ కావాలి?")` and `("give me a motivational quote")` → PDF.
- `presentation_file.wanted("presentation ఎలా ఇవ్వాలి, భయంగా ఉంది")` → .pptx.
- `photo_video.asks_to_make("How do people make money from YouTube videos?")` → video making.
- `explainer.wants_story("ఎందుకు అడుగుతున్నారు?")` → story.
- "ITC" → a GST card.

App:
- "40 పైన" → transactional.
- "సరే" after advice with results on screen → an order was sent.
- "ace" inside a word → fare card.
- menu "అంతే" → the order was placed.
- "order 2 biryani from Paradise" → a request to the first card's shop.

## 8. Goldfish questions
- **Yes / no / stop:** orders (C2 unless confirmed), menu send, listing, order rule, catalogue switch. Real photo /
  photo video spend credits on the AI's `make` exactly as they do today on words; a chip or a clear ask is still
  needed.
- **All businesses:** universal fields; no business named.
- **New customer:** no jumps on words; card numbers come only from the card; one question at a time (S11-S13
  unchanged, `_asks_already` kept).
- **Cost:** no extra call on normal turns; the cards pay one planner + routing turn; the free core stays free and
  fast.
- **Phones:** one text-button row; Dart only.
- **Languages:** meaning-based prompt lines in any language; the confirm row is in te / hi / en; other languages
  get English (today's chip limit).

## 9. Not changed, on purpose
- The AI-silent word path (app).
- The evidence and honesty guards.
- The answer library.
- The crisis line.
- The S11-S13 honest offers.
- The free core before the AI.
- Photo keeping on words (storage only).
- The shop's own order screens (entrance kiosk `/pos/:id/desk-phone`, order desk `/order-desk`, staff counter
  `/desk/:id`) still place the order on a heard "అంతే" (built: 2026-12-11). Reason: the person is already on an
  order screen whose cart and total are in front of them, saying "that's all" there is the yes itself, and the kiosk's
  own pay step (QR / cash) follows. The chat is different: there the menu card may be one card among many, so it asks
  "పంపాలా?" with the yes / no / stop row first (A-cart).
- "show me" (`askodoxWantsResultsNow`) after the AI already chose a search but sent no `search_ready`: it settles only
  "search now or ask one more detail", never starts a search (owner 2026-12-07 guard `show_now_guard_test.dart`).
