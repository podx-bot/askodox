# Camera eyes phase 1: fresh reviews (2026-12-10)

Two fresh `general-purpose` agents read ONLY `design_draft.md` (v1) and the code it names.
(a) what breaks / was missed, (b) fits existing code and rules. Every finding below is fixed in v2 of the draft or
listed in its section 9.

| # | Finding | Fix in v2 |
|---|---------|-----------|
| a1 | ML Kit object detection has no person / bird class, max 5 objects, stream ids break across cameras | No object detector; motion-blob trips + birds per trip; one tracker per camera (s1, s3) |
| a2 | The scale is also the sales scale | Weighing counts only while the unload line crossed in 10 min; arrival grouping (s3) |
| a3 | 7-segment digits tiny on sub-stream; decimal point lost | Main-stream crop, fixed decimals asked once, AI answer never saves alone (s3) |
| a4 / b4 | Night alarm would sound on the spare phone in the shop | Camera device registration; its push token skipped (s3, s4) |
| a5 / b3 | Ack-delete breaks 2 owner phones; accountant could read / delete | Per-phone cursor, no delete on read, readers = owner / manager by role (s4) |
| a6 / b19 | 400-box cap = 1.4 days | Only boxes with events, cap 2100, seq numbers (s3, s4) |
| a7 | Phone stops silently | Alive calls + phone-down alarm once a night (s3, s4) |
| a8 | Night false alarms | Brightness jump ignored, unload mute, practice night, defaults per kind (s2, s3) |
| a9 / b2 | No opening time; closing time owner-only | Night hours from the server plan, 06:00 default, wrap handled (s2) |
| a10 / b4 / b19 | `say` push muted by payment voice / notices switch; two notifications | New `alarm` native branch + `alarms` push kind; one notification (s4) |
| a11 / b1 | `view` too wide; managers lack `settings` | Device secret for device calls; guess on `reports` (s4) |
| a12 / b10 | Key handling, kid, reinstall, QR left on screen | kid in QR + AAD, new-key action, QR 2 minutes, one JSON map in account-scoped keys (s3) |
| a13 | Replay, nonce, cursor ties | seq + AAD, random 96-bit nonce, integer cursor, retry queue (s3, s4) |
| a14 | DVR reach (ports, nonce reuse, lockout, XMEye) | Ports 80/8080/81, one client per DVR, stop at first 401, honest XMEye line (s3); ONVIF later (s9) |
| a15 | Crossing math | Segment check, 4% band, 45% jump, 85% big blob (s3) |
| a16 | Evening line blames | Replaced by a neutral learning line (s5) |
| a17 | meat_fish is not only chicken | Item from the owner's last lot, per-item ranges (s2, s5) |
| a18 | Rate guessed | Rate shown with its source; with no lot, yes opens the yield page (s5) |
| a19 | Alarm ends in "look in DVR" | "చూశాను, సరే" / "ఈ రాత్రికి ఆపు" / "alert లు ఆపు" (s5) |
| a20 | Privacy: guess shows faces; staff counting | Faces blurred before guess, shop-sign line, salon / clothing warning (s0, s2, s3) |
| a21 / b5-b7 | Native plugins, Play-services variant, new .aab, sms-consent-e2e | Text recognition only (Play services), no object detection, no wakelock_plus; new .aab said (s7) |
| a22 / b16 | 288 data pushes a day | One tray push an hour at most, only on arrival / alert (s4) |
| a23 | Clocks / time zones | Server time on alive, IST days, night_day (s3) |
| a24 / b14 | Credits charged to the signed-in account | Said plainly; per-account guess cap (s0, s3) |
| a25 | Every template explicit | Explicit rows + test (s2) |
| b8 | Missing registrations | app_factory, periodic job, retention, screen help, registry (s4, s8) |
| b9 | Chat action route | `/my-shop/camera-eyes` + shop page names + SHOP_TOOLS (s8) |
| b11 | No erase list exists | business_id rows covered by test reset; boxes expire (s4) |
| b12 | Brand not in prefs | Brand saved in `askodox.shopcam.v1`; never PUT `/cameras` (s3) |
| b13 | Plan key from kit kind | Kit kind (s2) |
| b15 | Early access holes | Card + push route follow `askodoxEarlyAccessSoon` (s4, s8) |
| b17 | Deps | `image` direct, `cryptography` pure Dart, no wakelock_plus (s7) |
| b18 | UI guards | AskodoxLook colours, AskodoxAppBar, obscureText, eye-bar words (s8) |
