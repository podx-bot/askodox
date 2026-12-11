# Voice answer starts sooner (speed fix 3 of 9)

Owner ask (2026-12-10): existing features faster and more automatic, app size must not grow.
Scope: Dart + backend only, so it ships as a Shorebird patch plus a normal Railway deploy. No native change
(true streaming playback would need MediaPlayer changes and a new .aab; left out on purpose).

## What production shows (Railway "ASKODOX VOICE SPEAK" lines, 10-11 Dec 2026)

- Most calls are cache hits (0-12 ms).
- Cold ElevenLabs calls: 20-60 chars 420-1800 ms; 81-129 chars 1.0-3.7 s; 165-312 chars 2.4-4.8 s.
- Time grows with the length of the part, on top of a fixed cost per call.

## How a spoken reply works today

`askodox_primary_home_screen.dart` live voice (`_liveQueueParts`, `_liveFetch`, `_liveRun`):
1. The streamed answer is cut by `askodoxSpeechChunks` (`voice_endpointing.dart`). The first part is at most
   `askodoxFirstSpeechMax` (80 talk / 90 typed) and, when the first sentence is longer, ends at the last comma
   between `askodoxFirstChunkMin` (24) and that cap.
2. Each finished part is queued and its audio asked for at once (`POST /api/in-app/voice/speak`).
3. Only the FIRST part's request runs free. Every later part first awaits the first part's bytes to learn its
   engine, then asks with `engine=<that engine>` (owner 2026-11-21: never two voices in one reply).
4. Backend `ElevenLabsTTS._synthesize_with` opens a NEW `httpx.Client()` for every cold call and closes it after,
   so every cold call pays DNS + TCP + TLS to api.elevenlabs.io again.

So the time to the first word = LLM writes the first part + one new TLS connection + synthesis of an up-to-90-char
part. And part 2 cannot start synthesising until part 1 is back, so a shorter part 1 alone would open a silent gap.

## Change (FINAL after 2 fresh reviews)

A. Backend: one shared keep-alive `httpx.Client` per `ElevenLabsTTS` (made lazily under the lock; idle connections
   kept 20 s; pool wait 2 s). A client passed in (tests) is used as is. One more ask only when the kept connection
   was already closed ("server disconnected without sending a response", nothing made or charged), in the time
   left; a body cut off part way (already made and paid) is never asked again. `close()` for one-off users
   (product video voice).

B. App: the first spoken part ends early at a comma. `askodoxFirstSpeechMax` stays 80 talk / 90 typed. New
   `askodoxFirstSpeechAim` = 50: when the first sentence runs past 50, the first part ends at the last comma between
   `askodoxFirstChunkMin` (24) and 50; else, when it runs past the max, at the FIRST comma after 50 (never later than
   today's cut). No comma: the whole first sentence, as today. The second part is kept to 120 characters
   (`askodoxSecondSpeechMax`) so its voice is ready when the short first part ends; later parts unchanged (320).
   Every cut is decided only from text that can no longer change while the reply streams in (prefix test).

C. App: later parts are asked sooner (`askodoxLaterPartAudio`). A later part is asked at once with
   `engine=elevenlabs` (the old locked path: 20 s server wait, 25 s app wait, so a slow part is not cut at 8 s and
   asked twice). When the first part turns out to be another engine, the part is asked at once in that engine and
   the guess is dropped; if that ask fails, no audio (never a second voice). While the first part is still being
   made only ONE later part is asked beside it (an ElevenLabs concurrency limit must never cost the first part its
   voice); the rest wait for the first part, as before. `_speakChunks` asks its second part together with the first.

D. App: one shared `IOClient` for reply voices (idle connections let go after 8 s, connect timeout 6 s) instead of a
   new client (new TLS handshake to the server) per part. A connection error is asked once more on a fresh pool in
   the time left; a timeout is not asked again (phone voice, as before) but the next part gets a fresh pool.

E. Stop: parts that stream in after Stop are not voiced (`_liveQueueParts` checks `_liveStopped`), and a stopped
   reply makes no second ask.

## Why it is safe

- Same endpoint, same request fields, same cache keys. Older apps are unaffected by B and C; A helps them too.
- Cost: one later part is asked beside the first instead of after it; Stop now ends voicing of parts still streaming
  in (cheaper than before). The only added asks are a stale-connection re-ask (nothing was made) and a re-ask in the
  first part's engine when Sarvam answered the first part (Sarvam is off by default since 2026-12-09).
- ElevenLabs concurrency: at most first part + one later part while the first part is being made.
- Shorter first part: a comma cut only, never mid-word or mid-phrase, so the voice still pauses naturally.

## Tests

- Dart `voice_endpointing_test`: first part cut at a comma inside 16..56; a first sentence without a comma stays
  whole; text still streaming keeps the same first part once past 56 chars.
- Dart live-fetch unit: a later part is asked before the first part finishes; a later part made by another engine
  is asked again with the first part's engine; same engine is used as is.
- Python: two cold synth calls reuse one client and do not close it; a passed-in client is used as is; the shared
  client is not made when the answer comes from cache.

## Deferred

- Streaming playback while bytes arrive (native, needs an .aab; batch with fix 7 if wanted).
- Server-side pre-synthesis of the first part while the chat answer streams (needs the server to build the exact
  same spoken text as the app; fragile, revisit if B+C are not enough).
