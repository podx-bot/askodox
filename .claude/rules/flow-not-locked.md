# A flow, not a locked list (owner 2026-12-07)

- When the owner names one problem or one example, never build only that one sentence as a fixed rule. Think about
  the whole flow around it: what the person will ask next, the follow-ups, the problems that come up, and the way out
  for each one.
- A list in code (questions to ask, items a page needs, keys to point at) is a FLOOR, never a script. The AI chooses
  the order, adds the follow-ups that fit THIS person, answers what they ask in the middle, and then goes back to the
  unfinished topic.
- When a person mentions a problem or a wish, give the way out in a line or two, and link the ASKODOX page that solves
  it. The model picks that page from the WHOLE app (`chat_actions` catalog), never from a short hand-made list.
- Every feature teaches itself in the person's own language, because people understand only when someone tells or
  shows them. **Tell**: spoken, with one example. **Show**: open the page and point at the button. **Do**: the person
  only says yes / change / no (అవును / సరిచెయ్యి / కాదు).
- Example: the sign-up interview (`signup_interview.py`). `ASK_ITEMS` is the minimum a business page needs. It also
  covers: questions asked in the middle, the problems mentioned → `_solutions`, the customer questions of that kind
  of shop → the owner's answers saved to `shop_qa`, and every feature's how-to.
