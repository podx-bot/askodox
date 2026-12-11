# AI decides every action (no locked words) — concepts brief

Owner 2026-12-11, after tester note 24 ("40 పైన" was the answer to the chat's own "how old are you?" but a word
rule threw the topic away):

> "ఇప్పుడు 40 అంటే వెంటనే మనకి ఏం కొనాలి … అట్లాంటి లాక్ కమెంట్స్ ఇంకేమైనా ఉంటే … 20 దాకా కమెంట్స్ లాక్ ఉండి
> తీసేసాను అన్నారు. ఇప్పుడు ఈ 40 కూడా ఆ కేటగిరీ కిందే వచ్చిందిగా."

Audit answer: about 60 word rules are left (30 on the server, 31 in the app). A rule looks at the person's words and
acts by itself: it opens a page, sends an order, makes a poster, re-answers an old question, or swaps the AI's reply.
The AI never chose that. Owner's answer: **"అవును, మొత్తం 60 మార్చండి"**.

## The one rule (universal, never per word)

1. **An action, tool, card or reply swap happens only when the AI chose it** for this turn. The routing call already
   returns `action` / `domain` / `transactional` / `app_action`. Where a tool has no field yet, the routing JSON gets
   one more field (`make`, `asked_length`, `info_card`, `unsafe`). The planner gets `redo`.
2. **The person's own taps count as their choice.** These include the exact text of a chip ASKODOX showed, a button
   on a card, and a plain yes / no / stop answer to a question ASKODOX itself just asked. Example: the chicken shop
   "అవును" is an order only when the last thing ASKODOX said was that order question.
3. **Word lists may only stop, never start.** They may stop crisis or illegal asks, a video-making ask sent to a shop
   search, or a shop search on a question about videos. That is the existing rule `ai-decides-cards.md`, now for
   every action, not only cards.
4. **When the AI did not answer** (offline, the AI is down, or no decision), the old word rules still work exactly
   as today, so nothing breaks without the net.
5. **Language and script choice is not an action.** The romanized reading, script match and reply locale stay.
6. **Evidence is not an action.** A live web lookup that only adds facts to the prompt may still start from words.
   The AI writes the answer; nothing is shown or done because of the words.
7. **A guard test fails CI** when a new word rule starts an action: server (a list of allowed gates) and app (only
   allowed intercepts before the AI call).
8. **Owner's future "lock this word"** is written as a MEANING rule in the AI prompt (`.claude/rules/ai-decides-actions.md`),
   never as a code word list.

## What the person sees

- Same features, the same chips and buttons. Fewer wrong jumps: "బోర్ ఎంత లోతుగా వేయాలి?" no longer re-answers the old
  question "deeper", and "SSC బోర్డు పరీక్షలు ఎప్పుడు?" no longer makes a poster.
- A short answer to ASKODOX's own question ("40 పైన", "అవును", "2 kg") continues THAT topic.
- When the net is off, the app works the old way.

## Order of work

1. This design + fresh review.
2. Server PR: deploys to everyone at once (no app build).
3. App PR: Dart only, sent as a Shorebird patch on release 2011 from main and on 1990 from `claude/patch-1990-p4`.
