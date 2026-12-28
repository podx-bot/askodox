# App words in every language (demo test 2026-12-22)

## 0. Why
Demo world run 50882203664: a Hindi phone showed English on Home ("Payment voice is off...", "Are you new to
ASKODOX?"). The app writes about 8,000 lines as `te ? 'తెలుగు' : 'English'`; every language other than Telugu
gets the English side. The owner's rule: every Indian language on screen and in voice.

## 1. What we build
1. **Extractor** `tool/app_words.py`: reads `lib/**/*.dart` and finds every `te ? '<te>' : '<en>'`, where both
   sides are plain string literals with no `$`. It writes `backend/app/assets/app_words_en.json`, a sorted list of
   the English sides. The file is checked in. `backend/tests/test_app_words.py` fails when the file is out of date
   (same idea as the chat-quality build).
2. **Codemod** (run once, by the same tool with `--rewrite`): those exact expressions become
   `askodoxWords(te, '<te>', '<en>')`. Nothing else changes. Lines with `$` stay as they are and remain English.
   We note this and handle them later as templates.
3. **App** `lib/core/i18n/app_words.dart`:
   - `askodoxWords(te, teText, en)` returns `teText` when `te` is true. Otherwise it returns
     `askodoxWordsFor(en)`.
   - `askodoxWordsFor(en)`: if the app language is `en`, `te` or empty, return `en`. Otherwise look up
     `_dict[en]` and fall back to `en`.
   - The app language is kept in a global (`askodoxWordsLanguage`). It is set where `settings.locale` changes and
     in `main()`.
   - Load: `GET /api/app-words/{lang}` returns `{words: {en: text}, total, done}`. The answer is kept on disk
     (prefs `askodox.appwords.v1.<lang>`, not account-scoped). The disk copy is used at start. When a fetch brings
     new words, the whole tree is marked to rebuild once, the same way `askodoxApplyDark` does it.
   - When a fetch comes back partial (`done` < `total`), the app asks again after 60 s, at most 5 times in one run.
4. **Server** `app_words.py` + route `GET /api/app-words/{lang}`:
   - Public and rate-limited. The language must be one of the app's 23 language codes, and never te or en.
   - Translates ONLY the allow-list in `app_words_en.json`. Callers cannot send their own text, so the cost cannot
     be abused.
   - Table `app_words (lang, en_hash, en, text, at)`.
   - The first ask for a language starts ONE background thread per language. It sends batches of 60 lines to the
     fast model as a JSON list in and a JSON list out.
   - A line is kept only when:
     - the count matches;
     - every digit, `%`, `₹` and Latin brand word (ASKODOX, UPI, GST, QR, OTP, SMS, PIN, WhatsApp) in the English
       is still there;
     - length is between 0.3x and 3x of the English.
   - Lines that fail are retried once on their own, then left English.
   - Cost: about 8,000 lines × about 12 tokens ≈ 100k tokens in and out per language. On Haiku that is under ₹50
     per language, once. Later app versions add only the new lines.
   - Log line `ASKODOX APP WORDS lang= done= total= failed=`.
5. **Voice**: the screen-reading voice already speaks what is on the screen. Nothing new is needed.

## 2. Rules kept
- అవును / సరిచెయ్యి / కాదు stay as-is in Telugu. Other languages get their own words from the translation. The
  three-answers guard only scans Telugu literals.
- No ఆపు appears in any translation: there is no Telugu output.
- Brand words, numbers and money stay exact.
- No new route, icon or asset, so this ships as a Shorebird patch. The words come from the server, not as an app
  asset.
- Telugu and English screens behave exactly as today; `askodoxWords(true, ...)` is the same expression.

## 3. Added 2026-12-28 (PR #1211)
- Lines with `$`: `askodoxFill('Bill {0}', [n])`; chat lines: `askodoxSaid`; tables and helpers: `askodoxInWords`.
- `assets/app_words/<lang>.json`: lines read one by one, they win over the model's (Hindi so far).
- The phone sends the `mark` of its words, so a corrected line arrives even when the count is the same.

## 3b. Not yet
- Hard-coded English with no Telugu side.
- Hindi lines that already have their own `'hi'` branch are kept untouched.

## 4. Test
- `test_app_words.py`:
  - the allow-list is up to date;
  - the batch checker refuses a translation that loses a number;
  - a language outside the list returns 404;
  - te / en return 404.
- `test/core/i18n/app_words_test.dart`:
  - te returns the Telugu side;
  - en returns English;
  - hi with a dictionary returns Hindi;
  - hi without a dictionary returns English.
- Demo world: the Hindi phone shows Hindi on Home after the dictionary arrives.

## 5. Decisions after review A (binding)
- The allow-list also reads rewritten `askodoxWords(te, '<te>', '<en>')` calls, so it stays filled after the codemod.
  `tool/app_words.py --check` (test) and `--leftover` (a rewritable line left over) keep it honest.
- Only real words: the Telugu side must hold Telugu letters; English sides that look like ids / locales are skipped
  ('te' : 'en' language codes, keys).
- Files whose `te` comes from a reply / voice / guide language, and `part of` files, are left as they are in v1
  (the Home chat screen is one: its `_lang` follows the conversation).
- Loading is behind `askodoxAppWordsOn` (only `main()`), so widget tests never fetch.
- Server: one filler per language across workers (claim row, 30 min); untranslated English or no target letters
  = failed; numbers asked as 0-9; `?have=` = no resend when the phone already has every line; model down = stop, mark
  nothing failed. Dictionary kept in prefs for v1 (~400 KB; move to a file if it grows).
- Text cached in initState / controllers / notifications / spoken lines is not redrawn; accepted.
- MERGE RULE: on a conflict in a rewritten file, take the branch's side and run `python3 tool/app_words.py --rewrite`
  again (it only touches what is left). On a patch base (`claude/patch-2016-p1`) run the tool there, never
  cherry-pick the codemod commit.

Lines the SERVER sends in Telugu and English (`te` / `en`, `about_en`, `title` ...) and pages show as they come: listed by hand in
`tool/server_words.json` (1,150 on 2026-12-28; also a few app lines kept in tables the tool cannot see), merged into the allow-list, and put in the person's language when the answer
arrives (`askodoxServerWords` in the API client). `name_en`, short titles and chat words are never touched: people write those.
A page that knows only Telugu / English still speaks and listens in the person's language (`askodoxVoiceLanguage`, `askodoxMicLanguage`).

