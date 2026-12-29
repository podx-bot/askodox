# Sums are worked out by code, never by the model (owner 2026-12-29)

- Owner's phone: a photo of weights, "add them all, then add 123 rupees" = no right total. "Not even a calculator is used."
- ONE calculator: `backend/app/services/exact_sums.py` (`calculate`, Decimal). The shop talk has it as a tool, the chat hands a sum
  over by the routing field `sums` (the AI's choice, never a word list). A new talk that may add something up gets `exact_sums.TOOL` + `RULES`.
- A guard that refuses "money that is in no record" must let the calculator's figures through (`worked`), or the right total is sent back.
- What a photo shows goes along with the words (`facts=`), also when a talk takes the turn, and is never cut short: a cut list = a wrong total.
- "Add / కలుపు" is always +, only a rate is x. The answer says how many numbers were added, so the person can match the paper.
- After a change: `sums-check.yml` (real model, a drawn page of 34 weights) must say 0 wrong.
