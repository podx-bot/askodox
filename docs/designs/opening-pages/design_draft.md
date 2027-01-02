# The opening pages and the sign-in, new (owner 2027-01-02)

Owner, with screenshots of another app's opening: "how attractive their first pages are: ours must be better, with our logo"; then "from
the introduction page on, the OTP, the languages, everything: show me first, then start". The pictures he saw: canvas
"ASKODOX మొత్తం యాప్: కొత్త డిజైన్" (31 pages). This note = PART 1 of it: pages 1 to 10. Part 2 = payment voice + the introduction, part 3 = Home
(Me / My Business), then the rest in the order of `docs/designs/new-look/pages.md`.

## What changes
1. A first page (bazaar picture, logo, "Buy anything, sell anything", one gold button), then the language, then THREE picture pages
   (buying, selling, bring your shop; swipe, Next, Skip), then the sign-in steps as before: terms, number, code, name, use.
2. Only a phone's very first open sees 1 to 5. A phone with a language (signed out, signing in again) starts at the number, as before.
3. No puppy and no other animal on these pages (owner: "it becomes our mascot"). The word collaborator and who is responsible for what are
   not said here (owner: that belongs to the terms).
4. Name: the big mic first (the person has just signed in, so the mic works), the heard name = yes / change / no; typing stays.
5. Every line in Telugu, English, Hindi, Tamil, Kannada, Malayalam, Marathi at once (`opening_words_more.dart`), all others through the app words.

## After one fresh review (2027-01-02), binding
- BACK on the code page leaves, as before (reading the SMS never throws the code away); elsewhere it goes one page, one picture back.
- The code field's cursor is always at the end, a digit after a full code starts a new one, the keyboard comes back after a wrong code.
- The pointing hand stands only on what the voice speaks of: not on "Continue in English" while it says "tap your language"; on the mic.
- `askodox.opening.v1` (this phone): begun = goes on with the terms, done = starts at the number.
- The name mic stops by itself after quiet, says what went wrong aloud, says the heard name back ("is your name Ravi?"). Nothing speaks into it.
- The terms' speaker button reads the six lines. The terms are called terms ("మా నిబంధనలు, ఆరు మాటల్లో").
- Lines say only what is true today: "I will find it" (not "it comes home": that needs a seller near), "can be your customer", no
  promise that the code fills in by itself.
- NOT changed: the six lines themselves (legal, the owner's). "Given to nobody" and "all deleted" are shorter than the full policy, which
  names the companies that help us and records the law makes us keep: the owner decides. The introduction's greeting still says the bill
  and order pages are being built; they are open since 2026-12-22: part 2.

## PART 2 (2027-01-02): the sound setup and the introduction, pages 11 to 14
- Only the DRAWING changed (`pay_voice_look.dart`, `opening_look.dart`): every step, key, check and memory of `pay_voice_first_*` and of the
  interview is as before.
- A step that opens a page of the phone shows a small picture of that page with the line to touch lit and a hand on it: many people do not
  read the phone's English. The words in it are the phone's own, never translated.
- The sound test is one teal page; the big speaker itself plays it again. What the phone said stands there in letters.
- The introduction: ASKODOX's words stand on the page, the person's in a soft box; what was understood is ONE line over the talk, shown only
  when there is something. What was built opens at its TOP (before: at the end of the whole talk), yes / change / no always in view under it.
- The greeting is shorter and true: no "being built" list. It says the pages that fit are opened (that is what `early_access_unlocks.py` does).
- Pictures: one new (`opening-voice-v1.webp`); the built page uses the street (a shop) or the family (no shop).
- NOT in it: a picture of the person's own goods on "your shop is ready" (the drawn page 14 showed chicken): we have no picture per kind of
  shop yet, and a wrong one is worse than the street.

## PART 3 (2027-01-02): Home, pages 15 and 21 (new look only = his account)
- The greeting stands on a picture of the side one is on: the bazaar for oneself, the street of shops for a business. Everything under it is as
  it was: today's number, the one offer, the questions at the side.
- The shop's name is NOT written on the picture (the drawn page had it): since "one name on top" (same day) it stands right above already.
- No band: on a small phone, when ASKODOX has something to say right now, or when a kind of work is chosen (its pages need the room).
- The little pictures beside "what do you want?" (chicken, saree, fan) are NOT built: those lines are written for each person by the AI, and a
  picture that does not fit the words is worse than none.

## The small bag (owner 2027-01-02, 16:34, on the drawn pages 1 and 2)
"In the first picture the shopping bag is far too big, make it small; our logo is not what stands out, the bag is. In the second one too."
Page 1: `opening-welcome-v2.webp` (the bag about a sixth of the width, soft light, more plain sky on top, more leaves below so that the button never lies on the bag), logo 104 and name 50 (were 72 and 38;
small phones 68 and 38). Page 2: logo with its name 50 (was 40), the bag's picture 88 x 102 (was 112 x 130) and the bag only half of it
(`opening-bag-v2.webp`, also on "what will you use ASKODOX for"). A clinic's sign is a GREEN cross: the red one belongs to the Red Cross by law.
The older two files stay on the server for phones without the patch.

## What does NOT change
The sign-in itself: every key, the Firebase session, the pending code, the traces, the auto check at six digits, no SMS consent prompt, no
autofill hint on the code box (the six boxes are DRAWN over the one real text field). The terms' own words and the tick that opens only at the end.

## Pictures
Seven WebP files (475 KB in all) served by `/api/app-files`, kept on the phone (`AskodoxAppPictures`), NOT in the app: the app's size stays and
a Shorebird patch carries the whole change. No picture yet (no net) = the teal page with its icon; nothing waits for a picture.
A changed picture = a new name (-v2). They were made for ASKODOX in the owner's own ElevenLabs account (2027-01-01 / 02): no stock
picture, no real person, no other company's sign or character.

## Limits to tell the owner
- A fresh install runs the released code on its first start and takes the patch on the next one: new people see these pages from the very
  first start only after the next Play file.
- The letters of the new look (Anek Telugu) come from the server too: the first seconds of a first start may use the phone's own letters.
- Nothing phone verified.
