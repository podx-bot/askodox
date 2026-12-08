# ASKODOX payment mail + phone-as-OS assistant -- design draft (2026-12-08)

Owner ask (2026-12-08, approved canvas 3cVBwKWhUrLaYWBjZxtjAx, screens 1-8): bank alert e-mails reach ASKODOX
directly as a THIRD payment source next to app notifications and SMS-app notifications. One payment = one row,
one voice. Also: ASKODOX as the phone's default assistant (power-button long-press), optional launcher, one-time
setup, wake words "Hey Asko" (owner 2026-12-08 13:31).

## 1. Mail path (server)

- Inbound on a SUBDOMAIN `fwd.askodox.com` only. `askodox.com` MX = Google Workspace (admin@askodox.com) and is
  never touched. DNS host = Namecheap (registrar-servers.com), so Cloudflare Email Routing (needs Cloudflare
  nameservers) is out. Provider = **Mailgun** (free plan: 1 inbound route, enough: one catch-all route
  `match_recipient(".*@fwd.askodox.com")` -> `forward(<backend>/api/inbound/paymail/mime)` + `stop()`).
  Mailgun posts the RAW MIME (`body-mime`) when the URL ends in `mime`, signed (`timestamp`, `token`,
  `signature` = HMAC-SHA256 with the webhook signing key, env `MAILGUN_WEBHOOK_SIGNING_KEY`). Provider-neutral
  second door: raw `message/rfc822` body + header `X-Askodox-Inbound-Secret` = env `ASKODOX_PAYMAIL_SECRET`
  (Cloudflare Worker / SES Lambda later). No signature / wrong signature = 403, nothing read.
- Address per person: `pay-<6 random [a-z2-9]>@fwd.askodox.com` (never the phone number, never a name),
  table `paymail_addresses` (user_id, local, created_at, active). Regenerate = old address inactive (mail to it is
  dropped). Unknown / inactive address = 200 + dropped (no bounce loop, no information leak).
- Authenticity (MUST): a mail is money ONLY when
  (a) the From domain is a known Indian bank / payment-app domain (`paymail_banks.py`, data: ~70 banks +
  payment banks + UPI apps, every `*.bank.in` (RBI-only registry) and `*.fin.in`), AND
  (b) DMARC passes by an ALIGNED DKIM signature: we verify the DKIM signature ourselves (`dkimpy`, DNS key) and its
  `d=` has the same organisational domain as From; OR, for Gmail-forwarded mail whose own DKIM broke, a valid ARC
  chain sealed by `google.com` whose first `ARC-Authentication-Results` says `dmarc=pass` for that From domain.
  SPF cannot pass on a forwarded mail (sender IP = Google), so SPF is never required alone; DMARC-aligned DKIM is
  the proof. Anything else = NOT money: never pushed as money, never spoken; the person gets ONE quiet notice and
  the "ఈ mail నకిలీగా ఉంది" card (screen 8) with "block this sender" (yes / no / stop).
- Replay: a genuine but old mail (Date > 48 h) or a Message-ID / reference already seen for that person = dropped.
- Parse (Python, `paymail.py`): amount, credit / debit, bank, UTR / reference (12 digits), payer / payee name,
  account tail (last 4 only), time. No amount or no direction = not a payment (dropped, no notice: bank offers,
  statements, OTPs).
- Raw mail is never written to disk / DB; it is parsed in memory and dropped. Kept per event (30 days, sealed with
  `field_crypt`): bank, direction, amount, reference, payer, verdict, sender domain (for blocking). Never the
  account number: every digit run of 6+ that is not the reference is masked to `XX` + last 4 before anything is
  pushed or kept.
- Push to the person's phones: FCM data message `type=paymail` (high priority, TTL 1 h) with `title` = the bank's
  display name, `text` = the bank's own money sentence (masked), and the parsed fields. No push when the person has
  no device; the event still shows in the app list.
