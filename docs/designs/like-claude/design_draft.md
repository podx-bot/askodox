# Answers the way Claude does (owner 2027-01-02)

Owner: "leave the cost out. Whatever is asked, whichever model it takes, chosen by itself: answer the way Claude does, fast and right. Now it
says something wrong, an agent repairs it, and the person is already put off."

## Why it was wrong
The insurance talk of that evening (deploy log): every answer by the smallest model, no thinking before it, and the check only afterwards.

## What happens now
1. The planner (small model, ~0.8 s) says simple / medium / hard, whether the live web is needed, and advice or a question with a true answer.
2. Beside it the small model reads the turn: what is wanted, cards, pages, things to make. It always reads, it no longer writes real answers.
3. Medium / hard: the reasoning model starts at once (`_EarlyWriter`), thinks, checks its own answer (`CHECK_FIRST_RULES`), writes. Its words are
   held until the reading says "only words"; a card, a search or a page drops them. Nothing is shown and then replaced.
4. Simple (greetings, short replies, buying asks) goes as quickly as before.

## Measured (22 questions, real models, a stronger model reads blind; `like_claude_check.py`)
| way | right | thin | wrong | first words | whole |
|---|---|---|---|---|---|
| until now (Haiku) | 7 | 12 | 3 | 1.0 s | 4.1 s |
| Sonnet 5.5, full thinking, one after the other | 19 | 2 | 1 | 9.1 s | 15.3 s |
| Sonnet 5.5, no thinking | 19 | 1 | 2 | 3.5 s | 10.0 s |
| Sonnet 5.5, low effort, beside the reading | 16 | 2 | 4 | 3.4 s | 9.8 s |
| **Sonnet 5.6, low effort, beside the reading** | **20** | 2 | **0** | 4.8 s | 9.9 s |
| the same once more, as it ships | 22 | 0 | 0 | 5.4 s | 9.9 s |
| Sonnet 5.6, medium | 20 | 2 | 0 | 6.4 s | 10.7 s |

22 questions are few, and the points a right answer needs were written by the same developer session: a direction, not a promise.

## Not in it
- Saved answers given again: answers kept from before are no longer given (`:thought`); the rest of `answer_library.py` is as it was.
- The shop talk, the demo shop and other talks with tools keep their own models.
- No fresh reviewers read this note (only the real-model check and the tests).
