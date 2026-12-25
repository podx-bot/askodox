# One brain for every page's bar (owner 2026-12-25)

**Ask.** "We use the AI brain now; card and bot-model replies go. Audit where AI must be on the pages, keep what is needed, merge
the rest." The audit found three small systems answering on pages: the shop pages' `/ask` intent list, the page help
`/api/in-app/guide/ask` (sent WITHOUT the person's token, so it never knew the shop), and the box filler. He said "Ok".

**Change.** Words typed or said on any page's bar go to the same brain as the Home chat (`POST /api/in-app/assistant`), with
the person's token, the last turns said on the bar, and `page` = {title, steps, business_id}.

1. Server: `AssistantRequest.page`. The server adds "ASKODOX page in front: ..." after the person's words (a new
   `_APP_CONTEXT_MARKERS` entry, so every word check still sees only their own words). Never from / to the answer library.
   The shop talk uses `page.business_id` as the shop in view (`Desk` accepts only the person's own shops).
2. What the bar cannot draw (a search, a card, something to make, a shop menu) returns at once with `to_chat: true`; the app
   opens the Home chat with the same words. Nothing is made or charged for on the page turn.
3. App: `page_brain.dart` + `_lineAsk`. Order: boxes of the page (unless these words answer the bar's own question) -> the
   shop page's own `/ask` only where the shop talk is not on for this person -> the brain -> the old page help if the brain
   gave nothing. The app sends the pages this person can open (the shop's kit
   decides; more than the chat's own actions); the brain names one with `[[page:KEY]]` -> `open_page`. Its `app_action` opens too. Chips (అవును / సరిచెయ్యి / కాదు) go
   back through the same way.
4. Card capabilities are not sent, so "open the bill page" opens the page.
5. Switch `askodoxPageBrainOn` (off in tests, on in `askodoxApplyOwnerUi`).

**Not in this step.** Mentor / my team / my agent talks, the three "today" pages, removing the 9 old cards (only after the shop
talk is on for everybody). A list behind the bar may show the old figure until it is opened again.
