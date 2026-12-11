# Mic shows the words while you speak (speed fix 4 of 9)

Owner ask 2026-12-10: "make existing features faster and more automatic, without the app growing". Fix 4 in the
analysis doc: use the Android SpeechRecognizer that the app already has for "Hey Asko" (AskodoxWakeListener.kt) for
the chat mic too. Words appear while the person speaks and are sent as soon as they stop. The server read (Gemini)
stays only for phones that cannot do it.

## Today
- Mic tap: native `startVoiceRecording` (m4a), 200 ms level polls for the bars, user Stop (chat) or silence
  endpointer (voice conversation), `stopVoiceRecording`, upload, `/transcribe` (median 2.6 s, max 4.1 s in Railway
  logs 8-10 Dec), then the chat turn.
- The "Hey Asko" ear uses `AskodoxWakeListener` (rounds of SpeechRecognizer, partial results, 1.5 s silence per
  round). Its `final` flag reaches Dart but is dropped.

## Change
1. Kotlin (no new library, no size change):
   - `AskodoxWakeListener.start(..., offline, level, error, words)`. The chat mic passes `live=true`:
     prefer the phone's best recogniser (not offline only), report loudness (`onRmsChanged` -> `wakeLevel`) and
     non-quiet errors (`wakeError`). The ear is unchanged (offline, no level / error events).
   - A round that ends with an empty result after showing words, or with an error, reports the last partial as final
     so no words are lost between rounds.
2. Dart `phone_os.dart`:
   - `liveStart(lang)` / `liveStop()`: while live, `wake` words go to `askodoxLiveHeard` (text + final), never to the
     ear; the ear's own `wakeStart` / `wakeStop` do not touch the recogniser during a mic turn, and the ear listens
     again after the turn if it wanted to.
   - `AskodoxLiveWords`: finished phrases + the phrase being said now.
   - `askodoxCheckLiveMic()` asks `wakeAvailable` once at Home start (Android only), so the mic button never waits.
     Asked again only after a plain "no" (mic not allowed yet), never when there is no phone side (tests / web).
   - `askodoxLiveMicBroken`: once the recogniser fails in this app run, later turns record the old way.
3. Home screen:
   - Mic tap: free the mic (ear), try `liveStart`; if it says no, record the old way in the same tap.
   - Words show in the voice panel under the bars (`askodoxVoiceLiveWords`, 3 lines max). Bars follow the
     recogniser's loudness; on phones that send no loudness, arriving words move them.
   - Chat mic: until Stop, as today. Stop sends the words at once (merged with typed text, wake words stripped, same
     `_sendHeard` as the server transcript).
   - Voice conversation: the first finished phrase is answered (the recogniser already waited for the pause);
     no words in 10 s = the conversation pauses, as today; 1 min max.
   - Fallbacks: an error before any word -> the same turn switches to the old recording; Stop after 3 s+ with no
     words -> "I did not hear anything" and later turns record; app paused / cancel / page closed -> recogniser
     released.

## Every business / every user
Every mic in the main chat gets it: shop owners, customers, staff, every language the phone recogniser supports
(te-IN, hi-IN, ta-IN, kn-IN, ml-IN, mr-IN, bn-IN, gu-IN, pa-IN, ur-IN, or-IN, en-IN). Phones without it, iOS and web
keep the old recording. Nothing new to set up: yes / no / stop stays the same.

## Risks
- Recogniser accuracy for mixed Telugu-English may be lower than the server read. Mitigation: the person sees the
  words before Stop (chat mic) and the fallback is automatic on errors. If owner tests show worse words, the server
  read can be turned back on by setting `askodoxLiveMicBroken = true` in a Dart-only patch.
- The ear and the mic share one recogniser: guarded by the live flag (tests cover routing and restart).
- Needs the new .aab (Kotlin). Main already carries native changes since release 1990, so it rides with that .aab.

## Size
No change (Android system API, existing code).

## FINAL (after review)
A. Live start returns live / old / cancelled; a cancelled start never records.
B. Fallback inside a turn pauses the 200 ms ticks until the recorder runs; a recorder started after the turn ended is
   cancelled.
C. Immediate fallback only for errors -1, 3, 9, 12, 13; other errors after 3 in one turn.
D. Chat mic: a phrase ends after a 4 s pause (voice conversation 1.5 s).
E. Stop: `wakeFinish` -> the phone's final words, waited for at most 0.8 s and only when unfinished words show.
F. Kotlin rounds carry a generation number; late callbacks are ignored; level events at most ~10 a second; a missing
   or failed recogniser reports -1.
G. Voice conversation answers 0.9 s after a finished phrase, and waits while the person keeps speaking.
