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

# V2 -- BINDING (after one fresh review, 2026-12-29). Wins over everything above.

**Screens** (`/me/wrong-payment?id=<local_id without "phone:">`, private route = no ask bar, so no box is posted anywhere):
| # | Shows | Answers |
|---|---|---|
| pick | sent rows of 30 days; none / no permission / iPhone = straight to "type it" (amount, day, to whom, reference) | a row / "ఇక్కడ లేదు" |
| what | "ఏం జరిగింది?" | పొరపాటున వేరేవాళ్లకి పంపాను (slip) / నన్ను మోసం చేశారు (cheat) / నేను పంపనే లేదు (notme) / డబ్బు కట్ అయింది, వాళ్లకి రాలేదు (stuck) / సరిగ్గా తెలియదు (= notme's safe steps, bank asks) |
| now | ONE big action + the two short truths | cheat, notme, unsure: call 1930. slip, stuck: open the UPI app |
| letter | own language, English folded under it; facts folded, only missing ones asked | కాపీ చేయి / పంపు (share sheet) / వివరాలు మార్చు |
| next | the rest in order, tick each; "బ్యాంక్‌కి ఇచ్చాను" asks which day + complaint number | గుర్తు చేయి / వద్దు |

- slip = wrong person OR wrong amount to the right person (a chip in the facts; the letter says which).
- stuck: wait for the app's own status first (it is often returned by itself), then app Help, then the bank. No date is promised.
- Two or more open cases: a list on top of `pick`; "ముగిసింది" removes a case, "ఇది తీసేయి" deletes it at once. At most 10, dropped 120 days after they were made.
- Facts are a COPY (rows vanish after 300) kept only after "గుర్తు చేయి" / "బ్యాంక్‌కి ఇచ్చాను"; before that nothing is stored.
- Home line: neutral, no amount, no name: "మీ ఫిర్యాదు సంగతి చూద్దామా?" = చూద్దాం / తర్వాత (tomorrow). At 3 days from the day given; at 30 days
  from the DAY THE BANK WAS TOLD the page itself shows the RBI step. "బ్యాంక్ కాదంది" shows the RBI step at once, no wait.
- Opening the app: `openPackage` only for a known UPI package (PhonePe, GPay, Paytm, BHIM ...), else `openUpiApps`.
- Reader: `raw_text` + `raw_also`; an id only where the text ties it to the receiver ("to / towards / Cr. to X@y"), else empty. A name that is only the
  first part of such an id is not shown as a name. Date from the message when printed, else the row's, named "మెసేజ్ వచ్చిన సమయం".
- Letter to "The Branch Manager, <bank or [your bank]>". Lines without a value are left out.
- Official sites open with plain `launchUrl` (not counted). npci.org.in wording: "UPI complaint" page; the option's name is said as "వేరే ఖాతాకి వెళ్ళింది లాంటిది" since NPCI's form was not seen by us.
- Button only for: my own payments, `kind == 'payment'`, `phone:` rows, out, not excluded, page open for this person (`askodoxEarlyAccessSoon` false).
- Chat: key `wrong_payment` is not auto-opened (as `shop_purchase_bill`), offered only to phones with capability `wrong_payment`; the app sends it only where the
  page is open for this person. One meaning line: give the full steps, the button stands under them. The prompt separates slip and cheat.
- Crisis words: the 1930 line is left out ONLY when the words say wrong number / wrong id AND hold no link, OTP, call, scan, app, cheat word. "By mistake" alone
  never does. In the silent path that person gets a fixed slip line.
- Languages: te / en in code, hi in hi.json, others by the words file. The letter's English is always there.
Not taken: nothing; finding 9's "same phone in a family" is answered by the neutral line.