- Gmail forwarding confirmation: a mail from `forwarding-noreply@google.com` (DKIM `google.com` must pass) whose
  subject carries "Gmail Forwarding Confirmation" -> we store its confirmation code for that address and try the
  confirmation link ourselves (GET, then the page's own form POST). App screen 7 step 3 polls
  `GET /api/me/paymail` -> `forwarding: confirmed | code_waiting(code) | none`. If our click fails, the app shows the
  9-digit code with a copy button (Gmail settings -> Verify box).

## 2. Phone path (one row, one voice)

- `AskodoxMessagingService` gets `type=paymail` and calls the SAME `AskodoxPaymentAlerts.handle` with
  pkg `askodox.mail` (kind `email`, so `BANK_KINDS` = bank-confirmed), title = bank name (passes `bankMail`),
  text = the bank's sentence, key = `mail|<event id>`, whenMillis = the mail's own time. Destination: the side whose
  config lists `askodox.mail`, else My phone when it is on, else the shop when it is on; then `routeByAccount`
  decides by the account tail as for every message.
- Joining uses `pickSamePayment` unchanged: same UTR = same payment (24 h, any order); a mail that comes after the
  notification / SMS joins SILENTLY and the row gets `bank_confirmed` + `mail_confirmed` ("ASKODOX mail ✓").
  A mail that comes FIRST (no notification, no SMS -- the case that started this, 2026-11-25) speaks once (rule 2);
  a mail whose payment time is > 60 min old is written, never spoken (existing `LATE_MS`).
- Gmail on the same phone ALSO shows the bank mail as a notification (kind email, app Gmail): same UTR -> joins.

## 3. App screens (inside నా ఫోన్ పేమెంట్లు, replacing "Gmail జోడించు")

- Screen 5 `/me/payments/mail`: my ASKODOX mail address + why + అవును / కాదు / ఆపు (yes = screen 6; no = back;
  stop = switch off and forget the address).
- Screen 6: banks found by the phone itself from the person's own history rows (SMS sender ids / app names ->
  bank), "+ వేరే bank"; Gmail forward yes / no / stop.
- Screen 7: 4 steps with the eye-bar guide line ("ఇక్కడ నొక్కండి"): (1) open Gmail settings ->
  Forwarding in the browser, (2) add the address (copy button, ASKODOX fills the clipboard), (3) verification --
  ASKODOX confirms by itself (polls the server; code shown with copy only if our click failed), (4) the filter text
  ASKODOX writes (`from:(alerts@icicibank.com OR ...)`) -> Forward to the address -- only bank mails go.
- Screen 8: the history row shows "ASKODOX mail ✓" + why no second voice; fake mails list with block (yes / no / stop).
- No "change e-mail at the bank" option (owner 2026-12-08). Telugu default; English / Hindi strings too; other
  languages fall back to English (the eye bar translates lines on the server).

## 4. Phone-as-OS (screens 1-4)

- `AskodoxVoiceInteractionService` + `AskodoxVoiceSessionService` + `AskodoxAssistActivity` declared with
  `BIND_VOICE_INTERACTION` and `android.intent.action.ASSIST`; Android 10+ asks for `RoleManager.ROLE_ASSISTANT`
  (Settings -> Default apps -> Digital assistant on older phones). Power-button long-press opens a translucent
  ASKODOX sheet over the current app (mic at once, answer, అవును / కాదు / ఆపు; UPI PIN always in the UPI app).
- Launcher: a separate `AskodoxLauncherActivity` with HOME category, `android:enabled="false"` by default; the
  person turns it on in setup (PackageManager component enable) and Android then asks which home app.
- Screen 3 (call summary -> order) uses the existing ASKODOX in-app calls (ASKODOX Answer) only. Normal SIM calls:
  no access beyond Android call screening (not built in this round).
- Screen 4 setup: one page, each permission asked with a spoken line; maker-specific battery / autostart step
  from `askodoxPhoneFamily` (Xiaomi / Vivo / Oppo / Realme / Samsung / OnePlus / Motorola / other).
- "Hey Asko": while ASKODOX is open (Home chat and the assistant sheet) the existing talk mode listens for the wake
  words. Anywhere-else hotword needs `CAPTURE_AUDIO_HOTWORD` (system apps only) -> power button instead (told to
  the owner 2026-12-08).
- Play policy: manifest REMOVES `READ_SMS`, `RECEIVE_SMS`, `SEND_SMS`, `ACCESS_BACKGROUND_LOCATION` even if a plugin
  adds them (`tools:node="remove"`); guard test.

## 5. Every case (owner rule "etc. = all")

- All banks / payment apps: allow-list + `.bank.in` / `.fin.in`; staff may add domains (setting
  `paymail.extra_domains`) without an app build.
- Many accounts / many banks: account tail decides the side on the phone (rule 11).
- Shop owner with staff phones: the mail lands on the owner's phone, which already uploads shop rows -> staff hear
  through the existing shop push (unchanged).
- No phone online: the event waits in `GET /api/me/paymail/events` and the FCM TTL; a late copy is written, not spoken.
- Non-Gmail users (Outlook / Yahoo / Rediff): screen 6 shows the same forward idea with that provider's settings
  words (Outlook: Rules -> Forward to; Yahoo: Settings -> Forwarding). Not guided step by step in this round.

## 6. Not built / honest limits

- SPF result alone is not used (forwarding breaks it); DMARC-aligned DKIM or Google's ARC result is the proof.
- Mailgun free plan limits (message volume) -> Basic plan when volume grows.
- Anywhere "Hey Asko" (system permission), full SIM call answering (Android does not allow).

## Goldfish findings

(filled after the fresh review)
