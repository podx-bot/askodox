# AI decides every action — design draft

Owner 2026-12-11: "అవును, మొత్తం 60 మార్చండి" (see `concepts_brief.md`). Before this change the server had about
30 word rules and the app about 31. Each one looked at the person's words and acted by itself: it opened a page,
sent an order, made a file, re-answered an older question, or swapped the AI's reply. After this change, every
action is the AI's own choice for this turn. The old word rules run only when the AI gave no answer.

## 1. The rule (one, for everything)

| Who decides | Allowed to START an action / card / reply swap? |
|---|---|
| The routing AI's JSON (`action`, `domain`, `transactional`, `app_action`, new fields below) | YES |
| The planner AI (`search`, `level`, new `redo`, `steps`) | YES |
| The person's tap on a chip / button ASKODOX showed (exact chip text, card buttons) | YES |
| The person's answer to the ONE question / card ASKODOX itself left open (the last assistant turn asked it, or the card is still open and listening) | YES, but anything that moves money / publishes / saves a setting asks yes / no / stop first |
| Word lists | NO, they may only STOP: crisis / illegal asks, a video-making ask sent to a shop search, a question about videos, the app's own name stopping a web search. They may also refine something the AI already chose (pick which option, which brand). |
| Word lists when the AI gave no answer (net off, AI down, empty decision) | YES, exactly as today (nothing breaks offline) |

Not actions (they stay as they are): the choice of language or script (`romanized_reading`, `script_match`,
`reply_locale`); live web EVIDENCE added to the prompt (`live_lookup.lookup_kind`: it adds facts, and the AI still
writes the answer); honesty guards that only remove a false claim (`live_lookup.guard_reply`, the app's
`askodoxStripResultClaims`, `askodoxReconcileReplyPrices`, `askodoxReplyAltersSize`); the crisis help line
(`crisis_support.ensure_help_line`); the answer library (it returns an earlier AI decision for the same question).

## 2. New fields the AI fills

### 2.1 Routing JSON (`routing_prompt()`, `universal_ai_assistant_service.py`)
The key list (today `reply, domain, transactional, action, …`) gains these. Every one defaults to `""` / absent and
means "nothing":

| Field | Values | Meaning (prompt line, any language, by MEANING) |
|---|---|---|
| `make` | `""`, `poster`, `pdf`, `word`, `slides`, `sheet`, `picture`, `real_photo`, `video`, `story`, `story_video`, `idea_check` | The person asks ASKODOX to MAKE / HAND OVER this thing now. A question ABOUT the thing is `""`: "presentation ఎలా ఇవ్వాలి?", "పాస్‌పోర్ట్ కి ఏ డాక్యుమెంట్స్?", "SSC బోర్డు పరీక్షలు ఎప్పుడు?", "how do people make money from YouTube videos?". `story` = they want it SHOWN as picture steps; `story_video` = a video of the picture story above; `video` = a video made from THEIR photos; `idea_check` = they want a new business idea checked. |
| `asked_length` | `""`, `word`, `1`..`5` | The person set the answer's length ("ఒక్క మాటలో", "two lines"). |
| `info_card` | `""`, `income_tax`, `gst`, `fraud`, `smart_trick` | The person asks about income tax rules, GST rules, a scam / fraud to avoid, or a buy-vs-rent / repair-vs-replace / pack-price sum. "ITC biscuits" is not GST. |
| `unsafe` | `""`, `fraud`, `tax_evasion` | The person wants to CARRY OUT a scam / tamper / forge, or to evade tax with false bills. |
| `chat_card` | only when the app sends capability `chat_cards` (section 4.2) | An in-chat card the app draws. |

The routing prompt also gets these lines:
- `action: "order"` (or `"book"`, `"contact"`) when `searched_for.actionable` > 0 and the person agrees to order /
  book / contact one of the options shown. A bare yes right after you offered that counts. `entities.option` = the
  position or title.
- `action: "answer_about_options"` when the person asks about the options on screen (compare, cheapest, nearest,
  which is better, reviews, directions).
- `action: "answer_app_question"` for a question about ASKODOX's own feature.
- For RIDE / PARCEL a pickup or drop question IS allowed. The "never ask for location" lines become "never ask for
  the person's OWN location again; a pickup / drop point for a ride or parcel may be asked".

