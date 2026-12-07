# Voice feeling tags (owner 2026-12-06)

- Audio tags (`[cheerfully]`, `[laughs]`, `[sympathetic]` ...) are for the VOICE only: `voice_tags.take` / `StreamFilter`
  keep them off every screen; `/voice/speak` gives them back (`for_speech`). Never show a tag in text, never store one.
- Most sentences have NO tag. Money, dues, bills, prices, steps and facts are said plain.
- Whisper (`[softly]` / `[whispers]`) ONLY when the moment is truly quiet (surprise, a secret the person shares, sleeping child,
  tender private moment) -- owner 2026-12-07: "సమయం సందర్భాన్ని బట్టి"; never for ordinary info (a whispered due sounded like a secret).
  Change the lists only in `voice_tags.ALLOWED` / `NEVER`.
- Payment voice and page-guide lines never get tags. Guide lines (recorded once) use the full-quality `ELEVENLABS_KEEP_MODEL`.
- Live chat voice stays on the fast `eleven_v4_turbo` (owner chose speed for live talk).
