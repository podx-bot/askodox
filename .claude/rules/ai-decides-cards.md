# Result cards: the AI decides (owner 2026-12-05)

- The owner never asked for "this word -> result cards". Shops, videos, deals and other cards appear only when the
  routing AI chose a search (its `transactional` / search action) or the person tapped a yes chip.
- Never fix a wrong answer by adding a word list that FORCES a search, a deal or cards (that is how a "వీడియో" word turned
  a make-a-video ask into shop cards). If words look like a search but the AI chose an answer, ask ONE yes / no:
  `UniversalAIAssistantService.offer_question` + `offer_chips` (te / hi / en); the yes chip text searches (`tapped_offer`).
- Word lists may only STOP a wrong search (crisis / illegal words, making a video, a question about videos), never start one.
- The app's word routing (`AskodoxHomeRequestRouting`, offline video rule) runs only when the AI gave no answer.
- Guard: `backend/tests/test_ai_decides_cards_guard.py`.
- Every other action (files, posters, stories, videos, re-answers, guides, advice, info cards, trims): the same
  rule, `.claude/rules/ai-decides-actions.md`.
