# AI team meeting in the Command Center (owner 2026-12-28) -- PICTURE ONLY, nothing built

He asked (after a reel of a call screen with a host and five named agents): "keep these meetings ready for me, the admin, too."
Picture: `meeting.png` (three phone screens; the numbers in it are examples).

- WHO SPEAKS: the company agents that exist (`company_agents.py` ROLES): CEO, CFO, shops, marketing (with social), quality, care. Their
  facts stay the ones of `company_facts.py`: code counts, the model only writes the sentence, a number that is not in the facts is dropped.
- HOW: each says one or two lines; the one who speaks lights up, the words stand below. He may ask in the middle (hold and talk): the agent
  whose facts it is answers, with a chart when there is a row of numbers. At the end at most one decision: అవును / సరిచెయ్యి / కాదు.
  A yes only marks the proposal and opens the page (as today); nothing is posted, paid or sent.
- FACES: our own AI presenters (`assets/presenters`), never a real person.
- COST (estimate from the repo's own price list, 2026-12-28): about 1,500 letters of voice = about Rs 5 a meeting; the words about Rs 1 to 3.
  Without voice (reading only) the voice part is zero.
- OPEN, his to say: voice or only words; when (every morning by itself, or when he taps); one voice for all or a voice for each.
- NEXT after his yes: `design_draft.md`, two fresh readers, then build behind `company.on`.
