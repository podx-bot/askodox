# The app's own language, by talking (2027-01-02)

The owner (2027-01-01, with a picture): "Language is a big problem. In Claude the languages change automatically." Since then the ANSWERS
follow the language a person speaks (`docs/designs/auto-language/`). The buttons and pages do not: whoever began with English buttons keeps
them, and asked in the chat, ASKODOX only explains where to tap. On 2027-01-02 he left the choice of the next work to us.

## What a person gets
1. **Said = done.** "యాప్ మొత్తం తెలుగులో పెట్టు", "buttons hindi lo pettu", "put it back in English", on the chat or on any page's bar: the
   buttons and pages change at once and one line says so. No page opens, nothing to tap. No language named: ASKODOX asks which.
2. **Asked once.** Somebody whose buttons are in English keeps talking in Telugu letters (or by voice): under an ordinary answer ASKODOX asks, in
   Telugu, whether the buttons and pages should be in Telugu too, with Yes / Change / No. Yes = changed. Change = "in which language?". No = fine.

The answers never depend on it: whoever wants English buttons and Telugu answers keeps both.

## Who decides
- (1) the small AI that already hears the language of every turn (`auto_language.py`), by meaning: one more field `app` = a language, "auto" (like the
  phone) or "ask" (named none), and `more` = something else was asked too. Words about a language only decide that somebody LISTENS for it; an
  ordinary turn has the same short prompt as before. Right after a question about it, that question goes to the small AI too ("హా పెట్టేయ్").
  Nothing else asked = one sentence of the small AI is the whole answer: no big call, no page, about a second.
  Tried first and dropped: the big answering call decides and says it itself (23 of 27, then 29 of 34): "tell me in Hindi" changed the buttons, and it kept
  explaining where to tap.
- (2) code only chooses the MOMENT to ask; nothing changes without their yes:
  - signed in, in the chat room, no card or yes waiting on the screen (`work.open`);
  - the words now and the two before them were in language X, the buttons are in another one;
  - the words now are in X's own letters (voice is written so), or they chose to read those letters. Somebody who types Telugu in English letters
    may not read Telugu letters: never asked.
  - the answer is an ordinary one: no search, card, page, chips of its own question, nothing offered already, asks nothing.
  - the words of X are all there (English, Telugu, Hindi, Tamil, Kannada, Malayalam, Marathi today); the others are still being written line by line;
  - the buttons have been in this language for a day, and nobody changed them in the last 90 days: a change seen between two turns (menu, sign-up, or
    said in the chat) is their own wish, never questioned;
  - not asked in the last 21 days; after a second time 90 days; after a third never again by itself.
- The words of the question, and what is said after yes / change / no, are written by the AI in one small call when the moment comes (about one
  call a person in three weeks). The same call may say "not now": sad, ill, angry, in a hurry, in danger. It gets 3 seconds: later = not today.

## Where
- `backend/app/services/screen_language.py`: what is said, the moment, the question, their answer. Kept: two columns on
  `spoken_languages` (when asked, how often) and the open question in the talk store under `#screens`. Both go with the account.
- `in_app_assistant.py`: request `screens`, answer `app_language`; a thin layer around the chat's answer hears the yes / change / no first and
  adds the question last.
- App: `askodoxSetScreensLanguage` (one place; ☰ uses it too), the chat and the page bar call it with the answer's `app_language`.
- Dart + server = phone patch.

## Not in it
- Somebody who is not signed in is never asked (nothing is kept about them); saying it works for them too.
- ~~The voice of payment messages has its own language setting.~~ Said in the chat too since the evening of 2027-01-02, see the end.

## After one fresh review (2027-01-02), built in
- "Put it back in English" was followed by "in Telugu too?" under the next answer: their own changes are noticed now.
- A yes to a bill or a reminder could have been taken for ours: never asked under an answer of a talk that may wait for a yes, nor beside result cards.
- "English" said to "in which language?" is no wish for the answers.
- The rest of a message stays ("in Telugu, and show me fridges"); the language the buttons are in already changes nothing.
- The shop's helper does not take the turn from it; the checker of testers' answers knows the question is no mistake.
- The look on every turn uses the thread's own connection and no write lock.

## After the owner's phone (2027-01-02, 22:12): said in the chat, it changed both ways. Three things in his pictures, and one we had found
- The open chips at the side lay over the last line of the answer. Let go within the last 60 px of the talk, they stood there while the room under it
  was not yet in sight: the talk now goes the rest of the way by itself; chips opened by hand close when the talk goes on.
- English buttons, but the chat's own box stayed in Telugu ("చెప్పండి, నేను చేస్తాను", "ఆటో", the line under it): it followed the language spoken. Once the
  buttons' language was ASKED for (said or picked in the menu, `AppSettings.said`), the box follows the buttons; else the language spoken, as before.
- "యాప్ పూర్తయింది" (the app is finished): our English word "done" put into Telugu word for word.
- "Say the payments in Hindi" was sometimes answered with "I am changing it" and nothing changed. The same small AI hears it (`pays`), the app changes the
  phone's own payment voice (`askodoxSayPaymentsIn`), the server the shop's: the shop they stand in, or the only one they own, and only its owner. With
  several shops, or as staff, the answer says that the shop's voice stays. Older apps: as before.
