# Voice feeling tags (owner 2026-12-06)

- Audio tags (`[cheerfully]`, `[laughs]`, `[sympathetic]` ...) are for the VOICE only: `voice_tags.take` / `StreamFilter`
  keep them off every screen; `/voice/speak` gives them back (`for_speech`). Never show a tag in text, never store one.
- Most sentences have NO tag. Money, dues, bills, prices, steps and facts are said plain.
- Never `[softly]`, `[whispers]`, `[sheepish]` (a due whispered sounded like a secret). Change the list only in `voice_tags.ALLOWED` / `NEVER`.
- Payment voice and page-guide lines never get tags. Guide lines (recorded once) use the full-quality `ELEVENLABS_KEEP_MODEL`.
- Live chat voice stays on the fast `eleven_v4_turbo` (owner chose speed for live talk).
