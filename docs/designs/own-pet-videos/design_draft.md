# Own pet videos (owner 2026-12-17)

Ask: a person puts photos of their own pet (or one they lost) and gets real-looking AI videos of it: eating (the food is seen), drinking
milk, walking, at a party, at the vet, getting a vaccine. Samples = Brownie's 8 clips, free for everyone (`pet_videos.dart`).

1. Page: "My talking friend" -> sheet with Brownie's clips -> "Make it with my own pet" (not in Kids mode).
2. Photos: the person picks 1-5 photos. One Haiku look picks the best and gives the animal's box. People are cut out of the picture; a person still
   in the cut = refused with the way out. The photo used is shown: use it? yes / no.
3. "Is it with you now?" yes = all actions; no = memory: no hospital / vaccine, calm wording.
4. Tap an action -> yes / no -> one AI Credits use `pet_video` -> made in the background (1-2 min) -> push + shown. A made video plays again free.
   Failed or stale (10 min) = the credits come back.
5. Engine = Gemini Omni Flash (`GEMINI_API_KEY`, `ASKODOX_PET_VIDEO_MODEL`). ElevenLabs' own video API needs the Pro plan, so not used.
6. Money guard: a video costs ASKODOX real money. `ASKODOX_PET_VIDEOS` = `staff` (default: owner / staff / testers only), `on` = everyone but ONLY while AI
   Credits charging is on, `off`. Caps: 5 a person a day, `ASKODOX_PET_VIDEOS_DAILY` (40) for the whole app. Never sold under the floor
   `MIN_RATE_PAISE["pet_video"]`.
7. Data: one pet per account (cut photo) + its videos, kept until the person deletes them or the account. Other photos are not kept.
8. Every animal, not only dogs: foods by group (dog, cat, bird, cattle, other).

## After the fresh review (2026-12-17, 1 reviewer, 10 findings, all taken)
Failed makes count in the caps (the engine may bill them); `FULL_PRICE` = never sold under the floor through free uses; no delete while one is being
made; "is it with you now?" unanswered = treated as gone and asked again; the push opens `/me/buddy?start=pet`; Kids mode never shows the button.
