# The AI decides every action (owner 2026-12-11, "అవును, మొత్తం 60 మార్చండి")

The owner never wants "this word -> this action". Design: `docs/designs/ai-decides-actions/design_draft.md`.

- An action, tool, card, file or reply swap happens only when the AI chose it:
  - routing JSON fields (`ai_choice.py`): `make` (poster / pdf / word / slides / sheet / picture / real_photo /
    video / story / story_video / idea_check / stock_check), `asked_length`, `info_card`, `unsafe`, `chat_card`, plus `action`
    (`advise`, `explain_steps`, `answer_about_options`, `act_on_option`, `answer_app_question` ...);
  - the planner: `redo` (deeper / a lens key) + `redo_question`, and `steps` (how-to guide).
  - or the person tapped a chip ASKODOX itself showed (`ai_choice.CHIPS`, `deep_think.CHIPS`, a bare yes right after
    `deep_think.OFFER_LINES`).
- Word lists may only STOP (crisis, illegal, refusal words, "making a video is never a search", answer-library
  skip, photo keeping = storage only). Never add a word list that STARTS an action.
- A new action = a new value of a field / `chat_card` / chip entry + ONE meaning line in `ai_choice.prompt_block` or
  `PLANNER_PROMPT` -- never per-category code.
- The owner says "lock this word" -> a MEANING line in the prompt ("a question ABOUT the thing is not a make ask"),
  never a code word list.
- `chat_card` reaches the prompt only for apps that send capability `chat_cards`, and each card has a gate
  (`ai_choice.allowed_cards`: seller side, signed in, assisted services on, an open order).
- The shop free core (number bill, calc bill, the seller's own sales / dues talk) stays BEFORE the AI and free
  (rule `shop-free-core.md`).
- A failed make ADDS one sorry line and drops only the sentences that promised it; the rest of the answer stays.
- Logs: `ASKODOX AI CHOSE: make= length= info_card= unsafe= chat_card= redo= steps= action=`.
- APP (home chat `_sendTurn`): before `decideStreaming(` only the A-list (shop free core, the answer to a question
  ASKODOX itself asked, a bare yes / change / no to its own row). After the AI: its `chat_card` opens the card
  (`_aiCardTurn`), `act_on_option` orders the MATCHED option after a yes / change / no row (`AskodoxChatConfirmRow`)
  unless `entities.confirmed`, `answer_about_options` never searches, `message_seller` = one chip. The old word
  rules live only in `_wordTurnWhenAiSilent` (the AI gave nothing). A sell listing and a chat menu "అంతే" wait for
  the yes. The shop's own order screens (kiosk / order desk / counter) still place on "అంతే" (design §9).
- Guards: `backend/tests/test_ai_decides_actions_guard.py` (source scan + false hits + made-when-chosen),
  `backend/tests/test_ai_decides_cards_guard.py` (result cards), `test/features/home/ai_decides_actions_guard_test.dart`
  (app source scan) + the "the AI decides every action" group in `askodox_unified_chat_flow_test.dart`.
