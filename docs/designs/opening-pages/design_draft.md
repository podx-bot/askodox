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
