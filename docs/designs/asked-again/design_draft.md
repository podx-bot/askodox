# A repaired mistake is asked again (owner 2027-01-02)

Owner, after a reel on AI teams that check their own work: "Yes" to "is the check done, and does a mistake that was found become a check for good? finish what is missing".

## What was there
`answer_checker.py` finds a wrong answer and, after his yes, writes an approved correction. `answer_corrections.regression_cases` lists those "for staff to
re-ask". Nobody re-asked them: a lesson the brain does not follow, or a code repair that did not repair, was seen only when he met it again.

## What
`answer_again.py`, job every hour, at most `PER_RUN` questions a time:
1. Every approved correction about one question is a case. His yes on the today page makes it with the talk before the question; older ones come from the list.
2. The case is asked of the chat's own brain (routing, lessons, calculator), as nobody: no account, no shop, nothing is written, sent or opened.
3. The hard model compares: is the OLD mistake there again, or is the approved answer followed (other words are fine)? "Cannot tell" is its own answer.
4. "Again" counts only when a second asking ends the same. Then it stands on the today page and in the developer's list (`GET /admin/cc/answer-checks`,
   key `back`), and one alert goes out. It is asked every day until it is right, then it closes by itself: no yes is asked of him.
5. Right: asked after 1, 3, 7 days, then every 7. Every new main version asks nothing extra (cost).
6. A fault of the APP (`to_fix`) waits until it is marked fixed, then it is asked at once.

Money: `checker.again_rupees_a_day` (15), its own limit, so the live check is never starved. The switch is the checker's own.

## Limits
Not asked again: a photo's facts, words that hid a number, a bill made by code before the AI, anything that needs the shop's own books (the judge says "cannot
tell"). It measures; it changes no answer and no code. Staff and testers' words only, as before; the talk kept with a case is removed after 180 days and with the account.
