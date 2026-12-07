# Money study library (owner 2026-12-07)

- The library HELPS the chat, never locks it. Owner: "don't lock the chat to fixed questions like a chatbot; whatever
  is asked, answer it correctly, as far as you know". `money_library.prompt_block` adds checked rules + worked numbers
  as facts; the brain still answers from its full knowledge. Never add "only answer from the library" / "not in the
  library" wording, never a word list that replaces the AI answer.
- A question typed or spoken on `/learn/money` or `/learn/agents` goes to the AI chat (`AskodoxChatRequest.ask`), never
  to a word match that says "could not tell".
- Finance items: a question the company's document does not answer still gets a labelled GENERAL answer
  (`finance_items._with_general`) -- never only "not in the document".
- Topics are DATA (`money_library_data.TOPICS`, te + en, rule source when there is one). No company named good or
  bad; a company's own claim ratio / rate / fee changes every year: looked up live with the year and the source.
- A company's own numbers come ONLY from `money_study_live.insurer` (each figure's quote must stand in its search snippet,
  its number in its quote, with year + source). Never type a company's ratio into data or a prompt, never a verdict.
- Other languages: translate the English card once (`money_study_live.card`), refuse a translation that changes a number.
- Pictures = numbers worked out in code (`money_library.picture`), never typed into the data.
- Guard: `backend/tests/test_money_library.py::test_prompt_block_adds_facts_but_never_locks_the_answer`.
