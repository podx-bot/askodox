# Money went to a wrong number (part 1 of four-videos) -- draft, 2026-12-29

**For:** a person who sent money by UPI to the wrong number / id. They are frightened, may not read well, and the first
day matters. **Done when:** within a minute they hold a ready complaint and know the next step, without ASKODOX promising anything.

## 1. Ways in
1. `/money` detail sheet (`money_screens.dart` `_open`) and My phone payments row sheet (`_rowSheet`): a payment that went OUT
   (`direction == 'out'`, not `excluded`) has one quiet button "వేరేవాళ్లకి వెళ్ళిందా?" (`askodoxWrongPay-open`). The words
   "Read wrongly?" on the second sheet mean something else (the phone misread), so the new button stands apart, never beside them.
2. The chat: new catalogue key `wrong_payment` (chat_actions, group money, PHASE1_KEYS); the AI picks it by meaning. No word list.
   Its answer (rules already in the prompt) stays; the button opens the page.
3. Page `/me/wrong-payment` (`?id=<local_id>`). Without an id: the last 30 days' sent rows, newest first, "which one?"; and
   "it is not here" = type the amount, date, to whom, reference.

## 2. The page: one flow, all on the phone
- **What happened?** two own answers, not the three: "పొరపాటున పంపాను" (slip) / "నన్ను మోసం చేశారు" (cheated). Nothing is assumed.
- **What we know**: amount, date with year, time, app, own account tail, bank, paid to (name and/or UPI id), reference. Read from
  the row; the UPI id and a missing reference are found in `raw_text` by a pure Dart reader (an id is taken only if there is
  exactly ONE id in a debit message and it is not the person's own). Every line can be edited. A missing reference says
  where to see it ("your UPI app, history, this payment"); the letter leaves the line out, it never holds an invented value.
- **The letter**: plain English (banks read it) with the same text in the person's language above it so they know what they
  send. Built by code from the lines above, no model. Name and phone only as `[ ]` lines to fill themselves. Slip wording asks the
  bank to raise it with the receiver's bank; cheat wording says "I was deceived" and asks to freeze. Never "fraud" in a slip.
  Buttons: సరే, కాపీ చేయి / మార్చు / వద్దు; after yes: copy and share sheet. ASKODOX sends nothing.
- **Now do this, in order.** Slip: (1) your UPI app: history, this payment, Help / Report (button opens the row's app with
  `openPackage` when installed); (2) your bank: the letter, by its own app, mail or branch (number on the card's back; empty
  dialer); (3) npci.org.in, UPI complaint, "Incorrectly transferred to another account"; (4) no answer in 30 days: cms.rbi.org.in / 14448.
  Cheat: 1930 at once FIRST (button), then cybercrime.gov.in, bank (block card / UPI off), then the app.
- **Always shown:** "It comes back only if the receiver agrees or the bank gets it back; nobody can promise it." and "Someone
  who asks for a code, a scan or an approval to 'return' your money is cheating you." Known receiver: ask them politely (share
  text), never threats.
- **Remind me** (own words: 3 రోజుల తర్వాత గుర్తు చేయి / వద్దు): kept on the phone only, `askodox.wrongpay.v1` (account-scoped:
  id, day, step ticks, complaint number the person types). When the app is next opened on / after that day: one line on Home
  "Has the bank answered?" = వచ్చింది / ఇంకా లేదు (3 more days, at 30 days the RBI step) / ఇక అడగొద్దు. No server, no push.

## 3. What leaves the phone
Nothing from the page. Chat stays as it is today: a money question sends up to 15 rows as context (existing). The row / letter is not
added to it. Page help words must say so honestly: "this page keeps it on this phone".

## 4. Fix found on the way
`crisis_support._MONEY_LOST`: "డబ్బు పోయింది" together with a slip (wrong number / wrong id / by mistake) must not add the 1930 line. That is
a word list that only STOPS a line, allowed. `askodoxShowCardHelp('bank_help')` keeps 1930 (already says "if money is gone").

## 5. Tests
Reader (HDFC, ICICI, SBI, PhonePe, GPay shapes with made-up data; own id never; two ids = none), letters slip / cheat (no "fraud" in slip, no invented
line), page flow both ways + no-row way, button only on sent rows, sign-out keeps / hides the prefs key, crisis line, chat key, words in te / hi / en.
Dart + server: a patch on 2018. Staff + testers first (early access list), then everybody.

## 6. Not built
Filing the complaint for them, a list of banks' nodal officers (would go stale), a push reminder, shop payments (`/money?owner=shop`).