`ALLOWED_ENTITY_KEYS` gains `option`, `only_best` and `agent` (`_clean_entities` drops unknown keys today).
The fields sit AFTER `reply` in the JSON template, so the reply still streams first (speed).
`_parse_ai_choice(data)` (new, in `ai_choice.py`) keeps only the allowed values: anything else becomes `""`.

### 2.2 Planner JSON (`PLANNER_PROMPT`, `_plan`)
`{"search", "query", "level"}` gains:
- `redo`: `""` | `deeper` | a lens key from `explain_lens` (engineer, science, history, phd, social, simple, real,
  voice_teacher, voice_principal, voice_elder, voice_grand, voice_parent, voice_friend, voice_philosopher,
  voice_akka, voice_anna, voice_young, voice_coach). Set it only when the latest message asks to answer the PREVIOUS
  question again: fully / in more depth, or told another way. A new question that merely contains such a word
  ("బోర్ ఎంత లోతుగా వేయాలి?", "send full detail of my order", "పిల్లలకి ఏ టీకాలు?") is `""`.
- `steps`: true when the answer is how-to steps: fixing a phone / app problem, or explaining a screenshot or
  document. Never true when the person asks where to buy, to find shops, or for videos.

`_plan` keeps only known values. The lens keys come from `explain_lens._BY_KEY`, never typed twice. The small-talk
skip (`is_small_talk`) and the about-shown skip return `redo: ""`, `steps: False`.

## 3. Server changes, rule by rule

`said` = the person's own words. "Old words" = the helper used today. `make`/`info_card`/… = section 2.

| # | Where | Today (word rule) | After |
|---|---|---|---|
| S1 | `decide` start | `deep_think.asked(own_words)` re-answers the previous question deeper | Pre-planner only for: the exact `deep_think.CHIPS` text, or a bare yes right after `deep_think.OFFER_LINES` (answers to our own offer). Otherwise the planner's `redo == "deeper"`. Planner `{}` = old words. |
| S2 | `decide` start | `explain_lens.again(own_words)` | Planner `redo == <lens>`. Planner `{}` = old words. |
| S3 | `decide` guide fast path | `wants_guide(said_early)` skips the routing call | Planner `steps`. The early route still starts (it is dropped when `steps` is true). Planner `{}` = old words. |
| S4 | post-processing `guide` | `wants_guide(said, facts, action)` | `model_action in {explain_steps, guide, how_to}` or `plan.steps`. |
| S5 | `routed_explain` | keeps the routed reply only when the words are NOT how-to | Keeps it when `model_action == explain_steps`, `not plan.steps`, reply ≥ 80 chars. |
| S6 | advice | `deep or wants_advice(said)` | `deep or model_action == "advise"`. The late-evidence re-ask skips only when `model_action == "advise"`. |
| S7 | about the app | `is_about_app(said)` forces `answer_app_question` | Forced when `model_action == "answer_app_question"`, or when ASKODOX / an ASKODOX-only feature name is named (`is_about_askodox` / `app_facts.names_feature`) AND the AI chose no search / order / book (a stop). The loose "app term + the word app" match is no longer forcing. The web-evidence skip on `is_about_app` stays (a stop). |
| S8 | `crisis_support.illegal_request` | refuse | KEEP (stop, safety). |
| S9 | `_asks_to_create_video` + a search action | one honest line | KEEP (stop). |
| S10 | `_video_demanded` | already the AI's `search_videos` or the chip | KEEP. |
| S11 | `_video_offer` | REPLACES the AI's answer with a yes / no question | The AI's answer stays. ONE short offer line + the yes / no chips are ADDED below it. |
| S12 | `_asks_where_to_get` (AI chose an answer) | REPLACES the answer with a question | Same as S11: answer kept, offer line + chips added. |
| S13 | `_asks_where_to_get` or chip | forces `find_local` | Only when the chip was tapped, or the AI chose `search` / `find_local` / `order` / `book`. Then the honest "checking real shops" line stays, because shop names come only from real results. |
| S14 | relation engine | `answer_about_options` over ANY AI action (≥ 0.7) | Only when the AI chose no `order` / `book` / `contact` / `search*` / `find_local` and said no `new_need`. |
| S15 | `_strip_location_question` | strips any location question | Skipped for domain RIDE / PARCEL. |
| S16 | `trim_to_asked_length(reply, said)` | word list `_LIMIT_ASK` | `asked_length` from the AI (`answer_card.trim_to_length(reply, asked_length)`). The old word function is kept for the AI-silent path only. |
| S17 | route `_capture_typed_correction` | words OR the AI's `corrected` | The AI's `corrected` only. With no decision: old words. |
| S18 | route `_intelligence` | regex cards; refusals replace the reply | `unsafe` → today's refusal reply + awareness card. `info_card` → that card (`intelligence_gate.card_of(kind, message, language)`, the same builders). No field → no card. |
| S19 | route `_own_shop_order` | a shop name in the words → menu card REPLACES the answer | When the AI chose commerce (`transactional`, `order`, `book`, `find_local`, `search`): as today. Otherwise the AI's answer stays and the shop gets ONE "open its menu" button (offer) under it. `make_intent.asks_visual` stays (a stop). |
| S20 | route `_with_idea_check` | `idea_check.wanted(words)` | `make == "idea_check"`. |
| S21 | route `_with_story_pictures` | `wants_story(words)` / ≥ 2 `@@` → reuse a kept story; safety net `story_from_reply`; `wants_video(words)` | A kept story is reused only when the AI wrote ≥ 2 `@@` lines or `make == "story"`. The safety net only runs when `make == "story"` and no `@@` came. The video comes only on `make == "story_video"` or the exact video chip / link text. `_NO_STORY_ACTIONS` stays. |
| S22 | route `_with_photo_video` | `photo_video.asks_to_make(words)` | `make == "video"`. The answer-library skip on those words stays (a stop). |
| S23 | route `_with_files` real photo | `real_photo.wanted(words)` | `make == "real_photo"` or the exact chip "నిజమైన ఫోటోలా చూపించు" / "Real photo laga chupinchu" / "Show it as a real photo". |
| S24 | poster | `poster_file.wanted(words, context, action)` | `make == "poster"` or the exact size chips (status / A4). A failed poster ADDS a sorry line and never replaces the answer. A decision with a failed `make` is not saved to the answer library (`answer_library.keepable` checks a new `make_failed` flag). |
| S25 | PDF / Word | `document_file.wanted(words)` | `make in {"pdf", "word"}` (the kind comes from `make`). |
| S26 | picture | `diagram_file.wanted(words, context)` | `make == "picture"` or the exact chip "బొమ్మగా చూపించు" / "Bomma ga chupinchu" / "Show it as a picture". The `offer_picture` chip stays (an offer). |
| S27 | slides | `presentation_file.wanted(words)` | `make == "slides"`. |
| S28 | sheet | `sheet_file.wanted(words)` | `make == "sheet"`. |
| S29 | `law_library.match` | the substring "fir" matches inside other words | Whole-word match (evidence hygiene). |
| S30 | `deep_think.with_offer` | adds a second question | No offer line when the spoken part already holds a question (any `?` / `?`-like end in any script). |

