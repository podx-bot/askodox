# Simple settings, one payment voice page, notifications that open (owner 2026-12-22)

Owner's words: settings spread over 3-4 pages and repeated; make it minimal and easy; long notes behind "More"; the driver
row does not belong in Settings; Back in a chat closes the app; a tapped notification does not open.

## 1. Settings (`/me/setup`)
- One line per thing, with what it is set to now: name, (shop: my shop setup), payment voice, notifications, language,
  location, theme, AI credits | help, account & privacy, logout.
- `/me/setup/help` holds the ways out of a problem; `/me/setup/shop` the shop's set-once pages.
- Driver / delivery partner is work: page `b.partner` under the "Staff & jobs" agent.

## 2. Payment voice (`/me/payments/phone`)
- The switch; while something is missing the one-tap card and the steps left; then lines that open in place, one at a
  time: what to say, voice language, apps, bank accounts, payments it said, "a payment was not said?"; the note folded.
- `/payment-voice` (my phone) redirects here. A shop's counter voice keeps its own page (a different phone and people).
- The lines keep their own copy of the choices: after a save the page reads its copy again.

## 3. Notes
`AskodoxMoreNote` = one folded line. The payment "never proof of payment" sentence stays reachable on the same page.

## 4. Back
On Home with a chat open: the page the chat was opened from, else the chat closes (kept in History), else the app closes.
While an answer is coming Back does nothing.

## 5. Notification tap
One opener for the whole app. Own page when it is open for this person; else `/message` with the notification's words. A
tap during sign-in waits. Test: every route the server sends exists in the app (found and fixed: `/notifications`,
`/admin`, `/pos/:id/cameras/today`).

## 6. Not built here
Paid notices (place, steps, result, inbox): pictures for the owner's yes first.
