# The language changes by itself (2027-01-01)

Owner, with a picture of his chat: he typed "frize konali" (Telugu: I want to buy a fridge), then "dep frezee", and both were answered in
English. "Language is a big problem. In Claude the languages change automatically; if we put it in that mode, everybody can speak in
whatever language they want."

## Why it went wrong
- Code decided the language BEFORE the AI read the words: a table of common words. "konali" is not in it, so the phone's language won, and
  his buttons are in English.
- A language picked in the menu was also a lock on the answers.
- The mic was told the language of the buttons, so Telugu could be listened to as English.
- The AI itself knew: the checker that reads every tester's answer said "wrong language" at once and wrote the right one under it.

## What decides now
1. The AI. In the same call, before the answer, it writes `shows` (the language these words show, or none) and `lang` (the language it
   answers in). No extra call, no word list.
2. Words that show none ("dep frezee", "Samsung 253L", "ok", "7") keep: this talk -> their usual language -> what they asked ASKODOX before ->
   the phone.
3. "From now on answer in Hindi", said in any words, is kept until they say otherwise.

Kept per person: codes of the last 12 turns and the wish. Never their words. Deleted with the account.

## Letters
As before: the letters they typed, or their own choice ("తెలుగు అక్షరాల్లో చెప్పు" under the first such answer). The offer now also comes for
words no table knows. A product name typed in the middle of a talk in Telugu letters does not change the letters.

## The app
- No lock any more; an old one on the phone is removed at the next start.
- The language sheet in ☰ says what it is for: buttons and pages.
- Headings, buttons and chips drawn with an answer follow the language the server heard.

## The mic
No fixed language. A clip under about a second and a half ("అవును") goes with the person's usual one, and a hearing that is not sure is asked
once more with it. English is never sent: it is what a phone says when nobody chose.

## Not in it
- The language of the buttons does not change by itself.
- Pages that only know Telugu and English keep those two.
- Hearing was not checked on real recordings; the log line `ASKODOX VOICE LISTEN ... heard= sure=` shows it after the next use.