Kept as they are (they decide nothing, or they only stop): `_needs_lookup` / `_grounding_spec` (evidence),
`_EarlyLook`, `wants_buying_guide` (AI domain + subject, words only stop the selling side), `_with_skill` (AI
`app_action`), `_learn_about_me` (the AI decides which facts to keep), the romanized and script layers, and the
answer library.

### 3.1 One helper module: `backend/app/services/ai_choice.py`
- `MAKE`, `INFO_CARDS`, `UNSAFE`, `LENGTHS`, `CHAT_CARDS`: the allowed values (data).
- `read(data) -> dict`: cleans the routing JSON fields.
- `make_of(decision)`, `chip_make(user_words) -> str`: the exact chip texts map to a `make` (one table, te / Tenglish /
  en, taken from where the chips are written, so a chip text change is one edit).
- `chosen_make(decision, user_words) = make_of(decision) or chip_make(user_words)`: every route hook asks this.
- The decision dict carries `make`, `asked_length`, `info_card`, `unsafe`, `chat_card` internally. The route pops
  `make`, `asked_length`, `info_card` and `unsafe` before `AssistantDecision(**decision)`. `chat_card` is a new
  OPTIONAL response field, so the app gets it (older apps ignore unknown keys).
- One log line per answer: `ASKODOX AI CHOSE: make= card= info= unsafe= length= redo= steps= action=`, with no user
  text, to watch in production.

### 3.2 Speed and cost
- No new model call on the normal path. The new JSON fields add about 10-20 output tokens to the routing call.
  The planner gains 2 small fields.
- S3: the guide turn pays planner + guide writer, the same as today (today's `guide_early` path also waits for
  `_plan`). The dropped early route is one extra cached Haiku call on guide turns only.
