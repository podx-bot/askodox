# Staff + payment sound: clear ON / OFF (concepts brief)

Owner ask, 2026-12-14, in his words (summarised): adding staff, and staff adding themselves under the shop, must be
clear and neat. Each person gets an ON / OFF button: ON means ON, OFF means OFF. "This person is off, that person is
on, they hear it." Whether someone is a cashier or an attendant must not matter. Mail IDs and SMS must also have a clear
ON / OFF that people understand.

## What confuses people today (found in the code)

1. **Five things decide whether one person hears a shop payment.** The owner must understand all of them, and no
   single screen shows the result.
   - The shop's master switch (`pos_alert_settings.enabled`). Chintayya's phone showed "ఈ షాపుకు పేమెంట్ సౌండ్ ఆఫ్ లో
     ఉంది".
   - Per-person tick `payalerts` (`pos_members.tools`). This tick is hidden inside the person sheet, under "Name & what
     they can open".
   - The role list "ఏ పాత్రల వారికి వినిపించాలి" (`settings.roles`). It is used only when a person has no ticks. This
     is why an attendant got 403 on 2026-12-13.
   - The sender's share choice (`pos_alert_share`: all / none / some). By default, a staff phone's payments go to the
     owner only.
   - Each listener's own mute / pause (`pos_alert_listen`).
2. **Two ways to add staff.** The Staff page has a 3-step add (`AskodoxPosStaffStepsScreen`). The payment alerts
   "who / staff" view has a second form (`AskodoxPayAlertStaffCard`) with its own role dropdown.
3. **The staff list shows "can open: Payment sound" for old rows that do not really hear.** The client falls back to
   "everything the role allows", but the server falls back to the role list.
4. **Sources (SMS / UPI apps / mail) have no ON / OFF.** An app can only be removed from a list. The shop config
   (server `apps`) and the phone's own list (`AskodoxMyPhoneAlerts.apps`) are two lists, and a notification is read if
   either holds the app.
5. **Mail is not explained.** The Gmail app on the phone covers every Gmail account added to it. Other Gmail = add it in
   the Gmail app, or use the ASKODOX mail address.

## Ideas (kept / dropped)

- KEEP: one people list for payment sound. Each row has one big 🔊 switch (the owner decides), one line saying whether
  that phone really works, and one line saying where that phone's money goes. The same widget appears on the Staff
  page and in Payment alerts → who hears.
- KEEP: the role never decides sound in the UI. The first switch flip writes the ticks, and from then on the tick
  decides. Old rows keep the role fallback until the owner touches them. The list shows the real effective state.
- KEEP: one add-person flow (Staff page, 3 steps). The third step asks "డబ్బు వస్తే వీళ్ల ఫోన్ చెప్పాలా? అవును /
  కాదు". The payment-alerts page links to it.
- KEEP: "చెప్పడం" (tells) stays the person's own choice, because it is their phone. The owner sees it and can send one
  polite ask. The staff phone answers with yes (everyone) / no (owner only) / stop (nobody).
- KEEP: per-app ON / OFF on this phone, grouped as SMS / UPI-bank apps / Mail. OFF removes the app from BOTH configs
  sent to the listener (personal and shop). This is Dart only.
- DROPPED (for now): a per-Gmail-address switch. The phone only sees "Gmail", and the account side (••1234 = mine /
  shop / off) already decides whose money it is. This would need Kotlin to read the notification's account line;
  revisit only if two Gmail accounts on one phone carry alerts for the same bank account.
- DROPPED: removing the server role list. Old apps and old rows still read it. It only disappears from the UI.
