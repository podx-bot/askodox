---
paths:
  - "android/app/src/main/kotlin/com/askodox/askodox/AskodoxPaymentAlerts.kt"
  - "android/app/src/main/kotlin/com/askodox/askodox/PaymentAlertParser.kt"
  - "android/parser-tests/**"
  - "lib/features/pos/data/pos_payment_alerts.dart"
  - "lib/features/pos/presentation/*payment*"
---

# Payment voice alerts — read before touching these files

Follow the procedure in `.claude/skills/askodox-payment-alerts/SKILL.md`. The short version:

- **One payment = one voice, one history row.** The bank SMS and the UPI / bank app notification of the same money
  can arrive in any order and hours apart. The second one joins the first row silently. Two messages from the same
  app or two SMS never join (Rs 1 + Rs 1 = two payments).
- **Whichever message arrives first speaks at once**, with the payer's name when that message has it.
- **The join decision is `PaymentAlertParser.pickSamePayment`** (pure Kotlin, no Android). Do not put matching logic
  back into `AskodoxPaymentAlerts.kt`; it only turns JSON rows into `Row`s and calls the picker.
- **Every owner-reported case becomes a `Sim()` scenario in `android/parser-tests/ParserTest.kt` first**, then the fix.
  Never change a window constant (`LATE_PAIR_MS`, `SAME_PAYER_MS`, `SAME_REF_MS`, the bill-pay windows) or a
  `samePaymentWindow` / `pickSamePayment` rule without a scenario that fails before and passes after.
- **Run the parser gate locally before pushing** (commands in the skill). CI runs the same gate on every change
  to these files.
- **No net never means another voice** (owner 2026-11-23): the phone puts the sentence together from the parts and the
  voice pack it keeps (`PaymentVoicePack`); the phone's own voice only when nothing can be put together. Keep every new
  spoken sentence inside `PaymentVoicePack.packTexts` (the gate checks it).
- **A bank's debit SMS is money out whatever the payee is called** (owner 2026-11-23, ICICI "; Jio Prepaid Recharge
  credited" gave no row): words inside the payee's name or UPI id never drop a debit (`withoutPayee`).
- **Sign-out never wipes the history** (owner 2026-12-16): only `askodoxPayAlertsSignedOut / SignedIn / Forget`
  (`payment_history_keep.dart`) touch it; the native `clear` runs only for another number (after archiving) or a deleted
  account. Never show one number's rows to another.
- **Bank mails are switched OFF (owner 2026-12-20)**: `askodoxBankMailOn` (Dart) and env `ASKODOX_BANK_MAIL` (server) both
  default off -- no mail app is read, listed or offered, no payment mail is taken. Keep every new mail path behind them.
- **A bank's mail is read by its money sentence** (owner's phone 2026-12-16, HDFC credit mail under a cashback advert gave
  no voice): mail apps and ASKODOX mail go through `PaymentAlertParser.parseBankMail`, never `parse`. A mail whose sender
  name has no bank in it ("alerts") is only a ❓ row until the person answers it once (`mail_sender`). The mail app's group
  head is read only on phones where that app never shows a mail by itself.
- **Mail + SMS + app notification = one voice, at once** (owner 2026-12-16): `handle` is one message at a time (never remove
  its lock); a ❓ mail row (`ASKED_MAIL_DOUBTS`) gives its place to the SMS / app message that proves it, and that one is
  SAID; the same UPI reference proves an unnamed mail sender. The tune starts the moment the payment is read
  (`Player.reserve`), the voice follows; a clear debit never waits, only an unsure one (`debitWaitMs`).