- S1/S2: a redo turn (rare) needs a second `_plan` on the previous question, about 0.7 s.
- After merge: the `askodox-chat-speed` skill reads `ASKODOX BRAIN TIMING` and compares `first_ms` / `total_ms`.

## 4. App changes (`lib/features/home/presentation/askodox_primary_home_screen.dart`, `_sendTurn`)

### 4.1 The new order of `_sendTurn`
- **A. Before the AI call (allowed list only, guarded by a test, section 5).**
  - A0: the send / empty guards, and the offline turn (`_offlineTurn`, the phone's own records, no net).
  - A1: answers to ASKODOX's own open card or question:
    - the open shop cart (`shopCart.hear`), see A-1 below;
    - the fare card waiting for a place (`_farePending`);
    - the calc card waiting for a rate;
    - the listing draft review (`_pendingDraft`) — only when the LAST assistant turn is that review question;
    - the catalogue offer answer (`askodoxCatalogueReply`) — only when the last assistant turn is that offer;
    - the pending clarification;
    - a question about the video shared in the latest user turn or shown in the latest assistant turn (`_answerFromVideo`).
      Its "not in this video" answer falls through to the AI.
  - A2: attachment analysis. The analysis AI's own `image_request` decides the image studio, as today.
- **B. The AI call.**
  - When results are pinned, the message always carries a reference block (`Options on screen (reference only):`
    + `_resultsContext`, ≤ 1500 chars). The old discussOnly marker is sent only on the AI-silent path.
  - `searched_for` gains `actionable` (the count of options with an order / request button).
  - The capability `chat_cards` is sent.
- **C. AI usable (`aiUsable`): only the AI's choices act.**
  - C1: `decision.chatCard` → that card's block (4.2), drawn with the AI's own reply text (the card's fixed text only
    when the reply is empty).
  - C2: `decision.action in {order, book, contact}` + actionable results + `!decision.newNeed` →
    `_actOnConfirmation(text, actionable)`. `askodoxPickTarget` still picks which option (a refinement).
  - C3: `decision.action == answer_about_options` → the AI's answer. `brainGates` becomes
    `aiUsable && gatesSearch && action != answer_about_options`. Directions = a "Directions" button under the
    answer (it opens Maps on tap), never opened by itself.
  - C4: `app_action` as today (auto-open rules unchanged). The smart tools get real `chat_actions` keys, so the AI
    picks them like any page.
  - C5: the deal flow uses ONLY the AI's facts:
    - transactional = `decision.transactional || isConcreteNeed`;
    - the word helpers `isShortDetailAnswer`, `askodoxWantsResultsNow`, `askodoxWantsSingleResult`,
      `askodoxBudgetRange`, `askodoxExplicitSize`, `askodoxDetectBrand`, `askodoxQualifierReply`,
      `askodoxDetectRole`, `askodoxRequestedGroups`, `askodoxChannelPreference`, `askodoxSplitNeeds`,
      `askodoxNeedsSeller`, `_isContinuation` / `_looksLikeGeneralFollowUp`, and `askodoxAssessSupport` do not
      change the turn;
    - the brain's `facts` / entities fill budget, size, brand and role (`applyBrainState`, as today);
    - a single best card only when the AI's `entities.only_best` is true;
    - several needs only on `chat_card == several_needs`.
  - C6: a sell listing is never created from the turn. A completed sell deal goes to `_pendingDraft` + the review
    question (yes / no / stop). Publishing happens only on that yes.
  - C7: an open order + a message the AI marks for the seller (`chat_card == message_seller`) → ONE chip
    "send to <shop>" under the answer. A tap relays it.
- **D. AI silent (no decision, `source != universal_ai`, empty reply).** One function `_wordTurnWhenAiSilent` runs
  today's word intercepts in today's order, with today's code (moved, not rewritten). Then the old word helpers of
  C5 apply as today. Offline (A0) is unchanged.

A-1 shop cart: `hear` may still change the cart (the card is open and listening; every change is visible and
undoable). A heard `confirm` NO LONGER sends. The card shows its confirm row "పంపాలా? అవును / కాదు / ఆపు", keys
`askodoxChatShopConfirm-yes|no|stop`. While that row is open, a typed / spoken bare yes = send (an answer to our own
question).

### 4.2 `chat_card` values (server prompt line + app block)
The server offers `chat_card` only with capability `chat_cards` (new app). Each card is described by meaning:

| `chat_card` | When (prompt) | App block (moved from today's pre-AI word block) |
|---|---|---|
| `fare` | ride / auto / cab / parcel price or trip between places | fare card (`_fareByTurn`, `/api/mobility/estimate`) |
| `recharge` | mobile / DTH / bill recharge through a shop | service card (`/api/services/flow`), signed in |
| `partner_join` | the person wants to drive / deliver with ASKODOX | join card (`/api/dispatch/join-invite`) |
| `sum_bill` | add up amounts / make a quick sum bill | calc card (`/api/pos/calc-bill`), signed in |
| `number_bill` | shop staff billing by item NUMBERS | number bill card (`/api/pos/chat-bill`), signed in |
| `order_rule` | seller sets when orders are accepted / declined | CONFIRM row first ("save this rule?" yes / no / stop), then `/api/pos/me/order-rules/say` |
| `shop_talk` | seller asks about their own shop's numbers or wants a change | `/biz/{id}/ask` (its change dialog already asks ✓ / ✗) |
| `shop_agent` + `entities.agent` | seller asks one of their AI agents | `/biz/{id}/agents/{a}/ask` |
| `delivery_capability` | "do you deliver / carry X?" | capability answer + `/mobility` buttons |
| `seller_catalogue` | seller wants a ready item list for their kind of shop | catalogue OFFER (yes / no). The role does not flip and the editor does not open before yes. |
| `sell_listing` | the person wants to sell / list a thing (with or without a photo) | draft + review question (C6) |
| `several_needs` | one message names several different things to find | `_searchSeveralNeeds` |
| `message_seller` | a message meant for the shop of the open order | chip (C7) |

For `shop_talk` / `shop_agent` the prompt says: reply = ONE short line saying you are checking their records (the
card's answer follows). Sign-off, Phase-2 guide replies and app-care steering stay with the AI. Their old word
versions run only on the AI-silent path. Own money (`askodoxAsksOwnMoney`) and app care
(`askodoxWantsCustomerCare`) may still ADD facts to the message (evidence). Neither sets discussOnly when the AI
is usable.

### 4.3 Decision class
`InAppAssistantDecision` (`lib/services/in_app_assistant_service.dart`) gains `chatCard` (String, empty by default)
and reads `entities.only_best` and `entities.agent` through the existing `entityText`.

### 4.4 Icons (Shorebird)
No new icon and no new icon-drawing framework widget. Each confirm row reuses widgets and icons already in the
release: the shop-menu confirm row uses the card's existing button style and text only; the Directions button
uses the icon the follow-up router already shows. A patch with a new icon is refused ("assets changed").

## 5. Guard tests (CI fails on a new locked word)

- `backend/tests/test_ai_decides_actions_guard.py`:
  - (a) A source scan of `in_app_assistant.py` and `decide()`: the START helpers (`poster_file.wanted`,
    `document_file.wanted`, `diagram_file.wanted`, `real_photo.wanted`, `presentation_file.wanted`,
    `sheet_file.wanted`, `idea_check.wanted`, `photo_video.asks_to_make` outside the library skip,
    `explainer.wants_story`, `explainer.wants_video`, `intelligence_gate.build`, `deep_think.asked`,
    `explain_lens.again`, `wants_guide`, `wants_advice`, `trim_to_asked_length`) may appear only inside the
    functions named in `ai_choice.SILENT_PATHS`.
  - (b) Behaviour: every false-hit sentence of the audit (section 7), run with a fake AI that chose nothing, makes
    nothing — no poster, document, slides, video, story, redo, guide rewrite, card or trim.
  - (c) The same with the AI's field set does make it.
- `test/features/home/ai_decides_actions_guard_test.dart`:
  - (a) The source of `_sendTurn` from its start to `decideStreaming(` calls only the allowed A-list (named in the
    test). Every `askodoxLooksLike*`, `askodoxToolIntent`, `askodoxConfirmsAction`, `askodoxFollowUpIntent`,
    `askodoxIsSignOff`, `askodoxChatAgentOf` and `askodoxRouteMessage` call sits inside `_wordTurnWhenAiSilent`.
  - (b) Widget tests with a usable fake AI:
    - "40 పైన" after the chat's own age question stays on the topic (not transactional);
    - "ok" with results on screen and AI action `answer` sends no order;
    - AI action `order` sends it;
    - "15 rupees auto" with AI `chat_card` empty shows no fare card, and with `fare` shows it;
    - a menu "చాలు" shows the confirm row, not an order.
- Rule file `.claude/rules/ai-decides-actions.md`: the table of section 1, plus how to add a new action (a field or a
  `chat_card` value + prompt line, never a word list). It says that the owner's "lock this word" becomes a MEANING
  line in the prompt. `ai-decides-cards.md` points to it. Its offer wording changes to "the AI's answer stays; ONE
  offer line + yes / no chips are added".
- Registry entry `ai_decides_every_action` (mid-list in `docs/approved_features.json`): the routes are unchanged;
  the symbols are `ai_choice.chosen_make`, `_wordTurnWhenAiSilent`, `chatCard`; the widget keys are
  `askodoxChatShopConfirm-yes`.

## 6. Rollout
1. Server PR (`claude/ai-decides-actions`):
   - the new fields, `ai_choice.py`, the S1-S30 gates and the guard;
   - old apps keep working, because `chat_card` is sent only to apps with capability `chat_cards`;
   - after merge: deploy check (`/health` commit), then the `ASKODOX AI CHOSE` and `BRAIN TIMING` lines in the
     deploy log after a few real turns.
2. App PR, Dart only:
   - `_sendTurn` A/B/C/D, the chat cards, the shop-cart confirm row, the decision field and the guard;
   - Shorebird patch on 1.0.0+2011 from main;
   - cherry-pick onto `claude/patch-1990-p4` for 1.0.0+1990 (the same icon rule);
   - a release-1990 phone without the patch keeps today's behaviour (no `chat_cards` capability).
3. Test churn, expected and fixed in the same PRs:
   - backend: tests that fake a routing JSON and expect a poster / document / story / guide / card from words get
     the matching `make` / `info_card` / `steps` in the fake;
   - app: the unified chat flow tests with a usable fake AI that relied on a word override get the AI field in
     the fake. The ~105 AI-silent harnesses keep testing the old word path unchanged.

## 7. False hits this fixes (all checked by running today's functions)
- `deep_think.asked("బోర్ ఎంత లోతుగా వేయాలి?")` → re-answered the OLD question.
- `deep_think.asked("send full detail of my order")` → the same.
- `explain_lens.again("పిల్లలకి ఏ టీకాలు వేయించాలో చెప్పు")` → old question re-told.
- `explain_lens.again("social media lo ela promote cheyali cheppu")` → old question re-told.
- `poster_file.wanted("SSC బోర్డు పరీక్షలు ఎప్పుడు?")` → a poster.
- `poster_file.wanted("iPhone 16 price list in India")` → a poster.
- `document_file.wanted("పాస్‌పోర్ట్ కి ఏ డాక్యుమెంట్స్ కావాలి?")` → a PDF.
- `document_file.wanted("give me a motivational quote")` → a PDF.
- `presentation_file.wanted("presentation ఎలా ఇవ్వాలి, భయంగా ఉంది")` → a .pptx.
- `photo_video.asks_to_make("How do people make money from YouTube videos?")` → video making.
- `explainer.wants_story("ఎందుకు అడుగుతున్నారు?")` → a picture story.
- App: "40 పైన" → transactional search (tester note 24).
- App: "సరే" after an advice line with results on screen → an order was sent.
- App: "ace" inside a word → fare card.
- App: menu "అంతే" → the order was placed.

## 8. Goldfish questions (answered)
- **Yes / no / stop:** every money / publish / setting step (order, menu send, order rule, listing, catalogue
  role switch) now waits for a tap or a bare yes to ASKODOX's own question.
- **All businesses:** nothing names one business. Cards and fields are universal, and the prompt lines are by
  meaning in any language.
- **New customer:** fewer surprising jumps, and the answer is never swapped mid-voice by a word rule. The offers
  keep the AI's answer and add one yes / no.
- **Cost:** no extra model call on normal turns. Turns that used to skip the AI (fare, recharge, sums and the other
  pre-AI cards) now pay one routing call (Haiku, cached prompt). That is an owner-accepted trade for "AI decides".
- **Phones:** Dart only. Small phones see no new UI except one confirm row.
- **Languages:** every prompt line is by meaning. The chip tables are te / Tenglish / en, as the chips are written
  today. The AI-silent path keeps today's word lists for every language.

## 9. Not changed, on purpose
- The offline / AI-silent behaviour (rule 4): the old words stay there.
- Evidence and honesty guards (section 1).
- The answer library cache.
- The chat's crisis safety line when no model answers.
