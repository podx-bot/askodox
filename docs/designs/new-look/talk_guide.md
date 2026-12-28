# One way of talking, on every page and in the chat (owner 2026-12-27)

His words: the way the chat talks when an order is placed or an inner page opens, how the flow comes, the texts, the
pronunciation, the way it answers: one neat manner on every page, inner and outer.
Most of this is already built in pieces. This page is the ONE list; each line names the place that holds it, so nobody
writes a second version. "Gap" = still to do.

| Moment | The manner | Holds it |
|---|---|---|
| Greeting | a wish for the time of day + first name, then what stands out today. Never a remark on the hour, never "come, sit". | `askodoxDayWish` / `askodoxOpening` (`talk_lines.dart`): Home, the brief, the desk phone, the shop's evening line; `shopkeeper_talk.py` |
| Asking | the thing is already filled in with the best guess; ask only the ONE missing detail; one yes at the end, not at every step | rules `flow-not-locked`, `ai-decides-actions`; `shop_talk.py`; a box only the person can fill opens with ready answers: `AskodoxGuessChips` (`shared/widgets/guess_chips.dart`), known name / shop name: `askodoxKnownName`. Counts: `askodoxHowMany` / `how_many` ("1 బిల్లు", never "1 బిల్లులు") |
| Choice | అవును / సరిచెయ్యి / కాదు | rule `three-answers` + guard |
| Answer | the answer first in one short line, then the slip or list, then the next step in one line. No "we have an option, open it?" | `ai_choice.py`; empty texts: `askodoxTalkLines` |
| Confirming | say the names, how many and the total, then ask once; after the yes say what is done and what happens next | `shopkeeper_order.py` |
| News | ASKODOX speaks first: order taken, sent, km left, arrived. No news = silence | `shopkeeper_order.WAYS`; real shops: `pos_frontdesk.STAGE_TEXT` (a push at every stage) |
| Trouble | say what did not happen in plain words, what is safe, and the way out in the same line. Never a code, never "something went wrong" | `AskodoxSay` + `askodoxTalkLines` in `lib/core/i18n/talk_lines.dart` (new look only; `askodoxWords()` and `askodoxTalk()` read it). A new page uses a line from there, never its own |
| Feeling | money, dues, bills, steps are said plain; warmth only where it fits; whisper only in a quiet moment | rule `voice-tags` |
| Typed / spoken | typed gets text, spoken gets voice | `askodoxReplyFollowsInput` |

## How things are said aloud
| On the screen | Said | Holds it |
|---|---|---|
| ASKODOX | the brand's fixed sound | `askodox_self.fix_spoken_name` |
| షాప్ / టేబుల్ | షాప్ లేదా టేబుల్ | `speech_words.for_voice` |
| ₹1,280 | వెయ్యి రెండు వందల ఎనభై రూపాయలు | `telugu_aloud.py` (his phone first; `ASKODOX_NUMBERS_ALOUD=all` = everyone); still to be heard by ear |
| ₹160/kg | కిలో నూట అరవై రూపాయలు | `telugu_aloud.py` |
| 2.5 kg | రెండున్నర కిలోలు | `telugu_aloud.py` |
| 18-12, 6:30 PM | డిసెంబర్ పద్దెనిమిది, సాయంత్రం ఆరున్నర | `telugu_aloud.py`, `shop_talk._spoken_dates` |
| phone, OTP, help numbers | digit by digit | `telugu_aloud.py`; bill no. INV/2627/000010 = "బిల్లు నంబర్ పది", number plates letter by letter |
| people's names | as the person writes it + గారు for customers; never spelled | `pos_payment_alerts.spoken_name`; `telugu_aloud.py` (RAVI -> Ravi, Dr -> డాక్టర్, Smt -> శ్రీమతి) |

Order of work: (1) the order flow on a real shop, heard and read end to end; (2) `for_voice` learns money, weight, date,
digits (code, free, with tests); (3) one list of greeting / empty / error lines used by all pages; (4) the pages in `pages.md` order.
