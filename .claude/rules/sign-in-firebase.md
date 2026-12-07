# Sign-in = Firebase SMS, sessions renew themselves (owner 2026-12-07)

- ASKODOX does NOT use WhatsApp. Never add WhatsApp (template or text) back to sign-in / owner codes:
  `otp_delivery.CHANNELS` is `("sms",)`; WhatsApp names in `ASKODOX_OTP_CHANNELS` are ignored on purpose.
- No server sender = 503 with `otp_delivery.USE_FIREBASE` (code `use_firebase`, English + Telugu). Never a raw
  provider / Meta error to the person. The app answers any server OTP failure by starting Firebase at once.
- A code is confirmed on the SAME Firebase session as the last send: `_channel == 'firebase'` decides the path,
  `askodoxLostSessionCodes` (invalid-verification-id, missing id, expired) send ONE new code at once
  (`_recoverLostSession`), the second time Resend is ready. The code step survives the app being closed
  (`AskodoxPendingCode`, 10 min, not on web). Web = `signInWithPhoneNumber` + its kept `ConfirmationResult`.
- Never start the SMS User Consent popup on sign-in (it broke Firebase sessions, 2026-12-03).
- CI emulator builds send traces as `e2e-<n>` -> server log `signin.e2e_trace`; `signin.trace` = real people only.
  The otp-autofill E2E uses a FAKE verification id, so its `invalid-verification-id` is expected.
- 401 on a signed request: `RestApiClient` asks `askodoxSessionRenewer` ONCE (lib/core/auth/session_renew.dart) and
  resends; renewal = the phone's own Firebase sign-in -> `POST /api/me/session/renew`. The server never creates or
  revives an account there (no `auth_accounts` link, or deleted / test-reset / blocked after that Firebase sign-in =
  `sign_in_again`) -> the phone signs out to number -> OTP. Never retry a 401 in a loop, never renew placeholders.
- WhatsApp webhook: messages are kept, no auto-reply unless `ASKODOX_WHATSAPP_AUTO_REPLY=yes`; Meta "sender dead"
  codes (133010 ...) pause `WhatsAppService` sends for 6 h.
- Guards: `backend/tests/test_otp_firebase_only.py`, `test/features/auth/otp_session_test.dart`,
  `test/core/auth/session_renew_test.dart`. Registry `sign_in_firebase_only_session_renew`.
